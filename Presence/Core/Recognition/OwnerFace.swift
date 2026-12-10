import Foundation
import Observation
import os

/// Where the owner's face templates are kept.
protocol FaceTemplateStoring: AnyObject {
    func load() -> [FaceEmbedding]?
    func save(_ templates: [FaceEmbedding]) throws
    func delete() throws
}

/// Keeps the templates in a file in Presence's own sandboxed storage on this Mac,
/// readable only by the user's account, and left out of backups so it never leaves
/// the Mac. (Not the keychain: an unsigned beta build would ask for the keychain
/// password at every launch after an update.)
final class FileFaceTemplateStore: FaceTemplateStoring {
    private let url: URL

    init(url: URL? = nil) {
        self.url = url ?? Self.defaultURL
    }

    static var defaultURL: URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Presence", isDirectory: true)
            .appendingPathComponent("owner-face.json")
    }

    func load() -> [FaceEmbedding]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([FaceEmbedding].self, from: data)
    }

    func save(_ templates: [FaceEmbedding]) throws {
        let data = try JSONEncoder().encode(templates)
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        var file = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try file.setResourceValues(values)
    }

    func delete() throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            return
        }
    }
}

/// Keeps templates in memory only. For tests, previews and snapshots.
final class InMemoryFaceTemplateStore: FaceTemplateStoring {
    private var templates: [FaceEmbedding]?
    init(_ templates: [FaceEmbedding]? = nil) { self.templates = templates }
    func load() -> [FaceEmbedding]? { templates }
    func save(_ templates: [FaceEmbedding]) throws { self.templates = templates }
    func delete() throws { templates = nil }
}

/// The owner's enrolled face, if any.
@MainActor
@Observable
final class OwnerFace {
    private(set) var templates: [FaceEmbedding]?
    private(set) var lastError: String?

    /// Called after the templates are saved or deleted.
    @ObservationIgnored var onChange: (@MainActor () -> Void)?
    @ObservationIgnored private let store: FaceTemplateStoring
    private static let log = Logger(subsystem: "com.yourcompany.presence", category: "recognition")

    init(store: FaceTemplateStoring = FileFaceTemplateStore()) {
        self.store = store
        templates = store.load().flatMap { $0.isEmpty ? nil : $0 }
    }

    var isEnrolled: Bool { templates != nil }

    func save(_ newTemplates: [FaceEmbedding]) {
        do {
            try store.save(newTemplates)
            templates = newTemplates
            lastError = nil
            onChange?()
        } catch {
            Self.log.error("Couldn't save face data: \(String(describing: error), privacy: .public)")
            lastError = "Your face couldn't be saved. Try again."
        }
    }

    func delete() {
        do {
            try store.delete()
            templates = nil
            lastError = nil
            onChange?()
        } catch {
            Self.log.error("Couldn't delete face data: \(String(describing: error), privacy: .public)")
            lastError = "Your face data couldn't be deleted. Try again."
        }
    }
}
