# RECedit

A local macOS tutorial recorder and non-destructive video editor. Flutter and Riverpod drive the desktop workspace. Swift handles screen, camera, microphone, composition and export. Original movies stay in the local recording library.

## Download

Get the latest build from [Releases](https://github.com/navneetprajapati26/rec-edit/releases/latest).

- **macOS:** unzip, move RECedit to Applications and open it. The app is not notarized,
  so macOS blocks the first launch: allow it under System Settings → Privacy & Security
  → Open Anyway.
- **Android:** install the APK and allow installs from your browser when asked.

## Run on macOS

Use the project Flutter SDK through FVM. Run `fvm flutter pub get` and `fvm flutter run -d macos`. Grant camera, microphone and screen recording access to RECedit. Fully quit and reopen RECedit if macOS requests a restart.

Start in the recording library. Choose New Recording to set up devices or open a layered recording to adjust the canvas and cut linked tracks. Choose Export to save an MP4.

## Website and web app

One push to `master` publishes both to GitHub Pages:

- Landing page: https://recedit.xyz/ (Next.js, in [landing/](landing/README.md))
- Web app: https://recedit.xyz/app/ (this Flutter project)

Run them locally, each on its own:

```sh
cd landing && npm ci && npm run dev   # landing page at http://localhost:3000
fvm flutter run -d chrome             # web app, from the repository root
```

The landing page's app link gives a 404 locally, because the two are only combined when they are deployed. Browser recordings belong to the site address (origin) they were made on. They will not appear on a new domain, so export them before a domain change.

## Documentation

- [Commands: update the app with a backup, run, test, build, release](docs/COMMANDS.md)
- Publishing from the Mac app: [YouTube setup](docs/YOUTUBE_SETUP.md), [Instagram setup](docs/INSTAGRAM_SETUP.md),
  [LinkedIn setup](docs/LINKEDIN_SETUP.md)
- [Development status and verification](DEVELOPMENT.md)
- [To do: open work and next phases](to-do.md)
- [Project guide for coding assistants](AGENTS.md)
- [Development history](docs/HISTORY.md)
- [Multi-clip projects, assets & AI clip workflow](docs/phase_10/README.md)
- [Workspace and native pipeline](docs/phase_7/README.md)
- [Local MCP client setup and silence analysis](docs/phase_6/README.md)
- [MCP bridge for the web app](tools/recedit_mcp_bridge/README.md): download the
  zip from the `mcp-bridge-v1.1.0` release, no clone needed
- [Tool schemas and permission requirements](MCP_TOOLS.md)
- [Editing prompts and batch example](MCP_EXAMPLES.md)

Keep MCP disabled when unused. Regenerate the token if it has been shared. Review image permissions before connecting a third-party client.

## Licence

RECedit is open source under the [MIT License](LICENSE).
