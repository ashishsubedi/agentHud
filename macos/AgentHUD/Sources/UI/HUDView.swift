import SwiftUI

struct HUDView: View {
    let store: SessionStore

    private var pendingPermissions: [PermissionRequest] {
        store.permissions.values.filter { $0.state == .pending }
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
                        PermissionView(request: request) { decision in
                            let resolveMessage = IPCMessage(
                                version: 1,
                                id: UUID().uuidString,
                                timestamp: Date(),
                                agent: "agenthud",
                                sessionId: request.sessionId,
                                type: .permissionResolve,
                                payload: .permissionResolve(
                                    PermissionResolvePayload(permissionId: request.permissionId, decision: decision)
                                )
                            )
                            store.handleMessage(resolveMessage, connectionID: request.connectionID)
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
                SessionListView(sessions: Array(store.sessions.values))
            }

            Divider()

            // Footer
            HStack {
                Spacer()
                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: .command)
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}
