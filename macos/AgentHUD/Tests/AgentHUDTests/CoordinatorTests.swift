import Foundation
import Testing
@testable import AgentHUD

@Suite(.serialized)
@MainActor
struct CoordinatorTests {
    private func makeBase() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ahud-coord-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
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
}
