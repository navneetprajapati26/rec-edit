# 9. Bounded editing history

EditHistory in edit_model.dart wraps the current edit value. change deep-copies the JSON-compatible value before a mutation. Retained ranges, layer geometry, gradients, preset snapshots, gain and mute travel together. The stack contains no media buffers. The microphone gain ranges from silence to unity to avoid introducing additional clipping.

LayerCanvas calls begin when a drag starts. Intermediate changes update the preview while retaining the initial state. end records that initial state once when the result differs. The audio slider follows the same pattern. Discrete edits create their own entries.

undo moves the current snapshot to the redo stack and restores the previous one. A new change discards the redo branch. At most 80 undo states are retained. History is per editor session. Only the current edit persists after the project closes.

EditorController.undo follows the normal revision, preview and autosave path. Command+Z and Command+Shift+Z run through the editor focus handler. Text fields keep their own editing behavior.

## Debug

Use test/editor_test.dart to trace a 150-update drag. Undo should revert the entire interaction. If an earlier snapshot changes after applying a preset, inspect the deep-copy boundary. If a reopened project shows an older edit, compare the submitted and stored revisions.
