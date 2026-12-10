import Foundation

/// A confirmed reading of the space in front of the Mac.
enum DetectedCondition: Sendable, Equatable {
    /// Monitoring has started but nothing has been confirmed yet
    /// (or presence detection is off and no additional person is in view).
    case searching
    case present
    case away
    case additionalPeople(count: Int)
}

struct DetectionConfiguration: Sendable, Equatable {
    var presenceDetectionEnabled = true
    var additionalPersonDetectionEnabled = true
    /// Seconds with no face before the user counts as away.
    var absenceTimeout: TimeInterval = 30
    /// Seconds a presence or additional-person reading must persist before it's confirmed.
    var confirmationDuration: TimeInterval = 2
    /// Expected seconds between samples. Used to tell a missed frame from a real change.
    var sampleInterval: TimeInterval = 1.0 / 3

    /// A reading survives gaps up to this long. One or two frames where Vision misses
    /// a face (blinks, motion blur, turning the head) don't break it.
    var dropoutTolerance: TimeInterval { max(1.0, sampleInterval * 2.5) }

    /// How long a face must be seen steadily to restart the absence timer: in
    /// practice, two sightings in a row. Stray one-frame detections (posters,
    /// reflections, a face at the edge of the frame) would otherwise keep
    /// postponing "away" indefinitely after you leave.
    var absenceResetDuration: TimeInterval { sampleInterval * 0.9 }
}

struct DetectionUpdate: Sendable, Equatable {
    let condition: DetectedCondition
    /// Events to record. Empty when only the face count changed.
    let events: [PresenceEvent.Kind]
}

/// Turns raw per-frame face counts into confirmed, debounced conditions.
///
/// Pure and synchronous: no timers, no clock, no camera. Time comes only from
/// sample timestamps, so tests can replay exact timelines.
///
/// - A condition must persist (`confirmationDuration`, or `absenceTimeout` for away)
///   before it's confirmed, so a single frame never changes anything.
/// - `process` returns an update only when the condition changes, so continuous
///   detection never produces duplicate events.
struct DetectionStateMachine: Sendable {
    private(set) var condition: DetectedCondition = .searching
    var configuration: DetectionConfiguration

    private var faceStreak = Streak()   // ≥ 1 face
    private var crowdStreak = Streak()  // ≥ 2 faces
    private var occupiedStreak = Streak()  // a face, or a person sitting close
    private var emptyStreak = Streak()     // nobody: no face and no nearby body
    /// With owner recognition: when the owner's face was last seen, and whether
    /// someone else's face has been seen since.
    private var lastOwnerSeen: TimeInterval?
    private var strangerSinceOwner = false
    /// How long after the owner's face was last seen a body near the camera still
    /// counts as the owner (looking down at a phone, turned to a second screen).
    static let ownerBodyGrace: TimeInterval = 120

    init(configuration: DetectionConfiguration) {
        self.configuration = configuration
    }

    mutating func process(_ sample: DetectionSample) -> DetectionUpdate? {
        let now = sample.timestamp
        let tolerance = configuration.dropoutTolerance
        // Missed faces are bridged (Vision drops frames). A face restarts the absence
        // timer only once it has been seen steadily, so a user who is detected most
        // of the time is never declared away, but a stray blip can't hold it off.
        // Presence is confirmed by faces only. Absence needs no face *and* no person
        // sitting close, so looking down or turning away never counts as leaving.
        // With owner recognition on, only the owner's face counts as the user, and a
        // body close to the camera counts only while no face is visible: someone else
        // sitting down never keeps the screen open.
        let userSeen = Self.userSeen(in: sample)
        if sample.ownerInView == true {
            lastOwnerSeen = now
            strangerSinceOwner = false
        } else if sample.ownerInView == false && sample.faceCount >= 1 {
            strangerSinceOwner = true
        }
        let bodyCounts = sample.personNearby && bodyIsUser(at: now, sample: sample)
        if userSeen { faceStreak.record(now, tolerance: tolerance) }
        if userSeen || bodyCounts {
            occupiedStreak.record(now, tolerance: tolerance)
            if occupiedStreak.sustainedDuration(at: now, tolerance: tolerance) >= configuration.absenceResetDuration {
                emptyStreak.reset()
            }
        } else {
            emptyStreak.record(now, tolerance: tolerance)
        }
        if sample.faceCount >= 2 { crowdStreak.record(now, tolerance: tolerance) }

        let next = nextCondition(after: sample)
        guard next != condition else { return nil }
        let events = Self.events(from: condition, to: next)
        condition = next
        return DetectionUpdate(condition: next, events: events)
    }

    private func nextCondition(after sample: DetectionSample) -> DetectedCondition {
        let config = configuration
        let now = sample.timestamp
        let tolerance = config.dropoutTolerance

        let crowdConfirmed = config.additionalPersonDetectionEnabled
            && crowdStreak.sustainedDuration(at: now, tolerance: tolerance) >= config.confirmationDuration
        let presenceConfirmed = faceStreak.sustainedDuration(at: now, tolerance: tolerance) >= config.confirmationDuration
        let absenceConfirmed = emptyStreak.sustainedDuration(at: now, tolerance: tolerance) >= config.absenceTimeout
        let userSeen = Self.userSeen(in: sample)

        // The owner has gone, whoever else is in view: that's away, so the cover goes up.
        if sample.ownerInView != nil && config.presenceDetectionEnabled && absenceConfirmed {
            return .away
        }

        if case .additionalPeople(let count) = condition {
            // Stay until no second face has been seen for the confirmation duration.
            let crowdRecent = crowdStreak.timeSinceLastSeen(at: now) < config.confirmationDuration
            if config.additionalPersonDetectionEnabled && crowdRecent {
                if sample.faceCount >= 2 && sample.faceCount != count {
                    return .additionalPeople(count: sample.faceCount)
                }
                return condition
            }
            guard config.presenceDetectionEnabled else { return .searching }
            return absenceConfirmed ? .away : .present
        }

        if crowdConfirmed {
            return .additionalPeople(count: max(2, sample.faceCount))
        }
        guard config.presenceDetectionEnabled else { return .searching }

        switch condition {
        case .searching:
            if presenceConfirmed && userSeen { return .present }
            if absenceConfirmed { return .away }
        case .present:
            if absenceConfirmed { return .away }
        case .away:
            if presenceConfirmed && userSeen { return .present }
        case .additionalPeople:
            break
        }
        return condition
    }

    /// Whether a body close to the camera, with no face visible, is the user. Without
    /// recognition it always is. With it, only if the owner was the last face seen:
    /// once anyone else's face has appeared, a body could be theirs.
    private func bodyIsUser(at now: TimeInterval, sample: DetectionSample) -> Bool {
        guard sample.ownerInView != nil else { return true }
        guard sample.faceCount == 0, !strangerSinceOwner, let lastOwnerSeen else { return false }
        return now - lastOwnerSeen <= Self.ownerBodyGrace
    }

    /// Whether the user is in this frame: the owner when recognition is on, else any face.
    static func userSeen(in sample: DetectionSample) -> Bool {
        sample.ownerInView ?? (sample.faceCount >= 1)
    }

    static func events(from old: DetectedCondition, to new: DetectedCondition) -> [PresenceEvent.Kind] {
        switch (old, new) {
        case (.additionalPeople, .additionalPeople): []
        case (_, .additionalPeople): [.additionalPersonDetected]
        case (.additionalPeople, .away): [.additionalPersonCleared, .userLeft]
        case (.additionalPeople, _): [.additionalPersonCleared]
        case (.present, .present), (.away, .away), (.searching, .searching): []
        case (_, .present): [.userDetected]
        case (_, .away): [.userLeft]
        case (_, .searching): []
        }
    }
}

/// A run of samples that share a property, joined across short gaps.
private struct Streak: Sendable {
    private var start: TimeInterval?
    private var lastSeen: TimeInterval?

    mutating func reset() {
        start = nil
        lastSeen = nil
    }

    mutating func record(_ time: TimeInterval, tolerance: TimeInterval) {
        if let lastSeen, time - lastSeen <= tolerance {
            self.lastSeen = time
        } else {
            start = time
            lastSeen = time
        }
    }

    /// How long the streak has lasted, or 0 if it has lapsed.
    func sustainedDuration(at now: TimeInterval, tolerance: TimeInterval) -> TimeInterval {
        guard let start, let lastSeen, now - lastSeen <= tolerance else { return 0 }
        return lastSeen - start
    }

    func timeSinceLastSeen(at now: TimeInterval) -> TimeInterval {
        lastSeen.map { now - $0 } ?? .infinity
    }
}
