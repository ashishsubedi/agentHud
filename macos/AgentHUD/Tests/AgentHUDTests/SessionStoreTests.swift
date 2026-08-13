import Foundation
import Testing
@testable import AgentHUD

@MainActor
struct SessionStoreTests {
    @Test func permissionOrderTracksArrivalAndPruning() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "ms1", timestamp: Date(), agent: "opencode", sessionId: "s1",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "a"))),
            connectionID: 1
        )
        store.handleMessage(
            IPCMessage(version: 1, id: "mp1", timestamp: Date(), agent: "opencode", sessionId: "s1",
                       type: .permissionRequested,
                       payload: .permissionRequested(PermissionRequestedPayload(
                           permissionId: "p1", tool: "bash", description: "t", command: "c", workingDirectory: "/p"))),
            connectionID: 1
        )
        store.handleMessage(
            IPCMessage(version: 1, id: "mp2", timestamp: Date(), agent: "opencode", sessionId: "s1",
                       type: .permissionRequested,
                       payload: .permissionRequested(PermissionRequestedPayload(
                           permissionId: "p2", tool: "bash", description: "t", command: "c", workingDirectory: "/p"))),
            connectionID: 1
        )
        #expect(store.permissionOrder == ["p1", "p2"])

        store.handleMessage(
            IPCMessage(version: 1, id: "mr", timestamp: Date(), agent: "opencode", sessionId: "s1",
                       type: .permissionResolve,
                       payload: .permissionResolve(PermissionResolvePayload(permissionId: "p1", decision: .approve))),
            connectionID: 1
        )
        #expect(store.permissionOrder == ["p2"])
    }

    @Test func sessionStartedStoresActivationContext() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "m1", timestamp: Date(), agent: "opencode", sessionId: "s1",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(
                            projectPath: "/p", displayName: "proj",
                            activationContext: SessionActivationContext(application: "Ghostty", pid: 36528)))),
            connectionID: 1
        )
        #expect(store.sessions["s1"]?.activationContext == SessionActivationContext(application: "Ghostty", pid: 36528))

        store.handleMessage(
            IPCMessage(version: 1, id: "m2", timestamp: Date(), agent: "opencode", sessionId: "s2",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "other"))),
            connectionID: 2
        )
        #expect(store.sessions["s2"]?.activationContext == nil)
    }

    @Test func sessionStartedStoresBranch() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "m1", timestamp: Date(), agent: "opencode", sessionId: "s1",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(
                            projectPath: "/p", displayName: "proj", branch: "feature/x"))),
            connectionID: 1
        )
        #expect(store.sessions["s1"]?.branch == "feature/x")

        store.handleMessage(
            IPCMessage(version: 1, id: "m2", timestamp: Date(), agent: "opencode", sessionId: "s2",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "other"))),
            connectionID: 2
        )
        #expect(store.sessions["s2"]?.branch == nil)
    }

    @Test func sessionOrderTracksInsertionAndRemoval() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "m1", timestamp: Date(), agent: "opencode", sessionId: "s1",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "a"))),
            connectionID: 1
        )
        store.handleMessage(
            IPCMessage(version: 1, id: "m2", timestamp: Date(), agent: "opencode", sessionId: "s2",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "b"))),
            connectionID: 2
        )
        #expect(store.sessionOrder == ["s1", "s2"])

        store.handleMessage(
            IPCMessage(version: 1, id: "m3", timestamp: Date(), agent: "opencode", sessionId: "s1",
                       type: .sessionEnded, payload: .sessionEnded),
            connectionID: 1
        )
        #expect(store.sessionOrder == ["s2"])
    }

    @Test func sessionOrderPrunesOnConnectionDisconnect() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "m1", timestamp: Date(), agent: "opencode", sessionId: "s1",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "a"))),
            connectionID: 7
        )
        store.handleConnectionDisconnected(connectionID: 7)
        #expect(store.sessionOrder.isEmpty)
    }

    @Test func sessionStartedCreatesSession() {
        let store = SessionStore()
        let msg = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path/to/proj", displayName: "proj"))
        )
        store.handleMessage(msg, connectionID: 1)

        #expect(store.sessions.count == 1)
        let session = store.sessions["ses_1"]
        #expect(session != nil)
        #expect(session?.displayName == "proj")
        #expect(session?.projectPath == "/path/to/proj")
        #expect(session?.status == .idle)
        #expect(session?.connectionID == 1)
    }

    @Test func sessionUpdatedUpdatesStatusAndTool() {
        let store = SessionStore()
        let startMsg = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg, connectionID: 1)

        let updateMsg = IPCMessage(
            version: 1, id: "msg-2", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionUpdated,
            payload: .sessionUpdated(SessionUpdatedPayload(status: "working", currentTool: "bash"))
        )
        store.handleMessage(updateMsg, connectionID: 1)

        let session = store.sessions["ses_1"]
        #expect(session?.status == .working)
        #expect(session?.currentTool == "bash")
    }

    @Test func sessionUpdatedStoresActivityDetail() {
        let store = SessionStore()
        let startMsg = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg, connectionID: 1)

        let updateMsg = IPCMessage(
            version: 1, id: "msg-2", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionUpdated,
            payload: .sessionUpdated(SessionUpdatedPayload(status: "working", currentTool: "run_command", detail: "swift build"))
        )
        store.handleMessage(updateMsg, connectionID: 1)

        let session = store.sessions["ses_1"]
        #expect(session?.status == .working)
        #expect(session?.currentTool == "run_command")
        #expect(session?.activityDetail == "swift build")
    }

    @Test func sessionUpdatedClearsToolAndDetailWhenIdle() {
        let store = SessionStore()
        let startMsg = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg, connectionID: 1)

        // 1. Tool starts
        let toolMsg = IPCMessage(
            version: 1, id: "msg-2", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionUpdated,
            payload: .sessionUpdated(SessionUpdatedPayload(status: "working", currentTool: "read_file", detail: "Sources/App.swift"))
        )
        store.handleMessage(toolMsg, connectionID: 1)
        var session = store.sessions["ses_1"]
        #expect(session?.status == .working)
        #expect(session?.currentTool == "read_file")
        #expect(session?.activityDetail == "Sources/App.swift")

        // 2. Agent goes idle -> clears active tool and detail
        let idleMsg = IPCMessage(
            version: 1, id: "msg-3", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionUpdated,
            payload: .sessionUpdated(SessionUpdatedPayload(status: "idle", currentTool: nil))
        )
        store.handleMessage(idleMsg, connectionID: 1)
        session = store.sessions["ses_1"]
        #expect(session?.status == .idle)
        #expect(session?.currentTool == nil)
        #expect(session?.activityDetail == nil)
    }

    @Test func sessionEndedRemovesSessionAndCancelsPendingPermissions() {
        let store = SessionStore()
        let startMsg = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg, connectionID: 1)

        let permMsg = IPCMessage(
            version: 1, id: "msg-2", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .permissionRequested,
            payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_1", tool: "bash", description: "test", command: "ls", workingDirectory: "/path"))
        )
        store.handleMessage(permMsg, connectionID: 1)
        #expect(store.permissions["per_1"]?.state == .pending)

        let endMsg = IPCMessage(
            version: 1, id: "msg-3", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionEnded,
            payload: .sessionEnded
        )
        store.handleMessage(endMsg, connectionID: 1)

        #expect(store.sessions["ses_1"] == nil)
        #expect(store.permissions["per_1"]?.state == .cancelled)
    }

    @Test func duplicatePermissionIdIgnored() {
        let store = SessionStore()
        let startMsg = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg, connectionID: 1)

        let permMsg1 = IPCMessage(
            version: 1, id: "msg-2", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .permissionRequested,
            payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_1", tool: "bash", description: "test 1", command: "cmd 1", workingDirectory: "/path"))
        )
        store.handleMessage(permMsg1, connectionID: 1)

        let permMsg2 = IPCMessage(
            version: 1, id: "msg-3", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .permissionRequested,
            payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_1", tool: "bash", description: "test 2", command: "cmd 2", workingDirectory: "/path"))
        )
        store.handleMessage(permMsg2, connectionID: 1)

        #expect(store.permissions["per_1"]?.description == "test 1")
    }

    @Test func connectionDisconnectedExpiresPermissionsAndRemovesSessions() {
        let store = SessionStore()
        let startMsg = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg, connectionID: 1)

        let permMsg = IPCMessage(
            version: 1, id: "msg-2", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .permissionRequested,
            payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_1", tool: "bash", description: "test", command: "ls", workingDirectory: "/path"))
        )
        store.handleMessage(permMsg, connectionID: 1)

        store.handleConnectionDisconnected(connectionID: 1)

        #expect(store.sessions["ses_1"] == nil)
        #expect(store.permissions["per_1"]?.state == .expired)
    }

    @Test func sessionWithMultipleConnectionsSurvivesDisconnectOfOne() {
        let store = SessionStore()
        let startMsg1 = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "agy",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg1, connectionID: 1)

        let startMsg2 = IPCMessage(
            version: 1, id: "msg-2", timestamp: Date(), agent: "agy",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg2, connectionID: 2)

        // Disconnect connection 2 (e.g. ephemeral hook). Connection 1 (daemon) is still alive.
        store.handleConnectionDisconnected(connectionID: 2)
        #expect(store.sessions["ses_1"] != nil)
        #expect(store.sessionOrder == ["ses_1"])

        // Disconnect connection 1 (daemon). Now all connections are gone, session should be removed.
        store.handleConnectionDisconnected(connectionID: 1, debounceMs: 0)
        #expect(store.sessions["ses_1"] == nil)
        #expect(store.sessionOrder.isEmpty)
    }

    @Test func sessionDisconnectDebouncePreservesSessionDuringTemporaryReconnectHandoff() async throws {
        let store = SessionStore()
        let startMsg1 = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "agy",
            sessionId: "ses_handoff", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg1, connectionID: 1)
        #expect(store.sessions["ses_handoff"] != nil)

        // Ephemeral connection 1 disconnects with a 50ms debounce
        store.handleConnectionDisconnected(connectionID: 1, debounceMs: 50)
        // Session should STILL be visible in the store during the debounce window
        #expect(store.sessions["ses_handoff"] != nil)

        // New persistent connection 2 arrives after 20ms (before debounce fires)
        try await Task.sleep(nanoseconds: 20_000_000)
        let startMsg2 = IPCMessage(
            version: 1, id: "msg-2", timestamp: Date(), agent: "agy",
            sessionId: "ses_handoff", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg2, connectionID: 2)

        // Wait past the original 50ms debounce window
        try await Task.sleep(nanoseconds: 60_000_000)
        // Session should remain in the store because connection 2 cancelled the cleanup!
        #expect(store.sessions["ses_handoff"] != nil)
        #expect(store.sessionOrder == ["ses_handoff"])
    }

    @Test func sessionEndedImmediatelyRemovesSessionWithoutWaitingForDebounce() {
        let store = SessionStore()
        let startMsg = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "agy",
            sessionId: "ses_immediate", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg, connectionID: 1)
        #expect(store.sessions["ses_immediate"] != nil)

        let endMsg = IPCMessage(
            version: 1, id: "msg-2", timestamp: Date(), agent: "agy",
            sessionId: "ses_immediate", type: .sessionEnded, payload: .sessionEnded
        )
        store.handleMessage(endMsg, connectionID: 1)
        #expect(store.sessions["ses_immediate"] == nil)
        #expect(store.sessionOrder.isEmpty)
    }

    @Test func sessionStartedForExistingSessionPreservesStatusAndMergesConnection() {
        let store = SessionStore()
        let startMsg1 = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "agy",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg1, connectionID: 1)

        let updateMsg = IPCMessage(
            version: 1, id: "msg-2", timestamp: Date(), agent: "agy",
            sessionId: "ses_1", type: .sessionUpdated,
            payload: .sessionUpdated(SessionUpdatedPayload(status: "working", currentTool: "run_command"))
        )
        store.handleMessage(updateMsg, connectionID: 1)
        #expect(store.sessions["ses_1"]?.status == .working)
        #expect(store.sessions["ses_1"]?.currentTool == "run_command")

        // Ephemeral hook sends sessionStarted on connection 2
        let startMsg2 = IPCMessage(
            version: 1, id: "msg-3", timestamp: Date(), agent: "agy",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg2, connectionID: 2)

        // Status and current tool should be preserved!
        #expect(store.sessions["ses_1"]?.status == .working)
        #expect(store.sessions["ses_1"]?.currentTool == "run_command")
    }

    @Test func statusIconNameReflectsState() {
        let store = SessionStore()
        #expect(store.statusIconName == "shield")

        let startMsg = IPCMessage(
            version: 1, id: "msg-1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        store.handleMessage(startMsg, connectionID: 1)
        #expect(store.statusIconName == "shield.fill")

        let permMsg = IPCMessage(
            version: 1, id: "msg-2", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .permissionRequested,
            payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_1", tool: "bash", description: "test", command: "ls", workingDirectory: "/path"))
        )
        store.handleMessage(permMsg, connectionID: 1)
        #expect(store.statusIconName == "exclamationmark.shield.fill")
    }

    // MARK: - Question store behavior (M10, §60.6)

    private func makeQuestionMessage(questionId: String, sessionId: String, connectionID: Int = 1, count: Int = 1)
        -> IPCMessage {
        IPCMessage(
            version: 1, id: "q-\(questionId)", timestamp: Date(), agent: "opencode",
            sessionId: sessionId, type: .questionRequested,
            payload: .questionRequested(QuestionRequestedPayload(
                questionId: questionId, tool: "question",
                questions: (0..<count).map { i in
                    QuestionItem(question: "Q\(i)?", header: "H\(i)",
                                 options: [QuestionOption(label: "A"), QuestionOption(label: "B")])
                }))
        )
    }

    @Test func questionRequestedAddsQuestion() {
        let store = SessionStore()
        store.handleMessage(makeQuestionMessage(questionId: "que_1", sessionId: "ses_1"), connectionID: 1)
        #expect(store.questionOrder == ["que_1"])
        #expect(store.questions["que_1"]?.state == .pending)
        #expect(store.questions["que_1"]?.questionId == "que_1")
        #expect(store.questions["que_1"]?.sessionId == "ses_1")
        #expect(store.questions["que_1"]?.questions.count == 1)
    }

    @Test func duplicateQuestionIdIgnored() {
        let store = SessionStore()
        let first = IPCMessage(
            version: 1, id: "q1", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .questionRequested,
            payload: .questionRequested(QuestionRequestedPayload(
                questionId: "que_1", questions: [QuestionItem(question: "first", header: "A")]))
        )
        let second = IPCMessage(
            version: 1, id: "q2", timestamp: Date(), agent: "opencode",
            sessionId: "ses_1", type: .questionRequested,
            payload: .questionRequested(QuestionRequestedPayload(
                questionId: "que_1", questions: [QuestionItem(question: "second", header: "B")]))
        )
        store.handleMessage(first, connectionID: 1)
        store.handleMessage(second, connectionID: 1)
        #expect(store.questionOrder == ["que_1"])
        #expect(store.questions["que_1"]?.questions.first?.question == "first")
    }

    @Test func emptyQuestionsRequestNotRecorded() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "q1", timestamp: Date(), agent: "opencode",
                       sessionId: "ses_1", type: .questionRequested,
                       payload: .questionRequested(QuestionRequestedPayload(questionId: "que_1", questions: []))),
            connectionID: 1
        )
        #expect(store.questions.isEmpty)
    }

    @Test func questionResolveUpdatesOrderAndState() {
        let store = SessionStore()
        store.handleMessage(makeQuestionMessage(questionId: "que_1", sessionId: "ses_1"), connectionID: 1)
        store.handleMessage(makeQuestionMessage(questionId: "que_2", sessionId: "ses_1"), connectionID: 1)
        #expect(store.questionOrder == ["que_1", "que_2"])

        store.handleMessage(
            IPCMessage(version: 1, id: "r1", timestamp: Date(), agent: "agenthud",
                       sessionId: "ses_1", type: .questionResolve,
                       payload: .questionResolve(QuestionResolvePayload(questionId: "que_1", decision: .answer, answers: [["A"]]))),
            connectionID: 1
        )
        #expect(store.questions["que_1"]?.state == .answered)
        #expect(store.questionOrder == ["que_2"])
    }

    @Test func sessionEndedCancelsQuestionsOfThatSessionOnly() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "s1", timestamp: Date(), agent: "opencode",
                       sessionId: "ses_1", type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "a"))),
            connectionID: 1
        )
        store.handleMessage(makeQuestionMessage(questionId: "que_1", sessionId: "ses_1"), connectionID: 1)
        store.handleMessage(
            IPCMessage(version: 1, id: "s2", timestamp: Date(), agent: "opencode",
                       sessionId: "ses_2", type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "b"))),
            connectionID: 2
        )
        store.handleMessage(makeQuestionMessage(questionId: "que_2", sessionId: "ses_2"), connectionID: 2)

        store.handleMessage(
            IPCMessage(version: 1, id: "e1", timestamp: Date(), agent: "opencode",
                       sessionId: "ses_1", type: .sessionEnded, payload: .sessionEnded),
            connectionID: 1
        )
        #expect(store.questions["que_1"]?.state == .cancelled)
        #expect(store.questions["que_2"]?.state == .pending)
        #expect(store.questionOrder == ["que_2"])
    }

    @Test func disconnectExpiresPendingQuestionsOfConnection() {
        let store = SessionStore()
        store.handleMessage(makeQuestionMessage(questionId: "que_1", sessionId: "ses_1", connectionID: 1), connectionID: 1)
        store.handleMessage(makeQuestionMessage(questionId: "que_2", sessionId: "ses_1", connectionID: 2), connectionID: 2)

        store.handleConnectionDisconnected(connectionID: 1)
        #expect(store.questions["que_1"]?.state == .expired)
        #expect(store.questions["que_2"]?.state == .pending)
        #expect(store.questionOrder == ["que_2"])
    }

    @Test func statusIconReflectsPendingQuestion() {
        let store = SessionStore()
        #expect(store.statusIconName == "shield")
        store.handleMessage(makeQuestionMessage(questionId: "que_1", sessionId: "ses_1"), connectionID: 1)
        #expect(store.statusIconName == "exclamationmark.shield.fill")

        store.handleMessage(
            IPCMessage(version: 1, id: "r1", timestamp: Date(), agent: "agenthud",
                       sessionId: "ses_1", type: .questionResolve,
                       payload: .questionResolve(QuestionResolvePayload(questionId: "que_1", decision: .reject))),
            connectionID: 1
        )
        #expect(store.statusIconName == "shield")
    }

    @Test func sessionEndedFromNonOwningConnectionIsIgnored() {
        let store = SessionStore()
        // Terminal Tab 1 (connection 1)
        store.handleMessage(
            IPCMessage(version: 1, id: "m1", timestamp: Date(), agent: "opencode", sessionId: "ses_tab1",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p1", displayName: "tab 1"))),
            connectionID: 1
        )
        // Terminal Tab 2 (connection 2)
        store.handleMessage(
            IPCMessage(version: 1, id: "m2", timestamp: Date(), agent: "opencode", sessionId: "ses_tab2",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p2", displayName: "tab 2"))),
            connectionID: 2
        )
        #expect(store.sessions.count == 2)

        // Tab 1's connection sends session.ended for Tab 2's session.
        // A connection must never be able to kill a session it does not own.
        store.handleMessage(
            IPCMessage(version: 1, id: "m3", timestamp: Date(), agent: "opencode", sessionId: "ses_tab2",
                       type: .sessionEnded, payload: .sessionEnded),
            connectionID: 1
        )
        #expect(store.sessions["ses_tab2"] != nil)
        #expect(store.sessionOrder == ["ses_tab1", "ses_tab2"])

        // Owning connection can still end its own session.
        store.handleMessage(
            IPCMessage(version: 1, id: "m4", timestamp: Date(), agent: "opencode", sessionId: "ses_tab1",
                       type: .sessionEnded, payload: .sessionEnded),
            connectionID: 1
        )
        #expect(store.sessions["ses_tab1"] == nil)
        #expect(store.sessionOrder == ["ses_tab2"])
    }

    @Test func sessionStartedFromSameConnectionRetiresPreviousSolelyOwnedSession() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "m1", timestamp: Date(), agent: "opencode", sessionId: "ses_old",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "old"))),
            connectionID: 1
        )
        #expect(store.sessions.count == 1)
        #expect(store.sessionOrder == ["ses_old"])

        // Same connection starts a new session (e.g. /new or /clear in that terminal)
        store.handleMessage(
            IPCMessage(version: 1, id: "m2", timestamp: Date(), agent: "opencode", sessionId: "ses_new",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "new"))),
            connectionID: 1
        )
        #expect(store.sessions.count == 1)
        #expect(store.sessions["ses_old"] == nil)
        #expect(store.sessions["ses_new"] != nil)
        #expect(store.sessionOrder == ["ses_new"])
    }

    @Test func sessionStartedFromDifferentConnectionsCoexistConcurrently() {
        let store = SessionStore()
        // Terminal Tab 1 (connection 1)
        store.handleMessage(
            IPCMessage(version: 1, id: "m1", timestamp: Date(), agent: "opencode", sessionId: "ses_tab1",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/path1", displayName: "tab 1"))),
            connectionID: 1
        )
        // Terminal Tab 2 (connection 2)
        store.handleMessage(
            IPCMessage(version: 1, id: "m2", timestamp: Date(), agent: "opencode", sessionId: "ses_tab2",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/path2", displayName: "tab 2"))),
            connectionID: 2
        )
        #expect(store.sessions.count == 2)
        #expect(store.sessions["ses_tab1"] != nil)
        #expect(store.sessions["ses_tab2"] != nil)
        #expect(store.sessionOrder == ["ses_tab1", "ses_tab2"])
    }
}

