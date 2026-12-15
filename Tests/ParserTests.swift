import AppKit
import Foundation

@main
enum ParserTests {
    static func main() {
        expect(AssertionParser.sleepDisabled(pmsetOutput: " SleepDisabled\t1\n"), "enabled")
        expect(!AssertionParser.sleepDisabled(pmsetOutput: "sleepdisabled 0\n"), "disabled value")
        expect(!AssertionParser.sleepDisabled(pmsetOutput: "sleep 1\n"), "missing key")
        expect(AlOndisplayArt.format(65) == "01:05", "format minutes")
        expect(AlOndisplayArt.format(3661) == "1:01:01", "format hours")
        expect(AlOndisplayArt.format(0.2) == "00:01", "format rounds up")
        expect(AlOndisplayArt.format(-3) == "00:00", "format never negative")

        testEndLabel()
        testSnapshot()
        testLidHelper()
        testRing()
        testTasks()
        testSessionExtras()
        print("ok")
    }

    static func testEndLabel() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Argentina/Buenos_Aires")!
        let locale = Locale(identifier: "es_ES") // 24 hour clock
        let now = date(calendar, hour: 17, minute: 30)

        let evening = SessionText.endLabel(for: date(calendar, hour: 18, minute: 45), now: now, calendar: calendar, locale: locale)
        expect(evening == "Hasta las 18:45", "end label today: \(evening)")

        let lateNight = date(calendar, hour: 23, minute: 0)
        let one = SessionText.endLabel(for: lateNight.addingTimeInterval(2 * 3600 + 5 * 60), now: lateNight, calendar: calendar, locale: locale)
        expect(one == "Hasta mañana a la 1:05", "end label one o'clock: \(one)")

        let two = SessionText.endLabel(for: lateNight.addingTimeInterval(3 * 3600), now: lateNight, calendar: calendar, locale: locale)
        expect(two == "Hasta mañana a las 2:00", "end label tomorrow: \(two)")

        let twelveHour = Locale(identifier: "es_AR") // 12 hour clock
        let afternoon = SessionText.endLabel(for: date(calendar, hour: 18, minute: 45), now: now, calendar: calendar, locale: twelveHour)
        expect(afternoon.hasPrefix("Hasta las 6:45"), "12 hour label: \(afternoon)")
        let onePM = SessionText.endLabel(for: date(calendar, hour: 13, minute: 5), now: date(calendar, hour: 12, minute: 0), calendar: calendar, locale: twelveHour)
        expect(onePM.hasPrefix("Hasta la 1:05"), "12 hour one o'clock: \(onePM)")
    }

    static func testSnapshot() {
        let calendar = Calendar(identifier: .gregorian)
        let locale = Locale(identifier: "es_AR")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let hour = SessionText.options.first { $0.id == "1h" }!
        let unlimited = SessionText.options.first { $0.seconds == nil }!

        let idle = SessionText.snapshot(option: nil, end: nil, now: now, lidEngaged: true)
        expect(idle == .idle && !idle.showsProgress && idle.badge == nil, "idle snapshot")

        let half = SessionText.snapshot(option: hour, end: now.addingTimeInterval(1800), now: now, lidEngaged: false, calendar: calendar, locale: locale)
        expect(half.active && half.showsProgress && !half.warm, "running snapshot")
        expect(abs(half.fraction - 0.5) < 0.001, "fraction halfway")
        expect(half.big == "30:00" && half.remaining == "30:00", "remaining text")
        expect(half.subtitle.hasPrefix("Hasta "), "subtitle is the end time, not the length: \(half.subtitle)")
        expect(half.badge == nil, "no badge without the lid helper")

        let lastMinute = SessionText.snapshot(option: hour, end: now.addingTimeInterval(42), now: now, lidEngaged: true)
        expect(lastMinute.warm && lastMinute.subtitle == "Queda menos de un minuto", "last minute is warm")
        expect(lastMinute.badge == SessionText.lidBadge, "badge while the lid helper runs")
        expect(lastMinute.accessibilityText.contains(SessionText.lidBadge), "badge is spoken")

        let late = SessionText.snapshot(option: hour, end: now.addingTimeInterval(-5), now: now, lidEngaged: false)
        expect(late.fraction == 0 && late.big == "00:00", "past end clamps to zero")

        let forever = SessionText.snapshot(option: unlimited, end: nil, now: now, lidEngaged: false)
        expect(forever.indefinite && !forever.showsProgress && forever.remaining == nil, "unlimited snapshot")
        expect(forever.accessibilityText.contains("sin límite"), "unlimited is spoken")
    }
}

extension ParserTests {
    static func testLidHelper() {
        let control = "/Users/ana/Library/Application Support/AlOndisplay/lid-session"
        let job = LidHelper.job(control: control)
        expect(job["Label"] as? String == LidHelper.label, "job label")
        expect(job["ProgramArguments"] as? [String] == ["/bin/sh", LidHelper.scriptPath, control], "job runs the root-owned copy")
        expect(job["WatchPaths"] as? [String] == [control], "job watches the control file")
        expect(job["KeepAlive"] == nil && job["RunAtLoad"] == nil, "job only runs on demand")
        expect(LidHelper.scriptPath.hasPrefix("/Library/") && LidHelper.plistPath.hasPrefix("/Library/LaunchDaemons/"), "installed paths are root-owned")

        let data = try? LidHelper.plistData(control: control)
        let parsed = data.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? NSDictionary }
        expect(parsed == job as NSDictionary, "plist round-trips")
        expect(!LidHelper.isCurrent(control: control, bundledScript: "/nonexistent/lid.sh"), "missing helper is not current")

        let end = Date(timeIntervalSince1970: 1_800_000_000.2)
        expect(LidHelper.controlLine(pid: 4321, end: end) == "4321 1800000001\n", "control line rounds the end up")
        expect(LidHelper.controlLine(pid: 4321, end: nil) == "4321 0\n", "control line without limit")
    }

    static func testTasks() {
        expect(TaskList.seconds(etime: "05:07") == 307, "etime mm:ss")
        expect(TaskList.seconds(etime: "01:02:03") == 3723, "etime hh:mm:ss")
        expect(TaskList.seconds(etime: "2-01:00:00") == 176_400, "etime with days")
        expect(TaskList.seconds(etime: "x") == nil && TaskList.seconds(etime: "") == nil, "etime garbage")

        expect(TaskList.displayName(comm: "/opt/homebrew/bin/ffmpeg") == "ffmpeg", "path becomes its name")
        expect(TaskList.displayName(comm: "-zsh") == "zsh", "login shell dash dropped")
        expect(TaskList.displayName(comm: "npm run build") == "npm run build", "process titles kept")

        let ps = """
          100     1   02:00:00 /bin/zsh
          200   100      12:00 npm run build
          201   200      11:59 node
          300   100      01:00 /opt/homebrew/bin/ffmpeg
          400   100      00:05 ps
          500     1      30:00 /Applications/Foo.app/Contents/MacOS/Foo
          600   100      00:10 /Applications/Foo.app/Contents/MacOS/Foo
          700   100   05:00:00 -zsh
          800   700      40:00 my-agent
          900   100      00:30 /System/Library/PrivateFrameworks/Thing
          bad line
        """
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let found = TaskList.candidates(psOutput: ps, now: now)
        expect(found.map(\.name) == ["ffmpeg", "npm run build", "my-agent"], "shell children, newest first: \(found.map(\.name))")
        expect(found.first?.pid == 300 && found.first?.started == now.addingTimeInterval(-60), "pid and start time")
        let mine = TaskList.candidates(psOutput: ps, now: now, excluding: [300])
        expect(mine.map(\.name) == ["npm run build", "my-agent"], "excluded pids are left out")
        expect(TaskList.candidates(psOutput: ps, now: now, limit: 1).count == 1, "limit")
    }

    static func testSessionExtras() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let options = Dictionary(uniqueKeysWithValues: SessionText.options.map { ($0.id, $0) })
        expect(SessionText.options.map(\.short) == ["15 min", "30 min", "1 h", "2 h", "4 h", "8 h", "Sin límite"], "chip titles")
        expect(SessionText.option(id: "2h")?.title == "2 horas" && SessionText.option(id: "nope") == nil, "lookup by id")

        expect(SessionText.elapsedLabel(30) == "menos de 1 min", "elapsed under a minute")
        expect(SessionText.elapsedLabel(720) == "12 min", "elapsed minutes")
        expect(SessionText.elapsedLabel(3600) == "1 h", "elapsed hour")
        expect(SessionText.elapsedLabel(7800) == "2 h 10 min", "elapsed hours and minutes")

        // Extended by 1 h: 1.5 h left of 2 h in all.
        let extended = SessionText.snapshot(option: options["1h"], end: now.addingTimeInterval(5400), now: now, lidEngaged: false, total: 7200)
        expect(abs(extended.fraction - 0.75) < 0.001 && extended.big == "1:30:00", "fraction uses the extended total")
        expect(extended.statusText == " 1:30:00", "menu bar shows the countdown")

        let forever = SessionText.snapshot(option: options["inf"], end: nil, now: now, lidEngaged: false)
        expect(forever.statusText == " ∞", "menu bar shows infinity")

        // Unlimited: the headline says so, and the subtitle tells since when.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Argentina/Buenos_Aires")!
        let locale = Locale(identifier: "es_ES")
        let evening = date(calendar, hour: 17, minute: 58)
        let running = SessionText.snapshot(option: options["inf"], end: nil, now: evening.addingTimeInterval(70 * 60), lidEngaged: false, started: evening, calendar: calendar, locale: locale)
        expect(running.big == "Sin límite" && running.indefinite, "unlimited headline: \(running.big)")
        expect(running.subtitle == "Desde las 17:58 · lleva 1 h 10 min", "unlimited subtitle: \(running.subtitle)")
        expect(running.statusText == " ∞", "menu bar still shows infinity")
        let overnight = SessionText.snapshot(option: options["inf"], end: nil, now: evening.addingTimeInterval(8 * 3600), lidEngaged: false, started: evening, calendar: calendar, locale: locale)
        expect(overnight.subtitle == "Desde ayer a las 17:58 · lleva 8 h", "unlimited since yesterday: \(overnight.subtitle)")
        let one = date(calendar, hour: 1, minute: 5)
        let early = SessionText.snapshot(option: options["inf"], end: nil, now: one.addingTimeInterval(20), lidEngaged: false, started: one, calendar: calendar, locale: locale)
        expect(early.subtitle == "Desde la 1:05 · lleva menos de 1 min", "unlimited at one o'clock: \(early.subtitle)")
        expect(DisplaySnapshot.idle.statusText == "", "menu bar idle has no text")

        let task = SessionText.snapshot(task: "npm run build", since: now.addingTimeInterval(-720), now: now, lidEngaged: true)
        expect(task.active && task.indefinite && !task.showsProgress, "task session has no countdown")
        expect(task.big == "npm run build" && task.task == "npm run build", "task name is the headline")
        expect(task.subtitle == "Hasta que termine · lleva 12 min", "task subtitle: \(task.subtitle)")
        expect(task.badge == SessionText.lidBadge, "task badge with the lid helper")
        expect(task.statusText == "", "menu bar shows only the ring for a task")
        expect(task.accessibilityText.contains("hasta que termine npm run build"), "task is spoken: \(task.accessibilityText)")
    }

    /// The ring on a 100-pixel canvas: center (50, 50), stroke centered 44.45 out.
    /// Pixel rows count from the top, so 12 o'clock is (50, 6).
    static func testRing() {
        expect(AlOndisplayArt.statusSize == NSSize(width: 18, height: 18), "menu-bar slot is square")

        let session = DisplaySnapshot(active: true, fraction: 0.6, warm: false, title: "", big: "", bigIsTime: true, subtitle: "", remaining: "", indefinite: false)
        let lit = statusAlphas(session, [(50, 6), (81, 19), (94, 50), (50, 94), (50, 50)])
        expect(lit.allSatisfy { $0 > 0.9 }, "60%: lit from 12 o'clock clockwise, pupil lit (\(lit))")
        let faint = statusAlphas(session, [(6, 50), (19, 19)])
        expect(faint.allSatisfy { $0 > 0.2 && $0 < 0.6 }, "60%: the spent part stays faint (\(faint))")
        let gap = statusAlphas(session, [(50, 25), (75, 50)])
        expect(gap.allSatisfy { $0 < 0.05 }, "60%: empty between pupil and ring (\(gap))")

        let idle = statusAlphas(.idle, [(50, 6), (6, 50), (19, 19), (50, 50)])
        expect(idle.allSatisfy { $0 > 0.9 }, "idle: whole mark drawn (\(idle))")

        var forever = session
        forever.indefinite = true
        let full = statusAlphas(forever, [(6, 50), (19, 19), (94, 50)])
        expect(full.allSatisfy { $0 > 0.9 }, "no limit: whole ring lit (\(full))")
    }
}

private func statusAlphas(_ snapshot: DisplaySnapshot, _ points: [(Int, Int)]) -> [CGFloat] {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 100, pixelsHigh: 100, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    ) else { return [] }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    AlOndisplayArt.drawStatus(in: NSRect(x: 0, y: 0, width: 100, height: 100), snapshot: snapshot, darkMenuBar: true, idleColor: .white)
    NSGraphicsContext.restoreGraphicsState()
    return points.map { rep.colorAt(x: $0.0, y: $0.1)?.alphaComponent ?? -1 }
}

private func date(_ calendar: Calendar, hour: Int, minute: Int) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: hour, minute: minute))!
}

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}
