import Foundation
import Testing
@testable import AgentHUD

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
}
