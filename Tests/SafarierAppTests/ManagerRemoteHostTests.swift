import Darwin
import XCTest
import SafarierCore
@testable import Safarier

final class ManagerRemoteHostTests: XCTestCase {
    #if SAFARIER_CONTROL_TESTING
    private func makePrivateRuntimeDirectory() throws -> URL {
        let url = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent(".safarier-host-test-\(UUID().uuidString.lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return url
    }

    private func bindControlSocket(in runtimeURL: URL, listen: Bool) throws -> (socketPath: String, fd: Int32?) {
        let socketPath = runtimeURL.appendingPathComponent("control.sock").path
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(socketPath.utf8) + [0]
        XCTAssertLessThanOrEqual(bytes.count, MemoryLayout.size(ofValue: addr.sun_path))
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in raw.copyBytes(from: bytes) }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bound, 0, "bind failed errno=\(errno)")
        XCTAssertEqual(Darwin.chmod(socketPath, 0o600), 0, "chmod failed errno=\(errno)")
        if listen {
            XCTAssertEqual(Darwin.listen(fd, 4), 0, "listen failed errno=\(errno)")
            return (socketPath, fd)
        }
        Darwin.close(fd)
        return (socketPath, nil)
    }

    @MainActor
    func testFinishForcedExitWaitsForKilledOwnedDaemonAndCleansStaleSocket() async throws {
        let runtimeURL = try makePrivateRuntimeDirectory()
        defer { try? FileManager.default.removeItem(at: runtimeURL) }

        for _ in 0..<20 {
            let service = ManagerHostDaemonService()
            let (socketPath, _) = try bindControlSocket(in: runtimeURL, listen: false)
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/sleep")
            proc.arguments = ["60"]
            try proc.run()
            service.installTestOwnedLocalDaemon(process: proc, runtimePath: runtimeURL.path)

            Darwin.kill(proc.processIdentifier, SIGKILL)
            try await service.finishForcedExit()

            XCTAssertFalse(service.hasOwnedChildren)
            XCTAssertFalse(service.needsTerminationCheck)
            XCTAssertFalse(FileManager.default.fileExists(atPath: socketPath))
        }
    }

    @MainActor
    func testExplicitExitCleansStaleSocketOfAlreadyExitedOwnedDaemon() async throws {
        let runtimeURL = try makePrivateRuntimeDirectory()
        defer { try? FileManager.default.removeItem(at: runtimeURL) }

        let service = ManagerHostDaemonService()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try proc.run()
        proc.waitUntilExit()

        let (socketPath, _) = try bindControlSocket(in: runtimeURL, listen: false)
        service.installTestOwnedLocalDaemon(process: proc, runtimePath: runtimeURL.path)

        try await service.stopBackendsForExplicitExit(approved: [])
        XCTAssertFalse(service.hasOwnedChildren)
        XCTAssertFalse(FileManager.default.fileExists(atPath: socketPath))
    }

    @MainActor
    func testExplicitExitRefusesActiveReplacementSocketOfExitedOwnedDaemon() async throws {
        let runtimeURL = try makePrivateRuntimeDirectory()
        defer { try? FileManager.default.removeItem(at: runtimeURL) }

        let service = ManagerHostDaemonService()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try proc.run()
        proc.waitUntilExit()

        let (socketPath, listenFD) = try bindControlSocket(in: runtimeURL, listen: true)
        defer { if let listenFD { Darwin.close(listenFD) } }
        service.installTestOwnedLocalDaemon(process: proc, runtimePath: runtimeURL.path)

        do {
            try await service.stopBackendsForExplicitExit(approved: [])
            XCTFail("Expected explicit exit to fail closed on active replacement socket")
        } catch {}
        XCTAssertTrue(service.hasOwnedChildren)
        XCTAssertTrue(FileManager.default.fileExists(atPath: socketPath))

        do {
            try await service.stopOwnedChildrenForTermination()
            XCTFail("Expected termination stop to fail closed on active replacement socket")
        } catch {}
        XCTAssertTrue(service.hasOwnedChildren)
        XCTAssertTrue(FileManager.default.fileExists(atPath: socketPath))
    }

    @MainActor
    func testExplicitExitPromptBlocksAutomaticLocalDaemonStartup() async throws {
        let service = ManagerHostDaemonService()
        let allowed = Profile(name: "allowed", mode: .ephemeral, allowsAgentAccess: true)
        var starts = 0
        service.testLocalStartup = { starts += 1 }

        service.setExplicitExitPromptActive(true)
        service.scheduleLocalDaemon(for: allowed)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(starts, 0)
        XCTAssertFalse(service.needsTerminationCheck)

        service.resumeAfterCancelledExplicitExit()
        service.scheduleLocalDaemon(for: allowed)
        XCTAssertTrue(service.needsTerminationCheck)
        for _ in 0..<50 where service.needsTerminationCheck {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(starts, 1)
        XCTAssertFalse(service.needsTerminationCheck)
    }

    @MainActor
    func testLocalDaemonStartupCoalescesAndSharesTerminationGate() async throws {
        let service = ManagerHostDaemonService()
        let allowed = Profile(name: "allowed", mode: .ephemeral, allowsAgentAccess: true)
        let denied = Profile(name: "denied", mode: .ephemeral, allowsAgentAccess: false)
        var starts = 0
        var finish: CheckedContinuation<Void, Never>?
        service.testLocalStartup = {
            starts += 1
            await withCheckedContinuation { finish = $0 }
        }

        service.scheduleLocalDaemon(for: denied)
        XCTAssertFalse(service.needsTerminationCheck)
        service.scheduleLocalDaemon(for: allowed)
        XCTAssertTrue(service.needsTerminationCheck, "launch must reserve the gate synchronously")
        service.scheduleLocalDaemon(for: allowed)
        for _ in 0..<20 where finish == nil { await Task.yield() }
        let complete = try XCTUnwrap(finish)
        service.scheduleLocalDaemon(for: allowed)
        XCTAssertEqual(starts, 1)
        var didStop = false
        let stopping = Task { @MainActor in
            try await service.stopOwnedChildrenForTermination()
            didStop = true
        }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertFalse(didStop, "termination must wait for an admitted startup")
        complete.resume()
        try await stopping.value
        XCTAssertTrue(didStop)
        XCTAssertFalse(service.needsTerminationCheck)
        service.scheduleLocalDaemon(for: allowed)
        XCTAssertFalse(service.needsTerminationCheck, "termination must reject new startup")
        XCTAssertEqual(starts, 1)
    }
    #endif

    func testHostCommandsUseDedicatedRuntimeForTheSelectedProfile() {
        let first = UUID(uuidString: "A1234567-89AB-CDEF-0123-456789ABCDEF")!
        let second = UUID(uuidString: "B1234567-89AB-CDEF-0123-456789ABCDEF")!
        let app = "/Applications/Safarier.app"

        let start = ManagerHostDaemonService.arguments(for: .start, applicationPath: app, profileID: first)
        let status = ManagerHostDaemonService.arguments(for: .status, applicationPath: app, profileID: second)
        let stop = ManagerHostDaemonService.arguments(for: .stop, applicationPath: app, profileID: first)

        XCTAssertEqual(start, ["control", "daemon", "serve", "--app", app, "--runtime", RemoteHostRuntime.path(for: first)])
        XCTAssertEqual(status, ["control", "status", "--app", app, "--runtime", RemoteHostRuntime.path(for: second)])
        XCTAssertEqual(stop, ["control", "daemon", "stop", "--app", app, "--runtime", RemoteHostRuntime.path(for: first)])
        XCTAssertNotEqual(start.last, status.last, "不同 profile 必须使用隔离的 runtime")
    }

    func testRevokingAgentAccessBlocksStartButKeepsStatusAndStopAvailable() {
        let allowed = Profile(name: "allowed", mode: .ephemeral, allowsAgentAccess: true)
        let revoked = Profile(name: "revoked", mode: .ephemeral, allowsAgentAccess: false)

        XCTAssertTrue(ManagerHostMenuPolicy.enabled(.start, profile: allowed, busy: false))
        XCTAssertFalse(ManagerHostMenuPolicy.enabled(.start, profile: revoked, busy: false))
        XCTAssertTrue(ManagerHostMenuPolicy.enabled(.status, profile: revoked, busy: false))
        XCTAssertTrue(ManagerHostMenuPolicy.enabled(.stop, profile: revoked, busy: false))
        XCTAssertFalse(ManagerHostMenuPolicy.enabled(.status, profile: allowed, busy: true))
        XCTAssertFalse(ManagerHostMenuPolicy.enabled(.status, profile: nil, busy: false))
    }
}
