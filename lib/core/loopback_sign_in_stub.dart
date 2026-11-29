/// Web has no local server to receive a sign-in redirect.
Future<Map<String, String>> loopbackSignIn(
  Uri Function(Uri redirect) authorizeUrl, {
  required String service,
  String path = '/',
  String host = '127.0.0.1',
}) async =>
    throw UnsupportedError('$service sign-in is not available in the browser.');
