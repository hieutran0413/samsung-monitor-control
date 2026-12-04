import AppKit
import SettingsDesignKit
import SwiftUI

final class MonitorNavigation: ObservableObject {
    enum QuickPage { case overview, remote }

    @Published var quickPage: QuickPage = .overview
    @Published var settingsRoute: MonitorSettingsRoute = .displays
    @Published var confirmsPowerOff = false
}

struct MonitorSettingsHost: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject var controller: DisplayBrightnessController
    @ObservedObject var navigation: MonitorNavigation

    var body: some View {
        MonitorSettingsView(model: model, controller: controller, route: $navigation.settingsRoute)
    }
}

struct MonitorPopoverView: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject var controller: DisplayBrightnessController
    @ObservedObject var navigation: MonitorNavigation
    let openSettings: (MonitorSettingsRoute?) -> Void

    private enum Adjustment {
        case brightness, volume

        var title: String { self == .brightness ? "Độ sáng" : "Âm lượng" }
        var icon: String { self == .brightness ? "sun" : "volume-2" }
        var route: MonitorSettingsRoute { self == .brightness ? .displays : .audio }
    }

    private var refreshing: Bool { model.isLoading || controller.scanning }
    private var canRefresh: Bool {
        !refreshing && !model.isPairing && !model.isPowerBusy && !model.isRefreshingSharpness
    }

    private var samsungStatus: (title: String, tone: DSTone) {
        if model.isPairing { return ("Đang ghép nối", .accent) }
        if model.isPowerBusy { return ("Đang tắt", .accent) }
        if model.isLoading { return ("Đang kiểm tra", .accent) }
        if model.isConnected { return ("Đã kết nối", .success) }
        if model.monitorIP.isEmpty { return ("Chưa ghép nối", .neutral) }
        return ("Mất kết nối", .warning)
    }

    var body: some View {
        Group {
            switch navigation.quickPage {
            case .overview: overview
            case .remote: remote
            }
        }
        .frame(width: 350)
        .padding(LayoutSpacing.s16)
        .background(SettingsPalette.pageBg)
        .onChange(of: navigation.quickPage) { _, page in
            model.remoteTabActive = page == .remote
            navigation.confirmsPowerOff = false
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: LayoutSpacing.s16) {
            HStack(spacing: LayoutSpacing.s10) {
                PaneHeader(title: "Điều khiển màn hình")
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)

                if refreshing {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: DSControlSize.regular.height, height: DSControlSize.regular.height)
                        .accessibilityLabel("Đang làm mới")
                } else {
                    DSIconButton(icon: "refresh-cw", variant: .ghost, accessibilityLabel: "Làm mới trạng thái", action: refresh)
                        .disabled(!canRefresh)
                }
                Menu {
                    Button("Kết nối màn hình…", action: { openSettings(.connection) })
                    Divider()
                    Button("Thoát Samsung Monitor Control") { NSApp.terminate(nil) }.keyboardShortcut("q")
                } label: {
                    SettingsIcon("ellipsis", size: 16)
                        .frame(minWidth: 24, minHeight: 24)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Tùy chọn")
            }

            SettingsSection(title: "Điều chỉnh chung") {
                adjustmentRow(.brightness)
                RowDivider()
                adjustmentRow(.volume)
            }

            SettingsSection(title: "Samsung ViewFinity S9") {
                SettingsRow(title: "Kết nối", icon: "monitor") {
                    HStack(spacing: LayoutSpacing.s8) {
                        DSBadge(text: samsungStatus.title, tone: samsungStatus.tone, size: .small, showDot: true)
                        DSIconButton(icon: "chevron-right", variant: .ghost,
                                     accessibilityLabel: "Mở kết nối Samsung") { openSettings(.connection) }
                    }
                }
                RowDivider()
                samsungActions
            }

            if !model.statusMessage.isEmpty || !controller.message.isEmpty {
                DisclosureGroup("Thông báo") {
                    VStack(alignment: .leading, spacing: LayoutSpacing.s6) {
                        if !model.statusMessage.isEmpty { statusLine(model.statusMessage) }
                        if !controller.message.isEmpty { statusLine(controller.message) }
                    }
                    .padding(.top, LayoutSpacing.s6)
                }
                .font(SettingsTypography.font(12))
            }

            HStack(spacing: LayoutSpacing.s8) {
                if !controller.disconnected.isEmpty {
                    DSButton("Màn hình đã ngắt", icon: "cable") { openSettings(.displays) }
                }
                Spacer()
                DSButton("Cài đặt", icon: "settings") { openSettings(nil) }
                    .keyboardShortcut(",")
            }
        }
    }

    private func adjustmentRow(_ adjustment: Adjustment) -> some View {
        let displays = availableDDC(for: adjustment)
        let values = percentages(for: adjustment, displays: displays)
        let enabled = !values.isEmpty
        let mixed = (values.max() ?? 0) - (values.min() ?? 0) >= 2
        let detail: String
        if !enabled {
            detail = refreshing ? "Đang dò màn hình…" : "Chưa có màn hình khả dụng"
        } else {
            detail = "\(values.count) màn hình"
        }

        return SettingsRow(title: adjustment.title, icon: adjustment.icon, detail: detail) {
            HStack(spacing: LayoutSpacing.s8) {
                if enabled {
                    SettingsValueSlider(
                        value: Binding(
                            get: { average(for: adjustment) },
                            set: { setGroup($0, adjustment: adjustment) }
                        ),
                        in: 0...100,
                        accessibilityLabel: "\(adjustment.title) chung" + (mixed ? ", mức trung bình" : ""),
                        sliderWidth: 94,
                        readoutWidth: 42,
                        emphasizesValue: !mixed,
                        format: { "\(mixed ? "≈" : "")\(Int($0.rounded()))%" }
                    )
                    .frame(width: 144, alignment: .trailing)
                    .help(mixed ? "Các màn hình đang khác mức. Số hiển thị là mức trung bình. Kéo để đặt cùng mức." : "Đặt cùng mức cho các màn hình khả dụng.")
                }
                DSIconButton(icon: "chevron-right", variant: .ghost,
                             accessibilityLabel: "Chỉnh \(adjustment.title.lowercased()) từng màn hình") {
                    openSettings(adjustment.route)
                }
            }
        }
    }

    private var samsungActions: some View {
        VStack(alignment: .leading, spacing: LayoutSpacing.s8) {
            HStack(spacing: LayoutSpacing.s8) {
                DSButton("Remote", sfSymbol: "av.remote", size: .regular) {
                    navigation.quickPage = .remote
                }
                DSButton("Áp lại nét", icon: "rotate-ccw", size: .regular, action: model.refreshSharpness)
                    .disabled(!model.isReadyForControls || model.isSharpnessSetting || model.isPictureModeBusy)
                Spacer(minLength: 0)
                DSIconButton(icon: "power", variant: .ghost, accessibilityLabel: "Tắt Samsung S9") {
                    navigation.confirmsPowerOff.toggle()
                }
                .disabled(!model.isReadyForControls)
            }

            if navigation.confirmsPowerOff && model.isReadyForControls {
                Text("Dùng remote vật lý để bật lại màn hình.")
                    .font(SettingsTypography.font(12))
                    .foregroundStyle(SettingsPalette.textSecondary)
                HStack(spacing: LayoutSpacing.s8) {
                    DSButton("Hủy", variant: .ghost, size: .small) { navigation.confirmsPowerOff = false }
                    DSButton("Tắt S9", variant: .destructive, size: .small) {
                        navigation.confirmsPowerOff = false
                        model.setPower("off")
                    }
                }
            }
        }
        .padding(.vertical, LayoutSpacing.s10)
    }

    private var remote: some View {
        VStack(alignment: .leading, spacing: LayoutSpacing.s16) {
            HStack(spacing: LayoutSpacing.s12) {
                Button {
                    navigation.quickPage = .overview
                } label: {
                    SettingsIcon("chevron-left", size: 18)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DSPressFeedbackStyle())
                .accessibilityLabel("Về điều khiển màn hình")

                PaneHeader(title: "Remote", subtitle: "Samsung ViewFinity S9")
                Spacer(minLength: 0)
                if !model.activeKeyBadge.isEmpty {
                    DSBadge(text: model.activeKeyBadge, tone: .accent, size: .small)
                }
            }

            if !model.isReadyForControls {
                SettingsRow(title: samsungStatus.title, icon: "monitor") {
                    DSButton("Kết nối…", size: .small) { openSettings(.connection) }
                }
            }

            Card(elevated: false) {
                VStack(spacing: LayoutSpacing.s8) {
                    remoteKey("Lên", icon: "chevron-up", command: "cursorUp")
                    HStack(spacing: LayoutSpacing.s8) {
                        remoteKey("Trái", icon: "chevron-left", command: "cursorLeft")
                        remoteKey("OK", icon: "check", command: "enter")
                        remoteKey("Phải", icon: "chevron-right", command: "cursorRight")
                    }
                    remoteKey("Xuống", icon: "chevron-down", command: "cursorDn")
                    HStack(spacing: LayoutSpacing.s8) {
                        remoteAction("Quay lại", symbol: "return", command: "return")
                        remoteAction("Home", symbol: "house", command: "firstScreen")
                        remoteAction("Menu", symbol: "line.3.horizontal", command: "menu")
                    }
                    .padding(.top, LayoutSpacing.s8)
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(!model.isReadyForControls)

            SettingsSection(title: "Bàn phím Mac") {
                SettingsToggleRow(
                    title: "Điều khiển bằng phím",
                    icon: "keyboard",
                    detail: "↑ ↓ ← → · Enter chọn · Esc quay lại",
                    isOn: $model.remoteKeyboardEnabled
                )
            }
            if model.remoteKeyboardEnabled {
                Text("M mở Menu · H mở Home · 0–9 nhập số")
                    .font(SettingsTypography.font(12))
                    .foregroundStyle(SettingsPalette.textSecondary)
                    .padding(.horizontal, SettingsSpacing.sectionContentInset)
            }
            if !model.statusMessage.isEmpty { statusLine(model.statusMessage) }
        }
    }

    private func remoteKey(_ title: String, icon: String, command: String) -> some View {
        DSIconButton(icon: icon, variant: model.activeKey == command ? .accentSoft : .secondary,
                     size: .large, shape: .rounded, accessibilityLabel: title) {
            sendRemoteKey(command, label: title)
        }
        .help(title)
    }

    private func remoteAction(_ title: String, symbol: String, command: String) -> some View {
        DSButton(title, sfSymbol: symbol, variant: model.activeKey == command ? .accentSoft : .secondary) {
            sendRemoteKey(command, label: title)
        }
    }

    private func sendRemoteKey(_ command: String, label: String) {
        model.sendKey(command)
        model.flashKey(command, label: label)
    }

    private func statusLine(_ text: String) -> some View {
        Text(text)
            .font(SettingsTypography.font(12))
            .foregroundStyle(SettingsPalette.textSecondary)
            .lineLimit(4)
            .textSelection(.enabled)
    }

    private func refresh() {
        controller.refresh()
        model.fetchAllStates()
    }

    private func availableDDC(for adjustment: Adjustment) -> [DDCDisplay] {
        controller.displays.filter {
            guard controller.disconnected[$0.id] == nil else { return false }
            switch adjustment {
            case .brightness: return $0.brightness != nil && ($0.maximum ?? 0) > 0
            case .volume: return $0.volume != nil && ($0.maximumVolume ?? 0) > 0
            }
        }
    }

    private func percentages(for adjustment: Adjustment, displays: [DDCDisplay]) -> [Double] {
        var values = displays.compactMap { display -> Double? in
            let current = adjustment == .volume ? display.volume : display.brightness
            let limit = adjustment == .volume ? display.maximumVolume : display.maximum
            guard let current, let limit, limit > 0 else { return nil }
            return current / limit * 100
        }
        if model.isReadyForControls {
            values.append(adjustment == .volume ? model.volume : model.brightness * 2)
        }
        return values.map { min(100, max(0, $0)) }
    }

    private func average(for adjustment: Adjustment) -> Double {
        let values = percentages(for: adjustment, displays: availableDDC(for: adjustment))
        return values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    private func setGroup(_ percent: Double, adjustment: Adjustment) {
        if model.isReadyForControls {
            switch adjustment {
            case .brightness: model.setBrightness(to: (percent / 2).rounded())
            case .volume: model.setVolume(to: percent.rounded())
            }
        }
        for display in availableDDC(for: adjustment) {
            switch adjustment {
            case .brightness:
                if let maximum = display.maximum {
                    controller.setBrightness(percent * maximum / 100, for: display.id)
                }
            case .volume:
                if let maximum = display.maximumVolume {
                    controller.setVolume(percent * maximum / 100, for: display.id)
                }
            }
        }
    }
}
