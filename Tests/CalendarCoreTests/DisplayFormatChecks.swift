import Foundation
import CalendarCore

func checkDisplayFormats() {
    func systemFormat(_ pattern: String,_ engine: CalendarEngine) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = engine.calendar
        f.timeZone = engine.calendar.timeZone
        f.locale = Locale(identifier:"zh_CN")
        f.dateFormat = pattern
        return f
    }
    let patterns = ["yyyy","yy","MM","M","dd","d","EEEE","EEE","a","HH","hh","H","mm","ss",
                    "yyyy年 M月","yyyy年M月","yyyy年","M月d日","yyyy年M月d日","yyyy-MM-dd EEEE",
                    "yyyy-MM-dd HH:mm:ss","YYYY-'W'ww-e"]
    let e = CalendarEngine()
    let zones = ["Asia/Shanghai","UTC","America/Los_Angeles","Asia/Kathmandu"]
    let samples = [e.date(1901,1,1,hour:0),e.date(1942,1,31,hour:1),e.date(2000,2,29),
                   e.date(2026,12,31,hour:23,minute:59,second:59),e.date(2027,1,1,hour:0),
                   e.date(2100,12,31,hour:23,minute:59,second:59)]
    for zone in zones {
        let engine = CalendarEngine(timeZone:TimeZone(identifier:zone)!)
        for pattern in patterns {
            let reference = systemFormat(pattern,engine)
            for date in samples {
                XCTAssertEqual(engine.format(date,pattern),reference.string(from:date))
            }
        }
    }
    let tokens = ["yyyy","yy","MM","M","dd","d","HH","H","hh","mm","ss","weekday","weekShort"]
    let template = tokens.map { "{\($0)}" }.joined(separator:"|")
    let columns = tokens.map { $0 == "weekday" ? "EEEE" : ($0 == "weekShort" ? "EEE" : $0) }
    for id in [Calendar.Identifier.gregorian,.buddhist,.japanese,.chinese] {
        var local = e
        local.calendar = Calendar(identifier:id)
        local.calendar.timeZone = e.calendar.timeZone
        let references = columns.map { systemFormat($0,local) }
        let hours = (0...23).map { e.date(2026,1,1,hour:$0,minute:5,second:9) }
        for date in samples + hours + [e.date(399,1,3),e.date(2025,7,25)] {
            let expected = references.map { $0.string(from:date) }.joined(separator:"|")
            XCTAssertEqual(DateFormats.render(template,date:date,engine:local),expected)
        }
    }
    let midnight = samples[4]
    var adjusted = e
    adjusted.calendar.timeZone = TimeZone(secondsFromGMT:0)!
    XCTAssertEqual(adjusted.format(midnight,"yyyy-MM-dd HH:mm:ss"),"2026-12-31 16:00:00")
    XCTAssertEqual(e.format(midnight,"yyyy-MM-dd HH:mm:ss"),"2027-01-01 00:00:00")
    for id in [Calendar.Identifier.iso8601,.buddhist,.gregorian] {
        adjusted.calendar = Calendar(identifier:id)
        adjusted.calendar.timeZone = e.calendar.timeZone
        for first in [1,2] {
            adjusted.calendar.firstWeekday = first
            let pattern = "yyyy-MM-dd YYYY ww e"
            XCTAssertEqual(adjusted.format(midnight,pattern),systemFormat(pattern,adjusted).string(from:midnight))
        }
    }
    // Exercise eviction, then compare new and previously used keys from concurrent callers.
    for i in 0..<100 {
        XCTAssertEqual(e.format(midnight,"'prefix\(i)' yyyy"),"prefix\(i) 2027")
    }
    let engines = zones.map { CalendarEngine(timeZone:TimeZone(identifier:$0)!) }
    let stamp = "yyyy-MM-dd HH:mm:ss EEEE"
    let expected = engines.map { engine in
        let f = systemFormat(stamp,engine)
        return samples.map { f.string(from:$0) }
    }
    DispatchQueue.concurrentPerform(iterations:2400) { i in
        let zone = i % engines.count, day = i / engines.count % samples.count
        precondition(engines[zone].format(samples[day],stamp) == expected[zone][day])
    }
    print("Checked: \(patterns.count) display patterns, four time zones, calendar changes, eviction and concurrent formatting")
}
