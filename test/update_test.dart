import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:indoor_cycling/core/update.dart';
import 'package:indoor_cycling/ui/recorder_controller.dart';
import 'package:indoor_cycling/ui/update_banner.dart';

void main() {
  test('isNewer compares x.y.z numerically and ignores +build', () {
    expect(isNewer('0.3.1', '0.3.0'), isTrue);
    expect(isNewer('0.10.0', '0.9.9'), isTrue);
    expect(isNewer('0.3.1', '0.3.1+4'), isFalse);
    expect(isNewer('0.3.0', '0.3.1'), isFalse);
  });

  test('parseRelease picks the windows zip and strips the v', () {
    final u = parseRelease({
      'tag_name': 'v0.3.1',
      'assets': [
        {'name': 'notes.txt', 'browser_download_url': 'https://x/notes.txt'},
        {
          'name': 'indoor_cycling-v0.3.1-windows.zip',
          'browser_download_url': 'https://x/w.zip'
        },
      ],
    })!;
    expect(u.version, '0.3.1');
    expect(u.zip.toString(), 'https://x/w.zip');
    expect(parseRelease({'tag_name': 'v1.0.0', 'assets': []}), isNull);
  });

  group('checkForUpdate', () {
    http.Client answering(int status) => MockClient((_) async => http.Response(
        jsonEncode({
          'tag_name': 'v0.4.0',
          'assets': [
            {'name': 'a-windows.zip', 'browser_download_url': 'https://x/w.zip'}
          ],
        }),
        status));

    test('finds a newer release, or none when up to date', () async {
      expect((await checkForUpdate('0.3.0', client: answering(200)))!.version,
          '0.4.0');
      expect(await checkForUpdate('0.4.0', client: answering(200)), isNull);
    });

    test('a refused check (rate limit) is a failure, not "up to date"', () {
      expect(checkForUpdate('0.3.0', client: answering(403)),
          throwsA(isA<http.ClientException>()));
    });
  });

  test('no update while a ride is recorded or paused', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(updateBlockedProvider), isNull);
    c.read(recorderProvider.notifier).toggle(); // recording
    expect(c.read(updateBlockedProvider), isNotNull);
    c.read(recorderProvider.notifier).toggle(); // paused
    expect(c.read(updateBlockedProvider), isNotNull);
    c.read(recorderProvider.notifier).discard();
    expect(c.read(updateBlockedProvider), isNull);
  });
}
