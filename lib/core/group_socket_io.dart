import 'dart:io';

import 'group_socket.dart';

Future<GroupSocket> connectGroupSocket(Uri url) async {
  final ws = await WebSocket.connect(url.toString())
    ..pingInterval = const Duration(seconds: 20); // notice a dead link
  return (stream: ws.cast<Object?>(), send: ws.add, close: ws.close);
}
