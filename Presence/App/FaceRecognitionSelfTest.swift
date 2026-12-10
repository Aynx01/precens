#if DEBUG
import AppKit
import CoreImage
import Vision

/// Debug-only check of the recognition pipeline on still photos. Put JPEG or PNG
/// files in the app's temporary directory under `faces/` (name them
/// `<person>-<n>.jpg`), launch with `-PresenceFaceSelfTest YES`, and read
/// `faces/report.txt`: the similarity of every pair, and each aligned face as
/// `aligned-<file>.png` so the alignment can be checked by eye. Then the app quits.
@MainActor
enum FaceRecognitionSelfTest {
    static var isRequested: Bool {
        UserDefaults.standard.bool(forKey: "PresenceFaceSelfTest")
            || CommandLine.arguments.contains("-PresenceFaceSelfTest")
    }

    static func run() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("faces", isDirectory: true)
        var lines = ["Presence face recognition self-test, threshold \(OwnerMatcher.threshold)"]
        defer {
            try? lines.joined(separator: "\n").appending("\n").write(to: folder.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
        let embedder: FaceEmbedder
        do { embedder = try FaceEmbedder() } catch {
            lines.append("Model failed to load: \(error)")
            return
        }
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) && !$0.lastPathComponent.hasPrefix("aligned-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var results: [(name: String, embedding: FaceEmbedding)] = []
        for file in files {
            guard let image = CIImage(contentsOf: file, options: [.applyOrientationProperty: true]) else {
                lines.append("\(file.lastPathComponent): unreadable"); continue
            }
            let request = VNDetectFaceLandmarksRequest()
            try? VNImageRequestHandler(ciImage: image).perform([request])
            guard let face = (request.results ?? []).max(by: { $0.boundingBox.height < $1.boundingBox.height }),
                  let points = FacePoints(face, imageSize: image.extent.size) else {
                lines.append("\(file.lastPathComponent): no face with landmarks"); continue
            }
            do {
                let start = ProcessInfo.processInfo.systemUptime
                let embedding = try embedder.embedding(of: image, points: points)
                let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
                results.append((file.deletingPathExtension().lastPathComponent, embedding))
                lines.append(String(format: "%@: embedded in %.0f ms", file.lastPathComponent, ms))
                let pixels = try embedder.alignedPixels(of: image, points: points)
                writePNG(pixels, to: folder.appendingPathComponent("aligned-\(file.deletingPathExtension().lastPathComponent).png"))
            } catch {
                lines.append("\(file.lastPathComponent): \(error)")
            }
        }
        lines.append("")
        for i in results.indices {
            for j in results.indices where j > i {
                let a = results[i], b = results[j]
                let same = a.name.split(separator: "-").first == b.name.split(separator: "-").first
                let score = OwnerMatcher.similarity(a.embedding, b.embedding)
                let verdict = (score >= OwnerMatcher.threshold) == same ? "ok" : "WRONG"
                lines.append(String(format: "%@ vs %@: %.3f  %@ %@", a.name, b.name, score, same ? "same" : "diff", verdict))
            }
        }
    }

    private static func writePNG(_ rgba: [UInt8], to url: URL) {
        let side = FaceEmbedder.side
        var data = rgba
        guard let context = CGContext(data: &data, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let image = context.makeImage() else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }
}
#endif
