import Foundation

public struct SolarTerm: Identifiable, Equatable {
    public let index: Int
    public let date: Date
    public var id: Date { date }
    public var name: String { SolarTerms.names[index] }

    public func localTime(engine: CalendarEngine) -> String { engine.eventTime(date) }
}

extension CalendarEngine {
    // Keep a late 23:59 on its actual civil date when displaying rounded minutes.
    func eventTime(_ date: Date) -> String {
        let rounded = date.addingTimeInterval(30)
        let display = calendar.isDate(rounded,inSameDayAs:date) ? rounded : date
        let clock = calendar.dateComponents([.hour,.minute],from:display)
        return String(format:"%02d:%02d",clock.hour!,clock.minute!)
    }
}

public enum SolarTerms {
    public static let names = ["小寒","大寒","立春","雨水","惊蛰","春分","清明","谷雨","立夏","小满","芒种","夏至","小暑","大暑","立秋","处暑","白露","秋分","寒露","霜降","立冬","小雪","大雪","冬至"]
    // All supported years, including the adjacent years needed at the boundaries.
    // Convert absolute instants once. The caller's calendar determines the civil day.
    private static let ephemeris = SolarTermEphemeris.unixSeconds.map { year in
        year.enumerated().map { SolarTerm(index:$0.offset,date:Date(timeIntervalSince1970:TimeInterval($0.element))) }
    }

    // Low-order Meeus/NOAA approximation for requests outside the offline ephemeris.
    public static func longitude(_ date: Date) -> Double {
        let jd = date.timeIntervalSince1970 / 86400 + 2440587.5
        let t = (jd - 2451545) / 36525
        let mean = 280.46646 + t * (36000.76983 + 0.0003032 * t)
        let anomaly = (357.52911 + t * (35999.05029 - 0.0001537 * t)) * .pi / 180
        let equation = sin(anomaly) * (1.914602 - t * (0.004817 + 0.000014 * t)) + sin(2 * anomaly) * (0.019993 - 0.000101 * t) + sin(3 * anomaly) * 0.000289
        let omega = (125.04 - 1934.136 * t) * .pi / 180
        let value = mean + equation - 0.00569 - 0.00478 * sin(omega)
        return (value.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    }
    public static func events(year: Int, engine: CalendarEngine = CalendarEngine()) -> [SolarTerm] {
        let firstYear = SolarTermEphemeris.firstYear
        if year >= firstYear, year < firstYear + ephemeris.count { return ephemeris[year - firstYear] }
        return (0..<24).map { i -> SolarTerm in
            let target = Double((285 + i * 15) % 360)
            let month = i / 2 + 1
            var low = engine.date(year, month, i % 2 == 0 ? 1 : 15, hour: 0).timeIntervalSince1970
            var high = low + 12 * 86400
            for _ in 0..<40 {
                let mid = (low + high) / 2
                let angle = longitude(Date(timeIntervalSince1970: mid))
                let delta = (angle - target + 540).truncatingRemainder(dividingBy: 360) - 180
                if delta < 0 { low = mid } else { high = mid }
            }
            return SolarTerm(index: i, date: Date(timeIntervalSince1970: (low + high) / 2))
        }
    }
    public static func surrounding(_ date: Date, engine: CalendarEngine) -> (current: SolarTerm, next: SolarTerm) {
        let year = engine.calendar.component(.year, from: date)
        let terms = events(year:year,engine:engine)
        // A term takes effect at the start of its local day. Compare its instant
        // against tomorrow's boundary once, even on a 23- or 25-hour day.
        let tomorrow = engine.calendar.dateInterval(of:.day,for:date)!.end
        let index = terms.firstIndex { $0.date >= tomorrow } ?? terms.endIndex
        let current = index == 0 ? events(year:year - 1,engine:engine).last! : terms[index - 1]
        let next = index == terms.endIndex ? events(year:year + 1,engine:engine).first! : terms[index]
        return (current,next)
    }
    public static func on(_ date: Date, engine: CalendarEngine) -> SolarTerm? {
        let year = engine.calendar.component(.year,from:date)
        let day = engine.calendar.dateInterval(of:.day,for:date)!
        return events(year:year,engine:engine).first { $0.date >= day.start && $0.date < day.end }
    }
}

public struct SeasonPeriod: Equatable {
    public let name: String
    public let start: Date
    public let end: Date
    public let duration: Int

    fileprivate init(name: String,start: Date,duration: Int,engine: CalendarEngine) {
        self.name = name
        self.start = start
        self.duration = duration
        end = engine.addingDays(duration - 1,to:start)
    }
}

public enum SeasonKind: String, Hashable {
    case winterNine = "数九", sanFu = "三伏"

    public var supportedYears: ClosedRange<Int> {
        let years = CalendarEngine.supportedYears
        return self == .winterNine ? (years.lowerBound - 1)...years.upperBound : years
    }

    /// Prefer the active season, then the first one that has not started yet.
    /// Only March and August can contain the final day of either season.
    public static func preferred(on date: Date,engine: CalendarEngine) -> SeasonKind {
        switch engine.calendar.component(.month,from:date) {
        case 3: return WinterNine(date:date,engine:engine) == nil ? .sanFu : .winterNine
        case 4...7: return .sanFu
        case 8: return SanFu(date:date,engine:engine) == nil ? .winterNine : .sanFu
        default: return .winterNine
        }
    }

    public func year(for reference: Date,engine: CalendarEngine) -> Int {
        let year = engine.calendar.component(.year,from:reference)
        if self == .winterNine, engine.calendar.component(.month,from:reference) <= 3,
           WinterNine(date:reference,engine:engine) != nil { return year - 1 }
        return year
    }

    /// Both endpoints are inclusive local dates. Winter schedules belong to the solstice year.
    public func periods(year: Int,engine: CalendarEngine) -> [SeasonPeriod] {
        guard supportedYears.contains(year) else { return [] }
        switch self {
        case .winterNine:
            let start = engine.calendar.startOfDay(for:WinterNine.solstice(year:year,engine:engine))
            let duration = WinterNine.duration
            return WinterNine.names.enumerated().map { index, name in
                SeasonPeriod(name:name,start:engine.addingDays(index * duration,to:start),duration:duration,engine:engine)
            }
        case .sanFu:
            let schedule = SanFuSchedule(year:year,engine:engine)
            return [schedule.first,schedule.middle,schedule.last].map { phase in
                SeasonPeriod(name:phase.name,start:engine.addingDays(phase.offset,to:schedule.start),
                             duration:phase.duration,engine:engine)
            }
        }
    }
}

extension CalendarEngine {
    /// Resolve an interactive name against the calendar being browsed. Explicit winter
    /// years always refer to the solstice, even when the chosen period starts in January.
    public func seasonalJump(from text: String,reference: Date) -> (date: Date,label: String)? {
        guard let (explicitYear,name) = Self.calendarName(text), name.count == 2 else { return nil }
        let year = explicitYear ?? referenceYear(for:name,on:reference)
        return seasonalJump(named:name,in:year)
    }

    /// Resolve a whole season independently of a named segment or a day within it.
    public func seasonSpan(from text: String,reference: Date,now: Date) -> SeasonPeriod? {
        guard let bounded = Self.boundedJumpQuery(text) else { return nil }
        let input = bounded.trimmingCharacters(in:.whitespacesAndNewlines)
        guard input.hasSuffix("数九") || input.hasSuffix("三伏") || input.hasSuffix("三伏天") else { return nil }
        let prefix = ["下一个","下个","下次"].first(where:input.hasPrefix)
        let stem = String(input.dropFirst(prefix?.count ?? 0))
        guard let (explicit,name) = Self.calendarName(stem),
              let kind = SeasonKind(rawValue:name == "三伏天" ? "三伏" : name) else { return nil }
        let year: Int
        if let prefix {
            let firstName = kind == .winterNine ? "一九" : "初伏"
            guard explicit == nil, let start = nextNamedDate(from:prefix + firstName,now:now) else { return nil }
            year = calendar.component(.year,from:start.date)
        } else {
            year = explicit ?? kind.year(for:reference,engine:self)
        }
        let periods = kind.periods(year:year,engine:self)
        guard let first = periods.first else { return nil }
        return SeasonPeriod(name:kind.rawValue,start:first.start,duration:periods.reduce(0) { $0 + $1.duration },engine:self)
    }

    /// A complete day query is distinct from a request for a period's first day.
    /// In 1901 the requested day can be supported even if the period starts in 1900.
    public enum SeasonDayLookup: Equatable {
        case match(date: Date,label: String)
        case invalidDay(period: String,duration: Int)
    }

    public func seasonDayJump(from text: String,reference: Date) -> SeasonDayLookup? {
        guard text.contains("第") || text.contains("最后一天") else { return nil }
        let input = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard input.utf8.count <= 31, let (stem,requested) = Self.periodDay(input),
              let (explicitYear,inputName) = Self.calendarName(stem) else { return nil }
        let name = inputName == "三伏天" ? "三伏" : inputName
        let year: Int, periods: [SeasonPeriod], label: String
        if let kind = SeasonKind(rawValue:name) {
            year = explicitYear ?? kind.year(for:reference,engine:self)
            periods = kind.periods(year:year,engine:self)
            label = kind == .winterNine ? "\(year) 年冬至 · 数九" : "三伏"
        } else {
            year = explicitYear ?? referenceYear(for:name,on:reference)
            guard let (period,title) = seasonPeriod(named:name,in:year) else { return nil }
            periods = [period]
            label = title
        }
        guard let first = periods.first else { return nil }
        let duration = periods.reduce(0) { $0 + $1.duration }
        let day = requested ?? duration
        guard (1...duration).contains(day) else {
            return .invalidDay(period:name == label ? "\(year) 年\(name)" : label,duration:duration)
        }
        let date = calendar.startOfDay(for:addingDays(day - 1,to:first.start))
        guard supportedDates.contains(date) else { return nil }
        var title = "\(label)第\(day)天"
        if periods.count > 1, let part = periods.last(where:{ $0.start <= date }) {
            title += " · \(part.name)第\(days(from:part.start,to:date) + 1)天"
        }
        return .match(date:date,label:title)
    }

    // A named winter period belongs to its solstice year, including in January–March.
    private func referenceYear(for name: String,on date: Date) -> Int {
        WinterNine.names.contains(name) ? SeasonKind.winterNine.year(for:date,engine:self)
                                        : calendar.component(.year,from:date)
    }

    private func seasonalJump(named name: String,in year: Int) -> (date: Date,label: String)? {
        if let index = SolarTerms.names.firstIndex(of:name) {
            guard Self.supportedYears.contains(year) else { return nil }
            let term = SolarTerms.events(year:year,engine:self)[index]
            return (calendar.startOfDay(for:term.date),name)
        }
        guard let (period,label) = seasonPeriod(named:name,in:year),
              supportedDates.contains(period.start) else { return nil }
        return (period.start,label)
    }

    private func seasonPeriod(named name: String,in year: Int) -> (SeasonPeriod,String)? {
        let kind: SeasonKind
        if WinterNine.names.contains(name) { kind = .winterNine }
        else if name.hasSuffix("伏") { kind = .sanFu }
        else { return nil }
        guard let period = kind.periods(year:year,engine:self).first(where:{ $0.name == name }) else { return nil }
        let label = kind == .winterNine ? "\(year) 年冬至 · \(name)" : name
        return (period,label)
    }

    /// The next occurrence must start after today's civil date. A Gregorian year
    /// may have no Laba, so a December query can need the year after next.
    public func nextNamedDate(from text: String,now: Date) -> (date: Date,label: String)? {
        guard text.contains("下") else { return nil }
        let input = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard input.utf8.count <= 24,
              let prefix = ["下一个","下个","下次"].first(where:input.hasPrefix),
              let query = Self.calendarName(String(input.dropFirst(prefix.count))), query.year == nil else { return nil }
        let name = query.name
        let today = calendar.startOfDay(for:now)
        guard supportedDates.contains(today) else { return nil }
        let first = referenceYear(for:name,on:today)
        for year in first...min(first + 2,Self.supportedYears.upperBound) {
            if let match = seasonalJump(named:name,in:year), match.date > today { return match }
            if let festival = festivalJump(named:name,in:year),
               let date = festival.dates.first(where:{ $0 > today }) {
                return (date,festival.name)
            }
        }
        return nil
    }
}

/// Nine groups of nine civil days, beginning on the local date of the winter solstice.
public struct WinterNine: Equatable {
    fileprivate static let names = ["一九","二九","三九","四九","五九","六九","七九","八九","九九"]
    fileprivate static let duration = 9
    public let number: Int
    public let day: Int
    public var name: String { Self.names[number - 1] }
    public var title: String { "\(name)第\(day)天" }

    fileprivate static func solstice(year: Int,engine: CalendarEngine) -> Date {
        SolarTerms.events(year:year,engine:engine)[23].date
    }

    public init?(date: Date, engine: CalendarEngine) {
        let month = engine.calendar.component(.month,from:date)
        guard month == 12 || month <= 3 else { return nil }
        let year = engine.calendar.component(.year,from:date) - (month == 12 ? 0 : 1)
        let offset = engine.days(from:Self.solstice(year:year,engine:engine),to:date)
        guard (0..<(Self.names.count * Self.duration)).contains(offset) else { return nil }
        number = offset / Self.duration + 1
        day = offset % Self.duration + 1
    }
}

/// 初伏 and 中伏 start on the third and fourth 庚 days counting from 夏至.
/// 末伏 starts on the first 庚 day on or after 立秋. Both term dates count.
private struct SanFuSchedule {
    typealias Phase = (name: String,offset: Int,duration: Int)
    let start: Date
    let first: Phase = ("初伏",0,10)
    let middle: Phase
    let last: Phase

    init(year: Int,engine: CalendarEngine) {
        let terms = SolarTerms.events(year:year,engine:engine)
        func firstGeng(from term: SolarTerm) -> Date {
            let stem = engine.dayCycleIndex(term.date) % 10
            // 庚 is the seventh heavenly stem.
            return engine.addingDays((6 - stem + 10) % 10,to:engine.calendar.startOfDay(for:term.date))
        }
        start = engine.addingDays(20,to:firstGeng(from:terms[11]))             // 夏至
        let lastOffset = engine.days(from:start,to:firstGeng(from:terms[14]))  // 立秋
        middle = ("中伏",first.duration,lastOffset - first.duration)
        last = ("末伏",lastOffset,10)
    }
}

public struct SanFu: Equatable {
    public let name: String
    public let day: Int
    public let duration: Int
    public var title: String { "\(name)第\(day)天" }

    public init?(date: Date,engine: CalendarEngine) {
        let month = engine.calendar.component(.month,from:date)
        guard month == 7 || month == 8 else { return nil }
        let schedule = SanFuSchedule(year:engine.calendar.component(.year,from:date),engine:engine)
        let offset = engine.days(from:schedule.start,to:date)
        guard offset >= 0, offset < schedule.last.offset + schedule.last.duration else { return nil }
        let phase: SanFuSchedule.Phase
        if offset < schedule.middle.offset { phase = schedule.first }
        else if offset < schedule.last.offset { phase = schedule.middle }
        else { phase = schedule.last }
        name = phase.name
        day = offset - phase.offset + 1
        duration = phase.duration
    }
}

public struct MoonPhase: Equatable {
    fileprivate let interval: Int?
    public let fraction: Double
    public let age: Double
    public let illumination: Double
    public var name: String {
        switch fraction {
        case ..<0.035, 0.965...: return "新月"
        case ..<0.215: return "娥眉月"
        case ..<0.285: return "上弦月"
        case ..<0.465: return "盈凸月"
        case ..<0.535: return "满月"
        case ..<0.715: return "亏凸月"
        case ..<0.785: return "下弦月"
        default: return "残月"
        }
    }
    public init(date: Date) {
        let seconds = date.timeIntervalSince1970
        let times = MoonEphemeris.unixSeconds
        var low = 0, high = times.count
        while low < high {
            let mid = (low + high) / 2
            if Double(times[mid]) <= seconds { low = mid + 1 } else { high = mid }
        }
        if low > 0, low < times.count {
            let i = low - 1
            interval = i
            age = (seconds - Double(times[i - i % 4])) / 86400
            // Each pair spans 90 degrees. Hermite interpolation uses the two
            // measured angular rates, so the Moon need not move at a fixed speed.
            let span = Double(times[i + 1] - times[i])
            let u = (seconds - Double(times[i])) / span
            let scale = span / (86400 * 90000)
            let m0 = Double(MoonEphemeris.millidegreesPerDay[i]) * scale
            let m1 = Double(MoonEphemeris.millidegreesPerDay[i + 1]) * scale
            let position = u + u * (1 - u) * ((1 - u) * (m0 - 1) - u * (m1 - 1))
            fraction = min(1.0.nextDown,(Double(i % 4) + position) / 4)
        } else {
            // Outside the bundled ephemeris only the mean cycle is available.
            interval = nil
            let period = 29.530588853
            let cycles = (seconds / 86400 + 2440587.5 - 2451550.25972) / period
            fraction = cycles - floor(cycles)
            age = fraction * period
        }
        illumination = (1 - cos(2 * .pi * fraction)) / 2
    }
}

public struct MoonEvent: Equatable, Identifiable {
    public let date: Date
    public let name: String
    public let fraction: Double
    public var id: Date { date }

    fileprivate init(_ index: Int) {
        date = Date(timeIntervalSince1970:Double(MoonEphemeris.unixSeconds[index]))
        name = ["新月","上弦月","满月","下弦月"][index % 4]
        fraction = Double(index % 4) / 4
    }

    public func localTime(engine: CalendarEngine) -> String { engine.eventTime(date) }
}

/// Label a primary phase on its civil date, even if it occurs after noon.
/// The disc, age and illumination always describe noon on the selected day.
public struct MoonDay: Equatable {
    public let name: String
    public let noon: MoonPhase
    public let events: [MoonEvent]

    public init(date: Date,engine: CalendarEngine) {
        let calendar = engine.calendar
        let midday = calendar.date(bySettingHour:12,minute:0,second:0,of:date) ?? date
        noon = MoonPhase(date:midday)
        guard let index = noon.interval else {
            name = noon.name
            events = []
            return
        }
        let times = MoonEphemeris.unixSeconds
        let start = calendar.startOfDay(for:date)
        let first = Double(times[index]) >= start.timeIntervalSince1970 ? index : index + 1
        events = (first..<min(first + 4,times.count)).map(MoonEvent.init)
        if let event = events.first, calendar.isDate(event.date,inSameDayAs:date) {
            name = event.name
        } else {
            name = ["娥眉月","盈凸月","亏凸月","残月"][index % 4]
        }
    }
}
