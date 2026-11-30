import AppKit

func runPerpetualCalendarTests() throws {
    let zone = TimeZone(identifier: "Asia/Shanghai")!
    var model = PerpetualCalendarModel(timeZone: zone)
    func date(_ year: Int, _ month: Int, _ day: Int) -> Date { model.date(year: year, month: month, day: day)! }
    precondition(model.date(year: 1900, month: 2, day: 29) == nil)
    precondition(model.date(year: 2000, month: 2, day: 29) != nil)
    precondition(model.date(year: 2100, month: 2, day: 29) == nil)
    model.select(date(2024, 1, 31)); model.moveMonth(1)
    precondition(model.year == 2024 && model.month == 2 && model.solar.component(.day, from: model.selectedDate) == 29)
    model.select(date(2025, 12, 31)); model.moveMonth(1)
    precondition(model.year == 2026 && model.month == 1)
    precondition(!model.setMonth(year: 1899, month: 12) && !model.setMonth(year: 2101, month: 1))
    model.setMonth(year: 1900, month: 1); precondition(!model.moveMonth(-1))
    model.setMonth(year: 2100, month: 12); precondition(!model.moveMonth(1))
    let newYear = model.lunarInfo(for: date(2024, 2, 10))
    precondition(newYear.month == 1 && newYear.day == 1 && !newYear.isLeap && newYear.yearName == "甲辰")
    precondition(model.festivals(for: date(2024, 2, 10)).contains(tr("春节", "Spring Festival")))
    precondition(model.festivals(for: date(2024, 2, 9)).contains(tr("除夕", "Lunar New Year's Eve")))
    precondition(model.festivals(for: date(2024, 9, 17)).contains(tr("中秋节", "Mid-Autumn")))
    precondition(CalendarLunarInfo(year: 40, month: 2, day: 1, isLeap: true).monthName == "闰二月")
    let leapDays = (0..<365).compactMap { model.solar.date(byAdding: .day, value: $0, to: date(2023, 1, 1)) }.filter { model.lunarInfo(for: $0).isLeap }
    precondition((29...30).contains(leapDays.count), "The lunar leap month must retain its leap-month flag")
    for testZone in [zone, TimeZone(identifier: "America/New_York")!] {
        var test = PerpetualCalendarModel(timeZone: testZone)
        for year in [1900, 2000, 2024, 2026, 2100] {
            for month in 1...12 {
                test.setMonth(year: year, month: month)
                let dates = test.gridDates
                precondition(dates.count == 42 && Set(dates).count == 42)
                precondition(test.solar.component(.weekday, from: dates[0]) == 2)
                precondition(dates.filter { test.solar.component(.year, from: $0) == year && test.solar.component(.month, from: $0) == month }.count == test.daysInMonth)
                for i in 1..<dates.count { precondition(test.solar.dateComponents([.day], from: dates[i - 1], to: dates[i]).day == 1) }
            }
        }
    }
    precondition(SolarTermTables.days.count == 201)
    for year in PerpetualCalendarModel.years {
        let terms = SolarTermTables.days[year]!
        precondition(terms.count == 24)
        for (index, day) in terms.enumerated() {
            let termDate = date(year, index / 2 + 1, day)
            precondition(model.solarTerm(for: termDate)?.index == index)
        }
    }
    precondition(model.solarTerm(for: date(1900, 1, 6))?.name == "小寒")
    precondition(model.solarTerm(for: date(2026, 2, 18))?.name == "雨水")
    precondition(model.solarTerm(for: date(2026, 4, 5))?.name == "清明")
    precondition(model.solarTerm(for: date(2026, 11, 7))?.name == "立冬")
    precondition(model.solarTerm(for: date(2026, 11, 22))?.name == "小雪")
    precondition(model.solarTerm(for: date(2026, 11, 17)) == nil)
    let nextTerm = SolarTerms.next(after: date(2026, 12, 31), calendar: model.solar)!
    precondition(nextTerm.year == 2027 && nextTerm.month == 1 && nextTerm.term.name == "小寒")
    var termModel = model
    termModel.select(date(2026, 2, 18))
    let termView = PerpetualCalendarView(model: termModel)
    let termCell = termView.days.first { termModel.solar.isDate($0.date, inSameDayAs: termModel.selectedDate) }!
    precondition(termCell.subtitle == "雨水" && termCell.holiday?.kind == .rest)
    precondition(termView.selectedSolarTerm?.name == "雨水" && termView.selectedStatus.contains("2/15"))
    termModel.select(date(2026, 11, 17)); termView.replaceModel(termModel)
    precondition(termView.selectedStatus.contains("小雪") && termView.selectedStatus.contains("11/22"))
    let expectedWork: [Int: Set<Int>] = [
        2024: [20240204, 20240218, 20240407, 20240428, 20240511, 20240914, 20240929, 20241012],
        2025: [20250126, 20250208, 20250427, 20250928, 20251011],
        2026: [20260104, 20260214, 20260228, 20260509, 20260920, 20261010],
        2027: [20270131, 20270214, 20270508, 20270926, 20271009]
    ]
    for (year, restCount) in [(2024, 32), (2025, 28), (2026, 33), (2027, 29)] {
        let records = ChinaHolidaySchedule.days.filter { $0.value.sourceYear == year }
        precondition(records.filter { $0.value.kind == .rest }.count == restCount)
        precondition(Set(records.filter { $0.value.kind == .work }.map(\.key)) == expectedWork[year]!)
        for (key, record) in records where record.kind == .work {
            let d = date(key / 10000, key / 100 % 100, key % 100)
            precondition(model.solar.isDateInWeekend(d))
        }
    }
    precondition(ChinaHolidaySchedule.day(20260215)?.kind == .rest && ChinaHolidaySchedule.day(20260223)?.count == 9)
    precondition(ChinaHolidaySchedule.day(20260214)?.kind == .work && ChinaHolidaySchedule.day(20260228)?.kind == .work)
    precondition(ChinaHolidaySchedule.day(20260224) == nil && ChinaHolidaySchedule.day(20240209) == nil)
    precondition(ChinaHolidaySchedule.day(20270508)?.kind == .work && ChinaHolidaySchedule.day(20270609)?.count == 1)
    precondition(ChinaHolidaySchedule.sources[2028] == nil && ChinaHolidaySchedule.day(20281001) == nil)
    precondition(ChinaHolidaySchedule.day(20231231)?.sourceYear == 2024)
    let picker = CalendarMonthPicker(year: 2026, month: 11)
    picker.previousYear(); precondition(picker.year == 2025)
    picker.nextYear(); precondition(picker.year == 2026)
    var chosen: (Int, Int)?
    picker.onSelect = { chosen = ($0, $1) }
    picker.view.subviews.compactMap { $0 as? NSButton }.first { $0.tag == 3 }!.performClick(nil)
    precondition(chosen?.0 == 2026 && chosen?.1 == 3)
    let fixedToday = date(2026, 11, 17)
    model.select(fixedToday)
    let view = PerpetualCalendarView(model: model, now: { fixedToday })
    precondition(view.days.count == 42 && view.days.filter(\.selectedDay).count == 1 && view.days.filter(\.today).count == 1)
    view.nextMonth(); precondition(view.model.month == 12)
    view.nextMonth(); precondition(view.model.year == 2027 && view.model.month == 1)
    view.showToday(); precondition(view.model.month == 11 && view.model.year == 2026)
    let outside = view.days.first { !$0.inMonth && $0.isEnabled }!
    outside.performClick(nil)
    precondition(view.model.solar.isDate(view.model.selectedDate, inSameDayAs: outside.date))
    view.showToday()
    let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 124)!
    view.keyDown(with: key); precondition(view.model.solar.component(.day, from: view.model.selectedDate) == 18)
    let directory = URL(fileURLWithPath: "/private/tmp/codex-calendar-previews")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for theme in [NSAppearance.Name.aqua, .darkAqua] {
        let controller = CalendarMonthPicker(year: 2026, month: 2)
        let host = NSPanel(contentRect: controller.view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false; host.contentView = controller.view
        let appearance = NSAppearance(named: theme)!
        host.appearance = appearance; controller.view.appearance = appearance
        for child in controller.view.subviews { precondition(controller.view.bounds.contains(child.frame), "Month picker content must fit") }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 496, pixelsHigh: 496, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = controller.view.bounds.size
        appearance.performAsCurrentDrawingAppearance { controller.view.cacheDisplay(in: controller.view.bounds, to: rep) }
        try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("picker" + (theme == .aqua ? "-light" : "-dark") + (usesEnglish ? "-en" : "-zh") + ".png"))
        host.orderOut(nil)
    }
    for (name, year, month, day) in [("today", 2026, 11, 17), ("solar-winter", 2026, 11, 7), ("solar-snow", 2026, 11, 22), ("solar-holiday", 2026, 2, 18), ("spring-2026", 2026, 2, 17), ("workday", 2026, 2, 14), ("spring-2027", 2027, 2, 5), ("national", 2026, 10, 1), ("new-year", 2024, 2, 10), ("leap-year", 2000, 2, 29), ("first", 1900, 1, 1), ("last", 2100, 12, 31)] {
        model.select(date(year, month, day))
        for theme in [NSAppearance.Name.aqua, .darkAqua] {
            let candidate = PerpetualCalendarView(model: model, now: { fixedToday })
            let panel = NSPanel(contentRect: candidate.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false; panel.contentView = candidate
            let appearance = NSAppearance(named: theme)!
            panel.appearance = appearance; candidate.appearance = appearance
            candidate.layoutSubtreeIfNeeded()
            for child in candidate.subviews { precondition(candidate.bounds.contains(child.frame), "Calendar subview out of bounds: \(child.frame)") }
            precondition(candidate.days.count == 42 && candidate.days.filter(\.selectedDay).count == 1)
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(candidate.bounds.width) * 2, pixelsHigh: Int(candidate.bounds.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = candidate.bounds.size
            appearance.performAsCurrentDrawingAppearance { candidate.cacheDisplay(in: candidate.bounds, to: rep) }
            try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name + (theme == .aqua ? "-light" : "-dark") + (usesEnglish ? "-en" : "-zh") + ".png"))
            panel.orderOut(nil)
        }
    }
    let controller = PerpetualCalendarController()
    controller.show(); let panel = controller.panel!
    controller.show(); precondition(controller.panel === panel)
    controller.calendarView!.showMonthPicker()
    controller.calendarView!.closePicker()
    controller.calendarView!.showMonthPicker()
    controller.calendarView!.closePicker()
    panel.close(); precondition(controller.panel == nil && controller.calendarView == nil)
    controller.toggle(); precondition(controller.panel?.isVisible == true)
    controller.calendarView!.showMonthPicker()
    controller.toggle(); precondition(controller.panel == nil && controller.calendarView == nil)
    controller.toggle(); precondition(controller.panel?.isVisible == true)
    controller.close()
    print("Passed: 1900–2100 solar terms in cells/details, official 2024–2027 holiday/workday schedules, compact layout, month picker, lunar New Year/festivals, leap years, 1900–2100 bounds, DST month grids, month/year navigation, date buttons, keyboard input and window lifecycle. Previews: \(directory.path)")
}
