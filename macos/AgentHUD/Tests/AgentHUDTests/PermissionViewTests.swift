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
        let view = PermissionView(request: request) { decision in
            resolvedDecision = decision
        }
        #expect(view.request.permissionId == "per_123")
        #expect(view.request.tool == "bash")
        #expect(resolvedDecision == nil)
    }
}
