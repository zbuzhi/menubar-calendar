import CalendarCore
import Foundation

func checkNoteWorkdays() {
    let engine = CalendarEngine(), now = engine.date(2026,10,9,hour:23,minute:59)
    let tag = NoteTag(name:"工作")
    let old = NoteEntry(date:"2025-12-31",text:"旧任务",tagIDs:[tag.id])
    let today = NoteEntry(date:"2026-10-09",text:"今日任务",tagIDs:[tag.id],dueMinutes:480,now:now)
    let tomorrow = NoteEntry(date:"2026-10-10",text:"明日任务",tagIDs:[tag.id])
    let done = NoteEntry(date:"2026-10-01",text:"完成任务",tagIDs:[tag.id],isCompleted:true,dueMinutes:900,now:now)
    let other = NoteEntry(date:"2026-10-08",text:"其他任务")
    let draft = NoteEntry(date:"2026-10-09",text:"正在编辑",tagIDs:[tag.id])
    let notes = NoteDocument(tags:[tag],entries:[old,today,tomorrow,done,other,draft])
    let range = NoteDateRange(through:now,engine:engine)
    var query = NoteQuery(range:range,tagID:tag.id,text:"任务",completion:.incomplete)
    let results = query.results(in:notes,preserving:draft.id)
    let matches: Set<UUID> = [old.id,today.id]
    XCTAssertEqual(results.matchingIDs,matches)
    XCTAssertEqual(Set(results.displayed.map(\.id)),matches.union([draft.id]))
    XCTAssertEqual(query.matchingIDs(in:notes),matches)
    let selected = query.exportSource(in:notes,selectedIDs:Set(notes.entries.map(\.id)))
    XCTAssertEqual(Set(selected.entries.map(\.id)),matches)
    let exported = query.exportSource(in:notes).exportEntries(from:range.start,through:range.end,tagIDs:[tag.id],includeUntagged:false)
    XCTAssertEqual(Set(exported.map(\.id)),matches)
    let midnight = engine.date(2026,10,10,hour:0)
    XCTAssertEqual(range.dateBounds(engine:engine)?.upperBound,midnight.addingTimeInterval(-1))
    XCTAssertEqual(range.insertionDate(anchor:midnight,now:now,engine:engine),engine.date(2026,10,9,hour:0))
    query.range = NoteDateRange(through:midnight,engine:engine)
    XCTAssertEqual(query.matchingIDs(in:notes),matches.union([tomorrow.id]))

    var holidays = HolidayCalendar(engine:engine)
    var moved = notes, expected = notes
    let changed = now.addingTimeInterval(120)
    let move = moved.postponeToNextWorkday([today.id,tomorrow.id,done.id],holidays:holidays,engine:engine,now:changed)
    XCTAssertEqual(move?.count,3)
    XCTAssertNil(move?.commonDay)
    expected.entries[1].date = "2026-10-10" // Saturday makeup workday.
    expected.entries[2].date = "2026-10-12"
    expected.entries[3].date = "2026-10-08"
    for index in 1...3 { expected.entries[index].updatedAt = changed }
    XCTAssertEqual(moved,expected)
    let beforeBreak = NoteEntry(date:"2026-09-30",text:"节前任务")
    var sameDay = NoteDocument(tags:[tag],entries:[beforeBreak,done])
    let common = sameDay.postponeToNextWorkday([beforeBreak.id,done.id],holidays:holidays,engine:engine)
    XCTAssertEqual(common?.commonDay,engine.date(2026,10,8,hour:0))
    XCTAssertEqual(sameDay.entries.map(\.date),["2026-10-08","2026-10-08"])

    let yearEnd = NoteEntry(date:"2026-12-31",text:"跨年任务")
    var batch = NoteDocument(tags:[tag],entries:[today,yearEnd])
    let original = batch
    XCTAssertNil(batch.postponeToNextWorkday([today.id,UUID()],holidays:holidays,engine:engine))
    XCTAssertEqual(batch,original)
    holidays.coveredYears.remove(2027)
    XCTAssertNil(batch.postponeToNextWorkday([today.id,yearEnd.id],holidays:holidays,engine:engine))
    XCTAssertEqual(batch,original)
    holidays = HolidayCalendar(engine:engine)
    XCTAssertEqual(batch.postponeToNextWorkday([yearEnd.id],holidays:holidays,engine:engine)?.count,1)
    XCTAssertEqual(batch.entries.map(\.date),["2026-10-09","2027-01-04"])
    let spring = NoteEntry(date:"2027-02-04",text:"节后复工",tagIDs:[tag.id],dueMinutes:540)
    var nextYear = NoteDocument(tags:[tag],entries:[spring])
    XCTAssertEqual(nextYear.postponeToNextWorkday([spring.id],holidays:holidays,engine:engine)?.count,1)
    XCTAssertEqual(nextYear.entries.first?.date,"2027-02-14")
    XCTAssertEqual(nextYear.entries.first?.dueMinutes,540)
    XCTAssertEqual(nextYear.entries.first?.tagIDs,[tag.id])
    for key in ["2026-02-30","2100-12-31","1899-10-01"] {
        batch.entries[1].date = key
        let unchanged = batch
        XCTAssertNil(batch.postponeToNextWorkday([today.id,yearEnd.id],holidays:holidays,engine:engine))
        XCTAssertEqual(batch,unchanged)
    }
    print("Checked: through-today note filters, exports and atomic workday moves")
}
