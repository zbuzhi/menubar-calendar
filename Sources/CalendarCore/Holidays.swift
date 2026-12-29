import Foundation

public enum WorkStatus: String, Codable { case rest = "休", work = "班" }
public struct Holiday: Equatable, Codable {
    public let name: String
    public let status: WorkStatus
}
public enum WorkdayComparison: Equatable {
    case count(Int)
    case missingHolidayYear(Int)
    case intervalTooLong
}

public struct HolidayCalendar {
    private struct Plan {
        let source: URL
        let breaks: [(month: Int, days: ClosedRange<Int>, name: String)]
        let makeup: [(month: Int, day: Int)]
    }

    private static let plans = [
        2026:Plan(
            source:URL(string:"https://www.beijing.gov.cn/zhengce/zhengcefagui/202511/t20251104_4258873.html")!,
            breaks:[(1,1...3,"元旦"),(2,15...23,"春节"),(4,4...6,"清明节"),(5,1...5,"劳动节"),
                    (6,19...21,"端午节"),(9,25...27,"中秋节"),(10,1...7,"国庆节")],
            makeup:[(1,4),(2,14),(2,28),(5,9),(9,20),(10,10)]
        ),
        2027:Plan(
            source:URL(string:"https://gaj.wuhan.gov.cn/jmzx/gwyxx/202611/t20261106_2875651.html")!,
            breaks:[(1,1...3,"元旦"),(2,5...13,"春节"),(4,3...5,"清明节"),(5,1...5,"劳动节"),
                    (6,9...9,"端午节"),(9,15...15,"中秋节"),(10,1...7,"国庆节")],
            makeup:[(1,31),(2,14),(5,8),(9,26),(10,9)]
        )
    ]
    public static let sources: [Int:URL] = plans.mapValues(\.source)
    public static let supportedYears: Set<Int> = Set(plans.keys)
    public var coveredYears: Set<Int>
    public var entries: [String: Holiday] = [:]

    public init(engine: CalendarEngine = CalendarEngine(), years: Set<Int> = HolidayCalendar.supportedYears) {
        coveredYears = years.intersection(Self.supportedYears)
        for (year,plan) in Self.plans where coveredYears.contains(year) {
            for (month,days,name) in plan.breaks {
                for day in days {
                    entries[engine.key(engine.date(year,month,day))] = Holiday(name:name,status:.rest)
                }
            }
            for (month,day) in plan.makeup {
                entries[engine.key(engine.date(year,month,day))] = Holiday(name:"调休补班",status:.work)
            }
        }
    }
    public func status(_ date: Date, engine: CalendarEngine) -> Holiday? { entries[engine.key(date)] }
    public func isRestDay(_ date: Date,engine: CalendarEngine) -> Bool {
        if let holiday = status(date,engine:engine) { return holiday.status == .rest }
        return engine.calendar.isDateInWeekend(date)
    }
    public func nextBreak(after date: Date, engine: CalendarEngine) -> (date: Date, name: String)? {
        let firstKey = engine.key(date)
        var lastKey = engine.key(engine.addingDays(369,to:date))
        var nearest: (date: Date,name: String)?
        for (key,holiday) in entries where holiday.status == .rest && firstKey <= key && key <= lastKey {
            guard key.utf8.count == 10, let day = engine.supportedDate(from:key) else { continue }
            nearest = (day,holiday.name)
            lastKey = key
        }
        return nearest
    }
    /// Only explicitly scheduled workdays qualify. Stop at the first unknown year.
    public func nextMakeupDay(from date: Date,engine: CalendarEngine) -> Date? {
        for offset in 0...7 {
            let day = engine.addingDays(offset,to:date)
            let year = engine.calendar.component(.year,from:day)
            guard CalendarEngine.supportedYears.contains(year), coveredYears.contains(year) else { return nil }
            if status(day,engine:engine)?.status == .work { return engine.calendar.startOfDay(for:day) }
        }
        return nil
    }
    public func workDays(from: Date, to: Date, engine: CalendarEngine) -> Int? {
        guard case let .count(total) = compareWorkdays(from:from,to:to,engine:engine) else { return nil }
        return total
    }

    /// Compare (earlier, later] in either direction. Report the first uncovered civil year.
    public func compareWorkdays(from: Date,to: Date,engine: CalendarEngine) -> WorkdayComparison {
        let lo = min(from,to), hi = max(from,to)
        let count = engine.days(from:lo,to:hi)
        if count == 0 { return .count(0) }
        let calendar = engine.calendar
        let firstYear = calendar.component(.year,from:engine.addingDays(1,to:lo))
        let lastYear = calendar.component(.year,from:hi)
        guard firstYear <= lastYear else { return .intervalTooLong }
        if let year = (firstYear...lastYear).first(where:{ !coveredYears.contains($0) }) {
            return .missingHolidayYear(year)
        }
        guard count <= 36600 else { return .intervalTooLong }

        // Compare the days to the usual number of overrides per covered year.
        // Loading unrelated years should not make a one-year comparison slower.
        var total = 0
        let expectedEntries = entries.count * (lastYear - firstYear + 1) / coveredYears.count
        if count <= max(7,expectedEntries) {
            for n in 1...count where !isRestDay(engine.addingDays(n,to:lo),engine:engine) {
                total += 1
            }
            return .count(total)
        }
        // Count each weekday's occurrences, then correct only days that override it.
        for n in 1...7 where !calendar.isDateInWeekend(engine.addingDays(n,to:lo)) {
            total += 1 + (count - n) / 7
        }
        let start = engine.key(lo), end = engine.key(hi)
        for (key,holiday) in entries where start < key && key <= end {
            guard key.utf8.count == 10, let day = engine.supportedDate(from:key) else { continue }
            if calendar.isDateInWeekend(day) {
                if holiday.status == .work { total += 1 }
            } else if holiday.status == .rest { total -= 1 }
        }
        return .count(total)
    }
}

public struct HolidayPeriod: Equatable {
    public let start: Date
    public private(set) var end: Date
    public let status: WorkStatus
    public private(set) var names: [String]

    fileprivate init(date: Date,holiday: Holiday) {
        start = date
        end = date
        status = holiday.status
        names = [holiday.name]
    }

    fileprivate mutating func extend(through date: Date,name: String) {
        end = date
        if !names.contains(name) { names.append(name) }
    }
}

extension HolidayCalendar {
    public enum BreakCountdown: Equatable {
        case upcoming(name: String,start: Date,days: Int)
        case current(name: String,day: Int,duration: Int)
    }

    /// A countdown leads to the first day off, which may differ from the festival.
    /// On a day off use the very same continuous period as the annual overview.
    public func breakCountdown(from date: Date,engine: CalendarEngine) -> BreakCountdown? {
        let year = engine.calendar.component(.year,from:date)
        guard coveredYears.contains(year), let next = nextBreak(after:date,engine:engine),
              (year...engine.calendar.component(.year,from:next.date)).allSatisfy(coveredYears.contains) else { return nil }
        let days = engine.days(from:date,to:next.date)
        if days > 0 { return .upcoming(name:next.name,start:next.date,days:days) }
        guard let period = periods(in:year,engine:engine).first(where:{
            $0.status == .rest && ($0.start...$0.end).contains(next.date)
        }) else { return nil }
        return .current(name:period.names.joined(separator:"、"),
                        day:engine.days(from:period.start,to:next.date) + 1,
                        duration:engine.days(from:period.start,to:period.end) + 1)
    }

    /// Only listed days belong to a published holiday. Ordinary weekends stay out of the overview.
    public func periods(in year: Int,engine: CalendarEngine) -> [HolidayPeriod] {
        guard coveredYears.contains(year) else { return [] }
        let prefix = "\(year)-"
        var groups: [HolidayPeriod] = []
        for key in entries.keys.filter({ $0.hasPrefix(prefix) }).sorted() {
            guard key.utf8.count == 10, let holiday = entries[key],
                  let date = engine.supportedDate(from:key) else { continue }
            if holiday.status == .rest, let last = groups.last, last.status == .rest,
               engine.days(from:last.end,to:date) == 1 {
                groups[groups.count - 1].extend(through:date,name:holiday.name)
            } else {
                groups.append(HolidayPeriod(date:date,holiday:holiday))
            }
        }
        return groups
    }
}
