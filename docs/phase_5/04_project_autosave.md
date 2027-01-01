# 4. Autosave and shutdown

EditorController in lib/features/editor/presentation/controllers/editor_controller.dart assigns revisions to changes. Only one updateEdit request is outstanding. If further drag events arrive, the loop sends the latest snapshot after the reply.

The native EditorSession.apply method validates the edit and changes preview immediately. It cancels the previous debounce Task and schedules a write after 450 milliseconds. Swift's try await Task.sleep suspends without blocking the main thread. The task captures self weakly. Cancellation during the delay is expected.

ProjectStorageService.save re-reads the current document so renaming and last export information survive a later edit. The storage actor writes the document and backup. editorStatus reports the stored revision and save errors. Flutter displays Saving until the current revision reaches disk.

## Save boundaries

Command+S, the save label, export and returning to the library call flush. Normal close and quit ask EditorLifecycle.flushEdits to drain Dart updates, then await the native save. AppDelegate uses terminateLater so macOS can wait. A storage failure stops normal termination and shows the error. Force quit, power loss and unmounted storage can still lose pending work.

## Debug

Set breakpoints on EditorController._send, EditorSession.flush and ProjectStorageService.write. During one continuous drag, expect multiple small preview updates and a delayed disk write. Test disconnecting custom storage on a disposable project. Reconnect and save again before closing.
