import Foundation

/// Durable generation fence for account-local files. A fresh authenticated
/// lifecycle may reopen storage without reviving any previously opened handle.
struct FileLifecycleFence: Sendable {
    let url: URL
    private let generation: String

    init(dataURL: URL) {
        url = dataURL.appendingPathExtension("lifecycle")
        generation = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    func check(readOnly: Bool = false) throws {
        let current: String
        if FileManager.default.fileExists(atPath: url.path) {
            current = try String(contentsOf: url, encoding: .utf8)
        } else {
            current = ""
        }
        guard current == generation, readOnly || !current.hasPrefix("frozen:") else {
            throw DataError.lifecycleFrozen
        }
    }

    func freeze() throws {
        try write("frozen:\(UUID().uuidString)")
    }

    func reopen() throws {
        try write("active:\(UUID().uuidString)")
    }

    private func write(_ value: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try Data(value.utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
