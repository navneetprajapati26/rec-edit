# 1. Projects and storage

A tutorial consists of the recorded sources and the decisions needed to present them. Read MovieProject in macos/Runner/Media/Editing/Project.swift first. It conforms to Swift Codable, so JSONEncoder and JSONDecoder can carry the same document between disk and a running editor.

ProjectStorageService.swift is a Swift actor. Its isolated operations serialize changes to the location index and project documents. The index maps UUIDs to directories. Scanning project.json rebuilds the index. The library sends only summary fields to Flutter.

```text
Application Support/FrameCast/
  Projects/<uuid>/
    project.json
    Media/sources.mov
    Backups/previous.json
    Cache/
    thumbnail.jpg
  Projects/.FrameCastTrash/
  Backgrounds/
  Recordings/              earlier flattened movies
```

The actual Application Support directory comes from FileManager inside the app sandbox. A user-selected custom folder replaces Projects for subsequent takes. Background images are copied into the app's shared Backgrounds directory under an immutable UUID. When moving to another Mac, preserve those assets as well. Custom layout definitions live in app preferences. A project stores a snapshot of its applied layout.

## Persistence and recovery

create writes a recording marker before encoding. finalize inspects the asset asynchronously and records stream IDs, offsets, duration, size, rate and audio format. A readable movie can be recovered by running this inspection again. A fragmented MOV may have playable fragments if interrupted. Recovery cannot manufacture a missing track.

write validates the candidate, saves the previous readable document in Backups and atomically replaces project.json. A malformed document can be recovered from that backup. MovieProject.decode upgrades the version-zero variant and rejects unknown newer versions. Use Reveal in Finder before recovery when investigating a damaged project. Keep the original Media folder intact.
