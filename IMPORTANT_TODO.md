# Important to do

The changes to make first. Other open work is in [to-do.md](to-do.md).

Items 1 and 2 are done together in a new session, with
[this prompt](docs/STRUCTURE_AND_RIVERPOD_PROMPT.md). It has the details, the order of work and the
agents.

## 1. Use one folder structure across the whole app

Today each feature in `lib/features/` keeps its screens, controllers and data classes together in
one folder. Decided on 1 January 2027: feature-first folders. Every feature has `domain/` (models and
rules) and `presentation/` (controllers, screens, widgets), and `application/` or `data/` only when
needed. What several features share goes to `lib/core/`.

## 2. Replace the legacy Riverpod code

Five providers still use `ChangeNotifierProvider` from `flutter_riverpod/legacy.dart`:
`setupProvider`, `phoneCameraProvider`, `developerControllerProvider`, `workspaceProvider` and
`integrationProvider`. Replace them with `Notifier` and immutable state classes, using the plain
`flutter_riverpod` package without code generation. Done when no file imports `legacy.dart`.
`EditorController` stays as it is.
