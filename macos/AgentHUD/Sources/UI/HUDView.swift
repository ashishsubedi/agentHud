import SwiftUI

struct HUDView: View {
    let store: SessionStore
    var onResolve: ((String, PermissionDecision) -> Void)? = nil

    private var pendingPermissions: [PermissionRequest] {
        store.permissionOrder.compactMap { store.permissions[$0] }.filter { $0.state == .pending }
    }

    var orderedSessions: [AgentSession] {
        let sessions = store.sessionOrder.compactMap { store.sessions[$0] }
        let priority: [String: Int] = Dictionary(
            uniqueKeysWithValues: pendingPermissions.enumerated().map { ($0.element.sessionId, $0.offset) }
        )
        return sessions.enumerated().sorted { lhs, rhs in
            let left = priority[lhs.element.sessionId] ?? sessions.count + lhs.offset
            let right = priority[rhs.element.sessionId] ?? sessions.count + rhs.offset
            return left < right
        }
        .map(\.element)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                Image(systemName: store.statusIconName)
                    .font(.title3)
                    .foregroundColor(pendingPermissions.isEmpty ? .primary : .orange)
                Text("Agent HUD")
                    .font(.title3)
                    .fontWeight(.bold)
                Spacer()
            }

            // Pending permissions (top priority)
            if !pendingPermissions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(pendingPermissions) { request in
                        let session = store.sessions[request.sessionId]
                        PermissionView(
                            request: request,
                            sessionDisplayName: session?.displayName ?? request.sessionId,
                            projectPath: session?.projectPath
                        ) { decision in
                            if let onResolve {
                                onResolve(request.permissionId, decision)
                            } else {
                                store.resolvePermission(id: request.permissionId, decision: decision)
                            }
                        }
                    }
                }
            }

            // Sessions list or Empty state
            if store.sessions.isEmpty {
                Text("No active agent sessions")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
            } else {
                SessionListView(sessions: orderedSessions)
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}
