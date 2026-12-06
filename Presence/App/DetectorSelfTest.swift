#if DEBUG
import AppKit
import AVFoundation

/// Debug-only hardware check. Launch with `-PresenceDetectorSelfTest YES` to run the
/// real camera + Vision pipeline for a few seconds, write the face counts and
/// timings to `presence-selftest.log` in the app's temporary directory, and quit.
/// Nothing but counts and timestamps is written.
@MainActor
enum DetectorSelfTest {
    static var isRequested: Bool {
        UserDefaults.standard.bool(forKey: "PresenceDetectorSelfTest")
            || CommandLine.arguments.contains("-PresenceDetectorSelfTest")
    }

    static var logURL: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("presence-selftest.log")
    }

    static func run(duration: TimeInterval = 15) async {
        var lines: [String] = ["Presence detector self-test, \(Date.now.formatted(.iso8601))"]
        func write() {
            try? lines.joined(separator: "\n").appending("\n").write(to: logURL, atomically: true, encoding: .utf8)
        }

        lines.append("Camera permission at launch: \(AVCaptureDevice.authorizationStatus(for: .video).rawValue) (0 = not asked, 2 = denied, 3 = allowed)")
        write()

        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            lines.append("Requesting camera permission…")
            write()
            _ = await AVCaptureDevice.requestAccess(for: .video)
        }
        lines.append("Camera permission: \(AVCaptureDevice.authorizationStatus(for: .video).rawValue) (3 = authorized)")

        let detector = CameraFaceDetector()
        let configuration = DetectorConfiguration(cameraID: nil, analysisInterval: 1.0 / 3, sensitivity: .balanced)
        let launchedAt = ProcessInfo.processInfo.systemUptime
        do {
            let stream = try await detector.start(configuration: configuration)
            lines.append("Camera started in \(String(format: "%.2f", ProcessInfo.processInfo.systemUptime - launchedAt)) s")
            if let device = try? CameraFaceDetector.resolveDevice(id: nil) {
                let ranges = device.activeFormat.videoSupportedFrameRateRanges.map { "\($0.minFrameRate)-\($0.maxFrameRate)" }
                lines.append("Device \(device.localizedName): ranges \(ranges), min frame duration \(device.activeVideoMinFrameDuration.seconds) s, max \(device.activeVideoMaxFrameDuration.seconds) s")
            }
            write()
            var machine = DetectionStateMachine(configuration: DetectionConfiguration(
                absenceTimeout: 5, confirmationDuration: 2, sampleInterval: configuration.analysisInterval))
            let deadline = ProcessInfo.processInfo.systemUptime + duration
            var counts: [Int: Int] = [:]
            for await output in stream {
                switch output {
                case .sample(let sample):
                    counts[sample.faceCount, default: 0] += 1
                    var line = String(format: "t=%6.2f faces=%d", sample.timestamp - launchedAt, sample.faceCount)
                    if let update = machine.process(sample) {
                        line += "  -> \(update.condition) \(update.events.map(\.rawValue))"
                    }
                    lines.append(line)
                case .failure(let failure):
                    lines.append("FAILURE: \(failure)")
                }
                write()
                if ProcessInfo.processInfo.systemUptime > deadline { break }
            }
            let frames = detector.frameCounts
            await detector.stop()
            lines.append("Frames delivered: \(frames.delivered), analysed: \(frames.analysed)")
            let total = counts.values.reduce(0, +)
            lines.append("Samples: \(total) in \(Int(duration)) s; by face count: \(counts.sorted { $0.key < $1.key })")
            lines.append("Camera stopped and session released.")
        } catch {
            lines.append("START FAILED: \(error)")
        }
        lines.append("DONE")
        write()
        NSApp.terminate(nil)
    }
}
#endif
