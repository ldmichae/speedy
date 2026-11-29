/// shortcut: web has no local server to receive the sign-in redirect; add a
/// redirect page if Strava is wanted in the browser build.
Future<Map<String, String>> stravaSignIn(Uri Function(Uri redirect) authorizeUrl) async =>
    throw UnsupportedError('Strava sign-in is not available in the browser.');

Future<Map<String, String>> loopbackSignIn(
  Uri Function(Uri redirect) authorizeUrl, {
  required String service,
  String path = '/',
  String host = '127.0.0.1',
}) async =>
    throw UnsupportedError('$service sign-in is not available in the browser.');
