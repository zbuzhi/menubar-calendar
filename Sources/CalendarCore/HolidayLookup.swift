import Foundation

extension HolidayCalendar {
    public enum Lookup: Equatable {
        case match(period: HolidayPeriod,date: Date)
        case missingHolidayYear(Int)
        case noBreak(year: Int,name: String)
        case invalidDay(period: HolidayPeriod,duration: Int)
        case outOfRange
    }

    // Published periods may have several names, e.g. a combined Mid-Autumn / National Day break.
    private static let breakNames = [
        "元旦":"元旦", "春节":"春节", "清明":"清明节", "清明节":"清明节",
        "劳动节":"劳动节", "五一":"劳动节", "端午":"端午节", "端午节":"端午节",
        "中秋":"中秋节", "中秋节":"中秋节", "国庆":"国庆节", "国庆节":"国庆节", "十一":"国庆节"
    ]

    /// An unqualified name uses the displayed year. A "next" query uses today's
    /// date and must not jump across a gap in the published calendars.
    public func holidayJump(from text: String,reference: Date,now: Date,engine: CalendarEngine) -> Lookup? {
        guard let bounded = CalendarEngine.boundedJumpQuery(text),
              bounded.contains("假期") || bounded.contains("补班") else { return nil }
        var input = bounded.trimmingCharacters(in:.whitespacesAndNewlines)
        let next = ["下一个","下个","下次"].first(where:input.hasPrefix)
        if let next { input.removeFirst(next.count) }
        let today = engine.calendar.startOfDay(for:now)
        let status: WorkStatus = input == "补班" ? .work : .rest
        var requested: Int? = 1
        var name: String?
        var explicitYear: Int?
        if status == .rest {
            if let (stem,day) = CalendarEngine.periodDay(input) {
                input = stem
                requested = day
            } else if input.hasSuffix("结束") || input.hasSuffix("末日") {
                input.removeLast(2)
                requested = nil
            } else if input.hasSuffix("开始") || input.hasSuffix("首日") {
                input.removeLast(2)
            }
            guard input.hasSuffix("假期") else { return nil }
            input.removeLast(2)
            if !input.isEmpty {
                guard let query = CalendarEngine.calendarName(input),
                      let title = Self.breakNames[query.name] else { return nil }
                name = title
                explicitYear = query.year
            }
        }

        let years: ClosedRange<Int>
        if next != nil {
            guard explicitYear == nil, engine.supportedDates.contains(today) else { return nil }
            let start = engine.calendar.component(.year,from:engine.addingDays(1,to:today))
            guard CalendarEngine.supportedYears.contains(start) else { return .outOfRange }
            years = start...CalendarEngine.supportedYears.upperBound
        } else {
            guard name != nil else { return nil }
            let year = explicitYear ?? engine.calendar.component(.year,from:reference)
            guard CalendarEngine.supportedYears.contains(year) else { return .outOfRange }
            years = year...year
        }
        for year in years {
            guard coveredYears.contains(year) else { return .missingHolidayYear(year) }
            for period in periods(in:year,engine:engine) where period.status == status {
                if next != nil && period.start <= today { continue }
                if let name {
                    let stem = name.hasSuffix("节") && name.count > 2 ? String(name.dropLast()) : name
                    guard period.names.contains(where:{ $0.contains(stem) }) else { continue }
                }
                let duration = engine.days(from:period.start,to:period.end) + 1
                let day = requested ?? duration
                guard (1...duration).contains(day) else { return .invalidDay(period:period,duration:duration) }
                let date = engine.addingDays(day - 1,to:period.start)
                return .match(period:period,date:engine.calendar.startOfDay(for:date))
            }
            if next == nil, let name { return .noBreak(year:year,name:name) }
        }
        return .outOfRange
    }
}
