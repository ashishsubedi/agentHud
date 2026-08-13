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
    static let minHeight: CGFloat = 260
    static let floatMinHeight: CGFloat = 340
    static let maxHeight: CGFloat = max(minHeight, (NSScreen.main?.visibleFrame.height ?? 900) / 2)
    static let floatMaxHeight: CGFloat = max(floatMinHeight, (NSScreen.main?.visibleFrame.height ?? 900) * 0.65)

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
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Header Bar
                HStack(spacing: 8) {
                    Image(systemName: store.statusIconName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(pendingPermissions.isEmpty && pendingQuestions.isEmpty ? .primary : .orange)
                    Text("Agent HUD")
                        .font(.system(size: 13.5, weight: .bold))

                    Spacer()

                    // Activity detail toggle button
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showActivityDetails.toggle()
                        }
                    } label: {
                        Image(systemName: showActivityDetails ? "text.badge.minus" : "text.badge.plus")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(showActivityDetails ? .accentColor : .secondary)
                            .padding(4)
                            .background(showActivityDetails ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                    .help(showActivityDetails ? "Hide activity details" : "Show activity details")

                    // Float / Pin toggle button
                    if let onToggleFloat {
                        Button {
                            onToggleFloat()
                        } label: {
                            Image(systemName: isFloating ? "pin.fill" : "pin")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(isFloating ? .accentColor : .secondary)
                                .padding(4)
                                .background(isFloating ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                        .help(isFloating ? "Unpin floating window" : "Float window on top")
                    }

                    // Close button (Floating mode only)
                    if isFloating, let onCloseFloat {
                        Button {
                            onCloseFloat()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Close floating HUD")
                    }
                }
                .padding(.bottom, 2)

                // Pending questions (top priority, §60.9)
                if !pendingQuestions.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(pendingQuestions) { request in
                            let session = store.sessions[request.sessionId]
                            QuestionView(
                                request: request,
                                sessionDisplayName: session?.displayName ?? request.sessionId,
                                projectPath: session?.projectPath,
                                agent: session?.agent,
                                isActivatable: session?.activationContext != nil,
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
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(pendingPermissions) { request in
                            let session = store.sessions[request.sessionId]
                            PermissionView(
                                request: request,
                                sessionDisplayName: session?.displayName ?? request.sessionId,
                                projectPath: session?.projectPath,
                                agent: session?.agent,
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
                    VStack(spacing: 6) {
                        Image(systemName: "terminal")
                            .font(.system(size: 20))
                            .foregroundColor(.secondary.opacity(0.5))
                            .padding(.top, 8)
                        Text("No active agent sessions")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
                } else {
                    SessionListView(
                        sessions: orderedSessions,
                        showDetails: showActivityDetails,
                        onActivate: onActivateSession.map { activate in
                            { session in activate(session.sessionId) }
                        }
                    )
                }
            }
            .padding(14)
            .frame(width: currentWidth)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: ContentHeightKey.self, value: geo.size.height)
                }
            )
        }
        .onPreferenceChange(ContentHeightKey.self) { height in
            guard let next = Self.nextHeight(current: contentHeight, contentHeight: height, isFloating: isFloating) else { return }
            contentHeight = next
            onHeightChange?(next)
        }
        .frame(width: currentWidth, height: contentHeight)
    }
}
