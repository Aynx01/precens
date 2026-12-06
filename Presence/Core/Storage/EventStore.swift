import Foundation
import os
import SwiftData

/// One stored event: a timestamp, what happened, and optionally a face count.
/// Never images, never identities.
@Model
final class PresenceEventRecord {
    @Attribute(.unique) var id: UUID
    var date: Date
    var kindRaw: String
    var faceCount: Int?

    init(_ event: PresenceEvent) {
        id = event.id
        date = event.date
        kindRaw = event.kind.rawValue
        faceCount = event.faceCount
    }

    var event: PresenceEvent? {
        PresenceEvent.Kind(rawValue: kindRaw).map {
            PresenceEvent(id: id, kind: $0, date: date, faceCount: faceCount)
        }
    }
}

/// Where the event log keeps its history.
@MainActor
protocol EventPersisting: AnyObject {
    func load(limit: Int) -> [PresenceEvent]
    func insert(_ event: PresenceEvent)
    func deleteAll()
    func deleteEvents(before cutoff: Date)
    func count() -> Int
}

/// SwiftData-backed history in the app's sandbox container.
@MainActor
final class SwiftDataEventStore: EventPersisting {
    private let container: ModelContainer
    private var context: ModelContext { container.mainContext }
    private static let log = Logger(subsystem: "com.yourcompany.presence", category: "storage")

    init(container: ModelContainer) {
        self.container = container
    }

    /// `~/Library/Containers/com.yourcompany.presence/Data/Library/Application Support/Presence/History.store`
    static func makeDefault() -> SwiftDataEventStore? {
        do {
            let directory = try FileManager.default
                .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("Presence", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let configuration = ModelConfiguration(url: directory.appendingPathComponent("History.store"))
            return SwiftDataEventStore(container: try ModelContainer(for: PresenceEventRecord.self, configurations: configuration))
        } catch {
            log.error("History store unavailable, keeping events in memory: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    static func inMemory() throws -> SwiftDataEventStore {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        return SwiftDataEventStore(container: try ModelContainer(for: PresenceEventRecord.self, configurations: configuration))
    }

    func load(limit: Int) -> [PresenceEvent] {
        var descriptor = FetchDescriptor<PresenceEventRecord>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = limit
        return ((try? context.fetch(descriptor)) ?? []).compactMap(\.event)
    }

    func insert(_ event: PresenceEvent) {
        context.insert(PresenceEventRecord(event))
        save()
    }

    func deleteAll() {
        try? context.delete(model: PresenceEventRecord.self)
        save()
    }

    func deleteEvents(before cutoff: Date) {
        try? context.delete(model: PresenceEventRecord.self, where: #Predicate { $0.date < cutoff })
        save()
    }

    func count() -> Int {
        (try? context.fetchCount(FetchDescriptor<PresenceEventRecord>())) ?? 0
    }

    private func save() {
        do {
            try context.save()
        } catch {
            Self.log.error("Couldn't save history: \(error.localizedDescription, privacy: .public)")
        }
    }
}
