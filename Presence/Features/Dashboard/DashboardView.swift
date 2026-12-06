import SwiftUI

struct DashboardView: View {
    var body: some View {
        ScrollView {
            DashboardContent()
        }
        .hidesToolbarTitle()
        .navigationTitle("Dashboard")
    }
}

/// The dashboard page without its scroll container (also used by the debug snapshot renderer).
struct DashboardContent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            PageHeader(title: "Dashboard", subtitle: "Your space. Your privacy.")
            StatusHero()
            tiles
            ProtectionCard()
            quickActions
                .padding(.top, Theme.Spacing.xs)
            PrivacyFootnote()
        }
        .padding(.horizontal, Theme.Spacing.xxl)
        .padding(.top, Theme.Spacing.l)
        .padding(.bottom, Theme.Spacing.xxl)
        .frame(maxWidth: 1040, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    // MARK: Tiles

    private var tiles: some View {
        // Three across when there's room; otherwise two, then one full-width.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: Theme.Spacing.m) {
                cameraTile.frame(minWidth: 180)
                facesTile.frame(minWidth: 180)
                lastEventTile.frame(minWidth: 180)
            }
            VStack(spacing: Theme.Spacing.m) {
                HStack(alignment: .top, spacing: Theme.Spacing.m) {
                    cameraTile
                    facesTile
                }
                lastEventTile
            }
        }
    }

    private var cameraTile: some View {
        let permission = model.cameraPermission.permission
        let active = model.monitor.isCameraActive
        let detail: String = switch permission {
        case .authorized: model.activeCamera?.name ?? "No camera connected"
        case .notDetermined: "Permission hasn't been requested"
        case .denied: "Turned off in System Settings"
        case .restricted: "Blocked by a device policy"
        }
        return DashboardTile(
            label: "Camera",
            symbol: active ? "video.fill" : "video",
            value: active ? "In use" : (permission == .authorized ? "Off" : permission.title),
            detail: detail,
            tone: active ? .positive : (permission == .authorized ? .neutral : permission.tone),
            action: { model.selection = .detection },
            actionHint: "Opens detection settings"
        )
    }

    private var facesTile: some View {
        let count = model.visibleFaceCount
        return DashboardTile(
            label: "Faces in view",
            symbol: "person.2",
            value: count.map(String.init) ?? "—",
            detail: model.monitor.isCameraActive ? faceDetail : "Available while protection is on",
            tone: (count ?? 0) > 1 ? .alert : (count == nil ? .neutral : .positive),
            action: { model.selection = .detection },
            actionHint: "Opens detection settings"
        )
    }

    private var lastEventTile: some View {
        let event = model.lastEvent
        return DashboardTile(
            label: "Last event",
            symbol: event?.kind.symbol ?? "clock",
            value: event.map { $0.kind.title } ?? "None yet",
            detail: event.map { $0.date.formatted(date: .omitted, time: .shortened) } ?? "Events appear once protection is on",
            tone: event.map { $0.kind.tone == .neutral ? .attention : $0.kind.tone } ?? .neutral,
            action: { model.selection = .activity },
            actionHint: "Opens activity"
        )
    }

    private var faceDetail: String {
        guard let rate = model.monitor.analysisRate else { return "Latest analysed frame" }
        let formatted = rate.formatted(.number.precision(.fractionLength(0...1)))
        return "Latest frame · \(formatted) per second"
    }

    // MARK: Quick actions

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(spacing: 6) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.Palette.accent)
                Text("Quick actions").font(.system(size: 13, weight: .semibold))
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            HStack(spacing: Theme.Spacing.s) {
                Button { model.selection = .detection } label: {
                    Label("Detection settings", systemImage: "slider.horizontal.3")
                }
                Button { model.selection = .rules } label: {
                    Label("Privacy rules", systemImage: "checkmark.shield")
                }
                Button { model.selection = .activity } label: {
                    Label("Activity", systemImage: "clock.arrow.circlepath")
                }
            }
            .buttonStyle(.pill)
        }
    }
}

// MARK: - Tile

/// A status card: tinted icon chip, label, value, detail, and an optional chevron
/// that navigates to the related section.
private struct DashboardTile: View {
    let label: String
    let symbol: String
    let value: String
    let detail: String
    let tone: StatusTone
    var action: (() -> Void)?
    var actionHint: String?
    @State private var hovering = false

    var body: some View {
        if let action {
            Button(action: action) { card }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .accessibilityHint(actionHint ?? "")
        } else {
            card
        }
    }

    private var card: some View {
        Card(tint: tone.emphasis, isHighlighted: hovering) {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                HStack(spacing: Theme.Spacing.s) {
                    IconChip(symbol: symbol, color: tone.emphasis, size: 30)
                    Text(label)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if action != nil {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Theme.Palette.sidebarCard))
                            .offset(x: hovering ? 2 : 0)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(value)
                        .font(.system(size: 19, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .contentTransition(.numericText())
                    Text(detail)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2, reservesSpace: true)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .animation(Theme.Motion.quick, value: hovering)
        .accessibilityElement(children: .combine)
    }
}

/// Protection (the camera) as a card with its own switch, and what it will do.
private struct ProtectionCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let on = model.isMonitoring
        let color = on ? Theme.Palette.accent : Theme.Palette.slate
        Card(tint: color) {
            HStack(spacing: Theme.Spacing.m) {
                IconChip(symbol: on ? "lock.shield.fill" : "shield.slash", color: color, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Protection")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(on ? "On" : "Off")
                        .font(.system(size: 19, weight: .semibold))
                    Text(detail)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Theme.Spacing.l)
                Toggle("Protection", isOn: Binding(
                    get: { model.isMonitoring },
                    set: { new in if new != model.isMonitoring { Task { await model.toggleMonitoring() } } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.large)
                .disabled(!canToggle)
            }
        }
    }

    private var canToggle: Bool {
        model.isMonitoring || (model.cameraPermission.permission == .authorized && model.monitor.canStart)
    }

    private var detail: String {
        let s = model.settings.value
        guard model.isMonitoring else {
            return "The camera is off, so nothing happens when you step away."
        }
        guard s.coverScreenWhenAway, s.presenceDetectionEnabled else {
            return "Presence is watching, but hiding the screen when you leave is turned off in Screen Cover."
        }
        let unlock = s.lockCoverWhenAway && SystemAuthenticator().isAvailable
            ? "Touch ID or your Mac password shows it again."
            : "Show My Screen removes it. Set a Mac password to require it."
        return "Your screen is hidden \(s.absenceTimeout.durationDescription) after you leave. \(unlock)"
    }
}

// MARK: - Hero

private struct StatusHero: View {
    @Environment(AppModel.self) private var model
    @State private var width: CGFloat = 0

    var body: some View {
        let presentation = model.presenceState.presentation
        let active = model.monitor.isCameraActive
        HStack(alignment: .center, spacing: Theme.Spacing.l) {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                StatePill(tone: presentation.tone, text: presentation.eyebrow, pulsing: active)

                title(presentation)
                    .font(Theme.Typography.hero)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)

                Text(presentation.detail)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 440, alignment: .leading)

                if let date = model.automation.screenSaverScheduledFor {
                    // A timer-style Text keeps counting down on its own.
                    Label {
                        Text("Screen saver starts in \(Text(timerInterval: Date.now...max(date, .now), countsDown: true))")
                    } icon: {
                        Image(systemName: "timer")
                    }
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Palette.attention)
                }

                HStack(spacing: Theme.Spacing.s) {
                    primaryAction
                    Button {
                        model.privacyMode.activate(source: .manual)
                    } label: {
                        Label("Hide Screen Now", systemImage: "eye.slash")
                    }
                    .buttonStyle(.pill(.secondary, large: true))
                    .help("Covers every screen now. Touch ID or your Mac password shows it again.")
                }
                .padding(.top, Theme.Spacing.xs)
            }
            .animation(Theme.Motion.standard, value: presentation)
            .frame(maxWidth: .infinity, alignment: .leading)

            // The illustration only when the card is wide enough to keep text readable.
            if width >= 640 {
                HeroIllustration(tone: presentation.tone, isActive: active)
                    .transition(.opacity)
            }
        }
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { width = proxy.size.width }
                .onChange(of: proxy.size.width) { _, new in width = new }
        })
        .padding(.horizontal, Theme.Spacing.xxl)
        .padding(.vertical, Theme.Spacing.xl + 4)
        .background { HeroBackground(color: presentation.tone.emphasis) }
        .accessibilityElement(children: .contain)
    }

    /// The title with its highlighted words in the state's colour.
    private func title(_ presentation: StatePresentation) -> Text {
        let full = presentation.title
        guard let highlight = presentation.highlight, let range = full.range(of: highlight) else {
            return Text(full)
        }
        let gradient = LinearGradient(colors: [presentation.tone.emphasis, presentation.tone.emphasis.opacity(0.75)],
                                      startPoint: .leading, endPoint: .trailing)
        return Text(full[..<range.lowerBound])
            + Text(full[range]).foregroundStyle(gradient)
            + Text(full[range.upperBound...])
    }

    @ViewBuilder
    private var primaryAction: some View {
        switch model.cameraPermission.permission {
        case .notDetermined:
            Button {
                Task { await model.cameraPermission.requestAccess() }
            } label: {
                Label("Allow Camera Access…", systemImage: "video.badge.checkmark")
            }
            .buttonStyle(.pill(.prominent, large: true))
            .help("Shows the macOS camera permission prompt. The camera stays off until you turn on protection.")
        case .denied, .restricted:
            Button { model.cameraPermission.openSystemSettings() } label: {
                Label("Open Camera Settings", systemImage: "gearshape")
            }
            .buttonStyle(.pill(.prominent, large: true))
        case .authorized:
            if model.isMonitoring {
                Button { Task { await model.toggleMonitoring() } } label: {
                    Label("Turn Off Protection", systemImage: "shield.slash")
                }
                .buttonStyle(.pill(.secondary, large: true))
                .help("Turns the camera off.")
            } else {
                Button { Task { await model.toggleMonitoring() } } label: {
                    Label("Turn On Protection", systemImage: "lock.shield")
                }
                .buttonStyle(.pill(.prominent, large: true))
                .disabled(!model.monitor.canStart)
                .help(model.monitor.canStart ? "Turns the camera on and starts detection." : "Turn on presence or additional-person detection first.")
            }
        }
    }
}

/// Hero backdrop (dashboard and Privacy Mode): graphite tinted with a soft glow and a large curved horizon.
struct HeroBackground: View {
    let color: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous)
        ZStack {
            shape.fill(Theme.Palette.heroEnd)
            // Tinted by the state's colour, so an alert never sits on a green wash.
            shape.fill(LinearGradient(colors: [color.opacity(0.13), color.opacity(0.03)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            GeometryReader { proxy in
                let size = proxy.size
                Circle()
                    .fill(RadialGradient(colors: [color.opacity(0.28), .clear], center: .center, startRadius: 0, endRadius: 240))
                    .frame(width: 480, height: 480)
                    .position(x: size.width - 150, y: size.height * 0.45)
                Ellipse()
                    .fill(LinearGradient(colors: [color.opacity(0.16), color.opacity(0.02)], startPoint: .trailing, endPoint: .leading))
                    .frame(width: size.width * 0.9, height: size.height * 1.1)
                    .position(x: size.width * 0.95, y: size.height * 1.25)
                Circle()
                    .strokeBorder(Color.primary.opacity(0.05), lineWidth: 1)
                    .frame(width: size.height * 2.2, height: size.height * 2.2)
                    .position(x: size.width * 0.78, y: -size.height * 0.35)
            }
            .clipShape(shape)
        }
        .overlay(
            shape.strokeBorder(LinearGradient(colors: [color.opacity(0.35), Theme.Palette.border],
                                              startPoint: .topTrailing, endPoint: .bottomLeading))
        )
        .shadow(color: color.opacity(0.12), radius: 24, y: 10)
    }
}

// MARK: - Footnote

private struct PrivacyFootnote: View {
    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            Image(systemName: "lock.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.Palette.accent)
            Text("Camera frames are analysed in memory on this Mac. Presence doesn't record video, save images, upload anything, or recognise who people are.")
                .font(Theme.Typography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Capsule(style: .continuous).fill(Theme.Palette.sidebarCard))
        .overlay(Capsule(style: .continuous).strokeBorder(Theme.Palette.border))
    }
}
