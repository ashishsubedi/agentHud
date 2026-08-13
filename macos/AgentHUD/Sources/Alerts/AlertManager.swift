import AppKit
import Foundation

final class AlertManager: @unchecked Sendable {
    var onTaskComplete: @Sendable () -> Void = {
        if let sound = NSSound(named: "Glass") {
            sound.play()
        } else {
            NSSound.beep()
        }
    }

    var onPermissionRequired: @Sendable () -> Void = {
        if let sound = NSSound(named: "Hero") ?? NSSound(named: "Ping") {
            sound.play()
        } else {
            NSSound.beep()
        }
    }

    func playTaskComplete() {
        onTaskComplete()
    }

    func playPermissionRequired() {
        onPermissionRequired()
    }
}