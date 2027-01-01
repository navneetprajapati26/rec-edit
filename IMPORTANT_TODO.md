# Important to do

The changes to make first. Other open work is in [to-do.md](to-do.md).

## 1. Correct the file paths in the docs

The feature folders and the Riverpod change are done on the branch `refactor/feature-layers` (see the
end of [docs/HISTORY.md](docs/HISTORY.md)). The code map in `AGENTS.md`, the guides in `docs/phase_*`,
`docs/TIMELINE_PROMPT.md` and `landing/DEVELOPMENT.md` still name the old places. The new places are in
the table of [the prompt](docs/STRUCTURE_AND_RIVERPOD_PROMPT.md). `AGENTS.md` also needs the new rules:
plain `Notifier`s with immutable state, and `domain` that uses only `domain`.

Two comments also name the old place of `track_model.dart`: `Project.swift` and `web/recedit_media.js`.
