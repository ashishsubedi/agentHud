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

    @Test func hudViewStretchesToHalfScreenThenScrolls() {
        let expected = max(450, (NSScreen.main?.visibleFrame.height ?? 900) / 2)
        #expect(HUDView.maxHeight == expected)
        #expect(HUDView.maxHeight >= HUDView.minHeight)
        #expect(HUDView.hudWidth == 360)
    }

    @Test func hudViewSizeClampsToContentWithBounds() {
        let small = HUDView.clampedSize(idealHeight: 100)
        #expect(small.height == HUDView.minHeight)
        #expect(small.width == HUDView.hudWidth)

        let middleVal = (HUDView.minHeight + HUDView.maxHeight) / 2
        let middle = HUDView.clampedSize(idealHeight: middleVal)
        #expect(middle.height == middleVal)

        let large = HUDView.clampedSize(idealHeight: HUDView.maxHeight * 3)
        #expect(large.height == HUDView.maxHeight)
    }

    @Test func floatingModeHasWiderAndTallerDimensions() {
        #expect(HUDView.floatWidth > HUDView.hudWidth)
        #expect(HUDView.floatMinHeight > HUDView.minHeight)
        #expect(HUDView.floatWidth == 420)
        #expect(HUDView.floatMinHeight == 340)

        let floatSmall = HUDView.clampedSize(idealHeight: 100, isFloating: true)
        #expect(floatSmall.width == HUDView.floatWidth)
        #expect(floatSmall.height == HUDView.floatMinHeight)

        let floatLarge = HUDView.clampedSize(idealHeight: 3000, isFloating: true)
        #expect(floatLarge.width == HUDView.floatWidth)
        #expect(floatLarge.height == HUDView.floatMaxHeight)
    }

    @Test func hudHeightGrowsWithContentUpToMaxThenScrolls() {
        let compact = HUDView.nextHeight(current: 0, contentHeight: 100)
        #expect(compact == HUDView.minHeight)

        let oneIdleAgent = HUDView.nextHeight(current: 0, contentHeight: 180)
        #expect(oneIdleAgent == HUDView.minHeight)

        let middleVal = (HUDView.minHeight + HUDView.maxHeight) / 2
        let twoNotifications = HUDView.nextHeight(current: 0, contentHeight: middleVal)
        #expect(twoNotifications == middleVal)

        let overflowing = HUDView.nextHeight(current: middleVal, contentHeight: HUDView.maxHeight * 4)
        #expect(overflowing == HUDView.maxHeight)

        let unchanged = HUDView.nextHeight(current: middleVal, contentHeight: middleVal)
        #expect(unchanged == nil)
    }

    @Test func sessionListKeepsInsertionOrderEvenWithPendingPermissions() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "m1", timestamp: Date(), agent: "opencode", sessionId: "s1",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "agentHud"))),
            connectionID: 1
        )
        store.handleMessage(
            IPCMessage(version: 1, id: "m2", timestamp: Date(), agent: "opencode", sessionId: "s2",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "scripts"))),
            connectionID: 2
        )
        store.handleMessage(
            IPCMessage(version: 1, id: "m3", timestamp: Date(), agent: "opencode", sessionId: "s2",
                       type: .permissionRequested,
                       payload: .permissionRequested(PermissionRequestedPayload(
                            permissionId: "per1", tool: "bash", description: "test", command: "ls", workingDirectory: "/p"))),
            connectionID: 2
        )

        let view = HUDView(store: store)
        #expect(view.orderedSessions.map(\.displayName) == ["agentHud", "scripts"])
    }

    @Test func sessionListKeepsInsertionOrderWhenNoPendingPermissions() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "m1", timestamp: Date(), agent: "opencode", sessionId: "s1",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "agentHud"))),
            connectionID: 1
        )
        store.handleMessage(
            IPCMessage(version: 1, id: "m2", timestamp: Date(), agent: "opencode", sessionId: "s2",
                       type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "scripts"))),
            connectionID: 2
        )

        let view = HUDView(store: store)
        #expect(view.orderedSessions.map(\.displayName) == ["agentHud", "scripts"])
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

    // MARK: - Question popover path (M10, §60.9)

    @Test func hudViewShowsPendingQuestionsAboveSessions() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "q1", timestamp: Date(), agent: "opencode",
                       sessionId: "ses1", type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "proj"))),
            connectionID: 1
        )
        store.handleMessage(
            IPCMessage(version: 1, id: "q2", timestamp: Date(), agent: "opencode",
                       sessionId: "ses1", type: .questionRequested,
                       payload: .questionRequested(QuestionRequestedPayload(
                           questionId: "que1", tool: "question",
                           questions: [QuestionItem(question: "Pick?", header: "Choice",
                                                    options: [QuestionOption(label: "A"), QuestionOption(label: "B")])]))),
            connectionID: 1
        )

        let view = HUDView(store: store)
        #expect(view.pendingQuestions.count == 1)
        #expect(view.pendingQuestions.first?.questionId == "que1")
    }

    @Test func hudViewHasNoPendingQuestionsWhenNone() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "q1", timestamp: Date(), agent: "opencode",
                       sessionId: "ses1", type: .sessionStarted,
                       payload: .sessionStarted(SessionStartedPayload(projectPath: "/p", displayName: "proj"))),
            connectionID: 1
        )
        let view = HUDView(store: store)
        #expect(view.pendingQuestions.isEmpty)
    }

    @Test func hudViewQuestionResolveRunsStoreWhenNoClosure() {
        let store = SessionStore()
        store.handleMessage(
            IPCMessage(version: 1, id: "q2", timestamp: Date(), agent: "opencode",
                       sessionId: "ses1", type: .questionRequested,
                       payload: .questionRequested(QuestionRequestedPayload(
                           questionId: "que1", questions: [QuestionItem(question: "Pick?", header: "Choice")]))),
            connectionID: 1
        )
        store.handleMessage(
            IPCMessage(version: 1, id: "qr", timestamp: Date(), agent: "agenthud",
                       sessionId: "ses1", type: .questionResolve,
                       payload: .questionResolve(QuestionResolvePayload(questionId: "que1", decision: .answer, answers: [["A"]]))),
            connectionID: 1
        )
        #expect(store.questions["que1"]?.state == .answered)
        let view = HUDView(store: store)
        #expect(view.pendingQuestions.isEmpty)
    }

    @Test func hudViewCanBeInstantiatedWithFloatingOptions() {
        let store = SessionStore()
        var toggledFloat = false
        var closedFloat = false
        let view = HUDView(
            store: store,
            isFloating: true,
            onToggleFloat: { toggledFloat = true },
            onCloseFloat: { closedFloat = true }
        )
        #expect(view.isFloating == true)
        view.onToggleFloat?()
        #expect(toggledFloat == true)
        view.onCloseFloat?()
        #expect(closedFloat == true)
    }
}

