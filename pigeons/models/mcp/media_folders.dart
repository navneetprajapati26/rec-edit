/// A folder the user approved in a system dialog. Its path never leaves the app.
enum MediaFolder { imports, exports }

class MediaFolderInfo {
  MediaFolderInfo({required this.name, required this.available});
  String name;
  bool available;
}

class FolderFile {
  FolderFile({
    required this.path,
    required this.kind,
    required this.bytes,
    required this.modifiedMs,
  });

  /// Relative to the approved folder.
  String path;

  /// video, audio or image.
  String kind;
  int bytes;
  int modifiedMs;
}
