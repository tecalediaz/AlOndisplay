import Cocoa
import IOKit.pwr_mgt
import LocalAuthentication
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, AppActions {
    private var statusItem: NSStatusItem!
    private let model = AppModel()
    private var panel: PanelController!

    private var displayHold: IOPMAssertionID = 0
    private var idleHold: IOPMAssertionID = 0
    private var activeOption: SessionOption?
    private var endDate: Date?
    /// The session's length so far; extending it adds to it.
    private var sessionTotal: TimeInterval?
    private var sessionStart: Date?

    /// A session that lasts until a command exits.
    private struct WatchedTask {
        let pid: Int32
        let name: String
        let started: Date
        let source: DispatchSourceProcess
    }
    private var watchedTask: WatchedTask?
    private var sessionActive: Bool { activeOption != nil || watchedTask != nil }

    private var tickTimer: Timer?
    /// When the last password prompt closed, in system uptime. Clicks in it
    /// reach the panel only after it closes.
    private var promptEnded: TimeInterval = 0
    /// Refreshes the task list while it is open, so a command started after
    /// opening it shows up.
    private var taskListTimer: Timer?

    private let usualKey = "usualOption"
    private var usualID = SessionText.defaultUsualID
    private let keepDisplayOnKey = "keepDisplayOn"
    private var keepDisplayOn = true

    private let lidPreferenceKey = "lidClosedPreference"
    private var lidPreference = false
    private enum LidState { case off, authorizing, starting, on }
    private var lidState = LidState.off
    private var lidEngaged: Bool { lidState == .on }
    /// Bumped on every start and stop, so a late answer from Touch ID or a
    /// background check cannot act on a session that has moved on.
    private var lidToken = 0
    private var lidControlURL: URL?
    private var lastLidCheck = Date.distantPast
    private var checkingLid = false
    /// Consecutive checks that found sleep enabled while the helper should hold it.
    private var lidMisses = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        let defaults = UserDefaults.standard
        lidPreference = defaults.bool(forKey: lidPreferenceKey)
        keepDisplayOn = defaults.object(forKey: keepDisplayOnKey) as? Bool ?? true
        if let saved = defaults.string(forKey: usualKey), SessionText.option(id: saved) != nil {
            usualID = saved
        }
        if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let directory = support.appendingPathComponent("AlOndisplay", isDirectory: true)
            if (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil {
                lidControlURL = directory.appendingPathComponent("lid-session")
                // Left behind by version 1.0, which used a stop file instead.
                try? FileManager.default.removeItem(at: directory.appendingPathComponent("lid-stop"))
            }
        }

        model.actions = self
        panel = PanelController(model: model)
        // A click in a prompt the app opened itself (Touch ID, the password)
        // is not a click elsewhere.
        panel.ignoresClick = { [weak self] event in
            guard let self else { return false }
            return self.lidState == .authorizing || event.timestamp <= self.promptEnded
        }
        panel.onClose = { [weak self] in
            self?.statusItem.button?.highlight(false)
            self?.taskListTimer?.invalidate()
            self?.taskListTimer = nil
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.imagePosition = .imageLeading
            button.imageHugsTitle = true
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.target = self
            button.action = #selector(statusClicked(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }

        refreshUI()
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopEverything()
    }

    // MARK: Menu-bar icon

    /// Any click on the icon opens or closes the panel. It never starts a
    /// session by itself.
    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        if panel.isShown {
            panel.close()
            return
        }
        // This click already closed the panel.
        if Date().timeIntervalSince(panel.lastClosed) < 0.3 { return }
        openPanel()
    }

    private func openPanel() {
        guard let button = statusItem.button else { return }
        refreshLoginState()
        // pmset answers in a few milliseconds.
        model.sleepStuck = lidState == .off && Self.isSleepDisabled()
        model.helperInstalled = LidHelper.isInstalled
        model.showingTasks = watchedTask != nil
        // Loaded ahead, so opening the list resizes the panel once, straight
        // to its rows, instead of passing through the empty state.
        refreshTasks()
        refreshUI()
        button.highlight(true)
        panel.show(below: button)
        taskListTimer?.invalidate()
        let timer = Timer(timeInterval: 3, target: self, selector: #selector(refreshOpenTaskList), userInfo: nil, repeats: true)
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        taskListTimer = timer
    }

    @objc private func refreshOpenTaskList() {
        if panel.isShown, model.showingTasks { refreshTasks() }
    }

    // MARK: Actions from the panel

    func start(optionID: String) {
        guard let option = SessionText.option(id: optionID) else { return }
        stopWatchingTask()
        guard holdAwake() else {
            failToStart()
            return
        }
        activeOption = option
        sessionStart = Date()
        endDate = option.seconds.map { Date().addingTimeInterval($0) }
        sessionTotal = option.seconds
        if usualID != option.id {
            usualID = option.id
            UserDefaults.standard.set(option.id, forKey: usualKey)
        }
        startTicking()
        refreshUI()
        scheduleLidSync()
    }

    func stop() {
        stopEverything()
        refreshUI()
    }

    func extend(by seconds: TimeInterval) {
        guard activeOption != nil, let end = endDate else { return }
        endDate = end.addingTimeInterval(seconds)
        sessionTotal = (sessionTotal ?? 0) + seconds
        startTicking()
        refreshUI()
        // A running helper only needs the new end in its control file.
        scheduleLidSync()
    }

    func watch(_ task: TaskCandidate) {
        guard Self.isRunning(task.pid) else {
            NSSound.beep()
            refreshTasks()
            return
        }
        stopWatchingTask()
        guard holdAwake() else {
            failToStart()
            return
        }
        activeOption = nil
        endDate = nil
        sessionTotal = nil
        sessionStart = nil
        let pid = task.pid
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.taskEnded(pid: pid)
            }
        }
        source.resume()
        watchedTask = WatchedTask(pid: pid, name: task.name, started: task.started, source: source)
        startTicking()
        refreshUI()
        scheduleLidSync()
    }

    func refreshTasks() {
        let own = ProcessInfo.processInfo.processIdentifier
        let watched = watchedTask.map { TaskCandidate(pid: $0.pid, name: $0.name, started: $0.started) }
        DispatchQueue.global(qos: .userInitiated).async {
            var tasks = TaskList.current(excluding: [own])
            if let watched, !tasks.contains(where: { $0.pid == watched.pid }) {
                tasks.insert(watched, at: 0)
            }
            DispatchQueue.main.async {
                self.model.now = Date()
                self.model.tasks = tasks
            }
        }
    }

    func setLidPreference(_ on: Bool) {
        storeLidPreference(on)
        refreshUI()
        scheduleLidSync()
    }

    func setKeepDisplayOn(_ on: Bool) {
        keepDisplayOn = on
        UserDefaults.standard.set(on, forKey: keepDisplayOnKey)
        if sessionActive, !applyDisplayHold() {
            NSSound.beep()
        }
        refreshUI()
    }

    func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
        } catch {
            NSSound.beep()
        }
        refreshLoginState()
    }

    /// The password prompt blocks the main thread, so let the button finish
    /// drawing first.
    func restoreSleep() {
        perform(#selector(runRestoreSleep), with: nil, afterDelay: 0.05, inModes: [.common])
    }

    func uninstallLidHelper() {
        perform(#selector(runUninstallLidHelper), with: nil, afterDelay: 0.05, inModes: [.common])
    }

    func closePanel() {
        panel.close()
    }

    func quit() {
        NSApp.terminate(nil)
    }

    // MARK: Session

    private func failToStart() {
        stopEverything()
        refreshUI()
        NSSound.beep()
    }

    private func stopEverything() {
        activeOption = nil
        endDate = nil
        sessionTotal = nil
        sessionStart = nil
        stopWatchingTask()
        disengageLidMode()
        releaseAwake()
        stopTicking()
    }

    /// The end of a session that ran its course: the timer ran out or the
    /// command it waited for exited.
    private func finish() {
        stopEverything()
        refreshUI()
        NSSound(named: "Glass")?.play()
    }

    private func taskEnded(pid: Int32) {
        guard watchedTask?.pid == pid else { return }
        finish()
    }

    private func stopWatchingTask() {
        watchedTask?.source.cancel()
        watchedTask = nil
    }

    /// The system stays awake for the whole session; the screen only while
    /// "Pantalla encendida" is on.
    private func holdAwake() -> Bool {
        releaseAwake()
        var idle: IOPMAssertionID = 0
        guard IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "AlOndisplay" as CFString,
            &idle
        ) == kIOReturnSuccess else { return false }
        idleHold = idle
        guard applyDisplayHold() else {
            releaseAwake()
            return false
        }
        return true
    }

    /// Takes or drops the screen's assertion to match the setting.
    private func applyDisplayHold() -> Bool {
        if keepDisplayOn {
            guard displayHold == 0 else { return true }
            var display: IOPMAssertionID = 0
            guard IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "AlOndisplay" as CFString,
                &display
            ) == kIOReturnSuccess else { return false }
            displayHold = display
        } else if displayHold != 0 {
            IOPMAssertionRelease(displayHold)
            displayHold = 0
        }
        return true
    }

    private func releaseAwake() {
        if displayHold != 0 {
            IOPMAssertionRelease(displayHold)
            displayHold = 0
        }
        if idleHold != 0 {
            IOPMAssertionRelease(idleHold)
            idleHold = 0
        }
    }

    // MARK: Timer

    /// Ticks once a second while a session runs, just after each second of
    /// the countdown changes, so the clock never skips or repeats a second.
    private func startTicking() {
        stopTicking()
        let offset = endDate.map { $0.timeIntervalSinceNow.truncatingRemainder(dividingBy: 1) } ?? 0
        let first = Date().addingTimeInterval((offset < 0 ? offset + 1 : offset) + 0.02)
        let timer = Timer(fireAt: first, interval: 1, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        timer.tolerance = 0.08
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func stopTicking() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    @objc private func tick() {
        if let end = endDate, end.timeIntervalSinceNow <= 0 {
            finish()
            return
        }
        // In case the exit event was missed.
        if let task = watchedTask, !Self.isRunning(task.pid) {
            finish()
            return
        }
        reconcileLidState()
        refreshUI()
    }

    // MARK: UI

    private func currentSnapshot(now: Date) -> DisplaySnapshot {
        if let task = watchedTask {
            return SessionText.snapshot(task: task.name, since: task.started, now: now, lidEngaged: lidEngaged)
        }
        return SessionText.snapshot(option: activeOption, end: endDate, now: now, lidEngaged: lidEngaged, total: sessionTotal, started: sessionStart)
    }

    /// Publishes only what changed, so the panel redraws only when it must.
    private func update<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<AppModel, Value>, _ value: Value) {
        if model[keyPath: keyPath] != value { model[keyPath: keyPath] = value }
    }

    private func refreshUI() {
        let now = Date()
        let snapshot = currentSnapshot(now: now)
        update(\.snapshot, snapshot)
        update(\.activeOptionID, activeOption?.id)
        update(\.usualOptionID, usualID)
        update(\.canExtend, activeOption != nil && endDate != nil)
        update(\.lidPreference, lidPreference)
        update(\.lidEngaged, lidEngaged)
        update(\.lidBusy, lidState == .authorizing || lidState == .starting)
        update(\.keepDisplayOn, keepDisplayOn)
        update(\.watchedTaskPID, watchedTask?.pid)
        if panel.isShown || model.showingTasks { update(\.now, now) }
        applyIcon(snapshot)
    }

    private func applyIcon(_ snapshot: DisplaySnapshot) {
        guard let button = statusItem.button else { return }
        let darkMenuBar = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        button.image = AlOndisplayArt.statusImage(snapshot: snapshot, darkMenuBar: darkMenuBar)
        let title = snapshot.statusText
        if button.title != title { button.title = title }

        var tooltip = "AlOndisplay"
        if let task = snapshot.task {
            tooltip += " · hasta que termine \(task)"
        } else if snapshot.active {
            tooltip += snapshot.remaining.map { " · quedan \($0)" } ?? " · sin límite"
        } else {
            tooltip += " · apagado"
        }
        if lidEngaged { tooltip += " · tapa cerrada" }
        if button.toolTip != tooltip { button.toolTip = tooltip }
    }

    private func refreshLoginState() {
        let state: LoginState
        switch SMAppService.mainApp.status {
        case .enabled: state = .on
        case .requiresApproval: state = .needsApproval
        default: state = .off
        }
        update(\.launchAtLogin, state)
    }

    // MARK: Lid closed

    /// Prompts take over the screen or block the main thread, so give the
    /// menu bar a moment to show the new state first.
    private func scheduleLidSync() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(applyLidMode), object: nil)
        perform(#selector(applyLidMode), with: nil, afterDelay: 0.05, inModes: [.common])
    }

    @objc private func applyLidMode() {
        syncLidMode()
        refreshUI()
    }

    private func storeLidPreference(_ on: Bool) {
        lidPreference = on
        UserDefaults.standard.set(on, forKey: lidPreferenceKey)
    }

    /// Starts, retargets or stops the helper to match the preference and the
    /// session. A running helper only needs its control file rewritten, so
    /// changing the duration asks for nothing.
    private func syncLidMode() {
        let remaining = endDate.map { $0.timeIntervalSinceNow }
        let wanted = lidPreference && sessionActive && (remaining.map { $0 >= 5 } ?? true)
        guard wanted, let control = lidControlURL,
              let script = Bundle.main.path(forResource: "lid", ofType: "sh")
        else {
            disengageLidMode()
            return
        }

        switch lidState {
        case .on, .starting:
            if !writeLidControl() { abandonLidMode(beep: true) }
            return
        case .authorizing:
            // The control file is written once the fingerprint is accepted.
            return
        case .off:
            break
        }

        lidToken += 1
        let token = lidToken
        if LidHelper.isCurrent(control: control.path, bundledScript: script) {
            lidState = .authorizing
            refreshUI()
            authenticateOwner(token: token)
            return
        }

        // First use, or this build ships a different helper.
        switch installLidHelper(control: control, script: script) {
        case .done:
            // The password was just typed; no fingerprint on top of it.
            startLidHelper(token: token)
        case .cancelled:
            abandonLidMode(beep: false)
        case .failed:
            abandonLidMode(beep: true)
        }
    }

    /// Asks for Touch ID, or the login password where there is no sensor
    /// (or the lid is closed).
    private func authenticateOwner(token: Int) {
        let context = LAContext()
        context.localizedCancelTitle = "Cancelar"
        var unavailable: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &unavailable) else {
            startLidHelper(token: token)
            return
        }
        context.evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: "mantener la Mac despierta con la tapa cerrada"
        ) { success, error in
            let code = (error as? LAError)?.code
            let cancelled = code == .userCancel || code == .systemCancel || code == .appCancel
            DispatchQueue.main.async {
                guard self.lidState == .authorizing, self.lidToken == token else { return }
                if success {
                    self.startLidHelper(token: token)
                } else {
                    self.abandonLidMode(beep: !cancelled)
                }
            }
        }
    }

    /// Writing the control file is what makes launchd start the helper. It
    /// counts as on only once the helper has really disabled sleep.
    private func startLidHelper(token: Int) {
        guard writeLidControl() else {
            abandonLidMode(beep: true)
            return
        }
        lidState = .starting
        refreshUI()
        DispatchQueue.global(qos: .userInitiated).async {
            let deadline = Date().addingTimeInterval(4)
            var started = false
            while Date() < deadline {
                if Self.isSleepDisabled() {
                    started = true
                    break
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
            DispatchQueue.main.async {
                guard self.lidState == .starting, self.lidToken == token else { return }
                if started {
                    self.lidState = .on
                    self.lastLidCheck = Date()
                    self.lidMisses = 0
                    self.refreshUI()
                } else {
                    self.abandonLidMode(beep: false)
                    self.showHelperBlockedAlert()
                }
            }
        }
    }

    private func writeLidControl() -> Bool {
        guard let control = lidControlURL else { return false }
        let line = LidHelper.controlLine(pid: ProcessInfo.processInfo.processIdentifier, end: endDate)
        return (try? Data(line.utf8).write(to: control, options: .atomic)) != nil
    }

    private func disengageLidMode() {
        // Always delete the file, even if the helper looked gone: it is the
        // only way to stop one, and a missed stop would leave sleep disabled.
        if let control = lidControlURL {
            try? FileManager.default.removeItem(at: control)
        }
        lidState = .off
        lidToken += 1
    }

    /// Turns the option off after a cancel or a failure, so the switch never
    /// claims a mode that is not running.
    private func abandonLidMode(beep: Bool) {
        disengageLidMode()
        storeLidPreference(false)
        if beep { NSSound.beep() }
        refreshUI()
    }

    private func installLidHelper(control: URL, script: String) -> AdminResult {
        let staged = control.deletingLastPathComponent().appendingPathComponent("lid-helper.plist")
        do {
            try LidHelper.plistData(control: control.path).write(to: staged, options: .atomic)
        } catch {
            return .failed
        }
        defer { try? FileManager.default.removeItem(at: staged) }

        let tools = "/Library/PrivilegedHelperTools"
        let command = [
            "/bin/launchctl bootout system/\(LidHelper.label) >/dev/null 2>&1",
            "{ [ -d \(tools) ] || /usr/bin/install -d -o root -g wheel -m 1755 \(tools); }"
                + " && /usr/bin/install -o root -g wheel -m 755 \(Self.shellQuote(script)) \(Self.shellQuote(LidHelper.scriptPath))"
                + " && /usr/bin/install -o root -g wheel -m 644 \(Self.shellQuote(staged.path)) \(Self.shellQuote(LidHelper.plistPath))"
                + " && /bin/launchctl bootstrap system \(Self.shellQuote(LidHelper.plistPath))"
        ].joined(separator: "; ")
        return runAdmin(
            command,
            prompt: "AlOndisplay va a instalar su ayudante para la tapa cerrada. "
                + "Es una sola vez: después alcanza con tu huella."
        )
    }

    @objc private func runUninstallLidHelper() {
        let command = [
            "/bin/launchctl bootout system/\(LidHelper.label) >/dev/null 2>&1",
            "/bin/rm -f \(Self.shellQuote(LidHelper.plistPath)) \(Self.shellQuote(LidHelper.scriptPath))",
            "/usr/bin/pmset -a disablesleep 0"
        ].joined(separator: "; ")
        switch runAdmin(command, prompt: "AlOndisplay necesita tu contraseña para quitar su ayudante de tapa cerrada.") {
        case .done:
            if lidState != .off || lidPreference { abandonLidMode(beep: false) }
            model.helperInstalled = false
            model.sleepStuck = false
        case .cancelled:
            break
        case .failed:
            NSSound.beep()
        }
        refreshUI()
    }

    private func showHelperBlockedAlert() {
        let alert = NSAlert()
        alert.messageText = "No se pudo activar la tapa cerrada"
        alert.informativeText = "El ayudante de AlOndisplay no arrancó. Revisá que esté permitido en "
            + "Ajustes del Sistema → General → Ítems de inicio y extensiones, en «Permitir en segundo plano»."
        alert.addButton(withTitle: "Abrir Ajustes")
        alert.addButton(withTitle: "Cerrar")
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        if alert.runModal() == .alertFirstButtonReturn {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    /// Notices when the helper stopped on its own, for example on low battery.
    /// One reading is not enough: it takes two in a row, a second apart, that
    /// find sleep enabled, and a reading pmset could not give counts as neither.
    private func reconcileLidState() {
        guard lidState == .on, !checkingLid, Date().timeIntervalSince(lastLidCheck) >= 5 else { return }
        checkingLid = true
        lastLidCheck = Date()
        let token = lidToken
        DispatchQueue.global(qos: .utility).async {
            let disabled = Self.sleepDisabledState()
            DispatchQueue.main.async {
                self.checkingLid = false
                guard self.lidState == .on, self.lidToken == token, let disabled else { return }
                if disabled {
                    self.lidMisses = 0
                    return
                }
                self.lidMisses += 1
                guard self.lidMisses >= 2 else {
                    // Look again in a second rather than in five.
                    self.lastLidCheck = Date().addingTimeInterval(-4)
                    return
                }
                self.disengageLidMode()
                self.refreshUI()
            }
        }
    }

    @objc private func runRestoreSleep() {
        let result = runAdmin(
            "/usr/bin/pmset -a disablesleep 0",
            prompt: "AlOndisplay necesita tu contraseña para que la Mac vuelva a dormir al cerrar la tapa."
        )
        switch result {
        case .done:
            model.sleepStuck = false
        case .cancelled:
            break
        case .failed:
            NSSound.beep()
        }
    }

    // MARK: Helpers

    private enum AdminResult { case done, cancelled, failed }

    private func runAdmin(_ command: String, prompt: String) -> AdminResult {
        defer { promptEnded = ProcessInfo.processInfo.systemUptime }
        return Self.runAsAdmin(command, prompt: prompt)
    }

    /// Runs a shell command as root through the system password prompt.
    /// In-process, so the prompt shows AlOndisplay's name and icon.
    private static func runAsAdmin(_ command: String, prompt: String) -> AdminResult {
        let source = "do shell script \"\(appleScriptEscape(command))\" "
            + "with prompt \"\(appleScriptEscape(prompt))\" with administrator privileges"
        guard let script = NSAppleScript(source: source) else { return .failed }
        var error: NSDictionary?
        script.executeAndReturnError(&error)
        guard let error else { return .done }
        return (error[NSAppleScript.errorNumber] as? Int) == -128 ? .cancelled : .failed
    }

    /// Whether a process still exists. EPERM means it does, under another user.
    nonisolated private static func isRunning(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    nonisolated private static func isSleepDisabled() -> Bool {
        sleepDisabledState() ?? false
    }

    /// nil when pmset gave nothing to read.
    nonisolated private static func sleepDisabledState() -> Bool? {
        guard let output = run("/usr/bin/pmset", ["-g"]),
              !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return AssertionParser.sleepDisabled(pmsetOutput: output)
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptEscape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    nonisolated private static func run(_ path: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 || !data.isEmpty else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
