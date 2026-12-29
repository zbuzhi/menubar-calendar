import Foundation

public struct LunarMonth: Hashable {
    public let year: Int
    public let month: Int
    public let isLeapMonth: Bool
    public let name: String
    /// Valid days within the calendar's supported Gregorian dates.
    public let days: ClosedRange<Int>
    fileprivate let start: Date

    public func date(day: Int,engine: CalendarEngine) -> Date? {
        guard days.contains(day) else { return nil }
        return engine.calendar.startOfDay(for:engine.addingDays(day - 1,to:start))
    }
}

extension CalendarEngine {
    public static let supportedLunarYears = (supportedYears.lowerBound - 1)...supportedYears.upperBound

    /// The lunar year is identified by the Gregorian year in which it begins.
    public func lunarMonths(in year: Int) -> [LunarMonth] {
        guard Self.supportedLunarYears.contains(year),
              let span = chinese.dateInterval(of:.year,for:date(year,7,1)) else { return [] }
        let bounds = supportedDates
        // Advance over the system intervals, but derive the civil boundaries from the
        // same day numbers as forward conversion, including corrected day-zero months.
        func boundary(_ raw: Date) -> (date: Date,lunar: LunarDate) {
            let components = lunar(raw)
            return (addingDays(1 - components.day,to:raw),components)
        }
        var months: [LunarMonth] = []
        var cursor = span.start
        var first = boundary(cursor)
        while cursor < span.end {
            guard let interval = chinese.dateInterval(of:.month,for:cursor), interval.end > cursor else { return [] }
            let next = boundary(interval.end)
            if first.date <= bounds.upperBound && next.date > bounds.lowerBound {
                let lower = first.date < bounds.lowerBound ? days(from:first.date,to:bounds.lowerBound) + 1 : 1
                let upper = next.date > bounds.upperBound ? days(from:first.date,to:bounds.upperBound) + 1
                                                         : days(from:first.date,to:next.date)
                months.append(LunarMonth(year:year,month:first.lunar.month,isLeapMonth:first.lunar.isLeapMonth,
                                         name:first.lunar.monthName,days:lower...upper,start:first.date))
            }
            cursor = interval.end
            first = next
        }
        return months
    }
}
