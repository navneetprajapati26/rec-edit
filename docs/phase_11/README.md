# Phase 11, part 2 · Publishing to YouTube

Part 1 gave every project a title, description, tags and its own thumbnail (see "Phase 11" in
[HISTORY.md](../HISTORY.md)). Part 2 sends them, with the finished video, to the user's own YouTube channel.
It works on the Mac only, without any server of RECedit. Setup for users: [YOUTUBE_SETUP.md](../YOUTUBE_SETUP.md).

## 1. Functionality delivered

- Connect once in Settings → YouTube, with a client file from the user's own Google Cloud project.
- Upload the open project with title, description, tags and thumbnail: private, unlisted, public or scheduled.
- The project remembers its video: link, visibility and time. A scheduled video can be moved to a new time, and
  the upload button is hidden while it waits.
- "Use this thumbnail on YouTube" for a video that is already there.
- Home → YouTube, only while connected: channel, numbers, scheduled videos, the 50 newest uploads, and "Edit
  project" for videos made here.
- MCP: `set_thumbnail_from_asset` makes an image asset the thumbnail without sending its data. AI clients are
  asked for PNG. They cannot upload to YouTube.

## 2–3. Files and their responsibility

| File | Responsibility |
| --- | --- |
| `pigeons/recorder.dart`, `pigeons/models/publishing/youtube.dart` | The `YouTubeApi` calls and their data types |
| `macos/Runner/Media/Publishing/GoogleSignIn.swift` | Sign-in in the browser, the local receiver, Keychain, access tokens |
| `…/YouTubeUploader.swift` | Resumable upload, thumbnail, YouTube's errors in plain words |
| `…/YouTubeChannelClient.swift` | Reads the channel, changes a publishing time |
| `…/YouTubeBridge.swift` | Joins them: render, upload, save the link, progress, cancel |
| `macos/Runner/Media/Editing/ProjectStorageService.swift` | `youtube.json` in each project folder; an asset as thumbnail |
| `macos/Runner/*.entitlements` | Lets the sandboxed app open connections, needed to reach Google |
| `lib/features/youtube/domain/youtube_rules.dart` | Limits and checks for title, description, tags, links and times |
| `lib/features/youtube/presentation/` | Connection and progress state, upload dialog, card, page, settings and guide |
| `lib/features/mcp/` | The thumbnail tool, its permission and its description |
| `web/recedit_media.js`, `android/…/ProjectBridge.kt` | The thumbnail tool in the browser; Android answers "not supported" |
| `macos/RunnerTests/YouTubeTests.swift`, `test/youtube_test.dart` | Checks against a fake Google |

## 4. Execution flow from Flutter to Swift

1. The dialog checks the fields with `youtube_rules.dart` and the controller calls `uploadToYouTube`.
2. Pigeon passes the call to `YouTubeBridge`. It asks for an access token first, so that an ended connection is
   found before the long part, and reads the thumbnail.
3. `ProjectBridge.render` exports the project to a temporary MP4, as a normal export does.
4. `YouTubeUploader` opens an upload session, then sends the file in parts. After a break it asks YouTube how
   much arrived and continues there.
5. The link is saved in the project, then the thumbnail is sent. A failed thumbnail is reported, but the upload
   stays a success.
6. Meanwhile Flutter asks `youTubeProgress` for the stage and fraction. The temporary movie is deleted at the end.

## 5. Important native APIs

- `NWListener` (Network): a one-time listener on 127.0.0.1 that receives Google's answer.
- `SecItemAdd`, `SecItemCopyMatching`, `SecItemUpdate`, `SecItemDelete`: the Keychain.
- `SHA256` (CryptoKit) and random bytes: PKCE, which makes a stolen sign-in code useless.
- `URLSession.upload(for:from:delegate:)` with `URLSessionTaskDelegate`: sends a part and reports the bytes sent.
- `CGImageDestination` (ImageIO): turns a WebP thumbnail into PNG.
- `NSOpenPanel` and `NSWorkspace.open`: the client file and the system browser.

## 6. Important Swift syntax

- `actor GoogleConnection`: only one caller at a time can touch the tokens.
- `protocol SecretStore`: the app uses the Keychain, the tests use memory.
- `@Sendable` closures: may run on another thread, so they may capture only safe values.
- `catch let error where Self.isTemporary(error)`: catches only the errors worth repeating.
- `defer`: removes the temporary movie however the function ends.
- `switch` used as a value, as in `YouTubeUploader.status`.

## 7. Memory ownership and threading

- `YouTubeBridge` is on the main actor and only coordinates. Rendering, network and image conversion wait with
  `await` or run in a detached task, so the window stays responsive.
- The movie is never loaded whole: a `FileHandle` reads one part at a time.
- `YouTubeBridge` holds `ProjectBridge` as `unowned`, because the window owns both.
- The upload fraction is written from a network thread and read on the main thread, so it sits in an
  `OSAllocatedUnfairLock`.
- Cancel cancels the `Task`. When the app closes, `stop()` waits until the temporary movie is gone.
- Keys and tokens stay in Swift and the Keychain. Flutter only learns "connected", "can read" and "can edit".

## 8. Manual testing on the Mac

1. Settings → YouTube: add the client file, connect, tick every box.
2. Open a short project with a title, tags and its own thumbnail. Upload it as private.
3. Upload another one as scheduled, at least an hour ahead. Press "Change time".
4. Home → YouTube: find both videos and press "Edit project".
5. Change the thumbnail and press "Use this thumbnail on YouTube".
6. Turn Wi-Fi off and on during an upload. Cancel once while rendering and once while uploading.
7. With an AI app: import a PNG, then ask for it as the thumbnail.

## 9. Expected output

- YouTube Studio shows the title, description, tags, thumbnail and the chosen visibility or time.
- The Project tab shows "Already on YouTube", or "Scheduled on YouTube" with the time and no upload button.
- The upload continues after the Wi-Fi returns. Cancelling leaves no temporary movie.
- The thumbnail from the asset is the same file as the PNG, byte for byte.

The user tried the feature with the real YouTube on 2 January 2027, thumbnails included. Breaks in the network, cancelling
and very long videos are only checked by automated tests.

## 10. Common failure scenarios

| What happens | Why, and what to do |
| --- | --- |
| "Connect again" in Settings | The connection is older than a feature, or a box was left empty. Connect again and tick every box |
| The connection ends after seven days | Only for a Google project in Testing, not in Personal mode. See the setup guide |
| macOS asks for the Keychain password | The app was updated and is not signed by a paid developer account. Choose Always Allow |
| The video arrives without a thumbnail | The channel is not verified by phone, or the picture was refused. The dialog gives the reason |
| The upload stops with a quota message | Google's daily limit for this project is used up. Try the next day |
| The thumbnail tool refuses an asset | It is not an image, or it is over 10 MB |

## 11. Questions to answer before continuing

1. Why does every user bring their own Google client, instead of one inside this public repository?
2. What does PKCE protect, and why does the listener use only 127.0.0.1?
3. After the Wi-Fi returns, how does the uploader know where to continue?
4. Why must `reschedule` read the status of a video before it changes the time?
5. Why is a failed thumbnail not reported as a failed upload?
