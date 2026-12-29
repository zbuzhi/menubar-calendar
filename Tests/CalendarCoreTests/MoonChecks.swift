import Foundation
import CalendarCore

func checkMoonDays() {
    let e = CalendarEngine()
    // US Naval Observatory, phases from 2026-12-01, UT + 8 hours.
    let published = [
        (2026,12,1,14,8,"下弦月"),(2026,12,9,8,52,"新月"),(2026,12,17,13,42,"上弦月"),
        (2026,12,24,9,28,"满月"),(2026,12,31,2,59,"下弦月"),(2027,1,8,4,24,"新月"),
        (2027,1,16,4,34,"上弦月"),(2027,1,22,20,17,"满月")
    ]
    for (year,month,day,hour,minute,name) in published {
        let date = e.date(year,month,day,hour:hour,minute:minute)
        let result = MoonDay(date:date,engine:e)
        XCTAssertEqual(result.name,name)
        XCTAssertEqual(result.events[0].name,name)
        XCTAssertTrue(abs(result.events[0].date.timeIntervalSince(date)) <= 61)
        XCTAssertEqual(result.noon,MoonPhase(date:e.date(year,month,day)))
    }
    let late = MoonDay(date:e.date(1955,7,26),engine:e)
    XCTAssertEqual(late.events[0].localTime(engine:e),"23:59")
    XCTAssertEqual(late.name,"上弦月")
    XCTAssertEqual(MoonDay(date:e.date(1955,7,27),engine:e).name,"盈凸月")
    XCTAssertEqual(MoonDay(date:e.date(2023,2,13),engine:e).name,"亏凸月")
    XCTAssertEqual(MoonDay(date:e.date(2023,2,14),engine:e).name,"下弦月")
    let oldYear = MoonDay(date:e.date(2026,12,31),engine:e)
    XCTAssertEqual(oldYear.events.map { e.key($0.date) },["2026-12-31","2027-01-08","2027-01-16","2027-01-22"])
    let before = e.date(2026,12,23)
    XCTAssertEqual(MoonDay(date:before,engine:e).name,"盈凸月")
    XCTAssertEqual(MoonDay(date:e.date(2026,12,25),engine:e).name,"亏凸月")
    print("Checked: published UT phases, day rollover on both sides of midnight, cross-year dates and adjacent waxing and waning labels")

    var count = 0, phases = 0
    var previous: MoonEvent?
    var date = e.date(1901,1,1)
    let limit = e.supportedDates.upperBound
    while date <= limit {
        let moon = MoonDay(date:date,engine:e)
        let interval = e.calendar.dateInterval(of:.day,for:date)!
        XCTAssertEqual(moon,MoonDay(date:interval.start,engine:e))
        XCTAssertEqual(moon,MoonDay(date:interval.end.addingTimeInterval(-1),engine:e))
        XCTAssertEqual(moon.events.count,4)
        XCTAssertEqual(Set(moon.events.map(\.name)).count,4)
        let first = moon.events[0]
        XCTAssertTrue(first.date >= interval.start && first.date.timeIntervalSince(interval.start) < 10 * 86400)
        if first.date < interval.end {
            phases += 1
            XCTAssertEqual(moon.name,first.name)
            XCTAssertEqual(MoonPhase(date:first.date).fraction,first.fraction)
            if first.fraction == 0 { XCTAssertEqual(MoonPhase(date:first.date).age,0) }
            if let previous {
                XCTAssertEqual(first.fraction,(previous.fraction + 0.25).truncatingRemainder(dividingBy:1))
                XCTAssertTrue((5*86400...10*86400).contains(first.date.timeIntervalSince(previous.date)))
            }
            previous = first
        } else {
            XCTAssertTrue(!moon.events.map(\.name).contains(moon.name))
        }
        XCTAssertTrue((0..<30).contains(moon.noon.age))
        XCTAssertTrue((0..<1).contains(moon.noon.fraction) && (0...1).contains(moon.noon.illumination))
        count += 1
        date = e.addingDays(1,to:date)
    }
    XCTAssertEqual(count,73049)
    XCTAssertEqual(phases,9895)
    XCTAssertTrue(MoonDay(date:e.date(2100,12,31),engine:e).events[1].date > limit)
    XCTAssertTrue(MoonDay(date:e.date(1850,1,1),engine:e).events.isEmpty)
    print("Checked: \(count) days at three instants, \(phases) events with matching names, phase order and supported boundaries")
}
