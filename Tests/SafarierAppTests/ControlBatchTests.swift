import Foundation
import SafarierCore
import XCTest
@testable import Safarier

final class ControlBatchTests: XCTestCase {
    private let profile = UUID()
    private let connection = UUID()
    private let frame = UUID()

    private func parse(_ steps: [[String: Any]], stopOnError: Bool = true, initial: UUID? = nil) throws -> ControlBatch {
        var input: [String: Any] = ["operation": "batch", "profile": profile.uuidString, "steps": steps,
                                    "stopOnError": stopOnError]
        input["connection"] = initial?.uuidString
        return try ControlBatch.decode(JSONSerialization.data(withJSONObject: input))
    }

    func testScrollUsesObservedFrameAndSignedDelta() throws {
        let step: [String: Any] = ["operation": "scroll", "frame": "$last.frame", "x": 20, "y": 40, "deltaY": -160]
        let batch = try parse([["operation": "observe"], step], initial: connection)
        let op = try batch.steps[1].operation(connection: connection, frame: frame)
        XCTAssertEqual(op, .scroll(connection: connection, frame: frame, x: 20, y: 40, deltaY: -160))
        XCTAssertTrue(RemoteControlPolicy.permits(op))
        XCTAssertEqual(RemoteControlPolicy.connection(in: op), connection)
        XCTAssertThrowsError(try parse([step], initial: connection))
    }

    func testOrdersRequestsAndWaitsOnlyBetweenSteps() throws {
        let batch = try parse([
            ["operation": "connect", "waitMs": 125],
            ["operation": "observe", "connection": "$last.connection", "waitMs": 250],
            ["operation": "press", "frame": "$last.frame", "key": "Enter", "waitMs": 900],
        ])
        var requests: [ControlRequest] = []
        var events: [String] = []
        let report = ControlBatchExecutor.execute(batch, send: { request in
            requests.append(request)
            events.append("send")
            var reply = ControlBrokerReply(request.requestID, status: "ok")
            if case .connect = request.operation { reply.connection = self.connection }
            if case .observe = request.operation { reply.connection = self.connection; reply.frame = self.frame }
            if case .press = request.operation { reply.sent = true; reply.effectVerified = false }
            return try JSONEncoder().encode(reply)
        }, authorize: { XCTFail("unexpected consent request"); throw ControlError.invalidRequest },
           wait: { events.append("wait:\($0)") })
        XCTAssertEqual(report.status, "ok")
        XCTAssertEqual(report.connection, connection)
        XCTAssertEqual(requests.map(\.operation), [.connect(profileID: profile), .observe(connection: connection),
            .press(connection: connection, frame: frame, key: .enter, shift: false)])
        XCTAssertEqual(Set(requests.map(\.requestID)).count, 3)
        XCTAssertEqual(events, ["send", "wait:125", "send", "wait:250", "send"])
        XCTAssertEqual(report.steps.map(\.index), [0, 1, 2])
        XCTAssertEqual(report.steps.last?.result["effectVerified"], .bool(false))
    }

    func testPreflightRejectsInvalidLaterStepAndHostOverrides() throws {
        let start = ["operation": "connect"]
        for bad in [
            ["operation": "batch"], ["operation": "daemon"], ["operation": "launch"],
            ["operation": "status", "waitMs": true], ["operation": "status", "waitMs": -1],
            ["operation": "status", "waitMs": 60_001], ["operation": "status", "app": "/tmp/Other.app"],
            ["operation": "press", "frame": "$last.frame", "key": "Enter"], // connect cannot produce a frame
            ["operation": "navigate", "url": "relative"],
        ] as [[String: Any]] {
            XCTAssertThrowsError(try parse([start, bad]))
        }
        let duplicate = #"{"operation":"batch","steps":[{"operation":"status","waitMs":0,"wait\u004ds":1}]}"#
        XCTAssertThrowsError(try ControlBatch.decode(Data(duplicate.utf8)))
        XCTAssertThrowsError(try parse(Array(repeating: ["operation": "status"], count: 17)))
        XCTAssertThrowsError(try parse([["operation": "observe"]]))
        XCTAssertThrowsError(try parse([["operation": "authorize"], ["operation": "authorize"]]))
        XCTAssertThrowsError(try parse(Array(repeating: ["operation": "status", "waitMs": 60_000], count: 3)))
    }

    func testNeverContinuesAfterIndeterminateActionEvenWhenContinueRequested() throws {
        let batch = try parse([["operation": "navigate", "url": "https://example.com/", "waitMs": 20],
                               ["operation": "state"]], stopOnError: false, initial: connection)
        var requests = 0
        let report = ControlBatchExecutor.execute(batch, send: { _ in
            requests += 1
            throw ControlRuntime.Failure.indeterminate
        }, authorize: { throw ControlError.invalidRequest }, wait: { _ in XCTFail("wait after terminal error") })
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(report.failedStep, 0)
        XCTAssertEqual(report.error, "INDETERMINATE_RESULT")
        XCTAssertEqual(report.connection, connection)
    }

    func testStopsByDefaultAndCanContinueAfterDefiniteRefusal() throws {
        for stopOnError in [true, false] {
            let batch = try parse([["operation": "connect"], ["operation": "status"]], stopOnError: stopOnError)
            var requests = 0
            let report = ControlBatchExecutor.execute(batch, send: { request in
                requests += 1
                let reply = requests == 1 ? ControlBrokerReply(request.requestID, status: "error", error: "SESSION_BUSY")
                                          : ControlBrokerReply(request.requestID, status: "ok")
                return try JSONEncoder().encode(reply)
            }, authorize: { throw ControlError.invalidRequest }, wait: { _ in XCTFail("unexpected wait") })
            XCTAssertEqual(requests, stopOnError ? 1 : 2)
            XCTAssertEqual(report.failedStep, 0)
            XCTAssertEqual(report.failedSteps, [0])
            XCTAssertEqual(report.error, "SESSION_BUSY")
        }
    }

    func testFrameReferenceCannotCrossConnections() throws {
        let other = UUID()
        let batch = try parse([["operation": "observe"], ["operation": "press", "frame": "$last.frame",
            "key": "Enter", "connection": other.uuidString]], initial: connection)
        var requests = 0
        let report = ControlBatchExecutor.execute(batch, send: { request in
            requests += 1
            var reply = ControlBrokerReply(request.requestID, status: "ok")
            reply.connection = self.connection; reply.frame = self.frame
            return try JSONEncoder().encode(reply)
        }, authorize: { throw ControlError.invalidRequest }, wait: { _ in })
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(report.failedStep, 1)
        XCTAssertEqual(report.error, "UNRESOLVED_REFERENCE")
    }

    func testLaterUncertainErrorOverridesEarlierRefusalInSummary() throws {
        let batch = try parse([["operation": "state"], ["operation": "state"], ["operation": "status"]],
                              stopOnError: false, initial: connection)
        var calls = 0
        let report = ControlBatchExecutor.execute(batch, send: { request in
            calls += 1
            if calls == 2 { throw ControlRuntime.Failure.indeterminate }
            return try JSONEncoder().encode(ControlBrokerReply(request.requestID, status: "error", error: "SESSION_BUSY"))
        }, authorize: { throw ControlError.invalidRequest }, wait: { _ in })
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(report.failedSteps, [0, 1])
        XCTAssertEqual(report.error, "INDETERMINATE_RESULT")
    }

    func testAuthorizeIsExplicitAndKeepsNativeReceipt() throws {
        let batch = try parse([["operation": "authorize"], ["operation": "status"]])
        var authorizations = 0
        let report = ControlBatchExecutor.execute(batch, send: { _ in
            XCTFail("no step may be sent after authorization refusal")
            throw ControlError.invalidRequest
        }, authorize: {
            authorizations += 1
            return try ControlAuthorization.Reply(status: "not_permitted", osStatus: -1743).jsonData()
        }, wait: { _ in })
        XCTAssertEqual(authorizations, 1)
        XCTAssertEqual(report.error, "APPLE_EVENTS_NOT_PERMITTED")
        XCTAssertEqual(report.steps.first?.result["authorization"]?["businessEventSent"], .bool(false))
    }

    func testBatchCommandIsCLIOnly() throws {
        let command = try ControlCLIParser.parse(["control", "--runtime", "/tmp/sfa", "batch", "--json-stdin"])
        XCTAssertEqual(command.operation, .batchFromStdin)
        XCTAssertEqual(command.options.runtimePath, "/tmp/sfa")
        XCTAssertThrowsError(try ControlCLIParser.parse(["control", "batch"]))
        XCTAssertFalse(RemoteControlPolicy.permits(command.operation))
        XCTAssertThrowsError(try ControlProtocol.encodeRequest(ControlRequest(requestID: UUID(), operation: command.operation)))
    }
}
