import Foundation
import CalendarCore

func checkAnnualSchedules() {
    let e = CalendarEngine()
    let created = e.date(2026,12,27,hour:1,minute:23,second:45)
    var ids = Set<String>()
    func check(_ schedule: AnnualSchedule,count: Int) -> String {
        let bytes = schedule.iCalendar(engine:e,generatedAt:created)!
        let raw = String(decoding:bytes,as:UTF8.self)
        XCTAssertTrue(raw.hasPrefix("BEGIN:VCALENDAR\r\nVERSION:2.0\r\n") && raw.hasSuffix("END:VCALENDAR\r\n"))
        XCTAssertTrue(raw.components(separatedBy:"\r\n").allSatisfy { $0.utf8.count <= 75 })
        let text = raw.replacingOccurrences(of:"\r\n ",with:"")
        let lines = text.components(separatedBy:"\r\n")
        XCTAssertEqual(schedule.count,count)
        for line in ["BEGIN:VEVENT","END:VEVENT","TRANSP:TRANSPARENT","DTSTAMP:20261226T172345Z"] {
            XCTAssertEqual(lines.filter { $0 == line }.count,count)
        }
        XCTAssertTrue(lines.contains("X-WR-CALNAME:" + schedule.title))
        XCTAssertTrue(!text.contains("BEGIN:VALARM") && !text.contains("METHOD:"))
        let uid = lines.filter { $0.hasPrefix("UID:") }
        XCTAssertEqual(uid.count,count)
        for id in uid { XCTAssertTrue(ids.insert(id).inserted) }
        let again = String(decoding:schedule.iCalendar(engine:e,generatedAt:created.addingTimeInterval(60))!,as:UTF8.self)
        XCTAssertEqual(again.components(separatedBy:"\r\n").filter { $0.hasPrefix("UID:") },uid)
        return text
    }
    func season(_ kind: SeasonKind,_ year: Int) -> String {
        let periods = kind.periods(year:year,engine:e)
        return check(.season(year:year,kind:kind,periods:periods),count:kind == .winterNine ? 9 : 3)
    }
    let winter = season(.winterNine,2026)
    XCTAssertTrue(winter.contains("DTSTART;VALUE=DATE:20261231\r\nDTEND;VALUE=DATE:20270109\r\nSUMMARY:二九"))
    XCTAssertTrue(winter.contains("DTEND;VALUE=DATE:20270313\r\nSUMMARY:九九"))
    XCTAssertTrue(season(.winterNine,1900).contains("DTSTART;VALUE=DATE:190012"))
    XCTAssertTrue(season(.winterNine,2100).contains("DTEND;VALUE=DATE:210103"))
    XCTAssertTrue(season(.sanFu,2026).contains("DTSTART;VALUE=DATE:20260725\r\nDTEND;VALUE=DATE:20260814\r\nSUMMARY:中伏"))
    XCTAssertTrue(season(.sanFu,2025).contains("DTEND;VALUE=DATE:20250809\r\nSUMMARY:中伏"))

    let holidays = HolidayCalendar(engine:e).periods(in:2026,engine:e)
    let schedule = check(.holidays(year:2026,periods:holidays),count:13)
    XCTAssertTrue(schedule.contains("DTSTART;VALUE=DATE:20261001\r\nDTEND;VALUE=DATE:20261008\r\nSUMMARY:休 · 国庆节"))
    XCTAssertTrue(schedule.contains("DTSTART;VALUE=DATE:20261010\r\nDTEND;VALUE=DATE:20261011\r\nSUMMARY:班 · 调休补班"))
    XCTAssertNil(AnnualSchedule.holidays(year:2025,periods:[]).iCalendar(engine:e))
    let events = SolarTerms.events(year:2026,engine:e)
    let terms = check(.terms(year:2026,events:events),count:24)
    for event in events {
        let detail = "SUMMARY:\(event.name)\r\nDESCRIPTION:交节时刻约为北京时间 " + event.localTime(engine:e)
        XCTAssertTrue(terms.contains(detail))
    }

    // Exercise UTF-8 folding and make sure an untrusted holiday name stays in its TEXT property.
    let longName = String(repeating:"假期🌏",count:8)
    let name = longName + "\\,;\r\nATTENDEE:example\u{0}"
    let data = try! JSONEncoder().encode(["name":name,"status":"休"])
    var other = HolidayCalendar()
    other.coveredYears = [2032]
    other.entries = ["2032-02-29":try! JSONDecoder().decode(Holiday.self,from:data)]
    let unusual = AnnualSchedule.holidays(year:2032,periods:other.periods(in:2032,engine:e))
    let encoded = String(decoding:unusual.iCalendar(engine:e)!,as:UTF8.self)
    XCTAssertTrue(encoded.contains("\r\n ") && !encoded.contains("\r\nATTENDEE:"))
    let text = check(unusual,count:1)
    XCTAssertTrue(text.contains("DTEND;VALUE=DATE:20320301\r\nSUMMARY:休 · " + longName + "\\\\\\,\\;\\nATTENDEE:example\r\n"))
    print("Checked: \(ids.count) all-day events, stable IDs, UTC creation, exclusive dates, leap day, time labels and escaped UTF-8")
}
