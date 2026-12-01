#if SAFARIER_CONTROL_TESTING
import XCTest
import SafarierCore
@testable import Safarier

final class ControlConnectConcurrencyTests: XCTestCase {
    private func viewport() -> AutomationViewport {
        AutomationViewport(viewportWidthPoints: 100, viewportHeightPoints: 100,
                           pixelWidth: 100, pixelHeight: 100, scaleX: 1, scaleY: 1,
                           pageZoom: 1, viewVersion: 1)
    }

    @MainActor
    private func send(_ broker: ControlBroker, _ operation: ControlOperation) async throws -> ControlBrokerReply {
        let (data, acknowledgement) = await broker.handle(.init(requestID: UUID(), operation: operation))
        let reply = try JSONDecoder().decode(ControlBrokerReply.self, from: data)
        if let acknowledgement { broker.acknowledgement(acknowledgement, received: true) }
        return reply
    }

    @MainActor
    func testDifferentProfilesCanOpenConcurrently() async throws {
        let first = UUID(), second = UUID()
        let (startedStream, startedContinuation) = AsyncStream<Void>.makeStream()
        let (releaseStream, releaseContinuation) = AsyncStream<Void>.makeStream()
        let broker = ControlBroker(testSender: { request in
            guard case let .openSession(profileID) = request.action else { throw AutomationError(code: .invalidRequest) }
            if profileID == first {
                startedContinuation.yield(())
                for await _ in releaseStream { break }
            }
            let target = AutomationTargetIdentity(profileID: profileID, runnerInstanceID: UUID(), windowID: UUID(), pageID: UUID())
            return AutomationReply(requestID: request.requestID,
                                    outcome: .success(.sessionOpened(sessionID: String(repeating: "A", count: 43), target: target, viewport: self.viewport())))
        })

        let firstTask = Task { @MainActor in try await self.send(broker, .connect(profileID: first)) }
        for await _ in startedStream { break }
        let secondTask = Task { @MainActor in try await self.send(broker, .connect(profileID: second)) }
        let secondReply = try await secondTask.value
        releaseContinuation.yield(())
        let firstReply = try await firstTask.value

        XCTAssertEqual(firstReply.status, "ok")
        XCTAssertEqual(secondReply.status, "ok")
    }

    @MainActor
    func testSameProfileStillSerializesConnect() async throws {
        let profile = UUID()
        let (startedStream, startedContinuation) = AsyncStream<Void>.makeStream()
        let (releaseStream, releaseContinuation) = AsyncStream<Void>.makeStream()
        let broker = ControlBroker(testSender: { request in
            guard case let .openSession(profileID) = request.action else { throw AutomationError(code: .invalidRequest) }
            startedContinuation.yield(())
            for await _ in releaseStream { break }
            let target = AutomationTargetIdentity(profileID: profileID, runnerInstanceID: UUID(), windowID: UUID(), pageID: UUID())
            return AutomationReply(requestID: request.requestID,
                                    outcome: .success(.sessionOpened(sessionID: String(repeating: "B", count: 43), target: target, viewport: self.viewport())))
        })

        let firstTask = Task { @MainActor in try await self.send(broker, .connect(profileID: profile)) }
        for await _ in startedStream { break }
        let secondReply = try await send(broker, .connect(profileID: profile))
        releaseContinuation.yield(())
        let firstReply = try await firstTask.value

        XCTAssertEqual(secondReply.error, "SESSION_BUSY")
        XCTAssertEqual(firstReply.status, "ok")
    }
}

#endif
