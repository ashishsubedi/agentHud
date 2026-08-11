import Foundation
import SwiftUI
import Testing
@testable import AgentHUD

@MainActor
struct PermissionViewTests {
    @Test func permissionViewCanBeInstantiated() {
        let request = PermissionRequest(
            permissionId: "per_123",
            sessionId: "ses_456",
            tool: "bash",
            description: "Run command",
            command: "echo test",
            workingDirectory: "/tmp",
            connectionID: 1
        )
        var resolvedDecision: PermissionDecision?
        let view = PermissionView(request: request, onResolve: { decision in
            resolvedDecision = decision
        })
        #expect(view.request.permissionId == "per_123")
        #expect(view.request.tool == "bash")
        #expect(resolvedDecision == nil)
    }

    @Test func permissionViewCanBeInstantiatedWithSessionContext() {
        let request = PermissionRequest(
            permissionId: "per_123",
            sessionId: "ses_456",
            tool: "bash",
            command: "npm install",
            connectionID: 1
        )
        let view = PermissionView(
            request: request,
            sessionDisplayName: "my-backend",
            projectPath: "/projects/backend"
        )
        #expect(view.sessionDisplayName == "my-backend")
        #expect(view.projectPath == "/projects/backend")
    }
}
