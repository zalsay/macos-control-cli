import Darwin
import Foundation
import Security

struct DshTLSFiles: Equatable {
    let directory: URL
    var certificate: URL { directory.appendingPathComponent("cert.pem") }
    var privateKey: URL { directory.appendingPathComponent("key.pem") }

    init(home: URL) {
        directory = home.appendingPathComponent("tls", isDirectory: true)
    }

    var hasSafePermissions: Bool {
        check(directory, type: S_IFDIR, allowedPermissions: 0o700)
            && check(certificate, type: S_IFREG, allowedPermissions: 0o644)
            && check(privateKey, type: S_IFREG, allowedPermissions: 0o600)
    }

    /// Optional private trust anchor for the embedded workbench only.
    func loadLocalCA() -> SecCertificate? {
        let parent = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard parent >= 0 else { return nil }
        defer { close(parent) }
        var attributes = stat()
        guard fstat(parent, &attributes) == 0,
              isSafe(attributes, type: S_IFDIR, allowedPermissions: 0o700) else { return nil }

        let file = openat(parent, "ca.pem", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        let maximumBytes = 16 * 1024
        guard fstat(file, &attributes) == 0,
              isSafe(attributes, type: S_IFREG, allowedPermissions: 0o644),
              attributes.st_size <= maximumBytes,
              let data = try? handle.read(upToCount: maximumBytes + 1),
              data.count <= maximumBytes,
              let text = String(data: data, encoding: .ascii) else { return nil }

        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isNewline)
        guard lines.count >= 3, lines.first == "-----BEGIN CERTIFICATE-----",
              lines.last == "-----END CERTIFICATE-----",
              let der = Data(base64Encoded: lines.dropFirst().dropLast().joined()) else { return nil }
        return SecCertificateCreateWithData(nil, der as CFData)
    }

    private func check(_ url: URL, type: mode_t, allowedPermissions: mode_t) -> Bool {
        var attributes = stat()
        return lstat(url.path, &attributes) == 0
            && isSafe(attributes, type: type, allowedPermissions: allowedPermissions)
    }

    private func isSafe(_ attributes: stat, type: mode_t, allowedPermissions: mode_t) -> Bool {
        (attributes.st_mode & S_IFMT) == type
            && attributes.st_uid == geteuid()
            && (attributes.st_mode & 0o7777 & ~allowedPermissions) == 0
            && ((type == S_IFDIR && attributes.st_mode & 0o500 == 0o500)
                || (type == S_IFREG && attributes.st_mode & 0o400 != 0 && attributes.st_size > 0))
    }
}
