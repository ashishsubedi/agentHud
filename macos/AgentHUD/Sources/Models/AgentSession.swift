import Foundation

public enum SessionStatus: String, Codable, Sendable, Equatable {
    case idle
    case working
}

public struct SessionActivationContext: Codable, Equatable, Sendable {
    public var application: String?
    public var pid: Int32?

    public init(application: String? = nil, pid: Int32? = nil) {
        self.application = application
        self.pid = pid
    }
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
    public var lastTool: String?
    public var activityDetail: String?
    public var connectionIDs: Set<Int>
    public var connectionID: Int { connectionIDs.first ?? 0 }
    public var lastUpdated: Date
    public var activationContext: SessionActivationContext?

    public init(
        sessionId: String,
        agent: String,
        displayName: String,
        projectPath: String,
        branch: String? = nil,
        status: SessionStatus = .idle,
        currentTool: String? = nil,
        lastTool: String? = nil,
        activityDetail: String? = nil,
        connectionID: Int? = nil,
        connectionIDs: Set<Int> = [],
        lastUpdated: Date = Date(),
        activationContext: SessionActivationContext? = nil
    ) {
        self.sessionId = sessionId
        self.agent = agent
        self.displayName = displayName
        self.projectPath = projectPath
        self.branch = branch
        self.status = status
        self.currentTool = currentTool
        self.lastTool = lastTool ?? currentTool
        self.activityDetail = activityDetail
        var resolvedIDs = connectionIDs
        if let connectionID {
            resolvedIDs.insert(connectionID)
        }
        self.connectionIDs = resolvedIDs
        self.lastUpdated = lastUpdated
        self.activationContext = activationContext
    }
}
