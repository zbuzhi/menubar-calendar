import Foundation
import CalendarCore

// Independently list the 2027 official notice by MMDD, including its weekend overrides.
func checkBundledHolidayPlan() {
    let e = CalendarEngine(), table = HolidayCalendar(engine:e)
    let breaks = [
        "元旦":[101,102,103], "春节":[205,206,207,208,209,210,211,212,213],
        "清明节":[403,404,405], "劳动节":[501,502,503,504,505], "端午节":[609], "中秋节":[915],
        "国庆节":[1001,1002,1003,1004,1005,1006,1007]
    ]
    let makeup = [131,214,508,926,1009]
    let start = e.date(2026,12,31)
    var days = 0
    for i in 1...365 {
        let d = e.addingDays(i,to:start)
        let parts = e.calendar.dateComponents([.month,.day,.weekday],from:d)
        let key = parts.month! * 100 + parts.day!
        let status = table.status(d,engine:e)
        if let day = breaks.first(where:{ $0.value.contains(key) }) {
            XCTAssertEqual(status?.name,day.key)
            XCTAssertEqual(status?.status,.rest)
        } else if makeup.contains(key) {
            XCTAssertTrue([1,7].contains(parts.weekday!))
            XCTAssertEqual(status?.status,.work)
            days += 1
        } else {
            XCTAssertNil(status)
            if (2...6).contains(parts.weekday!) { days += 1 }
        }
        XCTAssertEqual(table.workDays(from:start,to:d,engine:e),days)
        XCTAssertEqual(table.workDays(from:d,to:start,engine:e),days)
    }
    XCTAssertEqual(days,248)
    XCTAssertEqual(table.workDays(from:e.date(2025,12,31),to:e.date(2027,12,31),engine:e),496)
    XCTAssertEqual(table.addingWorkDays(1,to:e.date(2027,2,4),engine:e),e.date(2027,2,14))
    XCTAssertEqual(table.addingWorkDays(-1,to:e.date(2027,2,14),engine:e),e.date(2027,2,4))
    XCTAssertEqual(table.addingWorkDays(1,to:e.date(2027,1,29),engine:e),e.date(2027,1,31))
    let periods = table.periods(in:2027,engine:e)
    XCTAssertEqual(periods.count,12)
    XCTAssertEqual(periods.filter { $0.status == .rest }.map { e.days(from:$0.start,to:$0.end) + 1 },[3,9,3,5,1,1,7])
    XCTAssertEqual(HolidayCalendar(engine:e,years:[2027]).entries.count,34)
    XCTAssertEqual(HolidayCalendar(engine:e,years:[2026]).entries.count,39)
    XCTAssertTrue(HolidayCalendar(engine:e,years:[1901]).coveredYears.isEmpty)
    print("Checked: 365 official 2027 day statuses, reverse and forward counts, 29 rest days and five makeup dates")
}

func checkLongDateQueries() {
    let e = CalendarEngine()
    for name in ["明天","2026年中伏第二十天","下个工作日","2026年10月10日 星期六","下一个周五"] {
        XCTAssertEqual(CalendarEngine.boundedJumpQuery(String(repeating:" 　",count:2000) + name + "\n"),name)
    }
    for value in [String(repeating:"x",count:200_000),String(repeating:"二九",count:6000),
                  "下个工作日" + String(repeating:" ",count:80) + "后",String(repeating:"🌞",count:13)] {
        XCTAssertNil(CalendarEngine.boundedJumpQuery(value))
        XCTAssertNil(e.jumpDate(from:value))
    }
    XCTAssertEqual(CalendarEngine.boundedJumpQuery(String(repeating:"x",count:48))?.utf8.count,48)
    XCTAssertEqual(e.jumpDate(from:String(repeating:" ",count:6000)+"2028-02-29"),e.supportedDate(from:"2028-02-29"))
    var schedule = HolidayCalendar(engine:e)
    schedule.coveredYears = Set(2016...2026)
    let first = e.date(2016,1,1,hour:0)
    let allDays = (0...e.days(from:first,to:e.date(2026,12,31))).map { e.addingDays($0,to:first) }
    let eligible = allDays.filter { !schedule.isRestDay($0,engine:e) }
    for forward in [true,false] {
        let origin = forward ? first : allDays.last!
        for included in [false,true] {
            let after = (forward ? eligible : Array(eligible.reversed())).filter { included || $0 != origin }
            for n in [89,90,91,92,240,249,365,500,1000,2500,after.count,after.count+1] {
                let target: DateCalculationResult = n > after.count ? .missingHolidayYear(forward ? 2027 : 2015) : .date(after[n-1])
                XCTAssertEqual(schedule.calculateDate(from:origin,adding:forward ? n : -n,workDaysOnly:true,
                                                      includingStart:included,engine:e),target)
            }
        }
    }
    schedule.coveredYears.subtract([2019,2024])
    XCTAssertEqual(schedule.calculateDate(from:first,adding:2500,workDaysOnly:true,engine:e),.missingHolidayYear(2019))
    XCTAssertEqual(schedule.calculateDate(from:allDays.last!,adding:-2500,workDaysOnly:true,engine:e),.missingHolidayYear(2024))

    // A missing local 02:30 advances the repeated daily calculation. Compare the entire instant.
    let pacific = CalendarEngine(timeZone:TimeZone(identifier:"America/Los_Angeles")!)
    let origin = pacific.date(2026,1,10,hour:2,minute:30)
    var expected = origin
    for _ in 0..<180 {
        repeat { expected = pacific.addingDays(1,to:expected) } while schedule.isRestDay(expected,engine:pacific)
    }
    XCTAssertEqual(schedule.addingWorkDays(180,to:origin,engine:pacific),expected)
    print("Checked: long-paste rejection, padded dates, both workday directions at batch boundaries, gaps and skipped local times")
}

func checkWorkdayInputs() {
    let e = CalendarEngine()
    let data = HolidayCalendar(engine:e,years:[2026,2027])
    for (query,expected) in [("下个工作日",1),("下一个工作日",1),("上个工作日",-1),("上一个工作日",-1),
                             ("+3工作日",3),("-2个工作日",-2),(" 5个工作日后\n",5),("3工作日前",-3)] {
        XCTAssertEqual(CalendarEngine.workdayOffset(from:query),expected)
        XCTAssertNil(e.supportedDate(from:query))
        XCTAssertNil(e.jumpDate(from:query))
        XCTAssertNil(e.nextNamedDate(from:query,now:e.date(2026,9,30)))
    }
    for bad in ["明天","下周一","+7","工作日","上一工作日后","+3个工作日后","3工作日","0个工作日后",
                "-0工作日","+01工作日","++1工作日","-1.5工作日","1天工作日后","1个工作日之前","下个工作日9点",
                "-1工作日前","+3 工作日","2个个工作日前","+" + String(repeating:"9",count:300) + "工作日"] {
        XCTAssertNil(CalendarEngine.workdayOffset(from:bad))
    }
    // Independently enumerate eligible dates and index into the list from each starting day.
    let first = e.date(2026,1,1,hour:0)
    let days = (0..<730).map { e.addingDays($0,to:first) }
    let work = days.filter { date in
        if let override = data.entries[e.key(date)] { return override.status == .work }
        return (2...6).contains(e.calendar.component(.weekday,from:date))
    }
    for date in days {
        let previous = work.lastIndex(where:{ $0 < date }) ?? -1
        let next = work.firstIndex(where:{ $0 > date }) ?? work.count
        for offset in [-7,-3,-1,1,2,3,7] {
            let query = (offset > 0 ? "+" : "") + String(offset) + "工作日"
            let parsed = CalendarEngine.workdayOffset(from:query)
            XCTAssertEqual(parsed,offset)
            let i = offset > 0 ? next + offset - 1 : previous + offset + 1
            let expected: DateCalculationResult = work.indices.contains(i) ? .date(work[i]) : .missingHolidayYear(offset > 0 ? 2028 : 2025)
            XCTAssertEqual(data.calculateDate(from:date,adding:parsed ?? 0,workDaysOnly:true,engine:e),expected)
        }
    }
    let last = e.supportedDates.upperBound
    XCTAssertEqual(data.calculateDate(from:last,adding:1,workDaysOnly:true,engine:e),.outOfRange)
    XCTAssertEqual(data.calculateDate(from:e.supportedDates.lowerBound,adding:-1,workDaysOnly:true,engine:e),.outOfRange)
    print("Checked: workday-only query syntax, 5110 signed offsets, gaps in holiday coverage and date limits")
}

func checkBreakCountdown() {
    let e = CalendarEngine()
    let calendar = HolidayCalendar(engine:e)
    let first = e.date(2026,1,1,hour:0)
    // Compute the run around each day directly from the published day flags.
    let dates = (0..<730).map { e.addingDays($0,to:first) }
    let names = dates.map { date -> String? in
        guard let holiday = calendar.entries[e.key(date)], holiday.status == .rest else { return nil }
        return holiday.name
    }
    var active = 0
    for (i,day) in dates.enumerated() {
        let shown = calendar.breakCountdown(from:day.addingTimeInterval(86399),engine:e)
        if let name = names[i] {
            var lo = i, hi = i
            while lo > 0 && names[lo - 1] != nil { lo -= 1 }
            while hi < 729 && names[hi + 1] != nil { hi += 1 }
            XCTAssertEqual(shown,.current(name:name,day:i - lo + 1,duration:hi - lo + 1))
            active += 1
        } else if let next = names[i...].firstIndex(where:{ $0 != nil }) {
            XCTAssertEqual(shown,.upcoming(name:names[next]!,start:dates[next],days:next - i))
        } else {
            XCTAssertNil(shown)
        }
    }
    XCTAssertEqual(active,62)
    var partial = calendar
    partial.coveredYears.remove(2027)
    XCTAssertNil(partial.breakCountdown(from:e.date(2026,12,31),engine:e))
    XCTAssertNil(partial.breakCountdown(from:e.date(2027,1,1),engine:e))
    var merged = calendar
    merged.entries["2026-10-08"] = calendar.entries["2026-09-25"]
    XCTAssertEqual(merged.breakCountdown(from:e.date(2026,10,7),engine:e),
                   .current(name:"国庆节、中秋节",day:7,duration:8))
    XCTAssertEqual(merged.breakCountdown(from:e.date(2026,10,8),engine:e),
                   .current(name:"国庆节、中秋节",day:8,duration:8))
    print("Checked: 730 end-of-day countdowns, 62 days off, merged holidays, single days and missing schedules")
}

func checkImminentMakeup() {
    let e = CalendarEngine()
    let holidays = HolidayCalendar(engine:e)
    let first = e.date(2026,1,1,hour:23,minute:59,second:59)
    let work = holidays.entries.compactMap { $0.value.status == .work ? $0.key : nil }.sorted()
    let rest = holidays.entries.compactMap { $0.value.status == .rest ? $0.key : nil }.sorted()
    var flagged = 0
    for offset in 0..<730 {
        let day = e.addingDays(offset,to:first)
        let key = e.key(day), end = e.key(e.addingDays(7,to:day))
        let expected = work.first { key <= $0 && $0 <= end }
        let result = holidays.nextMakeupDay(from:day,engine:e)
        XCTAssertEqual(result,expected.flatMap(e.supportedDate))
        if result != nil { flagged += 1 }
        let next = holidays.nextBreak(after:day,engine:e)
        let nextKey = rest.first { $0 >= key }
        XCTAssertEqual(next.map { e.key($0.date) },nextKey)
        XCTAssertEqual(next?.name,nextKey.flatMap { holidays.entries[$0]?.name })
    }
    XCTAssertEqual(flagged,84)
    let october = e.date(2026,10,10,hour:0)
    XCTAssertEqual(holidays.nextMakeupDay(from:e.date(2026,10,3),engine:e),october)
    XCTAssertNil(holidays.nextMakeupDay(from:e.date(2026,10,2),engine:e))
    XCTAssertNil(holidays.nextMakeupDay(from:e.date(2026,10,11),engine:e))
    var data = holidays
    let nextYear = e.date(2027,1,2,hour:0)
    data.coveredYears.remove(2027)
    data.entries[e.key(nextYear)] = data.entries["2026-10-10"]
    XCTAssertNil(data.nextMakeupDay(from:e.date(2026,12,31),engine:e))
    data.coveredYears.insert(2027)
    XCTAssertEqual(data.nextMakeupDay(from:e.date(2026,12,31),engine:e),nextYear)
    data.coveredYears.remove(2026)
    XCTAssertNil(data.nextMakeupDay(from:e.date(2026,12,31),engine:e))
    XCTAssertEqual(data.nextMakeupDay(from:nextYear,engine:e),nextYear)
    data.entries["2026-02-29"] = holidays.entries["2026-02-15"]
    data.entries["2026-03-01 "] = holidays.entries["2026-02-15"]
    XCTAssertEqual(data.nextBreak(after:e.date(2026,2,27),engine:e)?.date,e.date(2026,4,4,hour:0))
    print("Checked: makeup workday window and holiday countdown across 730 dates, missing data and a year change")
}

func checkWorkdayIntervals() {
    let engine = CalendarEngine()
    let builtIn = HolidayCalendar(engine:engine,years:[2026])
    let start = engine.date(2025,12,31,hour:23,minute:59)
    let end = engine.date(2026,12,31,hour:0)
    XCTAssertEqual(builtIn.workDays(from:start,to:end,engine:engine),248)
    XCTAssertEqual(builtIn.workDays(from:end,to:start,engine:engine),248)
    XCTAssertNil(builtIn.workDays(from:engine.addingDays(-1,to:start),to:end,engine:engine))
    XCTAssertNil(builtIn.workDays(from:start,to:engine.addingDays(1,to:end),engine:engine))
    let next = engine.addingDays(1,to:end)
    XCTAssertEqual(builtIn.compareWorkdays(from:start,to:end,engine:engine),.count(248))
    XCTAssertEqual(builtIn.compareWorkdays(from:next,to:start,engine:engine),.missingHolidayYear(2027))
    XCTAssertEqual(builtIn.compareWorkdays(from:next,to:engine.date(2027,1,1,hour:23),engine:engine),.count(0))
    XCTAssertEqual(builtIn.compareWorkdays(from:engine.supportedDates.upperBound,to:engine.supportedDates.lowerBound,engine:engine),
                   .missingHolidayYear(1901))
    var incomplete = builtIn
    incomplete.coveredYears.removeAll()
    for year in 2007...2026 {
        let earlier = engine.date(2006,12,31,hour:23,minute:59)
        for (a,b) in [(earlier,end),(end,earlier)] {
            XCTAssertEqual(incomplete.compareWorkdays(from:a,to:b,engine:engine),.missingHolidayYear(year))
            XCTAssertNil(incomplete.workDays(from:a,to:b,engine:engine))
        }
        incomplete.coveredYears.insert(year)
    }
    incomplete.coveredYears.remove(2019)
    XCTAssertEqual(incomplete.compareWorkdays(from:end,to:engine.date(2018,12,31),engine:engine),.missingHolidayYear(2019))

    // Build an independent prefix sum from the daily labels, including weekends
    // and overrides. Exercise both ways of counting around their crossover.
    for zone in ["Asia/Shanghai","Europe/London","America/Los_Angeles"] {
        let e = CalendarEngine(timeZone:TimeZone(identifier:zone)!)
        let base = e.date(2023,12,31)
        var table = builtIn
        table.coveredYears = Set(2024...2028)
        for year in table.coveredYears {
            for (key,holiday) in builtIn.entries {
                table.entries[String(year) + key.dropFirst(4)] = holiday
            }
        }
        for key in ["2026-02-29","2026-1-04","2026-01-10 ","2026-00-04"] {
            table.entries[key] = builtIn.entries["2026-01-04"]
        }
        let days = e.days(from:base,to:e.date(2028,12,31))
        var prefix = [0]
        for n in 1...days {
            let date = e.addingDays(n,to:base)
            let work = table.entries[e.key(date)].map { $0.status == .work } ?? !e.calendar.isDateInWeekend(date)
            prefix.append(prefix[n - 1] + (work ? 1 : 0))
        }
        let typical = table.entries.count / table.coveredYears.count
        for length in [0,1,6,7,8,31,typical - 1,typical,typical + 1,2 * typical,365,366,days] {
            for i in [0,1,2,3,4,5,6,58,720,days - length] where i + length <= days {
                let a = e.addingDays(i,to:base), b = e.addingDays(i + length,to:base)
                let expected = prefix[i + length] - prefix[i]
                XCTAssertEqual(table.workDays(from:a,to:b,engine:e),expected)
                XCTAssertEqual(table.workDays(from:b,to:a,engine:e),expected)
            }
        }
        for amount in [1,7,32,180,366,1000] {
            let target = table.addingWorkDays(amount,to:base,engine:e)!
            XCTAssertEqual(table.workDays(from:base,to:target,engine:e),amount)
        }
        table.coveredYears.remove(2026)
        XCTAssertNil(table.workDays(from:base,to:e.date(2028,12,31),engine:e))
        XCTAssertNil(table.workDays(from:e.date(2028,12,31),to:base,engine:e))
    }
    var dense = builtIn
    for n in 1...365 {
        let date = engine.addingDays(n,to:start)
        dense.entries[engine.key(date)] = builtIn.entries[n.isMultiple(of:2) ? "2026-01-01" : "2026-01-04"]
    }
    XCTAssertEqual(dense.workDays(from:start,to:end,engine:engine),183)
    dense.entries = [:]
    dense.coveredYears = Set(CalendarEngine.supportedYears)
    XCTAssertNil(dense.workDays(from:engine.supportedDates.lowerBound,to:engine.supportedDates.upperBound,engine:engine))
    XCTAssertEqual(dense.compareWorkdays(from:engine.supportedDates.lowerBound,to:engine.supportedDates.upperBound,engine:engine),
                   .intervalTooLong)
    print("Checked: daily reference counts in three zones, sparse and dense overrides, gaps, reverse and long intervals")
}

func checkCivilDayBoundaries() {
    let e = CalendarEngine()
    let holidays = HolidayCalendar(engine:e)
    let calendar = e.calendar
    for (y,m,d) in [(1919,4,13),(1940,6,1),(1941,3,15),(1942,1,31),(1946,5,15),(1947,4,15),(1948,5,1),(1949,5,1)] {
        let noon = e.date(y,m,d)
        let start = calendar.startOfDay(for:noon)
        let nextNoon = e.addingDays(1,to:noon)
        let next = calendar.startOfDay(for:nextNoon)
        XCTAssertEqual(e.days(from:start,to:next),1)
        XCTAssertEqual(e.days(from:next,to:start),-1)
        XCTAssertEqual(e.days(from:noon,to:next.addingTimeInterval(-1)),0)
        XCTAssertNil(holidays.workDays(from:start,to:next,engine:e))
        XCTAssertEqual(holidays.calculateDate(from:start,adding:1,workDaysOnly:false,engine:e),.date(next))
        XCTAssertEqual(holidays.calculateDate(from:start,adding:2,workDaysOnly:false,includingStart:true,engine:e),.date(next))
        XCTAssertEqual(holidays.calculateDate(from:noon,adding:1,workDaysOnly:false,engine:e),.date(nextNoon))
        for scope in [NoteDateScope.day,.custom,.month] {
            let range = NoteDateRange(scope:scope,anchor:start,from:start,through:start,engine:e)
            guard range.end == e.key(start) else { continue }
            XCTAssertEqual(range.dateBounds(engine:e)?.upperBound,next.addingTimeInterval(-1))
            XCTAssertEqual(range.insertionDate(anchor:next,now:next,engine:e),start)
        }
        for monday in [false,true] {
            let grid = e.monthDays(noon,mondayFirst:monday)
            XCTAssertTrue(grid.contains(start) && grid.allSatisfy { $0 == calendar.startOfDay(for:$0) })
        }
    }
    let january = e.date(1942,1,31)
    let nextTerm = SolarTerms.surrounding(january,engine:e).next
    XCTAssertEqual(nextTerm.name,"立春")
    XCTAssertEqual(e.days(from:january,to:nextTerm.date),4)
    let end = e.date(2100,12,31)
    XCTAssertEqual(holidays.calculateDate(from:january,adding:58_043,workDaysOnly:false,engine:e),.date(end))
    XCTAssertEqual(holidays.calculateDate(from:january,adding:58_044,workDaysOnly:false,engine:e),.outOfRange)
    // Compare an instant either side of midnight, even where the UTC date hasn't changed.
    for zone in ["Asia/Shanghai","Europe/London","America/Los_Angeles","Pacific/Auckland","UTC"] {
        let local = CalendarEngine(timeZone:TimeZone(identifier:zone)!)
        for month in 1...12 {
            let day = local.date(2026,month,15)
            let first = local.calendar.startOfDay(for:day)
            XCTAssertEqual(local.days(from:first,to:day),0)
            XCTAssertEqual(local.days(from:first.addingTimeInterval(-1),to:day),1)
            XCTAssertEqual(local.days(from:day,to:first.addingTimeInterval(-1)),-1)
        }
    }
    print("Checked: historical local day starts, date comparisons, term countdown, grid and note cutoffs")
}

func checkDateCalculations() {
    let engine = CalendarEngine()
    let holidays = HolidayCalendar(engine:engine)
    let nationalDay = engine.date(2026,10,1)
    let saturday = engine.date(2026,10,10)
    XCTAssertTrue(holidays.isRestDay(nationalDay,engine:engine))
    XCTAssertTrue(!holidays.isRestDay(saturday,engine:engine))
    XCTAssertTrue(holidays.isRestDay(engine.date(2026,10,11),engine:engine))
    XCTAssertEqual(holidays.addingWorkDays(3,to:nationalDay,engine:engine),saturday)
    XCTAssertEqual(holidays.addingWorkDays(-3,to:saturday,engine:engine),engine.date(2026,9,30))
    XCTAssertEqual(holidays.addingWorkDays(1,to:saturday,engine:engine),engine.date(2026,10,12))
    XCTAssertEqual(holidays.calculateDate(from:nationalDay,adding:1,workDaysOnly:true,includingStart:true,engine:engine),
                   .date(engine.date(2026,10,8)))
    XCTAssertEqual(holidays.calculateDate(from:saturday,adding:-1,workDaysOnly:true,includingStart:true,engine:engine),
                   .date(saturday))

    let leapDay = engine.date(2028,2,29)
    XCTAssertEqual(holidays.calculateDate(from:engine.date(2028,3,1),adding:-2,workDaysOnly:false,includingStart:true,engine:engine),.date(leapDay))
    XCTAssertEqual(holidays.calculateDate(from:engine.date(2028,2,28),adding:1,workDaysOnly:false,engine:engine),.date(leapDay))
    XCTAssertEqual(holidays.addingWorkDays(0,to:leapDay,engine:engine),leapDay)
    XCTAssertEqual(holidays.calculateDate(from:engine.date(2027,12,31),adding:1,workDaysOnly:true,engine:engine),.missingHolidayYear(2028))
    XCTAssertNil(holidays.addingWorkDays(-1,to:engine.date(2026,1,1),engine:engine))
    XCTAssertEqual(holidays.addingWorkDays(1,to:engine.date(2026,12,31),engine:engine),engine.date(2027,1,4))
    XCTAssertEqual(holidays.addingWorkDays(-1,to:engine.date(2027,1,4),engine:engine),engine.date(2026,12,31))
    XCTAssertEqual(holidays.calculateDate(from:engine.supportedDates.lowerBound,adding:-1,workDaysOnly:false,engine:engine),.outOfRange)
    XCTAssertEqual(holidays.calculateDate(from:engine.supportedDates.upperBound,adding:1,workDaysOnly:true,engine:engine),.outOfRange)
    XCTAssertEqual(holidays.calculateDate(from:nationalDay,adding:Int.min,workDaysOnly:true,engine:engine),.outOfRange)
    XCTAssertEqual(holidays.calculateDate(from:nationalDay,adding:Int.max,workDaysOnly:false,engine:engine),.outOfRange)

    let periods = holidays.periods(in:2026,engine:engine)
    XCTAssertEqual(periods.filter { $0.status == .rest }.count,7)
    XCTAssertEqual(periods.filter { $0.status == .work }.count,6)
    let october = periods.first { $0.names == ["国庆节"] }
    XCTAssertEqual(october?.start,engine.date(2026,10,1,hour:0))
    XCTAssertEqual(october?.end,engine.date(2026,10,7,hour:0))
    XCTAssertEqual(periods.last?.start,engine.date(2026,10,10,hour:0))
    XCTAssertTrue(holidays.periods(in:2028,engine:engine).isEmpty)
    var malformed = holidays
    for key in ["2026-02-29","2026-1-04","2026-10-08 ","2026-11-00","2026-1-04 "] {
        malformed.entries[key] = holidays.entries["2026-01-04"]
    }
    XCTAssertEqual(malformed.periods(in:2026,engine:engine),periods)
    var adjacent = holidays
    adjacent.entries["2026-10-08"] = holidays.entries["2026-09-25"]
    XCTAssertEqual(adjacent.periods(in:2026,engine:engine).last { $0.status == .rest }?.names,["国庆节","中秋节"])
    print("Checked: holiday periods, makeup workdays, inclusive and reverse date calculations, missing years and range limits")
}
