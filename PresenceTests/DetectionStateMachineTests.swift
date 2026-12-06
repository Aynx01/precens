import Foundation
import Testing

/// Replays face-count timelines through the state machine.
/// Samples arrive every `interval` seconds, like a real camera at that rate.
private struct Timeline {
    var machine: DetectionStateMachine
    var time: TimeInterval = 0
    let interval: TimeInterval
    private(set) var updates: [(time: TimeInterval, update: DetectionUpdate)] = []

    init(_ configuration: DetectionConfiguration = .test) {
        machine = DetectionStateMachine(configuration: configuration)
        interval = configuration.sampleInterval
    }

    /// Feeds `faces` for `seconds`, one sample per interval.
    mutating func feed(_ faces: Int, for seconds: TimeInterval) {
        let end = time + seconds
        while time < end - 1e-9 {
            feedOnce(faces)
        }
    }

    /// Feeds frames with no face but a person sitting close (looking down, turned away).
    mutating func feedBodyOnly(for seconds: TimeInterval) {
        let end = time + seconds
        while time < end - 1e-9 {
            feedOnce(0, personNearby: true)
        }
    }

    mutating func feedOnce(_ faces: Int, personNearby: Bool = false) {
        if let update = machine.process(DetectionSample(faceCount: faces, timestamp: time, personNearby: personNearby)) {
            updates.append((time, update))
        }
        time += interval
    }

    var condition: DetectedCondition { machine.condition }
    var events: [PresenceEvent.Kind] { updates.flatMap(\.update.events) }
}

extension DetectionConfiguration {
    static let test = DetectionConfiguration(
        presenceDetectionEnabled: true,
        additionalPersonDetectionEnabled: true,
        absenceTimeout: 10,
        confirmationDuration: 2,
        sampleInterval: 0.25
    )
}

struct DetectionStateMachineTests {
    // MARK: Presence and confirmation

    @Test func startsSearchingWithNoEvents() {
        let timeline = Timeline()
        #expect(timeline.condition == .searching)
        #expect(timeline.events.isEmpty)
    }

    @Test func presenceRequiresTheConfirmationDuration() {
        var timeline = Timeline()
        timeline.feed(1, for: 1.75)
        #expect(timeline.condition == .searching)
        timeline.feed(1, for: 0.5)
        #expect(timeline.condition == .present)
        #expect(timeline.events == [.userDetected])
    }

    @Test func confirmationTimeIsMeasuredFromTheFirstSample() throws {
        var timeline = Timeline()
        timeline.feed(1, for: 3)
        let confirmedAt = try #require(timeline.updates.first?.time)
        #expect(confirmedAt >= 2)
        #expect(confirmedAt < 2.25 + 1e-9)
    }

    @Test func continuousPresenceProducesOneEvent() {
        var timeline = Timeline()
        timeline.feed(1, for: 120)
        #expect(timeline.events == [.userDetected])
    }

    // MARK: Absence timeout

    @Test func absenceShorterThanTimeoutKeepsUserPresent() {
        var timeline = Timeline()
        timeline.feed(1, for: 3)
        timeline.feed(0, for: 9.5)
        #expect(timeline.condition == .present)
    }

    @Test func absenceLongerThanTimeoutMarksUserAwayOnce() {
        var timeline = Timeline()
        timeline.feed(1, for: 3)
        timeline.feed(0, for: 60)
        #expect(timeline.condition == .away)
        #expect(timeline.events == [.userDetected, .userLeft])
    }

    @Test func awayIsDeclaredAtTheTimeoutNotLater() throws {
        var timeline = Timeline()
        timeline.feed(1, for: 3)
        let leftAt = timeline.time
        timeline.feed(0, for: 20)
        let away = try #require(timeline.updates.first { $0.update.condition == .away })
        #expect(away.time - leftAt >= 10)
        #expect(away.time - leftAt <= 10.25 + 1e-9)
    }

    @Test func returningUserIsDetectedAfterConfirmation() {
        var timeline = Timeline()
        timeline.feed(1, for: 3)
        timeline.feed(0, for: 15)
        timeline.feed(1, for: 1)
        #expect(timeline.condition == .away)
        timeline.feed(1, for: 1.5)
        #expect(timeline.condition == .present)
        #expect(timeline.events == [.userDetected, .userLeft, .userDetected])
    }

    @Test func emptyRoomAtStartIsReportedAsAway() {
        var timeline = Timeline()
        timeline.feed(0, for: 11)
        #expect(timeline.condition == .away)
    }

    // MARK: Flicker tolerance

    @Test func aMissedFrameDoesNotResetPresenceOrCountAsAbsence() {
        var timeline = Timeline()
        for _ in 0..<200 {
            timeline.feedOnce(1)
            timeline.feedOnce(1)
            timeline.feedOnce(1)
            timeline.feedOnce(0)  // Vision misses the face one frame in four.
        }
        #expect(timeline.condition == .present)
        #expect(timeline.events == [.userDetected])
    }

    @Test func aStrayFaceWhileAwayDoesNotBringTheUserBack() {
        var timeline = Timeline()
        timeline.feed(0, for: 12)
        timeline.feedOnce(1)
        timeline.feed(0, for: 5)
        #expect(timeline.condition == .away)
        #expect(timeline.events == [.userLeft])
    }

    @Test func aLongGapBetweenSamplesBreaksAStreak() {
        var machine = DetectionStateMachine(configuration: .test)
        _ = machine.process(DetectionSample(faceCount: 1, timestamp: 0))
        // Nothing for 5 s (beyond the 1 s tolerance), then a single sample.
        let update = machine.process(DetectionSample(faceCount: 1, timestamp: 5))
        #expect(update == nil)
        #expect(machine.condition == .searching)
    }

    // MARK: Additional people

    @Test func aSingleFrameWithTwoFacesDoesNotTrigger() {
        var timeline = Timeline()
        timeline.feed(1, for: 3)
        timeline.feedOnce(2)
        timeline.feed(1, for: 10)
        #expect(timeline.condition == .present)
        #expect(!timeline.events.contains(.additionalPersonDetected))
    }

    @Test func briefSecondFaceShorterThanConfirmationDoesNotTrigger() {
        var timeline = Timeline()
        timeline.feed(1, for: 3)
        timeline.feed(2, for: 1.5)
        timeline.feed(1, for: 5)
        #expect(!timeline.events.contains(.additionalPersonDetected))
    }

    @Test func persistentSecondFaceIsConfirmedOnce() {
        var timeline = Timeline()
        timeline.feed(1, for: 3)
        timeline.feed(2, for: 30)
        #expect(timeline.condition == .additionalPeople(count: 2))
        #expect(timeline.events == [.userDetected, .additionalPersonDetected])
    }

    @Test func multipleFacesAreCountedAndCountChangesAreNotNewEvents() {
        var timeline = Timeline()
        timeline.feed(1, for: 3)
        timeline.feed(2, for: 3)
        timeline.feed(3, for: 3)
        #expect(timeline.condition == .additionalPeople(count: 3))
        #expect(timeline.events.filter { $0 == .additionalPersonDetected }.count == 1)
    }

    @Test func additionalPersonClearsAfterConfirmation() {
        var timeline = Timeline()
        timeline.feed(1, for: 3)
        timeline.feed(2, for: 3)
        timeline.feed(1, for: 1.5)
        #expect(timeline.condition == .additionalPeople(count: 2))
        timeline.feed(1, for: 1)
        #expect(timeline.condition == .present)
        #expect(timeline.events == [.userDetected, .additionalPersonDetected, .additionalPersonCleared])
    }

    @Test func everyoneLeavingAfterAnAdditionalPersonEndsAway() {
        var timeline = Timeline()
        timeline.feed(2, for: 3)
        timeline.feed(0, for: 15)
        #expect(timeline.condition == .away)
        #expect(timeline.events == [.additionalPersonDetected, .additionalPersonCleared, .userLeft])
    }

    // MARK: Configuration

    @Test func additionalPersonDetectionCanBeTurnedOff() {
        var config = DetectionConfiguration.test
        config.additionalPersonDetectionEnabled = false
        var timeline = Timeline(config)
        timeline.feed(3, for: 30)
        #expect(timeline.condition == .present)
        #expect(timeline.events == [.userDetected])
    }

    @Test func presenceDetectionCanBeTurnedOff() {
        var config = DetectionConfiguration.test
        config.presenceDetectionEnabled = false
        var timeline = Timeline(config)
        timeline.feed(1, for: 5)
        timeline.feed(0, for: 30)
        #expect(timeline.condition == .searching)
        timeline.feed(2, for: 3)
        #expect(timeline.condition == .additionalPeople(count: 2))
        timeline.feed(1, for: 3)
        #expect(timeline.condition == .searching)
        #expect(timeline.events == [.additionalPersonDetected, .additionalPersonCleared])
    }

    @Test func turningOffAdditionalDetectionWhileActiveClearsIt() {
        var timeline = Timeline()
        timeline.feed(2, for: 3)
        timeline.machine.configuration.additionalPersonDetectionEnabled = false
        timeline.feedOnce(2)
        #expect(timeline.condition == .present)
    }

    @Test func toleranceScalesWithSlowSampleRates() {
        var config = DetectionConfiguration.test
        config.sampleInterval = 1
        #expect(config.dropoutTolerance == 2.5)
        config.sampleInterval = 0.1
        #expect(config.dropoutTolerance == 1)
    }
}

struct FaceFilterTests {
    private let nearby = FaceFilter.Candidate(confidence: 0.95, relativeHeight: 0.3)
    private let distant = FaceFilter.Candidate(confidence: 0.9, relativeHeight: 0.05)
    private let doubtful = FaceFilter.Candidate(confidence: 0.5, relativeHeight: 0.3)

    @Test func lowSensitivityOnlyCountsClearNearbyFaces() {
        #expect(FaceFilter.count([nearby, distant, doubtful], sensitivity: .low) == 1)
    }

    @Test func balancedSensitivityIgnoresSmallAndDoubtfulFaces() {
        #expect(FaceFilter.count([nearby, distant, doubtful], sensitivity: .balanced) == 1)
    }

    @Test func highSensitivityCountsDistantAndLessCertainFaces() {
        #expect(FaceFilter.count([nearby, distant, doubtful], sensitivity: .high) == 3)
    }

    @Test func noCandidatesMeansNoFaces() {
        #expect(FaceFilter.count([], sensitivity: .high) == 0)
    }
}

// MARK: - Stray detections after leaving

extension DetectionStateMachineTests {
    @Test func strayOneFrameFacesDoNotPostponeAway() {
        var timeline = Timeline()
        timeline.feed(1, for: 3)
        #expect(timeline.condition == .present)
        // After leaving, a false detection every 2 seconds (a poster, a reflection).
        for _ in 0..<6 {
            timeline.feed(0, for: 1.75)
            timeline.feedOnce(1)
        }
        // 12 s after leaving, with a 10 s timeout: away despite the blips.
        #expect(timeline.condition == .away)
        let leftAt = timeline.updates.first { $0.update.events.contains(.userLeft) }?.time ?? .infinity
        #expect(leftAt <= 3 + 10 + 0.5)
    }

    @Test func steadyFaceRestartsTheAbsenceTimer() {
        var timeline = Timeline()
        timeline.feed(1, for: 3)
        timeline.feed(0, for: 8)
        timeline.feed(1, for: 0.5)   // two frames in a row: really back
        timeline.feed(0, for: 8)
        // 8 s since the steady sighting: not yet away.
        #expect(timeline.condition == .present)
        timeline.feed(0, for: 2.5)
        #expect(timeline.condition == .away)
    }
}

// MARK: - Fast away with a nearby body

extension DetectionStateMachineTests {
    private static let fast = DetectionConfiguration(
        presenceDetectionEnabled: true, additionalPersonDetectionEnabled: true,
        absenceTimeout: 1, confirmationDuration: 2, sampleInterval: 1.0 / 3)

    @Test func leavingIsNoticedWithinAboutASecond() {
        var timeline = Timeline(Self.fast)
        timeline.feed(1, for: 3)
        #expect(timeline.condition == .present)
        let leftAt = timeline.time
        timeline.feed(0, for: 2)
        let awayAt = timeline.updates.first { $0.update.condition == .away }?.time ?? .infinity
        #expect(awayAt - leftAt <= 1.4)
    }

    @Test func lookingDownOrTurningAwayIsNotLeaving() {
        var timeline = Timeline(Self.fast)
        timeline.feed(1, for: 3)
        timeline.feedBodyOnly(for: 20)
        #expect(timeline.condition == .present)
        #expect(!timeline.events.contains(.userLeft))
    }

    @Test func aBodyAloneNeverConfirmsPresenceOrASecondPerson() {
        var timeline = Timeline(Self.fast)
        timeline.feed(0, for: 3)
        #expect(timeline.condition == .away)
        timeline.feedBodyOnly(for: 5)
        #expect(timeline.condition == .away, "Coming back needs a face")
    }

    @Test func standingUpAndLeavingStillCountsOnceTheBodyIsGone() {
        var timeline = Timeline(Self.fast)
        timeline.feed(1, for: 3)
        timeline.feedBodyOnly(for: 1)   // getting up
        let goneAt = timeline.time
        timeline.feed(0, for: 2)
        let awayAt = timeline.updates.first { $0.update.condition == .away }?.time ?? .infinity
        #expect(awayAt - goneAt <= 1.4)
    }

    @Test func bodyFilterIgnoresPeopleInTheBackground() {
        #expect(BodyFilter.isNearby(confidence: 0.9, relativeHeight: 0.7))
        #expect(!BodyFilter.isNearby(confidence: 0.9, relativeHeight: 0.2), "Someone walking past behind you")
        #expect(!BodyFilter.isNearby(confidence: 0.2, relativeHeight: 0.7))
    }
}
