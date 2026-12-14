import Foundation
import Network
import Darwin

/// One private, capability-authenticated Unix listener per Manager-launched DSH. All callbacks use the main queue.
@MainActor
final class DshNotificationBridge {
    typealias Handler = @MainActor (String, String) async -> String
    private let directory: URL
    private let listener: NWListener
    private let capability = UUID().uuidString
    private let handler: Handler
    private var clients: [ObjectIdentifier: NWConnection] = [:]
    private var stopped = false
    private var path: String { directory.appendingPathComponent("notify.sock").path }

    init(handler: @escaping Handler) throws {
        var template = Array("/private/tmp/safarier-notify.XXXXXX".utf8CString)
        guard mkdtemp(&template) != nil else { throw POSIXError(.EIO) }
        let dir = URL(fileURLWithPath: String(cString: template), isDirectory: true)
        directory = dir; self.handler = handler
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .unix(path: dir.appendingPathComponent("notify.sock").path)
        do { listener = try NWListener(using: parameters) }
        catch { try? FileManager.default.removeItem(at: dir); throw error }
        listener.newConnectionHandler = { [weak self] c in
            MainActor.assumeIsolated {
                guard let self, !self.stopped, self.clients.count < 8 else { c.cancel(); return }
                self.receive(c)
            }
        }
        listener.stateUpdateHandler = { [weak self] state in if case .failed = state { MainActor.assumeIsolated { self?.stop() } } }
        listener.start(queue: .main)
    }

    func configure(_ env: inout [String: String]) {
        env["SAFARIER_NOTIFY_SOCKET"] = path; env["SAFARIER_NOTIFY_CAPABILITY"] = capability
    }
    func stop() {
        guard !stopped else { return }; stopped = true; listener.cancel()
        for c in clients.values { c.cancel() }; clients.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }

    private func receive(_ c: NWConnection) {
        let key = ObjectIdentifier(c); clients[key] = c
        c.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak c] in
            guard let self, let c, self.clients[key] === c else { return }; self.close(c)
        }
        c.receive(minimumIncompleteLength: 4, maximumLength: 4) { header, _, _, error in
            MainActor.assumeIsolated {
                guard error == nil, let header, header.count == 4 else { self.close(c); return }
                let size = header.reduce(0) { $0 * 256 + Int($1) }
                guard (1...8192).contains(size) else { self.close(c); return }
                self.receiveBody(c, size: size)
            }
        }
    }

    private func close(_ c: NWConnection) { c.cancel(); clients.removeValue(forKey: ObjectIdentifier(c)) }

    private func receiveBody(_ c: NWConnection, size: Int) {
        c.receive(minimumIncompleteLength: size, maximumLength: size) { data, _, _, error in
            Task { @MainActor in
                guard error == nil, let data, data.count == size, self.clients[ObjectIdentifier(c)] === c,
                      let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String:String],
                      fields.count == 3, fields["capability"] == self.capability,
                      let title = fields["title"], let body = fields["body"] else { self.close(c); return }
                let result = await self.handler(title, body)
                c.send(content: Data((result + "\n").utf8), completion: .contentProcessed { _ in
                    MainActor.assumeIsolated { self.close(c) }
                })
            }
        }
    }
}
