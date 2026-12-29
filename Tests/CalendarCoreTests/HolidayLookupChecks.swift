import Foundation
import CalendarCore

func checkHolidayLookup() {
    let e = CalendarEngine()
    var table = HolidayCalendar(engine:e)
    let selected = e.date(2027,7,1), today = e.date(2026,12,26,hour:23,minute:59)
    func lookup(_ text: String,now: Date? = nil) -> HolidayCalendar.Lookup? {
        table.holidayJump(from:text,reference:selected,now:now ?? today,engine:e)
    }
    func expect(_ query: String,_ date: String,_ start: String,_ end: String,line: UInt = #line) {
        guard case let .match(period,result) = lookup(query) else {
            XCTAssertTrue(false,line:line)
            return
        }
        XCTAssertEqual(result,e.supportedDate(from:date),line:line)
        XCTAssertEqual(period.start,e.supportedDate(from:start),line:line)
        XCTAssertEqual(period.end,e.supportedDate(from:end),line:line)
    }
    XCTAssertEqual(e.festivalJump(from:"春节",reference:selected)?.dates.first.map(e.key),"2027-02-06")
    for text in ["春节假期","春节假期首日","2027年春节假期开始","下个春节假期","  春节假期第1天\n"] {
        expect(text,"2027-02-05","2027-02-05","2027-02-13")
    }
    for suffix in ["第九天","第9天","末日","结束","最后一天"] {
        expect("春节假期" + suffix,"2027-02-13","2027-02-05","2027-02-13")
    }
    expect("2026年春节假期第二天","2026-02-16","2026-02-15","2026-02-23")
    expect("下一个假期第三天","2027-01-03","2027-01-01","2027-01-03")
    expect("下次补班","2027-01-31","2027-01-31","2027-01-31")
    expect("清明假期","2027-04-03","2027-04-03","2027-04-05")
    expect("端午节假期最后一天","2027-06-09","2027-06-09","2027-06-09")
    expect("中秋假期","2027-09-15","2027-09-15","2027-09-15")
    for name in ["国庆","国庆节","十一"] {
        expect(name + "假期第3天","2027-10-03","2027-10-01","2027-10-07")
    }
    for name in ["五一","劳动节"] {
        expect(name + "假期","2027-05-01","2027-05-01","2027-05-05")
    }
    for (input,count) in [("春节假期第0天",9),("端午假期第二天",1),("2026年中秋节假期第4天",3),("下个假期第99天",3)] {
        guard case let .invalidDay(_,duration) = lookup(input) else { XCTAssertTrue(false); continue }
        XCTAssertEqual(duration,count)
    }
    for text in ["春节","国庆","清明","下个春节","下个工作日","三九第4天","假期","下次","补班","2027年假期",
                 "2027年补班","春节假期第01天","探亲假期","春节假期 第2天","下个2027年春节假期",
                 "春节假期第十十天","下次补班第2天","假期" + String(repeating:"春",count:20000)] {
        XCTAssertNil(lookup(text))
    }
    XCTAssertEqual(lookup("2028年春节假期"),.missingHolidayYear(2028))
    XCTAssertEqual(lookup("1900年春节假期"),.outOfRange)
    XCTAssertEqual(lookup("2101年春节假期"),.outOfRange)
    XCTAssertEqual(lookup("下次补班",now:e.date(2100,12,31)),.outOfRange)

    // Independent list of period starts (not the days within an ongoing break).
    let starts = ["2026-01-01","2026-02-15","2026-04-04","2026-05-01","2026-06-19","2026-09-25","2026-10-01",
                  "2027-01-01","2027-02-05","2027-04-03","2027-05-01","2027-06-09","2027-09-15","2027-10-01"]
    let shifts = ["2026-01-04","2026-02-14","2026-02-28","2026-05-09","2026-09-20","2026-10-10",
                  "2027-01-31","2027-02-14","2027-05-08","2027-09-26","2027-10-09"]
    for i in 0..<730 {
        let day = e.addingDays(i,to:e.date(2026,1,1,hour:i % 24,minute:59)), key = e.key(day)
        for (query,dates) in [("下个假期",starts),("下一个补班",shifts)] {
            let result = lookup(query,now:day)
            if let target = dates.first(where:{ $0 > key }) {
                guard case let .match(period,date) = result else { XCTAssertTrue(false); continue }
                XCTAssertEqual(date,e.supportedDate(from:target))
                XCTAssertEqual(period.start,date)
                XCTAssertEqual(period.status,query == "下个假期" ? .rest : .work)
            } else {
                XCTAssertEqual(result,.missingHolidayYear(2028))
            }
        }
    }
    table.coveredYears.remove(2026)
    XCTAssertEqual(lookup("下次补班"),.missingHolidayYear(2026))
    XCTAssertEqual(lookup("下个元旦假期"),.missingHolidayYear(2026))
    if case let .match(_,result) = lookup("下个假期",now:e.date(2026,12,31)) {
        XCTAssertEqual(e.key(result),"2027-01-01")
    } else { XCTAssertTrue(false) }
    table.entries.removeValue(forKey:"2027-09-15")
    XCTAssertEqual(lookup("中秋假期"),.noBreak(year:2027,name:"中秋节"))
    table.entries["2027-10-08"] = table.entries["2026-09-25"]
    expect("中秋假期","2027-10-01","2027-10-01","2027-10-08")
    expect("国庆假期最后一天","2027-10-08","2027-10-01","2027-10-08")
    print("Checked: holiday endpoints and ordinals, aliases, merged and missing entries, 1,460 next-break and makeup lookups")
}
