# 11. Embedded AVKit playback

Media/Preview/PlayerFactory.swift implements FlutterPlatformViewFactory. The registrar associates it with framecast/player. RecordingManager.finish sets the URL before announcing playback. The constant AppKitView in studio_screen.dart then requests one native NSView. Keeping it at the same position in the widget tree avoids restarting playback when controls rebuild.

MovieView is an AVPlayerView subclass. open constructs an AVPlayerItem from the validated local URL, assigns AVPlayer and starts playback. resizeAspect keeps the image proportional. Floating AVKit controls provide the playhead, seeking, time readouts, volume and fullscreen. The studio also shows the recorded duration and sends toggle, replay and reveal commands. Replay seeks to zero. NSWorkspace selects the file in Finder.

## Ownership and failure handling

The platform view retains its player. The factory holds a weak view reference. The Swift optional binding guard let player prevents commands before creation. A key-value observation watches status. A notification catches failures during playback. The main queue reports errors to Flutter. AVKit owns the playback timeline controls, so the app installs no periodic time observer.

releasePlayer invalidates the observation, removes the notification token, pauses playback and clears the player. Record new video calls reset and the view also cleans up in deinit. The native test opens a generated movie and checks that playback time advances. If playback stalls, check item.status, the validated URL and whether the view was removed prematurely. Check real narration and fullscreen manually.
