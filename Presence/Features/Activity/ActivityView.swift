import SwiftUI

enum ActivityFilter: String, CaseIterable, Identifiable {
    case all, presence, people, privacy, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .presence: "Presence"
        case .people: "People"
        case .privacy: "Screen Cover"
        case .system: "Camera"
        }
    }

    func includes(_ kind: PresenceEvent.Kind) -> Bool {
        switch self {
        case .all: true
        case .presence: kind == .userDetected || kind == .userLeft
        case .people: kind == .additionalPersonDetected || kind == .additionalPersonCleared
        case .privacy: kind == .privacyModeActivated || kind == .privacyModeDeactivated
        case .system: [.monitoringStarted, .monitoringStopped, .cameraDisconnected, .cameraPermissionChanged].contains(kind)
        }
    }
}

/// Groups events by calendar day, newest day first.
struct ActivityDay: Identifiable {
    let day: Date
    let events: [PresenceEvent]
    var id: Date { day }

    static func group(_ events: [PresenceEvent], calendar: Calendar = .current) -> [ActivityDay] {
        Dictionary(grouping: events) { calendar.startOfDay(for: $0.date) }
            .map { ActivityDay(day: $0.key, events: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.day > $1.day }
    }
}

struct ActivityView: View {
    var body: some View {
        PageScroll { ActivityContent() }
            .navigationTitle("Activity")
    }
}

/// The Activity page's content (also used by the debug snapshot renderer).
struct ActivityContent: View {
    @Environment(AppModel.self) private var model
    @State private var filter: ActivityFilter = .all
    @State private var confirmingClear = false

    var body: some View {
        let events = model.eventLog.events
        let filtered = events.filter { filter.includes($0.kind) }

        PageHeader(symbol: "clock.arrow.circlepath", title: "Activity",
                   subtitle: "What Presence noticed, and what it did. Only the time and type of each event are kept.") {
            Button(role: .destructive) {
                confirmingClear = true
            } label: {
                Label("Clear History", systemImage: "trash")
            }
            .buttonStyle(.pill)
            .disabled(events.isEmpty)
            .help("Delete all activity history")
            .confirmationDialog("Clear all activity history?", isPresented: $confirmingClear) {
                Button("Clear History", role: .destructive) { model.eventLog.clear() }
            } message: {
                Text("This permanently deletes every recorded event from this Mac. It can't be undone.")
            }
        }

        if events.isEmpty {
            emptyState
        } else {
            HStack(spacing: Theme.Spacing.s) {
                ForEach(ActivityFilter.allCases) { item in
                    FilterChip(title: item.title, isSelected: filter == item) {
                        withAnimation(Theme.Motion.quick) { filter = item }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Show")

            if filtered.isEmpty {
                Card(showsWave: false) {
                    Text("No \(filter.title.lowercased()) events.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.Spacing.l)
                }
            } else {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    ForEach(ActivityDay.group(filtered)) { day in
                        SectionCard(title: Self.title(for: day.day)) {
                            ForEach(Array(day.events.enumerated()), id: \.element.id) { index, event in
                                if index > 0 { RowDivider() }
                                EventRow(event: event)
                            }
                        }
                    }
                }
            }
            InfoNote(symbol: "lock.fill", text: footer, tint: Theme.Palette.accent)
        }
    }

    private var emptyState: some View {
        Card {
            VStack(spacing: Theme.Spacing.m) {
                IconChip(symbol: "clock.arrow.circlepath", size: 52)
                Text("No activity yet")
                    .font(.system(size: 17, weight: .semibold))
                Text("Events appear here once you start monitoring. Only the time and type of each event are stored, on this Mac.")
                    .font(Theme.Typography.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
                if !model.isMonitoring && model.cameraPermission.permission == .authorized {
                    Button { Task { await model.toggleMonitoring() } } label: {
                        Label("Turn On Protection", systemImage: "play.fill")
                    }
                    .buttonStyle(.pill(.prominent, large: true))
                    .disabled(!model.monitor.canStart)
                    .padding(.top, Theme.Spacing.xs)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.xxl)
        }
    }

    private var footer: String {
        let retention = model.settings.value.historyRetention
        return retention.days == nil
            ? "History is kept on this Mac until you clear it."
            : "History older than \(retention.title) is deleted automatically."
    }

    static func title(for day: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }
}

/// One recorded event: tinted chip, title, optional detail, and the time.
struct EventRow: View {
    let event: PresenceEvent
    var showsDate = false

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            IconChip(symbol: event.kind.symbol, color: event.kind.tone.emphasis, size: 30)
            RowLabel(title: event.kind.title, detail: detail)
            Spacer()
            Text(showsDate ? event.date.formatted(date: .abbreviated, time: .shortened)
                           : event.date.formatted(date: .omitted, time: .shortened))
                .font(Theme.Typography.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }

    private var detail: String? {
        guard event.kind == .additionalPersonDetected, let count = event.faceCount else { return nil }
        return "\(count) faces in view"
    }
}
