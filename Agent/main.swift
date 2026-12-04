import AppKit
import ServiceManagement

final class MonitorAgent: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var ui: Process?
    private var controller: DisplayBrightnessController?
    private var monitor: MonitorModel?
    private var samsungDisplays = Set<CGDirectDisplayID>()
    private var restoreTimer: Timer?
    private var restoreAttempts = 0
    private var restoreInProgress = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        if SMAppService.mainApp.status == .notRegistered || SMAppService.mainApp.status == .notFound {
            do { try SMAppService.mainApp.register() }
            catch { NSLog("Login item registration failed: %@", error.localizedDescription) }
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "display", accessibilityDescription: "Samsung Monitor Control")
        item.button?.target = self
        item.button?.action = #selector(openControls)
        statusItem = item
        resumeBackgroundControls()
        samsungDisplays = onlineSamsungDisplays()
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(requestSharpnessRestore),
                                                          name: NSWorkspace.didWakeNotification, object: nil)

        if CommandLine.arguments.contains("--qc") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.openControls() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openControls()
        return false
    }

    private func resumeBackgroundControls() {
        let defaults = UserDefaults.standard
        defaults.synchronize()
        let wantsKeys = defaults.bool(forKey: "brightnessKeysEnabled")
        let hasRecovery = !(defaults.dictionary(forKey: "disconnectedDisplays") ?? [:]).isEmpty
        guard wantsKeys || hasRecovery else { return }
        let controller = DisplayBrightnessController()
        self.controller = controller
        guard wantsKeys else { return }
        let monitor = MonitorModel()
        self.monitor = monitor
        controller.samsungAvailable = { monitor.isReadyForControls }
        controller.refreshSamsungAfterBetterDisplay = { monitor.fetchAllStates() }
        controller.samsungAction = monitor.setBrightness
        controller.samsungValue = { monitor.brightness }
        controller.samsungVolumeAction = monitor.setVolume
        controller.samsungVolume = { monitor.volume }
        controller.samsungMute = monitor.toggleMute
        controller.startListeningForKeys()
        if CommandLine.arguments.contains("--qc-keys") {
            print("QC_AGENT_KEYS requested=\(controller.keysRequested) active=\(controller.keysEnabled) accessibility=\(AXIsProcessTrusted())")
            fflush(stdout)
        }
    }

    private func onlineSamsungDisplays() -> Set<CGDirectDisplayID> {
        var displays = [CGDirectDisplayID](repeating: 0, count: 64)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success else { return [] }
        return Set(displays.prefix(Int(count)).filter {
            CGDisplayVendorNumber($0) == 19501 && CGDisplayModelNumber($0) == 29589
        })
    }

    @objc private func displaysChanged() {
        let current = onlineSamsungDisplays()
        let reconnected = !current.subtracting(samsungDisplays).isEmpty
        samsungDisplays = current
        if reconnected { requestSharpnessRestore() }
    }

    @objc private func requestSharpnessRestore() {
        UserDefaults.standard.removeObject(forKey: "samsungStatusSnapshot")
        UserDefaults.standard.removeObject(forKey: "ddcStatusSnapshot")
        restoreAttempts = 3
        scheduleSharpnessRestore(after: 2)
        monitor?.fetchAllStates()
    }

    private func scheduleSharpnessRestore(after delay: TimeInterval) {
        restoreTimer?.invalidate()
        guard ui == nil, !restoreInProgress, restoreAttempts > 0 else { return }
        restoreTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.restoreSharpness()
        }
    }

    private func restoreSharpness() {
        guard ui == nil, restoreAttempts > 0 else { return }
        guard let host = SavedSharpness.configuredHost(), let target = SavedSharpness.target(for: host) else {
            restoreAttempts = 0
            return
        }
        restoreAttempts -= 1
        restoreInProgress = true
        MonitorModel.runScript(args: ["restore-sharpness", String(target), host]) { [weak self] success, _ in
            guard let self else { return }
            self.restoreInProgress = false
            if success {
                self.restoreAttempts = 0
                self.monitor?.fetchAllStates()
            } else {
                self.scheduleSharpnessRestore(after: 5)
            }
        }
    }

    @objc private func openControls() {
        if let ui {
            NSRunningApplication(processIdentifier: ui.processIdentifier)?.activate()
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("SamsungMonitorReopen"), object: String(ui.processIdentifier),
                userInfo: nil, deliverImmediately: true
            )
            return
        }

        guard let directory = Bundle.main.executableURL?.deletingLastPathComponent() else { return }
        let process = Process()
        process.executableURL = directory.appendingPathComponent("SamsungMonitorUI")
        if let button = statusItem?.button, let window = button.window {
            let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
            process.arguments = ["--quick", String(Double(anchor.midX)), String(Double(anchor.minY))]
        } else {
            process.arguments = ["--settings"]
        }
        process.arguments?.append(contentsOf: ["--agent-pid", String(getpid())])
        if CommandLine.arguments.contains("--qc-close") {
            process.arguments?.append("--qc-close")
        }

        controller?.stopListeningForKeys()
        controller = nil
        monitor = nil
        process.terminationHandler = { [weak self] process in
            DispatchQueue.main.async {
                guard let self, self.ui === process else { return }
                self.ui = nil
                if process.terminationStatus == 42 {
                    NSApp.terminate(nil)
                } else {
                    self.resumeBackgroundControls()
                    self.scheduleSharpnessRestore(after: 1)
                }
            }
        }
        do {
            try process.run()
            ui = process
        } catch {
            NSLog("Could not open Samsung Monitor Control UI: %@", error.localizedDescription)
            resumeBackgroundControls()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let ui, ui.isRunning { ui.terminate() }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let agent = MonitorAgent()
app.delegate = agent
app.run()
