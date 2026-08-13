import SwiftUI

struct SessionListView: View {
    let sessions: [AgentSession]
    var showDetails: Bool = false
    var onActivate: ((AgentSession) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(sessions) { session in
                row(for: session)
            }
        }
    }

    @ViewBuilder
    private func row(for session: AgentSession) -> some View {
        let content = VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                // Status indicator dot
                StatusDotView(status: session.status)

                // Project name
                Text(session.displayName.isEmpty ? session.agent : session.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)

                // Git Branch identifier
                if let branch = session.branch, !branch.isEmpty {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 8, weight: .semibold))
                        Text(branch)
                            .font(.system(size: 11, weight: .regular))
                            .lineLimit(1)
                    }
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.04))
                    .cornerRadius(4)
                }

                Spacer(minLength: 8)

                // Action badge (tool, thinking, or last completed tool)
                if let badge = actionBadge(for: session) {
                    HStack(spacing: 3) {
                        Image(systemName: badge.icon)
                            .font(.system(size: 8, weight: .medium))
                        Text(badge.text)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .foregroundColor(badge.fgColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(badge.bgColor)
                    .cornerRadius(4)
                    .frame(maxWidth: 120, alignment: .trailing)
                }

                // Agent tag (Rightmost, always present)
                if !session.agent.isEmpty {
                    AgentTagView(agent: session.agent)
                }
            }

            // Optional activity detail sub-line
            if showDetails {
                if let detail = session.activityDetail, !detail.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundColor(.secondary.opacity(0.7))
                        Text(detail)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.leading, 15)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                } else if session.status == .working && (session.currentTool == nil || session.currentTool!.isEmpty) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundColor(.purple.opacity(0.7))
                        Text("Thinking...")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.leading, 15)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)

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
        if session.status == .working {
            if let tool = session.currentTool, !tool.isEmpty {
                return ActionBadge(
                    text: tool,
                    icon: toolIconName(for: tool),
                    fgColor: .primary,
                    bgColor: Color.primary.opacity(0.08)
                )
            } else {
                return ActionBadge(
                    text: "thinking",
                    icon: "sparkles",
                    fgColor: Color.purple,
                    bgColor: Color.purple.opacity(0.12)
                )
            }
        } else {
            if let last = session.lastTool ?? session.currentTool, !last.isEmpty {
                return ActionBadge(
                    text: last,
                    icon: "checkmark",
                    fgColor: .secondary.opacity(0.85),
                    bgColor: Color.primary.opacity(0.04)
                )
            }
            return nil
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

    var body: some View {
        ZStack {
            if status == .working {
                Circle()
                    .fill(Color.green.opacity(0.25))
                    .frame(width: 12, height: 12)
                Circle()
                    .fill(Color.green)
                    .frame(width: 7, height: 7)
            } else {
                Circle()
                    .fill(Color.gray.opacity(0.6))
                    .frame(width: 7, height: 7)
            }
        }
        .frame(width: 12, height: 12)
    }
}

private struct AgentTagView: View {
    let agent: String

    var body: some View {
        let (bgColor, fgColor) = tagColors(for: agent)
        Text(agent)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundColor(fgColor)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(bgColor)
            .cornerRadius(4)
    }

    private func tagColors(for agent: String) -> (Color, Color) {
        switch agent.lowercased() {
        case "agy":
            return (Color.indigo.opacity(0.12), Color.indigo)
        case "opencode":
            return (Color.orange.opacity(0.14), Color.orange)
        default:
            return (Color.primary.opacity(0.06), Color.secondary)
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
