import CoreFoundation
import Foundation
import SafarierCore

/// A local CLI composition, not an operation on the daemon wire.
struct ControlBatch {
    static let maxSteps = 16
    static let maxWaitMs = 60_000
    static let maxTotalWaitMs = 120_000

    struct Step {
        enum Reference { case literal(UUID), currentConnection, lastConnection, lastFrame }
        let name: String
        let waitMs: Int
        let arguments: [String]
        let connection: Reference?
        let frame: Reference?

        func operation(connection: UUID?, frame: UUID?) throws -> ControlOperation {
            var args = arguments
            if let connection { args += ["--connection", connection.uuidString] }
            if let frame { args += ["--frame", frame.uuidString] }
            let parsed = try ControlCLIParser.parse(args)
            // Keep wire-size and value checks identical to a single command.
            _ = try ControlProtocol.encodeRequest(ControlRequest(requestID: UUID(), operation: parsed.operation))
            return parsed.operation
        }
    }

    let connection: UUID?
    let steps: [Step]
    let stopOnError: Bool

    static func decode(_ data: Data) throws -> ControlBatch {
        let root = try ControlProtocol.checkedJSONObject(data)
        guard Set(root.keys).isSubset(of: ["operation", "profile", "connection", "steps", "stopOnError"]),
              root["operation"] as? String == "batch",
              let rawSteps = root["steps"] as? [[String: Any]], (1...maxSteps).contains(rawSteps.count) else {
            throw ControlError.invalidRequest
        }
        let profile = try optionalUUID(root["profile"])
        let connection = try optionalUUID(root["connection"])
        let stopOnError = try bool(root["stopOnError"], default: true)
        var canHaveConnection = connection != nil
        var previous: String?
        var requestedConsent = false
        var steps: [Step] = []
        var totalWait = 0
        for raw in rawSteps {
            let step = try decodeStep(raw, profile: profile, canHaveConnection: canHaveConnection, previous: previous)
            totalWait += step.waitMs
            guard totalWait <= maxTotalWaitMs else { throw ControlError.invalidRequest }
            if step.name == "connect" { canHaveConnection = true }
            if step.name == "authorize" {
                guard !requestedConsent else { throw ControlError.invalidRequest }
                requestedConsent = true
            }
            previous = step.name
            steps.append(step)
        }
        return ControlBatch(connection: connection, steps: steps, stopOnError: stopOnError)
    }

    private static func decodeStep(_ raw: [String: Any], profile: UUID?, canHaveConnection: Bool, previous: String?) throws -> Step {
        guard let name = raw["operation"] as? String else { throw ControlError.invalidRequest }
        let wait = try integer(raw["waitMs"], default: 0)
        guard (0...maxWaitMs).contains(wait) else { throw ControlError.invalidRequest }
        var allowed: Set<String> = ["operation", "waitMs"]
        var args = [name]
        var connection: Step.Reference?, frame: Step.Reference?
        func string(_ key: String) throws {
            allowed.insert(key)
            guard let s = raw[key] as? String else { throw ControlError.invalidRequest }
            args += ["--" + key, s]
        }
        func number(_ key: String) throws {
            allowed.insert(key)
            guard let n = raw[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else {
                throw ControlError.invalidRequest
            }
            args += [key == "deltaY" ? "--delta-y" : "--" + key, n.stringValue]
        }
        func flag(_ field: String, _ flag: String) throws {
            allowed.insert(field)
            if try bool(raw[field], default: false) { args.append(flag) }
        }
        switch name {
        case "status", "capabilities", "authorize": break
        case "connect":
            allowed.insert("profile")
            guard let selected = try optionalUUID(raw["profile"]) ?? profile else { throw ControlError.invalidRequest }
            args += ["--profile", selected.uuidString]
        case "state", "observe", "navigate", "click-target", "select-file", "move", "mouseDown", "mouseUp",
             "click", "scroll", "press", "back", "type", "cancel", "disconnect", "release":
            allowed.insert("connection")
            if raw["connection"] as? String == "$last.connection" {
                guard previous == "connect" || previous == "observe" else { throw ControlError.invalidRequest }
                connection = .lastConnection
            } else if let id = try optionalUUID(raw["connection"]) {
                connection = .literal(id)
            } else if canHaveConnection {
                connection = .currentConnection
            } else { throw ControlError.invalidRequest }
            if ["move", "mouseDown", "mouseUp", "click", "scroll", "press", "back", "type"].contains(name) {
                allowed.insert("frame")
                if raw["frame"] as? String == "$last.frame" {
                    guard previous == "observe" else { throw ControlError.invalidRequest }
                    frame = .lastFrame
                } else if let id = try optionalUUID(raw["frame"]) { frame = .literal(id) }
                else { throw ControlError.invalidRequest }
            }
            switch name {
            case "navigate": try string("url")
            case "click-target": try string("target")
            case "select-file":
                allowed.insert("paths")
                guard let paths = raw["paths"] as? [String], AutomationFileSelection.valid(paths) else { throw ControlError.invalidRequest }
                for path in paths { args += ["--path", path] }
            case "move", "mouseDown", "mouseUp", "click", "scroll":
                try number("x"); try number("y")
                if name == "scroll" { try number("deltaY") }
                if name == "click" {
                    allowed.insert("count")
                    if raw["count"] != nil { args += ["--count", String(try integer(raw["count"], default: 1))] }
                    try flag("waitNavigation", "--wait-navigation")
                }
            case "press": try string("key"); try flag("shift", "--shift"); try flag("waitNavigation", "--wait-navigation")
            case "type": try string("text")
            default: break
            }
        default: throw ControlError.invalidRequest
        }
        guard Set(raw.keys).isSubset(of: allowed) else { throw ControlError.invalidRequest }
        let step = Step(name: name, waitMs: wait, arguments: args, connection: connection, frame: frame)
        // Validate every step before sending any request. Dynamic references
        // will still need real, successful replies when the batch executes.
        if name != "authorize" {
            _ = try step.operation(connection: connection.map { _ in UUID() }, frame: frame.map { _ in UUID() })
        }
        return step
    }

    private static func optionalUUID(_ value: Any?) throws -> UUID? {
        guard let value else { return nil }
        guard let raw = value as? String, let id = UUID(uuidString: raw) else { throw ControlError.invalidRequest }
        return id
    }

    private static func bool(_ value: Any?, default fallback: Bool) throws -> Bool {
        guard let value else { return fallback }
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { throw ControlError.invalidRequest }
        return number.boolValue
    }

    private static func integer(_ value: Any?, default fallback: Int) throws -> Int {
        guard let value else { return fallback }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let integer = Int(number.stringValue) else { throw ControlError.invalidRequest }
        return integer
    }
}

struct ControlBatchStepReport: Encodable {
    let index: Int
    let operation: String
    let waitMs: Int
    let result: [String: JSONValue]
}

struct ControlBatchReport: Encodable {
    let version = 1
    let requestID = UUID()
    let batch = true
    var error: String?
    var failedStep: Int? { failedSteps.first }
    var failedSteps: [Int] = []
    var connection: UUID?
    var steps: [ControlBatchStepReport] = []
    var status: String { error == nil ? "ok" : "error" }

    private enum CodingKeys: String, CodingKey { case version, requestID, batch, status, error, failedStep, failedSteps, connection, steps }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version); try c.encode(requestID, forKey: .requestID)
        try c.encode(batch, forKey: .batch); try c.encode(status, forKey: .status)
        try c.encodeIfPresent(error, forKey: .error); try c.encodeIfPresent(failedStep, forKey: .failedStep)
        try c.encode(failedSteps, forKey: .failedSteps); try c.encodeIfPresent(connection, forKey: .connection)
        try c.encode(steps, forKey: .steps)
    }
}

enum ControlBatchExecutor {
    private struct MissingReference: Error {}
    private struct References { let connection: UUID?; let frame: UUID? }
    private static let explicitRefusals: Set<String> = [
        "INVALID_REQUEST", "UNRESOLVED_REFERENCE", "CONSENT_REQUIRED", "APPLE_EVENTS_NOT_PERMITTED", "UNAUTHORIZED",
        "PROFILE_NOT_ALLOWED", "PROFILE_ALREADY_RUNNING", "SESSION_BUSY", "SESSION_NOT_FOUND", "SESSION_EXPIRED",
        "INVALID_FRAME", "OUT_OF_BOUNDS", "MODEL_DISABLED", "MODEL_NOT_CONFIGURED",
    ]

    static func execute(_ batch: ControlBatch, send: (ControlRequest) throws -> Data,
                        authorize: () throws -> Data, wait: (Int) -> Void) -> ControlBatchReport {
        var report = ControlBatchReport(connection: batch.connection)
        var previous: References?
        for (index, step) in batch.steps.enumerated() {
            let result: [String: JSONValue]
            let last = previous
            previous = nil
            if step.name == "connect" { report.connection = nil }
            do {
                func resolve(_ reference: ControlBatch.Step.Reference?) throws -> UUID? {
                    guard let reference else { return nil }
                    let value: UUID?
                    switch reference {
                    case .literal(let id): value = id
                    case .currentConnection: value = report.connection
                    case .lastConnection: value = last?.connection
                    case .lastFrame: value = last?.frame
                    }
                    guard let value else { throw MissingReference() }
                    return value
                }
                if step.name == "authorize" {
                    result = try authorizationResult(authorize())
                } else {
                    let connection = try resolve(step.connection)
                    if case .lastFrame? = step.frame, connection != last?.connection { throw MissingReference() }
                    let request = ControlRequest(requestID: UUID(), operation: try step.operation(connection: connection, frame: resolve(step.frame)))
                    let data = try send(request)
                    let reply = try ControlCLI.decodeReply(data, requestID: request.requestID)
                    if reply.status == "ok" {
                        if step.name == "connect" && reply.connection == nil { throw ControlRuntime.Failure.indeterminate }
                        if step.name == "observe" && (reply.frame == nil || reply.connection != connection) { throw ControlRuntime.Failure.indeterminate }
                    }
                    // Keep the native result, including optional fields this executor does not interpret.
                    result = try JSONDecoder().decode([String: JSONValue].self, from: data)
                    if reply.status == "ok" {
                        previous = References(connection: reply.connection, frame: reply.frame)
                        if step.name == "connect" { report.connection = reply.connection }
                        if ["cancel", "disconnect", "release"].contains(step.name), connection == report.connection { report.connection = nil }
                    }
                }
            } catch is MissingReference {
                result = failure("UNRESOLVED_REFERENCE")
            } catch ControlRuntime.Failure.unsafe {
                result = failure("UNAVAILABLE")
            } catch {
                result = failure("INDETERMINATE_RESULT")
            }
            report.steps.append(ControlBatchStepReport(index: index, operation: step.name, waitMs: step.waitMs, result: result))
            if let error = result["error"]?.stringValue {
                let stops = batch.stopOnError || !explicitRefusals.contains(error)
                if stops || report.error == nil { report.error = error }
                report.failedSteps.append(index)
                if stops { break }
            }
            if step.waitMs > 0, index + 1 < batch.steps.count { wait(step.waitMs) }
        }
        return report
    }

    private static func failure(_ code: String) -> [String: JSONValue] { ["status": .string("error"), "error": .string(code)] }

    private static func authorizationResult(_ data: Data) throws -> [String: JSONValue] {
        let receipt = try JSONDecoder().decode([String: JSONValue].self, from: data)
        let status = receipt["status"]?.stringValue
        let code = ["consent_required": "CONSENT_REQUIRED", "not_permitted": "APPLE_EVENTS_NOT_PERMITTED",
                    "target_changed": "TARGET_CHANGED", "unavailable": "UNAVAILABLE"]
        var result = status == "allowed" ? ["status": JSONValue.string("ok")] : failure(code[status ?? ""] ?? "INDETERMINATE_RESULT")
        result["authorization"] = .object(receipt)
        return result
    }
}
