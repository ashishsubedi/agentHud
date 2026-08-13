import Foundation
import Observation

@MainActor
@Observable
final class SessionStore {
    var sessions: [String: AgentSession] = [:]
    var permissions: [String: PermissionRequest] = [:]
    var questions: [String: QuestionRequest] = [:]
    private(set) var sessionOrder: [String] = []
    private(set) var permissionOrder: [String] = []
    private(set) var questionOrder: [String] = []
    private var pendingCleanupTasks: [String: Task<Void, Never>] = [:]

    init() {}

    var statusIconName: String {
        if permissions.values.contains(where: { $0.state == .pending })
            || questions.values.contains(where: { $0.state == .pending }) {
            return "exclamationmark.shield.fill"
        } else if !sessions.isEmpty {
            return "shield.fill"
        } else {
            return "shield"
        }
    }

    func handleMessage(_ message: IPCMessage, connectionID: SocketServer.ConnectionID) {
        switch message.payload {
        case .sessionStarted(let payload):
            guard let sessionId = message.sessionId else { return }
            pendingCleanupTasks[sessionId]?.cancel()
            pendingCleanupTasks.removeValue(forKey: sessionId)
            if var existing = sessions[sessionId] {
                existing.displayName = payload.displayName
                if let projectPath = payload.projectPath, !projectPath.isEmpty {
                    existing.projectPath = projectPath
                }
                if let branch = payload.branch {
                    existing.branch = branch
                }
                if let activationContext = payload.activationContext {
                    existing.activationContext = activationContext
                }
                existing.connectionIDs.insert(connectionID)
                existing.lastUpdated = message.timestamp
                sessions[sessionId] = existing
            } else {
                for (oldId, oldSession) in sessions where oldId != sessionId {
                    if oldSession.connectionIDs == [connectionID] {
                        endSession(oldId)
                    }
                }
                sessionOrder.append(sessionId)
                let session = AgentSession(
                    sessionId: sessionId,
                    agent: message.agent,
                    displayName: payload.displayName,
                    projectPath: payload.projectPath ?? "",
                    branch: payload.branch,
                    status: .idle,
                    currentTool: nil,
                    connectionIDs: [connectionID],
                    lastUpdated: message.timestamp,
                    activationContext: payload.activationContext
                )
                sessions[sessionId] = session
            }

        case .sessionUpdated(let payload):
            guard let sessionId = message.sessionId, var session = sessions[sessionId] else { return }
            pendingCleanupTasks[sessionId]?.cancel()
            pendingCleanupTasks.removeValue(forKey: sessionId)
            let status = SessionStatus(rawValue: payload.status) ?? .idle
            session.status = status
            if status == .idle {
                session.currentTool = nil
                session.activityDetail = nil
            } else {
                session.currentTool = payload.currentTool
                session.activityDetail = payload.detail
            }
            session.connectionIDs.insert(connectionID)
            session.lastUpdated = message.timestamp
            sessions[sessionId] = session

        case .sessionEnded:
            guard let sessionId = message.sessionId else { return }
            guard let session = sessions[sessionId] else { return }
            guard session.connectionIDs.contains(connectionID) else { return }
            endSession(sessionId)

        case .permissionRequested(let payload):
            if permissions[payload.permissionId] != nil {
                return
            }
            permissionOrder.append(payload.permissionId)
            let request = PermissionRequest(
                permissionId: payload.permissionId,
                sessionId: message.sessionId ?? "",
                tool: payload.tool,
                description: payload.description,
                command: payload.command,
                workingDirectory: payload.workingDirectory,
                state: .pending,
                timestamp: message.timestamp,
                connectionID: connectionID
            )
            permissions[payload.permissionId] = request

        case .permissionResolve(let payload):
            _ = resolvePermission(id: payload.permissionId, decision: payload.decision)

        case .questionRequested(let payload):
            if payload.questions.isEmpty || questions[payload.questionId] != nil {
                return
            }
            questionOrder.append(payload.questionId)
            let request = QuestionRequest(
                questionId: payload.questionId,
                sessionId: message.sessionId ?? "",
                tool: payload.tool,
                questions: payload.questions,
                state: .pending,
                timestamp: message.timestamp,
                connectionID: connectionID
            )
            questions[payload.questionId] = request

        case .questionResolve(let payload):
            _ = resolveQuestion(id: payload.questionId, decision: payload.decision, answers: payload.answers)

        case .hello, .helloAck, .ack:
            break
        }
    }

    @discardableResult
    func resolvePermission(id: String, decision: PermissionDecision) -> PermissionRequest? {
        guard var request = permissions[id], request.state == .pending else { return nil }
        switch decision {
        case .approve, .always:
            request.state = .approved
        case .deny:
            request.state = .denied
        }
        permissions[id] = request
        permissionOrder.removeAll { $0 == id }
        return request
    }

    func handleConnectionDisconnected(connectionID: SocketServer.ConnectionID, debounceMs: Int = 0) {
        for (key, permission) in permissions {
            if permission.connectionID == connectionID && permission.state == .pending {
                permissions[key]?.state = .expired
                permissionOrder.removeAll { $0 == key }
            }
        }
        for (key, question) in questions {
            if question.connectionID == connectionID && question.state == .pending {
                questions[key]?.state = .expired
                questionOrder.removeAll { $0 == key }
            }
        }
        for (sessionId, var session) in sessions {
            session.connectionIDs.remove(connectionID)
            if session.connectionIDs.isEmpty {
                if debounceMs <= 0 {
                    sessions.removeValue(forKey: sessionId)
                    sessionOrder.removeAll { $0 == sessionId }
                } else {
                    sessions[sessionId] = session
                    pendingCleanupTasks[sessionId]?.cancel()
                    pendingCleanupTasks[sessionId] = Task { [weak self] in
                        try? await Task.sleep(nanoseconds: UInt64(debounceMs) * 1_000_000)
                        guard !Task.isCancelled else { return }
                        guard let self else { return }
                        if let s = self.sessions[sessionId], s.connectionIDs.isEmpty {
                            self.sessions.removeValue(forKey: sessionId)
                            self.sessionOrder.removeAll { $0 == sessionId }
                            self.pendingCleanupTasks.removeValue(forKey: sessionId)
                        }
                    }
                }
            } else {
                sessions[sessionId] = session
            }
        }
    }

    func resolveQuestion(id: String, decision: QuestionDecision, answers: [[String]] = []) -> QuestionRequest? {
        guard var request = questions[id], request.state == .pending else { return nil }
        switch decision {
        case .answer:
            request.state = .answered
        case .reject:
            request.state = .rejected
        }
        questions[id] = request
        questionOrder.removeAll { $0 == id }
        return request
    }

    private func endSession(_ sessionId: String) {
        pendingCleanupTasks[sessionId]?.cancel()
        pendingCleanupTasks.removeValue(forKey: sessionId)
        sessions.removeValue(forKey: sessionId)
        sessionOrder.removeAll { $0 == sessionId }
        for (key, permission) in permissions {
            if permission.sessionId == sessionId && permission.state == .pending {
                permissions[key]?.state = .cancelled
                permissionOrder.removeAll { $0 == key }
            }
        }
        for (key, question) in questions {
            if question.sessionId == sessionId && question.state == .pending {
                questions[key]?.state = .cancelled
                questionOrder.removeAll { $0 == key }
            }
        }
    }
}
