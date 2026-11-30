// Native platforms talk to the group ride room over dart:io's WebSocket.
export 'group_socket_stub.dart' if (dart.library.io) 'group_socket_io.dart';

/// A connection to a group ride room: text messages in, [send] out.
typedef GroupSocket = ({
  Stream<Object?> stream,
  void Function(String) send,
  Future<void> Function() close,
});
