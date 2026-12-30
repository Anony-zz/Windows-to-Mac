import SwiftUI
import UniformTypeIdentifiers

enum Page: String, CaseIterable {
    case overview = "使用概览"
    case keyboard = "键盘与输入法"
    case switching = "窗口切换"
    case pointer = "鼠标与显示"
    case desktop = "桌面与访达"
    case transfer = "迁移与恢复"
    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .keyboard: return "keyboard"
        case .switching: return "rectangle.on.rectangle"
        case .pointer: return "computermouse"
        case .desktop: return "desktopcomputer"
        case .transfer: return "arrow.left.arrow.right"
        }
    }
    var help: String {
        switch self {
        case .overview: return "日常操作与运行状态"
        case .keyboard: return "按实体键操作，外接键盘按型号分别设置。"
        case .switching: return "在窗口之间切换，包括同一应用中的不同文档。"
        case .pointer: return "单独放大当前应用，或调整主屏幕的整体比例。"
        case .desktop: return "按组应用系统偏好。部分改动在重新登录后生效。"
        case .transfer: return "将个人快捷键带到另一台 Mac，或恢复本机之前的设置。"
        }
    }
}

final class PreferencesModel: ObservableObject {
    @Published var page = Page.overview
    @Published var message = ""
    @Published var profile = Profile(.standard)
    @Published var login = false
    @Published var awake = false
    @Published var keys = false
    @Published var same = false
    @Published var zoom = false
    @Published var smooth = false
    @Published var mos = false
    @Published var finderCut = false
    @Published var finderButtons = false
    @Published var movePending = false
    @Published var exclusive = false
    @Published var shotReady = false
    @Published var shotMode = ScreenshotMode.off
    @Published var input = false
    @Published var access = false
    @Published var previews = false
    @Published var busy = false
    @Published var devices = [HardwareKey]()
    @Published var sources = [SourceInfo]()
    @Published var preferred = ""
    @Published var conflicts = ""
    @Published var modes = [Int]()
    @Published var width = 0
    @Published var height = 0
    @Published var rate = 0
    @Published var scale2 = false
    @Published var canRestore = false
    @Published var matched = Set<String>()
    @Published var backups = Set<String>()
    var action: (String) -> Void = { _ in }
    var importProfile: (Profile) -> Void = { _ in }
    let presets = Presets()
    func refreshSettings() {
        profile = Profile(.standard)
        preferred = UserDefaults.standard.string(forKey: "preferredIME") ?? ""
        devices = HardwareKey.devices()
        sources = InputCatalog.items().map { $0.0 }
        if !sources.contains(where: { $0.id == preferred && $0.chinese }) { preferred = "" }
        let id = CGMainDisplayID()
        if let mode = CGDisplayCopyDisplayMode(id) {
            width = mode.width
            height = mode.height
            rate = Int(mode.refreshRate.rounded())
            scale2 = mode.pixelWidth == mode.width * 2
            modes = DisplayOptions.choices(id).map { $0.width }
        }
        matched = Set(Preset.all.filter { presets.matches($0) }.map { $0.id })
        backups = Set(Preset.all.filter { presets.canUndo($0) }.map { $0.id })
    }
    func confirm(_ title: String, _ detail: String, _ button: String) -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = detail
        a.addButton(withTitle: button)
        a.addButton(withTitle: "取消")
        return a.runModal() == .alertFirstButtonReturn
    }
    func hardware(_ d: HardwareKey) {
        let on = d.state == "normal"
        let desc =
            on ? "左右 Ctrl 和 Win 将互换。按 Ctrl 可执行复制、粘贴等 Command 快捷键，按 Win 可使用 Control。" : "恢复 Ctrl 和 Win 的原有位置。"
        guard confirm(d.name, desc + " 这会影响同型号键盘。", "确认更改") else { return }
        do {
            try presets.swap(d, enabled: on)
            message = "键盘偏好已保存。如未立即生效，请重新连接键盘。"
        } catch { message = error.localizedDescription }
        refreshSettings()
        action("keyboard")
    }
    func apply(_ group: [Preset], undo: Bool) {
        let fields = group.flatMap { $0.fields }
        guard
            confirm(
                undo ? "恢复顺手修改前的偏好" : "应用所选系统偏好",
                group.map { $0.name }.joined(separator: "、") + "。仅更改本用户的设置，部分项目需重新登录后生效。", undo ? "恢复" : "应用")
        else { return }
        do {
            try presets.apply(fields, undo: undo)
            message = undo ? "已恢复所选设置。" : "已保存，部分项目需重新登录后生效。"
        } catch { message = error.localizedDescription }
        refreshSettings()
    }
    func transfer(export: Bool) {
        do {
            if export {
                let save = NSSavePanel()
                save.allowedContentTypes = [.json]
                save.nameFieldStringValue = "顺手快捷键.json"
                guard save.runModal() == .OK, let url = save.url else { return }
                let enc = JSONEncoder()
                enc.outputFormatting = [.sortedKeys, .prettyPrinted]
                try enc.encode(profile).write(to: url, options: .atomic)
                message = "已导出快捷键配置。"
            } else {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.json]
                panel.canChooseDirectories = false
                guard panel.runModal() == .OK, let url = panel.url else { return }
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                let p = try Profile.parse(file.read(upToCount: 16385) ?? Data())
                let extras = [p.explorer ? "Win + E" : "", p.close ? "Alt + F4" : "", p.rename ? "F2" : ""].filter
                { !$0.isEmpty }
                guard
                    confirm(
                        "导入快捷键设置",
                        "将导入中英文切换、滚轮、截图、访达剪切、鼠标侧键、Alt + 1 和附加键位偏好。附加键位将启用"
                            + (extras.isEmpty ? " 0 项" : " " + extras.joined(separator: "、")) + "。不改动系统权限或开机设置。",
                        "导入")
                else { return }
                importProfile(p)
                message = "快捷键配置已导入。"
            }
        } catch { message = error.localizedDescription }
    }
}

struct SettingsView: View {
    @ObservedObject var vm: PreferencesModel
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("顺手").font(.system(size: 19, weight: .semibold))
                        Text("版本 2.4").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }.padding(.bottom, 22).padding(.leading, 3)
                ForEach(Page.allCases, id: \.self) { page in
                    Button {
                        vm.page = page
                        vm.message = ""
                        vm.refreshSettings()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: page.symbol).frame(width: 21)
                            Text(page.rawValue).font(.system(size: 14))
                            Spacer()
                        }.padding(.horizontal, 11).frame(height: 36)
                            .background(
                                vm.page == page ? Color.accentColor : Color.clear,
                                in: RoundedRectangle(cornerRadius: 8)
                            )
                            .foregroundStyle(vm.page == page ? Color.white : Color.primary).contentShape(
                                Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
                Divider()
                Label(vm.login ? "登录时自动启动" : "手动启动", systemImage: vm.login ? "checkmark.circle" : "circle").font(
                    .callout
                ).foregroundStyle(.secondary).padding(.vertical, 10).padding(.leading, 9)
            }.padding(.horizontal, 13).padding(.top, 21).frame(width: 184).background(.thinMaterial)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(vm.page.rawValue).font(.system(size: 23, weight: .bold))
                Text(vm.page.help).font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 5)
                if !vm.conflicts.isEmpty {
                    Text("快捷键已占用或不可用 · " + vm.conflicts).foregroundStyle(.orange).padding(.top, 10)
                }
                if !vm.message.isEmpty {
                    HStack {
                        Text(vm.message).font(.callout).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button {
                            vm.message = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }.buttonStyle(.plain)
                    }.padding(10).background(
                        Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 8)
                    ).padding(.top, 10)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch vm.page {
                        case .overview: overview
                        case .keyboard: keyboard
                        case .switching: windows
                        case .pointer: mouse
                        case .desktop: desktop
                        case .transfer: transfer
                        }
                    }.padding(.vertical, 18).padding(.trailing, 10).frame(
                        maxWidth: .infinity, alignment: .leading)
                }.id(vm.page).disabled(vm.busy)
            }.padding(.leading, 26).padding(.trailing, 16).padding(.top, 24).frame(
                maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.frame(minWidth: 820, minHeight: 610).background(Color(nsColor: .windowBackgroundColor))
    }
    func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 13, content: content).padding(16).frame(
            maxWidth: .infinity, alignment: .leading
        )
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.79), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.15)))
    }
    func row<C: View>(_ name: String, _ desc: String, @ViewBuilder control: () -> C) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(name).font(.system(size: 14, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                if !desc.isEmpty {
                    Text(desc).font(.system(size: 12)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(
                        horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            control().fixedSize()
        }
    }
    func toggle(_ value: Bool, _ key: String) -> some View {
        Toggle("", isOn: Binding(get: { value }, set: { _ in vm.action(key) })).labelsHidden().toggleStyle(
            .switch
        ).controlSize(.small).accessibilityLabel(key)
    }
    func tag(_ text: String, _ ok: Bool) -> some View {
        Label(text, systemImage: ok ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(
            ok ? Color.green : Color.secondary
        ).font(.callout)
    }
    var permission: some View {
        card {
            row(
                "窗口和滚轮权限",
                ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
                    ? "在“隐私与安全”中打开“系统与 App 保护覆盖”，点 ＋ 添加“顺手”。这项权限可控制整台 Mac，授权后将接替 AltTab。"
                    : "前往“隐私与安全”中的“辅助功能”，允许顺手控制应用。"
            ) {
                Button("打开系统设置") { vm.action("access") }.buttonStyle(.borderedProminent)
            }
        }
    }
    private var smoothText: String {
        if vm.profile.smooth == false { return "已关闭" }
        if vm.mos { return "由 Mos 处理" }
        return vm.smooth ? "已启用" : (vm.access ? "未启用" : "待授权")
    }
    private var shotText: String {
        if vm.shotMode == .direct { return vm.shotReady ? "顺手独占" : "键位冲突" }
        if vm.exclusive && vm.shotMode != .conflict { return "待授权" }
        if vm.shotMode.native { return "系统已启用" }
        if vm.shotReady { return "已启用" }
        if vm.shotMode == .off { return "已关闭" }
        return vm.shotMode == .bridge && !vm.access ? "待授权" : "请检查键位"
    }
    var overview: some View {
        Group {
            if !vm.access { permission }
            card {
                row("Alt + Q", vm.shotMode == .nativeFile ? "框选截图，按系统设置保存文件。" : "框选一次，松手复制到剪贴板。") {
                    tag(shotText, vm.shotReady && (!vm.exclusive || vm.shotMode == .direct))
                }
                Divider()
                row("Ctrl + X → Ctrl + V", vm.movePending ? "请在目标文件夹粘贴。按 Esc 取消移动。" : "在访达中剪切并移动文件。") {
                    if vm.movePending {
                        Button("取消移动") { vm.action("cancelMove") }
                    } else {
                        tag(cutText, vm.finderCut && swapReady)
                    }
                }
                Divider()
                row("Ctrl + Shift", "松开两个按键后切换中英文。") { tag(vm.input ? "已启用" : "未启用", vm.input) }
                Divider()
                row("Alt + Tab", "按最近使用顺序切换窗口。") { tag(vm.keys ? "已接管" : vm.access ? "未接管" : "待授权", vm.keys) }
                Divider()
                row("Ctrl + 滚轮", "在支持的应用内放大或缩小。") {
                    tag(vm.zoom ? "已启用" : !vm.profile.wheel ? "已关闭" : (vm.access ? "未启用" : "待授权"), vm.zoom)
                }
                Divider()
                row("平滑滚动", "仅处理有刻度的鼠标滚轮。") { tag(smoothText, vm.smooth) }
            }
            card {
                row("登录时自动启动", "关闭设置窗口后继续在菜单栏运行。") { toggle(vm.login, "login") }
                Divider()
                row("防止空闲时系统睡眠", "屏幕仍可休眠。使用电池时可能增加耗电。") { toggle(vm.awake, "awake") }
            }
            row(
                "主屏幕",
                "\(vm.width) × \(vm.height)" + (vm.scale2 ? "  HiDPI" : "")
                    + (vm.rate > 0 ? "   ·   \(vm.rate) Hz" : "")
            ) {
                Button("调整大小") {
                    vm.page = .pointer
                    vm.refreshSettings()
                }
            }.padding(.horizontal, 10)
        }
    }
    var swapReady: Bool { vm.devices.contains { $0.state == "swapped" } }
    var cutText: String {
        if vm.profile.finderCut == false { return "已关闭" }
        if !vm.access { return "待授权" }
        if !vm.finderCut { return "请检查键位" }
        return swapReady ? "已启用" : "使用 ⌘ 键"
    }
    var keyboard: some View {
        Group {
            card {
                row("Ctrl + C 复制　 Ctrl + V 粘贴　 Ctrl + X 剪切", "在可编辑的文字中直接使用。访达中复制文件后粘贴会保留原件。") {
                    tag(swapReady ? "Ctrl 已映射" : "需互换键位", swapReady)
                }
                Divider()
                row("访达文件剪切", "先按 Ctrl + X，再到目标文件夹按 Ctrl + V 移动。重新复制或等待五分钟会取消移动。") {
                    toggle(vm.profile.finderCut ?? true, "finderCut")
                }
                if vm.movePending {
                    row("文件等待移动", "原件仍在原处。访达中按 Esc 可取消移动。") { Button("取消移动") { vm.action("cancelMove") } }
                }
            }
            card {
                row("Alt + Q · 框选截图", vm.shotMode.detail) {
                    if vm.shotMode.native {
                        Button("键盘设置") { vm.action("systemKeyboard") }
                    } else if vm.shotMode == .direct {
                        tag(shotText, vm.shotReady)
                    } else {
                        toggle(vm.profile.screenshot ?? true, "screenshot")
                    }
                }
                Divider()
                row("由顺手独占 Alt + Q", "遇到双重选框，先检查微信等应用是否也用了 Alt + Q。此选项需要屏幕录制权限。") {
                    toggle(vm.exclusive, "direct")
                }
                if vm.exclusive && vm.shotMode != .direct && vm.shotMode != .conflict {
                    row("正在等待屏幕录制权限", "授权生效前仍使用原方式。如系统要求，请退出并重开顺手。") {
                        Button("查看权限") { vm.action("screenPrivacy") }
                    }
                }
                row("试用一次", "仅测试顺手的选框，不改快捷键。截图将替换剪贴板内容。") {
                    Button("开始框选") { vm.action("testRegion") }
                }
                if vm.shotMode == .conflict || (vm.shotMode == .direct && !vm.shotReady) {
                    Text("请先检查微信等应用的截屏快捷键，将重复的 Alt + Q 改为其他组合。").font(.callout).foregroundStyle(.orange)
                }
            }
            card {
                row("Ctrl + Shift 切换中英文", "组合键中加入其他按键或滚动时取消切换。") { toggle(vm.profile.input, "input") }
                Divider()
                row("中文输入法", "优先使用系统已启用的输入源。") {
                    Picker("", selection: Binding(get: { vm.preferred }, set: { vm.action("ime:" + $0) })) {
                        Text("最近用过的中文输入法").tag("")
                        ForEach(vm.sources.filter(\.chinese)) { s in Text(s.name).tag(s.id) }
                    }.labelsHidden().frame(width: 205)
                }
                if !vm.sources.contains(where: { $0.english }) || !vm.sources.contains(where: { $0.chinese }) {
                    Text("请先在系统键盘设置中添加英文和中文输入源。").foregroundStyle(.orange)
                }
                Divider()
                row("Ctrl 的系统键位", "作用于输入法和滚轮。自动模式兼容 Control 和 Command 两种映射。") {
                    Picker(
                        "", selection: Binding(get: { vm.profile.modifier }, set: { vm.action("modifier:" + $0) })
                    ) {
                        Text("自动").tag("auto")
                        Text("Control").tag("control")
                        Text("Command").tag("command")
                    }.labelsHidden().frame(width: 134)
                }
            }
            card {
                row("外接键盘 · Ctrl 与 Win 互换", "打开后可用 Ctrl + C、V、X、Z、S 等操作。只选择实际使用的键盘。") {
                    Button("重新检测") { vm.refreshSettings() }
                }
                if vm.devices.isEmpty { Text("没有识别到外接键盘。").foregroundStyle(.secondary) }
                ForEach(vm.devices) { d in
                    Divider()
                    row(d.name, d.state == "custom" ? "检测到自定义映射，已保留。" : "设备型号 " + d.id) {
                        Toggle("", isOn: Binding(get: { d.state == "swapped" }, set: { _ in vm.hardware(d) }))
                            .toggleStyle(.switch).labelsHidden().controlSize(.small).disabled(d.state == "custom")
                            .accessibilityLabel(d.name)
                    }
                }
            }
            card {
                row("Win + E", "在访达中打开个人目录。") { toggle(vm.profile.explorer, "explorer") }
                Divider()
                row("F2", "在访达文件列表中重命名，仅在访达前台时注册。") { toggle(vm.profile.rename, "rename") }
                Divider()
                row("Alt + F4", "点按当前标准窗口的关闭按钮。保留应用的保存提示。") { toggle(vm.profile.close, "close") }
                Text("F2 和 Alt + F4 需要窗口控制权限。部分键盘需同时按 Fn。").font(.callout).foregroundStyle(.secondary)
            }
            presetRows(["type", "repeat"])
            row("大写锁定键", "若希望 Caps Lock 仅切换大小写，可在键盘的输入法设置中关闭中英文切换。") {
                Button("键盘设置") { vm.action("systemKeyboard") }
            }.padding(.horizontal, 10)
        }
    }
    var windows: some View {
        Group {
            if !vm.access { permission }
            card {
                row("Alt + Tab", vm.keys ? "按住 Alt 连续按 Tab，松开 Alt 切换。加 Shift 反向切换。" : "启用前保留现有窗口切换工具。") {
                    if vm.keys {
                        Button("搜索窗口") { vm.action("search") }
                    } else {
                        Button("启用") { vm.action("access") }
                    }
                }
                Divider()
                row("Alt + 1", "只在当前应用的窗口之间切换。") { toggle(vm.profile.same, "same") }
                Divider()
                row("窗口缩略图", "可选的录屏权限。关闭时仅显示应用图标和窗口标题。") { toggle(vm.previews, "preview") }
            }
            card {
                row("方向键或滚轮", "移动选中位置。") { EmptyView() }
                row("空格", "输入应用名或标题搜索，回车切换。") { EmptyView() }
                row("Esc", "取消切换，留在原窗口。") { EmptyView() }
            }
            if vm.canRestore { Button("停用顺手并切回 AltTab…") { vm.action("restore") } }
        }
    }
    var scrolling: some View {
        card {
            row("平滑滚动", "普通鼠标滚轮分段滚动，触控板和组合键保留原有行为。") { toggle(vm.profile.smooth ?? true, "smooth") }
            if vm.profile.smooth != false {
                if vm.mos {
                    Divider()
                    row("Mos 正在运行", "已自动暂停内置平滑，防止重复滚动。退出 Mos 后自动接管。") {
                        Button("退出 Mos 并接管") { vm.action("stopMos") }.disabled(!vm.access)
                    }
                }
                Divider()
                row("每格距离", "数值越大，单次滚动越远。") {
                    Slider(
                        value: Binding(
                            get: { Double(vm.profile.step ?? 64) }, set: { vm.action("step:" + String(Int($0))) }),
                        in: 24...120, step: 4
                    ).frame(width: 170).accessibilityLabel("每格距离")
                    Text("\(vm.profile.step ?? 64) 点").monospacedDigit().frame(width: 60, alignment: .trailing)
                }
                row("缓动时长", "数值越大，滚动停止得越慢。") {
                    Slider(
                        value: Binding(
                            get: { Double(vm.profile.duration ?? 175) },
                            set: { vm.action("duration:" + String(Int($0))) }), in: 80...360, step: 5
                    ).frame(width: 170).accessibilityLabel("缓动时长")
                    Text("\(vm.profile.duration ?? 175) ms").monospacedDigit().frame(
                        width: 60, alignment: .trailing)
                }
                HStack {
                    tag(smoothText, vm.smooth)
                    Spacer()
                    Button("恢复默认") { vm.action("resetScroll") }
                }
            }
        }
    }
    var mouse: some View {
        Group {
            if !vm.access { permission }
            card {
                row("访达侧键导航", "用鼠标侧键后退或前进，沿用当前标签页的浏览历史。其他应用保留原操作。") {
                    toggle(vm.profile.finderButtons ?? true, "finderButtons")
                }
                if vm.profile.finderButtons != false {
                    Divider()
                    row("互换前进和后退", "如果两个侧键方向相反，请打开此项。") {
                        toggle(vm.profile.reverseButtons ?? false, "reverseButtons")
                    }
                    HStack {
                        tag(vm.finderButtons ? "已启用" : (vm.access ? "未启用" : "待授权"), vm.finderButtons)
                        Text("请在访达窗口中先进入一个文件夹，再按后退侧键。").foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            }
            scrolling
            card {
                row("Ctrl + 滚轮", "向上放大，向下缩小。优先交给当前应用，保留普通滚动。") { toggle(vm.profile.wheel, "wheel") }
                Divider()
                row("反转缩放方向", "只影响按住 Ctrl 时的缩放。") { toggle(vm.profile.reverse, "reverse") }
            }
            card {
                row("主屏幕 · 高清缩放", vm.modes.isEmpty ? "没有检测到匹配的高清档位。可在系统显示器设置中调整。" : "保持当前刷新率。数值越小，界面越大。") {
                    Button("显示器设置") { vm.action("display") }
                }
                ForEach(vm.modes, id: \.self) { w in
                    Divider()
                    row(DisplayOptions.sizes.first { $0.0 == w }?.1 ?? "高清", "\(w) × \(w*9/16)") {
                        if vm.width == w && vm.scale2 {
                            tag("当前", true)
                        } else {
                            Button("切换") { vm.action("size:" + String(w)) }
                        }
                    }
                }
            }
            presetRows(["pointer", "scroll"])
        }
    }
    func presetRows(_ filter: [String]) -> some View {
        ForEach(Preset.all.filter { filter.contains($0.id) }) { p in
            card {
                row(p.name, p.details) {
                    if vm.backups.contains(p.id) {
                        Button("恢复") { vm.apply([p], undo: true) }
                    } else if vm.matched.contains(p.id) {
                        tag("已符合", true)
                    } else {
                        Button("应用") { vm.apply([p], undo: false) }
                    }
                }
            }
        }
    }
    var desktop: some View {
        Group {
            presetRows(["finder", "desktop", "dock"])
            Text("仅更改列出的偏好。已打开窗口可能保留各自的显示方式。").font(.callout).foregroundStyle(.secondary)
        }
    }
    var transfer: some View {
        Group {
            card {
                row("快捷键配置", "迁移 Ctrl 键识别、输入法开关、鼠标侧键、滚轮、平滑参数、Alt + Q、Alt + 1 和附加快捷键。不会导出具体设备、窗口标题、输入内容或系统权限。") {
                    EmptyView()
                }
                HStack {
                    Button("导出配置…") { vm.transfer(export: true) }
                    Button("导入配置…") { vm.transfer(export: false) }
                }
            }
            card {
                row("Windows 常用偏好", "包括自动改写、按键重复、指针速度、滚动方向、访达、桌面与程序坞。仅替换不一致的项目。") { EmptyView() }
                Text("已有 \(vm.matched.count) / \(Preset.all.count) 组符合，\(vm.backups.count) 组可恢复。")
                    .foregroundStyle(.secondary)
                HStack {
                    Button("应用全部偏好…") { vm.apply(Preset.all, undo: false) }.disabled(
                        vm.matched.count == Preset.all.count)
                    Button("恢复本机更改…") { vm.apply(Preset.all, undo: true) }.disabled(vm.backups.isEmpty)
                    Button("重新检测") { vm.refreshSettings() }
                }
            }
            card {
                row("更换电脑", "在新 Mac 上确认外接键盘和中文输入法。窗口控制、缩略图和登录项需要在本机单独设置。") { EmptyView() }
                row("本机恢复", "系统偏好只恢复顺手改过的项目。键盘互换、屏幕比例和登录项请在对应页面调整。") { EmptyView() }
            }
        }
    }
}
