import AppKit
import os
import SwiftUI

@main
struct AgentHUDApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        MenuBarExtra("Agent HUD", systemImage: "shield.fill") {
            Text("Agent HUD")
            Divider()
            Button("Quit") { NSApp.terminate(nil) }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        do {
            let dir = try AppSupport.prepareDirectory(in: base)
            Logger.state.notice("application support ready at \(dir.path, privacy: .public)")
        } catch {
            Logger.state.error("could not prepare application support directory: \(error, privacy: .public)")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Logger.state.notice("application terminating")
    }
}