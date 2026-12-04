import Cocoa
import SwiftUI

// Global shared model instance
let sharedModel = MonitorModel()
let sharedBrightness = DisplayBrightnessController(recoversDisplays: false)

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    private var popover: NSPopover?
    private var anchorWindow: NSPanel?
    private var scanExitDeadline: Date?
    private let navigation = MonitorNavigation()
    private var settingsWindow: NSWindow?
    private var localKeyMonitor: Any?
    private var agentExitMonitor: DispatchSourceProcess?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let index = CommandLine.arguments.firstIndex(of: "--agent-pid"),
           let value = CommandLine.arguments.dropFirst(index + 1).first,
           let parent = Int32(value), parent > 1 {
            guard parent == getppid() else { NSApp.terminate(nil); return }
            let monitor = DispatchSource.makeProcessSource(identifier: parent, eventMask: .exit, queue: .main)
            monitor.setEventHandler { NSApp.terminate(nil) }
            agentExitMonitor = monitor
            monitor.resume()
            guard parent == getppid() else { NSApp.terminate(nil); return }
        }

        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(reopenQuickControls), name: Notification.Name("SamsungMonitorReopen"),
            object: String(ProcessInfo.processInfo.processIdentifier)
        )
        sharedBrightness.refreshSamsungAfterBetterDisplay = { sharedModel.fetchAllStates() }
        sharedBrightness.samsungAction = { sharedModel.setBrightness(to: $0) }
        sharedBrightness.samsungValue = { sharedModel.brightness }
        sharedBrightness.samsungAvailable = { sharedModel.isReadyForControls }
        sharedBrightness.samsungVolume = { sharedModel.volume }
        sharedBrightness.samsungVolumeAction = { sharedModel.setVolume(to: $0) }
        sharedBrightness.samsungMute = { sharedModel.toggleMute() }
        sharedBrightness.startListeningForKeys()
        // Local monitor for Mac keyboard when app/popover is active
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.popover?.contentViewController?.view.window?.isKeyWindow == true else { return event }
            if event.keyCode == 53 && !(sharedModel.remoteTabActive && sharedModel.remoteKeyboardEnabled && sharedModel.isReadyForControls) {
                if self.navigation.quickPage == .overview { self.popover?.performClose(nil) }
                else { self.navigation.quickPage = .overview }
                return nil
            }
            guard sharedModel.remoteTabActive, sharedModel.remoteKeyboardEnabled, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return event }

            // Leave text input with the focused editor.
            if let responder = NSApp.keyWindow?.firstResponder,
               responder is NSTextView || responder is NSTextField {
                return event
            }

            if self.dispatchKey(event.keyCode) {
                return nil // Event handled and consumed
            }
            return event
        }

        if CommandLine.arguments.contains("--settings") {
            showSettings(nil)
        } else {
            showQuickControls()
        }
    }

    func dispatchKey(_ keyCode: UInt16) -> Bool {
        guard sharedModel.remoteTabActive, sharedModel.remoteKeyboardEnabled, sharedModel.isReadyForControls else { return false }
        switch keyCode {
        case 126: // Up Arrow
            sharedModel.sendKey("cursorUp")
            sharedModel.flashKey("cursorUp", label: "↑")
            return true
        case 125: // Down Arrow
            sharedModel.sendKey("cursorDn")
            sharedModel.flashKey("cursorDn", label: "↓")
            return true
        case 123: // Left Arrow
            sharedModel.sendKey("cursorLeft")
            sharedModel.flashKey("cursorLeft", label: "←")
            return true
        case 124: // Right Arrow
            sharedModel.sendKey("cursorRight")
            sharedModel.flashKey("cursorRight", label: "→")
            return true
        case 36, 76: // Enter / Return
            sharedModel.sendKey("enter")
            sharedModel.flashKey("enter", label: "OK (Enter)")
            return true
        case 53: // Escape
            sharedModel.sendKey("return")
            sharedModel.flashKey("return", label: "Back (Esc)")
            return true
        case 46: // 'M' or 'm' -> Menu
            sharedModel.sendKey("menu")
            sharedModel.flashKey("menu", label: "Menu (M)")
            return true
        case 4: // 'H' or 'h' -> Home
            sharedModel.sendKey("firstScreen")
            sharedModel.flashKey("firstScreen", label: "Home (H)")
            return true
        case 18, 83: // 1
            sharedModel.sendKey("number1")
            sharedModel.flashKey("number1", label: "1")
            return true
        case 19, 84: // 2
            sharedModel.sendKey("number2")
            sharedModel.flashKey("number2", label: "2")
            return true
        case 20, 85: // 3
            sharedModel.sendKey("number3")
            sharedModel.flashKey("number3", label: "3")
            return true
        case 21, 86: // 4
            sharedModel.sendKey("number4")
            sharedModel.flashKey("number4", label: "4")
            return true
        case 23, 87: // 5
            sharedModel.sendKey("number5")
            sharedModel.flashKey("number5", label: "5")
            return true
        case 22, 88: // 6
            sharedModel.sendKey("number6")
            sharedModel.flashKey("number6", label: "6")
            return true
        case 26, 89: // 7
            sharedModel.sendKey("number7")
            sharedModel.flashKey("number7", label: "7")
            return true
        case 28, 91: // 8
            sharedModel.sendKey("number8")
            sharedModel.flashKey("number8", label: "8")
            return true
        case 25, 92: // 9
            sharedModel.sendKey("number9")
            sharedModel.flashKey("number9", label: "9")
            return true
        case 29, 82: // 0
            sharedModel.sendKey("number0")
            sharedModel.flashKey("number0", label: "0")
            return true
        default:
            return false
        }
    }

    @objc private func reopenQuickControls() {
        if let settingsWindow {
            settingsWindow.makeKeyAndOrderFront(nil)
        } else if popover == nil {
            scanExitDeadline = nil
            showQuickControls()
        }
    }

    private func showQuickControls() {
        let arguments = CommandLine.arguments
        guard arguments.count >= 4,
              let rawX = Double(arguments[2]), let rawY = Double(arguments[3]), rawX.isFinite, rawY.isFinite else {
            showSettings(nil)
            return
        }
        let x = CGFloat(rawX)
        let y = CGFloat(rawY)
        let anchor = NSPanel(contentRect: NSRect(x: x - 1, y: y, width: 2, height: 1),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        anchor.isOpaque = false
        anchor.backgroundColor = .clear
        anchor.hasShadow = false
        anchor.ignoresMouseEvents = true
        anchor.level = .statusBar
        anchor.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let position = NSView(frame: NSRect(x: 0, y: 0, width: 2, height: 1))
        anchor.contentView = position
        anchor.orderFrontRegardless()
        anchorWindow = anchor
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.delegate = self
        let host = NSHostingController(rootView: MonitorPopoverView(
            model: sharedModel, controller: sharedBrightness, navigation: navigation,
            openSettings: { [weak self] route in self?.showSettings(route) },
            contentHeightChanged: { [weak popover] height in
                DispatchQueue.main.async {
                    guard let popover, popover.isShown, abs(popover.contentSize.height - height) > 0.5 else { return }
                    popover.contentSize = NSSize(width: 382, height: height)
                }
            }
        ))
        popover.contentViewController = host
        popover.contentSize = host.view.fittingSize
        self.popover = popover
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: position.bounds, of: position, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        if arguments.contains("--qc-close") {
            print("QC_POPOVER shown=\(popover.isShown) animates=\(popover.animates) samsungLoading=\(sharedModel.isLoading) ddcScanning=\(sharedBrightness.scanning)")
            print("QC_UI bundle=\(Bundle.main.bundleIdentifier ?? "none") resources=\(Bundle.main.url(forResource: "samsung_ipc", withExtension: "py") != nil)")
            fflush(stdout)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak popover] in popover?.performClose(nil) }
        }
    }

    private func showSettings(_ route: MonitorSettingsRoute?) {
        if let route { navigation.settingsRoute = route }
        if settingsWindow == nil {
            let content = MonitorSettingsHost(model: sharedModel, controller: sharedBrightness, navigation: navigation)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 800, height: 590),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered, defer: false
            )
            window.contentViewController = NSHostingController(rootView: content)
            window.delegate = self
            window.title = "Samsung Monitor Control"
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 700, height: 460)
            window.center()
            window.setFrameAutosaveName("MonitorSettings")
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        popover?.performClose(nil)
    }
    func popoverDidClose(_ notification: Notification) {
        popover = nil
        anchorWindow?.orderOut(nil)
        anchorWindow = nil
        sharedModel.remoteTabActive = false
        scheduleExitIfHidden()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        settingsWindow = nil
        scheduleExitIfHidden()
    }

    private func scheduleExitIfHidden() {
        if popover == nil && settingsWindow == nil {
            scanExitDeadline = Date().addingTimeInterval(8)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.finishWhenIdle() }
        }
    }

    private func finishWhenIdle() {
        guard popover == nil, settingsWindow == nil else { return }
        let finishingScan = (sharedModel.isLoading || sharedBrightness.scanning)
            && (scanExitDeadline ?? .distantPast) > Date()
        if finishingScan || sharedModel.isSharpnessSetting || sharedModel.isRefreshingSharpness || sharedModel.isPairing {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.finishWhenIdle() }
        } else {
            NSApp.terminate(nil)
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
