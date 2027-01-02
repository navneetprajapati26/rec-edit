import Foundation

/// The movie of one upload. It keeps what the project showed at the click, so the user can go on
/// editing or close the project.
@MainActor
final class UploadMovie {
  private let projectId: String
  private let timeline: EditComposition
  private let edit: EditState
  private let job = MovieExport()
  /// Held from the click until the upload is done, so that the Mac does not fall asleep.
  private let awake = Awake()
  private(set) var waiting = false
  var progress: Double { job.progress }

  /// The project whose movie is being made. One at a time: each needs the whole encoder.
  private static var current: String?
  private static var queue: [String] = []

  /// Its files are needed until the movie is done.
  static func isBeingMade(_ id: String) -> Bool { current == id || queue.contains(id) }

  init(_ projectId: String, _ timeline: EditComposition, _ edit: EditState) {
    self.projectId = projectId
    self.timeline = timeline
    self.edit = edit
  }

  func write(to file: URL, options: ExportOptions, indexFirst: Bool = false) async throws {
    try await takeTurn()
    defer { Self.current = nil }
    job.indexFirst = indexFirst
    _ = try await withTaskCancellationHandler {
      try await job.write(timeline, edit: edit, options: options, to: file)
    } onCancel: { [job] in
      job.cancel()
    }
  }

  /// Asks again and again, so that a cancelled upload leaves the queue at once.
  private func takeTurn() async throws {
    waiting = true
    Self.queue.append(projectId)
    defer {
      waiting = false
      if let place = Self.queue.firstIndex(of: projectId) { Self.queue.remove(at: place) }
    }
    while Self.current != nil { try await Task.sleep(for: .milliseconds(100)) }
    try Task.checkCancellation()
    Self.current = projectId
  }
}

private final class Awake {
  private let activity = ProcessInfo.processInfo.beginActivity(
    options: [.userInitiated, .idleSystemSleepDisabled], reason: "Uploading a video")
  deinit { ProcessInfo.processInfo.endActivity(activity) }
}

/// Texts for one platform. A missing one follows the project's title, description and tags.
/// The names match `publish_texts.dart`.
struct PublishTexts: Codable, Equatable {
  struct YouTube: Codable, Equatable {
    var title: String?
    var description: String?
    var tags: [String]?
  }
  struct Instagram: Codable, Equatable { var caption: String? }
  struct LinkedIn: Codable, Equatable {
    var title: String?
    var text: String?
  }
  var youTube: YouTube?
  var instagram: Instagram?
  var linkedIn: LinkedIn?

  init(json: String) throws {
    // Longer than any platform takes, so that a text that is still too long can be saved and shortened.
    guard json.utf8.count <= 65536, let texts = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)) else {
      throw MediaFailure("These texts cannot be saved. Shorten them first.")
    }
    self = texts
  }
}
