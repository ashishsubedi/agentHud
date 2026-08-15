import Foundation
import Testing
@testable import AgentHUD

@Suite(.serialized)
@MainActor
struct MultiSessionTests {
    private func makeBase() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ahud-ms-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    @Test func handlesThreeIndependentSessionsConcurrently() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let socketPath = AppSupport.directoryURL(in: base).appendingPathComponent("agent-hud.sock").path

        let store = SessionStore()
        let coordinator = AgentHUDCoordinator(socketPath: socketPath, store: store, sessionDisconnectDebounceMs: 100)
        try coordinator.start()
        defer { coordinator.stop() }

        // Connect 3 clients (simulating 3 OpenCode sessions in separate terminal panes)
        let client1 = try TestClient.connect(to: socketPath)
        let client2 = try TestClient.connect(to: socketPath)
        let client3 = try TestClient.connect(to: socketPath)
        defer { client1.close(); client2.close(); client3.close() }

        // Handshakes
        client1.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "h1", timestamp: Date(), agent: "opencode", sessionId: nil, type: .hello, payload: .hello(HelloPayload(clientId: "c1", pid: 1, agentVersion: "1.0")))), as: UTF8.self))
        client2.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "h2", timestamp: Date(), agent: "opencode", sessionId: nil, type: .hello, payload: .hello(HelloPayload(clientId: "c2", pid: 2, agentVersion: "1.0")))), as: UTF8.self))
        client3.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "h3", timestamp: Date(), agent: "opencode", sessionId: nil, type: .hello, payload: .hello(HelloPayload(clientId: "c3", pid: 3, agentVersion: "1.0")))), as: UTF8.self))
        _ = try client1.readLine(); _ = try client2.readLine(); _ = try client3.readLine()

        // Start sessions
        client1.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "s1", timestamp: Date(), agent: "opencode", sessionId: "ses_backend", type: .sessionStarted, payload: .sessionStarted(SessionStartedPayload(projectPath: "/backend", displayName: "backend")))), as: UTF8.self))
        client2.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "s2", timestamp: Date(), agent: "opencode", sessionId: "ses_frontend", type: .sessionStarted, payload: .sessionStarted(SessionStartedPayload(projectPath: "/frontend", displayName: "frontend")))), as: UTF8.self))
        client3.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "s3", timestamp: Date(), agent: "opencode", sessionId: "ses_mobile", type: .sessionStarted, payload: .sessionStarted(SessionStartedPayload(projectPath: "/mobile", displayName: "mobile")))), as: UTF8.self))
        _ = try client1.readLine(); _ = try client2.readLine(); _ = try client3.readLine()

        // Send permission requests for backend and frontend
        client1.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "p1", timestamp: Date(), agent: "opencode", sessionId: "ses_backend", type: .permissionRequested, payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_backend_1", tool: "bash", command: "npm test")))), as: UTF8.self))
        client2.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "p2", timestamp: Date(), agent: "opencode", sessionId: "ses_frontend", type: .permissionRequested, payload: .permissionRequested(PermissionRequestedPayload(permissionId: "per_frontend_1", tool: "bash", command: "npm run dev")))), as: UTF8.self))
        _ = try client1.readLine(); _ = try client2.readLine()

        try await Task.sleep(nanoseconds: 50_000_000)

        #expect(store.sessions.count == 3)
        #expect(store.sessions["ses_backend"]?.displayName == "backend")
        #expect(store.sessions["ses_frontend"]?.displayName == "frontend")
        #expect(store.sessions["ses_mobile"]?.displayName == "mobile")

        #expect(store.permissions.count == 2)
        #expect(store.permissions["per_backend_1"]?.state == .pending)
        #expect(store.permissions["per_frontend_1"]?.state == .pending)

        // Resolve frontend decision to approve
        coordinator.resolvePermission(id: "per_frontend_1", decision: .approve)

        let frontendReply = try client2.readLine()
        #expect(frontendReply != nil)
        let frontendMsg = try IPCMessage.decode(Data((frontendReply ?? "").utf8))
        #expect(frontendMsg.type == .permissionResolve)
        if case .permissionResolve(let p) = frontendMsg.payload {
            #expect(p.permissionId == "per_frontend_1")
            #expect(p.decision == .approve)
        }

        // Backend permission must remain pending and untouched
        #expect(store.permissions["per_backend_1"]?.state == .pending)

        // Disconnect mobile client (session 3)
        client3.close()
        for _ in 0..<20 {
            if store.sessions["ses_mobile"] == nil { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        // Mobile session removed, backend and frontend sessions remain active
        #expect(store.sessions["ses_mobile"] == nil)
        #expect(store.sessions["ses_backend"] != nil)
        #expect(store.sessions["ses_frontend"] != nil)
    }

    @Test func agyDaemonSessionSurvivesHudRestartReconnect() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let socketPath = AppSupport.directoryURL(in: base).appendingPathComponent("agent-hud.sock").path

        // HUD instance 1
        let store1 = SessionStore()
        let coordinator1 = AgentHUDCoordinator(socketPath: socketPath, store: store1, sessionDisconnectDebounceMs: 100)
        try coordinator1.start()

        // AGY daemon registers its conversation
        let daemon1 = try TestClient.connect(to: socketPath)
        daemon1.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "h1", timestamp: Date(), agent: "agy", sessionId: nil, type: .hello, payload: .hello(HelloPayload(clientId: "agy-daemon", pid: 42, agentVersion: "1.1.12")))), as: UTF8.self))
        _ = try daemon1.readLine()
        daemon1.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "s1", timestamp: Date(), agent: "agy", sessionId: "conv_agy_1", type: .sessionStarted, payload: .sessionStarted(SessionStartedPayload(projectPath: "/proj", displayName: "proj")))), as: UTF8.self))
        _ = try daemon1.readLine()
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(store1.sessions["conv_agy_1"] != nil)
        daemon1.close()

        // HUD restart: stop old server (unlinks socket), fresh store
        coordinator1.stop()
        try await Task.sleep(nanoseconds: 100_000_000)

        let store2 = SessionStore()
        let coordinator2 = AgentHUDCoordinator(socketPath: socketPath, store: store2, sessionDisconnectDebounceMs: 100)
        try coordinator2.start()
        defer { coordinator2.stop() }

        // AGY daemon reconnects and re-registers after restart
        let daemon2 = try TestClient.connect(to: socketPath)
        defer { daemon2.close() }
        daemon2.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "h2", timestamp: Date(), agent: "agy", sessionId: nil, type: .hello, payload: .hello(HelloPayload(clientId: "agy-daemon", pid: 42, agentVersion: "1.1.12")))), as: UTF8.self))
        _ = try daemon2.readLine()
        daemon2.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "s2", timestamp: Date(), agent: "agy", sessionId: "conv_agy_1", type: .sessionStarted, payload: .sessionStarted(SessionStartedPayload(projectPath: "/proj", displayName: "proj")))), as: UTF8.self))
        _ = try daemon2.readLine()
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(store2.sessions["conv_agy_1"] != nil)
    }

    @Test func agySessionSurvivesOpencodeTabEndAndRetireLogic() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let socketPath = AppSupport.directoryURL(in: base).appendingPathComponent("agent-hud.sock").path

        let store = SessionStore()
        let coordinator = AgentHUDCoordinator(socketPath: socketPath, store: store, sessionDisconnectDebounceMs: 100)
        try coordinator.start()
        defer { coordinator.stop() }

        // AGY daemon holds its conversation
        let agy = try TestClient.connect(to: socketPath)
        defer { agy.close() }
        agy.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "ha", timestamp: Date(), agent: "agy", sessionId: nil, type: .hello, payload: .hello(HelloPayload(clientId: "agy-daemon", pid: 42, agentVersion: "1.1.12")))), as: UTF8.self))
        _ = try agy.readLine()
        agy.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "sa", timestamp: Date(), agent: "agy", sessionId: "conv_agy_1", type: .sessionStarted, payload: .sessionStarted(SessionStartedPayload(projectPath: "/proj", displayName: "proj")))), as: UTF8.self))
        _ = try agy.readLine()

        // OpenCode tab connects, registers, then ends its session on its own connection
        let oc = try TestClient.connect(to: socketPath)
        oc.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "ho", timestamp: Date(), agent: "opencode", sessionId: nil, type: .hello, payload: .hello(HelloPayload(clientId: "oc-tab", pid: 7, agentVersion: "1.0")))), as: UTF8.self))
        _ = try oc.readLine()
        oc.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "so", timestamp: Date(), agent: "opencode", sessionId: "oc_ses_1", type: .sessionStarted, payload: .sessionStarted(SessionStartedPayload(projectPath: "/proj", displayName: "proj")))), as: UTF8.self))
        _ = try oc.readLine()
        oc.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "eo", timestamp: Date(), agent: "opencode", sessionId: "oc_ses_1", type: .sessionEnded, payload: .sessionEnded)), as: UTF8.self))
        _ = try oc.readLine()

        try await Task.sleep(nanoseconds: 50_000_000)

        // AGY conversation must survive the opencode tab's session.ended and close
        #expect(store.sessions["conv_agy_1"] != nil)
        #expect(store.sessions["oc_ses_1"] == nil)
        oc.close()
        try await Task.sleep(nanoseconds: 150_000_000)
        #expect(store.sessions["conv_agy_1"] != nil)
    }

    @Test func concurrentSessionsNavigateToIndependentTargets() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let socketPath = AppSupport.directoryURL(in: base).appendingPathComponent("agent-hud.sock").path

        var activatedHosts: [pid_t] = []
        var navigatedTargets: [TerminalTarget] = []

        let hostService = NSRunningApplicationActivationService(
            lookup: { pid in (localizedName: "Ghostty", pid: pid) },
            activateApp: { activatedHosts.append($0) }
        )

        let mockNavigation = MockTerminalNavigationService { target in
            navigatedTargets.append(target)
        }

        let twoPhaseService = TwoPhaseSessionActivationService(
            hostService: hostService,
            navigationService: mockNavigation,
            ghosttyStrategy: GhosttyNavigationStrategy(runScript: { _ in })
        )

        let store = SessionStore()
        let coordinator = AgentHUDCoordinator(
            socketPath: socketPath,
            store: store,
            activationService: twoPhaseService,
            sessionDisconnectDebounceMs: 100
        )
        try coordinator.start()
        defer { coordinator.stop() }

        // Connect 3 clients with different targets
        let client1 = try TestClient.connect(to: socketPath)
        let client2 = try TestClient.connect(to: socketPath)
        let client3 = try TestClient.connect(to: socketPath)
        defer { client1.close(); client2.close(); client3.close() }

        // Handshakes
        client1.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "h1", timestamp: Date(), agent: "agy", sessionId: nil, type: .hello, payload: .hello(HelloPayload(clientId: "agy-1", pid: 101, agentVersion: "1.0")))), as: UTF8.self))
        client2.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "h2", timestamp: Date(), agent: "opencode", sessionId: nil, type: .hello, payload: .hello(HelloPayload(clientId: "oc-1", pid: 102, agentVersion: "1.0")))), as: UTF8.self))
        client3.send(line: String(decoding: try IPCMessage.encode(IPCMessage(version: 1, id: "h3", timestamp: Date(), agent: "opencode", sessionId: nil, type: .hello, payload: .hello(HelloPayload(clientId: "oc-2", pid: 103, agentVersion: "1.0")))), as: UTF8.self))
        _ = try client1.readLine(); _ = try client2.readLine(); _ = try client3.readLine()

        // 1. Session 1 in Herdr
        let herdrTarget = TerminalTarget(kind: .herdr, paneId: "herdr_pane_1")
        client1.send(line: String(decoding: try IPCMessage.encode(IPCMessage(
            version: 1, id: "s1", timestamp: Date(), agent: "agy", sessionId: "ses_herdr", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(
                projectPath: "/backend", displayName: "backend",
                activationContext: SessionActivationContext(application: "Ghostty", pid: 500, terminalTarget: herdrTarget)
            ))
        )), as: UTF8.self))
        _ = try client1.readLine()

        // 2. Session 2 in tmux
        let tmuxTarget = TerminalTarget(kind: .tmux, paneId: "%7", socketPath: "/tmp/tmux.sock")
        client2.send(line: String(decoding: try IPCMessage.encode(IPCMessage(
            version: 1, id: "s2", timestamp: Date(), agent: "opencode", sessionId: "ses_tmux", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(
                projectPath: "/frontend", displayName: "frontend",
                activationContext: SessionActivationContext(application: "Ghostty", pid: 500, terminalTarget: tmuxTarget)
            ))
        )), as: UTF8.self))
        _ = try client2.readLine()

        // 3. Session 3 in Ghostty native tab
        let ghosttyTarget = TerminalTarget(kind: .ghostty, tty: "/dev/ttys004", processPid: 103)
        client3.send(line: String(decoding: try IPCMessage.encode(IPCMessage(
            version: 1, id: "s3", timestamp: Date(), agent: "opencode", sessionId: "ses_ghostty", type: .sessionStarted,
            payload: .sessionStarted(SessionStartedPayload(
                projectPath: "/mobile", displayName: "mobile",
                activationContext: SessionActivationContext(application: "Ghostty", pid: 500, terminalTarget: ghosttyTarget)
            ))
        )), as: UTF8.self))
        _ = try client3.readLine()

        try await Task.sleep(nanoseconds: 50_000_000)

        #expect(store.sessions.count == 3)
        #expect(store.sessions["ses_herdr"]?.navigationCapability == .exactTarget(.herdr))
        #expect(store.sessions["ses_tmux"]?.navigationCapability == .exactTarget(.tmux))
        #expect(store.sessions["ses_ghostty"]?.navigationCapability == .exactTarget(.ghostty))

        // Activate each session independently
        coordinator.activateSession(id: "ses_herdr")
        coordinator.activateSession(id: "ses_tmux")
        coordinator.activateSession(id: "ses_ghostty")

        #expect(activatedHosts == [500, 500, 500])
        #expect(navigatedTargets.count == 3)
        #expect(navigatedTargets[0].kind == .herdr)
        #expect(navigatedTargets[0].paneId == "herdr_pane_1")
        #expect(navigatedTargets[1].kind == .tmux)
        #expect(navigatedTargets[1].paneId == "%7")
        #expect(navigatedTargets[2].kind == .ghostty)
        #expect(navigatedTargets[2].tty == "/dev/ttys004")
    }
}
