import Foundation
import CalendarCore

func checkLunarMonths() {
    let e = CalendarEngine()
    XCTAssertEqual(CalendarEngine.supportedLunarYears,1900...2100)
    XCTAssertTrue(e.lunarMonths(in:1899).isEmpty)
    XCTAssertTrue(e.lunarMonths(in:2101).isEmpty)
    for (day,name) in [(1,"初一"),(10,"初十"),(19,"十九"),(20,"二十"),(29,"廿九"),(30,"三十")] {
        XCTAssertEqual(LunarDate.dayName(day),name)
    }
    XCTAssertEqual(LunarDate.dayName(0),"")
    XCTAssertEqual(LunarDate.dayName(31),"")

    var expected = e.supportedDates.lowerBound
    for year in CalendarEngine.supportedLunarYears {
        let months = e.lunarMonths(in:year)
        if year == 1900 {
            XCTAssertEqual(months.map(\.name),["冬月","腊月"])
            XCTAssertEqual(months.map(\.days),[11...29,1...30])
        } else {
            XCTAssertEqual(months.filter { !$0.isLeapMonth }.map(\.month),Array(1...12))
            XCTAssertTrue((12...13).contains(months.count))
        }
        if year == 2100 { XCTAssertEqual(months.last?.days,1...1) }
        if year == 2025 {
            let june = months.filter { $0.month == 6 }
            XCTAssertEqual(june.map(\.name),["六月","闰六月"])
            XCTAssertEqual(june.map(\.days),[1...30,1...29])
            XCTAssertEqual(june.first?.date(day:1,engine:e),e.date(2025,6,25,hour:0))
            XCTAssertEqual(june.last?.date(day:1,engine:e),e.date(2025,7,25,hour:0))
            XCTAssertNil(june.last?.date(day:30,engine:e))
        }
        if year == 2033 {
            let leap = months.first { $0.isLeapMonth }
            XCTAssertEqual(leap?.name,"闰冬月")
            XCTAssertEqual(leap?.date(day:1,engine:e),e.date(2033,12,22,hour:0))
        }
        // Check adjacent boundaries, including months cropped to a single selectable day.
        for month in months {
            XCTAssertEqual(month.year,year)
            XCTAssertNil(month.date(day:month.days.lowerBound - 1,engine:e))
            XCTAssertNil(month.date(day:month.days.upperBound + 1,engine:e))
            XCTAssertEqual(month.date(day:month.days.lowerBound,engine:e),expected)
            for day in [month.days.lowerBound,month.days.upperBound] {
                guard let date = month.date(day:day,engine:e) else { XCTAssertTrue(false); continue }
                let lunar = e.lunar(date)
                XCTAssertEqual(lunar.year,year)
                XCTAssertEqual(lunar.month,month.month)
                XCTAssertEqual(lunar.isLeapMonth,month.isLeapMonth)
                XCTAssertEqual(lunar.monthName,month.name)
                XCTAssertEqual(lunar.day,day)
                expected = e.calendar.dateInterval(of:.day,for:date)!.end
            }
        }
    }
    XCTAssertEqual(expected,e.date(2101,1,1,hour:0))

    // Some Foundation releases report day 0 on the first day of these months.
    for (start,number) in [(e.date(2057,9,28,hour:0),9),(e.date(2097,8,7,hour:0),7)] {
        let year = e.calendar.component(.year,from:start)
        let month = e.lunarMonths(in:year).first { $0.month == number && !$0.isLeapMonth }
        XCTAssertEqual(month?.days,1...30)
        XCTAssertEqual(e.lunar(start.addingTimeInterval(-1)).day,29)
        for day in 1...30 {
            let date = e.addingDays(day - 1,to:start)
            XCTAssertEqual(month?.date(day:day,engine:e),date)
            XCTAssertEqual(e.lunar(date).day,day)
            XCTAssertEqual(e.lunar(e.addingDays(1,to:date).addingTimeInterval(-1)).day,day)
        }
        XCTAssertEqual(e.lunar(e.addingDays(30,to:start)).day,1)
    }
    let shortDay = e.calendar.startOfDay(for:e.date(1942,1,31))
    let lunar = e.lunar(shortDay)
    let month = e.lunarMonths(in:lunar.year).first { $0.month == lunar.month && $0.isLeapMonth == lunar.isLeapMonth }
    XCTAssertEqual(month?.date(day:lunar.day,engine:e),shortDay)
    print("Checked: lunar month boundaries, leap months, date limits, day-zero corrections and historical time changes")
}
