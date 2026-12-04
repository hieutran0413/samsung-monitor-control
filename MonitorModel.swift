import Foundation
import Combine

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

enum SavedSharpness {
    static func configuredHost() -> String? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".samsung_monitor_control.json")
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let host = config["host"] as? String, !host.isEmpty else { return nil }
        return host
    }

    static func target(for host: String) -> Int? {
        let value = UserDefaults.standard.object(forKey: "samsungSharpness.\(host)") as? Int
        return value.flatMap { (0...20).contains($0) ? $0 : nil }
    }

    static func save(_ value: Int, for host: String) {
        UserDefaults.standard.set(value, forKey: "samsungSharpness.\(host)")
        UserDefaults.standard.synchronize()
    }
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
    private var writingSharpness = false
    private var pendingSharpness: Int?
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
        let defaults = UserDefaults.standard
        if !BetterDisplayIntegration.isRunning,
           let cached = defaults.dictionary(forKey: "samsungStatusSnapshot"),
           let host = cached["host"] as? String, host == monitorIP,
           let stamp = cached["time"] as? Date, abs(stamp.timeIntervalSinceNow) < 30,
           let success = cached["success"] as? Bool, let output = cached["output"] as? String {
            applyStatus(success: success, output: output)
        } else if !monitorIP.isEmpty {
            fetchAllStates()
        }
    }

    func loadConfiguredIP() {
        monitorIP = SavedSharpness.configuredHost() ?? ""
    }

    func runScriptAsync(args: [String], completion: @escaping (Bool, String) -> Void) {
        if args.first != "status" {
            UserDefaults.standard.removeObject(forKey: "samsungStatusSnapshot")
        }
        Self.runScript(args: args, completion: completion)
    }

    static func runScript(args: [String], completion: @escaping (Bool, String) -> Void) {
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
            UserDefaults.standard.set(["host": self.monitorIP, "time": Date(), "success": success, "output": output],
                                      forKey: "samsungStatusSnapshot")
            self.applyStatus(success: success, output: output)
        }
    }

    private func applyStatus(success: Bool, output: String) {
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

    func setBrightness(to val: Double) {
        guard !BetterDisplayIntegration.yieldsControl else { return }
        brightness = val
        debounceBacklight?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard !BetterDisplayIntegration.yieldsControl else { return }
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
        guard !isRefreshingSharpness, !monitorIP.isEmpty else { return }
        let target = Int(val.rounded())
        sharpness = Double(target)
        pendingSharpness = target
        isSharpnessSetting = true
        debounceSharpness?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.writePendingSharpness() }
        debounceSharpness = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    private func writePendingSharpness() {
        guard !writingSharpness, let target = pendingSharpness else { return }
        let host = monitorIP
        pendingSharpness = nil
        writingSharpness = true
        runScriptAsync(args: ["restore-sharpness", String(target), host, "--force"]) { [weak self] success, out in
            guard let self else { return }
            self.writingSharpness = false
            if success {
                SavedSharpness.save(target, for: host)
            } else {
                self.statusMessage = out
            }
            self.isSharpnessSetting = self.pendingSharpness != nil
            self.writePendingSharpness()
        }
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
        guard !BetterDisplayIntegration.yieldsControl else { return }
        volume = val
        debounceVolume?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard !BetterDisplayIntegration.yieldsControl else { return }
            self?.runScriptAsync(args: ["volume", "\(Int(val))"]) { success, out in
                if !success { self?.statusMessage = out }
            }
        }
        debounceVolume = item
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    func toggleMute() {
        guard !BetterDisplayIntegration.yieldsControl else { return }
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
