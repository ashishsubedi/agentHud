import AppKit
import Foundation

final class AlertManager: @unchecked Sendable {
    var onTaskComplete: @Sendable () -> Void = { NSSound.beep() }

    func playTaskComplete() {
        onTaskComplete()
    }
}