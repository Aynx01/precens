import CoreGraphics
import Foundation
import Testing

/// A unit vector pointing mostly along `axis`, tilted toward `tilt` by `amount`.
private func vector(_ axis: Int, tilt: Int = 1, amount: Float = 0, size: Int = 8) -> FaceEmbedding {
    var v = [Float](repeating: 0, count: size)
    v[axis] = 1
    v[tilt] += amount
    return OwnerMatcher.normalised(v)
}

struct OwnerMatcherTests {
    @Test func normalisedVectorsHaveUnitLength() {
        let v = OwnerMatcher.normalised([3, 4])
        #expect(abs(v[0] - 0.6) < 1e-6 && abs(v[1] - 0.8) < 1e-6)
    }

    @Test func similarityIsTheDotProductAndRejectsMismatchedSizes() {
        #expect(abs(OwnerMatcher.similarity(vector(0), vector(0)) - 1) < 1e-6)
        #expect(abs(OwnerMatcher.similarity(vector(0), vector(2))) < 1e-6)
        #expect(OwnerMatcher.similarity([1, 0], [1, 0, 0]) == -1)
    }

    @Test func scoreIsTheMeanOfTheBestThreeMatches() throws {
        let probe = vector(0)
        let templates = [vector(0), vector(0), vector(0), vector(2), vector(3)]
        let score = try #require(OwnerMatcher.score(probe, templates: templates))
        #expect(abs(score - 1) < 1e-6)
        #expect(OwnerMatcher.score(probe, templates: []) == nil)
    }

    @Test func ownerIsRecognisedAndAStrangerIsNot() {
        let templates = (0..<5).map { vector(0, tilt: 1, amount: Float($0) * 0.1) }
        #expect(OwnerMatcher.isOwner(vector(0, tilt: 2, amount: 0.2), templates: templates))
        #expect(!OwnerMatcher.isOwner(vector(4), templates: templates))
        #expect(!OwnerMatcher.isOwner(vector(0), templates: []))
    }
}

struct OwnerTrackerTests {
    private let left = CGRect(x: 0.1, y: 0.3, width: 0.3, height: 0.4)
    private let right = CGRect(x: 0.6, y: 0.3, width: 0.3, height: 0.4)

    @Test func aRecognisedFaceKeepsCountingAsTheOwnerWhenRecognitionMissesAFrame() {
        var tracker = OwnerTracker()
        do { let result = tracker.update([.init(bounds: left, matchesOwner: true)], at: 0); #expect(result) }
        // The same face moves slightly and the model misses it (head turned).
        let moved = left.offsetBy(dx: 0.02, dy: 0)
        do { let result = tracker.update([.init(bounds: moved, matchesOwner: false)], at: 0.25); #expect(result) }
    }

    @Test func aStrangerElsewhereInTheFrameIsNotTheOwner() {
        var tracker = OwnerTracker()
        do { let result = tracker.update([.init(bounds: left, matchesOwner: true)], at: 0); #expect(result) }
        do { let result = tracker.update([.init(bounds: right, matchesOwner: false)], at: 0.25); #expect(!result) }
    }

    @Test func theTrackIsDroppedAfterALongGap() {
        var tracker = OwnerTracker()
        do { let result = tracker.update([.init(bounds: left, matchesOwner: true)], at: 0); #expect(result) }
        do { let result = tracker.update([.init(bounds: left, matchesOwner: false)], at: 5); #expect(!result) }
    }

    @Test func noFacesMeansNoOwner() {
        var tracker = OwnerTracker()
        do { let result = tracker.update([.init(bounds: left, matchesOwner: true)], at: 0); #expect(result) }
        do { let result = tracker.update([], at: 0.25); #expect(!result) }
    }

    @Test func intersectionOverUnion() {
        #expect(abs(OwnerTracker.iou(left, left) - 1) < 1e-9)
        #expect(OwnerTracker.iou(left, right) == 0)
    }
}

struct FaceAlignmentTests {
    @Test func theReferencePointsMapOntoThemselves() throws {
        let transform = try #require(FaceAlignment.similarityTransform(from: FacePoints.reference.all, to: FacePoints.reference.all))
        #expect(abs(transform.a - 1) < 1e-6 && abs(transform.b) < 1e-6)
        #expect(abs(transform.tx) < 1e-4 && abs(transform.ty) < 1e-4)
    }

    @Test func aScaledAndShiftedFaceIsMappedBack() throws {
        let source = FacePoints.reference.all.map { CGPoint(x: $0.x * 2 + 30, y: $0.y * 2 + 10) }
        let transform = try #require(FaceAlignment.similarityTransform(from: source, to: FacePoints.reference.all))
        for (point, target) in zip(source, FacePoints.reference.all) {
            let mapped = point.applying(transform)
            #expect(abs(mapped.x - target.x) < 1e-3 && abs(mapped.y - target.y) < 1e-3)
        }
    }
}

struct FaceEnrollmentTests {
    @Test func collectsDistinctSamplesUntilComplete() {
        var enrollment = FaceEnrollment(targetCount: 3)
        do { let result = enrollment.offer(vector(0), at: 0); #expect(result == .accepted) }
        do { let result = enrollment.offer(vector(0, amount: 0.5), at: 0.5); #expect(result == .accepted) }
        do { let result = enrollment.offer(vector(0, tilt: 2, amount: 0.5), at: 1.0); #expect(result == .complete) }
        #expect(enrollment.isComplete && enrollment.progress == 1)
        #expect(enrollment.samples.count == 3)
    }

    @Test func nearDuplicatesAreSkippedUntilTheUserHasHeldStillAWhile() {
        var enrollment = FaceEnrollment(targetCount: 5)
        do { let result = enrollment.offer(vector(0), at: 0); #expect(result == .accepted) }
        do { let result = enrollment.offer(vector(0), at: 0.5); #expect(result == .tooSimilar) }
        do { let result = enrollment.offer(vector(0), at: 1.2); #expect(result == .accepted) }
    }

    @Test func samplesTooCloseInTimeAreSkipped() {
        var enrollment = FaceEnrollment(targetCount: 5)
        do { let result = enrollment.offer(vector(0), at: 0); #expect(result == .accepted) }
        do { let result = enrollment.offer(vector(0, amount: 0.5), at: 0.1); #expect(result == .tooSoon) }
    }

    @Test func someoneElseCannotJoinTheScan() {
        var enrollment = FaceEnrollment(targetCount: 5)
        do { let result = enrollment.offer(vector(0), at: 0); #expect(result == .accepted) }
        do { let result = enrollment.offer(vector(5), at: 0.5); #expect(result == .inconsistent) }
        #expect(enrollment.samples.count == 1)
    }
}

struct OwnerStateMachineTests {
    private func run(_ samples: [(faces: Int, owner: Bool?, seconds: TimeInterval)]) -> DetectionStateMachine {
        var machine = DetectionStateMachine(configuration: .test)
        var time: TimeInterval = 0
        for segment in samples {
            let end = time + segment.seconds
            while time < end - 1e-9 {
                _ = machine.process(DetectionSample(faceCount: segment.faces, timestamp: time, personNearby: false, ownerInView: segment.owner))
                time += DetectionConfiguration.test.sampleInterval
            }
        }
        return machine
    }

    @Test func theOwnerIsPresent() {
        #expect(run([(1, true, 3)]).condition == .present)
    }

    @Test func aStrangerAloneCountsAsTheOwnerBeingAway() {
        #expect(run([(1, true, 3), (1, false, 12)]).condition == .away)
    }

    @Test func aStrangerAloneNeverCountsAsTheOwnerArriving() {
        #expect(run([(1, false, 15)]).condition != .present)
    }

    @Test func severalStrangersWithoutTheOwnerCountAsAway() {
        #expect(run([(1, true, 3), (3, false, 12)]).condition == .away)
    }

    @Test func withoutRecognitionAnyFaceCountsAsTheUser() {
        #expect(run([(1, nil, 3), (1, nil, 12)]).condition == .present)
    }
}

@MainActor
struct OwnerFaceStoreTests {
    @Test func savesAndDeletesTemplates() {
        let store = InMemoryFaceTemplateStore()
        let face = OwnerFace(store: store)
        #expect(!face.isEnrolled)
        var changes = 0
        face.onChange = { changes += 1 }
        face.save([vector(0), vector(1)])
        #expect(face.isEnrolled)
        #expect(store.load()?.count == 2)
        #expect(OwnerFace(store: store).isEnrolled)
        face.delete()
        #expect(!face.isEnrolled)
        #expect(store.load() == nil)
        #expect(changes == 2)
    }

    @Test func recognitionSettingDefaultsOnAndDecodesWhenMissing() throws {
        #expect(PresenceSettings().recognizeOwner)
        let decoded = try JSONDecoder().decode(PresenceSettings.self, from: Data(#"{"recognizeOwner": false}"#.utf8))
        #expect(!decoded.recognizeOwner)
        let old = try JSONDecoder().decode(PresenceSettings.self, from: Data("{}".utf8))
        #expect(old.recognizeOwner)
    }
}

struct FileFaceTemplateStoreTests {
    @Test func savesLoadsAndDeletesPrivately() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("owner-face.json")
        let store = FileFaceTemplateStore(url: url)
        #expect(store.load() == nil)
        try store.save([[0.5, 0.25], [1, 0]])
        #expect(store.load() == [[0.5, 0.25], [1, 0]])
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        try store.delete()
        #expect(store.load() == nil)
        try store.delete() // deleting twice is fine
        try FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

/// Real-world timelines: faces drop out of some frames, and a body near the camera
/// is often all Vision sees.
struct OwnerHandoverTests {
    /// Each frame: faces, whether the owner is among them, whether a body is close.
    private func run(_ pattern: [(faces: Int, owner: Bool?, body: Bool)], for seconds: TimeInterval,
                     after setup: [(faces: Int, owner: Bool?, body: Bool, seconds: TimeInterval)] = []) -> DetectionStateMachine {
        var machine = DetectionStateMachine(configuration: .test)
        var time: TimeInterval = 0
        let step = DetectionConfiguration.test.sampleInterval
        for segment in setup {
            let end = time + segment.seconds
            while time < end - 1e-9 {
                _ = machine.process(DetectionSample(faceCount: segment.faces, timestamp: time, personNearby: segment.body, ownerInView: segment.owner))
                time += step
            }
        }
        let end = time + seconds
        var index = 0
        while time < end - 1e-9 {
            let frame = pattern[index % pattern.count]
            _ = machine.process(DetectionSample(faceCount: frame.faces, timestamp: time, personNearby: frame.body, ownerInView: frame.owner))
            index += 1
            time += step
        }
        return machine
    }

    @Test func aFriendAloneIsCoveredEvenWhenTheirFaceKeepsDroppingOut() {
        // The friend's face is seen in some frames and only their body in others.
        let friend: [(faces: Int, owner: Bool?, body: Bool)] = [(1, false, true), (0, false, true), (0, false, true)]
        let machine = run(friend, for: 20, after: [(1, true, true, 3)])
        #expect(machine.condition == .away)
    }

    @Test func aFriendWhoSitsDownStraightAwayIsCovered() {
        let friend: [(faces: Int, owner: Bool?, body: Bool)] = [(1, false, true), (0, false, true)]
        #expect(run(friend, for: 20).condition != .present)
    }

    @Test func theOwnerLookingDownStaysPresent() {
        // Only the owner's body is visible, with the odd glimpse of their face.
        let lookingDown: [(faces: Int, owner: Bool?, body: Bool)] = Array(repeating: (0, false, true), count: 8) + [(1, true, true)]
        let machine = run(lookingDown, for: 60, after: [(1, true, true, 3)])
        #expect(machine.condition == .present)
    }

    @Test func theOwnerWhoseFaceFlickersStaysPresent() {
        let flicker: [(faces: Int, owner: Bool?, body: Bool)] = [(1, true, false), (0, false, false), (1, true, false), (0, false, true)]
        #expect(run(flicker, for: 60, after: [(1, true, true, 3)]).condition == .present)
    }

    @Test func severalStrangersWithoutTheOwnerAreCovered() {
        let crowd: [(faces: Int, owner: Bool?, body: Bool)] = [(2, false, true), (0, false, true)]
        #expect(run(crowd, for: 20, after: [(1, true, true, 3)]).condition == .away)
    }
}

struct OwnerTrackerHandoverTests {
    private let seat = CGRect(x: 0.3, y: 0.2, width: 0.4, height: 0.55)

    @Test func aClearStrangerInTheOwnersSeatEndsTheTrack() {
        var tracker = OwnerTracker()
        do { let result = tracker.update([.init(bounds: seat, matchesOwner: true)], at: 0); #expect(result) }
        do { let result = tracker.update([.init(bounds: seat, matchesOwner: false, isClearlyStranger: true)], at: 0.3); #expect(!result) }
        // An unsure frame right after can't bring the track back.
        do { let result = tracker.update([.init(bounds: seat, matchesOwner: false)], at: 0.6); #expect(!result) }
    }

    @Test func anUnsureFaceIsCarriedForAtMostThreeSeconds() {
        var tracker = OwnerTracker()
        do { let result = tracker.update([.init(bounds: seat, matchesOwner: true)], at: 0); #expect(result) }
        do { let result = tracker.update([.init(bounds: seat, matchesOwner: false)], at: 1); #expect(result) }
        do { let result = tracker.update([.init(bounds: seat, matchesOwner: false)], at: 2); #expect(result) }
        do { let result = tracker.update([.init(bounds: seat, matchesOwner: false)], at: 3.5); #expect(!result) }
    }
}
