#if SAFARIER_BOUND_LOCAL_CANDIDATE && SAFARIER_REGISTERED_TAB_TESTS
import AppKit
import WebKit
import XCTest
import SafarierCore
@testable import SafarierWebKit
@testable import Safarier

@MainActor
final class RegisteredWindowAdmissionTests: XCTestCase {
    private func makeInteractiveSession(_ name: String) -> BrowserSession {
        let output = WebViewConfigurationFactory.Output(configuration: WKWebViewConfiguration(), report: PrivacyCapabilityReport(), executionPolicy: .interactive)
        return BrowserSession(profile: Profile(name: name, mode: .ephemeral), output: output, outboundDescription: "offline", diagnostics: SPIDiagnostics())
    }

    func testFocusedFieldEditorDoesNotBlockRegisteredAdmission() throws {
        _ = NSApplication.shared
        let session = makeInteractiveSession("admission-field-editor")
        let controller = session.makeRegisteredTestController()
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        editor.isFieldEditor = true
        controller.window.contentView?.addSubview(editor)
        XCTAssertTrue(controller.window.makeFirstResponder(editor))
        XCTAssertTrue(controller.window.firstResponder === editor)
        XCTAssertNoThrow(try controller.validateRegisteredAdmission())
    }

    func testAgentTabLimitLeavesManualCreationUnrestricted() async throws {
        _ = NSApplication.shared
        let session = makeInteractiveSession("admission-tab-limit")
        let controllers = (0..<BrowserSession.agentTabLimit).map { _ in session.makeRegisteredTestController() }
        let first = try XCTUnwrap(controllers.first)
        let windows = controllers.map { $0.window }
        for window in windows.dropFirst() { first.window.addTabbedWindow(window, ordered: .above) }
        let group = try XCTUnwrap(first.window.tabGroup)
        group.selectedWindow = first.window
        let monitor = try XCTUnwrap(RegisteredTabMonitor(
            group: group,
            windows: controllers.map { ($0.window, $0.registeredWindowID) },
            onInvalidated: {}
        ))
        session.setRegisteredPolicyTestTarget(first, monitor: monitor)

        var blockedRequest: BackgroundUIRequest?
        session.onAutomationUIBlocked = { blockedRequest = $0 }
        let agentTab = await session.withAgentInput {
            session.openTabForAutomation(in: first, url: nil)
        }
        XCTAssertNil(agentTab)
        XCTAssertEqual(session.openControllers.count, BrowserSession.agentTabLimit)
        XCTAssertEqual(blockedRequest, .openTab)

        first.newTab(nil)
        XCTAssertEqual(session.openControllers.count, BrowserSession.agentTabLimit + 1)
        for controller in session.openControllers { controller.window.close() }
    }
}
#endif
