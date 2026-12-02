import 'dart:convert';
import 'dart:typed_data';

import '../ble/uuids.dart';

/// Zwift Click, Play and Ride shifters. Click v1 and Play expose the custom
/// service; Ride and Click v2 expose the same characteristics under 0xFC82.
const zwiftCustomService = '00000001-19ca-4651-86e5-fa29dcdd09d1';
final zwiftRideService = uuid16(0xFC82);
const zwiftAsyncChar = '00000002-19ca-4651-86e5-fa29dcdd09d1'; // notify: buttons
const zwiftSyncRxChar = '00000003-19ca-4651-86e5-fa29dcdd09d1'; // write
const zwiftSyncTxChar = '00000004-19ca-4651-86e5-fa29dcdd09d1'; // indicate

/// Written to [zwiftSyncRxChar] to start button notifications.
// shortcut: plain handshake only; Click/Play on pre-2024 firmware want an
// encrypted one. Upgrade if users can't update firmware via Zwift Companion.
final zwiftRideOn = Uint8List.fromList(ascii.encode('RideOn'));

const _clickMsg = 0x37, _playMsg = 0x07, _rideMsg = 0x23;

/// Which buttons are held in one async notification: the shift buttons, and
/// a Ride's power-up buttons ([light], the headlight); the face buttons are
/// [parseZwiftButtons]. Null for battery, keep-alive and anything unreadable.
/// A button reads 0 when held.
({bool up, bool down, bool light})? parseZwiftShift(Uint8List b) {
  if (b.isEmpty) return null;
  try {
    final f = _varints(b, 1);
    switch (b[0]) {
      // Click v1 has only the two shift buttons, so no headlight button.
      case _clickMsg: // field 1 plus, field 2 minus
        return (up: f[1] == 0, down: f[2] == 0, light: false);
      case _playMsg: // field 1 says which hand (0 = right), field 6 shoulder
        final shoulder = f[6] == 0;
        final right = f[1] == 0;
        return (up: shoulder && right, down: shoulder && !right, light: false);
      // Ride and Click v2: field 1 is a bitmap, a cleared bit a held button.
      // Right-hand shift buttons (0x1000, 0x2000) are harder, left-hand ones
      // (0x0100, 0x0200) easier; confirmed on a Click v2 (0x1000 / 0x0100).
      case _rideMsg:
        final m = f[1];
        if (m == null) return null;
        bool held(int mask) => m & mask == 0;
        return (
          up: held(0x1000) || held(0x2000),
          down: held(0x0100) || held(0x0200),
          // Power-up, left or right.
          light: ~m & 0x4400 != 0,
        );
    }
  } on RangeError {
    // Truncated packet.
  }
  return null;
}

/// The face buttons: arrows on the left controller, Y/B/Z/A on the right.
/// [mask] is the button's bit in a Ride / Click v2 bitmap.
enum ZwiftButton {
  left(0x01),
  up(0x02),
  right(0x04),
  down(0x08),
  a(0x10),
  b(0x20),
  y(0x40),
  z(0x80);

  const ZwiftButton(this.mask);
  final int mask;
}

/// The face buttons one async notification reports on, and whether each is
/// held. A Play sends each hand separately, so only that hand's four. Null
/// for battery, keep-alive and anything unreadable.
// Play layout confirmed on a pair of Play controllers. shortcut: the Ride
// bitmap bits come from community protocol notes, unchecked on a Ride; the
// debug log in ShifterController shows what actually arrives.
Map<ZwiftButton, bool>? parseZwiftButtons(Uint8List b) {
  if (b.isEmpty) return null;
  try {
    final f = _varints(b, 1);
    switch (b[0]) {
      case _clickMsg:
        return {};
      // Fields 2-5 are the pad's top, left, right and bottom buttons: Y Z A B
      // on the right controller (field 1 = 0), up left right down on the left.
      case _playMsg:
        final right = f[1] == 0;
        return {
          right ? ZwiftButton.y : ZwiftButton.up: f[2] == 0,
          right ? ZwiftButton.z : ZwiftButton.left: f[3] == 0,
          right ? ZwiftButton.a : ZwiftButton.right: f[4] == 0,
          right ? ZwiftButton.b : ZwiftButton.down: f[5] == 0,
        };
      case _rideMsg:
        final m = f[1];
        if (m == null) return null;
        return {for (final x in ZwiftButton.values) x: m & x.mask == 0};
    }
  } on RangeError {
    // Truncated packet.
  }
  return null;
}

/// The first value of each top-level varint field of a protobuf message.
Map<int, int> _varints(Uint8List b, int i) {
  final out = <int, int>{};
  int read() {
    var v = 0, shift = 0;
    while (true) {
      final x = b[i++];
      v |= (x & 0x7f) << shift;
      if (x < 0x80) return v;
      shift += 7;
    }
  }

  while (i < b.length) {
    final tag = read();
    switch (tag & 7) {
      case 0:
        final v = read();
        out.putIfAbsent(tag >> 3, () => v);
      case 1:
        i += 8;
      case 2:
        final len = read();
        i += len;
      case 5:
        i += 4;
      default:
        return out;
    }
  }
  return out;
}
