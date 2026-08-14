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
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {}
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var coordinator: AgentHUDCoordinator?

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var floatPanel: NSPanel?
    private var floatOnTop = false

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
        setupStatusItem()
        observeStore()
    }

    func applicationWillTerminate(_ notification: Notification) {
        Logger.state.notice("application terminating")
        coordinator?.stop()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item

        if let button = item.button {
            button.image = NSImage(systemSymbolName: "shield", accessibilityDescription: "Agent HUD")
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        let popover = NSPopover()
        popover.behavior = .transient
        let hosting = NSHostingController(
            rootView: HUDView(
                store: self.coordinator!.store,
                isFloating: false,
                onResolve: { id, decision in
                    self.coordinator?.resolvePermission(id: id, decision: decision)
                },
                onResolveQuestion: { id, decision, answers in
                    self.coordinator?.resolveQuestion(id: id, decision: decision, answers: answers)
                },
                onActivateSession: { [weak self] id in
                    self?.coordinator?.activateSession(id: id)
                },
                onToggleFloat: { [weak self] in
                    self?.toggleFloatOnTop(nil)
                },
                onHeightChange: { [weak self] height in
                    self?.setHUDHeight(height)
                }
            )
        )
        popover.contentViewController = hosting
        popover.contentSize = HUDView.clampedSize(idealHeight: HUDView.minHeight)
        self.popover = popover

        coordinator?.onOpenHUD = { [weak self] in
            self?.showHUD()
        }
    }

    private func showHUD() {
        guard let button = statusItem?.button else { return }
        if floatOnTop {
            showFloatPanel()
            return
        }
        if let popover, !popover.isShown {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        guard let button = statusItem?.button else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            showContextMenu(button)
            return
        }
        if floatOnTop {
            floatPanel?.orderOut(nil)
            floatOnTop = false
            return
        }
        if let popover, popover.isShown {
            popover.performClose(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popover?.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    private func showFloatPanel() {
        if floatPanel == nil {
            floatPanel = makeFloatPanel()
        }
        guard let panel = floatPanel, let button = statusItem?.button else { return }
        let screenRect = button.window?.convertToScreen(button.bounds) ?? NSRect(x: 0, y: 0, width: 0, height: 0)
        panel.setFrameOrigin(NSPoint(
            x: screenRect.maxX - panel.frame.width,
            y: screenRect.minY - panel.frame.height - 8
        ))
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func closeFloatPanel() {
        floatPanel?.orderOut(nil)
        floatOnTop = false
    }

    private func makeFloatPanel() -> NSPanel {
        let hosting = NSHostingController(
            rootView: HUDView(
                store: self.coordinator!.store,
                isFloating: true,
                onResolve: { id, decision in
                    self.coordinator?.resolvePermission(id: id, decision: decision)
                },
                onResolveQuestion: { id, decision, answers in
                    self.coordinator?.resolveQuestion(id: id, decision: decision, answers: answers)
                },
                onActivateSession: { [weak self] id in
                    self?.coordinator?.activateSession(id: id)
                },
                onToggleFloat: { [weak self] in
                    self?.toggleFloatOnTop(nil)
                },
                onCloseFloat: { [weak self] in
                    self?.closeFloatPanel()
                },
                onHeightChange: { [weak self] height in
                    self?.setHUDHeight(height, isFloating: true)
                }
            )
        )
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.titled, .utilityWindow, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.contentViewController = hosting
        panel.minSize = NSSize(width: HUDView.floatMinWidth, height: HUDView.floatMinHeight)
        panel.maxSize = NSSize(width: HUDView.floatMaxWidth, height: HUDView.floatMaxHeight)
        panel.setContentSize(HUDView.clampedSize(idealHeight: HUDView.floatMinHeight, isFloating: true))
        return panel
    }

    private func showContextMenu(_ button: NSButton) {
        let menu = NSMenu()
        let floatItem = NSMenuItem(
            title: "Float Window on Top",
            action: #selector(toggleFloatOnTop(_:)),
            keyEquivalent: ""
        )
        floatItem.target = self
        floatItem.state = floatOnTop ? .on : .off
        menu.addItem(floatItem)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit", action: #selector(quitApp(_:)), keyEquivalent: "")
        quitItem.target = self
        menu.addItem(quitItem)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
    }

    @objc private func toggleFloatOnTop(_ sender: Any?) {
        floatOnTop.toggle()
        if floatOnTop {
            popover?.performClose(nil)
            showFloatPanel()
        } else {
            floatPanel?.orderOut(nil)
        }
    }

    @objc private func quitApp(_ sender: Any?) {
        NSApp.terminate(nil)
    }

    private func observeStore() {
        guard let store = coordinator?.store else { return }
        withObservationTracking {
            _ = store.statusIconName
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.updateStatusImage()
                self?.observeStore()
            }
        }
        updateStatusImage()
    }

    private func setHUDHeight(_ height: CGFloat, isFloating: Bool = false) {
        if isFloating {
            floatPanel?.setContentSize(NSSize(width: HUDView.floatWidth, height: height))
            floatPanel?.layoutIfNeeded()
        } else {
            popover?.contentSize = NSSize(width: HUDView.hudWidth, height: height)
        }
    }

    private func updateStatusImage() {
        guard let name = coordinator?.store.statusIconName else { return }
        statusItem?.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "Agent HUD")
    }
}
