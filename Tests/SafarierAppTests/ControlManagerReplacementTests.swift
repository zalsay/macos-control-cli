#if SAFARIER_CONTROL_TESTING
import Foundation
import XCTest
import SafarierCore
@testable import Safarier

@MainActor final class ControlManagerReplacementTests: XCTestCase {
    func testRebindWaitsForInFlightOpenOnAnotherProfile() async throws {
        let oldProfile = UUID(), newProfile = UUID(), token = try AutomationSessionToken.generate()
        let (started, start) = AsyncStream<Void>.makeStream()
        let (resume, finish) = AsyncStream<Void>.makeStream()
        defer { start.finish(); finish.finish() }
        var oldExited = false, newCalls = 0
        func opened(_ request: AutomationRequest, profile: UUID) -> AutomationReply {
            let target = AutomationTargetIdentity(profileID: profile, runnerInstanceID: UUID(), windowID: UUID(), pageID: UUID())
            let viewport = AutomationViewport(viewportWidthPoints: 100, viewportHeightPoints: 100, pixelWidth: 100, pixelHeight: 100, scaleX: 1, scaleY: 1, pageZoom: 1, viewVersion: 1)
            return AutomationReply(requestID: request.requestID, outcome: .success(.sessionOpened(sessionID: token, target: target, viewport: viewport)))
        }
        let broker = ControlBroker(testSender: { request in
            guard case .openSession(let profile) = request.action, profile == oldProfile else {
                throw ControlAppleEventClient.Failure.unavailable
            }
            start.yield(())
            for await _ in resume { break }
            return opened(request, profile: oldProfile)
        }, testRefreshOnConnect: {
            guard oldExited else { return nil }
            return { request in
                newCalls += 1
                guard request.action == .openSession(profileID: newProfile) else { throw AutomationError(code: .invalidRequest) }
                return opened(request, profile: newProfile)
            }
        })
        func send(_ operation: ControlOperation) async throws -> ControlBrokerReply {
            let (data, ack) = await broker.handle(.init(requestID: UUID(), operation: operation))
            if let ack { broker.acknowledgement(ack, received: true) }
            return try JSONDecoder().decode(ControlBrokerReply.self, from: data)
        }
        let oldConnect = Task { try await send(.connect(profileID: oldProfile)) }
        for await _ in started { break }
        oldExited = true
        let overlap = try await send(.connect(profileID: newProfile))
        XCTAssertEqual(overlap.error, "UNAVAILABLE")
        XCTAssertEqual(newCalls, 0, "Do not rebind while an earlier open can still return")
        finish.finish()
        let oldReply = try await oldConnect.value
        let oldConnection = try XCTUnwrap(oldReply.connection)
        let replacement = try await send(.connect(profileID: newProfile))
        XCTAssertEqual(replacement.status, "ok")
        let stale = try await send(.state(connection: oldConnection))
        XCTAssertEqual(stale.error, "SESSION_NOT_FOUND")
        XCTAssertEqual(newCalls, 1)
    }

    func testOnlyExplicitConnectRebindsAndRetiresOldConnections() async throws {
        let profile = UUID(), oldToken = try AutomationSessionToken.generate(), newToken = try AutomationSessionToken.generate()
        let target = AutomationTargetIdentity(profileID: profile, runnerInstanceID: UUID(), windowID: UUID(), pageID: UUID())
        let viewport = AutomationViewport(viewportWidthPoints: 100, viewportHeightPoints: 100, pixelWidth: 100, pixelHeight: 100, scaleX: 1, scaleY: 1, pageZoom: 1, viewVersion: 1)
        var oldCalls: [AutomationAction] = [], newCalls: [AutomationAction] = [], oldExited = false, refreshes = 0
        func opened(_ request: AutomationRequest, _ token: String) -> AutomationReply {
            AutomationReply(requestID: request.requestID, outcome: .success(.sessionOpened(sessionID: token, target: target, viewport: viewport)))
        }
        let broker = ControlBroker(testSender: { request in
            oldCalls.append(request.action)
            guard !oldExited else { throw ControlAppleEventClient.Failure.unavailable }
            return opened(request, oldToken)
        }, testRefreshOnConnect: {
            refreshes += 1
            guard oldExited else { return nil }
            return { request in
                newCalls.append(request.action)
                XCTAssertNil(request.sessionID)
                return opened(request, newToken)
            }
        })
        func send(_ operation: ControlOperation) async throws -> ControlBrokerReply {
            let (data, ack) = await broker.handle(ControlRequest(requestID: UUID(), operation: operation))
            if let ack { broker.acknowledgement(ack, received: true) }
            return try JSONDecoder().decode(ControlBrokerReply.self, from: data)
        }
        let first = try await send(.connect(profileID: profile))
        let previous = try XCTUnwrap(first.connection)
        oldExited = true
        _ = try await send(.state(connection: previous))
        XCTAssertEqual(refreshes, 1)
        XCTAssertTrue(newCalls.isEmpty)
        let second = try await send(.connect(profileID: profile))
        XCTAssertNotEqual(try XCTUnwrap(second.connection), previous)
        let stale = try await send(.state(connection: previous))
        XCTAssertEqual(stale.error, "SESSION_NOT_FOUND")
        XCTAssertEqual(oldCalls, [.openSession(profileID: profile), .getState])
        XCTAssertEqual(newCalls, [.openSession(profileID: profile)])
    }
}
#endif
