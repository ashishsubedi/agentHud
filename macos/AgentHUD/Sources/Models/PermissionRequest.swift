import Foundation

public enum PermissionState: String, Codable, Sendable, Equatable {
    case pending
    case approved
    case denied
    case expired
    case cancelled
}

public struct PermissionRequest: Identifiable, Sendable, Equatable {
    public var id: String { permissionId }
    public let permissionId: String
    public let sessionId: String
    public let tool: String
    public let description: String?
    public let command: String?
    public let workingDirectory: String?
    public var state: PermissionState
    public let timestamp: Date
    public let connectionID: Int

    public init(
        permissionId: String,
        sessionId: String,
        tool: String,
        description: String? = nil,
        command: String? = nil,
        workingDirectory: String? = nil,
        state: PermissionState = .pending,
        timestamp: Date = Date(),
        connectionID: Int
    ) {
        self.permissionId = permissionId
        self.sessionId = sessionId
        self.tool = tool
        self.description = description
        self.command = command
        self.workingDirectory = workingDirectory
        self.state = state
        self.timestamp = timestamp
        self.connectionID = connectionID
    }
}
