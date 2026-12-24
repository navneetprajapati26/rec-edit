# 11. Working inside App Sandbox

DebugProfile.entitlements and Release.entitlements enable sandboxing, user-selected read/write access and app-scoped bookmarks. Camera, microphone and screen privacy decisions still apply separately. AppKit panels run on the main actor. File enumeration and copying belong to ProjectStorageService.

The default root comes from FileManager's applicationSupportDirectory. The path depends on the signed app identity. Settings shows the actual folder. Choose folder opens NSOpenPanel and stores a security-scoped bookmark for the directory. The service resolves registered bookmarks, starts access and refreshes stale data when possible. The registered roots remain accessible for the application lifetime. Replacing a registration releases its earlier scope.

Changing storage affects newly created projects. Restoring the default leaves previous projects in place. Each root has its own .FrameCastTrash so a move to Trash can stay on the volume. A project in an unavailable library becomes accessible again when that folder can be resolved.

## Import and export

Import copies the selected source into the project and ends temporary access. An imported image is copied into application-managed Backgrounds. NSSavePanel grants the selected export destination. FrameCast rejects destinations inside known managed project folders and protects registered imported MP4 source paths.

## Troubleshooting

If a drive is unavailable, reconnect it and refresh the library. If authorization was revoked or a mount path changed, select the folder again. During a failed autosave reconnect storage before leaving. A read-only folder cannot become the active recording root. Confirm free space and test with a disposable project before relying on removable storage.
