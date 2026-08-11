import Foundation
import SwiftUI
import Testing
@testable import AgentHUD

@MainActor
struct QuestionViewTests {
    @Test func questionViewCanBeInstantiatedWithActivationContext() {
        let request = QuestionRequest(
            questionId: "que_123",
            sessionId: "ses_456",
            tool: "question",
            questions: [QuestionItem(question: "Continue?", header: "Confirm")],
            connectionID: 1
        )
        var activated = false
        let view = QuestionView(
            request: request,
            sessionDisplayName: "my-frontend",
            projectPath: "/projects/frontend",
            isActivatable: true,
            onActivate: { activated = true }
        )
        #expect(view.sessionDisplayName == "my-frontend")
        #expect(view.projectPath == "/projects/frontend")
        #expect(view.isActivatable == true)
        #expect(view.onActivate != nil)
        #expect(activated == false)
    }

    @Test func hudViewPassesActivationContextToQuestionView() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(
                version: 1, id: "s1", timestamp: Date(), agent: "opencode",
                sessionId: "ses_1", type: .sessionStarted,
                payload: .sessionStarted(SessionStartedPayload(
                    projectPath: "/p", displayName: "proj",
                    activationContext: SessionActivationContext(application: "Ghostty", pid: 1234)
                ))
            ),
            connectionID: 1
        )
        store.handleMessage(
            IPCMessage(
                version: 1, id: "q1", timestamp: Date(), agent: "opencode",
                sessionId: "ses_1", type: .questionRequested,
                payload: .questionRequested(QuestionRequestedPayload(
                    questionId: "que_1", tool: "question",
                    questions: [QuestionItem(question: "Choice?", header: "H")]
                ))
            ),
            connectionID: 1
        )

        var activatedSessionId: String?
        let hudView = HUDView(store: store) { _, _ in } onResolveQuestion: { _, _, _ in } onActivateSession: { sid in
            activatedSessionId = sid
        }

        #expect(hudView.pendingQuestions.count == 1)
        let request = hudView.pendingQuestions[0]
        let session = store.sessions[request.sessionId]
        #expect(session?.activationContext != nil)
    }
}
