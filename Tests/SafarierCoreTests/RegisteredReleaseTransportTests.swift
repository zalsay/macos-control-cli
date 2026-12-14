#if SAFARIER_CONTROL_TESTING
import Foundation
import XCTest
@testable import SafarierCore

final class RegisteredReleaseTransportTests: XCTestCase {
    private actor WriteGate {
        private var allowed = false
        private var continuation: CheckedContinuation<Void, Never>?
        func wait() async { if !allowed { await withCheckedContinuation { continuation = $0 } } }
        func open() { allowed = true; continuation?.resume(); continuation = nil }
    }

    func testFinalReceiptArrivesBeforePostWriteButRunnerClosesOnlyAfterIt() async throws {
        let profile = UUID(), instance = UUID(), token = String(repeating: "A", count: 43)
        let target = AutomationTargetIdentity(profileID: profile, runnerInstanceID: instance, windowID: UUID(), pageID: UUID())
        let transfer = UUID(), view = AutomationViewport(viewportWidthPoints: 10, viewportHeightPoints: 10,
            pixelWidth: 10, pixelHeight: 10, scaleX: 1, scaleY: 1, pageZoom: 1, viewVersion: 1)
        // Two generations of a fixture Runner, with an identical browser identity.
        for _ in 0..<2 {
            let gate = WriteGate(), pair = try AutomationChannel.makePair()
            let runner = try AutomationChannel(adopting: pair.child)
            let server = AutomationRunnerServer(profileID: profile, runnerInstanceID: instance, channel: runner,
                idleSeconds: 2, handler: { req in
                    switch req.action {
                    case .openSession: return .success(.sessionOpened(sessionID: token, target: target, viewport: view))
                    case .commitControlRelease(let id) where id == transfer: return .success(.controlReleased(
                        ControlReleaseReceipt(target: target, transferID: transfer, inputReleased: true,
                                              artifactsCleaned: true, browserRetained: true, manualInteractionEnabled: true)))
                    default: return .failure(AutomationError(code: .invalidRequest))
                    }
                }, shutdown: {})
            await server.testRegisteredReleaseWriteGate { await gate.wait() }
            let serving = Task { await server.serve() }
            defer { serving.cancel(); pair.parent.close(); Task { await gate.open() } }
            let challenge = try AutomationHandshakeCodec.makeChallenge(profileID: profile, nonce: token)
            try await pair.parent.send(challenge)
            let hello = try await read(pair.parent)
            let ready = try AutomationHandshakeCodec.readResponse(hello, expectedProfileID: profile, expectedNonce: token, expectedPID: getpid())
            XCTAssertEqual(ready.runnerInstanceID, instance)
            let open = AutomationRequest(version: 1, requestID: UUID(), sessionID: nil, action: .openSession(profileID: profile))
            try await pair.parent.send(AutomationCodec.encodeRequest(open))
            let reply = try AutomationCodec.decodeReply(await read(pair.parent))
            XCTAssertEqual(reply.outcome, .success(.sessionOpened(sessionID: token, target: target, viewport: view)))
            let commit = AutomationRequest(version: 1, requestID: UUID(), sessionID: token, action: .commitControlRelease(transferID: transfer))
            try await pair.parent.send(AutomationCodec.encodeRequest(commit))
            let receipt = try AutomationCodec.decodeReply(await read(pair.parent))
            guard case .success(.controlReleased(let released)) = receipt.outcome else { return XCTFail("missing release receipt") }
            XCTAssertEqual(released.target, target)
            XCTAssertFalse(try pair.parent.observedDisconnect(), "reply arrived while the server's post-write check was held")
            await gate.open()
            let eof = try await AutomationChannelDeadline.run(channel: pair.parent, seconds: 2) { try await pair.parent.receive() }
            XCTAssertNil(eof, "Runner must end its own generation without Manager closing first")
            let status = await serving.value
            XCTAssertEqual(status, 0)
        }
    }

    private func read(_ channel: AutomationChannel) async throws -> Data {
        let result = try await AutomationChannelDeadline.run(channel: channel, seconds: 2) { try await channel.receive() }
        return try XCTUnwrap(result)
    }
}
#endif
