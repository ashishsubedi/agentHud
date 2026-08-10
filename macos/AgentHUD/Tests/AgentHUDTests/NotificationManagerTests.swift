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

        let defaultDecision = NotificationManager.decision(forActionIdentifier: UNNotificationDefaultActionIdentifier)
        #expect(defaultDecision == nil)
    }

    @Test func notificationCategoryRegistration() {
        let category = NotificationManager.permissionCategory
        #expect(category.identifier == NotificationManager.categoryIdentifier)
        #expect(category.actions.count == 2)
        #expect(category.actions.contains { $0.identifier == NotificationManager.actionApprove })
        #expect(category.actions.contains { $0.identifier == NotificationManager.actionDeny })
    }
}
