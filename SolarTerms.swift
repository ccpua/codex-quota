import Foundation

/// Published UTC+08:00 civil dates, rather than an approximate fixed-minute formula.
/// Looking up by the displayed civil date keeps China's calendar labels consistent
/// with the app's Gregorian/lunar day cells even when another display time zone is used.
enum SolarTerms {
    struct Term {
        let index: Int
        var name: String { SolarTerms.names[index] }
        var englishName: String { SolarTerms.englishNames[index] }
        var displayName: String { usesEnglish ? englishName + " (" + name + ")" : name }
    }
    struct Occurrence {
        let year: Int
        let month: Int
        let day: Int
        let term: Term
        var monthDay: String { "\(month)/\(day)" }
    }
    static let source = URL(string: "https://www.hko.gov.hk/tc/gts/time/conversion1_text.htm")!
    private static let names = ["小寒", "大寒", "立春", "雨水", "惊蛰", "春分", "清明", "谷雨", "立夏", "小满", "芒种", "夏至", "小暑", "大暑", "立秋", "处暑", "白露", "秋分", "寒露", "霜降", "立冬", "小雪", "大雪", "冬至"]
    private static let englishNames = ["Minor Cold", "Major Cold", "Beginning of Spring", "Rain Water", "Awakening of Insects", "Spring Equinox", "Clear and Bright", "Grain Rain", "Beginning of Summer", "Grain Full", "Grain in Ear", "Summer Solstice", "Minor Heat", "Major Heat", "Beginning of Autumn", "End of Heat", "White Dew", "Autumn Equinox", "Cold Dew", "Frost's Descent", "Beginning of Winter", "Minor Snow", "Major Snow", "Winter Solstice"]
    private static let records: [Int: Int] = {
        var result: [Int: Int] = [:]
        for (year, dates) in SolarTermTables.days {
            precondition(dates.count == 24)
            for (index, day) in dates.enumerated() { result[year * 10000 + (index / 2 + 1) * 100 + day] = index }
        }
        return result
    }()
    private static let sortedDates = records.keys.sorted()
    private static func key(_ date: Date, _ calendar: Calendar) -> Int {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
    }
    static func term(on date: Date, calendar: Calendar) -> Term? { records[key(date, calendar)].map { Term(index: $0) } }
    static func next(after date: Date, calendar: Calendar) -> Occurrence? {
        let current = key(date, calendar)
        guard let key = sortedDates.first(where: { $0 > current }), let index = records[key] else { return nil }
        return Occurrence(year: key / 10000, month: key / 100 % 100, day: key % 100, term: Term(index: index))
    }
}
