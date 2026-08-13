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
        try await Task.sleep(nanoseconds: 150_000_000)

        // Mobile session removed, backend and frontend sessions remain active
        #expect(store.sessions["ses_mobile"] == nil)
        #expect(store.sessions["ses_backend"] != nil)
        #expect(store.sessions["ses_frontend"] != nil)
    }
}
