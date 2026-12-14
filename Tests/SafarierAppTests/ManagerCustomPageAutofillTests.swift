import AppKit
import SwiftUI
import WebKit
import XCTest
import SafarierCore
@testable import Safarier

@MainActor
final class ManagerCustomPageAutofillTests: XCTestCase {
    private let login = URL(string: "https://login.example.test/form")!
    private let popupIsVisible = "Boolean(document.getElementById('__safarier_autofill_container'))"
    private let form = """
        <!doctype html><title>Login fixture</title>
        <form onsubmit="event.preventDefault(); window.submits++">
          <input id="user" autocomplete="username"><input id="pass" type="password">
          <button type="submit">Sign in</button>
        </form><script>window.submits = 0;</script>
        """

    func testFixedPageInstallsFormBridgeOnlyInItsPrivateWorld() async throws {
        let fixture = try await openFixedPage()
        defer { fixture.close() }
        let webView = fixture.webView
        let pageValue = try await webView.evaluateJavaScript("typeof window.__safarierShowAutofillOptions") as? String
        let managerValue = try await webView.evaluateJavaScript(
            "typeof window.__safarierShowAutofillOptions", in: nil,
            contentWorld: .world(name: "SafarierManagerAutofill")
        ) as? String
        XCTAssertEqual(pageValue, "undefined")
        XCTAssertEqual(managerValue, "function")
        XCTAssertTrue(webView.configuration.userContentController.userScripts.contains {
            $0.isForMainFrameOnly && $0.source.contains("__safarierAutofillInstalled")
        })
    }

    func testManualSubmitOffersSavingAndChoosingAnAccountFillsWithoutSubmitting() async throws {
        let fixture = try await openFixedPage()
        defer { fixture.close() }
        let webView = fixture.webView
        _ = try await webView.evaluateJavaScript("""
            document.querySelector('#user').value = 'fixture-user';
            document.querySelector('#pass').value = 'fixture-password';
            document.querySelector('form').requestSubmit();
            """)
        try await waitUntil { fixture.session.passwordSavePrompt != nil }
        let prompt = try XCTUnwrap(fixture.session.passwordSavePrompt)
        XCTAssertEqual(prompt.domain, "https://login.example.test")
        XCTAssertTrue(fixture.store.all().isEmpty, "Only the native confirmation should save")
        fixture.session.resolvePasswordSave(.save, id: prompt.id)
        XCTAssertEqual(fixture.store.all().map(\.username), ["fixture-user"])
        XCTAssertTrue(WebCredentialStore(workspace: fixture.workspace, profileID: fixture.id).all().isEmpty)

        try await load(webView, url: login.appendingPathComponent("again"))
        _ = try await webView.evaluateJavaScript("""
            const user = document.querySelector('#user');
            user.style.width = '260px';
            user.focus();
            """)
        try await waitUntil { try await webView.evaluateJavaScript(self.popupIsVisible) as? Bool == true }
        let valuesBeforeSelection = try await webView.evaluateJavaScript("""
            document.querySelector('#user').dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowDown', bubbles: true }));
            document.querySelector('#user').dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
            [document.querySelector('#pass').value, document.getElementById('__safarier_autofill_container').shadowRoot === null];
            """) as? [Any]
        XCTAssertEqual(valuesBeforeSelection?.first as? String, "", "A page script must not select a saved password")
        XCTAssertEqual(valuesBeforeSelection?.last as? Bool, true, "The account menu is isolated from page JavaScript")

        fixture.window.makeFirstResponder(webView)
        let rect = try await webView.evaluateJavaScript("""
            (() => {
                const input = document.querySelector('#user').getBoundingClientRect();
                const popup = document.getElementById('__safarier_autofill_container').getBoundingClientRect();
                return [popup.left, popup.top, popup.width, input.left, input.bottom, input.width];
            })()
            """) as? [Double]
        let bounds = try XCTUnwrap(rect)
        XCTAssertEqual(bounds[0], bounds[3], accuracy: 1, "The menu aligns with the input")
        XCTAssertEqual(bounds[1], bounds[4] + 4, accuracy: 1, "The menu opens below the input")
        XCTAssertEqual(bounds[2], bounds[5], accuracy: 1, "The menu matches the width of the input")
        let clickY = bounds[1] + 48
        let local = NSPoint(x: bounds[0] + 30, y: webView.isFlipped ? clickY : webView.bounds.height - clickY)
        let windowPoint = webView.convert(local, to: nil)
        for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: windowPoint, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: fixture.window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { webView.mouseDown(with: event) }
            else { webView.mouseUp(with: event) }
        }
        try await waitUntil { try await webView.evaluateJavaScript("document.querySelector('#pass').value") as? String == "fixture-password" }
        let submitted = try await webView.evaluateJavaScript("window.submits") as? Int
        let username = try await webView.evaluateJavaScript("document.querySelector('#user').value") as? String
        XCTAssertEqual(username, "fixture-user")
        XCTAssertEqual(submitted, 0)
    }

    func testSavedAccountsStayWithTheirFixedPageAndExactOrigin() async throws {
        let fixture = try await openFixedPage()
        defer { fixture.close() }
        try fixture.store.save(domain: "https://login.example.test", username: "only-here", password: "fixture-password")
        let other = try await openFixedPage(workspace: fixture.workspace)
        defer { other.close() }

        for target in [
            URL(string: "https://sub.login.example.test/form")!,
            URL(string: "https://login.example.test:9443/form")!,
            URL(string: "http://login.example.test/form")!,
        ] {
            try await load(fixture.webView, url: target)
            try await assertNoOptions(fixture.webView)
        }
        try await assertNoOptions(other.webView)

        try await load(fixture.webView, url: login)
        _ = try await fixture.webView.evaluateJavaScript("document.querySelector('#user').focus()")
        try await waitUntil { try await fixture.webView.evaluateJavaScript(self.popupIsVisible) as? Bool == true }
    }

    func testBrowserAutofillCommandFillsOnlyTheMatchingOrigin() async throws {
        let fixture = try await openFixedPage()
        defer { fixture.close() }
        let tab = try XCTUnwrap(fixture.session.browser?.selectedEmbeddedTab)
        try fixture.store.save(domain: "https://login.example.test", username: "fixture-user", password: "fixture-password")

        _ = try await fixture.webView.evaluateJavaScript("""
            (() => {
                const input = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value');
                Object.defineProperty(HTMLInputElement.prototype, 'value', {
                    ...input,
                    set(value) { window.pageAutofillCalled = true; input.set.call(this, value); }
                });
                return true;
            })();
            """)
        tab.autofillCurrentPage(nil)
        try await waitUntil {
            try await fixture.webView.evaluateJavaScript("document.querySelector('#pass').value") as? String == "fixture-password"
        }
        let result = try await fixture.webView.evaluateJavaScript("""
            document.querySelector('#user').value === 'fixture-user' && window.submits === 0 && !window.pageAutofillCalled
            """) as? Bool
        XCTAssertEqual(result, true)

        try await load(fixture.webView, url: URL(string: "https://login.example.test:9443/form")!)
        tab.autofillMatchingCredentialsIfAvailable(force: true)
        let password = try await fixture.webView.evaluateJavaScript("document.querySelector('#pass').value") as? String
        XCTAssertEqual(password, "")
    }

    private func assertNoOptions(_ webView: WKWebView) async throws {
        _ = try await webView.evaluateJavaScript("document.querySelector('#user').focus()")
        try await Task.sleep(for: .milliseconds(100))
        let visible = try await webView.evaluateJavaScript(popupIsVisible) as? Bool
        XCTAssertEqual(visible, false)
    }

    private struct Fixture {
        let ownedRoot: URL?
        let workspace: SafarierWorkspace
        let id: UUID
        let session: ManagerCustomPageSession
        let window: NSWindow
        let webView: WKWebView
        let store: WebCredentialStore

        @MainActor func close() {
            session.close()
            window.close()
            if let ownedRoot { try? FileManager.default.removeItem(at: ownedRoot) }
        }
    }

    private func openFixedPage(workspace: SafarierWorkspace? = nil) async throws -> Fixture {
        _ = NSApplication.shared
        let root = workspace == nil ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) : nil
        let workspace = try workspace ?? SafarierWorkspace(root: XCTUnwrap(root))
        let page = CustomBrowserPage(name: "Login", url: login)
        let session = ManagerCustomPageSession(
            page: page,
            binding: .proxy(ProxySettings(name: "Fixture", kind: .httpConnect, host: "127.0.0.1", port: 1)),
            workspace: workspace
        )
        session.start()
        try await waitUntil { session.webView != nil || session.errorText != nil }
        let webView = try XCTUnwrap(session.webView, session.errorText ?? "Failed to create fixed page")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 250),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSHostingView(rootView: ManagerCustomPageView(session: session))
        window.contentView = content
        let fixture = Fixture(ownedRoot: root, workspace: workspace, id: page.id, session: session,
                              window: window, webView: webView,
                              store: WebCredentialStore(workspace: workspace, profileID: page.id, scope: .managerCustomPage))
        do {
            try await waitUntil {
                content.layoutSubtreeIfNeeded()
                return webView.isDescendant(of: content)
            }
            try await load(webView, url: login)
            return fixture
        } catch {
            fixture.close()
            throw error
        }
    }

    private func load(_ webView: WKWebView, url: URL) async throws {
        webView.loadSimulatedRequest(URLRequest(url: url), responseHTML: form)
        try await waitUntil { webView.url == url && webView.title == "Login fixture" && !webView.isLoading }
    }

    private func waitUntil(_ condition: () async throws -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while ContinuousClock.now < deadline {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for the WebKit fixture", file: file, line: line)
        throw CocoaError(.userCancelled)
    }
}
