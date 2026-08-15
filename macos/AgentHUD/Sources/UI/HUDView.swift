import SwiftUI

struct HUDView: View {
    let store: SessionStore
    var isFloating: Bool = false
    var onResolve: ((String, PermissionDecision) -> Void)? = nil
    var onResolveQuestion: ((String, QuestionDecision, [[String]]) -> Void)? = nil
    var onActivateSession: ((String) -> Void)? = nil
    var onToggleFloat: (() -> Void)? = nil
    var onCloseFloat: (() -> Void)? = nil
    var onHeightChange: ((CGFloat) -> Void)? = nil

    @AppStorage("agentHUD.showActivityDetails") private var showActivityDetails: Bool = false
    @State private var contentHeight: CGFloat = minHeight

    static let hudWidth: CGFloat = 360
    static let floatWidth: CGFloat = 420
    static let floatMinWidth: CGFloat = 320
    static let floatMaxWidth: CGFloat = 760
    static let minHeight: CGFloat = 260
    static let floatMinHeight: CGFloat = 340
    static let maxHeight: CGFloat = max(450, (NSScreen.main?.visibleFrame.height ?? 900) / 2)
    static let floatMaxHeight: CGFloat = max(floatMinHeight + 100, (NSScreen.main?.visibleFrame.height ?? 900) * 0.75)

    var currentWidth: CGFloat {
        isFloating ? Self.floatWidth : Self.hudWidth
    }

    static func clampedSize(idealHeight: CGFloat, isFloating: Bool = false) -> CGSize {
        let width = isFloating ? floatWidth : hudWidth
        let minH = isFloating ? floatMinHeight : minHeight
        let maxH = isFloating ? floatMaxHeight : maxHeight
        return CGSize(
            width: width,
            height: min(max(idealHeight, minH), maxH)
        )
    }

    static func nextHeight(current: CGFloat, contentHeight: CGFloat, isFloating: Bool = false) -> CGFloat? {
        let clamped = clampedSize(idealHeight: contentHeight, isFloating: isFloating).height
        return clamped == current ? nil : clamped
    }

    private struct ContentHeightKey: PreferenceKey {
        static var defaultValue: CGFloat { 0 }
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
            value = max(value, nextValue())
        }
    }

    private var pendingPermissions: [PermissionRequest] {
        store.permissionOrder.compactMap { store.permissions[$0] }.filter { $0.state == .pending }
    }

    var pendingQuestions: [QuestionRequest] {
        store.questionOrder.compactMap { store.questions[$0] }.filter { $0.state == .pending }
    }

    var orderedSessions: [AgentSession] {
        store.sessionOrder.compactMap { store.sessions[$0] }
    }

    var body: some View {
        GeometryReader { geo in
            let scale: CGFloat = isFloating ? max(0.85, min(1.35, geo.size.width / 420.0)) : 1.0

            ScrollView {
                VStack(alignment: .leading, spacing: 12 * scale) {
                    // Header Bar
                    HStack(spacing: 8 * scale) {
                        Image(systemName: store.statusIconName)
                            .font(.system(size: 15 * scale, weight: .semibold))
                            .foregroundColor(pendingPermissions.isEmpty && pendingQuestions.isEmpty ? .primary : .orange)
                        Text("Agent HUD")
                            .font(.system(size: 14 * scale, weight: .bold))

                        Spacer()

                        // Activity detail toggle button
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                showActivityDetails.toggle()
                            }
                        } label: {
                            Image(systemName: showActivityDetails ? "text.badge.minus" : "text.badge.plus")
                                .font(.system(size: 11 * scale, weight: .medium))
                                .foregroundColor(showActivityDetails ? .accentColor : .secondary)
                                .padding(5 * scale)
                                .background(showActivityDetails ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
                                .clipShape(RoundedRectangle(cornerRadius: 5 * scale))
                        }
                        .buttonStyle(.plain)
                        .help(showActivityDetails ? "Hide activity details" : "Show activity details")

                        if isFloating {
                            // Close button in floating mode (placed beside plus button)
                            if let onCloseFloat {
                                Button {
                                    onCloseFloat()
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 11 * scale, weight: .medium))
                                        .foregroundColor(.secondary)
                                        .padding(5 * scale)
                                        .background(Color.primary.opacity(0.04))
                                        .clipShape(RoundedRectangle(cornerRadius: 5 * scale))
                                }
                                .buttonStyle(.plain)
                                .help("Close floating HUD")
                            }
                        } else {
                            // Float / Pin toggle button in popover mode
                            if let onToggleFloat {
                                Button {
                                    onToggleFloat()
                                } label: {
                                    Image(systemName: "pin")
                                        .font(.system(size: 11 * scale, weight: .medium))
                                        .foregroundColor(.secondary)
                                        .padding(5 * scale)
                                        .background(Color.primary.opacity(0.04))
                                        .clipShape(RoundedRectangle(cornerRadius: 5 * scale))
                                }
                                .buttonStyle(.plain)
                                .help("Float window on top")
                            }
                        }
                    }
                    .padding(.bottom, 2)

                    // Pending questions (top priority)
                    if !pendingQuestions.isEmpty {
                        VStack(alignment: .leading, spacing: 8 * scale) {
                            ForEach(pendingQuestions) { request in
                                let session = store.sessions[request.sessionId]
                                QuestionView(
                                    request: request,
                                    sessionDisplayName: session?.displayName ?? request.sessionId,
                                    projectPath: session?.projectPath,
                                    agent: session?.agent,
                                    isActivatable: session?.activationContext != nil,
                                    scale: scale,
                                    onActivate: {
                                        if let onActivateSession {
                                            onActivateSession(request.sessionId)
                                        }
                                    }
                                ) { decision, answers in
                                    if let onResolveQuestion {
                                        onResolveQuestion(request.questionId, decision, answers)
                                    } else {
                                        _ = store.resolveQuestion(id: request.questionId, decision: decision, answers: answers)
                                    }
                                }
                            }
                        }

                        Divider()
                    }

                    // Pending permissions (top priority)
                    if !pendingPermissions.isEmpty {
                        VStack(alignment: .leading, spacing: 8 * scale) {
                            ForEach(pendingPermissions) { request in
                                let session = store.sessions[request.sessionId]
                                PermissionView(
                                    request: request,
                                    sessionDisplayName: session?.displayName ?? request.sessionId,
                                    projectPath: session?.projectPath,
                                    agent: session?.agent,
                                    isActivatable: session?.activationContext != nil,
                                    scale: scale,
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
                        VStack(spacing: 6 * scale) {
                            Image(systemName: "terminal")
                                .font(.system(size: 20 * scale))
                                .foregroundColor(.secondary.opacity(0.5))
                                .padding(.top, 8 * scale)
                            Text("No active agent sessions")
                                .font(.system(size: 12 * scale))
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 16 * scale)
                    } else {
                        SessionListView(
                            sessions: orderedSessions,
                            showDetails: showActivityDetails,
                            scale: scale,
                            onActivate: onActivateSession.map { activate in
                                { session in activate(session.sessionId) }
                            }
                        )
                    }
                }
                .padding(14 * scale)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    GeometryReader { innerGeo in
                        Color.clear.preference(key: ContentHeightKey.self, value: innerGeo.size.height)
                    }
                )
            }
        }
        .onPreferenceChange(ContentHeightKey.self) { height in
            guard let next = Self.nextHeight(current: contentHeight, contentHeight: height, isFloating: isFloating) else { return }
            contentHeight = next
            onHeightChange?(next)
        }
        .frame(width: isFloating ? nil : currentWidth, height: isFloating ? nil : contentHeight)
        .frame(minWidth: isFloating ? Self.floatMinWidth : nil,
               maxWidth: isFloating ? Self.floatMaxWidth : nil,
               minHeight: isFloating ? Self.floatMinHeight : nil,
               maxHeight: isFloating ? Self.floatMaxHeight : nil)
    }
}
