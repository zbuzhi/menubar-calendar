import Foundation

public enum DateCalculationResult: Equatable {
    case date(Date)
    case missingHolidayYear(Int)
    case outOfRange
}

extension CalendarEngine {
    /// Date lookup only. A sign or a direction is required, and today is excluded.
    public static func workdayOffset(from text: String) -> Int? {
        guard text.contains("工作日") else { return nil }
        let input = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard input.utf8.count <= 24 else { return nil }
        switch input {
        case "下个工作日","下一个工作日": return 1
        case "上个工作日","上一个工作日": return -1
        default: break
        }
        if let match = input.wholeMatch(of:#/([+-])([1-9][0-9]{0,4})个?工作日/#) {
            return (match.1 == "+" ? 1 : -1) * Int(match.2)!
        }
        if let match = input.wholeMatch(of:#/([1-9][0-9]{0,4})个?工作日([前后])/#) {
            return (match.2 == "后" ? 1 : -1) * Int(match.1)!
        }
        return nil
    }
}

extension HolidayCalendar {
    public func addingWorkDays(_ amount: Int,to date: Date,engine: CalendarEngine) -> Date? {
        guard case let .date(result) = calculateDate(from:date,adding:amount,workDaysOnly:true,engine:engine) else { return nil }
        return result
    }

    /// Count eligible civil days in the requested direction. Zero always denotes the given day.
    public func calculateDate(from date: Date,adding amount: Int,workDaysOnly: Bool,
                              includingStart: Bool = false,engine: CalendarEngine) -> DateCalculationResult {
        let bounds = engine.supportedDates
        guard bounds.contains(date) else { return .outOfRange }
        if amount == 0 { return .date(date) }
        let step = amount < 0 ? -1 : 1
        let limit = step < 0 ? bounds.lowerBound : bounds.upperBound
        let available = abs(engine.days(from:date,to:limit)) + (includingStart ? 1 : 0)
        guard amount.magnitude <= available else { return .outOfRange }
        func result(_ day: Date) -> DateCalculationResult {
            // Day selections stay at the local boundary. Keep explicit times such as noon.
            .date(date == engine.calendar.startOfDay(for:date) ? engine.calendar.startOfDay(for:day) : day)
        }
        if !workDaysOnly {
            let offset = includingStart ? amount - step : amount
            return result(engine.addingDays(offset,to:date))
        }

        var remaining = abs(amount)
        var day = includingStart ? date : engine.addingDays(step,to:date)
        // Long searches can skip at most remaining - 1 civil days without passing the answer.
        // Keep each batch within one year so missing coverage is reported in travel order.
        while remaining > 90 && bounds.contains(day) {
            let year = engine.calendar.component(.year,from:day)
            guard coveredYears.contains(year) else { return .missingHolidayYear(year) }
            let edge = step > 0 ? engine.date(year,12,31) : engine.date(year,1,1)
            let span = min(remaining - 1,abs(engine.days(from:day,to:edge)) + 1)
            let next = engine.addingDays(span * step,to:day)
            // A clock change can move an explicit time such as 02:30. Use civil steps there.
            if let change = engine.calendar.timeZone.nextDaylightSavingTimeTransition(after:min(day,next)),
               change <= max(day,next) { break }
            let earlier = step > 0 ? engine.addingDays(-1,to:day) : next
            let later = step > 0 ? engine.addingDays(-1,to:next) : day
            guard let used = workDays(from:earlier,to:later,engine:engine) else { break }
            day = next
            remaining -= used
        }
        while bounds.contains(day) {
            let year = engine.calendar.component(.year,from:day)
            guard coveredYears.contains(year) else { return .missingHolidayYear(year) }
            if !isRestDay(day,engine:engine) {
                remaining -= 1
                if remaining == 0 { return result(day) }
            }
            day = engine.addingDays(step,to:day)
        }
        return .outOfRange
    }
}
