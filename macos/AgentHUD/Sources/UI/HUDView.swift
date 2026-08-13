import SwiftUI

struct HUDView: View {
    let store: SessionStore
    var onResolve: ((String, PermissionDecision) -> Void)? = nil
    var onResolveQuestion: ((String, QuestionDecision, [[String]]) -> Void)? = nil
    var onActivateSession: ((String) -> Void)? = nil
    var onHeightChange: ((CGFloat) -> Void)? = nil

    @State private var contentHeight: CGFloat = minHeight

    static let hudWidth: CGFloat = 360
    static let minHeight: CGFloat = 320
    static let maxHeight: CGFloat = max(minHeight, (NSScreen.main?.visibleFrame.height ?? 900) / 2)

    static func clampedSize(idealHeight: CGFloat) -> CGSize {
        CGSize(
            width: hudWidth,
            height: min(max(idealHeight, minHeight), maxHeight)
        )
    }

    static func nextHeight(current: CGFloat, contentHeight: CGFloat) -> CGFloat? {
        let clamped = clampedSize(idealHeight: contentHeight).height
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
                // Header
                HStack {
                    Image(systemName: store.statusIconName)
                        .font(.title3)
                        .foregroundColor(pendingPermissions.isEmpty && pendingQuestions.isEmpty ? .primary : .orange)
                    Text("Agent HUD")
                        .font(.title3)
                        .fontWeight(.bold)
                    Spacer()
                }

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
                    Text("No active agent sessions")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 8)
                } else {
                    SessionListView(
                        sessions: orderedSessions,
                        onActivate: onActivateSession.map { activate in
                            { session in activate(session.sessionId) }
                        }
                    )
                }
            }
            .padding(16)
            .frame(width: Self.hudWidth)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: ContentHeightKey.self, value: geo.size.height)
                }
            )
        }
        .onPreferenceChange(ContentHeightKey.self) { height in
            guard let next = Self.nextHeight(current: contentHeight, contentHeight: height) else { return }
            contentHeight = next
            onHeightChange?(next)
        }
        .frame(width: Self.hudWidth, height: contentHeight)
    }
}
