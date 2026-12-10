import CoreGraphics
import Foundation

/// A face embedding: 128 numbers from the face model, normalised to length 1.
/// It describes a face well enough to compare it with another, and can't be
/// turned back into a picture.
typealias FaceEmbedding = [Float]

/// Compares a face with the owner's enrolled templates. Pure, so it can be tested.
enum OwnerMatcher {
    /// Score at or above which a face counts as the owner. On test portraits the same
    /// person scored 0.75 to 0.81 and different people 0.07 to 0.37 (one at 0.37),
    /// so 0.45 keeps a margin on the stranger side. A missed match is bridged by
    /// `OwnerTracker` while the owner stays in view.
    static let threshold: Float = 0.45
    /// Below this score a face is confidently someone else. Between the two the
    /// model isn't sure (a turned head, poor light).
    static let strangerThreshold: Float = 0.3
    /// The score averages this many of the best template matches, so one lucky
    /// template can't let a stranger through.
    static let topMatches = 3

    static func normalised(_ vector: [Float]) -> FaceEmbedding {
        let length = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard length > 0 else { return vector }
        return vector.map { $0 / length }
    }

    /// Cosine similarity of two normalised embeddings, -1…1.
    static func similarity(_ a: FaceEmbedding, _ b: FaceEmbedding) -> Float {
        guard a.count == b.count else { return -1 }
        var sum: Float = 0
        for i in a.indices { sum += a[i] * b[i] }
        return sum
    }

    /// The mean of the best `topMatches` similarities to the templates, or nil without templates.
    static func score(_ probe: FaceEmbedding, templates: [FaceEmbedding]) -> Float? {
        guard !templates.isEmpty else { return nil }
        let best = templates.map { similarity(probe, $0) }.sorted(by: >).prefix(topMatches)
        return best.reduce(0, +) / Float(best.count)
    }

    static func isOwner(_ probe: FaceEmbedding, templates: [FaceEmbedding], threshold: Float = threshold) -> Bool {
        guard let score = score(probe, templates: templates) else { return false }
        return score >= threshold
    }
}

/// Keeps the owner's identity on the owner's face from frame to frame.
///
/// The face model sometimes misses the owner at an angle or in poor light. Once the
/// owner has been recognised, a face in the same place in the next frames is still
/// the owner, as long as it never disappears for longer than `maximumGap`. Someone
/// who sits down after the owner leaves starts a new track and must be recognised
/// on their own.
struct OwnerTracker: Sendable {
    struct Face: Sendable, Equatable {
        /// Normalised bounds, any consistent coordinate space.
        let bounds: CGRect
        /// Whether the face model matched this face to the owner.
        let matchesOwner: Bool
        /// Whether the face model is confident this is someone else. Such a face
        /// never inherits the owner's track, even in the owner's spot.
        var isClearlyStranger = false
    }

    /// Longest break in sightings that still continues the owner's track.
    var maximumGap: TimeInterval = 1.2
    /// How much a face must overlap the owner's last position to continue the track.
    var minimumOverlap: CGFloat = 0.3
    /// Longest the track may continue without the model matching the owner again.
    var maximumUnconfirmed: TimeInterval = 3

    private var ownerBounds: CGRect?
    private var lastSeen: TimeInterval?
    private var lastConfirmed: TimeInterval?

    /// Returns whether the owner is in this frame.
    mutating func update(_ faces: [Face], at time: TimeInterval) -> Bool {
        if let lastSeen, time - lastSeen > maximumGap {
            reset()
        }
        if let match = faces.filter(\.matchesOwner).max(by: { overlap($0.bounds) < overlap($1.bounds) }) {
            ownerBounds = match.bounds
            lastSeen = time
            lastConfirmed = time
            return true
        }
        guard let ownerBounds,
              let continuing = faces.max(by: { Self.iou($0.bounds, ownerBounds) < Self.iou($1.bounds, ownerBounds) }),
              Self.iou(continuing.bounds, ownerBounds) >= minimumOverlap else {
            return false
        }
        // Someone else in the owner's spot (the Mac was handed over): end the track.
        if continuing.isClearlyStranger {
            reset()
            return false
        }
        guard let lastConfirmed, time - lastConfirmed <= maximumUnconfirmed else {
            reset()
            return false
        }
        self.ownerBounds = continuing.bounds
        lastSeen = time
        return true
    }

    mutating func reset() {
        ownerBounds = nil
        lastSeen = nil
        lastConfirmed = nil
    }

    private func overlap(_ rect: CGRect) -> CGFloat {
        ownerBounds.map { Self.iou(rect, $0) } ?? 0
    }

    /// Intersection over union of two rectangles, 0…1.
    static func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersection = a.intersection(b)
        guard !intersection.isNull, !intersection.isEmpty else { return 0 }
        let i = intersection.width * intersection.height
        let u = a.width * a.height + b.width * b.height - i
        return u > 0 ? i / u : 0
    }
}
