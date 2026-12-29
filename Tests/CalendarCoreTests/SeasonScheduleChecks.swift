import Foundation
import CalendarCore

func checkSeasonSpans() {
    let e = CalendarEngine()
    let today = e.date(2026,12,26), ref = e.date(2027,1,1)
    var scanned = 0
    for year in CalendarEngine.supportedYears {
        let winterEnd = SeasonKind.winterNine.periods(year:year - 1,engine:e).last!.end
        let summerEnd = SeasonKind.sanFu.periods(year:year,engine:e).last!.end
        var d = e.date(year,1,1)
        while d < e.date(year + 1,1,1,hour:0) {
            let day = e.calendar.startOfDay(for:d)
            let target: SeasonKind = day > winterEnd && day <= summerEnd ? .sanFu : .winterNine
            XCTAssertEqual(SeasonKind.preferred(on:d,engine:e),target)
            scanned += 1
            d = e.addingDays(1,to:d)
        }
        for kind in [SeasonKind.sanFu,.winterNine] {
            let periods = kind.periods(year:year,engine:e)
            let whole = e.seasonSpan(from:"\(year)年" + kind.rawValue,reference:ref,now:today)
            XCTAssertEqual(whole?.start,periods.first?.start)
            XCTAssertEqual(whole?.end,periods.last?.end)
            XCTAssertEqual(whole?.duration,periods.reduce(0) { $0 + $1.duration })
            let query = "下个" + kind.rawValue
            let first = periods.first!.start
            if first > e.supportedDates.lowerBound {
                XCTAssertEqual(e.seasonSpan(from:query,reference:ref,now:first.addingTimeInterval(-1)),whole)
            }
            XCTAssertEqual(e.seasonSpan(from:query,reference:ref,now:first)?.start,
                           kind.periods(year:year + 1,engine:e).first?.start)
        }
    }
    XCTAssertEqual(scanned,73049)
    let winter = e.seasonSpan(from:"数九",reference:ref,now:today)
    XCTAssertEqual(winter?.start,e.supportedDate(from:"2026-12-22"))
    XCTAssertEqual(winter?.end,e.supportedDate(from:"2027-03-12"))
    XCTAssertEqual(e.seasonSpan(from:" 2026年数九\n",reference:ref,now:today),winter)
    XCTAssertEqual(e.seasonSpan(from:"下次数九",reference:ref,now:today)?.start,
                   SeasonKind.winterNine.periods(year:2027,engine:e).first?.start)
    XCTAssertEqual(e.seasonSpan(from:"三伏天",reference:ref,now:today),
                   e.seasonSpan(from:"下一个三伏天",reference:today,now:today))
    let early = e.seasonSpan(from:"数九",reference:e.date(1901,1,1),now:today)
    XCTAssertEqual(early?.start,e.date(1900,12,22,hour:0))
    XCTAssertEqual(early?.end,e.date(1901,3,12,hour:0))
    for input in ["中伏","一九","三伏第三天","三伏天天","2026数九","1900年三伏","2101年数九","下个2026年三伏"] {
        XCTAssertNil(e.seasonSpan(from:input,reference:ref,now:today))
    }
    print("Checked: \(scanned) daily season choices, 400 whole spans and next-occurrence boundaries")
}

func checkSeasonSchedules() {
    let e = CalendarEngine()
    let years = CalendarEngine.supportedYears
    let winterNames = ["一九","二九","三九","四九","五九","六九","七九","八九","九九"]
    for kind in [SeasonKind.winterNine,.sanFu] {
        let firstYear = kind == .winterNine ? years.lowerBound - 1 : years.lowerBound
        XCTAssertEqual(kind.supportedYears,firstYear...years.upperBound)
        XCTAssertTrue(kind.periods(year:firstYear - 1,engine:e).isEmpty)
        XCTAssertTrue(kind.periods(year:years.upperBound + 1,engine:e).isEmpty)
        for year in firstYear...years.upperBound {
            let periods = kind.periods(year:year,engine:e)
            let names = kind == .winterNine ? winterNames : ["初伏","中伏","末伏"]
            XCTAssertEqual(periods.map(\.name),names)
            guard let first = periods.first, let last = periods.last else { continue }
            let before = first.start.addingTimeInterval(-1)
            let after = e.addingDays(1,to:last.end)
            switch kind {
            case .winterNine:
                let solstice = SolarTerms.events(year:year,engine:e)[23].date
                XCTAssertEqual(first.start,e.calendar.startOfDay(for:solstice))
                XCTAssertEqual(last.end,e.addingDays(80,to:first.start))
                XCTAssertEqual(e.calendar.component(.year,from:last.end),year + 1)
                XCTAssertNil(WinterNine(date:before,engine:e))
                XCTAssertNil(WinterNine(date:after,engine:e))
            case .sanFu:
                XCTAssertEqual(e.calendar.component(.year,from:first.start),year)
                XCTAssertTrue([[10,10,10],[10,20,10]].contains(periods.map(\.duration)))
                XCTAssertNil(SanFu(date:before,engine:e))
                XCTAssertNil(SanFu(date:after,engine:e))
            }
            var next = first.start
            for (index,period) in periods.enumerated() {
                XCTAssertEqual(period.start,next)
                XCTAssertEqual(period.start,e.calendar.startOfDay(for:period.start))
                XCTAssertEqual(period.end,e.calendar.startOfDay(for:period.end))
                XCTAssertEqual(period.duration,e.days(from:period.start,to:period.end) + 1)
                if kind == .winterNine { XCTAssertEqual(period.duration,9) }
                else { XCTAssertTrue(e.stemDay(period.start).hasPrefix("庚")) }
                for offset in 0..<period.duration {
                    let morning = e.addingDays(offset,to:period.start)
                    // In Asia/Shanghai, 1942-01-31 begins at 01:00. Use the actual day boundary.
                    let evening = e.calendar.dateInterval(of:.day,for:morning)!.end.addingTimeInterval(-1)
                    switch kind {
                    case .winterNine:
                        let progress = WinterNine(date:morning,engine:e)
                        XCTAssertEqual(progress?.number,index + 1)
                        XCTAssertEqual(progress?.name,period.name)
                        XCTAssertEqual(progress?.day,offset + 1)
                        XCTAssertEqual(progress,WinterNine(date:evening,engine:e))
                    case .sanFu:
                        let progress = SanFu(date:morning,engine:e)
                        XCTAssertEqual(progress?.name,period.name)
                        XCTAssertEqual(progress?.day,offset + 1)
                        XCTAssertEqual(progress?.duration,period.duration)
                        XCTAssertEqual(progress,SanFu(date:evening,engine:e))
                    }
                }
                next = e.addingDays(1,to:period.end)
            }
        }
    }
    print("Checked: 201 winter and 200 San Fu schedules, inclusive boundaries and daily progress")
}

func checkSeasonDayQueries() {
    let e = CalendarEngine()
    let january = e.date(2027,1,12)
    let bounds = e.supportedDates
    var count = 0
    for kind in [SeasonKind.winterNine,.sanFu] {
        for year in kind.supportedYears {
            for period in kind.periods(year:year,engine:e) {
                let name = period.name
                let label = kind == .winterNine ? "\(year) 年冬至 · \(name)" : name
                let query = "\(year)年\(name)"
                for day in 1...period.duration {
                    let date = e.addingDays(day - 1,to:period.start)
                    let expected: CalendarEngine.SeasonDayLookup? = bounds.contains(date)
                        ? .match(date:date,label:"\(label)第\(day)天") : nil
                    if day == 1 || day == period.duration || !bounds.contains(date) {
                        XCTAssertEqual(e.seasonDayJump(from:"\(query)第\(day)天",reference:january),expected)
                    }
                    if day == period.duration {
                        XCTAssertEqual(e.seasonDayJump(from:query + "最后一天",reference:january),expected)
                    }
                    guard let expected else { continue }
                    let evening = e.calendar.dateInterval(of:.day,for:date)!.end.addingTimeInterval(-1)
                    let title = kind == .winterNine ? WinterNine(date:evening,engine:e)?.title : SanFu(date:evening,engine:e)?.title
                    XCTAssertEqual(e.seasonDayJump(from:title ?? "",reference:evening),expected)
                    count += 1
                }
                let invalidTitle = kind == .winterNine ? label : "\(year) 年\(name)"
                for day in [0,period.duration + 1] {
                    XCTAssertEqual(e.seasonDayJump(from:"\(query)第\(day)天",reference:january),
                                   .invalidDay(period:invalidTitle,duration:period.duration))
                }
            }
        }
    }
    XCTAssertEqual(e.seasonDayJump(from:"  三九第四天\n",reference:january),
                   .match(date:e.date(2027,1,12,hour:0),label:"2026 年冬至 · 三九第4天"))
    for day in 1...20 {
        XCTAssertEqual(e.seasonDayJump(from:"2026年中伏第\(DateFormats.chineseNumber(day))天",reference:january),
                       e.seasonDayJump(from:"2026年中伏第\(day)天",reference:january))
    }
    for query in ["三九第4天","2026年中伏第20天","中伏最后一天"] {
        XCTAssertNil(e.supportedDate(from:query))
        XCTAssertNil(e.nextNamedDate(from:"下个" + query,now:january))
    }
    for bad in ["三九","三九第","三九第天","三九第1","三九第01天","三九第-1天","三九第 4天","三九 第1天",
                "十九九第1天","夏至第2天","中伏第二十天天","三九第1第2天","末伏最后天","2026年三九第四日",
                "1900年末伏第4天","1900年一九最后一天","2100年三九第1天","2101年初伏第1天","末伏第" + String(repeating:"9",count:1000) + "天"] {
        XCTAssertNil(e.seasonDayJump(from:bad,reference:january))
    }
    print("Checked: \(count) daily San Fu and winter labels, month and year boundaries, last days and invalid inputs")
    checkWholeSeasonQueries()
}

private func checkWholeSeasonQueries() {
    let e = CalendarEngine(), january = e.date(2027,1,12)
    let bounds = e.supportedDates
    var count = 0
    for kind in [SeasonKind.winterNine,.sanFu] {
        for year in kind.supportedYears {
            let name = kind.rawValue
            let label = kind == .winterNine ? "\(year) 年冬至 · 数九" : "三伏"
            var ordinal = 0
            let periods = kind.periods(year:year,engine:e)
            for period in periods {
                for i in 1...period.duration {
                    ordinal += 1
                    let date = e.addingDays(i - 1,to:period.start)
                    let expected: CalendarEngine.SeasonDayLookup? = bounds.contains(date) ?
                        .match(date:date,label:"\(label)第\(ordinal)天 · \(period.name)第\(i)天") : nil
                    XCTAssertEqual(e.seasonDayJump(from:"\(year)年\(name)第\(ordinal)天",reference:january),expected)
                    if expected != nil {
                        let evening = e.calendar.dateInterval(of:.day,for:date)!.end.addingTimeInterval(-1)
                        XCTAssertEqual(e.seasonDayJump(from:"\(name)第\(DateFormats.chineseNumber(ordinal))天",reference:evening),expected)
                        count += 1
                    }
                    if date == periods.last?.end {
                        XCTAssertEqual(e.seasonDayJump(from:"\(year)年\(name)最后一天",reference:january),expected)
                    }
                }
            }
            let title = kind == .winterNine ? label : "\(year) 年三伏"
            XCTAssertEqual(e.seasonDayJump(from:"\(year)年\(name)第\(ordinal+1)天",reference:january),
                           .invalidDay(period:title,duration:ordinal))
        }
    }
    XCTAssertEqual(e.seasonDayJump(from:"数九第二十二天",reference:january),
                   .match(date:e.date(2027,1,12,hour:0),label:"2026 年冬至 · 数九第22天 · 三九第4天"))
    XCTAssertEqual(e.seasonDayJump(from:"2025年三伏天最后一天",reference:january),
                   .match(date:e.date(2025,8,18,hour:0),label:"三伏第30天 · 末伏第10天"))
    XCTAssertEqual(e.seasonDayJump(from:"2026年三伏天第三十一天",reference:january),
                   .match(date:e.date(2026,8,14,hour:0),label:"三伏第31天 · 末伏第1天"))
    for input in ["三伏天","数九","数九第03天","三伏天第1天后","数九第十一日","数九第九十十天","三伏天 第1天","1900年三伏第1天","2100年数九最后一天"] {
        XCTAssertNil(e.seasonDayJump(from:input,reference:january))
    }
    XCTAssertNil(e.supportedDate(from:"数九第22天"))
    XCTAssertEqual(count,23610)
    print("Checked: \(count) whole-season ordinals, complete and partial years, middle-period lengths, Chinese numbers and invalid days")
}
