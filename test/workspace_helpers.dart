import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:recedit/core/workspace/workspace.dart';
import 'package:recedit/generated/recorder.g.dart';

/// Gives the workspace [api]. Nothing loads until `reload()` is called.
Override unloadedWorkspace(ProjectApi api) => workspaceProvider.overrideWith(
  () => WorkspaceNotifier(api: api, load: false),
);

/// A container with only an [unloadedWorkspace], disposed after the test.
ProviderContainer workspaceContainer(ProjectApi api) =>
    ProviderContainer.test(overrides: [unloadedWorkspace(api)]);
