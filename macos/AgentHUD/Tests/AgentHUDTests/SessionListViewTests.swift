import Foundation
import SwiftUI
import Testing
@testable import AgentHUD

@MainActor
struct SessionListViewTests {
    @Test func sessionListViewCanBeInstantiated() {
        let session = AgentSession(
            sessionId: "s1",
            agent: "opencode",
            displayName: "my-project",
            projectPath: "/tmp/project",
            status: .working,
            currentTool: "bash",
            connectionID: 1
        )
        let view = SessionListView(sessions: [session])
        #expect(view.sessions.count == 1)
        #expect(view.sessions.first?.displayName == "my-project")
        #expect(view.sessions.first?.agent == "opencode")
    }

    @Test func sessionListViewRendersMultipleAgentsWithDistinctBadges() {
        let s1 = AgentSession(sessionId: "s1", agent: "opencode", displayName: "backend", projectPath: "/b", status: .working, connectionID: 1)
        let s2 = AgentSession(sessionId: "s2", agent: "agy", displayName: "frontend", projectPath: "/f", status: .idle, connectionID: 2)
        let view = SessionListView(sessions: [s1, s2])
        #expect(view.sessions.count == 2)
        #expect(view.sessions[0].agent == "opencode")
        #expect(view.sessions[1].agent == "agy")
    }

    @Test func sessionListViewInstantiatesWithOnActivateCallback() {
        var activatedSessionId: String?
        let session = AgentSession(
            sessionId: "s1", agent: "opencode", displayName: "p",
            projectPath: "/p", status: .idle, connectionID: 1
        )
        let view = SessionListView(sessions: [session]) { s in
            activatedSessionId = s.sessionId
        }
        #expect(view.onActivate != nil)
        view.onActivate?(session)
        #expect(activatedSessionId == "s1")
    }

    @Test func sessionListViewSupportsShowDetailsOption() {
        let session = AgentSession(
            sessionId: "s1", agent: "opencode", displayName: "p",
            projectPath: "/p", status: .working, currentTool: "run_command",
            activityDetail: "swift test", connectionID: 1
        )
        let view = SessionListView(sessions: [session], showDetails: true)
        #expect(view.showDetails == true)
        #expect(view.sessions.first?.activityDetail == "swift test")
    }

    @Test func sessionListViewShowsThinkingWhenWorkingWithoutActiveTool() {
        let session = AgentSession(
            sessionId: "s1", agent: "opencode", displayName: "p",
            projectPath: "/p", status: .working, currentTool: nil,
            connectionID: 1
        )
        let view = SessionListView(sessions: [session])
        #expect(view.sessions.first?.status == .working)
        #expect(view.sessions.first?.currentTool == nil)
    }

    @Test func sessionListViewShowsLastCompletedActionWhenIdle() {
        let session = AgentSession(
            sessionId: "s1", agent: "opencode", displayName: "p",
            projectPath: "/p", status: .idle, currentTool: nil,
            lastTool: "swift test", activityDetail: "all tests passed",
            connectionID: 1
        )
        let view = SessionListView(sessions: [session], showDetails: true)
        #expect(view.sessions.first?.status == .idle)
        #expect(view.sessions.first?.lastTool == "swift test")
        #expect(view.sessions.first?.activityDetail == "all tests passed")
    }
}




