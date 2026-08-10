import AppKit
import os
import SwiftUI

@main
struct AgentHUDApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State var coordinator: AgentHUDCoordinator

    init() {
        let coord = AgentHUDCoordinator()
        _coordinator = State(initialValue: coord)
        delegate.coordinator = coord
    }

    var body: some Scene {
        MenuBarExtra("Agent HUD", systemImage: coordinator.store.statusIconName) {
            HUDView(store: coordinator.store) { id, decision in
                coordinator.resolvePermission(id: id, decision: decision)
            }
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var coordinator: AgentHUDCoordinator?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        do {
            let dir = try AppSupport.prepareDirectory(in: base)
            Logger.state.notice("application support ready at \(dir.path, privacy: .public)")
        } catch {
            Logger.state.error("could not prepare application support directory: \(error, privacy: .public)")
        }
        do {
            try coordinator?.start()
        } catch {
            Logger.state.error("could not start coordinator: \(error, privacy: .public)")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Logger.state.notice("application terminating")
        coordinator?.stop()
    }
}