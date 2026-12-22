import XCTest
@testable import SafarierCore

final class ControlPageKeyTests: XCTestCase {
    func testScrollRequiresFrameAndBoundedVerticalDelta() throws {
        let c = UUID(), f = UUID()
        let args = ["scroll", "--connection", c.uuidString, "--x", "40", "--y", "20"]
        XCTAssertThrowsError(try ControlCLIParser.parse(args + ["--delta-y", "-160"]))
        let framed = args + ["--frame", f.uuidString, "--delta-y"]
        for delta in ["-1001", "0", "0.5", "nan", "1001"] {
            XCTAssertThrowsError(try ControlCLIParser.parse(framed + [delta]))
        }
        for delta in [-1000, 160, 1000] {
            let op = try ControlCLIParser.parse(framed + [String(delta)]).operation
            let request = ControlRequest(requestID: UUID(), operation: op)
            XCTAssertEqual(try ControlProtocol.decodeRequest(ControlProtocol.encodeRequest(request)), request)
            XCTAssertEqual(NavigationDiagnostic.category(op), "scroll")
        }
    }

    func testPageKeysRoundTripThroughCLIAndBothProtocols() throws {
        for name in ["PageUp", "PageDown"] {
            let connection = UUID(), frame = UUID()
            let parsed = try ControlCLIParser.parse(["press", "--connection", connection.uuidString, "--frame", frame.uuidString, "--key", name])
            guard case let .press(c, f, key, shift) = parsed.operation else { return XCTFail("expected native press") }
            XCTAssertEqual(c, connection); XCTAssertEqual(f, frame)
            XCTAssertEqual(key.rawValue, name); XCTAssertFalse(shift)
            XCTAssertTrue(NativeInputPreflight.keyAllowed(name: key, shift: false))
            let control = ControlRequest(requestID: UUID(), operation: parsed.operation)
            XCTAssertEqual(try ControlProtocol.decodeRequest(ControlProtocol.encodeRequest(control)), control)
            let request = AutomationRequest(version: 1, requestID: UUID(), sessionID: String(repeating: "A", count: 43), action: .key(name: key, shift: false))
            XCTAssertEqual(try AutomationCodec.decode(AutomationCodec.encodeRequest(request)), request)
        }
    }

    func testPageKeysDoNotAddNavigationWaitOrShiftShortcuts() throws {
        for name in ["PageUp", "PageDown"] {
            let key = try XCTUnwrap(AutomationKey(rawValue: name))
            XCTAssertFalse(NativeInputPreflight.keyAllowed(name: key, shift: true))
            let args = ["press", "--connection", UUID().uuidString, "--frame", UUID().uuidString, "--key", name]
            XCTAssertThrowsError(try ControlCLIParser.parse(args + ["--shift"]))
            XCTAssertThrowsError(try ControlCLIParser.parse(args + ["--wait-navigation"]))
        }
    }
}
