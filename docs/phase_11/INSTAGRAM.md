# Phase 11, part 3 · Publishing Reels to Instagram

[Part 2](README.md) sends a finished video to YouTube. Part 3 sends it to the user's own Instagram as a Reel,
from the Mac app and without any server of RECedit. Setup for users: [INSTAGRAM_SETUP.md](../INSTAGRAM_SETUP.md).

## 1. Functionality delivered

- Connect once in Settings → Instagram, with the user's own Meta app, a Facebook Page and a professional account.
- Publish the open project as a Reel, with a caption and a frame of the video as cover. It is public at once, and
  the dialog says so.
- The project keeps the link of its Reel. A project that is already on YouTube or Instagram hides its upload
  button; "Upload again…" and "Publish again…" are in the card's menu.
- A guide in the app, with the problems met in a real setup.
- YouTube and Instagram logos in the app.
- `tool/update_mac_app.sh` updates the local app after a checked backup. All commands: [COMMANDS.md](../COMMANDS.md).

## 2–3. Files and their responsibility

| File | Responsibility |
| --- | --- |
| `pigeons/recorder.dart`, `pigeons/models/publishing/instagram.dart` | The `InstagramApi` calls and their data types |
| `macos/Runner/Media/Publishing/InstagramSignIn.swift` | Meta app, requests to Meta and its errors in plain words, sign-in, Keychain |
| `…/InstagramPublisher.swift` | Container, upload, waiting, publishing |
| `…/InstagramBridge.swift` | Joins them: render, publish, save the link, progress, cancel |
| `macos/Runner/Media/Editing/MovieExport.swift` | Writes the movie's index first, as Instagram needs |
| `macos/Runner/Media/Editing/ProjectStorageService.swift` | `instagram.json` in each project folder |
| `lib/features/instagram/domain/instagram_rules.dart` | Limits and checks for caption, length and size |
| `lib/features/instagram/presentation/` | Connection and progress state, dialog, card, settings and guide |
| `lib/core/widgets/brand_logo.dart`, `setup_guide.dart` | The logos; the guide layout shared with YouTube |
| `macos/RunnerTests/InstagramTests.swift`, `test/instagram_test.dart` | Checks against a fake Meta |

## 4. Execution flow from Flutter to Swift

1. The dialog checks the caption and the video with `instagram_rules.dart`, and the controller calls Pigeon.
2. `InstagramBridge` exports the project to a temporary MP4 that fits Instagram's limits.
3. `InstagramPublisher` asks for a container, which is an empty place for one Reel, and sends the file to it.
4. It asks every 20 seconds whether Instagram has finished preparing the video.
5. It publishes the container, reads the link and the project saves it.
6. Meanwhile Flutter asks for the stage and fraction. The temporary movie is deleted at the end.

## 5. Important native APIs

- `NWListener`: the one-time listener from part 2, now also for Facebook's answer.
- `SecItem…`: the Keychain keeps the Meta app's secret and the Page's token.
- `URLSession` with `URLSessionTaskDelegate`: sends the file and reports the bytes sent.
- `AVAssetWriter.shouldOptimizeForNetworkUse`: puts the movie's index before its pictures and sound.

## 6. Important Swift syntax

- `enum MetaGraph` without cases: a name for functions that belong together, which nobody can create.
- `actor InstagramConnection`: only one caller at a time can touch the tokens.
- `struct InstagramPublisher: Sendable`: has only safe values, so it may move between threads.
- `[weak self]` in the closure that chooses an account: a closed window is not kept alive by a sign-in.

## 7. Memory ownership and threading

- `InstagramBridge` only coordinates; rendering and network wait with `await`, so the window stays responsive.
- It holds `ProjectBridge` as `unowned`, because the window owns both.
- The stage and fraction are written by a network thread and read by the main thread, so they sit in an
  `OSAllocatedUnfairLock`.
- Cancel works until the publishing request is sent. After that the Reel may already be public.
- The secret is typed in a Mac window. It and the tokens never reach Flutter, logs or MCP.

## 8. Manual testing on the Mac

1. Settings → Instagram: follow the guide and connect.
2. Publish a 5 to 10 second vertical project with a caption and a chosen cover.
3. Open the Reel from the card. Look at it with an account that has no role in the Meta app.
4. Cancel once while rendering, once while uploading and once while Instagram prepares the video.
5. Open a project that was uploaded, and one that was not, and compare the buttons.
6. Disconnect and connect again.

## 9. Expected output

- The Reel is on the profile with its caption and cover, and the card "Already on Instagram" opens it.
- A cancelled Reel never appears, and no temporary movie is left.

The user connected a real account and published one Reel on 2 January 2027. Who sees a Reel while the Meta app is
in Development mode, cancelling with the real Instagram and disconnecting were not checked.

## 10. Common failure scenarios

| What happens | Why, and what to do |
| --- | --- |
| "Facebook showed RECedit no Page" | No Page was ticked, or Facebook repeated an old choice. Connect again with Edit settings |
| "The Page was found, but not its Instagram account" | They are not connected, or the account was not ticked |
| "Facebook had already used this sign-in" | A code works once. Connect again |
| The Reel is refused while Instagram prepares it | The dialog shows the reason. Mostly length, size or format |
| The connection breaks after "Publish" | RECedit asks for the container's state first, so that the Reel is not published twice |

## 11. Questions to answer before continuing

1. Why does Instagram need a Facebook Page here, when another login works without one?
2. Why is a container made before the video is published?
3. Why must a broken upload start again, while YouTube continues?
4. Why does the code ask for the container's state after a lost answer to "publish"?
5. Why is the Meta secret typed in a Mac window and not in a Flutter text field?
