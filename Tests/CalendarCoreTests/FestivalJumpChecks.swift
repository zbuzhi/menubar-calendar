import Foundation
import CalendarCore

func checkFestivalJumps() {
    let e = CalendarEngine()
    let names = ["春节","元宵节","端午节","七夕","中秋节","重阳节","腊八节","除夕",
                 "元旦","情人节","妇女节","劳动节","儿童节","国庆节","圣诞节"]
    let reference = e.date(2026,12,31,hour:23)
    var checked = 0
    for year in CalendarEngine.supportedYears {
        let january = e.date(year,1,1)
        var expected: [String:[Date]] = [:]
        for offset in 0..<e.days(from:january,to:e.date(year + 1,1,1)) {
            let date = e.calendar.startOfDay(for:e.addingDays(offset,to:january))
            for name in e.festivals(date) { expected[name,default:[]].append(date) }
            checked += 1
        }
        XCTAssertTrue(Set(expected.keys).isSubset(of:Set(names)))
        for name in names {
            let dates = expected[name] ?? []
            let short = name.count > 2 && name.hasSuffix("节") ? String(name.dropLast()) : name
            for (input,viewed) in [("\(year)年\(name)",reference),(short,january)] {
                let match = e.festivalJump(from:input,reference:viewed)
                XCTAssertEqual(match?.year,year)
                XCTAssertEqual(match?.name,name)
                XCTAssertEqual(match?.dates,dates)
            }
        }
    }
    XCTAssertEqual(checked,73_049)
    func dates(_ text: String) -> [Date]? { e.festivalJump(from:text,reference:reference)?.dates }
    XCTAssertEqual(dates(" 2022年腊八 "),[e.date(2022,1,10,hour:0),e.date(2022,12,30,hour:0)])
    XCTAssertEqual(dates("2023年腊八节"),[])
    XCTAssertEqual(dates("1901年除夕"),[e.date(1901,2,18,hour:0)])
    XCTAssertEqual(dates("2100年春节"),[e.date(2100,2,9,hour:0)])
    XCTAssertEqual(dates("2009年端午节"),[e.date(2009,5,28,hour:0)]) // Skip leap May.
    for input in ["2020年中秋节","2020年国庆"] {
        XCTAssertEqual(dates(input),[e.date(2020,10,1,hour:0)])
    }
    for input in ["","春","未知节","立春","中伏","三九","1900年腊八节","2101年元旦",
                  "２０２６年春节","26年春节","2026春节","2026年 春节","春节假期"] {
        XCTAssertNil(dates(input))
    }
    for input in ["春节","2022年腊八节","2020年中秋"] { XCTAssertNil(e.supportedDate(from:input)) }
    print("Checked: festival jumps against 73,049 calendar dates, aliases, overlaps and missing or repeated festivals")
}

func checkNextNamedDates() {
    let e = CalendarEngine()
    func next(_ query: String,_ today: Date) -> String? {
        e.nextNamedDate(from:query,now:today).map { e.key($0.date) }
    }
    let december = e.date(2026,12,26,hour:23,minute:59)
    XCTAssertEqual(next("下个春节",december),"2027-02-06")
    XCTAssertEqual(next(" 下一个三九 ",december),"2027-01-09")
    XCTAssertEqual(next("下次初伏",e.date(2026,7,14,hour:23)),"2026-07-15")
    XCTAssertEqual(next("下个腊八",e.date(2022,1,10,hour:0)),"2022-12-30")
    XCTAssertEqual(next("下一个腊八节",e.date(2022,12,30)),"2024-01-18")
    XCTAssertEqual(next("下次元旦",e.date(2099,12,31,hour:23)),"2100-01-01")
    XCTAssertNil(next("下次元旦",e.date(2100,1,1,hour:0)))
    XCTAssertNil(next("下个春节",e.supportedDates.upperBound))
    XCTAssertNil(next("下个一九",e.date(1900,12,1)))
    for input in ["下","下个","下周一","立春","下次三","下次2026年元旦","下个下个春节","下个未知节","明年初伏"] {
        XCTAssertNil(next(input,december))
    }
    for query in ["下个春节","下一个三九","下次初伏"] {
        XCTAssertNil(e.supportedDate(from:query))
        XCTAssertNil(e.jumpDate(from:query,now:december))
    }

    // The reference is a chronological list of actual day starts. Check the day
    // immediately before every occurrence as well as the occurrence itself.
    var starts: [String:[Date]] = [:]
    for year in CalendarEngine.supportedYears {
        for event in SolarTerms.events(year:year,engine:e) {
            starts[event.name,default:[]].append(e.calendar.startOfDay(for:event.date))
        }
    }
    for kind in [SeasonKind.sanFu,.winterNine] {
        for year in kind.supportedYears {
            for period in kind.periods(year:year,engine:e) where e.supportedDates.contains(period.start) {
                starts[period.name,default:[]].append(period.start)
            }
        }
    }
    XCTAssertEqual(starts.count,36)
    for (name,dates) in starts {
        let query = "下个" + name
        for (index,date) in dates.enumerated() {
            let previous = date.addingTimeInterval(-1)
            if e.supportedDates.contains(previous) {
                XCTAssertEqual(e.nextNamedDate(from:query,now:previous)?.date,date)
            }
            let expected = index + 1 < dates.count ? dates[index + 1] : nil
            XCTAssertEqual(e.nextNamedDate(from:query,now:date)?.date,expected)
        }
    }
    print("Checked: next named date, winter rollover, skipped and repeated Laba, and next-day semantics at 36 annual markers")
}
