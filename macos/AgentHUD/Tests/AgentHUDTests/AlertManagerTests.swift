import AppKit
import Foundation
import Testing
@testable import AgentHUD

private final class TestAlertCounter: @unchecked Sendable {
    var count = 0
}

@MainActor
struct AlertManagerTests {
    @Test func alertManagerInvokesTaskCompleteCallback() {
        let counter = TestAlertCounter()
        let manager = AlertManager()
        manager.onTaskComplete = {
            counter.count += 1
        }
        manager.playTaskComplete()
        #expect(counter.count == 1)
    }

    @Test func alertManagerInvokesPermissionRequiredCallback() {
        let counter = TestAlertCounter()
        let manager = AlertManager()
        manager.onPermissionRequired = {
            counter.count += 1
        }
        manager.playPermissionRequired()
        #expect(counter.count == 1)
    }
}

