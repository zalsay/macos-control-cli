import Network

/// Byte transport only: DSH still checks Host, Origin and browser credentials.
/// There is no request-derived upstream, header rewrite or token injection.
final class DshLoopbackProxy: @unchecked Sendable {
    private let queue = DispatchQueue(label: "sh.safarier.dsh-loopback-proxy")
    private let listener: NWListener
    private let upstreamPort: NWEndpoint.Port
    private var pairs: [ObjectIdentifier: Pair] = [:]
    private var stopped = false

    init(listenPort: UInt16, upstreamPort: UInt16) throws {
        let parameters = NWParameters.tcp
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        parameters.requiredLocalEndpoint = .hostPort(host: "0.0.0.0", port: NWEndpoint.Port(rawValue: listenPort)!)
        listener = try NWListener(using: parameters)
        self.upstreamPort = NWEndpoint.Port(rawValue: upstreamPort)!
    }

    func start(onState: @escaping @Sendable (NWListener.State) -> Void) {
        listener.stateUpdateHandler = onState
        listener.newConnectionHandler = { [weak self] client in
            guard let self, !self.stopped, self.pairs.count < 128 else {
                client.cancel()
                return
            }
            let backend = NWConnection(host: "127.0.0.1", port: self.upstreamPort, using: .tcp)
            let pair = Pair(client: client, backend: backend)
            let key = ObjectIdentifier(pair)
            self.pairs[key] = pair
            pair.start(on: self.queue) { [weak self] in self?.pairs.removeValue(forKey: key) }
        }
        listener.start(queue: queue)
    }

    func stop() {
        queue.async { [self] in
            stopped = true
            listener.cancel()
            let pending = Array(pairs.values)
            for pair in pending { pair.close() }
        }
    }

    private final class Pair: @unchecked Sendable {
        let client: NWConnection
        let backend: NWConnection
        var finished: (() -> Void)?
        var halfCloses = 0

        init(client: NWConnection, backend: NWConnection) {
            self.client = client
            self.backend = backend
        }

        func start(on queue: DispatchQueue, finished: @escaping () -> Void) {
            self.finished = finished
            for connection in [client, backend] {
                connection.stateUpdateHandler = { [weak self] state in
                    switch state {
                    case .failed, .cancelled, .waiting: self?.close()
                    default: break
                    }
                }
                connection.start(queue: queue)
            }
            pump(client, to: backend)
            pump(backend, to: client)
        }

        func close() {
            guard let finished else { return }
            self.finished = nil
            client.cancel()
            backend.cancel()
            finished()
        }

        func pump(_ source: NWConnection, to destination: NWConnection) {
            source.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, eof, error in
                guard let self, self.finished != nil else { return }
                if error != nil { self.close(); return }
                destination.send(content: data, contentContext: eof ? .finalMessage : .defaultMessage,
                                 isComplete: true, completion: .contentProcessed { [weak self] error in
                    guard let self, self.finished != nil else { return }
                    if error != nil { self.close(); return }
                    if eof {
                        self.halfCloses += 1
                        if self.halfCloses == 2 { self.close() }
                    } else {
                        self.pump(source, to: destination)
                    }
                })
            }
        }
    }
}
