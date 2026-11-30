import Foundation

/// Nationwide mainland-China holiday spans and compensatory workdays, transcribed from
/// the State Council General Office's annual notices. Never infer schedules for other years.
enum ChinaHolidaySchedule {
    enum Kind { case rest, work }
    enum Festival {
        case newYear, spring, qingming, labour, dragonBoat, midAutumn, national, nationalAndMidAutumn
        var label: String {
            switch self {
            case .newYear: return tr("元旦", "New Year")
            case .spring: return tr("春节", "Spring Festival")
            case .qingming: return tr("清明节", "Qingming")
            case .labour: return tr("劳动节", "Labour Day")
            case .dragonBoat: return tr("端午节", "Dragon Boat")
            case .midAutumn: return tr("中秋节", "Mid-Autumn")
            case .national: return tr("国庆节", "National Day")
            case .nationalAndMidAutumn: return tr("国庆·中秋", "National / Mid-Autumn")
            }
        }
    }
    struct Day {
        let kind: Kind
        let festival: Festival
        let start: Int
        let end: Int
        let count: Int
        let sourceYear: Int
        var summary: String {
            if kind == .work { return festival.label + tr("调休上班", " make-up workday") }
            let first = "\(start / 100 % 100)/\(start % 100)"
            let range = start == end ? first : first + "–\(end / 100 % 100)/\(end % 100)"
            return festival.label + " · " + range + " · " + tr("\(count)天", count == 1 ? "1 day" : "\(count) days")
        }
    }
    static let sources: [Int: URL] = [
        2024: URL(string: "https://app.www.gov.cn/govdata/gov/202310/25/508678/article.html")!,
        2025: URL(string: "https://www.gov.cn/zhengce/content/202411/content_6986382.htm")!,
        2026: URL(string: "https://www.beijing.gov.cn/zhengce/zhengcefagui/202511/t20251104_4258873.html")!,
        2027: URL(string: "https://chinajob.mohrss.gov.cn/h5/c/2026-11-09/635850.shtml")!
    ]
    static func day(for date: Date, calendar: Calendar) -> Day? {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return days[(c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)]
    }
    static func day(_ key: Int) -> Day? { days[key] }
    static let days: [Int: Day] = {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func date(_ key: Int) -> Date { calendar.date(from: DateComponents(year: key / 10000, month: key / 100 % 100, day: key % 100, hour: 12))! }
        var result: [Int: Day] = [:]
        func rest(_ year: Int, _ festival: Festival, _ start: Int, _ end: Int) {
            let first = date(start), last = date(end)
            let count = calendar.dateComponents([.day], from: first, to: last).day! + 1
            for offset in 0..<count {
                let current = calendar.date(byAdding: .day, value: offset, to: first)!
                let parts = calendar.dateComponents([.year, .month, .day], from: current)
                let key = parts.year! * 10000 + parts.month! * 100 + parts.day!
                precondition(result[key] == nil, "Overlapping holiday records")
                result[key] = Day(kind: .rest, festival: festival, start: start, end: end, count: count, sourceYear: year)
            }
        }
        func work(_ year: Int, _ festival: Festival, _ keys: [Int]) {
            for key in keys {
                precondition(result[key] == nil, "Workday overlaps a holiday")
                result[key] = Day(kind: .work, festival: festival, start: key, end: key, count: 1, sourceYear: year)
            }
        }
        rest(2024, .newYear, 20231230, 20240101)
        rest(2024, .spring, 20240210, 20240217); work(2024, .spring, [20240204, 20240218])
        rest(2024, .qingming, 20240404, 20240406); work(2024, .qingming, [20240407])
        rest(2024, .labour, 20240501, 20240505); work(2024, .labour, [20240428, 20240511])
        rest(2024, .dragonBoat, 20240608, 20240610)
        rest(2024, .midAutumn, 20240915, 20240917); work(2024, .midAutumn, [20240914])
        rest(2024, .national, 20241001, 20241007); work(2024, .national, [20240929, 20241012])
        rest(2025, .newYear, 20250101, 20250101)
        rest(2025, .spring, 20250128, 20250204); work(2025, .spring, [20250126, 20250208])
        rest(2025, .qingming, 20250404, 20250406)
        rest(2025, .labour, 20250501, 20250505); work(2025, .labour, [20250427])
        rest(2025, .dragonBoat, 20250531, 20250602)
        rest(2025, .nationalAndMidAutumn, 20251001, 20251008); work(2025, .nationalAndMidAutumn, [20250928, 20251011])
        rest(2026, .newYear, 20260101, 20260103); work(2026, .newYear, [20260104])
        rest(2026, .spring, 20260215, 20260223); work(2026, .spring, [20260214, 20260228])
        rest(2026, .qingming, 20260404, 20260406)
        rest(2026, .labour, 20260501, 20260505); work(2026, .labour, [20260509])
        rest(2026, .dragonBoat, 20260619, 20260621)
        rest(2026, .midAutumn, 20260925, 20260927)
        rest(2026, .national, 20261001, 20261007); work(2026, .national, [20260920, 20261010])
        rest(2027, .newYear, 20270101, 20270103)
        rest(2027, .spring, 20270205, 20270213); work(2027, .spring, [20270131, 20270214])
        rest(2027, .qingming, 20270403, 20270405)
        rest(2027, .labour, 20270501, 20270505); work(2027, .labour, [20270508])
        rest(2027, .dragonBoat, 20270609, 20270609)
        rest(2027, .midAutumn, 20270915, 20270915)
        rest(2027, .national, 20271001, 20271007); work(2027, .national, [20270926, 20271009])
        return result
    }()
}
