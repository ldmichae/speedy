import 'group_socket.dart';

// shortcut: no group rides on web, use web_socket_channel if web needs them.
Future<GroupSocket> connectGroupSocket(Uri url) async =>
    throw UnsupportedError('Group rides are not available in the browser.');
