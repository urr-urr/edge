// Fork: a build without what is not about the band itself: the AI coach with
// its briefings, and the project's community links.
//
// Off unless the build asks for it (`--dart-define=EDGE_LEAN=true`), so
// everything published from this repository keeps all of it. Nothing is
// deleted either way: a key or a chat stored by a full build is still there
// when one is installed again.

import 'package:flutter/foundation.dart' show visibleForTesting;

abstract final class LeanBuild {
  static const _fromBuild = bool.fromEnvironment('EDGE_LEAN');

  @visibleForTesting
  static bool? debugOverride;

  static bool get on {
    var on = _fromBuild;
    // Asserts are gone from a release: there the answer is the build's alone,
    // and what it leaves out can be left out of the app file as well.
    assert(() {
      on = debugOverride ?? on;
      return true;
    }());
    return on;
  }
}
