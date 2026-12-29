import Foundation

public struct LunarDate: Equatable {
    public let year: Int
    public let cycleYear: Int
    public let month: Int
    public let day: Int
    public let isLeapMonth: Bool
    public var yearName: String { CalendarEngine.stems[(cycleYear - 1) % 10] + CalendarEngine.branches[(cycleYear - 1) % 12] }
    public var animal: String { CalendarEngine.animals[(cycleYear - 1) % 12] }
    public var monthName: String { (isLeapMonth ? "闰" : "") + ["正", "二", "三", "四", "五", "六", "七", "八", "九", "十", "冬", "腊"][month - 1] + "月" }
    public var dayName: String { Self.dayName(day) }
    public static func dayName(_ day: Int) -> String {
        guard (1...30).contains(day) else { return "" }
        if day == 10 { return "初十" }; if day == 20 { return "二十" }; if day == 30 { return "三十" }
        return ["初", "十", "廿"][min(2, (day - 1) / 10)] + ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十"][(day - 1) % 10]
    }
    public var short: String { day == 1 ? monthName : dayName }
}

public struct YearProgress {
    public let start: Date
    public let end: Date
    public let day: Int
    public let total: Int
    public let fraction: Double
    public var remaining: Int { total - day }
}

public struct Zodiac: Equatable {
    public let index: Int
    public let name: String
    public let start: Date
    public let day: Int
}

public struct CalendarEngine {
    public static let supportedYears = 1901...2100
    public static let stems = Array("甲乙丙丁戊己庚辛壬癸").map(String.init)
    public static let branches = Array("子丑寅卯辰巳午未申酉戌亥").map(String.init)
    public static let animals = Array("鼠牛虎兔龙蛇马羊猴鸡狗猪").map(String.init)
    public var calendar: Calendar
    public var chinese: Calendar
    public init(timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai")!) {
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.firstWeekday = 2
        chinese = Calendar(identifier: .chinese)
        chinese.timeZone = timeZone
    }
    public func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, minute: Int = 0, second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
    }
    public var supportedDates: ClosedRange<Date> {
        date(Self.supportedYears.lowerBound, 1, 1, hour: 0)...date(Self.supportedYears.upperBound, 12, 31, hour: 23, minute: 59, second: 59)
    }
    public func key(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year,.month,.day],from:date)
        let year = parts.year!, month = parts.month!, day = parts.day!
        // Keys are persisted as ASCII in notes and holiday records. Avoid a format
        // string for every date in a grid or a long calculation.
        let prefix = year >= 1000 ? String(year) : String(format:"%04d",year)
        return prefix + (month < 10 ? "-0" : "-") + String(month) + (day < 10 ? "-0" : "-") + String(day)
    }
    /// The grid and note headings use fixed Chinese text, regardless of the first column in the week.
    public func dayTitle(_ date: Date,includingYear: Bool = true) -> String {
        let parts = calendar.dateComponents([.year,.month,.day,.weekday],from:date)
        let year = includingYear ? "\(parts.year!)年" : ""
        let weekday = CalendarMetrics.weekdayTitles(mondayFirst:false)[parts.weekday! - 1]
        return "\(year)\(parts.month!)月\(parts.day!)日 星期\(weekday)"
    }
    public func supportedDate(from text: String) -> Date? {
        let input = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard input.utf8.count == 10 else { return nil }
        let parts = input.split(separator:"-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              Self.supportedYears.contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        let candidate = date(year,month,day)
        // Calendar normalizes dates such as February 30; require a canonical round trip.
        return key(candidate) == input ? calendar.startOfDay(for:candidate) : nil
    }
    private static let dayNumbers = Dictionary(uniqueKeysWithValues:(1...99).map { (DateFormats.chineseNumber($0),$0) })

    /// Shared by seasons and scheduled breaks. A nil day means the final day.
    static func periodDay(_ input: String) -> (name: String,day: Int?)? {
        guard input.hasSuffix("天") else { return nil }
        let stem: Substring
        let requested: Int?
        if input.hasSuffix("最后一天") {
            stem = input.dropLast(4)
            requested = nil
        } else {
            guard let marker = input.firstIndex(of:"第") else { return nil }
            stem = input[..<marker]
            let number = input[marker...].dropFirst().dropLast()
            if let value = dayNumbers[String(number)] {
                requested = value
            } else {
                guard (1...2).contains(number.count), number.allSatisfy({ $0.isASCII && $0.isNumber }),
                      let day = Int(number), String(day) == number else { return nil }
                requested = day
            }
        }
        guard stem.last?.isWhitespace == false else { return nil }
        return (String(stem),requested)
    }

    // Seasons, festivals and breaks accept an optional four-digit year before the name.
    static func calendarName(_ text: String) -> (year: Int?,name: String)? {
        let input = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (6...16).contains(input.utf8.count) else { return nil }
        if (2...3).contains(input.count) { return (nil,input) }
        let prefix = input.prefix(4), name = input.dropFirst(5)
        guard input.dropFirst(4).first == "年", prefix.allSatisfy({ $0.isASCII && $0.isNumber }),
              (2...3).contains(name.count), let year = Int(prefix) else { return nil }
        return (year,String(name))
    }
    private static let weekdayIndex: [Character:Int] = ["一":0,"二":1,"三":2,"四":3,"五":4,"六":5,"日":6,"天":6]
    /// Named weeks always run Monday–Sunday. "下一个周五" is the next
    /// occurrence, which can be earlier than Friday of next week ("下周五").
    private func weekdayOffset(_ text: String,from now: Date) -> Int? {
        guard let last = text.last, let weekday = Self.weekdayIndex[last] else { return nil }
        var prefix = text.dropLast()
        if prefix.hasSuffix("星期") { prefix = prefix.dropLast(2) }
        else if prefix.hasSuffix("周") { prefix = prefix.dropLast() }
        else { return nil }
        let today = (calendar.component(.weekday,from:now) + 5) % 7
        let delta = weekday - today
        switch prefix {
        case "", "本", "这": return delta
        case "上": return delta - 7
        case "下": return delta + 7
        case "下下": return delta + 14
        case "下个", "下一个": return delta > 0 ? delta : delta + 7
        default: return nil
        }
    }

    /// The longest supported input is a copied civil date with a time or weekday.
    /// Reject a long paste once, before searching for each kind of date name in the string.
    public static func boundedJumpQuery(_ text: String) -> String? {
        let limit = 48
        if text.utf8.count <= limit { return text }
        let trimmed = text.trimmingCharacters(in:.whitespacesAndNewlines)
        return trimmed.utf8.count <= limit ? trimmed : nil
    }

    // Only interactive input accepts shorthand. Stored note and holiday keys remain strict.
    public func jumpDate(from text: String,now: Date = Date()) -> Date? {
        guard let input = Self.boundedJumpQuery(text)?.trimmingCharacters(in:.whitespacesAndNewlines),
              !input.isEmpty else { return nil }
        if input.contains("年") || input.contains(" ") { return copiedDate(input) }
        func relative(_ days: Int) -> Date? {
            guard (-73_050...73_050).contains(days) else { return nil }
            let result = calendar.startOfDay(for:addingDays(days,to:now))
            return supportedDates.contains(result) ? result : nil
        }
        if let offset = ["昨天":-1,"今天":0,"明天":1,"后天":2][input] { return relative(offset) }
        if let offset = weekdayOffset(input,from:now) { return relative(offset) }
        guard input.utf8.count <= 16 else { return nil }
        if input.first == "+" || input.first == "-" { return Int(input).flatMap(relative) }
        if input.count == 8, input.allSatisfy({ $0.isASCII && $0.isNumber }) {
            return supportedDate(from:"\(input.prefix(4))-\(input.dropFirst(4).prefix(2))-\(input.suffix(2))")
        }
        guard let separator = input.first(where:{ "-/.".contains($0) }) else { return nil }
        let parts = input.split(separator:separator,omittingEmptySubsequences:false)
        guard (2...3).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              parts.suffix(2).allSatisfy({ $0.count <= 2 }),
              parts.count == 2 || parts[0].count == 4 else { return nil }
        let year = parts.count == 2 ? calendar.component(.year,from:now) : Int(parts[0])!
        return supportedDate(from:String(format:"%04d-%02d-%02d",year,Int(parts[parts.count-2])!,Int(parts.last!)!))
    }
    // The copy menu includes full dates with a time or weekday. Validate that suffix
    // before dropping it so contradictory text cannot silently select a different day.
    private func copiedDate(_ input: String) -> Date? {
        var source = input[...]
        var weekday: Substring?
        if let space = input.lastIndex(of:" ") {
            let suffix = input[input.index(after:space)...]
            if suffix.hasPrefix("星期") || suffix.contains(":") {
                if suffix.hasPrefix("星期") { weekday = suffix }
                else if suffix.wholeMatch(of:#/(?:[01][0-9]|2[0-3]):[0-5][0-9](?::[0-5][0-9])?/#) == nil { return nil }
                source = input[..<space]
            }
        }
        let key: String
        if let match = source.wholeMatch(of:#/([0-9]{4}) *年 *([0-9]{1,2}) *月 *([0-9]{1,2}) *日/#) {
            key = String(format:"%04d-%02d-%02d",Int(match.1)!,Int(match.2)!,Int(match.3)!)
        } else {
            guard !source.contains("-") || !source.contains("/") else { return nil }
            key = source.replacingOccurrences(of:"/",with:"-")
        }
        guard let date = supportedDate(from:key) else { return nil }
        if let weekday, !dayTitle(date).hasSuffix(" " + weekday) { return nil }
        return date
    }
    // Templates reuse a small set of display formats every second. Never lend these
    // instances to parsers, and keep different calendars (including time zones) separate.
    private struct DisplayFormat: Hashable {
        let calendar: Calendar
        let pattern: String
    }
    private static let displayLock = NSLock()
    private static var displayFormats: [DisplayFormat:DateFormatter] = [:]

    public func format(_ date: Date, _ pattern: String) -> String {
        let key = DisplayFormat(calendar:calendar,pattern:pattern)
        let display = Self.displayLock.withLock {
            if let known = Self.displayFormats[key] { return known }
            let fresh = formatter(pattern)
            if Self.displayFormats.count >= 32 { Self.displayFormats.removeAll(keepingCapacity:true) }
            Self.displayFormats[key] = fresh
            return fresh
        }
        return display.string(from:date)
    }
    func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "zh_CN"); f.dateFormat = pattern
        return f
    }
    public func lunar(_ date: Date) -> LunarDate {
        let c = chinese.dateComponents([.year, .month, .day], from: date)
        // Only January and February can precede the current year's Chinese New Year.
        let civil = calendar.dateComponents([.year,.month],from:date)
        let year = civil.month! <= 2 ? calendar.component(.year,from:chinese.dateInterval(of:.year,for:date)!.start) : civil.year!
        // Some Foundation releases start a month at day 0 (e.g. 2057-09-28).
        // Check the day before the reported first so the entire month stays in sync.
        let day = c.day!
        let startsAtZero = chinese.component(.day,from:addingDays(-day,to:date)) == 0
        return LunarDate(year:year,cycleYear:c.year!,month:c.month!,day:startsAtZero ? day + 1 : day,
                         isLeapMonth:c.isLeapMonth ?? false)
    }
    public func days(from: Date, to: Date) -> Int {
        // Apply each instant's own offset before counting dates. A local day can start
        // at 01:00, so a whole-day duration between two day starts can be one short.
        let zone = calendar.timeZone
        func localDay(_ date: Date) -> Int {
            let localSeconds = date.timeIntervalSinceReferenceDate + Double(zone.secondsFromGMT(for:date))
            return Int(floor(localSeconds / 86_400))
        }
        return localDay(to) - localDay(from)
    }
    public func addingDays(_ n: Int, to date: Date) -> Date { calendar.date(byAdding: .day, value: n, to: date)! }
    public func monthDays(_ month: Date, mondayFirst: Bool = true) -> [Date] {
        let first = calendar.dateInterval(of: .month, for: month)!.start
        let offset = (calendar.component(.weekday, from: first) - (mondayFirst ? 2 : 1) + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: month)!.count
        let cells = ((offset + count + 6) / 7) * 7
        return (0..<cells).map { calendar.startOfDay(for:addingDays($0 - offset,to:first)) }
    }
    public func progressForDay(_ date: Date, lunar: Bool, now: Date = Date()) -> YearProgress {
        let instant = calendar.isDate(date,inSameDayAs:now) ? now : calendar.startOfDay(for:date)
        return progress(instant,lunar:lunar)
    }
    public func progress(_ date: Date, lunar: Bool) -> YearProgress {
        let c = lunar ? chinese : calendar
        let interval = c.dateInterval(of: .year, for: date)!
        let total = days(from: interval.start, to: interval.end)
        return YearProgress(start: interval.start, end: interval.end, day: days(from: interval.start, to: date) + 1, total: total, fraction: max(0, min(1, date.timeIntervalSince(interval.start) / interval.duration)))
    }
    public func week(_ date: Date, iso: Bool) -> (year: Int, week: Int) {
        var c = calendar; c.firstWeekday = 2; c.minimumDaysInFirstWeek = iso ? 4 : 1
        if iso { return (c.component(.yearForWeekOfYear, from: date), c.component(.weekOfYear, from: date)) }
        let start = calendar.dateInterval(of: .year, for: date)!.start
        let offset = (calendar.component(.weekday, from: start) + 5) % 7
        return (calendar.component(.year, from: date), (days(from: start, to: date) + offset) / 7 + 1)
    }
    public func zodiac(_ date: Date) -> Zodiac {
        let names = ["摩羯座", "水瓶座", "双鱼座", "白羊座", "金牛座", "双子座", "巨蟹座", "狮子座", "处女座", "天秤座", "天蝎座", "射手座"]
        let boundaries = [(1,20),(2,19),(3,21),(4,20),(5,21),(6,22),(7,23),(8,23),(9,23),(10,23),(11,23),(12,22)]
        let y = calendar.component(.year, from: date)
        let day = calendar.startOfDay(for: date)
        var index = 0; var start = self.date(y - 1, 12, 22, hour: 0)
        for (i, bound) in boundaries.enumerated() {
            let candidate = self.date(y, bound.0, bound.1, hour: 0)
            if day >= candidate { index = (i + 1) % 12; start = candidate }
        }
        return Zodiac(index: index, name: names[index], start: start, day: days(from: start, to: date) + 1)
    }
    // 96-ke convention: a two-hour branch contains eight 15-minute intervals.
    public func traditionalTime(_ date: Date, detailed: Bool = true) -> String {
        let h = calendar.component(.hour, from: date), m = calendar.component(.minute, from: date)
        let branch = Self.branches[((h + 1) / 2) % 12]
        guard detailed else { return branch + "时" }
        let elapsed = ((h + 1) % 2) * 60 + m
        return branch + "时" + ["初刻", "一刻", "二刻", "三刻", "四刻", "五刻", "六刻", "七刻"][elapsed / 15]
    }
    // Zero-based from a known 甲子 day. Both 干支 and 三伏 change at local midnight.
    func dayCycleIndex(_ date: Date) -> Int {
        let delta = days(from: self.date(2000, 1, 7), to: date)
        return (delta % 60 + 60) % 60
    }
    public func stemDay(_ date: Date) -> String {
        let n = dayCycleIndex(date)
        return Self.stems[n % 10] + Self.branches[n % 12] + "日"
    }
    public func stemMonth(_ date: Date) -> String {
        // Solar months change at the twelve jie terms, independent of lunar month boundaries.
        let y = calendar.component(.year, from: date)
        let terms = SolarTerms.events(year: y - 1, engine: self) + SolarTerms.events(year: y, engine: self)
        let jie = terms.filter { $0.index % 2 == 0 && $0.date <= date }.last!
        let monthBranch = (jie.index / 2 + 1) % 12
        let spring = SolarTerms.events(year: y, engine: self)[2].date
        let solarYear = date < spring ? y - 1 : y
        let yearStem = ((solarYear - 4) % 10 + 10) % 10
        let offset = (monthBranch - 2 + 12) % 12
        let stem = ((yearStem % 5) * 2 + 2 + offset) % 10
        return Self.stems[stem] + Self.branches[monthBranch] + "月"
    }
}
