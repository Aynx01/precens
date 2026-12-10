import SwiftUI

/// The face scan: a round live preview with a ring of ticks that fill in as Presence
/// learns the owner's face. Used in onboarding and in Detection settings.
struct FaceScanView: View {
    @Environment(AppModel.self) private var model
    let session: FaceEnrollmentSession
    var diameter: CGFloat = 190

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.xl) {
            ring
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                status
                controls
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: session.state) { _, state in
            if state == .finished, let templates = session.templates {
                model.ownerFace.save(templates)
            }
        }
    }

    // MARK: Ring

    private static let tickCount = 72

    private var ring: some View {
        let filled = Int((session.progress * Double(Self.tickCount)).rounded())
        let outer = diameter + 44
        return ZStack {
            ForEach(0..<Self.tickCount, id: \.self) { index in
                Capsule()
                    .fill(index < filled || isDone ? Theme.Palette.accent : Theme.Palette.borderStrong)
                    .frame(width: 3, height: index < filled || isDone ? 14 : 10)
                    .offset(y: -(diameter / 2 + 14))
                    .rotationEffect(.degrees(Double(index) / Double(Self.tickCount) * 360))
            }
            .animation(Theme.Motion.quick, value: filled)

            Circle()
                .fill(Theme.Palette.surface)
                .overlay {
                    if session.state == .scanning {
                        CameraPreviewView(session: session.captureSession, faceBounds: [])
                            .scaleEffect(x: -1, y: 1) // mirror, like a mirror
                            .accessibilityLabel("Live camera preview")
                    }
                }
                .overlay { centreSymbol }
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Theme.Palette.border))
                .frame(width: diameter, height: diameter)
        }
        .frame(width: outer, height: outer)
    }

    @ViewBuilder
    private var centreSymbol: some View {
        switch session.state {
        case .finished:
            ZStack {
                Theme.Palette.accent.opacity(0.12)
                Image(systemName: "checkmark")
                    .font(.system(size: 56, weight: .semibold))
                    .foregroundStyle(Theme.Palette.accent)
            }
            .transition(.opacity)
        case .scanning:
            EmptyView()
        case .starting:
            ProgressView().controlSize(.small)
        case .idle, .failed:
            Image(systemName: model.ownerFace.isEnrolled ? "person.crop.circle.badge.checkmark" : "faceid")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(model.ownerFace.isEnrolled ? Theme.Palette.accent : .secondary)
        }
    }

    private var isDone: Bool { session.state == .finished }

    // MARK: Text and buttons

    @ViewBuilder
    private var status: some View {
        switch session.state {
        case .idle:
            if model.ownerFace.isEnrolled {
                Label("Your face is set up", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.Palette.accent)
            } else {
                Text("Position your face in the circle, then slowly move your head so Presence sees it from a few angles.")
                    .font(Theme.Typography.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .starting:
            Text("Starting camera…").foregroundStyle(.secondary)
        case .scanning:
            VStack(alignment: .leading, spacing: 4) {
                Text(session.hint.text)
                    .font(.system(size: 15, weight: .semibold))
                    .contentTransition(.opacity)
                    .animation(Theme.Motion.quick, value: session.hint)
                Text("\(Int(session.progress * 100))%")
                    .font(Theme.Typography.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        case .finished:
            VStack(alignment: .leading, spacing: 4) {
                Text("Face set up")
                    .font(.system(size: 15, weight: .semibold))
                Text("Presence now treats you as the owner of this Mac. If someone else sits down, it hides your screen.")
                    .font(Theme.Typography.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(Theme.Palette.alert)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let error = model.ownerFace.lastError {
            Text(error).font(Theme.Typography.caption).foregroundStyle(Theme.Palette.alert)
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch session.state {
        case .idle, .failed:
            Button { start() } label: {
                Label(model.ownerFace.isEnrolled ? "Scan Again" : "Scan My Face", systemImage: "faceid")
            }
            .buttonStyle(.pill(.prominent, large: true))
        case .starting, .scanning:
            Button("Cancel") { Task { await session.reset() } }
                .buttonStyle(.pill)
        case .finished:
            Button("Scan Again") { Task { await session.reset(); start() } }
                .buttonStyle(.pill)
        }
    }

    private func start() {
        let cameraID = model.settings.value.selectedCameraID
        Task { await session.start(cameraID: cameraID) }
    }
}
