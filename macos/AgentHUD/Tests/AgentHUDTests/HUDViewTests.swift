import Foundation
import SwiftUI
import Testing
@testable import AgentHUD

@MainActor
struct HUDViewTests {
    @Test func hudViewCanBeInstantiatedWithEmptyStore() {
        let store = SessionStore()
        let view = HUDView(store: store)
        #expect(view.store.sessions.isEmpty)
        #expect(view.store.permissions.isEmpty)
    }

    @Test func hudViewResolvesPermissionViaStore() {
        let store = SessionStore()
        let requestMessage = IPCMessage(
            version: 1,
            id: "msg1",
            timestamp: Date(),
            agent: "opencode",
            sessionId: "ses1",
            type: .permissionRequested,
            payload: .permissionRequested(
                PermissionRequestedPayload(
                    permissionId: "per1",
                    tool: "bash",
                    description: "test",
                    command: "ls",
                    workingDirectory: nil
                )
            )
        )
        store.handleMessage(requestMessage, connectionID: 100)
        #expect(store.permissions["per1"]?.state == .pending)

        let resolveMessage = IPCMessage(
            version: 1,
            id: "msg2",
            timestamp: Date(),
            agent: "agenthud",
            sessionId: "ses1",
            type: .permissionResolve,
            payload: .permissionResolve(
                PermissionResolvePayload(permissionId: "per1", decision: .approve)
            )
        )
        store.handleMessage(resolveMessage, connectionID: 100)
        #expect(store.permissions["per1"]?.state == .approved)
    }
}
