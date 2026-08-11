import Foundation

public enum SessionStatus: String, Codable, Sendable, Equatable {
    case idle
    case working
}

public struct AgentSession: Identifiable, Sendable, Equatable {
    public var id: String { sessionId }
    public let sessionId: String
    public let agent: String
    public var displayName: String
    public var projectPath: String
    public var branch: String?
    public var status: SessionStatus
    public var currentTool: String?
    public let connectionID: Int
    public var lastUpdated: Date

    public init(
        sessionId: String,
        agent: String,
        displayName: String,
        projectPath: String,
        branch: String? = nil,
        status: SessionStatus = .idle,
        currentTool: String? = nil,
        connectionID: Int,
        lastUpdated: Date = Date()
    ) {
        self.sessionId = sessionId
        self.agent = agent
        self.displayName = displayName
        self.projectPath = projectPath
        self.branch = branch
        self.status = status
        self.currentTool = currentTool
        self.connectionID = connectionID
        self.lastUpdated = lastUpdated
    }
}
