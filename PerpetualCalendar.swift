import AppKit

struct PerpetualCalendarModel {
    static let years = 1900...2100
    let timeZone: TimeZone
    private(set) var selectedDate: Date
    private(set) var year: Int
    private(set) var month: Int
    var solar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = timeZone; c.firstWeekday = 2; return c }
    var lunar: Calendar { var c = Calendar(identifier: .chinese); c.timeZone = timeZone; return c }
    init(date: Date = Date(), timeZone: TimeZone = displayTimeZone) {
        self.timeZone = timeZone
        var c = Calendar(identifier: .gregorian); c.timeZone = timeZone
        let y = c.component(.year, from: date)
        let selected = Self.years.contains(y) ? date : c.date(from: DateComponents(year: min(max(y, Self.years.lowerBound), Self.years.upperBound), month: 1, day: 1, hour: 12))!
        selectedDate = selected; year = c.component(.year, from: selected); month = c.component(.month, from: selected)
    }
    func date(year: Int, month: Int, day: Int) -> Date? {
        guard let date = solar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)),
              solar.component(.year, from: date) == year, solar.component(.month, from: date) == month, solar.component(.day, from: date) == day else { return nil }
        return date
    }
    var monthDate: Date { date(year: year, month: month, day: 1)! }
    var daysInMonth: Int { solar.range(of: .day, in: .month, for: monthDate)!.count }
    var gridDates: [Date] {
        let offset = (solar.component(.weekday, from: monthDate) + 5) % 7
        let start = solar.date(byAdding: .day, value: -offset, to: monthDate)!
        return (0..<42).map { solar.date(byAdding: .day, value: $0, to: start)! }
    }
    @discardableResult mutating func setMonth(year: Int, month: Int) -> Bool {
        guard Self.years.contains(year), (1...12).contains(month), let first = date(year: year, month: month, day: 1) else { return false }
        let days = solar.range(of: .day, in: .month, for: first)!.count
        let day = min(solar.component(.day, from: selectedDate), days)
        selectedDate = date(year: year, month: month, day: day)!; self.year = year; self.month = month
        return true
    }
    @discardableResult mutating func moveMonth(_ offset: Int) -> Bool {
        let total = year * 12 + month - 1 + offset
        return setMonth(year: total / 12, month: total % 12 + 1)
    }
    @discardableResult mutating func select(_ date: Date) -> Bool {
        let year = solar.component(.year, from: date)
        guard Self.years.contains(year) else { return false }
        selectedDate = date; self.year = year; month = solar.component(.month, from: date)
        return true
    }
    func lunarInfo(for date: Date) -> CalendarLunarInfo {
        let parts = lunar.dateComponents([.year, .month, .day], from: date)
        return CalendarLunarInfo(year: parts.year ?? 1, month: parts.month ?? 1, day: parts.day ?? 1, isLeap: parts.isLeapMonth ?? false)
    }
    func solarTerm(for date: Date) -> SolarTerms.Term? { SolarTerms.term(on: date, calendar: solar) }
    func festivals(for date: Date) -> [String] {
        let solarKey = solar.component(.month, from: date) * 100 + solar.component(.day, from: date)
        let fixed: [Int: String] = [101: tr("元旦", "New Year"), 214: tr("情人节", "Valentine's Day"), 308: tr("妇女节", "Women's Day"), 501: tr("劳动节", "Labour Day"), 504: tr("青年节", "Youth Day"), 601: tr("儿童节", "Children's Day"), 910: tr("教师节", "Teachers' Day"), 1001: tr("国庆节", "National Day"), 1224: tr("平安夜", "Christmas Eve"), 1225: tr("圣诞节", "Christmas")]
        let traditional: [Int: String] = [101: tr("春节", "Spring Festival"), 115: tr("元宵节", "Lantern Festival"), 505: tr("端午节", "Dragon Boat"), 707: tr("七夕", "Qixi"), 715: tr("中元节", "Ghost Festival"), 815: tr("中秋节", "Mid-Autumn"), 909: tr("重阳节", "Double Ninth"), 1208: tr("腊八节", "Laba Festival")]
        let info = lunarInfo(for: date)
        var result: [String] = fixed[solarKey].map { [$0] } ?? []
        if !info.isLeap, let festival = traditional[info.month * 100 + info.day] { result.append(festival) }
        if let next = solar.date(byAdding: .day, value: 1, to: date) {
            let following = lunarInfo(for: next)
            if following.month == 1 && following.day == 1 && !following.isLeap { result.append(tr("除夕", "Lunar New Year's Eve")) }
        }
        return result
    }
}

struct CalendarLunarInfo {
    let year: Int
    let month: Int
    let day: Int
    let isLeap: Bool
    private var cycle: Int { ((year - 1) % 60 + 60) % 60 }
    var yearName: String {
        let stems = Array("甲乙丙丁戊己庚辛壬癸"), branches = Array("子丑寅卯辰巳午未申酉戌亥")
        return String(stems[cycle % 10]) + String(branches[cycle % 12])
    }
    var zodiac: String {
        let names = usesEnglish ? ["Rat", "Ox", "Tiger", "Rabbit", "Dragon", "Snake", "Horse", "Goat", "Monkey", "Rooster", "Dog", "Pig"] : ["鼠", "牛", "虎", "兔", "龙", "蛇", "马", "羊", "猴", "鸡", "狗", "猪"]
        return names[cycle % 12]
    }
    var monthName: String {
        let months = ["正月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "冬月", "腊月"]
        return (isLeap ? "闰" : "") + months[min(12, max(1, month)) - 1]
    }
    var dayName: String {
        let names = ["初一", "初二", "初三", "初四", "初五", "初六", "初七", "初八", "初九", "初十", "十一", "十二", "十三", "十四", "十五", "十六", "十七", "十八", "十九", "二十", "廿一", "廿二", "廿三", "廿四", "廿五", "廿六", "廿七", "廿八", "廿九", "三十"]
        return names[min(30, max(1, day)) - 1]
    }
    var shortLabel: String { day == 1 ? monthName : dayName }
    var fullLabel: String { "\(yearName)年 · \(monthName)\(dayName)" }
}

private final class CalendarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { close() }
}

final class PerpetualCalendarController: NSObject, NSWindowDelegate {
    private(set) var panel: NSPanel?
    private(set) var calendarView: PerpetualCalendarView?
    private var dayObserver: NSObjectProtocol?
    private var zone: TimeZone?
    private var english: Bool?
    func toggle() {
        if panel?.isVisible == true { close() } else { show() }
    }
    func show() {
        if let english, english != usesEnglish { close() }
        if let panel, let calendarView {
            if zone != displayTimeZone { calendarView.replaceModel(PerpetualCalendarModel()) ; zone = displayTimeZone }
            else { calendarView.refresh() }
            panel.appearance = configuredAppearance
            if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(panel.frame) }) { panel.center() }
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let view = PerpetualCalendarView(model: PerpetualCalendarModel())
        let panel = CalendarPanel(contentRect: NSRect(origin: .zero, size: view.bounds.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = tr("万年历", "Perpetual Calendar")
        panel.isReleasedWhenClosed = false; panel.isFloatingPanel = true; panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = true; panel.isMovableByWindowBackground = true
        panel.level = .floating; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.appearance = configuredAppearance; panel.delegate = self; panel.contentView = view
        self.panel = panel; calendarView = view; zone = displayTimeZone; english = usesEnglish
        panel.center(); panel.makeKeyAndOrderFront(nil); panel.makeFirstResponder(view)
        dayObserver = NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in self?.calendarView?.refresh() }
    }
    func windowWillClose(_ notification: Notification) { close() }
    func close() {
        if let dayObserver { NotificationCenter.default.removeObserver(dayObserver) }
        dayObserver = nil; calendarView?.closePicker(); panel?.orderOut(nil); panel = nil; calendarView = nil; english = nil; zone = nil
    }
}

private enum CalendarStyle {
    static let accent = NSColor(name: nil) { a in dark(a) ? NSColor(srgbRed: 0.98, green: 0.56, blue: 0.45, alpha: 1) : NSColor(srgbRed: 0.77, green: 0.27, blue: 0.21, alpha: 1) }
    static let work = NSColor(name: nil) { a in dark(a) ? NSColor(srgbRed: 0.57, green: 0.70, blue: 0.87, alpha: 1) : NSColor(srgbRed: 0.32, green: 0.43, blue: 0.59, alpha: 1) }
    static let term = NSColor(name: nil) { a in dark(a) ? NSColor(srgbRed: 0.83, green: 0.71, blue: 0.50, alpha: 1) : NSColor(srgbRed: 0.56, green: 0.40, blue: 0.20, alpha: 1) }
    static let wash = NSColor(name: nil) { a in NSColor(calibratedWhite: dark(a) ? 1 : 0, alpha: dark(a) ? 0.045 : 0.028) }
    static let selectedInk = NSColor(name: nil) { a in dark(a) ? NSColor(calibratedWhite: 0.10, alpha: 1) : .white }
    static func dark(_ a: NSAppearance) -> Bool { a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    static func text(_ text: String, rect: NSRect, font: NSFont, color: NSColor, alignment: NSTextAlignment = .left) {
        let p = NSMutableParagraphStyle(); p.alignment = alignment; p.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
    }
    static func symbol(_ name: String, rect: NSRect, color: NSColor, size: CGFloat = 10) {
        let p = NSBezierPath(); p.lineWidth = 0.95; p.lineCapStyle = .round; p.lineJoinStyle = .round
        let x = rect.midX, y = rect.midY
        switch name {
        case "chevron.left":
            p.move(to: NSPoint(x: x + 1.8, y: y - 3.8)); p.line(to: NSPoint(x: x - 2, y: y)); p.line(to: NSPoint(x: x + 1.8, y: y + 3.8))
        case "chevron.right":
            p.move(to: NSPoint(x: x - 1.8, y: y - 3.8)); p.line(to: NSPoint(x: x + 2, y: y)); p.line(to: NSPoint(x: x - 1.8, y: y + 3.8))
        case "chevron.down":
            p.move(to: NSPoint(x: x - 2.4, y: y - 1.2)); p.line(to: NSPoint(x: x, y: y + 1.2)); p.line(to: NSPoint(x: x + 2.4, y: y - 1.2))
        case "xmark":
            p.lineWidth = 0.85
            p.move(to: NSPoint(x: x - 2.8, y: y - 2.8)); p.line(to: NSPoint(x: x + 2.8, y: y + 2.8))
            p.move(to: NSPoint(x: x - 2.8, y: y + 2.8)); p.line(to: NSPoint(x: x + 2.8, y: y - 2.8))
        default: return
        }
        color.setStroke(); p.stroke()
    }
}

private final class CalendarControlButton: NSButton {
    enum Style { case quiet, subtle, accent, heading, choice }
    var style = Style.subtle
    var symbol: String?
    var selectedChoice = false
    private var hovering = false
    private var tracking: NSTrackingArea?
    override var isFlipped: Bool { true }
    init(title: String = "", symbol: String? = nil, style: Style = .subtle, target: AnyObject?, action: Selector?) {
        self.symbol = symbol; self.style = style
        super.init(frame: .zero)
        self.title = title; self.target = target; self.action = action; isBordered = false; setButtonType(.momentaryChange)
        font = .systemFont(ofSize: 10, weight: .medium)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: isEnabled ? .pointingHand : .arrow) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self)
        addTrackingArea(area); tracking = area
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let active = isEnabled && (hovering || isHighlighted)
        let radius: CGFloat = style == .accent ? bounds.height / 2 : 6
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        if selectedChoice || style == .accent {
            CalendarStyle.accent.withAlphaComponent(selectedChoice ? 0.10 : active ? 0.08 : 0.025).setFill(); shape.fill()
            if style == .accent { CalendarStyle.accent.withAlphaComponent(active ? 0.32 : 0.18).setStroke(); shape.lineWidth = 0.65; shape.stroke() }
        } else if active && style != .heading {
            CalendarStyle.wash.withAlphaComponent(isHighlighted ? 0.085 : 0.045).setFill(); shape.fill()
        } else if style == .subtle {
            NSColor.separatorColor.withAlphaComponent(0.18).setStroke(); shape.lineWidth = 0.5; shape.stroke()
        }
        let ink: NSColor = !isEnabled ? .tertiaryLabelColor : selectedChoice || style == .accent ? CalendarStyle.accent : style == .heading || active ? .labelColor : .secondaryLabelColor
        if let symbol {
            CalendarStyle.symbol(symbol, rect: NSRect(x: bounds.midX - 5, y: bounds.midY - 5, width: 10, height: 10), color: ink)
        } else if style == .heading {
            let textFont = NSFont.monospacedDigitSystemFont(ofSize: 17, weight: .medium)
            let naturalWidth = (title as NSString).size(withAttributes: [.font: textFont]).width
            CalendarStyle.text(title, rect: NSRect(x: 0, y: 4, width: bounds.width - 18, height: 24), font: textFont, color: ink)
            let arrowX = min(bounds.width - 7, naturalWidth + 11)
            CalendarStyle.symbol("chevron.down", rect: NSRect(x: arrowX - 3, y: bounds.midY - 3, width: 6, height: 6), color: active ? .labelColor : .secondaryLabelColor)
        } else {
            let size = (title as NSString).size(withAttributes: [.font: font!])
            CalendarStyle.text(title, rect: NSRect(x: 0, y: (bounds.height - size.height) / 2, width: bounds.width, height: size.height), font: font!, color: ink, alignment: .center)
        }
    }
}

final class CalendarDayButton: NSButton {
    let date: Date
    let day: String
    let subtitle: String
    let selectedDay: Bool
    let today: Bool
    let inMonth: Bool
    let weekend: Bool
    let festival: Bool
    let holiday: ChinaHolidaySchedule.Day?
    let solarTerm: SolarTerms.Term?
    private var hovering = false
    private var tracking: NSTrackingArea?
    override var isFlipped: Bool { true }
    init(date: Date, model: PerpetualCalendarModel, now: Date) {
        self.date = date; day = String(model.solar.component(.day, from: date))
        let festivals = model.festivals(for: date)
        solarTerm = model.solarTerm(for: date)
        subtitle = solarTerm?.name ?? festivals.first ?? model.lunarInfo(for: date).shortLabel; festival = !festivals.isEmpty
        holiday = ChinaHolidaySchedule.day(for: date, calendar: model.solar)
        selectedDay = model.solar.isDate(date, inSameDayAs: model.selectedDate); today = model.solar.isDate(date, inSameDayAs: now)
        inMonth = model.solar.component(.month, from: date) == model.month && model.solar.component(.year, from: date) == model.year
        weekend = [1, 7].contains(model.solar.component(.weekday, from: date))
        super.init(frame: .zero)
        title = ""; isBordered = false; setButtonType(.momentaryChange)
        isEnabled = PerpetualCalendarModel.years.contains(model.solar.component(.year, from: date))
        let formatter = displayFormatter(usesEnglish ? "EEEE, MMMM d, yyyy" : "yyyy年M月d日 EEEE", zone: model.timeZone)
        toolTip = formatter.string(from: date) + " · " + model.lunarInfo(for: date).fullLabel + (festivals.isEmpty ? "" : " · " + festivals.joined(separator: " · ")) + (holiday.map { " · " + $0.summary } ?? "") + (solarTerm.map { " · " + tr("节气：", "Solar term: ") + $0.displayName } ?? "")
        setAccessibilityLabel(toolTip); setAccessibilityValue(selectedDay ? tr("已选中", "Selected") : today ? tr("今天", "Today") : "")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { if isEnabled { addCursorRect(bounds, cursor: .pointingHand) } }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self)
        addTrackingArea(area); tracking = area
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let accent = CalendarStyle.accent
        let tile = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 8, yRadius: 8)
        if selectedDay { accent.setFill(); tile.fill() }
        else if isEnabled && (hovering || isHighlighted || today) { accent.withAlphaComponent(isHighlighted ? 0.14 : 0.07).setFill(); tile.fill() }
        let ink: NSColor = selectedDay ? CalendarStyle.selectedInk : !inMonth ? .tertiaryLabelColor : holiday?.kind == .rest ? accent : holiday?.kind == .work ? .labelColor : weekend ? .secondaryLabelColor : .labelColor
        let dayFont = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: selectedDay ? .semibold : .medium)
        let dayAttributes: [NSAttributedString.Key: Any] = [.font: dayFont, .foregroundColor: ink]
        let daySize = (day as NSString).size(withAttributes: dayAttributes)
        (day as NSString).draw(at: NSPoint(x: (bounds.width - daySize.width) / 2, y: 3), withAttributes: dayAttributes)
        let detail: NSColor = selectedDay ? CalendarStyle.selectedInk.withAlphaComponent(0.85) : !inMonth ? .tertiaryLabelColor : solarTerm != nil ? CalendarStyle.term : festival ? accent : .secondaryLabelColor
        CalendarStyle.text(subtitle, rect: NSRect(x: 3, y: 22, width: bounds.width - 6, height: 11), font: .systemFont(ofSize: 8), color: detail, alignment: .center)
        if let holiday {
            let rect = NSRect(x: bounds.width - 13, y: 2, width: 10, height: 10)
            let tint = selectedDay ? CalendarStyle.selectedInk : holiday.kind == .rest ? accent : CalendarStyle.work
            tint.withAlphaComponent(selectedDay ? 0.14 : inMonth ? 0.10 : 0.04).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
            CalendarStyle.text(holiday.kind == .rest ? "休" : "班", rect: rect, font: .systemFont(ofSize: 6.5, weight: .semibold), color: tint.withAlphaComponent(inMonth ? 1 : 0.45), alignment: .center)
        }
        if today && !selectedDay {
            accent.setFill(); NSBezierPath(ovalIn: NSRect(x: bounds.midX - 1, y: bounds.height - 3, width: 2, height: 2)).fill()
        }
    }
}

private final class CalendarPickerCanvas: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); bounds.fill()
        CalendarStyle.wash.setStroke()
        let line = NSBezierPath(); line.move(to: NSPoint(x: 16, y: 52)); line.line(to: NSPoint(x: 232, y: 52)); line.lineWidth = 0.5; line.stroke()
    }
}

final class CalendarMonthPicker: NSViewController {
    private(set) var year: Int
    private let selectedYear: Int
    private let selectedMonth: Int
    var onSelect: ((Int, Int) -> Void)?
    private let field = NSTextField()
    private let previous = CalendarControlButton(symbol: "chevron.left", target: nil, action: nil)
    private let next = CalendarControlButton(symbol: "chevron.right", target: nil, action: nil)
    private var months: [CalendarControlButton] = []
    init(year: Int, month: Int) {
        self.year = year; selectedYear = year; selectedMonth = month
        super.init(nibName: nil, bundle: nil)
        view = CalendarPickerCanvas(frame: NSRect(x: 0, y: 0, width: 248, height: 248))
        previous.frame = NSRect(x: 16, y: 16, width: 24, height: 28); previous.target = self; previous.action = #selector(previousYear)
        previous.setAccessibilityLabel(tr("上一年", "Previous year")); view.addSubview(previous)
        next.frame = NSRect(x: 208, y: 16, width: 24, height: 28); next.target = self; next.action = #selector(nextYear)
        next.setAccessibilityLabel(tr("下一年", "Next year")); view.addSubview(next)
        field.frame = NSRect(x: 56, y: 17, width: 136, height: 26); field.alignment = .center
        field.font = .monospacedDigitSystemFont(ofSize: 16, weight: .medium); field.isBezeled = false; field.drawsBackground = false; field.focusRingType = .none
        let format = NumberFormatter(); format.numberStyle = .none; format.minimum = 1900; format.maximum = 2100; format.allowsFloats = false; format.usesGroupingSeparator = false
        field.formatter = format; field.target = self; field.action = #selector(commitYear); field.setAccessibilityLabel(tr("输入年份", "Enter year")); view.addSubview(field)
        let symbols = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        for index in 0..<12 {
            let button = CalendarControlButton(title: usesEnglish ? symbols[index] : "\(index + 1)月", style: .choice, target: self, action: #selector(chooseMonth(_:)))
            button.font = .systemFont(ofSize: 11, weight: .medium); button.tag = index + 1
            button.frame = NSRect(x: 16 + CGFloat(index % 3) * 232 / 3, y: 64 + CGFloat(index / 3) * 36, width: 184 / 3, height: 28)
            button.setAccessibilityLabel(button.title); view.addSubview(button); months.append(button)
        }
        let hint = NSTextField(labelWithString: tr("输入年份快速跳转 · 1900–2100", "Type a year · 1900–2100"))
        hint.font = .systemFont(ofSize: 9); hint.textColor = .tertiaryLabelColor; hint.alignment = .center
        hint.frame = NSRect(x: 16, y: 220, width: 216, height: 14); view.addSubview(hint)
        preferredContentSize = view.frame.size; refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    private func refresh() {
        field.integerValue = year; previous.isEnabled = year > 1900; next.isEnabled = year < 2100
        for month in months { month.selectedChoice = year == selectedYear && month.tag == selectedMonth; month.needsDisplay = true }
    }
    @objc func previousYear() { if year > 1900 { year -= 1; refresh() } }
    @objc func nextYear() { if year < 2100 { year += 1; refresh() } }
    @objc private func commitYear() { if PerpetualCalendarModel.years.contains(field.integerValue) { year = field.integerValue }; refresh() }
    @objc private func chooseMonth(_ sender: NSButton) { onSelect?(year, sender.tag) }
}

final class PerpetualCalendarView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    private(set) var model: PerpetualCalendarModel
    private(set) var days: [CalendarDayButton] = []
    private let monthButton = CalendarControlButton(style: .heading, target: nil, action: nil)
    private let todayButton = CalendarControlButton(title: tr("今天", "Today"), style: .accent, target: nil, action: nil)
    private let previousButton = CalendarControlButton(symbol: "chevron.left", style: .quiet, target: nil, action: nil)
    private let nextButton = CalendarControlButton(symbol: "chevron.right", style: .quiet, target: nil, action: nil)
    private let closeButton = CalendarControlButton(symbol: "xmark", style: .quiet, target: nil, action: nil)
    private var picker: NSPopover?
    private let now: () -> Date
    init(model: PerpetualCalendarModel, now: @escaping () -> Date = Date.init) {
        self.model = model; self.now = now
        super.init(frame: NSRect(x: 0, y: 0, width: 344, height: 448))
        monthButton.frame = NSRect(x: 16, y: 44, width: 148, height: 32); monthButton.target = self; monthButton.action = #selector(showMonthPicker)
        todayButton.frame = NSRect(x: 180, y: 46, width: 52, height: 28); todayButton.target = self; todayButton.action = #selector(showToday)
        previousButton.frame = NSRect(x: 248, y: 46, width: 32, height: 28); previousButton.target = self; previousButton.action = #selector(previousMonth); previousButton.setAccessibilityLabel(tr("上个月", "Previous month"))
        nextButton.frame = NSRect(x: 296, y: 46, width: 32, height: 28); nextButton.target = self; nextButton.action = #selector(nextMonth); nextButton.setAccessibilityLabel(tr("下个月", "Next month"))
        closeButton.frame = NSRect(x: 304, y: 12, width: 24, height: 24); closeButton.target = self; closeButton.action = #selector(closeCalendar); closeButton.setAccessibilityLabel(tr("关闭日历", "Close calendar"))
        for button in [monthButton, todayButton, previousButton, nextButton, closeButton] { addSubview(button) }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    func replaceModel(_ model: PerpetualCalendarModel) { self.model = model; refresh() }
    func refresh() {
        let names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        monthButton.title = usesEnglish ? "\(names[model.month - 1]) \(model.year)" : "\(model.year)年\(model.month)月"
        monthButton.setAccessibilityLabel(monthButton.title + " · " + tr("选择年月", "Choose month and year"))
        todayButton.setAccessibilityLabel(tr("返回今天", "Go to today"))
        previousButton.isEnabled = model.year > 1900 || model.month > 1; nextButton.isEnabled = model.year < 2100 || model.month < 12
        days.forEach { $0.removeFromSuperview() }; days = []
        let today = now()
        for (index, date) in model.gridDates.enumerated() {
            let button = CalendarDayButton(date: date, model: model, now: today)
            button.frame = NSRect(x: 16 + CGFloat(index % 7) * 312 / 7, y: 108 + CGFloat(index / 7) * 38, width: 312 / 7, height: 38)
            button.target = self; button.action = #selector(chooseDay(_:)); addSubview(button); days.append(button)
        }
        monthButton.needsDisplay = true; needsDisplay = true
    }
    var selectedSolarTerm: SolarTerms.Term? { model.solarTerm(for: model.selectedDate) }
    var selectedStatus: String {
        let selected = model.selectedDate
        if let record = ChinaHolidaySchedule.day(for: selected, calendar: model.solar) { return record.summary }
        let festivals = model.festivals(for: selected)
        if !festivals.isEmpty { return festivals.joined(separator: " · ") }
        guard ChinaHolidaySchedule.sources[model.year] != nil else { return tr("该年暂未收录官方调休安排", "Official schedule not included for this year") }
        let regular = [1, 7].contains(model.solar.component(.weekday, from: selected)) ? tr("周末休息", "Weekend") : tr("正常工作日", "Regular workday")
        if selectedSolarTerm == nil, let next = SolarTerms.next(after: selected, calendar: model.solar) {
            return regular + " · " + tr("下个节气 ", "Next ") + next.term.name + " " + next.monthDay
        }
        return regular
    }
    override func draw(_ dirtyRect: NSRect) {
        let dark = CalendarStyle.dark(effectiveAppearance)
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 18, yRadius: 18)
        NSGradient(starting: NSColor(calibratedWhite: dark ? 0.12 : 0.995, alpha: 1), ending: NSColor(calibratedWhite: dark ? 0.095 : 0.969, alpha: 1))!.draw(in: shape, angle: 90)
        NSColor(calibratedWhite: dark ? 1 : 0, alpha: dark ? 0.12 : 0.09).setStroke(); shape.lineWidth = 0.75; shape.stroke()
        CalendarStyle.text(tr("万年历", "PERPETUAL CALENDAR"), rect: NSRect(x: 16, y: 17, width: 260, height: 14), font: .systemFont(ofSize: 10, weight: .semibold), color: .secondaryLabelColor)
        let navigation = NSBezierPath(roundedRect: NSRect(x: 248.5, y: 46.5, width: 79, height: 27), xRadius: 8, yRadius: 8)
        CalendarStyle.wash.withAlphaComponent(dark ? 0.025 : 0.012).setFill(); navigation.fill()
        NSColor.separatorColor.withAlphaComponent(0.24).setStroke(); navigation.lineWidth = 0.5; navigation.stroke()
        let divider = NSBezierPath(); divider.move(to: NSPoint(x: 288, y: 54)); divider.line(to: NSPoint(x: 288, y: 66)); divider.lineWidth = 0.5; divider.stroke()
        let weekdays = usesEnglish ? ["M", "T", "W", "T", "F", "S", "S"] : ["一", "二", "三", "四", "五", "六", "日"]
        for (index, text) in weekdays.enumerated() {
            CalendarStyle.text(text, rect: NSRect(x: 16 + CGFloat(index) * 312 / 7, y: 88, width: 312 / 7, height: 13), font: .systemFont(ofSize: 9, weight: .medium), color: .tertiaryLabelColor, alignment: .center)
        }
        CalendarStyle.wash.setFill(); NSBezierPath(roundedRect: NSRect(x: 16, y: 352, width: 312, height: 80), xRadius: 11, yRadius: 11).fill()
        let selected = model.selectedDate, info = model.lunarInfo(for: selected)
        let date = displayFormatter(usesEnglish ? "EEE, MMM d, yyyy" : "yyyy年M月d日 EEEE", zone: model.timeZone).string(from: selected)
        CalendarStyle.text(date, rect: NSRect(x: 28, y: 364, width: selectedSolarTerm == nil ? 288 : 204, height: 16), font: .systemFont(ofSize: 11, weight: .semibold), color: .labelColor)
        CalendarStyle.text(tr("农历", "Lunar") + " " + info.monthName + info.dayName + " · " + info.yearName + " · " + info.zodiac, rect: NSRect(x: 28, y: 387, width: 288, height: 14), font: .systemFont(ofSize: 10), color: .secondaryLabelColor)
        let record = ChinaHolidaySchedule.day(for: selected, calendar: model.solar)
        if let term = selectedSolarTerm {
            let badge = NSRect(x: 240, y: 363, width: 76, height: 17)
            CalendarStyle.term.withAlphaComponent(0.08).setFill(); NSBezierPath(roundedRect: badge, xRadius: 5, yRadius: 5).fill()
            CalendarStyle.text(tr("节气 · ", "Term · ") + term.name, rect: badge.insetBy(dx: 4, dy: 3), font: .systemFont(ofSize: 8, weight: .medium), color: CalendarStyle.term, alignment: .center)
        }
        CalendarStyle.text(selectedStatus, rect: NSRect(x: 28, y: 409, width: 288, height: 14), font: .systemFont(ofSize: 9), color: record?.kind == .work ? CalendarStyle.work : record != nil ? CalendarStyle.accent : .secondaryLabelColor)
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true; subviews.forEach { $0.needsDisplay = true } }
    @objc func previousMonth() { if model.moveMonth(-1) { refresh() } }
    @objc func nextMonth() { if model.moveMonth(1) { refresh() } }
    @objc func showToday() { if model.select(now()) { refresh() } }
    @objc private func closeCalendar() { window?.close() }
    @objc private func chooseDay(_ sender: CalendarDayButton) { if model.select(sender.date) { refresh(); window?.makeFirstResponder(self) } }
    @objc func showMonthPicker() {
        if let picker, picker.isShown { picker.performClose(nil); self.picker = nil; return }
        self.picker = nil
        let controller = CalendarMonthPicker(year: model.year, month: model.month)
        controller.onSelect = { [weak self] year, month in
            guard let self else { return }
            if self.model.setMonth(year: year, month: month) { self.refresh() }
            self.closePicker()
        }
        let picker = NSPopover(); picker.behavior = .transient; picker.appearance = effectiveAppearance
        picker.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        picker.contentViewController = controller; self.picker = picker
        picker.show(relativeTo: monthButton.bounds, of: monthButton, preferredEdge: .maxY)
    }
    func closePicker() { picker?.close(); picker = nil }
    override func keyDown(with event: NSEvent) {
        let delta: Int
        switch event.keyCode {
        case 123: delta = -1
        case 124: delta = 1
        case 125: delta = 7
        case 126: delta = -7
        case 116: previousMonth(); return
        case 121: nextMonth(); return
        case 115: showToday(); return
        case 53: if picker?.isShown == true { closePicker() } else { window?.close() }; return
        default: super.keyDown(with: event); return
        }
        if let date = model.solar.date(byAdding: .day, value: delta, to: model.selectedDate), model.select(date) { refresh() }
    }
}
