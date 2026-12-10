import Foundation

/// Collects the owner's face templates during a scan. Pure logic, so it can be tested
/// without a camera.
///
/// A sample is kept only if it differs enough from the last one kept (so the set
/// covers several head angles) and still looks like the same person as the samples
/// so far (so someone walking past can't slip in).
struct FaceEnrollment: Sendable {
    enum Outcome: Equatable, Sendable {
        case accepted
        /// Too close to the last sample kept. The user should turn their head a little.
        case tooSimilar
        /// Doesn't match the samples already kept: likely a different person.
        case inconsistent
        case tooSoon
        case complete
    }

    var targetCount = 15
    /// A sample this similar to the last one kept adds nothing new.
    var maximumSimilarity: Float = 0.95
    /// A sample must be at least this similar to the samples so far.
    var minimumConsistency: Float = 0.5
    /// Minimum seconds between kept samples.
    var minimumInterval: TimeInterval = 0.2
    /// After this long without a new sample, one that's too similar is kept anyway,
    /// so someone who holds still still finishes.
    var fallbackInterval: TimeInterval = 1.0

    private(set) var samples: [FaceEmbedding] = []
    private var lastAccepted: TimeInterval?

    var isComplete: Bool { samples.count >= targetCount }
    var progress: Double { min(1, Double(samples.count) / Double(targetCount)) }

    mutating func offer(_ embedding: FaceEmbedding, at time: TimeInterval) -> Outcome {
        guard !isComplete else { return .complete }
        if let last = lastAccepted, time - last < minimumInterval { return .tooSoon }
        if !samples.isEmpty {
            let centroid = OwnerMatcher.normalised(Self.mean(of: samples))
            guard OwnerMatcher.similarity(embedding, centroid) >= minimumConsistency else { return .inconsistent }
            let stalled = lastAccepted.map { time - $0 >= fallbackInterval } ?? true
            if let previous = samples.last, OwnerMatcher.similarity(embedding, previous) > maximumSimilarity, !stalled {
                return .tooSimilar
            }
        }
        samples.append(embedding)
        lastAccepted = time
        return isComplete ? .complete : .accepted
    }

    mutating func reset() {
        samples = []
        lastAccepted = nil
    }

    private static func mean(of vectors: [FaceEmbedding]) -> [Float] {
        guard let first = vectors.first else { return [] }
        var sum = [Float](repeating: 0, count: first.count)
        for vector in vectors where vector.count == sum.count {
            for i in sum.indices { sum[i] += vector[i] }
        }
        return sum
    }
}
