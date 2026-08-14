import SwiftUI

struct SessionListView: View {
    let sessions: [AgentSession]
    var showDetails: Bool = false
    var scale: CGFloat = 1.0
    var onActivate: ((AgentSession) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6 * scale) {
            // Section Header
            HStack {
                Text("Active Agent Sessions")
                    .font(.system(size: 11.5 * scale, weight: .bold))
                    .foregroundColor(.secondary)
                Spacer()
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 2)

            ForEach(sessions) { session in
                row(for: session)
            }
        }
    }

    @ViewBuilder
    private func row(for session: AgentSession) -> some View {
        let content = VStack(alignment: .leading, spacing: 4 * scale) {
            HStack(spacing: 7 * scale) {
                // Status indicator dot
                StatusDotView(status: session.status, scale: scale)

                // Project name
                Text(session.displayName.isEmpty ? session.agent : session.displayName)
                    .font(.system(size: 13 * scale, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)

                // Git Branch identifier
                if let branch = session.branch, !branch.isEmpty {
                    HStack(spacing: 3 * scale) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 8.5 * scale, weight: .semibold))
                        Text(branch)
                            .font(.system(size: 11 * scale, weight: .regular))
                            .lineLimit(1)
                    }
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 5 * scale)
                    .padding(.vertical, 2 * scale)
                    .background(Color.primary.opacity(0.05))
                    .cornerRadius(4 * scale)
                }

                Spacer(minLength: 8 * scale)

                // Live activity / action badge
                if let badge = actionBadge(for: session) {
                    HStack(spacing: 4 * scale) {
                        Image(systemName: badge.icon)
                            .font(.system(size: 8.5 * scale, weight: .medium))
                        Text(badge.text)
                            .font(.system(size: 10.5 * scale, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .foregroundColor(badge.fgColor)
                    .padding(.horizontal, 6 * scale)
                    .padding(.vertical, 2 * scale)
                    .background(badge.bgColor)
                    .cornerRadius(4 * scale)
                }

                // Agent tag (Rightmost, always present)
                if !session.agent.isEmpty {
                    AgentTagView(agent: session.agent, scale: scale)
                }
            }

            // Optional activity detail sub-line (shown when details are enabled or working)
            if showDetails && session.status == .working {
                if let detail = session.activityDetail, !detail.isEmpty {
                    HStack(spacing: 4 * scale) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 8 * scale, weight: .semibold))
                            .foregroundColor(.secondary.opacity(0.7))
                        Text(detail)
                            .font(.system(size: 10.5 * scale, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.leading, 15 * scale)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                } else if session.currentTool == nil || session.currentTool!.isEmpty {
                    HStack(spacing: 4 * scale) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 8 * scale, weight: .semibold))
                            .foregroundColor(.purple.opacity(0.7))
                        Text("Thinking...")
                            .font(.system(size: 10.5 * scale, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.leading, 15 * scale)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .padding(.horizontal, 8 * scale)
        .padding(.vertical, 6 * scale)

        if let onActivate {
            Button {
                onActivate(session)
            } label: {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(SessionRowButtonStyle())
            .accessibilityLabel("\(session.displayName) session, \(session.status == .working ? "Working" : "Idle")")
        } else {
            content
        }
    }

    private struct ActionBadge {
        let text: String
        let icon: String
        let fgColor: Color
        let bgColor: Color
    }

    private func actionBadge(for session: AgentSession) -> ActionBadge? {
        guard session.status == .working else { return nil }
        if let tool = session.currentTool, !tool.isEmpty {
            return ActionBadge(
                text: tool,
                icon: toolIconName(for: tool),
                fgColor: .primary,
                bgColor: Color.primary.opacity(0.08)
            )
        } else {
            return ActionBadge(
                text: "Thinking...",
                icon: "sparkles",
                fgColor: Color.purple,
                bgColor: Color.purple.opacity(0.12)
            )
        }
    }

    private func toolIconName(for tool: String) -> String {
        let t = tool.lowercased()
        if t.contains("command") || t.contains("bash") || t.contains("sh") || t.contains("terminal") {
            return "terminal"
        } else if t.contains("file") || t.contains("read") || t.contains("write") || t.contains("edit") {
            return "doc.text"
        } else if t.contains("search") || t.contains("grep") || t.contains("find") {
            return "magnifyingglass"
        } else if t.contains("question") || t.contains("ask") {
            return "questionmark.bubble"
        } else {
            return "gearshape"
        }
    }
}

private struct StatusDotView: View {
    let status: SessionStatus
    var scale: CGFloat = 1.0

    var body: some View {
        ZStack {
            if status == .working {
                Circle()
                    .fill(Color.green.opacity(0.25))
                    .frame(width: 12 * scale, height: 12 * scale)
                Circle()
                    .fill(Color.green)
                    .frame(width: 7 * scale, height: 7 * scale)
            } else {
                Circle()
                    .fill(Color.gray.opacity(0.6))
                    .frame(width: 7 * scale, height: 7 * scale)
            }
        }
        .frame(width: 12 * scale, height: 12 * scale)
    }
}

private struct AgentTagView: View {
    let agent: String
    var scale: CGFloat = 1.0

    var body: some View {
        let (bgColor, fgColor) = tagColors(for: agent)
        Text(agent)
            .font(.system(size: 10 * scale, weight: .semibold, design: .rounded))
            .foregroundColor(fgColor)
            .padding(.horizontal, 6 * scale)
            .padding(.vertical, 2.5 * scale)
            .background(bgColor)
            .cornerRadius(4 * scale)
    }

    private func tagColors(for agent: String) -> (Color, Color) {
        switch agent.lowercased() {
        case "agy":
            return (Color.indigo.opacity(0.18), Color.indigo)
        case "opencode":
            return (Color.orange.opacity(0.18), Color.orange)
        default:
            return (Color.primary.opacity(0.08), Color.secondary)
        }
    }
}

private struct SessionRowButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(configuration.isPressed ? Color.primary.opacity(0.10) : (isHovered ? Color.primary.opacity(0.05) : Color.clear))
            )
            .onHover { hovering in
                isHovered = hovering
                if hovering {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
            }
    }
}
