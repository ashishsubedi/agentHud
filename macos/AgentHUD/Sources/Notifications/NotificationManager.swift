import Foundation
import os
@preconcurrency import UserNotifications

final class NotificationManager: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let categoryIdentifier = "PERMISSION"
    static let actionApprove = "APPROVE"
    static let actionAlways = "ALWAYS"
    static let actionDeny = "DENY"

    static let questionCategoryIdentifier = "QUESTION"

    static func answerAction(for slot: Int) -> String {
        "QUESTION_ANSWER_\(slot)"
    }

    static var questionCategory: UNNotificationCategory {
        let actions = (0..<4).map { i in
            UNNotificationAction(
                identifier: answerAction(for: i),
                title: "Answer \(i + 1)",
                options: []
            )
        }
        return UNNotificationCategory(
            identifier: questionCategoryIdentifier,
            actions: actions,
            intentIdentifiers: [],
            options: []
        )
    }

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
    var onQuestionResolve: ((_ questionId: String, _ decision: QuestionDecision, _ slot: Int?) -> Void)?

    init(
        onResolve: ((_ permissionId: String, _ decision: PermissionDecision) -> Void)? = nil,
        onOpen: ((_ permissionId: String) -> Void)? = nil,
        onQuestionResolve: ((_ questionId: String, _ decision: QuestionDecision, _ slot: Int?) -> Void)? = nil
    ) {
        self.onResolve = onResolve
        self.onOpen = onOpen
        self.onQuestionResolve = onQuestionResolve
        super.init()
    }

    func setup() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([Self.permissionCategory, Self.questionCategory])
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

    static func answerSlot(forActionIdentifier id: String) -> Int? {
        let prefix = "QUESTION_ANSWER_"
        guard id.hasPrefix(prefix), let slot = Int(id.dropFirst(prefix.count)),
              slot >= 0, slot < 4 else { return nil }
        return slot
    }

    func handleQuestion(actionIdentifier: String, questionId: String) {
        if let slot = Self.answerSlot(forActionIdentifier: actionIdentifier) {
            onQuestionResolve?(questionId, .answer, slot)
        } else if actionIdentifier == UNNotificationDefaultActionIdentifier {
            onOpen?(questionId)
        }
    }

    func removeQuestionNotification(questionId: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [questionId])
    }

    func postQuestionNotification(for request: QuestionRequest, session: AgentSession) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(session.agent.capitalized) · \(session.displayName)"
        var lines: [String] = []
        for item in request.questions {
            let label = item.header.isEmpty ? item.question : "\(item.header) — \(item.question)"
            lines.append(label)
            for (i, option) in item.options.enumerated() {
                lines.append("  \(i + 1). \(option.label)")
            }
        }
        content.body = lines.joined(separator: "\n")
        content.categoryIdentifier = Self.questionCategoryIdentifier
        content.sound = .default

        let unRequest = UNNotificationRequest(
            identifier: request.questionId,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(unRequest)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let questionId = response.notification.request.identifier
        if response.notification.request.content.categoryIdentifier == Self.questionCategoryIdentifier {
            handleQuestion(actionIdentifier: response.actionIdentifier, questionId: questionId)
        } else {
            handle(actionIdentifier: response.actionIdentifier, permissionId: questionId)
        }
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
