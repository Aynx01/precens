import Foundation
import Observation

/// The app's record of detection and privacy events, newest first.
/// Backed by a local store when one is provided; otherwise kept in memory.
@MainActor
@Observable
final class EventLog {
    /// How many events are kept in memory for display.
    static let capacity = 1000

    private(set) var events: [PresenceEvent]

    @ObservationIgnored private let store: EventPersisting?

    init(store: EventPersisting? = nil) {
        self.store = store
        events = store?.load(limit: Self.capacity) ?? []
    }

    var last: PresenceEvent? { events.first }
    var isPersistent: Bool { store != nil }

    @discardableResult
    func record(_ kind: PresenceEvent.Kind, faceCount: Int? = nil, at date: Date = .now) -> PresenceEvent {
        let event = PresenceEvent(kind: kind, date: date, faceCount: faceCount)
        events.insert(event, at: 0)
        if events.count > Self.capacity { events.removeLast(events.count - Self.capacity) }
        store?.insert(event)
        return event
    }

    /// Deletes every stored event.
    func clear() {
        events.removeAll()
        store?.deleteAll()
    }

    /// Deletes events older than the retention period.
    func applyRetention(_ retention: HistoryRetention, now: Date = .now) {
        guard let days = retention.days else { return }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        events.removeAll { $0.date < cutoff }
        store?.deleteEvents(before: cutoff)
    }
}
