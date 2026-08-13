import SwiftUI

struct PermissionView: View {
    let request: PermissionRequest
    var sessionDisplayName: String? = nil
    var projectPath: String? = nil
    var agent: String? = nil
    var isActivatable: Bool = false
    var onActivate: (() -> Void)? = nil
    var onResolve: ((PermissionDecision) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let sessionDisplayName, !sessionDisplayName.isEmpty {
                let header = HStack(spacing: 6) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 8, height: 8)
                    Text(sessionDisplayName)
                        .font(.caption.bold())
                    if let agent, !agent.isEmpty {
                        Text(agent)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.06))
                            .cornerRadius(4)
                    }
                    if let projectPath, !projectPath.isEmpty {
                        Text(projectPath)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .padding(.bottom, 2)

                if let onActivate {
                    Button {
                        onActivate()
                    } label: {
                        header
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open \(sessionDisplayName) session")
                } else {
                    header
                }
            }

            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
                Text(request.tool)
                    .font(.headline)
                Spacer()
                Text("Permission Required")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            if let description = request.description, !description.isEmpty {
                Text(description)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }

            if let command = request.command, !command.isEmpty {
                Text(command)
                    .font(.system(.caption, design: .monospaced))
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05))
                    .cornerRadius(6)
            }

            if let workingDir = request.workingDirectory, !workingDir.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "folder")
                        .font(.caption)
                    Text(workingDir)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .foregroundColor(.secondary)
            }

            HStack(spacing: 12) {
                Button(role: .cancel) {
                    onResolve?(.deny)
                } label: {
                    Text("Deny")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    onResolve?(.always)
                } label: {
                    Text("Always")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    onResolve?(.approve)
                } label: {
                    Text("Approve")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.top, 4)
        }
        .padding(12)
        .background(Color.orange.opacity(0.08))
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.orange.opacity(0.2), lineWidth: 1)
        )
    }
}
