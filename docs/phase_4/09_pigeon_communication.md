# 9. Control messages and callbacks

pigeons/recorder.dart is the source contract; its data types are in pigeons/models/. Regenerate both outputs from the project root after changes.

```sh
fvm dart run tool/pigeon.dart
```

lib/generated/recorder.g.dart and macos/Runner/Recorder.g.swift contain matching codecs and channel names. RecorderBridge.swift implements the Swift protocol. MainFlutterWindow registers it on the binary messenger used by the Flutter view.

RecordingNotifier.preview sends RecordingConfiguration with camera ID, microphone ID, source kind and source ID. @async tells Pigeon the reply may arrive later. Swift awaits RecordingManager.start and returns a texture ID. The first rendered image triggers onPreviewReady. Flutter's recording_controller.dart also receives state, duration, level, completion, error and disconnection messages. The meter is limited to about ten updates per second. getRecordingStatus and getCurrentRecording allow state restoration.

## Ownership

RecordingNotifier is the only RecorderFlutterApi.setUp receiver. It handles the recording callbacks and passes the test timer on to DeveloperNotifier. Riverpod owns that receiver. ref.onDispose unregisters it. Main-actor callback calls can suspend. Capture continues on native queues. The manager holds one outstanding meter update at a time.

## Debug

For a channel error, regenerate both sides and rebuild the native application. A second setUp call can replace the original receiver. Compare the callback method signatures and the engine used for registration. A valid texture ID with a missing first frame is a different issue, described in chapter 7.
