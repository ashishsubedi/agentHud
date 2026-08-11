import Foundation
import os
@preconcurrency import UserNotifications

final class NotificationManager: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let categoryIdentifier = "PERMISSION"
    static let actionApprove = "APPROVE"
    static let actionAlways = "ALWAYS"
    static let actionDeny = "DENY"

    static func decision(forActionIdentifier id: String) -> PermissionDecision? {
        switch id {
        case actionApprove:
            return .approve
        case actionAlways:
            return .always
        case actionDeny:
            return .deny
        default:
            return nil
        }
    }

    static var permissionCategory: UNNotificationCategory {
        let approveAction = UNNotificationAction(
            identifier: actionApprove,
            title: "Approve",
            options: []
        )
        let alwaysAction = UNNotificationAction(
            identifier: actionAlways,
            title: "Always",
            options: []
        )
        let denyAction = UNNotificationAction(
            identifier: actionDeny,
            title: "Deny",
            options: [.destructive]
        )
        return UNNotificationCategory(
            identifier: categoryIdentifier,
            actions: [approveAction, alwaysAction, denyAction],
            intentIdentifiers: [],
            options: []
        )
    }

    var onResolve: ((_ permissionId: String, _ decision: PermissionDecision) -> Void)?
    var onOpen: ((_ permissionId: String) -> Void)?

    init(
        onResolve: ((_ permissionId: String, _ decision: PermissionDecision) -> Void)? = nil,
        onOpen: ((_ permissionId: String) -> Void)? = nil
    ) {
        self.onResolve = onResolve
        self.onOpen = onOpen
        super.init()
    }

    func setup() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([Self.permissionCategory])
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error = error {
                Logger.notification.error("Notification authorization error: \(error.localizedDescription, privacy: .public)")
            } else {
                Logger.notification.notice("Notification authorization result: granted=\(granted)")
            }
            center.getNotificationSettings { settings in
                Logger.notification.notice("Notification authorization status: \(settings.authorizationStatus.rawValue)")
            }
        }
    }

    func postNotification(for request: PermissionRequest, session: AgentSession) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(session.agent.capitalized) · \(session.displayName)"

        var lines: [String] = ["Tool: \(request.tool)"]
        if let command = request.command, !command.isEmpty {
            lines.append("Command: \(command)")
        }
        if let workingDir = request.workingDirectory, !workingDir.isEmpty {
            lines.append("Directory: \(workingDir)")
        }
        content.body = lines.joined(separator: "\n")
        content.categoryIdentifier = Self.categoryIdentifier
        content.sound = .default

        let unRequest = UNNotificationRequest(
            identifier: request.permissionId,
            content: content,
            trigger: nil
        )

        UNUserNotificationCenter.current().add(unRequest)
    }

    func removeNotification(permissionId: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [permissionId])
    }

    // MARK: - UNUserNotificationCenterDelegate

    func handle(actionIdentifier: String, permissionId: String) {
        if let decision = Self.decision(forActionIdentifier: actionIdentifier) {
            onResolve?(permissionId, decision)
        } else if actionIdentifier == UNNotificationDefaultActionIdentifier {
            onOpen?(permissionId)
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let permissionId = response.notification.request.identifier
        handle(actionIdentifier: response.actionIdentifier, permissionId: permissionId)
        completionHandler()
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
