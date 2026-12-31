import AppKit
import HIDBugCore
import HIDBugUI
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settings: SettingsStore!
    private var secrets: KeychainStore!
    private var viewModel: HUDViewModel!
    private var panel: HUDPanel!

    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        installStandardEditMenu()

        let settings = SettingsStore()
        let secrets = KeychainStore()
        let viewModel = HUDViewModel(settings: settings, secrets: secrets)
        let panel = HUDPanel(initialOrigin: settings.savedHUDOrigin)

        self.settings = settings
        self.secrets = secrets
        self.viewModel = viewModel
        self.panel = panel

        panel.applyStealth(settings.hideFromScreenSharing)
        panel.applyAppearance(settings.appearanceMode)

        let hostingView = NSHostingView(rootView: HUDRootView(viewModel: viewModel))
        hostingView.translatesAutoresizingMaskIntoConstraints = true
        hostingView.autoresizingMask = [.width, .height]
        hostingView.frame = NSRect(origin: .zero, size: panel.frame.size)
        panel.contentView = hostingView

        panel.onCompactClick = { [weak viewModel] in
            viewModel?.toggleExpand()
        }
        panel.onOriginPersisted = { [weak settings] origin in
            settings?.savedHUDOrigin = origin
        }
        panel.onEscapePressed = { [weak viewModel] in
            viewModel?.collapse()
        }

        viewModel.onRequestWindowModeChange = { [weak self] mode in
            self?.handleModeChange(mode)
        }
        viewModel.onRequestResetPosition = { [weak self] in
            self?.panel.resetToDefaultPosition()
        }
        viewModel.onRequestQuit = {
            NSApp.terminate(nil)
        }
        viewModel.onSharingTypeChanged = { [weak self] hide in
            self?.panel.applyStealth(hide)
            self?.viewModel.applyStealthToAuxiliaryWindows(hide)
        }
        viewModel.onAppearanceChanged = { [weak self] appearance in
            self?.panel.applyAppearance(appearance)
        }

        registerSystemObservers()
        panel.clampToVisibleScreen()
        panel.orderFrontRegardless()
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopEventMonitors()
        for token in observers {
            NotificationCenter.default.removeObserver(token)
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        observers.removeAll()
    }

    private func handleModeChange(_ mode: HUDMode) {
        panel.transition(to: mode, animated: true)
        if mode == .compact {
            stopEventMonitors()
        } else {
            startEventMonitors()
        }
    }

    private func startEventMonitors() {
        if globalClickMonitor == nil {
            globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleGlobalMouseDown()
                }
            }
        }

        if localKeyMonitor == nil {
            localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                if event.keyCode == 53,
                   let self,
                   NSApp.keyWindow === self.panel,
                   self.viewModel.mode != .compact {
                    self.viewModel.collapse()
                    return nil
                }
                return event
            }
        }
    }

    private func stopEventMonitors() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    private func handleGlobalMouseDown() {
        guard viewModel.mode != .compact else { return }
        let clickPoint = NSEvent.mouseLocation

        // Ignore clicks inside any visible window owned by HID Bug (panel, ColorPicker, menus, popovers)
        for window in NSApp.windows where window.isVisible {
            if window.frame.contains(clickPoint) {
                return
            }
        }
        if NSColorPanel.shared.isVisible && NSColorPanel.shared.frame.contains(clickPoint) {
            return
        }

        viewModel.collapse()
    }

    private func registerSystemObservers() {
        let nc = NotificationCenter.default

        observers.append(nc.addObserver(
            forName: .NSSystemTimeZoneDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                NSTimeZone.resetSystemTimeZone()
                self?.viewModel.handleTimeZoneDidChange()
            }
        })

        observers.append(nc.addObserver(
            forName: .NSCalendarDayChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.viewModel.handleSystemWake()
            }
        })

        observers.append(nc.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.panel.clampToVisibleScreen()
            }
        })

        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.viewModel.handleSystemWake()
            }
        })
    }

    /// Installs a minimal Edit/App menu so Cmd+C / Cmd+V / Cmd+A work inside Settings text fields in an LSUIElement app.
    private func installStandardEditMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit HID Bug", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }
}
