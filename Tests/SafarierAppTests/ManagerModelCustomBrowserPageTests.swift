import AppKit
import Foundation
import Network
import SwiftUI
import WebKit
import XCTest
import SafarierCore
import SafarierNetwork
@testable import Safarier

final class ManagerModelCustomBrowserPageTests: XCTestCase {
    @MainActor
    func testManagerBookmarksPersistWhenBrowserSettingsAreFirstSaved() async throws {
        guard FileManager.default.isExecutableFile(atPath: ProxyCoreEngine.mihomo.defaultExecutableURL.path) else {
            throw XCTSkip("Default direct route requires mihomo")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = NSApplication.shared
        let workspace = SafarierWorkspace(root: root)
        let manager = ManagerModel(workspace: workspace)
        defer { manager.closeBrowserSession() }
        manager.openBrowser()
        let original = try XCTUnwrap(manager.browserSession)
        var deadline = ContinuousClock.now + .seconds(6)
        while original.browser == nil, original.errorText == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        let store = try XCTUnwrap(original.browser?.bookmarkStore, original.errorText ?? "No browser bookmark store")
        let empty = try store.load()
        let bookmark = try Bookmark(title: "Manager fixture", url: XCTUnwrap(URL(string: "https://example.test")))
        let saved = try store.save([bookmark], expectedRevision: empty.revision)

        let settings = CustomBrowserPage(id: manager.defaultBrowserProfileID, name: "浏览器", url: nil, useSystemProxy: true)
        try manager.saveCustomPage(settings, isNew: true)
        let changed = try XCTUnwrap(manager.browserSession)
        deadline = ContinuousClock.now + .seconds(6)
        while changed.browser == nil, changed.errorText == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let reopenedStore = try XCTUnwrap(changed.browser?.bookmarkStore, changed.errorText ?? "No reopened browser bookmark store")
        XCTAssertEqual(try reopenedStore.load(), saved)

        XCTAssertNil(try workspace.profiles.record(id: settings.id))
        let profileStore = BookmarkStore(workspace: workspace, profileID: settings.id)
        XCTAssertThrowsError(try profileStore.load()) { error in
            guard case BookmarkStore.Error.profileMissing = error else { return XCTFail("Expected missing Runner profile") }
        }
        try workspace.profiles.insert(Profile(id: settings.id, name: "Runner fixture", mode: .persistent))
        XCTAssertTrue(try profileStore.load().items.isEmpty)
    }

    @MainActor
    func testSwitchingFromDirectToSystemProxyClearsOverrideAndRestoresTabs() async throws {
        guard FileManager.default.isExecutableFile(atPath: ProxyCoreEngine.mihomo.defaultExecutableURL.path) else {
            throw XCTSkip("Default direct route requires mihomo")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = NSApplication.shared
        let workspace = SafarierWorkspace(root: root)
        let manager = ManagerModel(workspace: workspace)
        defer { manager.closeBrowserSession() }
        manager.openBrowser()

        let original = try XCTUnwrap(manager.browserSession)
        var deadline = ContinuousClock.now + .seconds(6)
        while original.browser == nil, original.errorText == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let originalBrowser = try XCTUnwrap(original.browser, original.errorText ?? "Browser did not open")
        XCTAssertEqual(originalBrowser.configuration.websiteDataStore.proxyConfigurations.count, 1)
        let url = URL(string: "https://example.invalid/restored")!
        originalBrowser.openTab(in: originalBrowser.selectedEmbeddedTab, url: url)

        let settings = CustomBrowserPage(id: manager.defaultBrowserProfileID, name: "浏览器", url: nil, useSystemProxy: true)
        try manager.saveCustomPage(settings, isNew: true)

        let changed = try XCTUnwrap(manager.browserSession)
        XCTAssertNotIdentical(changed, original)
        deadline = ContinuousClock.now + .seconds(6)
        while changed.browser == nil, changed.errorText == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let browser = try XCTUnwrap(changed.browser, changed.errorText ?? "Browser did not switch to the system proxy")
        XCTAssertEqual(browser.configuration.websiteDataStore.identifier, settings.id)
        XCTAssertTrue(browser.configuration.websiteDataStore.proxyConfigurations.isEmpty)
        XCTAssertEqual(browser.openControllers.map(\.displayURL), [nil, url])
        XCTAssertEqual(browser.selectedEmbeddedTab?.displayURL, url)
        XCTAssertEqual(ManagerModel(workspace: workspace).browserStartPage, settings)
    }

    @MainActor
    func testSavingNetworkExitWithoutStartURLReopensTheSameBrowserTabs() async throws {
        guard FileManager.default.isExecutableFile(atPath: ProxyCoreEngine.mihomo.defaultExecutableURL.path) else {
            throw XCTSkip("Default direct route requires mihomo")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = NSApplication.shared
        let workspace = SafarierWorkspace(root: root)
        let manager = ManagerModel(workspace: workspace)
        defer { manager.closeBrowserSession() }

        manager.openBrowser()
        let original = try XCTUnwrap(manager.browserSession)
        var deadline = ContinuousClock.now + .seconds(6)
        while original.browser == nil, original.errorText == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let originalBrowser = try XCTUnwrap(original.browser, original.errorText ?? "Browser did not open")
        let url = URL(string: "https://example.invalid/restored")!
        originalBrowser.openTab(in: originalBrowser.selectedEmbeddedTab, url: url)

        let proxy = ProxySettings(name: "Local test proxy", kind: .httpConnect, host: "127.0.0.1", port: 1)
        try workspace.proxies.insert(proxy)
        let settings = CustomBrowserPage(id: manager.defaultBrowserProfileID, name: "浏览器", url: nil, proxyID: proxy.id)
        try manager.saveCustomPage(settings, isNew: true)
        let changed = try XCTUnwrap(manager.browserSession)
        XCTAssertNotIdentical(changed, original)
        deadline = ContinuousClock.now + .seconds(6)
        while changed.browser == nil, changed.errorText == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let browser = try XCTUnwrap(changed.browser, changed.errorText ?? "Browser did not switch its network exit")
        XCTAssertNil(browser.profile.startURL)
        XCTAssertEqual(browser.profile.id, originalBrowser.profile.id)
        XCTAssertEqual(browser.profile.proxyID, proxy.id)
        XCTAssertEqual(browser.openControllers.map(\.displayURL), [nil, url])
        XCTAssertEqual(browser.selectedEmbeddedTab?.displayURL, url)
        XCTAssertEqual(browser.configuration.websiteDataStore.identifier, originalBrowser.profile.id)
        XCTAssertEqual(browser.configuration.websiteDataStore.proxyConfigurations.count, 1)
        XCTAssertEqual(try workspace.customPages.all(), [settings])
    }

    @MainActor
    func testOpeningFixedPageSelectsManagerWebViewInsteadOfStartingRunner() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = NSApplication.shared
        let workspace = SafarierWorkspace(root: root)
        let proxy = ProxySettings(name: "Local test proxy", kind: .httpConnect, host: "127.0.0.1", port: 1)
        try workspace.proxies.insert(proxy)
        let page = CustomBrowserPage(name: "Pinned", url: URL(string: "http://example.invalid/pinned")!, proxyID: proxy.id)
        let manager = ManagerModel(workspace: workspace)
        try manager.saveCustomPage(page, isNew: true)

        manager.openBrowser()
        XCTAssertEqual(manager.selectedTab, .browser)
        XCTAssertEqual(manager.selection, .browser)
        XCTAssertEqual(manager.runState(page.id), .stopped)
        let session = try XCTUnwrap(manager.browserSession)
        let deadline = ContinuousClock.now + .seconds(3)
        while session.webView == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let view = try XCTUnwrap(session.webView)
        XCTAssertEqual(view.configuration.websiteDataStore.identifier, page.id)
        XCTAssertEqual(view.configuration.websiteDataStore.proxyConfigurations.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: workspace.runnerLogURL(for: page.id).path))

        manager.switchTab(.dsh)
        XCTAssertEqual(manager.selection, .dshWeb)
        manager.openBrowser()
        XCTAssertIdentical(manager.browserSession?.webView, view)
        manager.closeBrowserSession()
        XCTAssertNil(manager.browserSession)
    }

    @MainActor
    func testDirectPageRendersInsideManagerContent() async throws {
        guard FileManager.default.isExecutableFile(atPath: ProxyCoreEngine.mihomo.defaultExecutableURL.path) else {
            throw XCTSkip("Direct bridge requires mihomo")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = NSApplication.shared
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        defer { listener.cancel() }
        let queue = DispatchQueue(label: "safarier.fixed-page-fixture")
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, _, _ in
                let body = "<!doctype html><title>Pinned fixture</title><main>Manager content</main>"
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: queue)
        let listenDeadline = ContinuousClock.now + .seconds(3)
        while (listener.port?.rawValue ?? 0) == 0, ContinuousClock.now < listenDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let port = try XCTUnwrap(listener.port)
        XCTAssertNotEqual(port.rawValue, 0, "Listener must have a bound port")
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port.rawValue)/pinned"))
        let manager = ManagerModel(workspace: SafarierWorkspace(root: root))
        defer { manager.closeBrowserSession() }
        var page = CustomBrowserPage(name: "Test page", url: url)
        try manager.saveCustomPage(page, isNew: true)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 640),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let content = NSHostingView(rootView: SafarierAppView(model: manager, onExplicitExit: {}))
        window.contentView = content
        defer { window.contentView = nil }

        manager.openBrowser()
        let session = try XCTUnwrap(manager.browserSession)
        let deadline = ContinuousClock.now + .seconds(6)
        while session.webView?.title != "Pinned fixture", session.errorText == nil, ContinuousClock.now < deadline {
            content.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(session.errorText)
        let view = try XCTUnwrap(session.webView)
        XCTAssertEqual(view.title, "Pinned fixture")
        XCTAssertEqual(view.url, url)
        XCTAssertEqual(view.configuration.websiteDataStore.proxyConfigurations.count, 1)
        XCTAssertTrue(view.isDescendant(of: content), "The actual WKWebView must be mounted in Manager")
        func hasRunnerAddressBar(_ root: NSView) -> Bool {
            root is AddressBar || root.subviews.contains(where: hasRunnerAddressBar)
        }
        XCTAssertTrue(hasRunnerAddressBar(content), "The Manager browser must mount the Runner address bar")

        manager.switchTab(.settings)
        content.layoutSubtreeIfNeeded()
        manager.openBrowser()
        content.layoutSubtreeIfNeeded()
        XCTAssertIdentical(manager.browserSession?.webView, view)
        XCTAssertTrue(view.isDescendant(of: content))

        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .name: "pinned_fixture", .value: "kept", .domain: "127.0.0.1", .path: "/",
            .expires: Date().addingTimeInterval(3600),
        ]))
        await view.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)

        func findButton(in root: NSView, action: Selector) -> NSButton? {
            if let button = root as? NSButton, button.action == action { return button }
            return root.subviews.lazy.compactMap { findButton(in: $0, action: action) }.first
        }
        let share = try XCTUnwrap(findButton(in: content, action: NSSelectorFromString("shareEmbeddedPage:")))
        XCTAssertTrue(share.isEnabled)
        let browser = try XCTUnwrap(session.browser)
        let newTab = try XCTUnwrap(findButton(in: content, action: #selector(BrowserWindowController.newTab(_:))))
        newTab.performClick(nil)
        XCTAssertEqual(browser.openControllers.count, 2)
        let second = try XCTUnwrap(browser.selectedEmbeddedTab)
        XCTAssertNotIdentical(second.webView, view)
        XCTAssertEqual(second.webView.configuration.websiteDataStore.identifier, page.id)
        XCTAssertEqual(second.webView.configuration.websiteDataStore.proxyConfigurations.count, 1)
        let secondTabCookies = await second.webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        XCTAssertEqual(secondTabCookies.first(where: { $0.name == "pinned_fixture" })?.value, "kept")
        second.load(url.appendingPathComponent("second"))

        manager.switchTab(.settings)
        manager.openBrowser()
        XCTAssertIdentical(browser.selectedEmbeddedTab, second)
        XCTAssertEqual(browser.openControllers.count, 2)
        second.closeTab(nil)
        XCTAssertIdentical(browser.selectedEmbeddedTab?.webView, view)
        browser.selectedEmbeddedTab?.reopenClosedTab(nil)
        XCTAssertEqual(browser.openControllers.count, 2)
        XCTAssertEqual(browser.selectedEmbeddedTab?.displayURL, url.appendingPathComponent("second"))

        manager.closeBrowserSession()
        manager.openBrowser()
        let restored = try XCTUnwrap(manager.browserSession)
        let restoreDeadline = ContinuousClock.now + .seconds(6)
        while restored.browser == nil, restored.errorText == nil, ContinuousClock.now < restoreDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(restored.errorText)
        XCTAssertEqual(restored.browser?.openControllers.map(\.displayURL), [url, url.appendingPathComponent("second")])
        XCTAssertEqual(restored.browser?.selectedEmbeddedTab?.displayURL, url.appendingPathComponent("second"))

        page.url = url.appendingPathComponent("edited")
        try manager.saveCustomPage(page, isNew: false)
        let updated = try XCTUnwrap(manager.browserSession)
        let editDeadline = ContinuousClock.now + .seconds(6)
        while updated.webView?.title != "Pinned fixture", updated.errorText == nil, ContinuousClock.now < editDeadline {
            content.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        let updatedView = try XCTUnwrap(updated.webView, updated.errorText ?? "No embedded WebView after edit")
        XCTAssertNotIdentical(updatedView, view)
        XCTAssertEqual(updatedView.url, page.url)
        XCTAssertTrue(updatedView.isDescendant(of: content))
        let cookies = await updatedView.configuration.websiteDataStore.httpCookieStore.allCookies()
        XCTAssertEqual(cookies.first(where: { $0.name == "pinned_fixture" })?.value, "kept")
    }

    @MainActor
    func testSubscriptionPageKeepsItsNodeRouteInTheManagerWebView() async throws {
        guard FileManager.default.isExecutableFile(atPath: ProxyCoreEngine.singbox.defaultExecutableURL.path) else {
            throw XCTSkip("Subscription fixture requires sing-box")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = NSApplication.shared
        let workspace = SafarierWorkspace(root: root)
        let node = SubscriptionNode(name: "Local node", type: .socks, server: "127.0.0.1", serverPort: 1)
        let subscription = Subscription(name: "Fixture", url: URL(string: "https://example.invalid/sub")!, nodes: [node])
        try workspace.subscriptions.insert(subscription)
        let manager = ManagerModel(workspace: workspace)
        defer { manager.closeBrowserSession() }
        let page = CustomBrowserPage(name: "Subscription page", url: URL(string: "http://example.invalid/pinned")!,
                                     subscriptionID: subscription.id, nodeName: node.name)
        try manager.saveCustomPage(page, isNew: true)
        manager.openBrowser()
        let session = try XCTUnwrap(manager.browserSession)
        let deadline = ContinuousClock.now + .seconds(6)
        while session.webView == nil, session.errorText == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let view = try XCTUnwrap(session.webView, session.errorText ?? "No embedded WebView")
        XCTAssertEqual(view.configuration.websiteDataStore.identifier, page.id)
        XCTAssertEqual(view.configuration.websiteDataStore.proxyConfigurations.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: workspace.runnerLogURL(for: page.id).path))
    }

    @MainActor
    func testSidebarRecordsReloadIndependentlyAndMissingProxyDoesNotLaunch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = SafarierWorkspace(root: root)
        let environment = Profile(name: "Existing environment", mode: .persistent)
        try workspace.profiles.insert(environment)
        let manager = ManagerModel(workspace: workspace)
        var page = CustomBrowserPage(name: "Pinned", url: URL(string: "https://example.com")!, proxyID: UUID())
        try manager.saveCustomPage(page, isNew: true)
        XCTAssertEqual(manager.profiles, [environment])
        XCTAssertEqual(manager.customPages, [page])
        XCTAssertEqual(ManagerModel(workspace: workspace).customPages, [page])

        manager.openBrowser()
        XCTAssertNotNil(manager.browserSession?.errorText)
        XCTAssertNil(manager.browserSession?.webView)
        XCTAssertEqual(manager.runState(page.id), .stopped)

        page.url = URL(string: "https://example.org")!
        page.proxyID = nil
        try manager.saveCustomPage(page, isNew: false)
        XCTAssertEqual(manager.customPages, [page])
        try workspace.customPages.delete(id: page.id)
        manager.reload()
        XCTAssertTrue(manager.customPages.isEmpty)
        manager.closeBrowserSession()
        XCTAssertEqual(manager.profiles, [environment])
    }
}
