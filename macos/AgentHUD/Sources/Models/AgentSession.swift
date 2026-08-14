import Foundation

public enum SessionStatus: String, Codable, Sendable, Equatable {
    case idle
    case working
}

public enum TerminalTargetKind: String, Codable, Sendable, Equatable {
    case herdr
    case tmux
    case ghostty
    case iterm2
}

public struct TerminalTarget: Codable, Equatable, Sendable {
    public var kind: TerminalTargetKind
    public var paneId: String?
    public var tabId: String?
    public var workspaceId: String?
    public var socketPath: String?
    public var tty: String?
    public var processPid: Int32?

    public init(
        kind: TerminalTargetKind,
        paneId: String? = nil,
        tabId: String? = nil,
        workspaceId: String? = nil,
        socketPath: String? = nil,
        tty: String? = nil,
        processPid: Int32? = nil
    ) {
        self.kind = kind
        self.paneId = paneId
        self.tabId = tabId
        self.workspaceId = workspaceId
        self.socketPath = socketPath
        self.tty = tty
        self.processPid = processPid
    }
}

public struct SessionActivationContext: Codable, Equatable, Sendable {
    public var application: String?
    public var pid: Int32?
    public var terminalTarget: TerminalTarget?

    public init(
        application: String? = nil,
        pid: Int32? = nil,
        terminalTarget: TerminalTarget? = nil
    ) {
        self.application = application
        self.pid = pid
        self.terminalTarget = terminalTarget
    }
}

public enum NavigationCapability: Sendable, Equatable {
    case exactTarget(TerminalTargetKind)
    case hostAppOnly
    case none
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

extension AgentSession {
    public var navigationCapability: NavigationCapability {
        guard let ctx = activationContext else { return .none }
        if let target = ctx.terminalTarget {
            return .exactTarget(target.kind)
        }
        if ctx.pid != nil || ctx.application != nil {
            return .hostAppOnly
        }
        return .none
    }
}
