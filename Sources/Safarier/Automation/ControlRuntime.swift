import Darwin
import Dispatch
import Foundation
import SafarierCore

/// Private endpoint lifecycle and framed stream IO. The lifetime lock keeps
/// cooperating listeners exclusive; caller admission lives at the service entry.
// The pinned directory descriptor is immutable after init. Filesystem checks
// apply to endpoint selection and lifecycle, not in-flight frames.
final class ControlRuntime: @unchecked Sendable {
    enum Failure: Error { case unsafe, disconnected, protocolError, indeterminate, cleanupUnconfirmed }
    struct SocketIdentity: Equatable, Sendable {
        let device: UInt64
        let inode: UInt64
        let owner: UInt32
        let mode: UInt32
        let birthSeconds: Int64
        let birthNanoseconds: Int64

        fileprivate init(_ value: stat) {
            device = UInt64(truncatingIfNeeded: value.st_dev)
            inode = UInt64(truncatingIfNeeded: value.st_ino)
            owner = UInt32(truncatingIfNeeded: value.st_uid)
            mode = UInt32(truncatingIfNeeded: value.st_mode)
            birthSeconds = Int64(value.st_birthtimespec.tv_sec)
            birthNanoseconds = Int64(value.st_birthtimespec.tv_nsec)
        }
    }
    enum StartupSocketState: Sendable {
        case absent
        case active
        case stale(SocketIdentity)
    }
    private enum SocketProbe {
        case absent
        case connected(SocketIdentity)
        case refused(SocketIdentity)
    }

    /// The runtime directory itself is the cross-process advisory lock. The
    /// lock stays held for the entire daemon lifetime, not only through bind.
    /// A directory is intentionally used so a crash cannot orphan a separate
    /// lock inode and cause later processes to lock different files.
    final class StartupLock: @unchecked Sendable {
        fileprivate let runtime: ObjectIdentifier
        fileprivate let fd: Int32
        private let guardLock = NSLock()
        private var held = true

        fileprivate init(runtime: ObjectIdentifier, fd: Int32) {
            self.runtime = runtime
            self.fd = fd
        }

        fileprivate var isHeld: Bool {
            guardLock.lock(); defer { guardLock.unlock() }
            return held
        }

        func release() {
            guardLock.lock()
            let shouldRelease = held
            held = false
            guardLock.unlock()
            if shouldRelease {
                _ = flock(fd, LOCK_UN)
                close(fd)
            }
        }

        deinit { release() }
    }

    private let path: String
    private let directory: Int32
    private let device: dev_t
    private let inode: ino_t
    private static let socketName = "control.sock"

    init(path: String, create: Bool) throws {
        guard path.hasPrefix("/"), !path.hasSuffix("/"), !path.utf8.contains(0) else { throw Failure.unsafe }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw Failure.unsafe }
        var parent = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard parent >= 0 else { throw Failure.unsafe }
        var selected: Int32 = -1
        var selectedStat = stat()
        do {
            for (index, component) in parts.enumerated() {
                var parentStat = stat()
                guard fstat(parent, &parentStat) == 0, Self.safeAncestor(parentStat) else { throw Failure.unsafe }
                if index == parts.count - 1 && create {
                    if mkdirat(parent, component, 0o700) != 0 && errno != EEXIST { throw Failure.unsafe }
                }
                var before = stat(), held = stat(), after = stat()
                guard fstatat(parent, component, &before, AT_SYMLINK_NOFOLLOW) == 0,
                      (before.st_mode & S_IFMT) == S_IFDIR else { throw Failure.unsafe }
                let next = openat(parent, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard next >= 0 else { throw Failure.unsafe }
                guard fstat(next, &held) == 0, fstatat(parent, component, &after, AT_SYMLINK_NOFOLLOW) == 0,
                      Self.same(before, held), Self.same(held, after), Self.safeAncestor(held) else {
                    close(next); throw Failure.unsafe
                }
                close(parent); parent = next
                if index == parts.count - 1 {
                    guard held.st_uid == geteuid(), held.st_mode & 0o7777 == 0o700 else { throw Failure.unsafe }
                    selected = next
                    selectedStat = held
                }
            }
        } catch {
            if parent >= 0 { close(parent) }
            throw error
        }
        guard selected >= 0 else { throw Failure.unsafe }
        self.path = path; self.directory = selected
        self.device = selectedStat.st_dev; self.inode = selectedStat.st_ino
    }
    deinit { close(directory) }

    private static func safeAncestor(_ value: stat) -> Bool {
        (value.st_mode & S_IFMT) == S_IFDIR && (value.st_uid == 0 || value.st_uid == geteuid()) && (value.st_mode & 0o022) == 0
    }
    private static func same(_ lhs: stat, _ rhs: stat) -> Bool { lhs.st_dev == rhs.st_dev && lhs.st_ino == rhs.st_ino && lhs.st_mode == rhs.st_mode && lhs.st_uid == rhs.st_uid }
    private func validateRoot() throws {
        var held = stat(), current = stat()
        guard fstat(directory, &held) == 0, lstat(path, &current) == 0, Self.same(held, current),
              held.st_dev == device, held.st_ino == inode, held.st_uid == geteuid(),
              (held.st_mode & S_IFMT) == S_IFDIR, held.st_mode & 0o7777 == 0o700 else { throw Failure.unsafe }
        // Reopen every ancestor without following symlinks, then compare root identity.
        let fresh = try ControlRuntime(path: path, create: false)
        guard fresh.device == device, fresh.inode == inode else { throw Failure.unsafe }
    }
    private func socketPath() throws -> String {
        let full = path + "/" + Self.socketName
        guard full.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path) else { throw Failure.unsafe }
        return full
    }
    private func address() throws -> sockaddr_un {
        let full = try socketPath()
        var result = sockaddr_un(); result.sun_family = sa_family_t(AF_UNIX)
        result.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(full.utf8) + [0]
        withUnsafeMutableBytes(of: &result.sun_path) { raw in raw.copyBytes(from: bytes) }
        return result
    }
    private func socketStat() throws -> stat {
        var value = stat()
        guard fstatat(directory, Self.socketName, &value, AT_SYMLINK_NOFOLLOW) == 0,
              (value.st_mode & S_IFMT) == S_IFSOCK, value.st_uid == geteuid(), value.st_mode & 0o7777 == 0o600 else { throw Failure.unsafe }
        return value
    }
    private func identity(_ value: stat) -> SocketIdentity { SocketIdentity(value) }
    private func validateStartupLock(_ lock: StartupLock) throws {
        guard lock.runtime == ObjectIdentifier(self), lock.isHeld else { throw Failure.unsafe }
        try validateRoot()
        var held = stat(), root = stat()
        guard fstat(lock.fd, &held) == 0, fstat(directory, &root) == 0,
              Self.same(held, root), held.st_dev == device, held.st_ino == inode else { throw Failure.unsafe }
    }

    /// Try to obtain the runtime lock for a bounded time. A nil result means a
    /// participating daemon/startup still owns it; other errors fail closed.
    func acquireStartupLock(waitSeconds: Double) throws -> StartupLock? {
        guard waitSeconds.isFinite, waitSeconds >= 0, waitSeconds <= 30 else { throw Failure.unsafe }
        try validateRoot()
        let fd = openat(directory, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.unsafe }
        var held = stat(), root = stat()
        guard fstat(fd, &held) == 0, fstat(directory, &root) == 0,
              Self.same(held, root), held.st_dev == device, held.st_ino == inode else {
            close(fd); throw Failure.unsafe
        }

        let deadline = ContinuousClock.now.advanced(by: .seconds(waitSeconds))
        while true {
            if flock(fd, LOCK_EX | LOCK_NB) == 0 {
                let lock = StartupLock(runtime: ObjectIdentifier(self), fd: fd)
                do { try validateStartupLock(lock); return lock }
                catch { lock.release(); throw error }
            }
            let error = errno
            if error == EINTR { continue }
            guard error == EWOULDBLOCK || error == EAGAIN else { close(fd); throw Failure.unsafe }
            guard ContinuousClock.now < deadline else { close(fd); return nil }
            Thread.sleep(forTimeInterval: 0.025)
        }
    }

    /// Read-only socket probe. ECONNREFUSED is deliberately only a candidate:
    /// on Darwin it can also mean that a listening socket's backlog is full.
    private func probeSocket(lockedBy lock: StartupLock?) throws -> SocketProbe {
        if let lock { try validateStartupLock(lock) } else { try validateRoot() }
        var entry = stat()
        if fstatat(directory, Self.socketName, &entry, AT_SYMLINK_NOFOLLOW) != 0 {
            guard errno == ENOENT else { throw Failure.unsafe }
            try validateRoot()
            return .absent
        }
        guard (entry.st_mode & S_IFMT) == S_IFSOCK, entry.st_uid == geteuid(),
              entry.st_mode & 0o7777 == 0o600 else { throw Failure.unsafe }
        let pin = try socketStat()
        guard Self.same(entry, pin) else { throw Failure.unsafe }
        let fd = try newSocket()
        defer { close(fd) }
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { throw Failure.unsafe }
        var addr = try address()
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        let connectError = connected == 0 ? 0 : errno
        try validateRoot()
        let after = try socketStat()
        guard Self.same(pin, after) else { throw Failure.unsafe }
        if connected == 0 { return .connected(identity(after)) }
        guard connectError == ECONNREFUSED else { throw Failure.unsafe }
        return .refused(identity(after))
    }

    /// Each supported daemon holds this private directory lock for the whole
    /// listener lifetime. Confirm refusal against the same live filesystem
    /// entry instead of comparing an on-disk device number from a past boot.
    /// This is not evidence about a same-UID process ignoring that lock.
    func startupSocketState(lockedBy lock: StartupLock) throws -> StartupSocketState {
        try validateStartupLock(lock)
        switch try probeSocket(lockedBy: lock) {
        case .absent: return .absent
        case .connected: return .active
        case .refused(let observed):
            Thread.sleep(forTimeInterval: 0.05)
            switch try probeSocket(lockedBy: lock) {
            case .absent: return .absent
            case .connected: return .active
            case .refused(let confirmed):
                guard confirmed == observed else { throw Failure.unsafe }
                return .stale(confirmed)
            }
        }
    }

    /// Used by start callers when another participant currently owns the
    /// lifetime lock. It never recovers or deletes anything.
    func endpointIsConnectable() throws -> Bool {
        switch try probeSocket(lockedBy: nil) {
        case .absent, .refused: return false
        case .connected: return true
        }
    }

    func removeStaleSocket(_ expected: SocketIdentity, lockedBy lock: StartupLock) throws {
        try validateStartupLock(lock)
        guard case .stale(let observed) = try startupSocketState(lockedBy: lock), observed == expected else { throw Failure.unsafe }
        let current = try socketStat()
        guard identity(current) == expected else { throw Failure.unsafe }
        // All Safarier writers serialize on the private runtime directory lock,
        // and the runtime is mode 0700. POSIX has no unlink-by-inode syscall, so
        // a same-UID process deliberately ignoring this protocol could still
        // race the final unlinkat; that actor is outside this lock's guarantee.
        guard unlinkat(directory, Self.socketName, 0) == 0 else { throw Failure.unsafe }
        try validateRoot()
        var after = stat()
        guard fstatat(directory, Self.socketName, &after, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT else { throw Failure.unsafe }
    }

    private func newSocket() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.unsafe }
        do { try Self.configureAccepted(fd) } catch { close(fd); throw error }
        return fd
    }
    static func configureAccepted(_ fd: Int32) throws {
        var enabled: Int32 = 1
        let existing = fcntl(fd, F_GETFD)
        guard existing >= 0, fcntl(fd, F_SETFD, existing | FD_CLOEXEC) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout.size(ofValue: enabled))) == 0 else { throw Failure.unsafe }
    }
    func listenSocket(lockedBy lock: StartupLock) throws -> (Int32, stat) {
        try validateStartupLock(lock)
        switch try startupSocketState(lockedBy: lock) {
        case .absent: break
        case .active: throw Failure.unsafe
        case .stale(let expected): try removeStaleSocket(expected, lockedBy: lock)
        }
        try validateStartupLock(lock)
        var existing = stat()
        guard fstatat(directory, Self.socketName, &existing, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT else { throw Failure.unsafe }
        let fd = try newSocket()
        var didBind = false
        var createdPin: stat?
        do {
            var addr = try address()
            let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
            guard bound == 0 else { throw Failure.unsafe }
            didBind = true
            // Only the socket just created under our pinned private directory may be changed.
            var created = stat()
            guard fstatat(directory, Self.socketName, &created, AT_SYMLINK_NOFOLLOW) == 0,
                  (created.st_mode & S_IFMT) == S_IFSOCK, created.st_uid == geteuid() else { throw Failure.unsafe }
            createdPin = created
            if created.st_mode & 0o7777 != 0o600 {
                guard fchmodat(directory, Self.socketName, 0o600, AT_SYMLINK_NOFOLLOW) == 0 else { throw Failure.unsafe }
            }
            let pinned = try socketStat()
            guard created.st_dev == pinned.st_dev, created.st_ino == pinned.st_ino else { throw Failure.unsafe }
            try validateStartupLock(lock)
            guard listen(fd, 8) == 0 else { throw Failure.unsafe }
            return (fd, pinned)
        } catch {
            close(fd)
            if didBind {
                guard let createdPin, removeCreatedSocketIfOwned(createdPin) else { throw Failure.cleanupUnconfirmed }
            }
            throw error
        }
    }
    /// Route selection checks the current endpoint once at connection time.
    /// Frame IO below does not re-inspect the path or decide caller admission.
    func connectSocket() throws -> (Int32, stat) {
        try validateRoot()
        let before = try socketStat(); let fd = try newSocket()
        do {
            var addr = try address()
            let connected = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
            guard connected == 0 else { throw Failure.disconnected }
            try validateRoot(); let after = try socketStat()
            guard Self.same(before, after) else { throw Failure.unsafe }
            return (fd, before)
        } catch { close(fd); throw error }
    }
    func validateSocket(_ pinned: stat) throws {
        try validateRoot(); let now = try socketStat()
        guard Self.same(now, pinned) else { throw Failure.unsafe }
    }
    func removeOwnedSocket(_ pinned: stat, lockedBy lock: StartupLock) throws {
        try validateStartupLock(lock)
        try validateSocket(pinned)
        guard unlinkat(directory, Self.socketName, 0) == 0 else { throw Failure.unsafe }
    }
    /// A successful stop requires disappearance from the original runtime.
    /// A replaced directory or socket is not evidence that this stop completed.
    func waitForSocketRemoval(_ pinned: stat) throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        repeat {
            try validateRoot()
            var current = stat()
            if fstatat(directory, Self.socketName, &current, AT_SYMLINK_NOFOLLOW) != 0 {
                guard errno == ENOENT else { throw Failure.cleanupUnconfirmed }
                try validateRoot()
                return
            }
            guard Self.same(pinned, current) else { throw Failure.cleanupUnconfirmed }
            Thread.sleep(forTimeInterval: 0.025)
        } while ContinuousClock.now < deadline
        throw Failure.cleanupUnconfirmed
    }
    /// Used only for rollback of a just-created socket, including before its
    /// final chmod. Never unlink if root, type, owner or inode cannot be proved.
    func removeCreatedSocketIfOwned(_ created: stat) -> Bool {
        guard (try? validateRoot()) != nil else { return false }
        var now = stat()
        guard fstatat(directory, Self.socketName, &now, AT_SYMLINK_NOFOLLOW) == 0,
              (created.st_mode & S_IFMT) == S_IFSOCK, (now.st_mode & S_IFMT) == S_IFSOCK,
              created.st_uid == geteuid(), now.st_uid == geteuid(),
              created.st_dev == now.st_dev, created.st_ino == now.st_ino else { return false }
        return unlinkat(directory, Self.socketName, 0) == 0
    }

    static func nativePoint(x: Double, y: Double, viewport: AutomationViewport) -> ViewportPoint? {
        guard x.isFinite, y.isFinite, x >= 0, y >= 0,
              x < Double(viewport.pixelWidth), y < Double(viewport.pixelHeight),
              viewport.scaleX.isFinite, viewport.scaleY.isFinite,
              viewport.scaleX > 0, viewport.scaleY > 0 else { return nil }
        let point = ViewportPoint(x: x / viewport.scaleX, y: y / viewport.scaleY)
        return viewport.contains(point) ? point : nil
    }
    private static func frameDeadline(seconds: Int) throws -> UInt64 {
        guard seconds > 0, seconds <= Int(AutomationLimits.generationSeconds) else { throw Failure.unsafe }
        let (deadline, overflow) = DispatchTime.now().uptimeNanoseconds.addingReportingOverflow(UInt64(seconds) * 1_000_000_000)
        guard !overflow else { throw Failure.unsafe }
        return deadline
    }
    private static func transfer(_ fd: Int32, bytes: UnsafeMutableRawBufferPointer, writing: Bool, deadline: UInt64) throws {
        var offset = 0
        while offset < bytes.count {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { throw Failure.disconnected }
            let remaining = deadline - now
            let n: Int
            if writing {
                let microseconds = (remaining + 999) / 1_000
                var timeout = timeval(tv_sec: Int(microseconds / 1_000_000), tv_usec: Int32(microseconds % 1_000_000))
                guard setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0 else { throw Failure.unsafe }
                n = Darwin.send(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
            } else {
                // Darwin can reject SO_RCVTIMEO after peer close while a complete
                // final frame is still queued. A hangup is not EOF until recv drains it.
                let milliseconds = Int32(clamping: (remaining + 999_999) / 1_000_000)
                var item = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let ready = Darwin.poll(&item, 1, milliseconds)
                if ready < 0 && errno == EINTR { continue }
                guard ready > 0 else { throw Failure.disconnected }
                n = Darwin.recv(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset, MSG_DONTWAIT)
                if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) { continue }
            }
            if n < 0 && errno == EINTR { continue }
            guard n > 0, DispatchTime.now().uptimeNanoseconds < deadline else { throw Failure.disconnected }
            offset += n
        }
    }
    static func sendFrame(_ fd: Int32, _ payload: Data, timeoutSeconds: Int = Int(AutomationLimits.actionSeconds)) throws {
        var bytes = [UInt8](try ControlProtocol.frame(payload))
        let deadline = try frameDeadline(seconds: timeoutSeconds)
        try bytes.withUnsafeMutableBytes { try transfer(fd, bytes: $0, writing: true, deadline: deadline) }
    }
    static func receiveFrame(_ fd: Int32, timeoutSeconds: Int = Int(AutomationLimits.actionSeconds)) throws -> Data {
        let deadline = try frameDeadline(seconds: timeoutSeconds)
        var header = [UInt8](repeating: 0, count: 4)
        try header.withUnsafeMutableBytes { try transfer(fd, bytes: $0, writing: false, deadline: deadline) }
        let n = (UInt32(header[0]) << 24) | (UInt32(header[1]) << 16) | (UInt32(header[2]) << 8) | UInt32(header[3])
        guard n > 0, n <= AutomationLimits.frameBytes else { throw Failure.protocolError }
        var payload = [UInt8](repeating: 0, count: Int(n))
        try payload.withUnsafeMutableBytes { try transfer(fd, bytes: $0, writing: false, deadline: deadline) }
        return Data(payload)
    }

    /// Framed request/reply and delivery acknowledgements. The caller and
    /// service entry points decide who may use this connected stream.
    static func clientExchange(_ fd: Int32, request: ControlRequest, instance: UUID,
                               validateReply: (Data) throws -> Void) throws -> Data {
        let hello = try ControlProtocol.encodeHello(ControlHello(nonce: UUID(), instance: instance))
        try sendFrame(fd, hello)
        let acknowledgement = try receiveFrame(fd)
        guard try ControlProtocol.decodeHello(acknowledgement) == ControlProtocol.decodeHello(hello) else { throw Failure.protocolError }
        let command = try ControlProtocol.encodeRequest(request)
        do {
            try sendFrame(fd, command)
            let reply = try receiveFrame(fd, timeoutSeconds: Int(AutomationLimits.generationSeconds))
            try validateReply(reply)
            try sendFrame(fd, hello)
            let finalAcknowledgement = try receiveFrame(fd)
            guard try ControlProtocol.decodeHello(finalAcknowledgement) == ControlProtocol.decodeHello(hello) else { throw Failure.protocolError }
            return reply
        } catch { throw Failure.indeterminate }
    }

    static func serverReceive(_ fd: Int32) throws -> (ControlRequest, ControlHello) {
        let frame = try receiveFrame(fd)
        let hello = try ControlProtocol.decodeHello(frame)
        try sendFrame(fd, frame)
        let request = try ControlProtocol.decodeRequest(receiveFrame(fd))
        return (request, hello)
    }

    static func serverReply(_ fd: Int32, reply: Data, hello: ControlHello) throws {
        try sendFrame(fd, reply)
        let acknowledgement = try receiveFrame(fd)
        guard try ControlProtocol.decodeHello(acknowledgement) == hello else { throw Failure.protocolError }
        // The client waits for this echo, so no final write races its close.
        try sendFrame(fd, acknowledgement)
    }
}
