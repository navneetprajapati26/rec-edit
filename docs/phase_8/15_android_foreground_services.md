# 15 — Android Foreground Services

Implemented in [RecordingForegroundService.kt](file:///Users/navneetprajapati/experiment/me/sr_tool/android/app/src/main/kotlin/com/example/sr_tool/RecordingForegroundService.kt) and declared in `AndroidManifest.xml` with `foregroundServiceType="mediaProjection|camera|microphone"`.

- Displays an ongoing low-importance notification showing elapsed recording time and a **Stop** `PendingIntent` action.
- Keeps capture running independently when the user minimizes FrameCast or switches to another Android app (subject to Android OS policies and battery management).
- Uses `STOP_FOREGROUND_REMOVE` on shutdown.
