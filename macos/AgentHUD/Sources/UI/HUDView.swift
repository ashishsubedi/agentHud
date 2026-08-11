import SwiftUI

struct HUDView: View {
    let store: SessionStore
    var onResolve: ((String, PermissionDecision) -> Void)? = nil
    var onActivateSession: ((String) -> Void)? = nil

    private var pendingPermissions: [PermissionRequest] {
        store.permissionOrder.compactMap { store.permissions[$0] }.filter { $0.state == .pending }
    }

    var orderedSessions: [AgentSession] {
        store.sessionOrder.compactMap { store.sessions[$0] }
    }

    var body: some View {
        ScrollView {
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
                                projectPath: session?.projectPath,
                                isActivatable: session?.activationContext != nil,
                                onActivate: {
                                    if let onActivateSession {
                                        onActivateSession(request.sessionId)
                                    }
                                }
                            ) { decision in
                                if let onResolve {
                                    onResolve(request.permissionId, decision)
                                } else {
                                    store.resolvePermission(id: request.permissionId, decision: decision)
                                }
                            }
                        }
                    }

                    Divider()
                }

                // Sessions list or Empty state
                if store.sessions.isEmpty {
                    Text("No active agent sessions")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 8)
                } else {
                    SessionListView(
                        sessions: orderedSessions,
                        onActivate: onActivateSession.map { activate in
                            { session in activate(session.sessionId) }
                        }
                    )
                }
            }
            .padding(16)
            .frame(width: 320)
        }
        .frame(maxHeight: 480)
    }
}
