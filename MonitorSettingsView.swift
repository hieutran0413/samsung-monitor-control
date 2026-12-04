import AppKit
import ApplicationServices
import SettingsDesignKit
import SwiftUI

enum MonitorSettingsRoute: String, CaseIterable, Identifiable {
    case displays = "Màn hình"
    case audio = "Âm thanh"
    case picture = "Hình ảnh S9"
    case connection = "Kết nối"
    case keyboard = "Phím tắt"

    var id: Self { self }

    var icon: String {
        switch self {
        case .displays: "monitor"
        case .audio: "volume-2"
        case .picture: "image"
        case .connection: "cable"
        case .keyboard: "keyboard"
        }
    }

    var subtitle: String {
        switch self {
        case .displays: "Chỉnh độ sáng phần cứng và quản lý từng màn hình."
        case .audio: "Chỉnh âm lượng riêng và chọn đầu ra cho Samsung."
        case .picture: "Chọn không gian màu và tinh chỉnh hình ảnh trên ViewFinity S9."
        case .connection: "Ghép nối Samsung qua mạng và kiểm tra kết nối DDC."
        case .keyboard: "Dùng phím trên Mac để điều khiển màn hình dưới con trỏ."
        }
    }
}

struct MonitorSettingsView: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject var controller: DisplayBrightnessController
    @Binding var route: MonitorSettingsRoute
    @AppStorage(BetterDisplayIntegration.overrideKey) private var overridesBetterDisplay = false
    @State private var accessibilityTrusted = AXIsProcessTrusted()
    @State private var editIP = ""
    @State private var disconnectTarget: DDCDisplay?

    private let samsungName = "Samsung ViewFinity S9"
    private let showDivider = SettingsCellOptions(showsDivider: true)

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            sidebar
            Rectangle()
                .fill(SettingsPalette.separator)
                .frame(width: 1)
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: SettingsSpacing.section) {
                        paneHeader
                        switch route {
                        case .displays: displaysPage
                        case .audio: audioPage
                        case .picture: picturePage
                        case .connection: connectionPage
                        case .keyboard: keyboardPage
                        }
                    }
                    .frame(maxWidth: 660, alignment: .leading)
                    .padding(.horizontal, SettingsSpacing.pageHorizontal)
                    .padding(.vertical, 30)
                    .frame(maxWidth: .infinity)
                }
                .id(route)
                if !messages.isEmpty {
                    RowDivider().accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(messages, id: \.self) { message in
                            Text(message)
                                .lineLimit(2)
                                .help(message)
                                .textSelection(.enabled)
                        }
                    }
                    .font(SettingsTypography.font(12))
                    .foregroundStyle(SettingsPalette.textSecondary)
                    .padding(.horizontal, SettingsSpacing.pageHorizontal)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(SettingsPalette.subtleFill)
                }
            }
            .background(SettingsPalette.canvas)
        }
        .onAppear {
            if editIP.isEmpty { editIP = model.monitorIP }
        }
        .alert(
            "Ngắt kết nối màn hình?",
            isPresented: Binding(
                get: { disconnectTarget != nil },
                set: { if !$0 { disconnectTarget = nil } }
            ),
            presenting: disconnectTarget
        ) { display in
            Button("Ngắt kết nối", role: .destructive) {
                controller.setConnected(false, uuid: display.id, name: display.name)
            }
            Button("Hủy", role: .cancel) {}
        } message: { display in
            Text("macOS sẽ tạm ngắt \(display.name) khỏi phiên làm việc. Bạn có thể kết nối lại trong trang Màn hình.")
        }
    }

    private var sidebar: some View {
        SettingsSidebar(title: "Cài đặt", width: 192, topInset: 31) {
            EmptyView()
        } content: {
            VStack(alignment: .leading, spacing: 20) {
                SettingsSidebarSection("Điều khiển") {
                    navigation(to: .displays)
                    navigation(to: .audio)
                    navigation(to: .picture)
                }
                SettingsSidebarSection("Hệ thống") {
                    navigation(to: .connection)
                    navigation(to: .keyboard)
                }
            }
        }
    }

    private func navigation(to destination: MonitorSettingsRoute) -> some View {
        SettingsNavigationButton(
            title: destination.rawValue,
            icon: destination.icon,
            selected: route == destination
        ) { route = destination }
    }

    private var paneHeader: some View {
        HStack(alignment: .top, spacing: 16) {
            PaneHeader(title: route.rawValue, subtitle: route.subtitle)
                .layoutPriority(1)
            Spacer(minLength: 0)
            if route != .keyboard {
                DSIconButton(
                    icon: "refresh-cw", variant: .secondary,
                    accessibilityLabel: "Làm mới trạng thái"
                ) {
                    controller.refresh()
                    model.fetchAllStates()
                }
                .disabled(controller.scanning || model.isLoading || model.isPairing || model.isPowerBusy || model.isRefreshingSharpness)
                .help("Làm mới trạng thái")
            }
        }
    }

    private var samsungStatus: String {
        if model.isPairing { return "Đang ghép nối…" }
        if model.isLoading { return "Đang kiểm tra…" }
        if model.isPowerBusy { return "Đang tắt màn hình…" }
        if model.isConnected { return "Đã kết nối" }
        return model.monitorIP.isEmpty ? "Chưa ghép nối" : "Mất kết nối"
    }

    private var messages: [String] {
        let notices: [String]
        switch route {
        case .displays, .audio, .connection:
            notices = [model.statusMessage, controller.message]
        case .picture:
            notices = [model.statusMessage]
        case .keyboard:
            notices = []
        }
        return notices.filter { !$0.isEmpty }.reduce(into: []) { result, notice in
            if !result.contains(notice) { result.append(notice) }
        }
    }

    @ViewBuilder
    private func samsungUnavailableRow() -> some View {
        SettingsRow(title: samsungStatus, icon: "cable", detail: "Kiểm tra mạng hoặc ghép nối màn hình để điều khiển.") {
            DSButton("Mở Kết nối", variant: .secondary) { route = .connection }
        }
    }

    private var displaysPage: some View {
        Group {
            SettingsSection(title: samsungName, trailing: model.isConnected ? samsungStatus : nil) {
                if model.isConnected {
                    levelRow("Độ sáng", icon: "sun", value: model.brightness, range: 0...50, percent: true, device: samsungName, action: model.setBrightness)
                        .disabled(!model.isReadyForControls)
                } else if model.isLoading || model.isPairing || model.isPowerBusy {
                    SettingsRow(title: samsungStatus, icon: "monitor")
                } else {
                    samsungUnavailableRow()
                }
            }
            if !onlineDisplays.isEmpty || controller.disconnected.isEmpty || controller.scanning {
                SettingsSection(title: "Màn hình DDC") {
                    if onlineDisplays.isEmpty {
                        SettingsRow(
                            title: controller.scanning ? "Đang quét màn hình…" : "Chưa phát hiện màn hình DDC",
                            icon: "monitor",
                            detail: controller.scanning ? nil : "Khi tìm thấy màn hình, ứng dụng sẽ hiển thị các điều khiển mà thiết bị hỗ trợ."
                        )
                    } else {
                        ForEach(onlineDisplays) { display in
                            if let brightness = display.brightness, let maximum = display.maximum, maximum > 0 {
                                levelRow(
                                    display.name, icon: "monitor", detail: "Độ sáng",
                                    value: brightness, range: 0...maximum, percent: true, device: nil, divider: true
                                ) { controller.setBrightness($0, for: display.id) }
                                SettingsRow(
                                    title: "Kết nối với Mac", detail: "Đang hoạt động",
                                    options: .init(showsDivider: onlineDisplays.last?.id != display.id, reservesIconSpace: true)
                                ) {
                                    DSButton("Ngắt kết nối", variant: .secondary) { disconnectTarget = display }
                                        .accessibilityLabel("Ngắt kết nối \(display.name)")
                                }
                            } else {
                                SettingsRow(
                                    title: display.name, icon: "monitor", detail: "Không đọc được độ sáng qua DDC.",
                                    options: .init(showsDivider: onlineDisplays.last?.id != display.id)
                                )
                            }
                        }
                    }
                }
            }
            if !controller.disconnected.isEmpty {
                SettingsSection(title: "Kết nối lại") {
                    ForEach(controller.disconnected.keys.sorted(), id: \.self) { id in
                        let name = controller.disconnected[id] ?? "Màn hình"
                        SettingsRow(title: name, icon: "monitor", detail: "Có thể thử kết nối lại khi màn hình đang bật và cắm cáp.") {
                            DSButton("Kết nối lại", icon: "link", variant: .accentSoft) {
                                controller.setConnected(true, uuid: id, name: name)
                            }
                            .accessibilityLabel("Kết nối lại \(name)")
                        }
                    }
                }
            }
        }
    }

    private var onlineDisplays: [DDCDisplay] {
        controller.displays.filter { controller.disconnected[$0.id] == nil }
    }

    private var audioDisplays: [DDCDisplay] {
        onlineDisplays.filter { $0.volume != nil && ($0.maximumVolume ?? 0) > 0 }
    }

    private var audioPage: some View {
        Group {
            SettingsSection(title: samsungName, trailing: model.isConnected ? samsungStatus : nil) {
                if model.isConnected {
                    levelRow("Âm lượng", icon: "volume-2", value: model.volume, range: 0...100, percent: true, device: samsungName, divider: true, action: model.setVolume)
                        .disabled(!model.isReadyForControls)
                    SettingsToggleRow(
                        title: "Tắt tiếng", icon: "volume-x", options: showDivider,
                        isOn: Binding(get: { model.isMuted }, set: { _ in model.toggleMute() })
                    )
                    .disabled(!model.isReadyForControls || model.isMuteBusy || controller.yieldsToBetterDisplay)
                    choiceRow(
                        "Đầu ra", icon: "cable", value: model.speakerSelect,
                        options: [.init("Loa màn hình", value: "Internal"), .init("Thiết bị ngoài", value: "Receiver")],
                        divider: true, action: model.setSpeakerSelect
                    )
                    .disabled(!model.isReadyForControls)
                    choiceRow(
                        "Chế độ âm thanh", icon: "audio-waveform", value: model.soundMode,
                        options: [
                            .init("Tiêu chuẩn", value: "Standard"), .init("Trò chơi", value: "Game"),
                            .init("Âm nhạc", value: "Music"), .init("Phim", value: "Movie"),
                            .init("Khuếch đại", value: "Amplify"), .init("Thích ứng", value: "Adaptive"),
                            .init("Tối ưu", value: "Optimized")
                        ], action: model.setSoundMode
                    )
                    .disabled(!model.isReadyForControls)
                } else if model.isLoading || model.isPairing || model.isPowerBusy {
                    SettingsRow(title: samsungStatus, icon: "monitor")
                } else {
                    samsungUnavailableRow()
                }
            }
            SettingsSection(title: "Màn hình DDC") {
                if audioDisplays.isEmpty {
                    SettingsRow(
                        title: controller.scanning ? "Đang kiểm tra âm lượng…" : "Chưa có âm lượng DDC khả dụng",
                        icon: "volume-2",
                        detail: controller.scanning ? nil : "Âm lượng chỉ xuất hiện khi màn hình hỗ trợ điều khiển qua DDC."
                    )
                } else {
                    ForEach(audioDisplays) { display in
                        if let volume = display.volume, let maximum = display.maximumVolume {
                            levelRow(
                                display.name, icon: "volume-2", detail: "Âm lượng",
                                value: volume, range: 0...maximum, percent: true, device: nil,
                                divider: audioDisplays.last?.id != display.id
                            ) { controller.setVolume($0, for: display.id) }
                        }
                    }
                }
            }
        }
    }

    private var picturePage: some View {
        Group {
            if !model.isConnected {
                SettingsSection(title: samsungName) {
                    if model.isLoading || model.isPairing || model.isPowerBusy {
                        SettingsRow(title: samsungStatus, icon: "monitor")
                    } else {
                        samsungUnavailableRow()
                    }
                }
            } else {
                SettingsSection(title: "Chế độ hình ảnh") {
                    choiceRow(
                        "Không gian màu", icon: "palette", value: pictureSelection,
                        options: [
                            .init("sRGB", value: "srgb"), .init("DCI-P3", value: "dci-p3"),
                            .init("BT.709", value: "bt709"), .init("Giải trí", value: "entertainment"),
                            .init("Tiêu chuẩn", value: "standard"), .init("DICOM", value: "dicom"),
                            .init("Tùy chỉnh", value: "custom")
                        ], divider: true, action: model.setPictureMode
                    )
                    .disabled(!model.isReadyForControls || model.isPictureModeBusy)
                    choiceRow(
                        "Chế độ trò chơi", icon: "crosshair", value: model.gameMode,
                        options: [.init("Tắt", value: "Off"), .init("Bật", value: "On"), .init("Tự động", value: "Auto")],
                        action: model.setGameMode
                    )
                    .disabled(!model.isReadyForControls)
                }
                SettingsSection(title: "Tinh chỉnh hình ảnh") {
                    levelRow("Tương phản", icon: "contrast", value: model.contrast, range: 0...50, divider: true, action: model.setContrast)
                    levelRow("Độ đậm màu", icon: "palette", value: model.color, range: 0...50, divider: true, action: model.setColor)
                    levelRow("Độ nét", icon: "scan", value: model.sharpness, range: 0...20, divider: true, action: model.setSharpness)
                    SettingsRow(title: "Áp lại độ nét", icon: "refresh-cw", detail: "Gửi lại mức độ nét hiện tại cho S9.") {
                        DSButton(model.isRefreshingSharpness ? "Đang áp lại…" : "Áp lại", variant: .secondary) { model.refreshSharpness() }
                            .disabled(model.isSharpnessSetting || model.isPictureModeBusy)
                    }
                }
                .disabled(!model.isReadyForControls)
                SettingsSection(title: "Màu và mức đen") {
                    levelRow("Sắc thái G/R", icon: "palette", value: model.tint, range: -15...15, divider: true, action: model.setTint)
                    levelRow("Mức điểm đen", icon: "circle-dot", value: model.blackLevel, range: -5...5, action: model.setBlackLevel)
                }
                .disabled(!model.isReadyForControls)
            }
        }
    }

    private var pictureSelection: String {
        let value = model.pictureMode.lowercased()
        for (name, raw, selection) in [
            ("srgb", "327712", "srgb"), ("p3", "327714", "dci-p3"), ("709", "327713", "bt709"),
            ("entertainment", "65541", "entertainment"), ("standard", "458753", "standard"),
            ("dicom", "327715", "dicom"), ("custom", "327716", "custom")
        ] {
            if value.contains(name) || value.contains(raw) { return selection }
        }
        return model.pictureMode
    }

    private var connectionPage: some View {
        Group {
            SettingsSection(title: samsungName, trailing: samsungStatus) {
                SettingsRow(
                    title: "Ghép nối qua mạng", icon: "cable",
                    detail: "Kết nối Mac và S9 cùng mạng. Xác nhận Cho phép trên màn hình S9 khi được hỏi.",
                    options: .init(showsDivider: true, stackingControlBelowWidth: 470)
                ) {
                    HStack(spacing: 8) {
                        DSTextField(
                            placeholder: "Địa chỉ IP", text: $editIP,
                            width: 122, clearLabel: "Xóa địa chỉ IP"
                        )
                        .onSubmit(pair)
                        DSButton(model.isPairing ? "Đang ghép nối…" : "Ghép nối", variant: .primary()) { pair() }
                            .disabled(!canPair)
                    }
                }
                choiceRow(
                    "Nguồn vào", icon: "monitor", value: model.inputSource,
                    options: [.init("USB-C", value: "USB-C"), .init("Mini DisplayPort", value: "Mini-DP")],
                    action: model.setInputSource
                )
                .disabled(!model.isReadyForControls)
            }
            SettingsSection(title: "Trạng thái DDC") {
                if onlineDisplays.isEmpty {
                    SettingsRow(title: controller.scanning ? "Đang quét…" : "Chưa phát hiện màn hình DDC", icon: "monitor")
                } else {
                    ForEach(onlineDisplays) { display in
                        SettingsRow(
                            title: display.name, icon: "monitor", detail: display.error,
                            options: .init(showsDivider: onlineDisplays.last?.id != display.id)
                        ) {
                            DSBadge(
                                text: display.error == nil ? "Khả dụng" : "Hạn chế",
                                tone: display.error == nil ? .success : .warning,
                                size: .small
                            )
                        }
                    }
                }
            }
            SettingsSection(title: "Thiết bị USB trên Mac") {
                if !model.isConnected {
                    SettingsRow(title: "Chờ kết nối Samsung", icon: "cable")
                } else if model.peripherals.isEmpty {
                    SettingsRow(title: "Chưa phát hiện thiết bị USB", icon: "cable")
                } else {
                    ForEach(model.peripherals) { peripheral in
                        SettingsRow(
                            title: peripheral.name, icon: "cable", detail: peripheral.vendor,
                            options: .init(showsDivider: model.peripherals.last?.id != peripheral.id)
                        )
                    }
                }
            }
        }
    }

    private var canPair: Bool {
        !editIP.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !model.isPairing && !model.isLoading && !model.isPowerBusy && !model.isRefreshingSharpness
    }

    private func pair() {
        guard canPair else { return }
        editIP = editIP.trimmingCharacters(in: .whitespacesAndNewlines)
        model.pairMonitor(targetHost: editIP)
    }

    private var keyboardPage: some View {
        Group {
            SettingsSection(title: "Điều khiển từ bàn phím") {
                SettingsToggleRow(
                    title: "Phím độ sáng và âm lượng", icon: "keyboard",
                    detail: "Điều khiển màn hình dưới con trỏ khi màn hình hỗ trợ chức năng tương ứng.",
                    isOn: Binding(get: { controller.keysRequested }, set: { enabled in
                        if enabled { controller.enableKeys() }
                        else { controller.disableKeys() }
                    })
                )
            }
            SettingsSection(title: "BetterDisplay") {
                SettingsToggleRow(
                    title: "Ghi đè BetterDisplay", icon: "monitor",
                    detail: "Cho phép Samsung Monitor Control chỉnh độ sáng và âm lượng khi BetterDisplay đang chạy.",
                    isOn: $overridesBetterDisplay
                )
                .onChange(of: overridesBetterDisplay) { _, _ in controller.updateBetterDisplayOwnership() }
                RowDivider()
                SettingsRow(title: "Đèn nền phần cứng S9", icon: "sun",
                            detail: "Trong BetterDisplay Pro, chọn S9 → Control Integration → Shell script. Dùng dải 0–50 và định dạng %.0f.",
                            options: .init(stackingControlBelowWidth: 510)) {
                    VStack(alignment: .trailing, spacing: 6) {
                        DSButton("Sao chép lệnh đặt", size: .small) {
                            copyCommand(BetterDisplayIntegration.brightnessCommands.set)
                        }
                        DSButton("Sao chép lệnh đọc", size: .small) {
                            copyCommand(BetterDisplayIntegration.brightnessCommands.get)
                        }
                    }
                }
            }
            SettingsSection(title: "Quyền hệ thống") {
                SettingsRow(title: "Trợ năng", icon: "accessibility",
                            detail: accessibilityTrusted ? "macOS đã cấp quyền cho ứng dụng." : "Cần quyền này để nhận phím khi bạn dùng ứng dụng khác.") {
                    HStack(spacing: 8) {
                        DSBadge(text: accessibilityTrusted ? "Đã cấp" : "Chưa cấp",
                                tone: accessibilityTrusted ? .success : .warning, size: .small, showDot: true)
                        DSButton("Mở Trợ năng", size: .small, action: openAccessibility)
                    }
                }
            }
            SettingsSection(title: "Phím điều khiển", trailing: keyboardStatus) {
                keyRow("Giảm / tăng độ sáng", icon: "sun", keys: ["F1", "F2"], divider: true)
                keyRow("Tắt tiếng", icon: "volume-x", keys: ["F10"], divider: true)
                keyRow("Giảm / tăng âm lượng", icon: "volume-2", keys: ["F11", "F12"], divider: false)
            }
        }
        .task {
            while !Task.isCancelled {
                controller.updateBetterDisplayOwnership()
                let trusted = AXIsProcessTrusted()
                if trusted != accessibilityTrusted || (!trusted && controller.keysEnabled) {
                    accessibilityTrusted = trusted
                    if !trusted { controller.stopListeningForKeys() }
                    if controller.keysRequested { controller.startListeningForKeys() }
                }
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
            }
        }
    }

    private var keyboardStatus: String {
        if !controller.keysRequested { return "Đang tắt" }
        if controller.yieldsToBetterDisplay { return "Đã nhường BetterDisplay" }
        if !accessibilityTrusted { return "Chờ quyền Trợ năng" }
        return controller.keysEnabled ? "Đang nhận phím" : "Đang chờ bộ nhận phím"
    }

    private func copyCommand(_ command: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
    }

    private func openAccessibility() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    private func keyRow(_ title: String, icon: String, keys: [String], divider: Bool) -> some View {
        SettingsRow(title: title, icon: icon, options: .init(showsDivider: divider)) {
            HStack(spacing: 4) {
                ForEach(keys, id: \.self) { ShortcutKeycapBadge(text: $0) }
            }
        }
    }

    private func levelRow(
        _ title: String, icon: String, detail: String? = nil, value: Double,
        range: ClosedRange<Double>, percent: Bool = false, device: String? = nil,
        divider: Bool = false, action: @escaping (Double) -> Void
    ) -> some View {
        let accessibilityName = [detail ?? title, device ?? (detail == nil ? nil : title)]
            .compactMap { $0 }.joined(separator: ", ")
        return SettingsRow(
            title: title, icon: icon, detail: detail,
            options: .init(showsDivider: divider, stackingControlBelowWidth: 350)
        ) {
            SettingsValueSlider(
                value: Binding(get: { min(range.upperBound, max(range.lowerBound, value)) }, set: { action($0.rounded()) }),
                in: range, accessibilityLabel: accessibilityName, sliderWidth: 158, readoutWidth: 39
            ) { current in
                if percent {
                    let fraction = (current - range.lowerBound) / (range.upperBound - range.lowerBound)
                    return fraction.formatted(.percent.precision(.fractionLength(0)))
                }
                return current.formatted(.number.precision(.fractionLength(0)))
            }
            .disabled(percent && controller.yieldsToBetterDisplay)
        }
    }

    private func choiceRow(
        _ title: String, icon: String, value: String, options: [DSDropdownOption<String>],
        divider: Bool = false, action: @escaping (String) -> Void
    ) -> some View {
        let knownValue = options.contains { $0.value == value }
        let visibleOptions = knownValue ? options : options + [.init("Chưa xác định", value: value)]
        return SettingsRow(title: title, icon: icon, options: .init(showsDivider: divider)) {
            DSDropdown(
                options: visibleOptions,
                selection: Binding(get: { value }, set: { selection in
                    if selection != value { action(selection) }
                }),
                width: 148
            )
            .accessibilityLabel(title)
            .accessibilityValue(knownValue ? (options.first { $0.value == value }?.label ?? value) : "Chưa xác định")
        }
    }
}
