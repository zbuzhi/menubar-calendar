import Foundation
import CoreGraphics
import CalendarCore


var failures = 0
func XCTAssertEqual<T: Equatable>(_ actual: T, _ expected: T, file: StaticString = #filePath, line: UInt = #line) {
    if actual != expected { print("FAIL \(file):\(line): \(actual) != \(expected)"); failures += 1 }
}
func XCTAssertTrue(_ value: Bool, file: StaticString = #filePath, line: UInt = #line) { if !value { print("FAIL \(file):\(line): expected true"); failures += 1 } }
func XCTAssertNil<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) { if value != nil { print("FAIL \(file):\(line): expected nil"); failures += 1 } }

final class CalendarEngineTests {
    let e = CalendarEngine()
    func testSupportedDateInput() {
        XCTAssertEqual(e.supportedDate(from:" \t2028-02-29\n"),e.date(2028,2,29,hour:0))
        XCTAssertEqual(e.supportedDate(from:"1901-01-01"),e.supportedDates.lowerBound)
        XCTAssertEqual(e.supportedDate(from:"2100-12-31"),e.date(2100,12,31,hour:0))
        for input in ["1900-12-31","2101-01-01","2025-02-29","2100-02-29","2028-04-31","2028-00-00",
                      "2028-1-1","2028/02/29","2028-+2-29","2028- 2-29","２０２８-０２-２９","  "] {
            XCTAssertNil(e.supportedDate(from:input))
        }
    }
    func testLunarNewYearAndLeapMonth() {
        let before = e.lunar(e.date(2026,2,16)), after = e.lunar(e.date(2026,2,17))
        XCTAssertEqual(before.yearName,"乙巳"); XCTAssertEqual(before.animal,"蛇")
        XCTAssertEqual(after.yearName,"丙午"); XCTAssertEqual(after.animal,"马")
        XCTAssertEqual(after.month,1); XCTAssertEqual(after.day,1)
        let leap = e.lunar(e.date(2025,7,25))
        XCTAssertTrue(leap.isLeapMonth); XCTAssertEqual(leap.monthName,"闰六月"); XCTAssertEqual(leap.day,1)
        let october = e.lunar(e.date(2026,10,21))
        XCTAssertEqual(october.month,9); XCTAssertEqual(october.day,12)
    }
    func testJumpDate() {
        let now = e.date(2026,12,31,hour:23)
        for (input,key) in [("今天","2026-12-31"),("明天","2027-01-01"),("昨天","2026-12-30"),
                            ("下周一","2027-01-04"),("下周日","2027-01-10"),(" +7 ","2027-01-07"),
                            ("-1","2026-12-30"),("20280229","2028-02-29"),("2028/2/29","2028-02-29"),
                            ("2028-02-29","2028-02-29"),("3.15","2026-03-15"),("1/1","2026-01-01")] {
            XCTAssertEqual(e.jumpDate(from:input,now:now),e.supportedDate(from:key))
        }
        for input in ["", "20260229","2027/2/29","2.30","1..2","2028-02/07","12-0002","下周","---1","++7","+9999999999999999999"] {
            XCTAssertNil(e.jumpDate(from:input,now:now))
        }
        let leap = e.date(2028,2,29,hour:23,minute:59,second:59)
        let start = e.date(2028,2,29,hour:0)
        for template in DateFormats.copyDefaults + ["{yyyy}年{M}月{d}日 {weekday}"] {
            let text = DateFormats.render(template,date:leap,engine:e)
            XCTAssertEqual(e.jumpDate(from:text,now:now),template.contains("{yyyy}") ? start : nil)
            if text != e.key(leap) { XCTAssertNil(e.supportedDate(from:text)) }
        }
        for text in ["2028年2月29日","2028 年 2 月 29 日"," \t2028年2月29日 07:05\n","2028-02-29 00:00"] {
            XCTAssertEqual(e.jumpDate(from:text,now:now),start)
            XCTAssertNil(e.supportedDate(from:text))
        }
        XCTAssertEqual(e.jumpDate(from:"2100年12月31日 23:59:59",now:now),e.date(2100,12,31,hour:0))
        for text in ["2028年2月29日 星期三","2027年2月29日","2101年1月1日","2028-02-29 24:00",
                     "2028年2月29日 23:60","2028/02/29 12:59:60","2028年2月29日 9:05","07:05",
                     "日期2028年2月29日","2028年2月29日备注","2028-02-29 12:00 UTC"] {
            XCTAssertNil(e.jumpDate(from:text,now:now))
        }
        XCTAssertNil(e.jumpDate(from:"-1",now:e.supportedDates.lowerBound))
        XCTAssertNil(e.jumpDate(from:"明天",now:e.supportedDates.upperBound))
        for year in CalendarEngine.supportedYears {
            let date = e.date(year,12,31,hour:23,minute:59)
            XCTAssertEqual(e.key(date),e.format(date,"yyyy-MM-dd"))
        }
        testSeasonalJump()
    }
    func testRelativeWeekdays() {
        let monday = e.date(2026,12,28,hour:0)
        let names = ["一","二","三","四","五","六","日","天"]
        let namedWeeks = [("上",-1),("",0),("本",0),("这",0),("下",1),("下下",2)]
        for firstWeekday in [1,2] {
            var local = e
            local.calendar.firstWeekday = firstWeekday
            for today in 0...6 {
                let now = e.addingDays(today + 1,to:monday).addingTimeInterval(-1)
                for (index,name) in names.enumerated() {
                    let day = min(index,6)
                    for unit in ["周","星期"] {
                        for (prefix,week) in namedWeeks {
                            let input = prefix + unit + name
                            XCTAssertEqual(local.jumpDate(from:input,now:now),e.addingDays(week * 7 + day,to:monday))
                        }
                        for prefix in ["下个","下一个"] {
                            let date = e.addingDays(day + (day <= today ? 7 : 0),to:monday)
                            XCTAssertEqual(local.jumpDate(from:prefix + unit + name,now:now),date)
                        }
                    }
                }
            }
        }
        XCTAssertEqual(e.jumpDate(from:" 这周四 ",now:e.date(2024,2,28)),e.date(2024,2,29,hour:0))
        XCTAssertEqual(e.jumpDate(from:"上星期日",now:e.date(2024,3,1)),e.date(2024,2,25,hour:0))
        XCTAssertNil(e.jumpDate(from:"上周日",now:e.supportedDates.lowerBound))
        XCTAssertNil(e.jumpDate(from:"下一个周日",now:e.supportedDates.upperBound))
        for query in ["上周","下下星期","周七","周0","下下下周五","周星期五","明周六","去年周日","下周一早上"] {
            XCTAssertNil(e.jumpDate(from:query,now:monday))
        }
        for query in ["周五","上周日","下下周一","下一个星期二"] {
            XCTAssertNil(e.supportedDate(from:query))
            XCTAssertNil(e.nextNamedDate(from:query,now:monday))
        }
    }
    func testSeasonalJump() {
        let bounds = e.supportedDates
        let january = e.date(2027,1,1)
        func check(_ input: String,_ reference: Date,_ expected: Date,_ name: String,winterYear: Int? = nil) {
            let jump = e.seasonalJump(from:input,reference:reference)
            guard bounds.contains(expected) else { XCTAssertNil(jump); return }
            XCTAssertEqual(jump?.date,e.calendar.startOfDay(for:expected))
            XCTAssertTrue(jump?.label.contains(name) == true)
            if let winterYear { XCTAssertTrue(jump?.label.contains(String(winterYear)) == true) }
        }
        for year in CalendarEngine.supportedYears {
            let reference = e.date(year,6,15)
            for term in SolarTerms.events(year:year,engine:e) {
                check(term.name,reference,term.date,term.name)
                check("\(year)年\(term.name)",january,term.date,term.name)
            }
            for period in SeasonKind.sanFu.periods(year:year,engine:e) {
                check(period.name,reference,period.start,period.name)
                check("\(year)年\(period.name)",january,period.start,period.name)
            }
        }
        for year in SeasonKind.winterNine.supportedYears {
            let periods = SeasonKind.winterNine.periods(year:year,engine:e)
            for period in periods {
                check("\(year)年\(period.name)",january,period.start,period.name,winterYear:year)
                if year >= CalendarEngine.supportedYears.lowerBound {
                    check(period.name,e.date(year,12,1),period.start,period.name,winterYear:year)
                }
                if year < CalendarEngine.supportedYears.upperBound {
                    check(period.name,e.date(year + 1,1,1,hour:0),period.start,period.name,winterYear:year)
                }
            }
        }
        // The last day of 九九 still refers to the previous winter. The next day switches years.
        let end = SeasonKind.winterNine.periods(year:2026,engine:e).last!.end
        let next = e.addingDays(1,to:end)
        let third = e.date(2027,1,9,hour:0)
        check("  2026年三九  ",next,third,"三九",winterYear:2026)
        check("三九",next.addingTimeInterval(-1),third,"三九",winterYear:2026)
        check("三九",next,SeasonKind.winterNine.periods(year:2027,engine:e)[2].start,"三九",winterYear:2027)
        check(" 立春 ",e.date(2026,1,1),e.date(2026,2,4),"立春")
        check("2026年中伏",january,e.date(2026,7,25),"中伏")
        for input in ["","  ","春","三伏","数九","初九","冬至日","2026立春","26年立春","02026年立春",
                      "２０２６年立春","+2026年立春","2026 年三九","2026年 三九","立 春","2026年中伏后",
                      "1899年九九","1900年立春","1900年末伏","1900年一九","2100年三九","2101年小寒"] {
            XCTAssertNil(e.seasonalJump(from:input,reference:january))
        }
        for input in ["立春","2026年中伏","2026年三九"] { XCTAssertNil(e.supportedDate(from:input)) }
    }
    func testDayTitles() {
        for engine in [e,CalendarEngine(timeZone:TimeZone(secondsFromGMT:0)!)] {
            for year in CalendarEngine.supportedYears {
                let day = engine.date(year,12,31,hour:23,minute:59)
                XCTAssertEqual(engine.dayTitle(day),engine.format(day,"yyyy年M月d日 EEEE"))
                XCTAssertEqual(engine.dayTitle(day,includingYear:false),engine.format(day,"M月d日 EEEE"))
            }
        }
        let january = e.date(2027,1,1,hour:0)
        XCTAssertEqual(e.dayTitle(january),"2027年1月1日 星期五")
        XCTAssertEqual(e.dayTitle(january.addingTimeInterval(-1)),"2026年12月31日 星期四")
        XCTAssertEqual(CalendarEngine(timeZone:TimeZone(secondsFromGMT:0)!).dayTitle(january),"2026年12月31日 星期四")
    }
    func testMonthGridDoesNotDropSixthWeek() {
        let feb = e.monthDays(e.date(2026,2,1))
        XCTAssertEqual(feb.count,35); XCTAssertEqual(e.key(feb.first!),"2026-01-26")
        let march = e.monthDays(e.date(2026,3,1))
        XCTAssertEqual(march.count,42); XCTAssertEqual(e.key(march.last!),"2026-04-05")
        let sunday = e.monthDays(e.date(2026,2,1),mondayFirst:false)
        XCTAssertEqual(sunday.count,28)
    }
    func testZodiacBoundaryAndYearRollover() {
        XCTAssertEqual(e.zodiac(e.date(2026,10,22)).name,"天秤座")
        XCTAssertEqual(e.zodiac(e.date(2026,10,23)).name,"天蝎座")
        XCTAssertEqual(e.zodiac(e.date(2026,10,23)).day,1)
        XCTAssertEqual(e.zodiac(e.date(2026,1,1)).name,"摩羯座")
        XCTAssertEqual(e.zodiac(e.date(2026,1,1)).day,11)
    }
    func testYearProgressBoundaries() {
        let start = e.progress(e.date(2026,1,1,hour:0),lunar:false)
        XCTAssertEqual(start.day,1); XCTAssertEqual(start.fraction,0)
        XCTAssertEqual(e.progress(e.date(2024,12,31),lunar:false).total,366)
        let lunarStart = e.progress(e.date(2026,2,17,hour:0),lunar:true)
        XCTAssertEqual(lunarStart.day,1); XCTAssertEqual(lunarStart.fraction,0)
        XCTAssertEqual(e.progress(e.date(2025,8,1),lunar:true).total,384)
        let now = e.date(2026,12,10,hour:16)
        for lunar in [false,true] {
            XCTAssertEqual(e.progressForDay(e.date(2026,12,10,hour:0),lunar:lunar,now:now).fraction,
                           e.progress(now,lunar:lunar).fraction)
            XCTAssertEqual(e.progressForDay(e.date(2026,12,9,hour:17),lunar:lunar,now:now).fraction,
                           e.progress(e.date(2026,12,9,hour:0),lunar:lunar).fraction)
        }
    }
    func testISOWeekUsesWeekYear() {
        XCTAssertEqual(e.week(e.date(2021,1,1),iso:true).year,2020)
        XCTAssertEqual(e.week(e.date(2021,1,1),iso:true).week,53)
        XCTAssertEqual(e.week(e.date(2021,1,1),iso:false).week,1)
    }
    func testTraditionalClockQuarterAndMidnight() {
        XCTAssertEqual(e.traditionalTime(e.date(2026,10,21,hour:15,minute:45)),"申时三刻")
        XCTAssertEqual(e.traditionalTime(e.date(2026,10,21,hour:23)),"子时初刻")
        XCTAssertEqual(e.traditionalTime(e.date(2026,10,21,hour:0)),"子时四刻")
        XCTAssertEqual(e.traditionalTime(e.date(2026,10,21,hour:20,minute:32)),"戌时六刻")
    }
    func testFormatSeparatorsAndChineseAndOptionalFields() {
        let date = e.date(2026,10,21,hour:20,minute:32,second:34)
        XCTAssertEqual(DateFormats.render("{yyyy} 年 {M} 月 {d} 日 {HH}:{mm}:{ss}",date:date,engine:e),"2026 年 10 月 21 日 20:32:34")
        XCTAssertEqual(DateFormats.render("{cnShortYear}.{cnMonth}.{cnDay}",date:date,engine:e),"二六.十.二十一")
        XCTAssertEqual(DateFormats.render("{yyyy}-{MM}-{dd}[ · {term}]",date:date,engine:e),"2026-10-21")
        XCTAssertEqual(DateFormats.render("{yyyy}-{MM}-{dd}[ · {term}]",date:e.date(2026,10,23),engine:e),"2026-10-23 · 霜降")
        XCTAssertEqual(DateFormats.render("{HH}[ · 节气 {term}] / {HH} {unknown}",date:date,engine:e),"20 / 20 {unknown}")
        XCTAssertEqual(DateFormats.render("👨‍👩‍👧[ · 节气 {term}]\r\n{dd}",date:e.date(2026,10,23),engine:e),"👨‍👩‍👧 · 节气 霜降 23")
        let editable = "👨‍👩‍👧 {yyyy}-{MM} [ · {term}] {"
        XCTAssertEqual(DateFormats.templateParts(editable).joined(),editable)
        XCTAssertEqual(DateFormats.templateParts(editable).first,"👨‍👩‍👧")
        XCTAssertEqual(DateFormats.templateParts(editable).last,"{")
        XCTAssertEqual(DateFormats.render(String(repeating:"日",count:161),date:date,engine:e).count,160)
        XCTAssertEqual(DateFormats.refreshInterval(for:"{yyyy}-{MM}-{dd}"),60)
        XCTAssertEqual(DateFormats.refreshInterval(for:"{HH}:{mm}"),60)
        XCTAssertEqual(DateFormats.refreshInterval(for:"{HH}:{mm}:{ss}"),1)
        XCTAssertEqual(DateFormats.refreshInterval(for:"{HH}:{mm}[:{ss}]"),1)
    }
    func testSeasonMenu() {
        let base = DateFormats.defaultMenuTemplate, seasonal = DateFormats.seasonMenuTemplate
        XCTAssertEqual(base,"{M}月{d}日 {weekShort} {HH}:{mm}")
        XCTAssertEqual(DateFormats.refreshInterval(for:seasonal),60)
        XCTAssertEqual(DateFormats.templateParts(seasonal).joined(),seasonal)
        for (date,title) in [
            (e.date(2026,12,22,hour:0),"12月22日 周二 00:00 · 一九第1天"),
            (e.date(2027,1,12,hour:9,minute:5),"1月12日 周二 09:05 · 三九第4天"),
            (e.date(2027,3,13,hour:0),"3月13日 周六 00:00"),
            (e.date(2026,8,13,hour:23,minute:59),"8月13日 周四 23:59 · 中伏第20天"),
            (e.date(2026,8,14,hour:0),"8月14日 周五 00:00 · 末伏第1天"),
            (e.date(2027,8,19,hour:0),"8月19日 周四 00:00")
        ] {
            XCTAssertEqual(DateFormats.render(seasonal,date:date,engine:e),title)
        }
        for (kind,year) in [(SeasonKind.winterNine,2026),(.sanFu,2026),(.sanFu,2027)] {
            let rows = kind.periods(year:year,engine:e)
            for row in rows {
                for offset in 0..<row.duration {
                    let day = e.addingDays(offset,to:row.start)
                    let initial = DateFormats.render(base,date:day,engine:e)
                    XCTAssertEqual(DateFormats.render(seasonal,date:day,engine:e),initial + " · \(row.name)第\(offset + 1)天")
                }
            }
            for day in [rows.first!.start.addingTimeInterval(-1),e.addingDays(1,to:rows.last!.end)] {
                XCTAssertEqual(DateFormats.render(seasonal,date:day,engine:e),DateFormats.render(base,date:day,engine:e))
            }
        }
        print("Checked: menu preset, all nine winter periods, short and long summers and midnight transitions")
    }
    func testSolarTermModelAndDayOne() {
        // Civil dates at which the previous low-order longitude estimate crossed midnight.
        // Dates use the calendar's historical Asia/Shanghai time zone.
        let boundaries = [
            ("1912-10-09","寒露"),("1917-12-08","大雪"),("1919-08-08","立秋"),
            ("1923-02-19","雨水"),("1950-04-20","谷雨"),("1951-12-23","冬至"),
            ("2014-03-06","惊蛰"),("2016-07-07","小暑"),("2045-07-07","小暑"),
            ("2047-03-06","惊蛰"),("2051-03-20","春分"),("2082-01-20","大寒"),
            ("2084-03-20","春分"),("2097-05-05","立夏")
        ]
        for (key,name) in boundaries {
            let day = e.supportedDate(from:key)!
            XCTAssertEqual(SolarTerms.on(day,engine:e)?.name,name)
            XCTAssertEqual(e.seasonalJump(from:name,reference:day)?.date,day)
            XCTAssertEqual(e.nextNamedDate(from:"下个" + name,now:e.addingDays(-1,to:day))?.date,day)
        }
        let start = e.date(1951,12,23,hour:0)
        XCTAssertNil(WinterNine(date:start.addingTimeInterval(-1),engine:e))
        XCTAssertEqual(WinterNine(date:start,engine:e)?.title,"一九第1天")
        XCTAssertEqual(e.seasonDayJump(from:"三九第1天",reference:e.date(1952,1,1)),
                       .match(date:e.date(1952,1,10,hour:0),label:"1951 年冬至 · 三九第1天"))
        let midnight = SolarTerms.events(year:1979,engine:e)[1]
        XCTAssertEqual(e.key(midnight.date),"1979-01-20")
        XCTAssertEqual(midnight.localTime(engine:e),"23:59")
        let events = SolarTerms.events(year:2026,engine:e)
        XCTAssertEqual(events.count,24)
        XCTAssertEqual(e.key(events[2].date),"2026-02-04")
        for (index,time) in [(2,"04:02"),(6,"02:40"),(11,"16:25"),(14,"19:43"),(23,"04:50")] {
            XCTAssertEqual(events[index].localTime(engine:e),time)
        }
        let spring = events[2].date
        XCTAssertTrue(spring > e.date(2026,2,4,hour:4,minute:2))
        XCTAssertTrue(spring < e.date(2026,2,4,hour:4,minute:2,second:10))
        XCTAssertTrue(e.stemMonth(spring.addingTimeInterval(-1)) != e.stemMonth(spring))
        XCTAssertEqual(SolarTerms.events(year:2026,engine:CalendarEngine(timeZone:TimeZone(secondsFromGMT:0)!)),events)
        XCTAssertEqual(e.key(events[19].date),"2026-10-23")
        // In the bundled table, 小寒 lands exactly at midnight in UTC+11.
        // The end of the preceding civil day must be excluded.
        let east = CalendarEngine(timeZone:TimeZone(secondsFromGMT:11 * 3600)!)
        let edge = east.date(2068,1,6,hour:0)
        let first = SolarTerms.events(year:2068,engine:east)[0]
        XCTAssertEqual(first.date,edge)
        XCTAssertNil(SolarTerms.on(edge.addingTimeInterval(-1),engine:east))
        XCTAssertEqual(SolarTerms.surrounding(edge.addingTimeInterval(-1),engine:east).next,first)
        XCTAssertEqual(SolarTerms.on(edge,engine:east),first)
        XCTAssertEqual(SolarTerms.surrounding(edge,engine:east).current,first)
        let utc = CalendarEngine(timeZone:TimeZone(secondsFromGMT:0)!)
        XCTAssertEqual(SolarTerms.on(utc.date(2026,2,3,hour:0),engine:utc),events[2])
        XCTAssertNil(SolarTerms.on(utc.date(2026,2,4,hour:0),engine:utc))
        let around = SolarTerms.surrounding(e.date(2026,10,23,hour:0),engine:e)
        XCTAssertEqual(around.current.name,"霜降")
        XCTAssertEqual(e.days(from:around.current.date,to:e.date(2026,10,23)),0)
        let names = ["小寒","大寒","立春","雨水","惊蛰","春分","清明","谷雨","立夏","小满","芒种","夏至",
                     "小暑","大暑","立秋","处暑","白露","秋分","寒露","霜降","立冬","小雪","大雪","冬至"]
        for year in CalendarEngine.supportedYears {
            let terms = SolarTerms.events(year:year,engine:e)
            XCTAssertEqual(terms.map(\.name),names)
            var previous = SolarTerms.events(year:year - 1,engine:e).last!
            let january = SolarTerms.surrounding(e.date(year,1,1,hour:0),engine:e)
            XCTAssertEqual(january.current,previous)
            XCTAssertEqual(january.current.name,"冬至")
            XCTAssertEqual(terms.first,january.next)
            for (index,term) in terms.enumerated() {
                XCTAssertEqual(term.index,index)
                XCTAssertEqual(e.calendar.component(.year,from:term.date),year)
                XCTAssertEqual(e.calendar.component(.month,from:term.date),index / 2 + 1)
                XCTAssertTrue(previous.date < term.date)
                let day = e.calendar.dateInterval(of:.day,for:term.date)!
                let before = SolarTerms.surrounding(day.start.addingTimeInterval(-1),engine:e)
                XCTAssertEqual(before.current,previous)
                XCTAssertEqual(before.next,term)
                XCTAssertEqual(SolarTerms.surrounding(day.start,engine:e).current,term)
                XCTAssertEqual(SolarTerms.on(day.start,engine:e),term)
                XCTAssertEqual(SolarTerms.on(day.end.addingTimeInterval(-1),engine:e),term)
                XCTAssertNil(SolarTerms.on(day.end,engine:e))
                previous = term
            }
        }
    }
    func testWinterNine() {
        let names = ["一九","二九","三九","四九","五九","六九","七九","八九","九九"]
        for year in [1900,2023,2025,2026,2027,2099,2100] {
            let solstice = e.calendar.startOfDay(for:SolarTerms.events(year:year,engine:e)[23].date)
            XCTAssertNil(WinterNine(date:solstice.addingTimeInterval(-1),engine:e))
            for offset in 0..<81 {
                let morning = e.addingDays(offset,to:solstice)
                let nine = WinterNine(date:morning,engine:e)
                XCTAssertEqual(nine?.name,names[offset/9])
                XCTAssertEqual(nine?.day,offset%9+1)
                XCTAssertEqual(nine,WinterNine(date:e.addingDays(1,to:morning).addingTimeInterval(-1),engine:e))
            }
            XCTAssertNil(WinterNine(date:e.addingDays(81,to:solstice),engine:e))
        }
        XCTAssertEqual(WinterNine(date:e.date(2026,12,22,hour:0),engine:e)?.title,"一九第1天")
        XCTAssertEqual(WinterNine(date:e.date(2026,12,31),engine:e)?.title,"二九第1天")
        XCTAssertEqual(WinterNine(date:e.date(2027,1,9),engine:e)?.title,"三九第1天")
        XCTAssertEqual(WinterNine(date:e.date(2024,2,29),engine:e)?.title,"八九第7天")
        XCTAssertEqual(DateFormats.render("{M}月{d}日[ · {winterNine}]",date:e.date(2027,1,10),engine:e),"1月10日 · 三九第2天")
        XCTAssertEqual(DateFormats.render("{M}月{d}日[ · {winterNine}]",date:e.date(2027,4,10),engine:e),"4月10日")
    }
    func testSanFu() {
        let template = "{M}月{d}日[ · {sanFu}][ · {winterNine}]"
        XCTAssertEqual(DateFormats.render(template,date:e.date(2026,8,13),engine:e),"8月13日 · 中伏第20天")
        XCTAssertEqual(DateFormats.render(template,date:e.date(2026,8,24),engine:e),"8月24日")
        XCTAssertEqual(DateFormats.render(template,date:e.date(2026,12,31),engine:e),"12月31日 · 二九第1天")
        let leapFifth = e.date(2009,6,27)
        let leap = e.lunar(leapFifth)
        XCTAssertEqual(leap.monthName + leap.dayName,"闰五月初五")
        let festivals: [(Date,[String])] = [
            (e.date(2020,10,1),["中秋节","国庆节"]), (e.date(2026,10,1),["国庆节"]),
            (e.date(2026,2,16),["除夕"]), (e.date(2026,2,17),["春节"]), (e.date(2026,12,25),["圣诞节"]),
            (e.date(2009,5,28),["端午节"]), (leapFifth,[])
        ]
        for (date,expected) in festivals {
            let lunar = e.lunar(date)
            XCTAssertEqual(e.festivals(date,lunarDate:lunar),expected)
            XCTAssertEqual(e.festivals(date),expected)
            XCTAssertEqual(e.festival(date,lunarDate:lunar),expected.first)
            XCTAssertEqual(e.festival(date),expected.first)
        }
        for (year,july,august,length) in [(1901,21,10,10),(2023,11,10,20),(2025,20,9,10),
                                         (2026,15,14,20),(2035,18,7,10),(2100,17,16,20)] {
            let first = e.date(year,7,july,hour:0)
            let last = e.date(year,8,august,hour:0)
            XCTAssertNil(SanFu(date:first.addingTimeInterval(-1),engine:e))
            XCTAssertEqual(SanFu(date:first,engine:e)?.title,"初伏第1天")
            XCTAssertEqual(SanFu(date:e.addingDays(10,to:first),engine:e)?.title,"中伏第1天")
            XCTAssertEqual(SanFu(date:last.addingTimeInterval(-1),engine:e)?.title,"中伏第\(length)天")
            XCTAssertEqual(SanFu(date:last,engine:e)?.title,"末伏第1天")
            let end = e.addingDays(10,to:last)
            XCTAssertEqual(SanFu(date:end.addingTimeInterval(-1),engine:e)?.title,"末伏第10天")
            XCTAssertNil(SanFu(date:end,engine:e))
        }
        XCTAssertEqual(e.stemDay(e.date(2026,7,15)),"庚寅日")
        XCTAssertEqual(e.stemDay(e.date(2000,1,6)),"癸亥日")
        XCTAssertEqual(e.stemDay(e.date(2000,1,7)),"甲子日")
        // Independent check by walking the civil calendar and counting actual 庚 days.
        for year in CalendarEngine.supportedYears {
            let terms = SolarTerms.events(year:year,engine:e)
            func geng(_ count: Int,from term: SolarTerm) -> Date {
                var candidate = e.calendar.startOfDay(for:term.date)
                var remaining = count
                for _ in 0..<(10 * count) {
                    if e.stemDay(candidate).hasPrefix("庚") { remaining -= 1 }
                    if remaining == 0 { break }
                    candidate = e.addingDays(1,to:candidate)
                }
                return candidate
            }
            let first = geng(3,from:terms[11])
            let middle = geng(4,from:terms[11])
            let last = geng(1,from:terms[14])
            let length = e.days(from:middle,to:last)
            XCTAssertTrue(length == 10 || length == 20)
            XCTAssertNil(SanFu(date:e.addingDays(-1,to:first),engine:e))
            for (name,start,duration) in [("初伏",first,10),("中伏",middle,length),("末伏",last,10)] {
                for index in 0..<duration {
                    let result = SanFu(date:e.addingDays(index,to:start),engine:e)
                    XCTAssertEqual(result?.title,"\(name)第\(index + 1)天")
                    XCTAssertEqual(result?.duration,duration)
                }
            }
            XCTAssertNil(SanFu(date:e.addingDays(10,to:last),engine:e))
        }
    }
    func testHolidayOverridesWeekendsAndUnknownYears() {
        let h = HolidayCalendar(engine:e)
        XCTAssertEqual(h.status(e.date(2026,10,10),engine:e)?.status,.work)
        XCTAssertEqual(h.status(e.date(2026,10,1),engine:e)?.status,.rest)
        XCTAssertEqual(h.workDays(from:e.date(2026,10,1),to:e.date(2026,10,10),engine:e),3)
        XCTAssertEqual(h.workDays(from:e.date(2026,10,10),to:e.date(2026,10,1),engine:e),3)
        XCTAssertEqual(h.workDays(from:e.date(2027,1,1,hour:0),to:e.date(2027,1,1,hour:23),engine:e),0)
        XCTAssertEqual(h.workDays(from:e.date(2026,12,31),to:e.date(2027,1,2),engine:e),0)
        XCTAssertNil(h.workDays(from:e.date(2027,12,31),to:e.date(2028,1,2),engine:e))
        let yearStart = e.date(2026,1,1), yearEnd = e.date(2026,12,31)
        let expected = (1...e.days(from:yearStart,to:yearEnd)).filter { offset in
            let day = e.addingDays(offset,to:yearStart)
            return h.status(day,engine:e).map { $0.status == .work } ?? !e.calendar.isDateInWeekend(day)
        }.count
        XCTAssertEqual(h.workDays(from:yearStart,to:yearEnd,engine:e),expected)
        XCTAssertEqual(h.workDays(from:yearEnd,to:yearStart,engine:e),expected)
        XCTAssertEqual(h.nextBreak(after:e.date(2026,10,1),engine:e)?.date,e.date(2026,10,1,hour:0))
        XCTAssertEqual(h.nextBreak(after:e.date(2026,2,14),engine:e)?.name,"春节")
        XCTAssertEqual(h.nextBreak(after:e.date(2026,10,10),engine:e)?.date,e.date(2027,1,1,hour:0))
        XCTAssertEqual(h.nextBreak(after:e.date(2027,1,1),engine:e)?.name,"元旦")
        XCTAssertNil(h.nextBreak(after:e.date(2027,10,10),engine:e))
        checkBundledHolidayPlan()
        var singleBreak = h
        singleBreak.entries = ["2026-12-31":h.entries["2026-10-01"]!]
        let end = e.date(2026,12,31,hour:0)
        XCTAssertEqual(singleBreak.nextBreak(after:e.addingDays(-369,to:end),engine:e)?.date,end)
        XCTAssertNil(singleBreak.nextBreak(after:e.addingDays(-370,to:end),engine:e))
    }
    func testSettingsPlacementPreservesCalendarAtEitherEdge() {
        let screen = CGRect(x:0,y:0,width:1440,height:875)
        for anchor in [CGRect(x:1370,y:880,width:60,height:24), CGRect(x:30,y:880,width:60,height:24)] {
            let collapsed = WorkspacePlacement(anchor:anchor,visibleFrame:screen,calendarHeight:690,settings:false)
            let expanded = WorkspacePlacement(anchor:anchor,visibleFrame:screen,calendarHeight:690,settings:true)
            XCTAssertTrue(expanded.frame.minX >= screen.minX)
            XCTAssertTrue(expanded.frame.maxX <= screen.maxX)
            let calendarX = expanded.frame.minX + (expanded.settingsOnLeft ? expanded.settingsWidth + 1 : 0)
            XCTAssertEqual(calendarX,collapsed.frame.minX)
            XCTAssertEqual(expanded.frame.maxY,collapsed.frame.maxY)
        }
    }
    func testSettingsPlacementHandlesSmallAndSecondaryScreens() {
        for screen in [CGRect(x:0,y:0,width:1024,height:700), CGRect(x:-1920,y:100,width:1920,height:1055)] {
            let anchor = CGRect(x:screen.maxX-70,y:screen.maxY+4,width:60,height:24)
            let placement = WorkspacePlacement(anchor:anchor,visibleFrame:screen,calendarHeight:900,settings:true)
            XCTAssertTrue(placement.frame.minX >= screen.minX)
            XCTAssertTrue(placement.frame.maxX <= screen.maxX)
            XCTAssertTrue(placement.frame.minY >= screen.minY)
            XCTAssertTrue(placement.frame.maxY <= screen.maxY)
            XCTAssertTrue(placement.settingsWidth >= 320)
            XCTAssertTrue(placement.settingsOnLeft)
        }
        let narrow = CGRect(x:-480,y:50,width:390,height:540)
        let short = CGRect(x:0,y:0,width:800,height:145)
        for screen in [narrow,short] {
            let anchor = CGRect(x:screen.maxX-70,y:screen.maxY+4,width:60,height:24)
            let placement = WorkspacePlacement(anchor:anchor,visibleFrame:screen,calendarHeight:690,settings:true)
            XCTAssertTrue(screen.contains(placement.frame))
            XCTAssertTrue(placement.calendarWidth <= screen.width)
            XCTAssertTrue(placement.calendarHeight > 0 && placement.settingsHeight > 0)
            XCTAssertEqual(placement.calendarHeight+placement.settingsHeight+1,placement.frame.height)
        }
        let secondary = CGRect(x:-1440,y:100,width:1440,height:875)
        let offset = CGRect(x:-63.75,y:979.25,width:51,height:24)
        for scale: CGFloat in [1,2] {
            let placement = WorkspacePlacement(anchor:offset,visibleFrame:secondary,calendarHeight:690,settings:false,scale:scale)
            XCTAssertEqual(placement.frame.minX * scale,(placement.frame.minX * scale).rounded())
            XCTAssertEqual(placement.frame.maxY * scale,(placement.frame.maxY * scale).rounded())
            XCTAssertTrue(secondary.contains(placement.frame))
        }
        let hiddenMenu = WorkspacePlacement(anchor:.zero,visibleFrame:secondary,calendarHeight:690,settings:true)
        XCTAssertEqual(hiddenMenu.frame.maxY,secondary.maxY - 4)
        XCTAssertTrue(secondary.contains(hiddenMenu.frame))
    }
    func testHoverSpringCanReverseWithoutResettingVelocity() {
        var spring = HoverSpring(position:.zero)
        spring.target = CGPoint(x:120,y:30)
        for _ in 0..<8 { spring.step(seconds:1.0/120,response:0.28,damping:0.82) }
        let speed = spring.velocity
        let position = spring.position
        spring.target = CGPoint(x:-80,y:70)
        XCTAssertEqual(spring.velocity,speed)
        XCTAssertEqual(spring.position,position)
        for _ in 0..<300 { spring.step(seconds:1.0/120,response:0.28,damping:0.82) }
        XCTAssertTrue(spring.isSettled)
        XCTAssertTrue(abs(spring.position.x + 80) < 0.1)
        XCTAssertTrue(abs(spring.position.y - 70) < 0.1)
    }
    func testHoverSpringIsStableAcrossRefreshRatesAndStalls() {
        var slow = HoverSpring(position:.zero), fast = slow
        slow.target = CGPoint(x:240,y:120); fast.target = slow.target
        for _ in 0..<120 { slow.step(seconds:1.0/60,response:0.28,damping:0.82) }
        for _ in 0..<240 { fast.step(seconds:1.0/120,response:0.28,damping:0.82) }
        XCTAssertTrue(hypot(slow.position.x-fast.position.x,slow.position.y-fast.position.y) < 0.1)
        fast.target = CGPoint(x:-100,y:0)
        fast.step(seconds:3,response:0.28,damping:0.82)
        XCTAssertTrue(fast.position.x.isFinite && fast.velocity.dx.isFinite)
    }
    func testIconSizeCannotExceedDateFont() {
        XCTAssertEqual(CalendarMetrics.iconSize(6),6)
        XCTAssertEqual(CalendarMetrics.iconSize(12.5),12.5)
        XCTAssertEqual(CalendarMetrics.iconSize(100),CalendarMetrics.dateFontSize)
        XCTAssertEqual(CalendarMetrics.iconSize(-10),CalendarMetrics.iconSizeRange.lowerBound)
        XCTAssertEqual(CalendarMetrics.iconSize(.nan),6)
        XCTAssertEqual(CalendarMetrics.iconSize(.infinity),6)
        XCTAssertEqual(CalendarMetrics.dayCellHeight(compact:true,icons:false,secondaryLabels:false),32)
        XCTAssertEqual(CalendarMetrics.dayCellHeight(compact:true,icons:false,secondaryLabels:true),43)
        XCTAssertEqual(CalendarMetrics.dayCellHeight(compact:true,icons:true,secondaryLabels:true),58)
        XCTAssertTrue(e.supportedDates.contains(e.date(1901,1,1,hour:0)))
        XCTAssertTrue(e.supportedDates.contains(e.date(2100,12,31,hour:23,minute:59)))
        XCTAssertTrue(!e.supportedDates.contains(e.date(2101,1,1,hour:0)))
    }
    func testThemeAccentsRemainReadable() {
        XCTAssertEqual(Set(ThemeColors.names).count,12)
        func blend(_ foreground: RGBColor,_ background: RGBColor,_ opacity: Double) -> RGBColor {
            RGBColor(foreground.red*opacity+background.red*(1-opacity),
                     foreground.green*opacity+background.green*(1-opacity),
                     foreground.blue*opacity+background.blue*(1-opacity))
        }
        for name in ThemeColors.names {
            XCTAssertTrue(ThemeColors.selection(name).contrast(with:RGBColor(1,1,1)) >= 4.5)
            XCTAssertTrue(ThemeColors.ink(name,dark:false).contrast(with:RGBColor(0.98,0.98,0.98)) >= 4.5)
            XCTAssertTrue(ThemeColors.ink(name,dark:true).contrast(with:RGBColor(0.12,0.12,0.12)) >= 4.5)
            // The settings card retains 94% neutral backing even at extreme desktops.
            for desktop in [RGBColor(0,0,0),RGBColor(1,1,1)] {
                XCTAssertTrue(ThemeColors.ink(name,dark:false).contrast(with:blend(RGBColor(1,1,1),desktop,0.94)) >= 4.5)
                XCTAssertTrue(ThemeColors.ink(name,dark:true).contrast(with:blend(RGBColor(0.12,0.12,0.12),desktop,0.94)) >= 4.5)
            }
            let selected = ThemeColors.selection(name)
            XCTAssertTrue(blend(RGBColor(1,1,1),selected,0.9).contrast(with:selected) >= 4.5)
            XCTAssertTrue(!ThemeColors.title(name).isEmpty)
        }
    }
    func testMoonPhaseIsBounded() {
        for year in [1901,2000,2026,2100] {
            let m = MoonPhase(date:e.date(year,1,1))
            XCTAssertTrue((0..<1).contains(m.fraction)); XCTAssertTrue((0...1).contains(m.illumination))
        }
    }
}

func checkNoteRanges() {
    let engine = CalendarEngine(), anchor = engine.date(2027,1,3)
    let week = NoteDateRange(scope:.week,anchor:anchor,from:anchor,through:anchor,engine:engine)
    XCTAssertEqual(week.start,"2026-12-28"); XCTAssertEqual(week.end,"2027-01-03")
    XCTAssertTrue(week.contains("2026-12-28") && week.contains("2027-01-03") && !week.contains("2027-01-04"))
    let leap = engine.date(2028,2,12)
    let month = NoteDateRange(scope:.month,anchor:leap,from:leap,through:leap,engine:engine)
    XCTAssertEqual(month.start,"2028-02-01"); XCTAssertEqual(month.end,"2028-02-29")
    let custom = NoteDateRange(scope:.custom,anchor:anchor,from:engine.date(2027,2,4),through:anchor,engine:engine)
    XCTAssertEqual(custom.start,"2027-01-03"); XCTAssertEqual(custom.end,"2027-02-04")
    XCTAssertTrue(NoteDateRange(scope:.all,anchor:anchor,from:anchor,through:anchor,engine:engine).contains("2020-01-01"))
    let nextDay = NoteDateScope.day.shiftedAnchor(engine.date(2028,2,28),by:1,calendar:engine.calendar)!
    XCTAssertEqual(engine.key(nextDay),"2028-02-29")
    let nextWeek = NoteDateScope.week.shiftedAnchor(anchor,by:1,calendar:engine.calendar)!
    let shiftedWeek = NoteDateRange(scope:.week,anchor:nextWeek,from:anchor,through:anchor,engine:engine)
    XCTAssertEqual(shiftedWeek.start,"2027-01-04"); XCTAssertEqual(shiftedWeek.end,"2027-01-10")
    let january = engine.date(2028,1,31)
    let february = NoteDateScope.month.shiftedAnchor(january,by:1,calendar:engine.calendar)!
    let march = NoteDateScope.month.shiftedAnchor(february,by:1,calendar:engine.calendar)!
    XCTAssertEqual(engine.key(february),"2028-02-01"); XCTAssertEqual(engine.key(march),"2028-03-01")
    let previousYear = NoteDateScope.month.shiftedAnchor(january,by:-1,calendar:engine.calendar)!
    XCTAssertEqual(engine.key(previousYear),"2027-12-01")
    XCTAssertTrue(NoteDateScope.custom.shiftedAnchor(anchor,by:1,calendar:engine.calendar) == nil)
    XCTAssertTrue(NoteDateScope.all.shiftedAnchor(anchor,by:1,calendar:engine.calendar) == nil)
    print("Checked: note ranges, inclusive boundaries, Monday weeks across years and leap months")
}

@main struct CheckRunner { static func main() async {
let options = Array(CommandLine.arguments.dropFirst())
if options.first == "--validate-holidays" {
    guard options.count == 2, !options[1].hasPrefix("--") else {
        print("Usage: --validate-holidays <directory>")
        exit(2)
    }
    do {
        let root = URL(fileURLWithPath:options[1],isDirectory:true)
        let manifest = try JSONDecoder().decode(HolidayManifest.self,from:Data(contentsOf:root.appendingPathComponent("index.json")))
        for year in manifest.years.keys.sorted() {
            let item = manifest.years[year]!
            let data = try Data(contentsOf:root.appendingPathComponent(item.path))
            XCTAssertEqual(HolidayRepository.sha256(data),item.sha256)
            let entries = try HolidayRepository.decode(data,year:Int(year)!,version:item.version)
            print("Validated application decoder: \(year), \(entries.count) entries")
        }
    } catch { print("Invalid holiday dataset: \(error)"); exit(1) }
    if failures > 0 { exit(1) }
    return
}
if options.first == "--live-holidays" {
    let requested = options.dropFirst().compactMap(Int.init)
    guard requested.count == options.count - 1 else {
        print("Usage: --live-holidays [year ...]")
        exit(2)
    }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("calendar-live-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at:directory) }
    let repository = HolidayRepository(directory:directory)
    for year in requested.isEmpty ? [2026,2027] : requested {
        let record = await repository.load(year:year)
        print("Live year=\(year) entries=\(record.entries.count) complete=\(record.complete) provider=\(record.provider) status=\(record.outcome)")
    }
    return
}
let checks = CalendarEngineTests()
let focused: [String:() async -> Void] = [
    "--verify-break-countdown":checkBreakCountdown,
    "--verify-calendar-colors": {
        checks.testThemeAccentsRemainReadable()
        print("Checked: 12 calendar ink pairs and selected-day contrast")
    },
    "--verify-calendar-export":checkAnnualSchedules,
    "--verify-date-input":{
        checks.testSupportedDateInput()
        checks.testJumpDate()
        checks.testRelativeWeekdays()
    },
    "--verify-formats":{
        checks.testFormatSeparatorsAndChineseAndOptionalFields()
        checks.testDayTitles()
        checkDisplayFormats()
    },
    "--verify-holiday-input":checkHolidayLookup,
    "--verify-holiday-plan":{
        checks.testHolidayOverridesWeekendsAndUnknownYears()
        checkDateCalculations()
        checkImminentMakeup()
        checkNoteWorkdays()
    },
    "--verify-holiday-repository":checkHolidayRepository,
    "--verify-long-queries":checkLongDateQueries,
    "--verify-moon":{
        checks.testMoonPhaseIsBounded()
        checkMoonDays()
    },
    "--verify-season-days":{
        checks.testSeasonalJump()
        checkSeasonDayQueries()
    },
    "--verify-season-menu":checks.testSeasonMenu,
    "--verify-season-schedules":checkSeasonSchedules,
    "--verify-season-span":checkSeasonSpans,
    "--verify-solar-terms":{
        checks.testSolarTermModelAndDayOne()
        checks.testWinterNine()
        checks.testSanFu()
        print("Checked: midnight crossings, local term times, instant-based stem months, winter and San Fu anchors")
    },
    "--verify-workday-coverage":checkWorkdayIntervals,
    "--verify-workday-search":checkWorkdayInputs
]
if options == ["--list"] {
    print(focused.keys.sorted().joined(separator:"\n"))
    return
}
if !options.isEmpty {
    if let unknown = options.first(where:{ focused[$0] == nil }) {
        print("Unknown check \(unknown). Use --list to show the available groups.")
        exit(2)
    }
    var seen = Set<String>()
    for option in options where seen.insert(option).inserted {
        print("Running \(option)")
        await focused[option]?()
    }
    if failures > 0 { exit(1) }
    return
}
checks.testSupportedDateInput(); print("Checked: strict date input, leap days and supported year boundaries")
checks.testJumpDate(); print("Checked: interactive date shorthand, relative dates and stable storage keys")
checks.testLunarNewYearAndLeapMonth(); print("Checked: testLunarNewYearAndLeapMonth")
checkLunarMonths()
checks.testDayTitles(); print("Checked: full and abbreviated Chinese day headings, weekdays and timezone boundaries")
checks.testMonthGridDoesNotDropSixthWeek(); print("Checked: testMonthGridDoesNotDropSixthWeek")
checks.testZodiacBoundaryAndYearRollover(); print("Checked: testZodiacBoundaryAndYearRollover")
checks.testYearProgressBoundaries(); print("Checked: testYearProgressBoundaries")
checks.testISOWeekUsesWeekYear(); print("Checked: testISOWeekUsesWeekYear")
checks.testTraditionalClockQuarterAndMidnight(); print("Checked: testTraditionalClockQuarterAndMidnight")
checks.testFormatSeparatorsAndChineseAndOptionalFields(); print("Checked: testFormatSeparatorsAndChineseAndOptionalFields")
checkDisplayFormats()
checks.testSeasonMenu()
checks.testSolarTermModelAndDayOne(); print("Checked: testSolarTermModelAndDayOne")
checks.testWinterNine(); print("Checked: all 81 winter days, winter solstice, leap days, year rollover and optional templates")
checks.testSanFu(); print("Checked: San Fu in all 200 supported years, including Geng term dates and midnight boundaries")
checkSeasonSchedules()
checkSeasonSpans()
checkAnnualSchedules()
checkSeasonDayQueries()
checkFestivalJumps()
checkNextNamedDates()
checks.testRelativeWeekdays(); print("Checked: relative weekdays, week starts, leap day, year boundaries and next occurrence")
checks.testHolidayOverridesWeekendsAndUnknownYears(); print("Checked: testHolidayOverridesWeekendsAndUnknownYears")
checks.testMoonPhaseIsBounded(); print("Checked: testMoonPhaseIsBounded")
checkMoonDays()
checks.testSettingsPlacementPreservesCalendarAtEitherEdge(); print("Checked: settings preserve calendar position")
checks.testSettingsPlacementHandlesSmallAndSecondaryScreens(); print("Checked: small and secondary screens")
checks.testHoverSpringCanReverseWithoutResettingVelocity(); print("Checked: continuous hover retargeting")
checks.testHoverSpringIsStableAcrossRefreshRatesAndStalls(); print("Checked: hover refresh rates and stalls")
checks.testIconSizeCannotExceedDateFont(); print("Checked: continuous icon range and invalid values")
checks.testThemeAccentsRemainReadable(); print("Checked: accent and selection text contrast")
checkNoteRanges()
checkNoteQueries()
checkNoteActions()
checkDateCalculations()
checkWorkdayIntervals()
checkWorkdayInputs()
checkHolidayLookup()
checkLongDateQueries()
checkImminentMakeup()
checkBreakCountdown()
checkCivilDayBoundaries()
checkNoteWorkdays()
checkNoteRecovery()
checkMonthSwipes()
await checkHolidayRepository()
checkBelowPlacement()
if failures > 0 { print("FAILED: \(failures) assertions"); exit(1) }
print("All core check groups passed.")
} }
