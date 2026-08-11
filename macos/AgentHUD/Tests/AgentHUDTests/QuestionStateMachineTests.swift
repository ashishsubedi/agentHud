import Foundation
import Testing
@testable import AgentHUD

@MainActor
struct QuestionStateMachineTests {
    private func makeQuestionMessage(_ msg: String, connectionID: Int = 1) -> IPCMessage {
        IPCMessage(
            version: 1, id: msg, timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .questionRequested,
            payload: .questionRequested(QuestionRequestedPayload(
                questionId: "que_\(msg)", tool: "question",
                questions: [QuestionItem(question: "Pick A or B?", header: "Choice",
                                         options: [QuestionOption(label: "A"), QuestionOption(label: "B")])]))
        )
    }

    @Test func questionStartsPending() {
        var req = QuestionRequest(
            questionId: "que_1", sessionId: "ses_1", questions: [],
            connectionID: 1
        )
        #expect(req.state == .pending)
        req.state = .answered
        #expect(req.state == .answered)
    }

    @Test func resolveQuestionUpdatesPendingAndIgnoresTerminal() {
        let store = SessionStore()
        store.handleMessage(makeQuestionMessage("q1"), connectionID: 1)
        #expect(store.questions["que_q1"]?.state == .pending)

        let answered = store.resolveQuestion(id: "que_q1", decision: .answer, answers: [["A"]])
        #expect(answered?.state == .answered)
        #expect(store.questions["que_q1"]?.state == .answered)

        let second = store.resolveQuestion(id: "que_q1", decision: .reject)
        #expect(second == nil)
        #expect(store.questions["que_q1"]?.state == .answered)
    }

    @Test func resolveQuestionReject() {
        let store = SessionStore()
        store.handleMessage(makeQuestionMessage("q2"), connectionID: 1)
        let rejected = store.resolveQuestion(id: "que_q2", decision: .reject)
        #expect(rejected?.state == .rejected)
    }

    @Test func resolveQuestionReturnsNilForNonExistent() {
        let store = SessionStore()
        #expect(store.resolveQuestion(id: "que_missing", decision: .answer, answers: [["A"]]) == nil)
    }
}