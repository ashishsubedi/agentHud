import SwiftUI

struct SessionListView: View {
    let sessions: [AgentSession]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(sessions) { session in
                HStack(spacing: 8) {
                    Circle()
                        .fill(session.status == .working ? Color.green : Color.gray)
                        .frame(width: 8, height: 8)

                    Text(session.displayName.isEmpty ? session.agent : session.displayName)
                        .font(.body)
                        .fontWeight(.medium)

                    if let branch = session.branch, !branch.isEmpty {
                        Text(branch)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.05))
                            .cornerRadius(4)
                    }

                    Spacer()

                    if let tool = session.currentTool, !tool.isEmpty {
                        Text(tool)
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.1))
                            .cornerRadius(4)
                    }

                    Text(session.status == .working ? "Working" : "Idle")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
    }
}
