import XCTest
import SafarierCore
@testable import Safarier

#if SAFARIER_BOUND_LOCAL_CANDIDATE && SAFARIER_NATIVE_INPUT_POLICY_TESTS
import AppKit
import WebKit
#endif

final class NativePageInputTests: XCTestCase {
    #if SAFARIER_BOUND_LOCAL_CANDIDATE && SAFARIER_NATIVE_INPUT_POLICY_TESTS && !SAFARIER_WHEEL_OBSERVER_PROBE
    @MainActor func testRegisteredScrollAndKeysReachPageAndRelease() async throws {
        _ = NSApplication.shared
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = BrowserWebView(frame: NSRect(x: 0, y: 0, width: 500, height: 400), configuration: configuration)
        let window = NonActivatingBrowserWindow(contentRect: webView.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = webView
        window.ignoresMouseEvents = true
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.orderBack(nil)
        defer { window.orderOut(nil); webView.stopLoading() }
        let lease = RegisteredPresentationLease(window: window)
        XCTAssertTrue(lease.acquire())
        XCTAssertTrue(lease.present())
        webView.loadHTMLString("""
        <title>Registered input</title><textarea id="editor"></textarea>
        <div id="pane" style="position:fixed;left:100px;top:100px;width:200px;height:180px;overflow:auto">
        <div style="height:2000px">Scroll here</div></div>
        <script>
        window.keys = []; window.wheels = 0;
        document.addEventListener('keydown', e => {keys.push((e.shiftKey ? 'Shift+' : '') + e.key); e.preventDefault()});
        pane.addEventListener('wheel', () => wheels++);
        </script>
        """, baseURL: nil)
        func waitFor(_ condition: () async throws -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(5)
            while ContinuousClock.now < deadline {
                if try await condition() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTFail("WebKit did not show the expected input effect")
        }
        try await waitFor { !webView.isLoading && webView.title == "Registered input" }
        let input = NativePageInput.unstartedRegisteredInputForPolicyTest(webView: webView, window: window)
        input.registeredTargetValidator = { true }
        input.beginRegisteredActivityForPolicyTest()
        defer { input.closeActivity() }
        try await input.waitUntilReady()
        XCTAssertTrue(window.makeFirstResponder(webView))
        _ = try await webView.evaluateJavaScript("editor.focus()")
        _ = try await input.perform(.insertText("草稿 42"), viewVersion: 1)
        _ = try await input.perform(.key(name: .left, shift: true), viewVersion: 1)
        _ = try await input.perform(.key(name: .enter, shift: false), viewVersion: 1)
        try await waitFor { try await webView.evaluateJavaScript("keys.length >= 2") as? Bool == true }
        let keys = try await webView.evaluateJavaScript("keys")
        XCTAssertEqual(keys as? [String], ["Shift+ArrowLeft", "Enter"])
        let draft = try await webView.evaluateJavaScript("editor.value")
        XCTAssertEqual(draft as? String, "草稿 42")
        let point = ViewportPoint(x: 180, y: 160)
        _ = try await input.perform(.scroll(point: point, viewVersion: 1, deltaX: 0, deltaY: -160), viewVersion: 1)
        try await waitFor { try await webView.evaluateJavaScript("pane.scrollTop > 0 && wheels === 1") as? Bool == true }
        _ = try await input.perform(.scroll(point: point, viewVersion: 1, deltaX: 0, deltaY: 160), viewVersion: 1)
        try await input.drain()
        input.closeActivity()
        try await input.waitUntilClosed()
        XCTAssertFalse(input.requiresOwnedTargetDestruction)
        XCTAssertTrue(lease.restore(inputDrained: input.activityClosed && !input.requiresOwnedTargetDestruction))
        try await waitFor { try await webView.evaluateJavaScript("pane.scrollTop === 0 && wheels === 2") as? Bool == true }
    }

    @MainActor func testRegisteredScrollRequiresLiveTarget() async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        let webView = BrowserWebView(frame: .zero, configuration: WKWebViewConfiguration())
        let input = NativePageInput.unstartedRegisteredInputForPolicyTest(webView: webView, window: window)
        let action = AutomationAction.scroll(point: ViewportPoint(x: 1, y: 1), viewVersion: 1, deltaX: 0, deltaY: 1)
        do {
            _ = try await input.perform(action, viewVersion: 1)
            XCTFail("unstarted input accepted a scroll")
        } catch {
            XCTAssertEqual(error as? AutomationError, AutomationError(code: .targetChanged))
        }
        XCTAssertNil(input.activityLease)
        XCTAssertFalse(input.activityClosed)
        XCTAssertFalse(input.requiresOwnedTargetDestruction)
        XCTAssertEqual(input.buttonMask, 0)
        do {
            _ = try await input.perform(.move(point: ViewportPoint(x: 1, y: 1), viewVersion: 1), viewVersion: 1)
            XCTFail("an unstarted input must fail existing target checks")
        } catch {
            XCTAssertEqual(error as? AutomationError, AutomationError(code: .targetChanged))
        }
    }
    @MainActor func testDirectRegisteredScrollRequiresPresentationLease() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        let webView = BrowserWebView(frame: .zero, configuration: WKWebViewConfiguration())
        let input = NativePageInput.unstartedRegisteredInputForPolicyTest(webView: webView, window: window)
        input.scroll(1, 1, delta: 1)
        XCTAssertEqual(input.policyTestFailure, "registered presentation lease changed")
        XCTAssertFalse(input.policyTestUncertainDispatch)
        XCTAssertNil(input.activityLease)
        XCTAssertEqual(input.buttonMask, 0)
    }

    @MainActor func testRegisteredNativeMoveChecksGenerationBeforeDispatch() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        let webView = BrowserWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 120), configuration: WKWebViewConfiguration())
        let input = NativePageInput.unstartedRegisteredInputForPolicyTest(webView: webView, window: window)
        var validations = 0
        input.registeredTargetValidator = { validations += 1; return false }
        input.move(1, 1)
        XCTAssertEqual(validations, 1)
        XCTAssertEqual(input.policyTestFailure, "registered presentation lease changed")
        XCTAssertFalse(input.policyTestUncertainDispatch)
        XCTAssertNil(input.activityLease)
    }
    #endif
    #if SAFARIER_BOUND_LOCAL_CANDIDATE && SAFARIER_NATIVE_INPUT_POLICY_TESTS && SAFARIER_WHEEL_OBSERVER_PROBE
    @MainActor func testDedicatedWheelProbeKeepsExistingTargetPreflight() async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        let webView = BrowserWebView(frame: .zero, configuration: WKWebViewConfiguration())
        let input = NativePageInput.unstartedRegisteredInputForPolicyTest(webView: webView, window: window)
        let action = AutomationAction.scroll(point: ViewportPoint(x: 1, y: 1), viewVersion: 1, deltaX: 0, deltaY: 1)
        do {
            _ = try await input.perform(action, viewVersion: 1)
            XCTFail("an unstarted probe must fail existing target checks")
        } catch {
            XCTAssertEqual(error as? AutomationError, AutomationError(code: .targetChanged))
        }
        XCTAssertNil(input.activityLease)
    }
    #endif
    @MainActor func testShippingAdmissionIsUnavailableWithoutWebKitConstruction() {
        XCTAssertFalse(NativePageInput.shippingAdmissionAvailable)
        XCTAssertThrowsError(try NativePageInput.requireShippingAdmission()) {
            XCTAssertEqual($0 as? AutomationError, AutomationError(code: .uiPolicyUnavailable))
        }
    }
}
