import Foundation
import Observation

@MainActor
@Observable
final class SessionStore {
    var sessions: [String: AgentSession] = [:]
    var permissions: [String: PermissionRequest] = [:]
    private(set) var sessionOrder: [String] = []
    private(set) var permissionOrder: [String] = []

    init() {}

    var statusIconName: String {
        if permissions.values.contains(where: { $0.state == .pending }) {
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
            if sessions[sessionId] == nil {
                sessionOrder.append(sessionId)
            }
            let session = AgentSession(
                sessionId: sessionId,
                agent: message.agent,
                displayName: payload.displayName,
                projectPath: payload.projectPath ?? "",
                branch: payload.branch,
                status: .idle,
                currentTool: nil,
                connectionID: connectionID,
                lastUpdated: message.timestamp,
                activationContext: payload.activationContext
            )
            sessions[sessionId] = session

        case .sessionUpdated(let payload):
            guard let sessionId = message.sessionId, var session = sessions[sessionId] else { return }
            let status = SessionStatus(rawValue: payload.status) ?? .idle
            session.status = status
            session.currentTool = payload.currentTool
            session.lastUpdated = message.timestamp
            sessions[sessionId] = session

        case .sessionEnded:
            guard let sessionId = message.sessionId else { return }
            sessions.removeValue(forKey: sessionId)
            sessionOrder.removeAll { $0 == sessionId }
            for (key, permission) in permissions {
                if permission.sessionId == sessionId && permission.state == .pending {
                    permissions[key]?.state = .cancelled
                    permissionOrder.removeAll { $0 == key }
                }
            }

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

    func handleConnectionDisconnected(connectionID: SocketServer.ConnectionID) {
        for (key, permission) in permissions {
            if permission.connectionID == connectionID && permission.state == .pending {
                permissions[key]?.state = .expired
                permissionOrder.removeAll { $0 == key }
            }
        }
        sessions = sessions.filter { $0.value.connectionID != connectionID }
        sessionOrder = sessionOrder.filter { sessions[$0] != nil }
    }
}
