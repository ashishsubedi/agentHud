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

    var body: some View {
        VStack(alignment: .leading, spacing: 8 * scale) {
            // Interactive Header, Tool Info, and Command area (Clicking navigates to session)
            VStack(alignment: .leading, spacing: 6 * scale) {
                // Session Header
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
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 10 * scale))
                                .foregroundColor(.secondary.opacity(0.7))
                        }
                    }
                    .padding(.bottom, 2)
                }

                // Hero-style Warning Header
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

                if let description = request.description, !description.isEmpty, description != request.command {
                    Text(description)
                        .font(.system(size: 11.5 * scale))
                        .foregroundColor(.secondary)
                }

                // Monospaced Command Code Box
                if let command = request.command, !command.isEmpty {
                    Text(command)
                        .font(.system(size: 11.5 * scale, weight: .medium, design: .monospaced))
                        .foregroundColor(.primary.opacity(0.95))
                        .padding(8 * scale)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.35))
                        .cornerRadius(6 * scale)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6 * scale)
                                .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                        )
                }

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
            .contentShape(Rectangle())
            .onTapGesture {
                onActivate?()
            }
            .onHover { hovering in
                if onActivate != nil {
                    if hovering {
                        NSCursor.pointingHand.push()
                    } else {
                        NSCursor.pop()
                    }
                }
            }

            // Action Buttons Row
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
        .padding(12 * scale)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.55))
        .cornerRadius(10 * scale)
        .overlay(
            RoundedRectangle(cornerRadius: 10 * scale)
                .stroke(Color.white.opacity(0.1), lineWidth: 0.75)
        )
    }
}
