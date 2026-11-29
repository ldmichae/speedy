// Native platforms receive the browser redirect on a local server; web can't.
export 'strava_auth_stub.dart' if (dart.library.io) 'strava_auth_io.dart';
