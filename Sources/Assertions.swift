import Foundation

enum AssertionParser {
    static func sleepDisabled(pmsetOutput: String) -> Bool {
        for line in pmsetOutput.components(separatedBy: "\n") {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if parts.first?.lowercased() == "sleepdisabled" {
                return parts.last == "1"
            }
        }
        return false
    }
}
