import Cocoa
import SwiftUI
import ServiceManagement

func getScriptPath() -> String {
    if let bundlePath = Bundle.main.path(forResource: "samsung_ipc", ofType: "py") {
        return bundlePath
    }
    let resPath = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/samsung_ipc.py").path
    if FileManager.default.fileExists(atPath: resPath) {
        return resPath
    }
    let repoPath = "/Volumes/My Data/Development/samsung-monitor-control/samsung_ipc.py"
    if FileManager.default.fileExists(atPath: repoPath) {
        return repoPath
    }
    let fallbackPath = "/Volumes/My Data/Development/super-display/samsung_ipc.py"
    if FileManager.default.fileExists(atPath: fallbackPath) {
        return fallbackPath
    }
    return repoPath
}

struct USBPeripheral: Identifiable {
    let id = UUID()
    let name: String
    let vendor: String
}

class MonitorModel: ObservableObject {
    @Published var brightness: Double = 50.0
    @Published var contrast: Double = 50.0
    @Published var sharpness: Double = 10.0
    @Published var color: Double = 27.0
    @Published var tint: Double = 0.0
    @Published var blackLevel: Double = 0.0
    @Published var gameMode: String = "On"
    @Published var pictureMode: String = "Unknown"
    @Published var isPictureModeBusy = false
    @Published var soundMode: String = "Standard"
    @Published var volume: Double = 50.0
    @Published var isMuted: Bool = false
    @Published var speakerSelect: String = "Internal"
    @Published var inputSource: String = "USB-C"
    @Published var peripherals: [USBPeripheral] = []

    @Published var isConnected = false
    @Published var isPowerBusy = false
    @Published var isMuteBusy = false
    @Published var isRefreshingSharpness = false
    @Published var isSharpnessSetting = false
    private var sharpnessWritesInFlight = 0
    private var sharpnessWritePending = false
    @Published var remoteKeyboardEnabled = UserDefaults.standard.bool(forKey: "remoteKeyboardEnabled") {
        didSet { UserDefaults.standard.set(remoteKeyboardEnabled, forKey: "remoteKeyboardEnabled") }
    }
    @Published var remoteTabActive = false
    @Published var isLoading: Bool = false
    @Published var isPairing: Bool = false
    @Published var statusMessage: String = ""
    @Published var monitorIP: String = ""

    // Keyboard & Remote D-Pad feedback
    @Published var activeKey: String = ""
    @Published var activeKeyBadge: String = ""
    private var resetKeyWorkItem: DispatchWorkItem?

    private var debounceBacklight: DispatchWorkItem?
    private var debounceContrast: DispatchWorkItem?
    private var debounceSharpness: DispatchWorkItem?
    private var debounceColor: DispatchWorkItem?
    private var debounceTint: DispatchWorkItem?
    private var debounceBlackLevel: DispatchWorkItem?
    private var debounceVolume: DispatchWorkItem?

    var isReadyForControls: Bool {
        isConnected && !isLoading && !isPairing && !isPowerBusy && !isRefreshingSharpness
    }

    init() {
        loadConfiguredIP()
        fetchAllStates()
    }

    func loadConfiguredIP() {
        let configPath = ("~/.samsung_monitor_control.json" as NSString).expandingTildeInPath
        if let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let host = json["host"] as? String, !host.isEmpty {
            self.monitorIP = host
        }
    }

    func runScriptAsync(args: [String], completion: @escaping (Bool, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let script = getScriptPath()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = [script] + args
            process.environment = ProcessInfo.processInfo.environment

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            do {
                try process.run()
                process.waitUntilExit()

                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()

                let outStr = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                DispatchQueue.main.async {
                    completion(process.terminationStatus == 0, process.terminationStatus == 0 ? outStr : errStr)
                }
            } catch {
                DispatchQueue.main.async {
                    completion(false, error.localizedDescription)
                }
            }
        }
    }

    func fetchAllStates() {
        guard !isLoading, !isPairing, !isPowerBusy, !isRefreshingSharpness else { return }
        isLoading = true
        runScriptAsync(args: ["status"]) { [weak self] success, output in
            guard let self = self else { return }
            self.isLoading = false
            if success, let data = output.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let b = json["backlight"] as? Double { self.brightness = b }
                else if let b = json["backlight"] as? Int { self.brightness = Double(b) }

                if let c = json["contrast"] as? Double { self.contrast = c }
                else if let c = json["contrast"] as? Int { self.contrast = Double(c) }

                if let s = json["sharpness"] as? Double { self.sharpness = s }
                else if let s = json["sharpness"] as? Int { self.sharpness = Double(s) }

                if let col = json["color"] as? Double { self.color = col }
                else if let col = json["color"] as? Int { self.color = Double(col) }

                if let t = json["tint"] as? Double { self.tint = t }
                else if let t = json["tint"] as? Int { self.tint = Double(t) }

                if let bl = json["blackLevel"] as? Double { self.blackLevel = bl }
                else if let bl = json["blackLevel"] as? Int { self.blackLevel = Double(bl) }

                if let g = json["gameMode"] as? String { self.gameMode = g }
                if let pm = json["pictureMode"] as? String { self.pictureMode = pm }
                if let sm = json["soundMode"] as? String { self.soundMode = sm }
                if let spk = json["speakerSelect"] as? String { self.speakerSelect = spk }

                if let v = json["volume"] as? Double { self.volume = v }
                else if let v = json["volume"] as? Int { self.volume = Double(v) }

                if let m = json["mute"] as? String { self.isMuted = (m == "muteOn") }
                if let inp = json["inputSource"] as? String { self.inputSource = inp }

                if let periphs = json["peripherals"] as? [[String: Any]] {
                    self.peripherals = periphs.compactMap { dict in
                        guard let name = dict["name"] as? String else { return nil }
                        let vendor = dict["vendor"] as? String ?? ""
                        if name == "Root" || (name.contains("Hub") && vendor.isEmpty) {
                            return nil
                        }
                        return USBPeripheral(name: name, vendor: vendor)
                    }
                }

                self.isConnected = true
                self.statusMessage = ""
            } else {
                self.isConnected = false
                self.statusMessage = output.isEmpty ? "Không đọc được trạng thái" : output
            }
        }
    }

    func setBrightness(to val: Double) {
        brightness = val
        debounceBacklight?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.runScriptAsync(args: ["set", "\(Int(val))"]) { success, out in
                if !success { self?.statusMessage = out }
            }
        }
        debounceBacklight = item
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    func setColor(to val: Double) {
        color = val
        debounceColor?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.runScriptAsync(args: ["color", "\(Int(val))"]) { success, out in
                if !success { self?.statusMessage = out }
            }
        }
        debounceColor = item
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    func setContrast(to val: Double) {
        contrast = val
        debounceContrast?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.runScriptAsync(args: ["contrast", "\(Int(val))"]) { success, out in
                if !success { self?.statusMessage = out }
            }
        }
        debounceContrast = item
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    func setSharpness(to val: Double) {
        guard !isRefreshingSharpness else { return }
        sharpness = val
        debounceSharpness?.cancel()
        sharpnessWritePending = true
        isSharpnessSetting = true
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.sharpnessWritePending = false
            self.sharpnessWritesInFlight += 1
            self.runScriptAsync(args: ["sharpness", "\(Int(val))"]) { [weak self] success, out in
                guard let self = self else { return }
                self.sharpnessWritesInFlight -= 1
                self.isSharpnessSetting = self.sharpnessWritePending || self.sharpnessWritesInFlight > 0
                if !success { self.statusMessage = out }
            }
        }
        debounceSharpness = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    func refreshSharpness() {
        guard isConnected, !isRefreshingSharpness, !isSharpnessSetting,
              !isLoading, !isPairing, !isPowerBusy, !isPictureModeBusy else { return }
        let target = Int(sharpness)
        isRefreshingSharpness = true
        statusMessage = "Đang khôi phục độ nét về \(target)…"
        runScriptAsync(args: ["refresh-sharpness", "\(target)"]) { [weak self] success, out in
            guard let self = self else { return }
            self.isRefreshingSharpness = false
            self.statusMessage = success ? "Đã khôi phục độ nét về \(target)." : out
        }
    }

    func setTint(to val: Double) {
        tint = val
        debounceTint?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.runScriptAsync(args: ["tint", "\(Int(val))"]) { success, out in
                if !success { self?.statusMessage = out }
            }
        }
        debounceTint = item
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    func setBlackLevel(to val: Double) {
        blackLevel = val
        debounceBlackLevel?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.runScriptAsync(args: ["black-level", "\(Int(val))"]) { success, out in
                if !success { self?.statusMessage = out }
            }
        }
        debounceBlackLevel = item
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    func setGameMode(to val: String) {
        let previous = gameMode
        gameMode = val
        runScriptAsync(args: ["game-mode", val]) { [weak self] success, out in
            if success {
                self?.gameMode = out
                self?.statusMessage = ""
            } else {
                self?.gameMode = previous
                self?.statusMessage = out
            }
        }
    }

    func setPictureMode(to val: String) {
        guard !isPictureModeBusy, !isRefreshingSharpness else { return }
        isPictureModeBusy = true
        runScriptAsync(args: ["picture-mode", val.lowercased()]) { [weak self] success, out in
            guard let self = self else { return }
            self.isPictureModeBusy = false
            if success {
                // CLI returns the verified raw mode; update only after readback.
                self.pictureMode = out
                self.statusMessage = ""
                self.fetchAllStates()
            } else {
                self.statusMessage = out
            }
        }
    }

    func setSoundMode(to val: String) {
        let previous = soundMode
        soundMode = val
        runScriptAsync(args: ["sound-mode", val]) { [weak self] success, out in
            if success {
                self?.soundMode = out
                self?.statusMessage = ""
            } else {
                self?.soundMode = previous
                self?.statusMessage = out
            }
        }
    }

    func setSpeakerSelect(to val: String) {
        let previous = speakerSelect
        speakerSelect = val
        runScriptAsync(args: ["speaker", val]) { [weak self] success, out in
            if success {
                self?.speakerSelect = out
                self?.statusMessage = ""
            } else {
                self?.speakerSelect = previous
                self?.statusMessage = out
            }
        }
    }

    func setInputSource(to val: String) {
        let previous = inputSource
        inputSource = val
        runScriptAsync(args: ["input", val]) { [weak self] success, out in
            if success {
                self?.inputSource = out
                self?.statusMessage = ""
            } else {
                self?.inputSource = previous
                self?.statusMessage = out
            }
        }
    }

    func setVolume(to val: Double) {
        volume = val
        debounceVolume?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.runScriptAsync(args: ["volume", "\(Int(val))"]) { success, out in
                if !success { self?.statusMessage = out }
            }
        }
        debounceVolume = item
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    func toggleMute() {
        guard !isMuteBusy else { return }
        isMuteBusy = true
        let target = isMuted ? "off" : "on"
        isMuted.toggle()
        runScriptAsync(args: ["mute", target]) { [weak self] success, out in
            self?.isMuteBusy = false
            if success {
                self?.isMuted = (out == "muteOn")
                self?.statusMessage = ""
            } else {
                self?.isMuted.toggle()
                self?.statusMessage = out
            }
        }
    }

    func sendKey(_ key: String) {
        runScriptAsync(args: ["key", key]) { [weak self] success, out in
            if !success { self?.statusMessage = out }
        }
    }

    func flashKey(_ keyName: String, label: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.activeKey = keyName
            self.activeKeyBadge = label
            self.resetKeyWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.activeKey = ""
                self?.activeKeyBadge = ""
            }
            self.resetKeyWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: item)
        }
    }

    func triggerDevMode() {
        statusMessage = "Đang gửi chuỗi 1-2-3-4-5 kích hoạt Dev Mode..."
        runScriptAsync(args: ["dev-mode"]) { [weak self] success, out in
            self?.statusMessage = out
        }
    }

    func setPower(_ action: String) {
        guard !isPowerBusy, !isRefreshingSharpness else { return }
        isPowerBusy = true
        statusMessage = "Đang gửi lệnh tắt màn hình…"
        runScriptAsync(args: ["power", action]) { [weak self] success, out in
            guard let self = self else { return }
            self.isPowerBusy = false
            self.statusMessage = success ? "Màn hình đã nhận lệnh tắt. Dùng remote để bật lại." : (out.isEmpty ? "Không gửi được lệnh tắt. Kiểm tra kết nối rồi thử lại." : out)
            if success { self.isConnected = false }
        }
    }

    func pairMonitor(targetHost: String? = nil) {
        guard !isPairing, !isRefreshingSharpness else { return }
        isPairing = true
        statusMessage = "Bấm [Cho phép / Allow] trên màn hình S9..."
        var args = ["pair"]
        if let host = targetHost, !host.isEmpty {
            args.append(host)
        }
        runScriptAsync(args: args) { [weak self] success, out in
            guard let self = self else { return }
            self.isPairing = false
            if success {
                self.statusMessage = "Ghép nối thành công!"
                self.loadConfiguredIP()
                self.fetchAllStates()
            } else {
                self.statusMessage = out.isEmpty ? "Ghép nối thất bại" : out
            }
        }
    }
}

// Global shared model instance
let sharedModel = MonitorModel()
let sharedBrightness = DisplayBrightnessController()

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let popover = NSPopover()
    private let navigation = MonitorNavigation()
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var localKeyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if #available(macOS 13.0, *) {
            do {
                if SMAppService.mainApp.status == .notRegistered || SMAppService.mainApp.status == .notFound {
                    try SMAppService.mainApp.register()
                }
                if SMAppService.mainApp.status == .requiresApproval {
                    sharedBrightness.message = "Cho phép Samsung Monitor Control trong Mục đăng nhập để tự khôi phục màn hình sau restart."
                }
            } catch {
                sharedBrightness.message = "Chưa bật được chạy khi đăng nhập: \(error.localizedDescription)"
                NSLog("Login item registration failed: %@", error.localizedDescription)
            }
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "display", accessibilityDescription: "Samsung Monitor Control")
            button.action = #selector(togglePopover)
            button.target = self
        }

        popover.behavior = .transient
        popover.delegate = self
        let quickControls = NSHostingController(rootView: MonitorPopoverView(
            model: sharedModel,
            controller: sharedBrightness,
            navigation: navigation,
            openSettings: { [weak self] route in self?.showSettings(route) }
        ))
        quickControls.sizingOptions = .preferredContentSize
        popover.contentViewController = quickControls
        sharedBrightness.samsungAction = { sharedModel.setBrightness(to: $0) }
        sharedBrightness.samsungValue = { sharedModel.brightness }
        sharedBrightness.samsungAvailable = { sharedModel.isReadyForControls }
        sharedBrightness.samsungVolume = { sharedModel.volume }
        sharedBrightness.samsungVolumeAction = { sharedModel.setVolume(to: $0) }
        sharedBrightness.samsungMute = { sharedModel.toggleMute() }
        if UserDefaults.standard.bool(forKey: "brightnessKeysEnabled") { sharedBrightness.enableKeys(prompt: false) }
        if CommandLine.arguments.contains("--qc-keys") {
            sharedBrightness.enableKeys(prompt: false)
            print("KEYS_TRUSTED=\(AXIsProcessTrusted()) KEYS_ENABLED=\(sharedBrightness.keysEnabled)")
            if #available(macOS 13.0, *) { print("LOGIN_ITEM_STATUS=\(SMAppService.mainApp.status.rawValue)") }
            fflush(stdout)
        }
        if CommandLine.arguments.contains("--qc") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                self.togglePopover()
                if let window = self.popover.contentViewController?.view.window {
                    print("QC_WINDOW_ID=\(window.windowNumber)")
                    fflush(stdout)
                }
            }
        }

        // Local monitor for Mac keyboard when app/popover is active
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.popover.isShown, sharedModel.remoteTabActive, sharedModel.remoteKeyboardEnabled, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return event }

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

    @objc func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        navigation.quickPage = .overview
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        navigation.confirmsPowerOff = false
        sharedModel.remoteTabActive = false
        navigation.quickPage = .overview
    }

    private func showSettings(_ route: MonitorSettingsRoute?) {
        popover.performClose(nil)
        if let route { navigation.settingsRoute = route }
        if settingsWindow == nil {
            let content = MonitorSettingsHost(model: sharedModel, controller: sharedBrightness, navigation: navigation)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 800, height: 590),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered, defer: false
            )
            window.contentViewController = NSHostingController(rootView: content)
            window.title = "Samsung Monitor Control"
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 700, height: 460)
            window.center()
            window.setFrameAutosaveName("MonitorSettings")
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
