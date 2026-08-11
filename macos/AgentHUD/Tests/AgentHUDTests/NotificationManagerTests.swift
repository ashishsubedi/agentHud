import Foundation
import Testing
import UserNotifications
@testable import AgentHUD

struct NotificationManagerTests {
    @Test func actionIdentifierDecoding() {
        let approveDecision = NotificationManager.decision(forActionIdentifier: NotificationManager.actionApprove)
        #expect(approveDecision == .approve)

        let denyDecision = NotificationManager.decision(forActionIdentifier: NotificationManager.actionDeny)
        #expect(denyDecision == .deny)

        let alwaysDecision = NotificationManager.decision(forActionIdentifier: NotificationManager.actionAlways)
        #expect(alwaysDecision == .always)

        let defaultDecision = NotificationManager.decision(forActionIdentifier: UNNotificationDefaultActionIdentifier)
        #expect(defaultDecision == nil)
    }

    @Test func notificationCategoryRegistration() {
        let category = NotificationManager.permissionCategory
        #expect(category.identifier == NotificationManager.categoryIdentifier)
        #expect(category.actions.count == 3)
        #expect(category.actions.contains { $0.identifier == NotificationManager.actionApprove })
        #expect(category.actions.contains { $0.identifier == NotificationManager.actionAlways })
        #expect(category.actions.contains { $0.identifier == NotificationManager.actionDeny })
    }

    @Test func alwaysActionResolvesPermission() {
        var opened: String?
        var resolved: String?
        var decision: PermissionDecision?
        let manager = NotificationManager(
            onResolve: { id, d in resolved = id; decision = d },
            onOpen: { id in opened = id }
        )

        manager.handle(actionIdentifier: NotificationManager.actionAlways, permissionId: "per_4")
        #expect(resolved == "per_4")
        #expect(decision == .always)
        #expect(opened == nil)
    }

    @Test func bodyClickOpensHUD() {
        var opened: String?
        var resolved: String?
        let manager = NotificationManager(
            onResolve: { id, _ in resolved = id },
            onOpen: { id in opened = id }
        )

        manager.handle(actionIdentifier: UNNotificationDefaultActionIdentifier, permissionId: "per_1")
        #expect(opened == "per_1")
        #expect(resolved == nil)

        manager.handle(actionIdentifier: NotificationManager.actionApprove, permissionId: "per_2")
        #expect(resolved == "per_2")
        #expect(opened == "per_1")
    }

    @Test func unknownActionIdentifierIsIgnored() {
        var opened: String?
        var resolved: String?
        let manager = NotificationManager(
            onResolve: { id, _ in resolved = id },
            onOpen: { id in opened = id }
        )

        manager.handle(actionIdentifier: "bogus.action", permissionId: "per_3")
        #expect(opened == nil)
        #expect(resolved == nil)
    }
}
