import SwiftUI

struct PermissionView: View {
    let request: PermissionRequest
    var sessionDisplayName: String? = nil
    var projectPath: String? = nil
    var agent: String? = nil
    var isActivatable: Bool = false
    var scale: CGFloat = 1.0
    var onActivate: (() -> Void)? = nil
    var onResolve: ((PermissionDecision) -> Void)?

    @State private var isCardHovered: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8 * scale) {
            interactiveCardBody
            actionButtonsRow
        }
        .padding(12 * scale)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.55))
        .cornerRadius(10 * scale)
        .overlay(
            RoundedRectangle(cornerRadius: 10 * scale)
                .stroke(isCardHovered && onActivate != nil ? Color.accentColor.opacity(0.3) : Color.white.opacity(0.1), lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private var interactiveCardBody: some View {
        VStack(alignment: .leading, spacing: 6 * scale) {
            sessionHeaderView
            warningHeaderView

            if let description = request.description, !description.isEmpty, description != request.command {
                Text(description)
                    .font(.system(size: 11.5 * scale))
                    .foregroundColor(.secondary)
            }

            commandBoxView
            workingDirView
        }
        .padding(6 * scale)
        .background(
            RoundedRectangle(cornerRadius: 8 * scale)
                .fill(isCardHovered && onActivate != nil ? Color.white.opacity(0.06) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onActivate?()
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isCardHovered = hovering
            }
            if onActivate != nil {
                if hovering {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
            }
        }
        .help(onActivate != nil ? "Click to jump to this session in terminal" : "")
    }

    @ViewBuilder
    private var sessionHeaderView: some View {
        if let sessionDisplayName, !sessionDisplayName.isEmpty {
            HStack(spacing: 6 * scale) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 8 * scale, height: 8 * scale)
                Text(sessionDisplayName)
                    .font(.system(size: 11 * scale, weight: .bold))
                    .foregroundColor(.primary)
                if let agent, !agent.isEmpty {
                    Text(agent)
                        .font(.system(size: 9.5 * scale, weight: .semibold))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 5 * scale)
                        .padding(.vertical, 1.5 * scale)
                        .background(Color.primary.opacity(0.06))
                        .cornerRadius(4 * scale)
                }
                if let projectPath, !projectPath.isEmpty {
                    Text(projectPath)
                        .font(.system(size: 9.5 * scale))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                if onActivate != nil {
                    HStack(spacing: 3 * scale) {
                        Text("Jump to terminal")
                            .font(.system(size: 9 * scale, weight: .medium))
                            .opacity(isCardHovered ? 1.0 : 0.0)
                        Image(systemName: isCardHovered ? "arrow.up.forward.app.fill" : "arrow.up.forward.app")
                            .font(.system(size: 10.5 * scale, weight: .semibold))
                    }
                    .foregroundColor(isCardHovered ? .accentColor : .secondary.opacity(0.6))
                    .scaleEffect(isCardHovered ? 1.08 : 1.0)
                }
            }
            .padding(.bottom, 2)
        }
    }

    @ViewBuilder
    private var warningHeaderView: some View {
        HStack(spacing: 6 * scale) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.yellow)
                .font(.system(size: 13 * scale, weight: .semibold))
            Text("Permission Request")
                .font(.system(size: 13 * scale, weight: .bold))
                .foregroundColor(.primary)
            Spacer()
            Text("tool: \(request.tool)")
                .font(.system(size: 11 * scale, weight: .medium, design: .monospaced))
                .foregroundColor(.secondary)
        }
    }

    @ViewBuilder
    private var commandBoxView: some View {
        if let command = request.command, !command.isEmpty {
            Text(command)
                .font(.system(size: 11.5 * scale, weight: .medium, design: .monospaced))
                .foregroundColor(.primary.opacity(0.95))
                .padding(8 * scale)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.black.opacity(isCardHovered ? 0.45 : 0.35))
                .cornerRadius(6 * scale)
                .overlay(
                    RoundedRectangle(cornerRadius: 6 * scale)
                        .stroke(isCardHovered ? Color.accentColor.opacity(0.35) : Color.white.opacity(0.08), lineWidth: 0.75)
                )
        }
    }

    @ViewBuilder
    private var workingDirView: some View {
        if let workingDir = request.workingDirectory, !workingDir.isEmpty {
            HStack(spacing: 4 * scale) {
                Image(systemName: "folder")
                    .font(.system(size: 10 * scale))
                Text(workingDir)
                    .font(.system(size: 10 * scale))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .foregroundColor(.secondary)
        }
    }

    @ViewBuilder
    private var actionButtonsRow: some View {
        HStack(spacing: 8 * scale) {
            Button {
                onResolve?(.approve)
            } label: {
                Text("Approve")
                    .font(.system(size: 12 * scale, weight: .semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)

            Button(role: .cancel) {
                onResolve?(.deny)
            } label: {
                Text("Deny")
                    .font(.system(size: 12 * scale, weight: .medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            Button {
                onResolve?(.always)
            } label: {
                Text("Always Allow")
                    .font(.system(size: 12 * scale, weight: .medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
        }
        .padding(.top, 4 * scale)
    }
}
