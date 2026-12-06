# Presence — Architecture

Stage 2 deliverable. Describes how Presence is structured, why, and which platform
limits shape the design. Update this file when a decision changes.

## 1. Platform baseline

| Item | Decision | Reason |
|---|---|---|
| Build environment | Xcode 27.2, macOS SDK 27.2, Swift 6.4 (Swift 6 language mode) | Installed toolchain |
| Minimum macOS | **14.0 Sonoma** | `@Observable`, SwiftData, `SettingsLink`, `ContentUnavailableView`, `onChange(of:initial:)`, `.continuityCamera` / `.external` device types, `NSApp.activate()` all need 14. Covers the large majority of active Macs. |
| Architectures | arm64 + x86_64 (universal, Release) | Vision and AVFoundation are available on both |
| UI | SwiftUI, with AppKit where SwiftUI has no equivalent (overlay windows, app activation, appearance) | |
| Distribution | Developer ID–signed, notarised DMG, direct download | Not the Mac App Store, but the app is still sandboxed (below) |
| Sandbox | **App Sandbox ON** + Hardened Runtime, camera entitlement only | Strongest privacy story we can verify. None of the planned features needs a sandbox exception (see §6). Keeps a Mac App Store release possible later. |
| Dependencies | None third-party | Requirement |

## 2. Layering

```
┌──────────────────────────────────────────────────────────────┐
│ Features (SwiftUI views)                                     │
│ Dashboard · Detection · Rules · Privacy Mode · Activity ·    │
│ Settings · Onboarding · MenuBar                              │
└───────────────▲──────────────────────────────────────────────┘
                │ reads observable state, calls intents
┌───────────────┴──────────────────────────────────────────────┐
│ AppModel  (@MainActor @Observable, composition root / DI)    │
│ owns the services below, exposes PresenceState to the UI     │
└──┬─────────────┬───────────────┬──────────────┬──────────────┘
   │             │               │              │
┌──▼─────────┐ ┌─▼────────────┐ ┌▼────────────┐ ┌▼──────────────┐
│ Monitoring │ │ Privacy      │ │ Storage     │ │ System        │
│ Coordinator│ │ RuleEngine + │ │ EventStore  │ │ Notifications │
│            │ │ Manager      │ │ (SwiftData) │ │ LaunchAtLogin │
└──┬─────────┘ └──────────────┘ └─────────────┘ └───────────────┘
   │ DetectionSample stream (faceCount, timestamp)
┌──▼──────────────────────┐   ┌──────────────────────────────┐
│ DetectionStateMachine   │◄──│ FaceDetectionProvider        │
│ (pure, synchronous,     │   │  ├─ CameraFaceDetector       │
│  clock injected)        │   │  │   AVCaptureSession+Vision │
└─────────────────────────┘   │  └─ MockFaceDetector (tests) │
                              └──────────────────────────────┘
```

Rules:

- **Core never imports SwiftUI.** Presentation mapping (titles, colours, symbols)
  lives in `Features/Shared`.
- **The state machine is pure.** It takes `(faceCount, timestamp)` samples and
  returns transitions. No timers, no camera, no `Date()` calls inside, so tests
  can replay exact timelines.
- **Camera and Vision sit behind a protocol** (`FaceDetectionProvider`) so the
  state machine, rule engine and coordinator are tested without hardware.
- Views get services through `AppModel` in the SwiftUI environment. Services take
  their dependencies (UserDefaults, clock, provider) in their initialisers.

## 3. Folder structure

```
Presence.xcodeproj           objectVersion 77, file-system-synchronised folders
Config/                      Info.plist additions, (later) release entitlements, ExportOptions
Presence/
  App/                       PresenceApp, AppDelegate, AppModel, WindowID, AppInfo
  Core/
    Detection/               PresenceState, DetectionStateMachine, MonitoringCoordinator   (Stage 4)
    Camera/                  CameraPermissionManager, CameraCatalog, CameraFaceDetector   (detector: Stage 4)
    Privacy/                 PrivacyRule, PrivacyAction, PrivacyRuleEngine, PrivacyManager (Stage 5)
    Notifications/           NotificationPermissionManager, NotificationManager
    Storage/                 EventStore (SwiftData)                                         (Stage 6)
    Settings/                PresenceSettings (Codable), SettingsStore
    System/                  LaunchAtLoginController, PowerSourceMonitor, Licensing        (later)
  Features/                  one folder per screen, plus Shared presentation helpers
  DesignSystem/              Theme (palette, spacing, type), Components/
  Resources/                 Assets.xcassets
PresenceTests/               Swift Testing suites
docs/
```

The suggested `Components/Sidebar.swift` lives in `Features/Shared` because the
sidebar knows about navigation, which is app-specific rather than a reusable
component.

## 4. Detection pipeline (Stage 4)

1. **Capture.** `AVCaptureSession` on a dedicated serial queue, preset `.vga640x480`
   (or the lowest format the device offers). `AVCaptureVideoDataOutput` with
   `alwaysDiscardsLateVideoFrames = true`, 420v pixel format (Vision-native, no
   conversion). Where the device supports it, `activeVideoMinFrameDuration` is
   lowered so the camera itself delivers fewer frames.
2. **Throttle.** Only one frame per analysis interval reaches Vision:
   Battery Saver 1/s, Balanced 3/s (default), Responsive 6/s. Halved on battery
   power when "Reduce on battery" is on (IOKit power-source notifications, no
   polling). Frames arriving while an analysis is in flight are dropped.
3. **Analyse.** `VNDetectFaceRectanglesRequest` via a reused `VNSequenceRequestHandler`.
   Observations are filtered by confidence and minimum face size, both derived
   from the Sensitivity setting. Output: `DetectionSample(faceCount, timestamp)`.
   The pixel buffer is released as soon as the request returns; nothing is copied,
   written or kept.
4. **Decide.** `DetectionStateMachine` turns raw counts into confirmed states:
   - `present` needs ≥1 face continuously for the confirmation duration.
   - `away` needs 0 faces continuously for the absence timeout. Any face sighting
     restarts that timer, so a user who is detected most of the time is never
     declared away. Missed faces, by contrast, are bridged for
     max(1 s, 2.5 × sample interval).
   - `additionalPerson` needs ≥2 faces continuously for the confirmation duration.
   - Single-frame flickers are smoothed by requiring persistence, never by
     averaging frames.
   - An event is emitted **only on a state change**, which suppresses duplicates
     by construction.
5. **Publish.** The coordinator hops to the main actor and updates `AppModel`.
   Transitions also go to the rule engine (Stage 5) and the event store (Stage 6).

States the UI can show: `notMonitoring`, `starting`, `userPresent`, `userAway`,
`additionalPerson(count)`, `cameraUnavailable(reason)`. "Protection active" is a
separate flag (privacy mode), because it can coexist with any detection state.

**Error handling.** We observe `AVCaptureSession.runtimeErrorNotification`,
`AVCaptureDevice.wasDisconnectedNotification`, session interruption, and re-check
authorisation when the app becomes active. Each maps to
`cameraUnavailable(reason)`. Recovery: on reconnect or regained permission the
coordinator offers, or automatically attempts, a restart with capped backoff.
**Stop** tears down inputs and outputs and releases the session, so the camera
light turns off.

## 5. Concurrency model

- `AppModel`, settings, permission managers and all views: `@MainActor`.
- Capture and Vision: a `CameraFaceDetector` class whose mutable state is confined
  to its private serial `DispatchQueue` (AVFoundation requires a queue for the
  sample-buffer delegate). It is `@unchecked Sendable`, with the queue as the
  documented isolation. Samples leave through an `AsyncStream`.
- `MonitoringCoordinator` is `@MainActor`. The work it does per sample is tiny
  (one state-machine step), so a separate actor would add hops without benefit.
- `EventStore` uses a SwiftData `ModelContext` on the main actor. Writes are rare
  (state changes only).

## 6. Known platform limitations (read before Stage 4–5)

| Feature | Limitation | Plan |
|---|---|---|
| **Lock the Mac** | There is no public API to lock the screen. `SACLockScreenImmediate` is private, Ctrl-Cmd-Q via synthetic events needs Accessibility permission, `CGSession -suspend` was removed. | Offer **"Start screen saver"** (`NSWorkspace` opens `ScreenSaverEngine.app`, allowed in the sandbox). It locks **only if** "Require password after screen saver begins" is set in System Settings, and the UI says so. No silent locking. |
| **Overlay** | A window can cover the screen (`.screenSaver` level, all Spaces, full-screen auxiliary). Setting `sharingType = .none` keeps the overlay itself out of captures, but nothing stops screenshots of what is underneath, and nothing stops a person from seeing the screen through or around it. | Build it as a visual privacy curtain with an obvious dismiss control. Make no claims about screenshots or guaranteed protection. |
| **"Shoulder surfing"** | Face rectangles prove a face is in view, not that it is looking at the screen. `VNFaceObservation.yaw/pitch` exist but we cannot validate gaze accuracy. | Ship **additional-person detection**, labelled as such. No gaze feature unless separately validated. |
| **Face identity** | Vision can produce face prints. | Not used. We never distinguish *which* person is present, only how many faces are visible. |
| **Camera indicator** | macOS shows a hardware-tied green light and a menu bar indicator whenever the camera is in use. | Good for trust. We also show our own monitoring indicator. |
| **Permission revocation** | Revoking camera access while running may terminate the app (TCC behaviour varies by version) or make capture fail. | Re-check on app activation, handle capture errors, and show `cameraUnavailable(.permissionDenied)`. |
| **Ad-hoc signed debug builds** | TCC keys permissions to the code signature, so ad-hoc builds may prompt again after rebuilds. | Expected during development. Signed builds keep their permission. |
| **Launch at login** | `SMAppService.mainApp` works sandboxed, but the user can require approval in System Settings, and unsigned builds in DerivedData may fail to register. | Reflect `requiresApproval` and surface errors in Settings. |
| **Notifications** | The user can deny them. Alerts must not be the only feedback. | Mirror important events in-app and in the menu bar. |
| **Battery awareness** | No API reports camera power cost directly. | Lower the analysis rate on battery and in Low Power Mode. Measure CPU with Instruments in Stage 7. |

## 7. Persistence

- **Settings:** a `Codable` `PresenceSettings` struct, stored as JSON in the
  sandboxed `UserDefaults`. Missing or unknown keys fall back to defaults per
  field, so adding a setting never resets the others. Nothing secret is stored
  there.
- **Event history (Stage 6):** SwiftData, one `PresenceEventRecord` model
  (timestamp, kind, optional face count). Never images. Users can clear it, with
  optional retention (for example 30 days).
- **Licence (Stage 8):** a `LicenseProvider` protocol. The default implementation
  reports "unlicensed / development". A future implementation validates a key
  against the website backend and stores it in the Keychain. No fake payment UI.

## 8. Testing strategy

- Swift Testing for logic: state machine timelines, duplicate suppression,
  confirmation and absence timing, rule evaluation, settings decoding, permission
  mapping, coordinator behaviour with `MockFaceDetector` (disconnect, permission
  loss, stop releases the provider).
- Real camera and Vision are verified on hardware, by hand and with a debug-only
  live preview (opt-in, Stage 6 onboarding camera test).
- Resource use is checked with Instruments (Time Profiler, Energy) during
  extended monitoring in Stage 7.

### Test setup notes

- `PresenceTests` is a logic-test bundle that compiles the app's sources directly
  (everything except `PresenceApp.swift` and the asset catalog). It doesn't inject
  into the sandboxed app, which hung under `xcodebuild` on this machine.
- Debug builds accept `-PresenceDetectorSelfTest YES`. The app then runs the real
  camera and Vision pipeline for 15 s, writes face counts to
  `~/Library/Containers/com.yourcompany.presence/Data/tmp/presence-selftest.log`, and
  quits.

## 9. Polish notes (Stage 7)

- **Camera frame rate.** The detector caps the camera at the slowest rate its active
  format supports (the built-in FaceTime HD camera's floor is 15 fps), applied after the
  session starts because starting re-applies the preset's rate. Analysis is throttled
  separately (3/s by default), so the remaining frames are dropped in the delegate
  before any Vision work.
- **Measured cost** (MacBook built-in camera, `-O` build, 3 analyses/s): about 8–11% of
  one core while monitoring; 0% CPU and ~71 MB resident when idle (Release build).
  Energy impact over long sessions has not been measured.
- **Dock and menu bar.** `showInDock = false` makes Presence a menu bar–only app
  (`.accessory` activation policy). `PresenceSettings.usesDockIcon` keeps the Dock icon
  whenever the menu bar icon is hidden, so the app is never unreachable.
- **Shortcuts.** ⌘1–⌘5 select sidebar sections (View menu); ⇧⌘M toggles monitoring and
  ⇧⌘P toggles privacy mode (Controls menu).
- **Accessibility.** Reduce Motion removes the status pulse and onboarding slide; another
  person appearing is announced to VoiceOver; settings rows put the switch on the
  trailing edge with the label kept for VoiceOver.
- **Visual review.** Debug builds launched with `-PresenceSnapshots YES` render screens in
  light and dark to `~/Library/Containers/com.yourcompany.presence/Data/tmp/snapshots/`.
  Grouped `Form`s and split-view panes don't capture offscreen (they render blank),
  so those screens still need checking in the running app.
