import Foundation

/// The root helper behind "Seguir despierta con la tapa cerrada".
///
/// It is installed once, with the administrator password, as a launchd job
/// that runs lid.sh whenever the app's control file changes. After that,
/// starting or changing a session only rewrites the file. Both installed
/// files are owned by root, so nothing the user can edit ever runs as root.
enum LidHelper {
    static let label = "app.AlOndisplay.lid"
    static let scriptPath = "/Library/PrivilegedHelperTools/app.AlOndisplay.lid.sh"
    static let plistPath = "/Library/LaunchDaemons/app.AlOndisplay.lid.plist"

    static func job(control: String) -> [String: Any] {
        [
            "Label": label,
            "ProgramArguments": ["/bin/sh", scriptPath, control],
            // launchd starts the helper when the app writes or deletes the file.
            "WatchPaths": [control],
            // The default of 10 seconds would delay a session started right after a stop.
            "ThrottleInterval": 1,
            "AssociatedBundleIdentifiers": ["app.AlOndisplay"]
        ]
    }

    static func plistData(control: String) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: job(control: control), format: .xml, options: 0)
    }

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: plistPath) || FileManager.default.fileExists(atPath: scriptPath)
    }

    /// Whether the installed helper is this build's script, set up for this
    /// control file. Anything else needs a fresh install.
    static func isCurrent(control: String, bundledScript: String) -> Bool {
        let files = FileManager.default
        guard let installed = files.contents(atPath: scriptPath),
              let bundled = files.contents(atPath: bundledScript),
              installed == bundled,
              let data = files.contents(atPath: plistPath),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? NSDictionary
        else { return false }
        return plist == job(control: control) as NSDictionary
    }

    /// "PID END": who holds the session and when it ends (0 = no limit).
    static func controlLine(pid: Int32, end: Date?) -> String {
        let endEpoch = end.map { Int($0.timeIntervalSince1970.rounded(.up)) } ?? 0
        return "\(pid) \(endEpoch)\n"
    }
}
