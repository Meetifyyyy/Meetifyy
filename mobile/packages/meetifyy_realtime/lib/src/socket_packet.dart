import 'dart:convert';

import 'package:meta/meta.dart';

/// Socket.IO v5 packet types, in wire order (`0`–`6`).
enum SocketPacketType { connect, disconnect, event, ack, connectError, binaryEvent, binaryAck }

/// One Socket.IO packet, carried in an Engine.IO `message`.
@immutable
class SocketPacket {
  const SocketPacket(this.type, {this.namespace = '/', this.id, this.data});

  final SocketPacketType type;
  final String namespace;

  /// The ack id: set on an event that wants an acknowledgement and on the
  /// acknowledgement itself.
  final int? id;

  /// Decoded JSON: the auth object of a connect, the `[name, ...args]` of an
  /// event, the argument list of an ack, the error of a connect error.
  final Object? data;

  /// `<type>[<namespace>,][<id>][<json>]`.
  String encode() {
    final buffer = StringBuffer()..write(type.index);
    if (namespace != '/') buffer.write('$namespace,');
    if (id != null) buffer.write(id);
    if (data != null) buffer.write(jsonEncode(data));
    return buffer.toString();
  }

  /// Reads one packet. Throws [FormatException] when it is malformed or is a
  /// binary packet (the Meetifyy server sends none).
  static SocketPacket decode(String raw) {
    if (raw.isEmpty) throw const FormatException('Empty Socket.IO packet');
    final typeIndex = raw.codeUnitAt(0) - 0x30;
    if (typeIndex < 0 || typeIndex >= SocketPacketType.values.length) {
      throw FormatException('Unknown Socket.IO packet type', raw, 0);
    }
    final type = SocketPacketType.values[typeIndex];
    if (type == SocketPacketType.binaryEvent || type == SocketPacketType.binaryAck) {
      throw const FormatException('Binary Socket.IO packets are not supported');
    }
    var i = 1;
    var namespace = '/';
    if (i < raw.length && raw[i] == '/') {
      final comma = raw.indexOf(',', i);
      if (comma == -1) {
        namespace = raw.substring(i);
        i = raw.length;
      } else {
        namespace = raw.substring(i, comma);
        i = comma + 1;
      }
    }
    final idStart = i;
    while (i < raw.length && raw.codeUnitAt(i) >= 0x30 && raw.codeUnitAt(i) <= 0x39) {
      i++;
    }
    final id = i > idStart ? int.parse(raw.substring(idStart, i)) : null;
    Object? data;
    if (i < raw.length) {
      try {
        data = jsonDecode(raw.substring(i));
      } on FormatException {
        throw FormatException('Invalid Socket.IO payload', raw, i);
      }
    }
    final packet = SocketPacket(type, namespace: namespace, id: id, data: data);
    if (!packet._isValid) throw FormatException('Invalid Socket.IO ${type.name} packet', raw);
    return packet;
  }

  bool get _isValid => switch (type) {
        SocketPacketType.connect => data == null || data is Map,
        SocketPacketType.disconnect => data == null,
        SocketPacketType.event => data is List && (data! as List).isNotEmpty && (data! as List).first is String,
        SocketPacketType.ack => data is List && id != null,
        SocketPacketType.connectError => data is Map || data is String,
        SocketPacketType.binaryEvent || SocketPacketType.binaryAck => false,
      };

  @override
  String toString() => 'SocketPacket(${type.name}, $namespace${id == null ? '' : ', id $id'}${data == null ? '' : ', $data'})';
}
