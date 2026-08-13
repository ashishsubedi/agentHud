import Foundation
import Testing
@testable import AgentHUD

@MainActor
final class AlertCounter {
    var taskComplete = 0
}

@Suite(.serialized)
@MainActor
struct CoordinatorTests {
    final class MockActivationService: SessionActivationService {
        var activated: [String] = []
        func activate(session: AgentSession) throws {
            activated.append(session.sessionId)
        }
    }
    private func makeBase() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ahud-coord-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private func makeCoordinator(_ counter: AlertCounter, in base: URL) throws -> (AgentHUDCoordinator, SessionStore, String) {
        let socketPath = AppSupport.directoryURL(in: base).appendingPathComponent("agent-hud.sock").path
        let store = SessionStore()
        let alerts = AlertManager()
        alerts.onTaskComplete = {
            Task { @MainActor in counter.taskComplete += 1 }
        }
        let coordinator = AgentHUDCoordinator(socketPath: socketPath, store: store, alertManager: alerts)
        try coordinator.start()
        return (coordinator, store, socketPath)
    }

    private func send(_ msg: IPCMessage, via client: TestClient) throws {
        client.send(line: String(decoding: try IPCMessage.encode(msg), as: UTF8.self))
        _ = try client.readLine()
    }

    @Test func coordinatorActivateSessionRoutesToService() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "m1", timestamp: Date(), agent: "opencode", sessionId: "ses-1",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(
                           projectPath: "/p", displayName: "proj",
                           activationContext: SessionActivationContext(application: "Ghostty", pid: 36528)))),
            connectionID: 1
        )
        let mock = MockActivationService()
        let coordinator = AgentHUDCoordinator(store: store, activationService: mock)

        coordinator.activateSession(id: "ses-1")
        #expect(mock.activated == ["ses-1"])

        coordinator.activateSession(id: "ses-missing")
        #expect(mock.activated == ["ses-1"])
    }

    @Test func coordinatorActivateSessionWithoutContextStillInvokesService() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "m1", timestamp: Date(), agent: "opencode", sessionId: "ses-1",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "proj"))),
            connectionID: 1
        )
        let mock = MockActivationService()
        let coordinator = AgentHUDCoordinator(store: store, activationService: mock)

        coordinator.activateSession(id: "ses-1")
        #expect(mock.activated == ["ses-1"])
    }

    @Test func taskCompletionAlertsOnlyOnWorkingToIdle() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let counter = AlertCounter()
        let (coordinator, store, socketPath) = try makeCoordinator(counter, in: base)
        defer { coordinator.stop() }
        let client = try TestClient.connect(to: socketPath)
        defer { client.close() }

        let start = IPCMessage(
            version: 1, id: "m1", timestamp: Date(), agent: "opencode", sessionId: "ses-1",
            type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "proj"))
        )
        try send(start, via: client)

        let working = IPCMessage(
            version: 1, id: "m2", timestamp: Date(), agent: "opencode", sessionId: "ses-1",
            type: .sessionUpdated, payload: .sessionUpdated(SessionUpdatedPayload(status: "working", currentTool: "bash"))
        )
        try send(working, via: client)

        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(store.sessions["ses-1"]?.status == .working)

        let idle = IPCMessage(
            version: 1, id: "m3", timestamp: Date(), agent: "opencode", sessionId: "ses-1",
            type: .sessionUpdated, payload: .sessionUpdated(SessionUpdatedPayload(status: "idle", currentTool: nil))
        )
        try send(idle, via: client)
        try send(idle, via: client)
        try send(idle, via: client)

        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(counter.taskComplete == 1)
    }

    @Test func idleToIdleNeverAlerts() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let counter = AlertCounter()
        let (coordinator, _, socketPath) = try makeCoordinator(counter, in: base)
        defer { coordinator.stop() }
        let client = try TestClient.connect(to: socketPath)
        defer { client.close() }

        let start = IPCMessage(
            version: 1, id: "m1", timestamp: Date(), agent: "opencode", sessionId: "ses-1",
            type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "proj"))
        )
        try send(start, via: client)
        let idle = IPCMessage(
            version: 1, id: "m2", timestamp: Date(), agent: "opencode", sessionId: "ses-1",
            type: .sessionUpdated, payload: .sessionUpdated(SessionUpdatedPayload(status: "idle", currentTool: nil))
        )
        try send(idle, via: client)
        try send(idle, via: client)

        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(counter.taskComplete == 0)
    }

    @Test func sessionSurvivesTransientDisconnectUntilReRegister() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let socketPath = AppSupport.directoryURL(in: base).appendingPathComponent("agent-hud.sock").path

        let store = SessionStore()
        let coordinator = AgentHUDCoordinator(socketPath: socketPath, store: store, sessionDisconnectDebounceMs: 100)
        try coordinator.start()
        defer { coordinator.stop() }

        let start = IPCMessage(
            version: 1, id: "m1", timestamp: Date(), agent: "agy", sessionId: "ses-x",
            type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "proj"))
        )

        let client1 = try TestClient.connect(to: socketPath)
        defer { client1.close() }
        try send(start, via: client1)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(store.sessions["ses-x"] != nil)

        client1.close() // daemon connection drops (HUD restart); session must not vanish immediately

        try await Task.sleep(nanoseconds: 20_000_000)
        #expect(store.sessions["ses-x"] != nil, "session must survive the transient gap inside the debounce window")

        let client2 = try TestClient.connect(to: socketPath)
        try send(start, via: client2) // daemon re-registers before the debounce fires
        try await Task.sleep(nanoseconds: 150_000_000)
        #expect(store.sessions["ses-x"] != nil, "re-register must cancel the pending cleanup")
    }

    @Test func coordinatorWiresSocketServerToSessionStore() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let socketPath = AppSupport.directoryURL(in: base).appendingPathComponent("agent-hud.sock").path

        let store = SessionStore()
        let coordinator = AgentHUDCoordinator(socketPath: socketPath, store: store)
        try coordinator.start()
        defer { coordinator.stop() }

        #expect(FileManager.default.fileExists(atPath: socketPath))
    }

    @Test func coordinatorDefaultInitCreatesStore() {
        let coordinator = AgentHUDCoordinator()
        #expect(coordinator.store.sessions.isEmpty)
        #expect(coordinator.store.permissions.isEmpty)
    }

    @Test func coordinatorResolvePermissionSendsMessageOverSocket() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let socketPath = AppSupport.directoryURL(in: base).appendingPathComponent("agent-hud.sock").path

        let store = SessionStore()
        let coordinator = AgentHUDCoordinator(socketPath: socketPath, store: store)
        try coordinator.start()
        defer { coordinator.stop() }

        let client = try TestClient.connect(to: socketPath)
        defer { client.close() }

        let startMsg = IPCMessage(
            version: 1, id: "msg-start", timestamp: Date(), agent: "opencode",
            sessionId: "ses-1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        client.send(line: String(decoding: try IPCMessage.encode(startMsg), as: UTF8.self))
        _ = try client.readLine()

        let permMsg = IPCMessage(
            version: 1, id: "msg-perm", timestamp: Date(), agent: "opencode",
            sessionId: "ses-1", type: .permissionRequested,
            payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per-1", tool: "bash", command: "echo test"))
        )
        client.send(line: String(decoding: try IPCMessage.encode(permMsg), as: UTF8.self))
        _ = try client.readLine()

        try await Task.sleep(nanoseconds: 50_000_000)

        #expect(store.permissions["per-1"]?.state == .pending)

        coordinator.resolvePermission(id: "per-1", decision: .approve)
        #expect(store.permissions["per-1"]?.state == .approved)

        let line = try client.readLine()
        #expect(line != nil)
        let responseMsg = try IPCMessage.decode(Data((line ?? "").utf8))
        #expect(responseMsg.type == .permissionResolve)
        if case .permissionResolve(let payload) = responseMsg.payload {
            #expect(payload.permissionId == "per-1")
            #expect(payload.decision == .approve)
        } else {
            Issue.record("Expected permissionResolve payload")
        }
    }

    // MARK: - Question path (M10, §60.7-60.8)

    private func makeQuestionMessage(questionId: String, sessionId: String) -> IPCMessage {
        IPCMessage(
            version: 1, id: "mq-\(questionId)", timestamp: Date(), agent: "opencode",
            sessionId: sessionId, type: .questionRequested,
            payload: .questionRequested(QuestionRequestedPayload(
                questionId: questionId, tool: "question",
                questions: [QuestionItem(question: "Pick A or B?", header: "Choice",
                                         options: [QuestionOption(label: "A"), QuestionOption(label: "B")])]))
        )
    }

    @Test func coordinatorResolveQuestionSendsMessageOverSocket() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let socketPath = AppSupport.directoryURL(in: base).appendingPathComponent("agent-hud.sock").path

        let store = SessionStore()
        let coordinator = AgentHUDCoordinator(socketPath: socketPath, store: store)
        try coordinator.start()
        defer { coordinator.stop() }

        let client = try TestClient.connect(to: socketPath)
        defer { client.close() }

        let startMsg = IPCMessage(
            version: 1, id: "qmsg-start", timestamp: Date(), agent: "opencode",
            sessionId: "qses-1", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(projectPath: "/path", displayName: "proj"))
        )
        client.send(line: String(decoding: try IPCMessage.encode(startMsg), as: UTF8.self))
        _ = try client.readLine()

        client.send(line: String(decoding: try IPCMessage.encode(makeQuestionMessage(questionId: "que-1", sessionId: "qses-1")), as: UTF8.self))
        _ = try client.readLine()

        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(store.questions["que-1"]?.state == .pending)

        coordinator.resolveQuestion(id: "que-1", decision: .answer, answers: [["A"]])
        #expect(store.questions["que-1"]?.state == .answered)

        let line = try client.readLine()
        #expect(line != nil)
        let responseMsg = try IPCMessage.decode(Data((line ?? "").utf8))
        #expect(responseMsg.type == .questionResolve)
        if case .questionResolve(let payload) = responseMsg.payload {
            #expect(payload.questionId == "que-1")
            #expect(payload.decision == .answer)
            #expect(payload.answers == [["A"]])
        } else {
            Issue.record("Expected questionResolve payload")
        }
    }

    @Test func questionNotificationSlotMapsToSingleSelectOptionLabel() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let socketPath = AppSupport.directoryURL(in: base).appendingPathComponent("agent-hud.sock").path

        let store = SessionStore()
        let coordinator = AgentHUDCoordinator(socketPath: socketPath, store: store)
        try coordinator.start()
        defer { coordinator.stop() }

        let client = try TestClient.connect(to: socketPath)
        defer { client.close() }
        client.send(line: String(decoding: try IPCMessage.encode(makeQuestionMessage(questionId: "que-q", sessionId: "qses-1")), as: UTF8.self))
        _ = try client.readLine()
        try await Task.sleep(nanoseconds: 50_000_000)

        coordinator.resolveQuestionFromNotification(questionId: "que-q", slot: 1)
        #expect(store.questions["que-q"]?.state == .answered)

        let line = try client.readLine()
        #expect(line != nil)
        let responseMsg = try IPCMessage.decode(Data((line ?? "").utf8))
        if case .questionResolve(let payload) = responseMsg.payload {
            #expect(payload.decision == .answer)
            #expect(payload.answers == [["B"]])
        } else {
            Issue.record("Expected questionResolve payload")
        }
    }

    @Test func questionNotificationInvalidSlotFallsThroughToOpenHUD() {
        let store = SessionStore()
        store.handleMessage(makeQuestionMessage(questionId: "que-q", sessionId: "qses-1"), connectionID: 1)
        let coordinator = AgentHUDCoordinator(store: store)
        var opened = false
        coordinator.onOpenHUD = { opened = true }

        coordinator.resolveQuestionFromNotification(questionId: "que-q", slot: 9)
        #expect(store.questions["que-q"]?.state == .pending)
        #expect(opened)

        coordinator.resolveQuestionFromNotification(questionId: "que-q", slot: nil)
        #expect(store.questions["que-q"]?.state == .pending)
        #expect(opened)
    }

    @Test func questionNotificationForStaleQuestionIgnored() {
        let store = SessionStore()
        let coordinator = AgentHUDCoordinator(store: store)
        var opened = false
        coordinator.onOpenHUD = { opened = true }

        coordinator.resolveQuestionFromNotification(questionId: "que-missing", slot: 0)
        #expect(store.questions.isEmpty)
        #expect(!opened)
    }

    @Test func coordinatorDefaultInitHasEmptyQuestionStore() {
        let coordinator = AgentHUDCoordinator()
        #expect(coordinator.store.questions.isEmpty)
    }
}
