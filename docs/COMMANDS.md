# Commands

Every command used to build, test, update and release RECedit. Run them from the repository root unless a
line says otherwise. Flutter always runs through `fvm`, so that everybody uses the version in `.fvmrc`.

## Update the app on your Mac, with a backup

Save your work, quit RECedit (Cmd + Q), then:

```sh
zsh tool/update_mac_app.sh
```

The script builds the app, copies your projects and settings, compares every copied file with the original,
and only then puts the new app in place and opens it. It stops without changing the installed app when
RECedit is open, the backup does not match or the signature is not valid. It deletes nothing.

| To do | Command |
| --- | --- |
| Install the build you already have | `zsh tool/update_mac_app.sh --no-build` |
| The app is not in `~/Downloads` | `RECEDIT_APP=/Applications/RECedit.app zsh tool/update_mac_app.sh` |
| Backups in another folder | `RECEDIT_BACKUPS=/Volumes/Disk/RECedit zsh tool/update_mac_app.sh` |
| See the backups and their size | `du -sh ~/RECedit-backups/*` |

- Each backup is a folder in `~/RECedit-backups`, named after its date and time: the old app, `RECedit-data`,
  the settings and `checksums.txt`. Delete old ones yourself in Finder when you no longer need them.
- A recording library in a folder of your own is **not** in the backup. The update does not touch it.
- macOS may ask for the Keychain password after an update. Choose **Always Allow**.

### Go back to a backup

Quit RECedit first. Put the name of your backup in the first line. The newer app and data are moved aside,
not deleted.

```sh
B=~/RECedit-backups/2027-01-02-120000
D=~/Library/Containers/com.recedit.xyz/Data/Library/Application\ Support/RECedit
```

Only the app:

```sh
mv ~/Downloads/RECedit.app $B/RECedit-newer.app && ditto $B/RECedit.app ~/Downloads/RECedit.app
```

The projects too. Everything recorded after the backup is then only in `RECedit-data-newer`:

```sh
mv "$D" $B/RECedit-data-newer && cp -cR $B/RECedit-data "$D"
```

## Run while developing

| To do | Command |
| --- | --- |
| Get the packages | `fvm flutter pub get` |
| Mac app | `fvm flutter run -d macos` |
| Web app | `fvm flutter run -d chrome` |
| Phone or tablet | `fvm flutter devices`, then `fvm flutter run -d <id>` |
| Landing page at localhost:3000 | `cd landing && npm ci && npm run dev` |

## Check

| To do | Command |
| --- | --- |
| Analyze | `fvm flutter analyze --no-pub` |
| All Flutter tests | `fvm flutter test --no-pub` |
| One test file | `fvm flutter test --no-pub test/youtube_test.dart` |
| Web engine | `node --test --test-force-exit test/web/*_test.mjs` |
| Android unit tests | `cd android && ./gradlew :app:testDebugUnitTest` |
| MCP bridge | `fvm dart run tools/recedit_mcp_bridge/test/bridge_test.dart` |

Mac tests, which are slow. Add for example `-only-testing:RunnerTests/InstagramTests` for one class:

```sh
xcodebuild test -workspace macos/Runner.xcworkspace -scheme Runner -configuration Debug -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO
```

## Generate

| After changing | Command |
| --- | --- |
| `pigeons/` | `fvm dart run tool/pigeon.dart` |
| MCP tools or their descriptions | `fvm dart run tool/document_mcp.dart` |
| The logo | `xcrun swift tool/make_icons.swift` |
| The MCP bridge, to make its zip | `bash tool/package_mcp_bridge.sh` |

Do not run `dart format` on the whole `lib` folder: older files have other line breaks, and the change would
be full of noise. Format only the files you wrote.

## Build

| Output | Command | Where it is |
| --- | --- | --- |
| Mac app | `fvm flutter build macos --release` | `build/macos/Build/Products/Release/RECedit.app` |
| Android APK | `fvm flutter build apk --release` | `build/app/outputs/flutter-apk/app-release.apk` |
| Web app | `fvm flutter build web --release` | `build/web` |
| Landing page | `cd landing && npm ci && npm run build` | `landing/out` |

Check the Mac app before you give it to anybody:

```sh
codesign --verify --deep --strict --verbose=2 build/macos/Build/Products/Release/RECedit.app
```

If it says "nested code is modified or invalid", an old part was kept. Move
`build/macos/Build/Products/Release` away and build again.

## Release

**Every push to `master` publishes the landing page and the web app.** So work on a branch, and have the
files ready before the merge. Replace `1.4.0` with the new version.

1. Raise the version in `pubspec.yaml` (also the number after `+`), `lib/core/platform/web_backend.dart`,
   `android/app/src/main/kotlin/com/recedit/xyz/ProjectBridge.kt` and `landing/app/site.mjs`.
2. Run all checks, build the Mac app and the APK, and pack them:

   ```sh
   ditto -c -k --sequesterRsrc --keepParent build/macos/Build/Products/Release/RECedit.app build/RECedit-1.4.0-macos.zip
   ```

   ```sh
   cp build/app/outputs/flutter-apk/app-release.apk build/RECedit-1.4.0-android.apk
   ```

3. Put the file sizes in the download cards in `landing/app/page.jsx`. Commit, push and open a pull request:

   ```sh
   git push -u origin HEAD && gh pr create --base master
   ```

4. Make a draft release with the files. Nobody sees it yet:

   ```sh
   gh release create v1.4.0 build/RECedit-1.4.0-macos.zip build/RECedit-1.4.0-android.apk --draft --title "RECedit 1.4.0" --notes-file notes.md
   ```

5. Merge, then publish the draft at once, so that the links on the website work:

   ```sh
   gh pr merge --merge && gh release edit v1.4.0 --target master --draft=false --latest
   ```

6. Watch the website being published, then open https://recedit.xyz/ and try both downloads:

   ```sh
   gh run watch $(gh run list --workflow pages.yml --limit 1 --json databaseId --jq '.[0].databaseId')
   ```
