import Foundation

/// Resolves and prepares Agent HUD's Application Support directory.
enum AppSupport {
    /// The subdirectory name under the Application Support base.
    static let directoryName = "AgentHUD"

    /// Resolves `~/Library/Application Support/AgentHUD` relative to an
    /// injected base URL. The base is the platform's Application Support
    /// directory in production; tests inject a temporary directory.
    static func directoryURL(in base: URL) -> URL {
        base.appendingPathComponent(directoryName, isDirectory: true)
    }

    /// Ensures the Application Support directory exists with POSIX
    /// permissions exactly `0700`, returning its URL.
    ///
    /// 0700 matters: this directory will hold the agent IPC socket
    /// (plan §6), and only the same user must be able to connect to it.
    /// Group/other access would let another local account read or write
    /// the socket and resolve (or spoof) permission decisions.
    static func prepareDirectory(in base: URL) throws -> URL {
        let url = directoryURL(in: base)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }
}