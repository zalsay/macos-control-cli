import Foundation
import XCTest
@testable import SafarierCore

final class CustomBrowserPageTests: XCTestCase {
    func testIndependentRepositoryAndStableBrowserIdentityAcrossEdits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = SafarierWorkspace(root: root)
        let ordinary = Profile(name: "Existing environment", mode: .persistent)
        try workspace.profiles.insert(ordinary)
        let profileFile = root.appendingPathComponent("profiles.json")
        let originalProfiles = try Data(contentsOf: profileFile)
        let subscription = UUID()
        var page = CustomBrowserPage(name: "Example", url: URL(string: "https://example.com")!, subscriptionID: subscription, nodeName: "Node A")
        try workspace.customPages.insert(page)
        XCTAssertEqual(try workspace.customPages.all(), [page])
        XCTAssertNil(try workspace.profiles.record(id: page.id))
        XCTAssertEqual(try workspace.customPages.record(id: page.id)?.browserProfile, page.browserProfile)
        XCTAssertEqual(page.browserProfile.mode, .persistent)
        XCTAssertEqual(page.browserProfile.subscriptionID, subscription)
        XCTAssertFalse(page.browserProfile.allowsAgentAccess)
        let originalID = page.id
        page.url = URL(string: "https://example.org")!
        page.nodeName = "Node B"
        try workspace.customPages.update(page)
        let profile = try XCTUnwrap(workspace.customPages.record(id: originalID)?.browserProfile)
        XCTAssertEqual(profile.id, originalID)
        XCTAssertEqual(profile.startURL, page.url)
        XCTAssertEqual(profile.nodeName, "Node B")
        let sessionFile = workspace.sessionsDirectory.appendingPathComponent("fixture")
        try FileManager.default.createDirectory(at: workspace.sessionsDirectory, withIntermediateDirectories: true)
        try Data([1]).write(to: sessionFile)
        try workspace.customPages.delete(id: originalID)
        XCTAssertTrue(try workspace.customPages.all().isEmpty)
        XCTAssertEqual(try Data(contentsOf: sessionFile), Data([1]))
        XCTAssertEqual(try Data(contentsOf: profileFile), originalProfiles)
    }

    func testRejectsInvalidURLAndConflictingOutbound() throws {
        for invalid in ["file:///tmp/test", "https:/no-host"] {
            XCTAssertThrowsError(try CustomBrowserPage(name: "Example", url: URL(string: invalid)!).validate())
        }
        let url = URL(string: "https://example.com")!
        XCTAssertThrowsError(try CustomBrowserPage(name: "Example", url: url, proxyID: UUID(), subscriptionID: UUID(), nodeName: "Node").validate())
        XCTAssertThrowsError(try CustomBrowserPage(name: "Example", url: url, subscriptionID: UUID()).validate())
        XCTAssertNoThrow(try CustomBrowserPage(name: "Example", url: url, proxyID: UUID()).validate())
        XCTAssertThrowsError(try CustomBrowserPage(name: "Example", url: url, proxyID: UUID(), useSystemProxy: true).validate())
        XCTAssertThrowsError(try CustomBrowserPage(name: "Example", url: url, subscriptionID: UUID(), nodeName: "Node", useSystemProxy: true).validate())
    }
}
