# RECedit

A local macOS tutorial recorder and non-destructive video editor. Flutter and Riverpod drive the desktop workspace. Swift handles screen, camera, microphone, composition and export. Original movies stay in the local recording library.

## Run on macOS

Use the project Flutter SDK through FVM. Run `fvm flutter pub get` and `fvm flutter run -d macos`. Grant camera, microphone and screen recording access to RECedit. Fully quit and reopen RECedit if macOS requests a restart.

Start in the recording library. Choose New Recording to set up devices or open a layered recording to adjust the canvas and cut linked tracks. Choose Export to save an MP4.

- [Development status and verification](DEVELOPMENT.md)
- [Project guide for coding assistants](AGENTS.md)
- [Development history](docs/HISTORY.md)
- [Multi-clip projects, assets & AI clip workflow](docs/phase_10/README.md)
- [Workspace and native pipeline](docs/phase_7/README.md)
- [Local MCP client setup and silence analysis](docs/phase_6/README.md)
- [Tool schemas and permission requirements](MCP_TOOLS.md)
- [Editing prompts and batch example](MCP_EXAMPLES.md)

Keep MCP disabled when unused. Regenerate the token if it has been shared. Review image permissions before connecting a third-party client.
