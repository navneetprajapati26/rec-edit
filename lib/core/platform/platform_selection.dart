import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'capabilities.dart';
import 'native_backend.dart' if (dart.library.js_interop) 'web_backend.dart';
import 'services.dart';

export 'capabilities.dart';
export 'native_backend.dart'
    if (dart.library.js_interop) 'web_backend.dart'
    show
        attachPhoneCameraEvents,
        attachWebRecorderListener,
        createPhoneCameraApi;
export 'services.dart';

final platformBundleProvider = Provider<RECeditPlatformBundle>(
  (ref) => createPlatformBundle(),
);

final platformCapabilitiesProvider = FutureProvider<PlatformCapabilities>(
  (ref) => ref.read(platformBundleProvider).capabilitiesService.detect(),
);
