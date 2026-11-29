import 'dart:async';
import 'dart:io';

import 'package:url_launcher/url_launcher.dart';

/// Opens Strava's sign-in page in the browser and waits for it to redirect
/// back to a one-shot server on this machine. Returns the redirect's query
/// (`code`, `scope`). Throws if the rider declines or does not finish
/// within five minutes.
Future<Map<String, String>> stravaSignIn(Uri Function(Uri redirect) authorizeUrl) =>
    loopbackSignIn(authorizeUrl, service: 'Strava');

/// Opens a sign-in page in the browser and waits for it to redirect back to
/// a one-shot server on this machine at [path]. [host] is how the redirect
/// names it: 127.0.0.1, or localhost where a service only allows that.
/// Returns the redirect's query (`code`, `state`, ... or `error`); the
/// caller checks it. Throws if the rider does not finish within five minutes.
Future<Map<String, String>> loopbackSignIn(
  Uri Function(Uri redirect) authorizeUrl, {
  required String service,
  String path = '/',
  String host = '127.0.0.1',
}) async {
  // Browsers may try ::1 first for "localhost", then fall back to 127.0.0.1.
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  try {
    final url = authorizeUrl(Uri.parse('http://$host:${server.port}$path'));
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
      throw StateError('Could not open the browser.');
    }
    await for (final req in server.timeout(const Duration(minutes: 5))) {
      final q = req.uri.queryParameters;
      if (req.uri.path != path || (!q.containsKey('code') && !q.containsKey('error'))) {
        req.response.statusCode = HttpStatus.notFound; // e.g. favicon
        await req.response.close();
        continue;
      }
      req.response.headers.contentType = ContentType.html;
      req.response.write('<p>${q.containsKey('code') ? 'Connected to $service.' : 'Not connected.'} '
          'You can close this tab and go back to the app.</p>');
      await req.response.close();
      return q;
    }
    throw StateError('$service sign-in did not finish.');
  } on TimeoutException {
    throw StateError('$service sign-in timed out.');
  } finally {
    await server.close(force: true);
  }
}
