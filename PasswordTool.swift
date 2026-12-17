import AppKit
import SwiftUI

final class PasswordClipboard {
    private let board: NSPasteboard
    private var ownedChange: Int?
    private var timer: Timer?
    init(_ board: NSPasteboard = .general) { self.board = board }

    @discardableResult func copy(_ text: String) -> Bool {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: .init(rawValue: "org.nspasteboard.ConcealedType"))
        item.setData(Data(), forType: .init(rawValue: "org.nspasteboard.TransientType"))
        timer?.invalidate()
        board.clearContents()
        ownedChange = nil
        guard board.writeObjects([item]) else { return false }
        ownedChange = board.changeCount
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in self?.clear() }
        return true
    }
    func clear() {
        timer?.invalidate()
        timer = nil
        if ownedChange == board.changeCount { board.clearContents() }
        ownedChange = nil
    }
}

private final class PasswordPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

final class PasswordToolController: NSObject, NSWindowDelegate {
    private(set) var panel: NSPanel?
    private let clipboard = PasswordClipboard()

    func show() {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let size = NSSize(width: 786, height: 512)
        let window = PasswordPanel(contentRect: NSRect(origin: .zero, size: size),
                                   styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = tr("随机密码", "Password Generator")
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.sharingType = .readOnly
        window.contentView = NSHostingView(rootView: PasswordToolView(copy: { [weak self] in self?.clipboard.copy($0) ?? false }))
        window.setContentSize(size)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let area = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
        } else {
            window.center()
        }
        panel = window
        window.orderFrontRegardless()
        window.makeKey()
    }

    func close() {
        panel?.close()
        clipboard.clear()
    }

    func windowWillClose(_ notification: Notification) {
        panel = nil
    }
}

struct PasswordToolView: View {
    let copy: (String) -> Bool
    @State private var options = PasswordOptions()
    @State private var passwords: [String]
    @State private var outputLength = 0
    @State private var outputEntropy: Int?
    @State private var status = ""
    @State private var failed = false
    @State private var copied: Int?
    @FocusState private var focusedPreset: Int?
    @Environment(\.colorScheme) private var scheme

    init(copy: @escaping (String) -> Bool, previewRows: [String] = []) {
        self.copy = copy
        _passwords = State(initialValue: previewRows)
        _outputLength = State(initialValue: previewRows.first?.count ?? 0)
    }

    private var dark: Bool { scheme == .dark }
    private var canvas: Color { dark ? Color(red: 0.087, green: 0.104, blue: 0.126) : Color(red: 0.965, green: 0.970, blue: 0.979) }
    private var panel: Color { dark ? Color(red: 0.135, green: 0.155, blue: 0.186) : .white }
    private var line: Color { Color.primary.opacity(dark ? 0.12 : 0.095) }
    private var accent: Color { dark ? Color(red: 0.32, green: 0.86, blue: 0.74) : Color(red: 0.0, green: 0.44, blue: 0.37) }
    private var well: Color { Color(red: 0.059, green: 0.091, blue: 0.115) }
    private var wellLine: Color { Color.white.opacity(0.11) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            HStack(alignment: .top, spacing: 16) {
                results.layoutPriority(1)
                settings.frame(width: 278)
            }.frame(maxHeight: .infinity)
            HStack(spacing: 7) {
                Image(systemName: failed ? "exclamationmark.circle" : copied != nil ? "checkmark.circle" : "lock.shield")
                    .foregroundStyle(failed ? Color.red : accent)
                Text(status.isEmpty ? tr("只保留当前结果 · 复制后 60 秒清理剪贴板（若内容未变）", "Current results only · Passwords clear from the clipboard after 60 seconds if unchanged") : status)
                    .foregroundStyle(failed ? Color.red : Color.secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }.font(.system(size: 11, weight: .medium)).frame(minHeight: 18)
        }
        .padding(20).frame(width: 786, height: 512)
        .tint(accent).background(canvas)
        .onAppear { if passwords.isEmpty { generate() } }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "key.horizontal")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(accent).accessibilityHidden(true)
                .frame(width: 44, height: 44)
                .background(accent.opacity(0.105), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(accent.opacity(0.24)))
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("随机密码", "Password Generator")).font(.system(size: 23, weight: .semibold))
                Text(tr("批量生成 · 自定义字符规则", "Batch generation · Custom character rules"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Label(tr("离线生成", "LOCAL ONLY"), systemImage: "circle.fill")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(accent)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(accent.opacity(0.08), in: Capsule())
        }
    }

    private var results: some View {
        VStack(spacing: 13) {
            HStack(spacing: 8) {
                Text(tr("生成结果", "OUTPUT")).font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.87))
                Spacer(minLength: 0)
                if !passwords.isEmpty {
                    Button { copyText(passwords.joined(separator: "\n"), row: -1) } label: {
                        Label(copied == -1 ? tr("已复制", "Copied") : tr("复制全部", "Copy all"), systemImage: copied == -1 ? "checkmark" : "square.on.square")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(OutputButtonStyle())
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                }
            }
            if passwords.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "key").font(.system(size: 26))
                    Text(tr("调整规则，再生成一组密码", "Choose rules and generate a batch.")).font(.system(size: 12))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .foregroundStyle(Color.white.opacity(0.52))
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(passwords.indices, id: \.self) { index in
                            outputRow(index: index, password: passwords[index])
                        }
                    }.padding(.trailing, 3)
                }
            }
            Rectangle().fill(wellLine).frame(height: 1)
            HStack(spacing: 8) {
                Label(tr("\(passwords.count) 个结果", "\(passwords.count) results"), systemImage: "square.stack")
                if outputLength > 0 {
                    Text("·")
                    Text(tr("\(outputLength) 位", "\(outputLength) characters"))
                }
                Spacer()
                if let outputEntropy {
                    Label(tr("约 \(outputEntropy) 位熵", "~\(outputEntropy) bits"), systemImage: "shield")
                        .help(tr("当前结果的随机熵估算，不代表破解时间。", "Estimated generation entropy, not time to crack."))
                }
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(Color.white.opacity(0.65))
        }
        .padding(15).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(colors: [Color(red: 0.103, green: 0.163, blue: 0.19), well],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 16)
        )
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(wellLine))
        .environment(\.colorScheme, .dark)
    }

    private func outputRow(index: Int, password: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(String(format: "%02d", index + 1))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.51))
                .frame(width: 20, alignment: .leading).padding(.top, 4)
                .accessibilityHidden(true)
            Text(password)
                .font(.system(size: password.count <= 32 ? 17 : 14, weight: .medium, design: .monospaced))
                .foregroundStyle(Color(red: 0.85, green: 0.98, blue: 0.95))
                .lineSpacing(5).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                .accessibilityLabel(password)
            Button { copyText(password, row: index) } label: {
                Image(systemName: copied == index ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(OutputButtonStyle())
            .accessibilityLabel(tr("复制第 \(index + 1) 个密码", "Copy password \(index + 1)"))
            .help(tr("复制此密码", "Copy this password"))
        }
        .padding(.vertical, 11).padding(.horizontal, 10)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(wellLine))
    }

    @ViewBuilder
    private func lengthPreset(_ value: Int) -> some View {
        let button = Button(String(value)) { options.length = value }
            .buttonStyle(LengthPresetStyle(active: options.length == value, focused: focusedPreset == value, accent: accent))
            .focused($focusedPreset, equals: value)
            .accessibilityLabel(tr("设为 \(value) 位", "Set length to \(value)"))
            .accessibilityAddTraits(options.length == value ? .isSelected : [])
        if #available(macOS 14.0, *) {
            // The macOS focus halo is outside ButtonStyle. Replace it with a small keyboard cue.
            button.focusEffectDisabled()
        } else {
            button
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(tr("生成规则", "Generation rules"), systemImage: "slider.horizontal.3")
                .font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(tr("长度", "Length"))
                    Spacer()
                    Text(tr("\(options.length) 位", "\(options.length) characters"))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(accent)
                }
                // A continuous native slider has no tick marks; the setting still snaps to whole characters.
                Slider(value: Binding(get: { Double(options.length) }, set: { options.length = Int($0.rounded()) }), in: 8...128)
                    .accessibilityLabel(tr("密码长度", "Password length"))
                    .accessibilityValue(tr("\(options.length) 位", "\(options.length) characters"))
                HStack(spacing: 3) {
                    ForEach([16, 24, 32, 64], id: \.self) { value in
                        lengthPreset(value)
                    }
                }
                .padding(3)
                .background(Color.primary.opacity(dark ? 0.055 : 0.042), in: RoundedRectangle(cornerRadius: 8))
            }
            Divider()
            HStack(spacing: 7) {
                ruleChip(.lower, "a–z", tr("小写", "Lowercase"))
                ruleChip(.upper, "A–Z", tr("大写", "Uppercase"))
                ruleChip(.digits, "0–9", tr("数字", "Numbers"))
                ruleChip(.symbols, "!@#", tr("符号", "Symbols"))
            }
            VStack(spacing: 8) {
                HStack {
                    Text(tr("自定义符号", "Symbols"))
                    Spacer()
                    TextField(tr("可用符号", "Allowed symbols"), text: $options.symbols)
                        .multilineTextAlignment(.trailing).monospaced()
                        .disabled(!options.classes.contains(.symbols))
                }
                HStack {
                    Toggle(tr("排除字符", "Exclude"), isOn: $options.exclude)
                    Spacer()
                    TextField(tr("不使用的字符", "Excluded characters"), text: $options.excluded)
                        .multilineTextAlignment(.trailing).monospaced()
                        .disabled(!options.exclude)
                }
            }.font(.system(size: 11))
            Stepper(value: $options.count, in: 1...20) {
                HStack {
                    Text(tr("生成数量", "Batch size"))
                    Spacer()
                    Text(String(options.count)).monospacedDigit().foregroundStyle(accent)
                }
            }
            Spacer(minLength: 2)
            Button { generate() } label: {
                Label(tr("生成密码", "Generate"), systemImage: "arrow.clockwise")
                    .font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
        .font(.system(size: 12))
        .padding(15).frame(maxHeight: .infinity, alignment: .topLeading)
        .background(panel, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(line).allowsHitTesting(false))
    }

    private func ruleChip(_ item: PasswordClass, _ title: String, _ label: String) -> some View {
        let selected = options.classes.contains(item)
        return Button {
            if selected { options.classes.remove(item) } else { options.classes.insert(item) }
        } label: {
            VStack(spacing: 3) {
                Text(title).font(.system(size: 11, weight: .semibold, design: .monospaced))
                Text(label).font(.system(size: 9, weight: .medium)).lineLimit(1).minimumScaleFactor(0.65)
            }
        }
        .buttonStyle(RuleButtonStyle(active: selected, accent: accent, border: line))
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func copyText(_ text: String, row: Int) {
        let ok = copy(text)
        failed = !ok
        copied = ok ? row : nil
        status = ok ? tr("已复制到剪贴板。", "Copied to clipboard.") : tr("没能写入剪贴板，请再试一次。", "Could not copy. Try again.")
    }

    private func generate() {
        status = ""
        failed = false
        copied = nil
        do {
            passwords = try PasswordGenerator.generate(options)
            outputLength = options.length
            outputEntropy = PasswordGenerator.entropy(options).map { Int($0) }
        } catch {
            failed = true
            switch error as? PasswordError {
            case .range: status = tr("长度要在 8–128 位之间，数量为 1–20。", "Use a length of 8–128 and a count of 1–20.")
            case .noClasses: status = tr("请至少选择一种字符。", "Select at least one character type.")
            case .emptyClass: status = tr("有一类字符已被全部排除，或未填写有效符号。", "A selected type is empty. Check symbols and exclusions.")
            default: status = tr("这次没有生成，请重试。", "Could not generate. Try again.")
            }
        }
    }
}

private struct OutputButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.white.opacity(0.88))
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(Color.white.opacity(configuration.isPressed ? 0.18 : 0.08), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.10)))
    }
}
private struct RuleButtonStyle: ButtonStyle {
    let active: Bool
    let accent: Color
    let border: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity).padding(.vertical, 5)
            .foregroundStyle(active ? accent : Color.secondary)
            .background(active ? accent.opacity(configuration.isPressed ? 0.20 : 0.095) : Color.primary.opacity(configuration.isPressed ? 0.07 : 0.02),
                        in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(active ? accent.opacity(0.36) : border))
    }
}

private struct LengthPresetStyle: ButtonStyle {
    let active: Bool
    let focused: Bool
    let accent: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: active ? .semibold : .medium, design: .monospaced))
            .frame(maxWidth: .infinity, minHeight: 22)
            .foregroundStyle(active ? accent : Color.secondary)
            .background(active ? accent.opacity(configuration.isPressed ? 0.23 : 0.15) : Color.primary.opacity(configuration.isPressed ? 0.075 : 0),
                        in: RoundedRectangle(cornerRadius: 5))
            .overlay(alignment: .bottom) {
                if focused {
                    Capsule().fill(accent).frame(width: 10, height: 2).padding(.bottom, 1)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
    }
}
