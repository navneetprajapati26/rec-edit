# Plan: use a phone as the camera

Status: phases 1, 2 and 3 are built on the branch `feat/phone-camera`, not merged. What was and
was not checked is at the end of [HISTORY.md](HISTORY.md). Next is phase 4. Do one phase at a
time; each ends working and tested.

## Goal

A user with RECedit on an Android phone and on a laptop can:

1. Choose **Use phone as camera** on the laptop and see a QR code.
2. Tap **Use as webcam** on the phone and scan it once.
3. See the phone picture in the studio and record it as the camera.

It works on the same Wi-Fi, and when the phone is the laptop's hotspot. It needs no
cloud server, no account and no cable.

**Not included:** an iPhone app (the Mac app already lists Continuity Camera), phone
sound (the laptop microphone stays the source), and a virtual webcam for other apps.

## What the connection test showed

Tested on 30 December 2026 with a throwaway app that sent fake video: 8 Mbps, 30 fps,
a large frame every 2 seconds. No camera or video encoder was involved, so real delay
will be higher. Runs lasted 2–10 seconds. Delay is one way, from phone to laptop.

| Case | Typical delay | Worst delay |
| --- | --- | --- |
| Tablet to Mac, USB (`adb reverse`) | 4 ms | 14 ms |
| Tablet to Mac, same Wi-Fi | 15–20 ms | 2.3 s in the worst run |
| Chrome to tablet, same Wi-Fi | 15–31 ms, 80 ms in one run | 0.7 s |
| Phone is the hotspot, phone to Mac | 6 ms | 63 ms |
| Phone is the hotspot, Chrome to phone | 8 ms | 98 ms |

Devices: Galaxy Tab A9 (Android 14), Motorola Edge 60 Pro (Android 17), Chrome 159 on
a Mac. "Same Wi-Fi" was a crowded 2.4 GHz hotspot from the Motorola.

What this means for the design:

- **Both directions work.** The phone can connect to the Mac, and Chrome can connect to
  the phone from an HTTPS page.
- **Chrome finds the phone by a `.local` name**, so one scan is enough. The user allows
  local network access once. A blocked site fails at once with
  `ERR_BLOCKED_BY_LOCAL_NETWORK_ACCESS_CHECKS`.
- **The name reply must say that no IPv6 address exists** (an NSEC record). Without it
  the lookup took 5 seconds; with it, about 10 ms.
- **The phone must speak first.** The Mac could not reach an idle tablet until the
  tablet sent something. The phone needs a multicast lock and must repeat its name.
- **Android 17 blocks the link without `ACCESS_LOCAL_NETWORK`** once an app targets API
  37, hotspot included. Both directions time out with no clear error. RECedit targets
  36 through Flutter today, so this arrives with a Flutter upgrade. Until then the manifest
  must **not** declare it: declaring it at 36 also blocks the link (found in phase 1).
- **Wi-Fi stalls are normal.** Quality must adapt, and a stall must not end a recording.

Not tested: a home router, guest or office Wi-Fi (these often block devices from
reaching each other), a VPN, Windows, Linux, Safari, Firefox and Edge.

## Design

### Who connects

A web page cannot accept connections, so the direction differs. The messages are the same.

| | Mac app | Web app |
| --- | --- | --- |
| Listens | Mac, `NWListener`, random port | Phone, port taken from the QR code |
| Connects | Phone, trying each address in turn | Browser, `ws://recedit-<random>.local:<port>` |
| Carrier | TCP, each message with a length prefix | WebSocket, one message per frame |
| Permission | None on the Mac. Do not use Bonjour, which needs one | Chrome's local network prompt |
| If it fails | Say both devices need the same network | The phone says the same, and to allow local network access |

The Mac sandbox already has `network.server`. It needs no new entitlement, as long as the
listener uses IPv4 only. With IPv6 on, macOS silently drops connections from other devices
unless the app also has `network.client` (found in phase 1 on macOS 26.4).

### QR code

`recedit://camera?v=1&…` with a 32-byte random key, a session id, and either the Mac's
addresses and port (`h`, `p`) or the browser's chosen name and port (`n`, `p`). It works once
and expires after two minutes.

### Security

- Every message is encrypted with AES-256-GCM. Each direction has its own key, derived
  from the QR key and a random value from each side, and a counter as the nonce.
- A peer that cannot decrypt the first message is dropped. There is no plain mode.
- The port is open only while the QR code is shown, and accepts one phone. After a dropped
  link it opens again for up to two minutes, for the same phone only: a returning phone uses
  a second key that both sides derive while pairing, so a picture of the QR code is useless.
- For a browser the phone opens the port, under the same limits: after scanning, for one
  browser, for two minutes, and only to private addresses.
- The phone shows clearly when it is sending, and has a stop button.
- This is separate from MCP, which stays on loopback only.

### Messages

`hello` (version, device name), `config` (codec data, size, rotation), `video` (number,
capture time, key frame flag, H.264 data), `ping`/`pong` (clock), `control` (1: full picture,
2: other camera) and `bye`.

An unknown version shows "Update RECedit on your phone" or "…on your laptop".

### Time

Phone and laptop clocks differ. Send a ping several times a second, keep the clock
difference from the fastest replies, and convert each capture time to laptop time. This
keeps the voice and the lips together however long a frame takes to arrive.

### Weak Wi-Fi

Start at 720p, 30 fps, 4 Mbps. When frames wait more than 250 ms to be sent, drop to the
next key frame and lower the bitrate (4, 2, then 1 Mbps). Raise it again slowly.

## What must change in the current code

| Today | Problem | Where |
| --- | --- | --- |
| A camera must be an `AVCaptureDevice`, opened in one session with the microphone | A phone is not a device | `CameraCaptureManager.start` |
| No camera frame for 3 seconds throws "Waiting for media timed out" | A Wi-Fi drop would end the recording | `FrameSynchronizer.tick` |
| Output runs 2 frames (67 ms) behind and keeps 4 camera frames | Late phone frames miss their slot, so the picture lags the voice | `FrameSynchronizer` |
| The camera size is fixed when the preview is ready | Size must not change in a recording; change bitrate only | `FrameSynchronizer.record` |
| Preview sizes are limited to 1280 × 960 | No 1080p | `CameraCaptureService.chooseBestSize` |
| The encoder writes only to a file | It must also send its output | `CameraCaptureService.startRecording` |
| The camera always comes from `getUserMedia` | The stream must be able to come from the phone | `startPreview`, `web/recedit_media.js` |

## Phases

### Phase 1: phone picture in the Mac preview (built)

- Define the messages in one place, with shared test cases in
  `test/fixtures/phone_link_*.json` for Kotlin and Swift (JavaScript joins in phase 3).
- Android: a **Use as webcam** screen with QR scanning, live encoding, the link and a
  stop button. Keep running with the screen off, using the existing camera service type.
- Mac: `Media/Capture/PhoneLink.swift` (listener, encryption, clock) and
  `PhoneCameraSource.swift` (VideoToolbox decoding into `FrameSynchronizer.video`).
  `RecordingManager` pairs it with the existing `MicrophoneCaptureManager`; the preview
  waits for sound.
- Pigeon: start and cancel pairing, and link state. The phone appears in the camera list
  with a `phone:` id while connected.
- Setup screen: **Use phone as camera**, the QR code, and plain error messages.
- Ask for `ACCESS_LOCAL_NETWORK` when the Android version and target need it.

**Done when** the Motorola as hotspot, and the tablet on Wi-Fi, show a steady picture in
the Mac preview within 5 seconds of scanning. A second phone, an old QR code and a wrong
key are all refused.

### Phase 2: record it on the Mac (built)

- For phone cameras, write the camera track half a second behind the screen and sound, each
  frame at its capture time. The first idea, delaying everything, would keep about 350 MB of
  4K screen frames and stop ScreenCaptureKit. Local cameras keep today's timing.
- On a drop, hold the last picture, show "Phone disconnected" and keep recording. The
  phone reconnects with the same session, without a new scan.
- Lower and raise the bitrate as described above.

**Done when** a 10-minute recording keeps lips and voice within 80 ms at the start and
the end (check with a clap), and turning Wi-Fi off for 10 seconds leaves a complete,
editable project with the original screen and voice untouched.

### Phase 3: Chrome (built)

- Phone: the WebSocket listener and the name replies on the Wi-Fi and hotspot networks.
- Browser: connect, decrypt and decode in a worker with WebCodecs, then supply the result
  as the `camera` stream so the recorder, preview and export stay unchanged.
- Explain Chrome's prompt before it appears, and what to do after "Block".
- Hide the feature, with a reason, where the browser cannot do it.

**Done when** the live HTTPS site records phone, screen and microphone on Wi-Fi and
hotspot, and in a hidden tab. Check Edge, Windows and a home router here.

**Risk:** Chrome 159 allows this but logs that insecure WebSockets from HTTPS pages are
deprecated. If that is removed, the fallback is WebRTC, which adds a large library to the
phone and needs extra work to pair without a server. Check Chrome's plans before starting.

### Phase 4: full quality from the phone

- The phone also records a 1080p file of its own during the take.
- After stop, it copies the file to the laptop in the background, can resume, and checks
  it with SHA-256. The laptop then swaps it in for the streamed camera, using the same
  clock.
- Keep the streamed version until the copy is verified. Delete the phone's file only
  after that.

**Done when** a take recorded through a Wi-Fi drop ends with a complete 1080p camera, and
a failed copy still leaves a usable project.

### Later, only if wanted

Zoom and torch from the laptop; battery and heat
warnings; USB tethering for a steadier link (likely needs no new code, not tested);
phone sound.

## Decisions made for phase 1 (30 December 2026)

1. **Opening a local network port** while pairing or connected: approved. The rule is in
   `AGENTS.md`.
2. **QR code libraries:** approved. `qr` (Dart only) draws the code and ZXing core reads it
   on the phone. Both work offline and neither handles recording.

## Checks for every phase

- Kotlin, Swift and JavaScript pass the same message, encryption and clock cases.
- A fake phone in the tests sends late, missing, repeated and damaged messages.
- Existing local camera recording still works on Mac, web and Android.
- By hand on real devices: Wi-Fi, phone hotspot, permission refused, app in background,
  incoming call, low battery.

## Sources

- [Apple TN3179: local network privacy](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)
- [Chrome: Local Network Access](https://developer.chrome.com/docs/modern-web-guidance/guides/security/local-network-access)
- [Android: local network permission](https://developer.android.com/privacy-and-security/local-network-permission)
- [Apple: Continuity Camera](https://support.apple.com/102546)
