import AppKit
import SwiftUI

/// Brand colors that follow the panel's light or dark appearance.
enum Palette {
    /// The brand blue: #0066cc on light, #4d94ff on dark.
    static let accent = dynamic(
        light: NSColor(srgbRed: 0.000, green: 0.400, blue: 0.800, alpha: 1),
        dark: NSColor(srgbRed: 0.302, green: 0.580, blue: 1.000, alpha: 1)
    )
    /// Accent for text and small marks on an accent tint: a darker blue on
    /// light so it keeps 4.5:1 there.
    static let accentText = dynamic(
        light: NSColor(srgbRed: 0.000, green: 0.322, blue: 0.639, alpha: 1),
        dark: NSColor(srgbRed: 0.302, green: 0.580, blue: 1.000, alpha: 1)
    )
    /// Text on an accent fill.
    static let onAccent = dynamic(
        light: .white,
        dark: NSColor(srgbRed: 0.024, green: 0.063, blue: 0.118, alpha: 1)
    )
    /// The last minute, as in the menu bar.
    static let warm = dynamic(
        light: NSColor(srgbRed: 0.76, green: 0.34, blue: 0.04, alpha: 1),
        dark: NSColor(srgbRed: 1.00, green: 0.74, blue: 0.38, alpha: 1)
    )

    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
}

struct PanelView: View {
    @ObservedObject var model: AppModel

    private var actions: AppActions? { model.actions }
    private var snapshot: DisplaySnapshot { model.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if model.sleepStuck {
                stuckNotice.padding(.top, 12)
            }
            sessionButtons.padding(.top, 12)
            Divider().padding(.vertical, 12)
            durations
            tasks.padding(.top, 8)
            Divider().padding(.vertical, 8)
            switches
            Divider().padding(.vertical, 8)
            footer
        }
        .padding(14)
        .frame(width: PanelController.width)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Header

    private var ringColor: Color {
        if !snapshot.active { return .secondary }
        return snapshot.warm ? Palette.warm : Palette.accent
    }

    private var header: some View {
        HStack(spacing: 12) {
            RingView(fraction: snapshot.showsProgress ? snapshot.fraction : 1, color: ringColor)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 1) {
                Text(snapshot.active ? snapshot.big : "Apagado")
                    .font(snapshot.bigIsTime
                        ? .system(size: 26, weight: .semibold).monospacedDigit()
                        : .system(size: 20, weight: .semibold))
                    .foregroundStyle(snapshot.warm ? Palette.warm : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(snapshot.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
            if let badge = snapshot.badge {
                Text(badge)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.accentText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Palette.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 6))
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(snapshot.accessibilityText)
    }

    private var stuckNotice: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Palette.warm)
            VStack(alignment: .leading, spacing: 6) {
                Text("La Mac no duerme al cerrar la tapa. Quedó así de una sesión que no terminó bien.")
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                Button("Restaurar el reposo…") { actions?.restoreSleep() }
                    .buttonStyle(PrimaryButtonStyle(compact: true))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.warm.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: Session

    @ViewBuilder
    private var sessionButtons: some View {
        if !snapshot.active {
            let start = Button {
                actions?.start(optionID: model.usualOptionID)
            } label: {
                Text(startTitle).frame(maxWidth: .infinity)
            }
            if model.sleepStuck {
                // Restoring sleep comes first; starting stays one click away.
                start.buttonStyle(QuietButtonStyle())
            } else {
                start.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
        } else if model.canExtend {
            HStack(spacing: 6) {
                Button { actions?.extend(by: 30 * 60) } label: { Text("+30 min").frame(maxWidth: .infinity) }
                    .help("Suma 30 minutos a la sesión")
                Button { actions?.extend(by: 60 * 60) } label: { Text("+1 h").frame(maxWidth: .infinity) }
                    .help("Suma una hora a la sesión")
                Button { actions?.stop() } label: { Text("Detener").frame(maxWidth: .infinity) }
            }
            .buttonStyle(QuietButtonStyle())
        } else {
            Button { actions?.stop() } label: { Text("Detener").frame(maxWidth: .infinity) }
                .buttonStyle(QuietButtonStyle())
        }
    }

    private var startTitle: String {
        let option = model.usualOption
        return "Activar " + (option.seconds == nil ? "sin límite" : option.title)
    }

    private var durations: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Duración")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    ForEach(0..<4, id: \.self) { chip(SessionText.options[$0], key: $0) }
                }
                GridRow {
                    ForEach(4..<6, id: \.self) { chip(SessionText.options[$0], key: $0) }
                    chip(SessionText.options[6], key: 6).gridCellColumns(2)
                }
            }
        }
    }

    private func chip(_ option: SessionOption, key index: Int) -> some View {
        let running = model.activeOptionID == option.id
        let usual = !snapshot.active && model.usualOptionID == option.id
        return Button {
            actions?.start(optionID: option.id)
        } label: {
            Text(option.short).frame(maxWidth: .infinity)
        }
        .buttonStyle(ChipButtonStyle(selected: running, usual: usual))
        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [])
        .help(usual ? "\(option.title) · la que usa «Activar» · tecla \(index + 1)" : "\(option.title) · tecla \(index + 1)")
        .accessibilityAddTraits(running ? .isSelected : [])
    }

    // MARK: Tasks

    private var tasks: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button {
                let showing = !model.showingTasks
                model.showingTasks = showing
                if showing { actions?.refreshTasks() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "hourglass")
                        .frame(width: 18)
                        .foregroundStyle(.secondary)
                    Text("Hasta que termine una tarea")
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(model.showingTasks ? 90 : 0))
                }
            }
            .buttonStyle(RowButtonStyle())
            .accessibilityValue(model.showingTasks ? "Abierto" : "Cerrado")

            if model.showingTasks {
                if model.tasks.isEmpty {
                    Text("No hay comandos corriendo en una terminal.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                } else {
                    ForEach(model.tasks) { task in
                        taskRow(task)
                    }
                    Text("Al terminar suena y la Mac vuelve a dormir normalmente.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.top, 4)
                }
            }
        }
    }

    private func taskRow(_ task: TaskCandidate) -> some View {
        let watched = model.watchedTaskPID == task.pid
        return Button {
            actions?.watch(task)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: watched ? "checkmark" : "terminal")
                    .frame(width: 18)
                    .foregroundStyle(watched ? Palette.accentText : .secondary)
                Text(task.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(watched ? Palette.accentText : .primary)
                Spacer(minLength: 8)
                Text(SessionText.elapsedLabel(model.now.timeIntervalSince(task.started)))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .buttonStyle(RowButtonStyle(selected: watched))
        .help("Mantener la Mac despierta hasta que termine \(task.name) (proceso \(task.pid))")
        .accessibilityAddTraits(watched ? .isSelected : [])
    }

    // MARK: Switches

    private var switches: some View {
        VStack(spacing: 2) {
            SwitchRow(
                symbol: "display",
                title: "Pantalla encendida",
                detail: model.keepDisplayOn ? nil : "Solo la Mac sigue despierta",
                isOn: Binding(get: { model.keepDisplayOn }, set: { actions?.setKeepDisplayOn($0) })
            )
            SwitchRow(
                symbol: "laptopcomputer",
                title: "Tapa cerrada",
                detail: lidDetail,
                isOn: Binding(get: { model.lidPreference }, set: { actions?.setLidPreference($0) })
            )
            SwitchRow(
                symbol: "power",
                title: "Abrir al iniciar sesión",
                detail: model.launchAtLogin == .needsApproval ? "Falta permitirlo en Ajustes del Sistema" : nil,
                isOn: Binding(get: { model.launchAtLogin != .off }, set: { _ in actions?.toggleLaunchAtLogin() })
            )
        }
    }

    private var lidDetail: String {
        if model.lidBusy { return "Esperando tu huella…" }
        if model.lidEngaged { return "Activa · se corta con la batería al 15%" }
        if model.lidPreference { return "Se activa con la próxima sesión" }
        return "Pide tu huella al empezar"
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            if model.helperInstalled {
                Menu {
                    Button("Quitar el ayudante de tapa cerrada…") { actions?.uninstallLidHelper() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Más opciones")
                .accessibilityLabel("Más opciones")
            }
            Button("Salir") { actions?.quit() }
                .buttonStyle(QuietButtonStyle(compact: true))
                .keyboardShortcut("q")
                .help("Salir de AlOndisplay (⌘Q)")
        }
    }
}

// MARK: Pieces

/// The isotype as a live timer: the ring is what is left, from 12 o'clock
/// clockwise, over a faint full ring. Same proportions as the menu bar.
struct RingView: View {
    let fraction: CGFloat
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let line = side * AlOndisplayArt.ringStroke
            let pupil = side * AlOndisplayArt.pupilRadius
            ZStack {
                Circle()
                    .inset(by: line / 2)
                    .stroke(color.opacity(fraction < 1 ? 0.28 : 1), lineWidth: line)
                if fraction < 1 {
                    Circle()
                        .inset(by: line / 2)
                        .trim(from: 0, to: max(0, fraction))
                        .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Circle()
                    .fill(color)
                    .frame(width: pupil * 2, height: pupil * 2)
            }
            .frame(width: side, height: side)
            .animation(.easeOut(duration: 0.2), value: fraction)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

private struct SwitchRow: View {
    let symbol: String
    let title: String
    let detail: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .frame(width: 18)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    if let detail {
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .tint(Palette.accent)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
    }
}

/// Hover feedback for the custom styles below, which AppKit would otherwise
/// give a button for free.
private struct Hovering<Content: View>: View {
    let content: (Bool) -> Content
    @State private var hovering = false

    var body: some View {
        content(hovering).onHover { hovering = $0 }
    }
}

private struct PrimaryButtonStyle: ButtonStyle {
    /// Sized to its title instead of the full width.
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        Hovering { hovering in
            configuration.label
                .font(.system(size: compact ? 12 : 13, weight: .semibold))
                .foregroundStyle(Palette.onAccent)
                .padding(.vertical, compact ? 5 : 8)
                .padding(.horizontal, compact ? 10 : 0)
                .background(
                    Palette.accent.opacity(configuration.isPressed ? 0.8 : (hovering ? 0.92 : 1)),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}

private struct QuietButtonStyle: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        Hovering { hovering in
            configuration.label
                .font(.system(size: compact ? 12 : 13, weight: .medium))
                .padding(.vertical, compact ? 3 : 7)
                .padding(.horizontal, compact ? 9 : 4)
                .background(
                    Color.primary.opacity(configuration.isPressed ? 0.16 : (hovering ? 0.11 : 0.07)),
                    in: RoundedRectangle(cornerRadius: compact ? 6 : 8)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}

private struct ChipButtonStyle: ButtonStyle {
    let selected: Bool
    /// The duration "Activar" starts, marked while idle.
    let usual: Bool

    func makeBody(configuration: Configuration) -> some View {
        Hovering { hovering in
            configuration.label
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected || usual ? Palette.accentText : .primary)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(selected ? Palette.accent.opacity(0.18) : Color.primary.opacity(fill(hovering, configuration.isPressed)))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(selected || usual ? Palette.accent.opacity(0.55) : Color.primary.opacity(0.12), lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7))
        }
    }

    private func fill(_ hovering: Bool, _ pressed: Bool) -> Double {
        pressed ? 0.12 : (hovering ? 0.08 : 0.03)
    }
}

private struct RowButtonStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        Hovering { hovering in
            configuration.label
                .font(.system(size: 13))
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 7).fill(
                        selected
                            ? Palette.accent.opacity(0.14)
                            : Color.primary.opacity(configuration.isPressed ? 0.12 : (hovering ? 0.07 : 0))
                    )
                )
                .contentShape(RoundedRectangle(cornerRadius: 7))
        }
    }
}
