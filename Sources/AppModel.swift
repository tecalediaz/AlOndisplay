import Foundation

/// What the panel can ask the app to do. AppDelegate owns the session, the
/// power assertions and the lid helper; the panel only reads AppModel and
/// calls these.
@MainActor
protocol AppActions: AnyObject {
    func start(optionID: String)
    func stop()
    func extend(by seconds: TimeInterval)
    func watch(_ task: TaskCandidate)
    func refreshTasks()
    func setLidPreference(_ on: Bool)
    func setKeepDisplayOn(_ on: Bool)
    func toggleLaunchAtLogin()
    func restoreSleep()
    func uninstallLidHelper()
    func closePanel()
    func quit()
}

enum LoginState: Equatable {
    case on, off, needsApproval
}

/// The state the panel shows. Only AppDelegate writes it.
@MainActor
final class AppModel: ObservableObject {
    @Published var snapshot: DisplaySnapshot = .idle
    @Published var activeOptionID: String?
    @Published var usualOptionID = SessionText.defaultUsualID
    @Published var canExtend = false
    @Published var lidPreference = false
    @Published var lidEngaged = false
    /// Waiting for the fingerprint or for the helper to start.
    @Published var lidBusy = false
    @Published var keepDisplayOn = true
    @Published var launchAtLogin = LoginState.off
    /// macOS still has sleep disabled with no session holding it.
    @Published var sleepStuck = false
    @Published var helperInstalled = false
    @Published var tasks: [TaskCandidate] = []
    @Published var watchedTaskPID: Int32?
    @Published var showingTasks = false
    @Published var now = Date()

    weak var actions: AppActions?

    var usualOption: SessionOption {
        SessionText.option(id: usualOptionID) ?? SessionText.options[3]
    }
}
