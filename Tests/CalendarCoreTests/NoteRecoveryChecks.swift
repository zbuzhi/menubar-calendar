import Foundation
import CalendarCore

func checkNoteRecovery() {
    let now = CalendarEngine().date(2026,12,10)
    let localTag = NoteTag(name:"工作",color:"blue")
    let original = NoteEntry(date:"2026-12-10",text:"本机新内容",tagIDs:[localTag.id],now:now)
    let local = NoteDocument(tags:[localTag],entries:[original])
    var old = original
    old.text = "备份里的旧内容"
    let sameID = NoteTag(id:localTag.id,name:"旧分类",color:"green")
    let sameName = NoteTag(name:localTag.name,color:"orange")
    let newTag = NoteTag(name:"外出",color:"purple")
    let historical = NoteEntry(date:"1899-12-31",text:"跨年记录",tagIDs:[sameName.id,sameID.id,newTag.id],
                               isCompleted:true,dueMinutes:630,now:now)
    let empty = NoteEntry(date:"2028-02-29",text:" \n ",now:now)
    let timed = NoteEntry(date:empty.date,dueMinutes:720,now:now)
    let incoming = NoteDocument(tags:[sameID,sameName,newTag],entries:[old,historical,empty,timed])
    let data = try! incoming.encoded()
    let plan = try! NoteRecovery(backup:data,local:local)
    XCTAssertEqual(plan.local,local)
    XCTAssertEqual(plan.existingEntries,1)
    XCTAssertEqual(plan.conflictingEntries,1)
    XCTAssertEqual(plan.ignoredDrafts,1)
    XCTAssertEqual(plan.addedTags,1)
    XCTAssertEqual(plan.addedEntries,2)
    XCTAssertEqual(plan.merged.tags,[localTag,newTag])
    var remapped = historical
    remapped.tagIDs = [localTag.id,newTag.id]
    XCTAssertEqual(plan.merged.entries,[original,remapped,timed])
    let repeated = try! NoteRecovery(backup:data,local:plan.merged)
    XCTAssertTrue(!repeated.hasChanges)
    XCTAssertEqual(repeated.conflictingEntries,1)
    XCTAssertEqual(repeated.merged,plan.merged)

    var legacy = incoming
    legacy.schemaVersion = 2
    legacy.tags[2].color = nil
    let migrated = try! NoteRecovery(backup:legacy.encoded(),local:local)
    XCTAssertEqual(migrated.merged.tags.last?.color,"blue")
    XCTAssertNil(try? NoteRecovery(backup:Data("{}".utf8),local:local))
    var invalid = incoming
    invalid.schemaVersion = NoteDocument.currentVersion + 1
    XCTAssertNil(try? NoteRecovery(backup:invalid.encoded(),local:local))
    invalid = incoming
    invalid.entries.append(historical)
    XCTAssertNil(try? NoteRecovery(backup:invalid.encoded(),local:local))
    invalid = incoming
    invalid.entries[0].tagIDs = [UUID()]
    XCTAssertNil(try? NoteRecovery(backup:invalid.encoded(),local:local))
    invalid = incoming
    for malformed in ["2027-02-29","2028-2-29","2028-02-30","2028-00-01","无日期"] {
        invalid.entries[1].date = malformed
        XCTAssertNil(try? NoteRecovery(backup:invalid.encoded(),local:local))
    }
    print("Checked: JSON recovery preserves local notes, reuses tags, validates dates and stays idempotent")
}
