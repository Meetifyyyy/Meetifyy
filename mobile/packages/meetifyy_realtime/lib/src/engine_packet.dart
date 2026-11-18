import 'package:meta/meta.dart';

/// Engine.IO v4 packet types, in wire order (`0`–`6`).
enum EnginePacketType { open, close, ping, pong, message, upgrade, noop }

/// One Engine.IO packet. Only text packets are used: the Meetifyy server sends
/// no binary data.
@immutable
class EnginePacket {
  const EnginePacket(this.type, [this.data]);

  final EnginePacketType type;
  final String? data;

  /// `<type digit><data>`, as on a WebSocket frame or inside a polling payload.
  String encode() => '${type.index}${data ?? ''}';

  /// Reads one packet. Throws [FormatException] for anything else, including
  /// binary packets (`b<base64>`).
  static EnginePacket decode(String raw) {
    if (raw.isEmpty) throw const FormatException('Empty Engine.IO packet');
    if (raw.startsWith('b')) throw const FormatException('Binary Engine.IO packets are not supported');
    final type = raw.codeUnitAt(0) - 0x30;
    if (type < 0 || type >= EnginePacketType.values.length) {
      throw FormatException('Unknown Engine.IO packet type', raw, 0);
    }
    return EnginePacket(EnginePacketType.values[type], raw.length > 1 ? raw.substring(1) : null);
  }

  @override
  bool operator ==(Object other) => other is EnginePacket && other.type == type && other.data == data;

  @override
  int get hashCode => Object.hash(type, data);

  @override
  String toString() => 'EnginePacket(${type.name}${data == null ? '' : ', $data'})';
}

/// The record separator between packets of a long-polling payload.
const String recordSeparator = '\x1e';

/// Packets joined for one polling request body.
String encodePayload(List<EnginePacket> packets) => packets.map((p) => p.encode()).join(recordSeparator);

/// The packets of one polling response body.
List<EnginePacket> decodePayload(String payload) =>
    payload.isEmpty ? const [] : [for (final part in payload.split(recordSeparator)) EnginePacket.decode(part)];
