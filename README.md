<p align="center">
  <img src="docs/images/icon.png" width="96" alt="Presence app icon">
</p>

<h1 align="center">Presence</h1>

<p align="center"><b>Your space. Your privacy.</b><br>
A Mac app that hides your screen when you step away, and when someone else sits down.</p>

<p align="center">
  <a href="https://github.com/Aynx01/precens/releases/latest"><b>Download the beta</b></a>
</p>

![The Presence dashboard while you're at your Mac](docs/images/dashboard-dark.png)

## Why

You get up for a coffee, a call or a colleague, and your screen stays open: messages,
email, code, whatever you were working on. Presence uses your Mac's camera to notice
that you've gone and covers the screen straight away. Only Touch ID or your Mac
password uncovers it.

## What it does

- **Hides your screen when you leave.** When the camera no longer sees you, a cover
  goes over every display. It comes off with Touch ID or your Mac password, so whoever
  is at your desk can't just dismiss it.
- **Recognises you.** Scan your face once (during setup, or later in Detection).
  After that, if someone else is at your Mac without you, on their own or in a group,
  Presence treats it as you being away and hides the screen.
- **Notices extra people.** Get a notification, or hide the screen, when someone else
  appears next to you.
- **Privacy rules.** Choose what happens when you leave, when you come back and when
  more people are in view: notify, hide the screen, or start the screen saver.
- **Works during calls.** Zoom, Teams and FaceTime can use the camera at the same time,
  and Presence leaves the call's video quality alone.
- **Lives in the menu bar.** Turn protection on or off from the menu bar, the
  dashboard or the toolbar.

<p align="center">
  <img src="docs/images/face-setup.png" width="640" alt="Setting up face recognition during onboarding">
</p>

## Privacy

Presence was built so that a camera app can be trusted:

- **The camera is on only while protection is on.** macOS shows its green camera
  light whenever it is.
- **Nothing is recorded.** A few low-resolution frames per second are analysed in
  memory and thrown away. No video or photos are saved or uploaded.
- **Your face is a set of numbers, not a photo.** The face scan is stored in the
  app's private storage on your Mac, readable only by your user account and left out of
  Time Machine backups. Delete it at any time in Detection.
- **Everything runs on your Mac.** No account, no server, no analytics. The app is
  sandboxed and allowed to use the camera only.
- **History is just events,** such as "User left" at 14:02, and is deleted after the
  period you choose.

## Install

1. Download `Presence-<version>-beta.dmg` from the
   [latest release](https://github.com/Aynx01/precens/releases/latest).
2. Open it and drag **Presence** to **Applications**.
3. The beta isn't notarised by Apple yet, so the first time, **right-click Presence and
   choose Open**, then confirm.
4. Follow the setup: allow camera access, scan your face (optional) and pick your
   rules.

Needs **macOS 14 Sonoma or later** and a built-in or external camera.

Beta builds stop working on a set date (shown in the app), so testers always move to
the latest version.

## Good to know

Presence is a privacy aid, not a security guarantee:

- **It can't tell where someone is looking.** It sees faces, not eyes on your screen.
- **The cover is a window over your screen.** It doesn't stop screenshots, screen
  recording or someone using the keyboard behind it. To lock your Mac, use the macOS
  lock screen.
- **Screen sharing:** if you share your whole screen, your audience sees the cover
  while you're away. If you share one window, they keep seeing that window.
- **Recognition can be wrong.** Poor light, strong backlight or turning far away can
  stop it recognising you. Someone who looks very like you could be accepted.
- **The first time you use it,** check that it suits your desk and lighting. Timing and
  sensitivity are in Detection.

## Build from source

You need Xcode 27 or later. There are no third-party dependencies.

```bash
git clone https://github.com/Aynx01/precens.git
cd precens
open Presence.xcodeproj
```

Choose the **Presence** scheme and press Run. To run the tests:

```bash
xcodebuild test -scheme Presence
```

To package a DMG (ad-hoc signed and not notarised unless you set `SIGN_IDENTITY` to
your Developer ID; see the script for options):

```bash
./scripts/make-dmg.sh
```

## How it's built

Swift 6, SwiftUI with AppKit where needed, AVFoundation for the camera, Vision for
finding faces, Core ML for recognition, SwiftData for history and Swift Testing for
tests.

```
Presence/
  App/            App entry point and AppModel, which connects everything
  Core/
    Camera/       Camera capture, face scan session
    Detection/    The state machine that decides "present", "away", "more people"
    Recognition/  Face alignment, embeddings and matching for the owner's face
    Privacy/      Rules, the screen cover and unlocking
    Settings/     Settings and their storage
    Storage/      Event history
  Features/       SwiftUI screens: dashboard, detection, rules, onboarding, menu bar
  DesignSystem/   Colours, type and shared components
  Resources/      Assets and the face model
PresenceTests/    Unit tests
docs/             Architecture notes and images
```

The detection logic is a pure state machine fed with face counts and timestamps, so
tests replay exact timelines without a camera. See
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for details.

## Face model

Recognition uses **SFace** from the [OpenCV Zoo](https://github.com/opencv/opencv_zoo),
converted to Core ML. It is licensed under Apache 2.0; see
[Presence/Resources/FaceModel](Presence/Resources/FaceModel) for the licence and
where it came from.

## Feedback

Presence is in beta. Found a bug or have an idea?
[Open an issue](https://github.com/Aynx01/precens/issues).

No open-source licence has been chosen yet, so the code may not be reused without
permission.
