#!/usr/bin/env swift
import AppKit

// Update only the existing local installation. Keep the running app intact until
// the staged bundle and a rollback archive have both passed verification.
let files = FileManager.default
let identifier = "com.perpetualcalendar.mac"
let installed = URL(fileURLWithPath:"/Applications/不知时日历.app",isDirectory:true)
let build = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent(".build/local-app.noindex",isDirectory:true)
let candidate = build.appendingPathComponent(installed.lastPathComponent,isDirectory:true)
let binary = "Contents/MacOS/PerpetualCalendar"

struct InstallError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

func run(_ command: String,_ arguments: String...) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath:command)
    process.arguments = arguments
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw InstallError("\(command) 执行失败") }
}

func verify(_ app: URL) throws {
    guard app.resolvingSymlinksInPath().path == app.path,
          Bundle(url:app)?.bundleIdentifier == identifier else {
        throw InstallError("应用不存在、路径为链接或标识不符，取消更新 \(app.path)")
    }
    try run("/usr/bin/codesign","--verify","--deep","--strict",app.path)
    for arch in ["arm64","x86_64"] {
        try run("/usr/bin/lipo",app.appendingPathComponent(binary).path,"-verify_arch",arch)
    }
    guard files.contentsEqual(atPath:app.appendingPathComponent(binary).path,
                              andPath:candidate.appendingPathComponent(binary).path) else {
        throw InstallError("主程序与本轮构建不一致")
    }
}

func running() -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier:identifier).filter {
        $0.bundleURL?.path == installed.path && !$0.isTerminated
    }
}

func singleInstance() throws -> NSRunningApplication? {
    let instances = running()
    guard instances.count <= 1 else {
        throw InstallError("安装目录有 \(instances.count) 个日历进程，无法确认唯一实例")
    }
    guard let app = instances.first else { return nil }
    guard app.executableURL?.path == installed.appendingPathComponent(binary).path else {
        throw InstallError("无法确认日历进程的运行路径")
    }
    return app
}

func waitFor(_ timeout: String,_ ready: () throws -> Bool) throws {
    let deadline = Date().addingTimeInterval(15)
    while try !ready() {
        guard Date() < deadline else { throw InstallError(timeout) }
        RunLoop.current.run(until:Date().addingTimeInterval(0.1))
    }
}

func reopen() throws {
    try run("/usr/bin/open",installed.path)
    try waitFor("等待安装版日历启动超时") { try singleInstance()?.isFinishedLaunching == true }
    guard let app = try singleInstance() else { throw InstallError("日历启动后退出") }
    print("已从安装目录启动，进程号 \(app.processIdentifier)")
}

func reopenOriginalIfNeeded(_ wasRunning: Bool) -> String {
    guard wasRunning else { return "" }
    do { try reopen(); return "，原版已重开" }
    catch { return "，原版重开失败，\(error)" }
}

func install() throws {
    guard installed.resolvingSymlinksInPath().path == installed.path,
          let previous = Bundle(url:installed), previous.bundleIdentifier == identifier,
          let oldBuild = previous.object(forInfoDictionaryKey:"CFBundleVersion") as? String,
          let newBuild = Bundle(url:candidate)?.object(forInfoDictionaryKey:"CFBundleVersion") as? String,
          newBuild.compare(oldBuild,options:.numeric) != .orderedAscending else {
        throw InstallError("本机安装路径、应用标识或构建版本不匹配")
    }
    try verify(candidate)
    if files.contentsEqual(atPath:installed.path,andPath:candidate.path) {
        try verify(installed)
        let status = try singleInstance().map { "进程号 \($0.processIdentifier)" } ?? "当前未运行"
        print("安装包内容一致，保留原备份与运行状态（\(status)） \(installed.path)")
        return
    }
    let folder = try files.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:installed,create:true)
    let staged = folder.appendingPathComponent(installed.lastPathComponent,isDirectory:true)
    defer { try? files.removeItem(at:folder) }
    try run("/usr/bin/ditto",candidate.path,staged.path)
    try verify(staged)
    let backup = build.appendingPathComponent("previous.zip")
    let temporary = build.appendingPathComponent(".previous-\(UUID().uuidString).zip")
    defer { try? files.removeItem(at:temporary) }
    try run("/usr/bin/ditto","-c","-k","--keepParent",installed.path,temporary.path)
    try run("/usr/bin/unzip","-tq",temporary.path)
    let original = try singleInstance()
    guard rename(temporary.path,backup.path) == 0 else {
        throw InstallError("无法保存回退备份，保留原安装和已有备份")
    }
    print("上一版已备份到 \(backup.path)")

    if let original {
        guard original.terminate() else { throw InstallError("日历暂时无法退出，保留原安装") }
        try waitFor("等待日历退出超时，保留原安装") { original.isTerminated }
    }
    // APFS swaps both paths atomically. On failure the original stays in place.
    guard running().isEmpty else { throw InstallError("日历进程已重新启动，保留原安装") }
    guard renamex_np(staged.path,installed.path,UInt32(RENAME_SWAP)) == 0 else {
        throw InstallError("无法交换应用包，保留原安装" + reopenOriginalIfNeeded(original != nil))
    }
    do {
        try verify(installed)
        if original != nil { try reopen() }
    } catch {
        guard running().isEmpty else {
            throw InstallError("\(error)。新版仍在安装目录，检测到运行中的日历，已跳过回退。上一版备份位于 \(backup.path)")
        }
        guard renamex_np(staged.path,installed.path,UInt32(RENAME_SWAP)) == 0 else {
            throw InstallError("\(error)。回退失败，上一版备份位于 \(backup.path)")
        }
        throw InstallError("\(error)。已回退到上一版" + reopenOriginalIfNeeded(original != nil))
    }
    print("已核对本机应用路径、签名、双架构和主程序内容 \(installed.path)")
}

do { try install() }
catch {
    FileHandle.standardError.write(Data("本机更新未完成，\(error)\n".utf8))
    exit(1)
}
