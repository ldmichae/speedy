// Native platforms receive the browser redirect on a local server; web can't.
export 'loopback_sign_in_stub.dart' if (dart.library.io) 'loopback_sign_in_io.dart';
