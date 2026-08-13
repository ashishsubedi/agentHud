import SwiftUI

struct SessionListView: View {
    let sessions: [AgentSession]
    var onActivate: ((AgentSession) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(sessions) { session in
                row(for: session)
            }
        }
    }

    @ViewBuilder
    private func row(for session: AgentSession) -> some View {
        let content = HStack(spacing: 8) {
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

            if !session.agent.isEmpty {
                Text(session.agent)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06))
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
        .padding(.horizontal, 4)
        .padding(.vertical, 4)

        if let onActivate {
            Button {
                onActivate(session)
            } label: {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(SessionRowButtonStyle())
            .accessibilityLabel("Open \(session.displayName) session")
        } else {
            content
        }
    }
}

private struct SessionRowButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(configuration.isPressed ? Color.primary.opacity(0.12) : (isHovered ? Color.primary.opacity(0.05) : Color.clear))
            )
            .onHover { hovering in
                isHovered = hovering
            }
    }
}
