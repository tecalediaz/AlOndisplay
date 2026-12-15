import Foundation

struct SessionOption: Equatable {
    let id: String
    let title: String
    /// For the duration buttons: "2 h", "15 min".
    let short: String
    let seconds: TimeInterval?
}

enum SessionText {
    static let options: [SessionOption] = [
        SessionOption(id: "15m", title: "15 minutos", short: "15 min", seconds: 15 * 60),
        SessionOption(id: "30m", title: "30 minutos", short: "30 min", seconds: 30 * 60),
        SessionOption(id: "1h", title: "1 hora", short: "1 h", seconds: 60 * 60),
        SessionOption(id: "2h", title: "2 horas", short: "2 h", seconds: 2 * 60 * 60),
        SessionOption(id: "4h", title: "4 horas", short: "4 h", seconds: 4 * 60 * 60),
        SessionOption(id: "8h", title: "8 horas", short: "8 h", seconds: 8 * 60 * 60),
        SessionOption(id: "inf", title: "Sin límite", short: "Sin límite", seconds: nil)
    ]

    /// What the panel's "Activar" button starts until the user picks another.
    static let defaultUsualID = "2h"

    static func option(id: String) -> SessionOption? {
        options.first { $0.id == id }
    }

    /// "menos de 1 min", "12 min", "1 h", "2 h 10 min".
    static func elapsedLabel(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds)) / 60
        guard minutes > 0 else { return "menos de 1 min" }
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    static let lidBadge = "Tapa cerrada"

    /// "Hasta las 18:45", "Hasta la 1:05", "Hasta mañana a las 02:15".
    /// Follows the user's 12 or 24 hour preference.
    static func endLabel(
        for end: Date,
        now: Date,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        let time = clock(end, calendar: calendar, locale: locale)
        return calendar.isDate(end, inSameDayAs: now) ? "Hasta \(time)" : "Hasta mañana a \(time)"
    }

    /// "Desde las 17:58", "Desde la 1:05", "Desde ayer a las 23:10".
    static func startLabel(
        for start: Date,
        now: Date,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        let time = clock(start, calendar: calendar, locale: locale)
        return calendar.isDate(start, inSameDayAs: now) ? "Desde \(time)" : "Desde ayer a \(time)"
    }

    /// "las 18:45", "la 1:05": the article follows the hour as written.
    private static func clock(_ date: Date, calendar: Calendar, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        let time = formatter.string(from: date)
        let hour = Int(time.prefix(while: { $0.isASCII && $0.isNumber }))
        return (hour == 1 ? "la " : "las ") + time
    }

    /// `total` is the session's length so far, which grows when it is
    /// extended; it defaults to the option's own length. `started` lets an
    /// unlimited session say since when it runs.
    static func snapshot(
        option: SessionOption?,
        end: Date?,
        now: Date,
        lidEngaged: Bool,
        total: TimeInterval? = nil,
        started: Date? = nil,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> DisplaySnapshot {
        guard let option else { return .idle }
        let badge = lidEngaged ? lidBadge : nil

        if let end, let total = total ?? option.seconds, total > 0 {
            let remaining = max(0, end.timeIntervalSince(now))
            let text = AlOndisplayArt.format(remaining)
            let warm = remaining <= 60
            return DisplaySnapshot(
                active: true,
                fraction: CGFloat(min(1, remaining / total)),
                warm: warm,
                title: "AlOndisplay",
                big: text,
                bigIsTime: true,
                subtitle: warm
                    ? "Queda menos de un minuto"
                    : endLabel(for: end, now: now, calendar: calendar, locale: locale),
                remaining: text,
                indefinite: false,
                badge: badge
            )
        }

        return DisplaySnapshot(
            active: true,
            fraction: 1,
            warm: false,
            title: "AlOndisplay",
            big: "Sin límite",
            bigIsTime: false,
            subtitle: started.map {
                startLabel(for: $0, now: now, calendar: calendar, locale: locale)
                    + " · lleva " + elapsedLabel(now.timeIntervalSince($0))
            } ?? "Sin límite de tiempo",
            remaining: nil,
            indefinite: true,
            badge: badge
        )
    }

    /// A session that lasts until a command exits.
    static func snapshot(task: String, since: Date, now: Date, lidEngaged: Bool) -> DisplaySnapshot {
        DisplaySnapshot(
            active: true,
            fraction: 1,
            warm: false,
            title: "AlOndisplay",
            big: task,
            bigIsTime: false,
            subtitle: "Hasta que termine · lleva \(elapsedLabel(now.timeIntervalSince(since)))",
            remaining: nil,
            indefinite: true,
            badge: lidEngaged ? lidBadge : nil,
            task: task
        )
    }
}
