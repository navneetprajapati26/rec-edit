# 5. Library and media derivatives

The default screen is LibraryScreen in lib/features/library/presentation/screens/library_screen.dart. lib/core/workspace/workspace.dart holds the WorkspaceNotifier and its immutable WorkspaceState. reload fetches preferences, folder information and project summaries. Search and ordering operate on those summaries. Recent limits the result to twelve. Double-click a recording or use its context menu.

ProjectStorageService.list scans registered roots and their hidden .RECeditTrash folders. Earlier RECedit/Recordings MOVs get managed copies. The legacy marker prevents repeat migration. Import uses NSOpenPanel and copies a chosen MOV or MP4 into Media. Allow space for that copy. Rename changes metadata. Duplicate creates an independent UUID and copies media. Trash and restore move the project directory within its original library. Permanent deletion requires explicit confirmation in Trash.

## Caching

MediaCache.swift is an actor. It limits concurrent thumbnail generation to two jobs. AVAssetImageGenerator uses the edited composition to generate small JPEGs. The Flutter Thumbnail widget reads the resulting file. Timeline generations identify abandoned zoom and edit requests. Waveform extraction reads PCM in blocks, retains at most 16,000 peaks and stores them in Cache/peaks.json.

## Debug

An unavailable external root appears in Settings. A missing source or unreadable project appears with recovery status. Reveal the folder to check project.json, Backups and Media. Recover attempts to inspect playable media. Deleting a managed import from Trash leaves the separately imported original in place.
