# Build prompt: feature folders and Riverpod 3

Status: done on 1 January 2027 on the branch `refactor/feature-layers`, not merged. It was started with:
"Do docs/STRUCTURE_AND_RIVERPOD_PROMPT.md. You are the coordinator; create the agents."

## Goal

1. Give every feature in `lib/features/` the same feature-first folders.
2. Replace the five legacy `ChangeNotifierProvider`s with Riverpod 3 `Notifier`s and immutable
   state. Done when nothing in `lib/` or `test/` imports `flutter_riverpod/legacy.dart`.

**The app must behave exactly as before.** No new features, no redesign, no renamed buttons, no
changes to saved data, Pigeon, Swift, Kotlin or JavaScript. Write down bugs you find; do not fix them
here.

## Who does what

The main session is the **coordinator**. It alone creates the agents, moves files, runs the full
checks, commits and updates the docs. Agents do not create more agents.

| Wave | Work | Who | Runs |
| --- | --- | --- | --- |
| 0 | Baseline, then all file moves | Coordinator | alone |
| 1 | `setup`: the example the others copy | Agent A | alone |
| 2 | `phone_camera` | Agent B | with C |
| 2 | `studio` and `developer` (recording) | Agent C | with B |
| 3 | `Workspace` and every file that uses it | Agent D | alone |
| 4 | `mcp` (`Integration`) | Agent E | alone |
| 5 | Review of everything | Reviewer | alone, after A to E |

`editor`, `library` and `silence` have no legacy provider of their own, so they need only the moves of
wave 0 and no agent. `EditorController` stays a `ChangeNotifier`: it belongs to one open screen and is
tuned for speed. Do not put it in a provider.

Rules for agents:

- All agents work in the same checkout. Two agents running together never touch the same file. Each
  brief lists the files that agent owns. An agent that needs another file stops and asks.
- No agent commits, switches branch, moves files, regenerates code, formats files it does not own, or
  starts a build of the whole app.
- Each brief is complete by itself: the goal, this file, the files owned, the traps below that apply,
  the tests to run, and what to report (files changed, decisions, tests run, doubts).
- While B and C run together, each runs only its own tests. The coordinator runs the full checks when
  both are finished, because a half-finished file of one breaks the analysis of the other.

After each wave the coordinator reads the diff itself, runs the checks, and only then starts the next
wave. An agent's report is not proof.

## Before starting

1. Read `AGENTS.md`. Run `git status`. The work of `refactor/pigeon-models` must be committed first, as
   its own commit. If it is not, commit it there. Leave `.claude/` untracked.
2. Create the branch `refactor/feature-layers` from it. Never work on `master` and never push: a push
   to `master` publishes the website.
3. Commit after each wave that passes, with the Git identity already set in this repository.
4. Record the baseline: `fvm flutter analyze --no-pub` and `fvm flutter test --no-pub` (376 passed on
   1 January 2027). Stop if the baseline fails.

## Target folders

```
lib/
  core/
    platform/       unchanged
    theme/          desktop.dart
    widgets/        small shared widgets and dialogs
    workspace/      workspace state and workspaceProvider
  features/<feature>/
    domain/         models and pure rules; no widgets, no providers
    application/    logic used by several screens or features
    data/           servers, clients, storage
    presentation/
      controllers/  Notifiers, their state classes, and controllers
      screens/      whole pages
      widgets/      parts of pages and dialogs
```

Create a folder only when a file goes into it. Dependencies point inwards: `presentation` may use
`application`, `data` and `domain`; `domain` uses only `domain` (also of another feature) and the
generated Pigeon types. Another feature should use a feature's `domain` or `application`. Known
exceptions, to leave as they are: MCP and `editor/application` drive `EditorController`, screens open
other screens, and `core/workspace` uses `editor/domain` for presets.

### Where each file goes

| Now in `features/` | New place |
| --- | --- |
| `developer/developer_controller` | `developer/presentation/controllers/` |
| `developer/developer_panel` | `developer/presentation/widgets/` |
| `editor/edit_model`, `track_model`, `commands`, `speech` | `editor/domain/` |
| `editor/inspection` | `editor/application/` |
| `editor/editor_controller` with its parts `analysis`, `workbench` | `editor/presentation/controllers/` |
| `editor/editor_screen` | `editor/presentation/screens/` |
| `editor/assets_panel`, `color_picker`, `export_dialog`, `layout_controls`, `panels`, `playhead`, `preset_dialog`, `timeline_view`, `track_header` | `editor/presentation/widgets/` |
| `library/library_screen`, `settings` | `library/presentation/screens/` |
| `library/desktop` | `core/theme/` |
| `library/workspace` | Split: `Workspace`, `presetLayout`, `resolutions` and the provider to `core/workspace/workspace.dart`; `Thumbnail`, `message`, `askName`, `tool`, `choices` to `core/widgets/`; `formatShortMs` and `extractCreatedProjectId` next to the code that uses them most |
| `mcp/catalog`, `media_catalog`, `tools` | `mcp/domain/` |
| `mcp/integration` with its parts `control`, `inspect`, `media_tools`, `plans`; `permissions` | `mcp/application/` |
| `mcp/server*`, `bridge_client*`, `open_link*` | `mcp/data/` |
| `mcp/settings`, `permissions_dialog`, `web_connection_guide`, `clip_prompt` | `mcp/presentation/widgets/` |
| `phone_camera/pairing_dialog` | Split: `PhoneCameraController`, `errorText` and the provider to `presentation/controllers/phone_camera_controller.dart`; the rest to `presentation/widgets/` |
| `phone_camera/webcam_screen` | `phone_camera/presentation/screens/` |
| `setup/setup_controller`, `setup_screen` | `setup/presentation/controllers/`, `screens/` |
| `silence/proposal` | `silence/domain/` |
| `silence/panel` | `silence/presentation/widgets/` |
| `studio/recording_controller`, `session_state` | `studio/presentation/controllers/` |
| `studio/studio_screen` | `studio/presentation/screens/` |

If a file does not fit its row, choose the better place and say so in the report.

## Wave 0: moves

- Use `git mv`, so history follows. Move and fix imports with one script, not by hand.
- Keep files that belong together in one folder: a library and its `part` files, and the sets of
  conditional imports (`server`, `server_io`, `server_web` and the like).
- Only the two splits in the table change what is inside a file. Do not clean up anything else, and do
  not split the big editor files.
- Update the imports in `test/` (the test folder stays flat) and in `tool/document_mcp.dart`.
- Check, then commit: analyze, all Flutter tests, and `fvm flutter build web --no-pub`. The web build
  is needed because the tests never compile the web halves of the conditional imports.
- `fvm dart run tool/document_mcp.dart` must leave `MCP_TOOLS.md` unchanged.

## How to use Riverpod here

Plain `flutter_riverpod` 3.5, already installed. No new packages: no `riverpod_generator`,
`build_runner`, `freezed` or hooks. Riverpod's own advice is to use code generation only in a project
that already has it.

```dart
final setupProvider = NotifierProvider.autoDispose<SetupNotifier, SetupState>(
  SetupNotifier.new,
);

class SetupNotifier extends Notifier<SetupState> {
  @override
  SetupState build() {
    ref.onDispose(...);               // stop listening to native code here
    return SetupState(...);           // the starting state
  }

  void setScriptText(String text) => state = state.copyWith(scriptText: text);
}
```

1. **State is immutable.** Final fields, a `const` constructor where possible and `copyWith`. Never
   change a list, map or set inside `state`; assign a copy. `copyWith` must be able to set a nullable
   field back to null.
2. **Start in `build()`, clean up in `ref.onDispose`.** Widgets never call an `init()`. Do not change
   `state` before `build()` has returned; schedule the first load instead.
3. **After every `await`, check `ref.mounted`** before touching `state` or `ref`. This replaces the
   `_disposed` and `_closed` flags.
4. **Watch only what is shown:** `ref.watch(provider.select((s) => s.level))`. Use `ref.read` in
   callbacks. Call actions with `ref.read(provider.notifier)`.
5. **Keep lifetimes.** `setupProvider` and `developerControllerProvider` are `autoDispose` today; the
   others live as long as the app. Keep it so.
6. **Turn automatic retry off** with `ProviderScope(retry: (_, _) => null)` in `main.dart`. Riverpod 3
   otherwise retries failed providers up to ten times, and a refused permission must show at once.
7. Text fields, focus, hover and animation stay in the widget.
8. Look up an API you are not sure of in the Riverpod documentation. Do not guess.

## Traps, by wave

**1. Setup (Agent A).** Owns `setup/`, its use in `studio_screen.dart` and the library `settings.dart`,
and its tests.

- The starting selection comes from the saved camera and microphone in the preferences.
- `studio_screen.dart` calls `setCaptureMode(initialMode, notify: false)` in `initState`, to set the mode
  without rebuilding. Riverpod does not allow changing a provider while widgets build. Keep the result,
  the right mode in the first frame, in another way. The test "setCaptureMode(notify: false) suppresses
  listener call" describes the old way: it is the one test that may be replaced, by one that checks the
  result.
- When a refresh fails, the device lists become empty. That is a known bug in `to-do.md`. Keep it.

**2. Phone camera (Agent B).** Owns `phone_camera/`, its use in `setup_screen.dart`, and its tests.

- Tests make the controller without connecting it to native events (`listen: false`). Keep a way to do
  that, for example by overriding a provider for the API.
- Closing the dialog without a scan must still close the network port (`cancelPairing`).
- `setup_screen.dart` refreshes the devices when a connected phone leaves. Keep that.

**2. Recording (Agent C).** Owns `studio/`, `developer/` and their tests.

- Today `DeveloperController` extends `RecordingController`. Split them: one notifier for recording,
  used by the studio, and one for the developer panel.
- Only one object can receive `RecorderFlutterApi`, so the recording notifier owns `setUp` and passes
  `onTimerTick` and `onNativeError` on to the developer notifier. On web it uses
  `attachWebRecorderListener`. Both are disconnected on dispose.
- The microphone level and the time change many times a second, and `studio_screen.dart` watches the
  whole controller, so the whole screen rebuilds. Watch them only in the small widgets that show them.
- Keep the order of events: a state message that arrives during a command must not be overwritten by
  the command's older copy of the state. Read `state` again after each `await`.

**3. Workspace (Agent D).** Owns `core/workspace/`, every file that uses `workspaceProvider` or takes a
`Workspace`, `main.dart`, and the tests that create one.

- Use a plain `Notifier` with a state class that has `prefs`, `storage`, `projects`, `loading` and
  `error`, **not** `AsyncNotifier`. `reload()` can load the preferences and then fail on the projects:
  the preferences must stay, because MCP permissions are restored from them. A failed save must show an
  error without losing the data.
- `setting()` changes the screen first and saves after. Two quick changes must both be saved.
- `Integration` listens to `Workspace`. Connect it to the new notifier here with the smallest possible
  change; wave 4 finishes it.
- Changing the theme must still rebuild only what watches `appearance`.

**4. MCP (Agent E).** Owns `mcp/`, its use in the editor, library and studio screens, and its tests.
This wave is about security. Small steps.

- Separate the two jobs of `Integration`: the permission and server state shown on screen, as a notifier
  with immutable state, and the service that runs the tools, as a plain class in `application/`.
  Permissions must have one source of truth, never two copies.
- Keep all of this:
  - MCP is off by default and listens on loopback only.
  - A damaged saved value never widens access, and a choice made before the preferences load is kept.
  - `epoch` increases in the same places as today, and calls in progress are then rejected. A call
    checks the permissions as they are now, not an older copy.
  - One request runs at a time, others wait in order with the same limits, and questions to the user
    work as before, also while the window is hidden.
  - `McpLifecycle.setUp` is connected and disconnected as today, not on web.
- Do not change tool names, arguments, results or texts. `MCP_TOOLS.md` must stay unchanged.

## Tests

- Change only how a test creates and reads the provider. **Never change what a test expects, delete a
  test or skip one**, except the one named in wave 1. If an expectation fails, the code is wrong; if it
  truly must change, stop and ask the user.
- Use `ProviderContainer.test` and overrides instead of creating notifiers by hand.
- Add a test for each trap above that has none. For example: a failed project list keeps the
  preferences, and a microphone level change does not rebuild the studio screen.

After every wave: analyze and all Flutter tests. At the end, side by side where possible:

- analyze, all Flutter tests, and the bridge test
- `fvm flutter build web --no-pub` and `fvm flutter build macos --debug --no-pub`
- `fvm dart run tool/document_mcp.dart`, with no change in `MCP_TOOLS.md`
- `rg 'riverpod/legacy|ChangeNotifierProvider' lib test` finds nothing

The web engine, Android and Mac unit tests are not affected, because no JavaScript, Kotlin or Swift
changes. Confirm that with `git diff --stat`.

## Wave 5: review

Create one reviewer agent that did not write any of the code. It reads the whole diff from the start of
the branch and changes nothing. It reports each finding with file, line, a way it can fail, and how
serious it is. It checks:

1. Behaviour: anything that differs from before, mostly the traps above.
2. Security: every MCP point in wave 4, one by one.
3. Riverpod: state changed in place, missing `ref.mounted`, whole state watched where a part is enough,
   missing clean-up, changed lifetimes.
4. Structure: files in the wrong layer, new dependencies that point outwards, leftovers of the old code.
5. Tests: weakened, removed or skipped expectations.

The coordinator checks each finding in the code, sends real ones back to the agent that wrote that part,
and has the reviewer look at the fixes. Repeat until no serious finding is left.

## Finish

- Update the code map and rules in `AGENTS.md`, and `DEVELOPMENT.md`. Remove both items from
  `IMPORTANT_TODO.md`, and add what was done and checked to the end of `docs/HISTORY.md`.
- Tell the user, in simple words: what changed, which checks ran and their results, what the review
  found, and what to try by hand. To try by hand on the Mac: record screen and camera, watch the
  microphone meter, pair a phone, change the theme, edit and export, and answer an MCP question.
- Do not push, merge or open a pull request until the user asks.
