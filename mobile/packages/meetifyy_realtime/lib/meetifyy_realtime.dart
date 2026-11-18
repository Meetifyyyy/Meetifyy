/// A Socket.IO v4 client for the Meetifyy app: long-polling first, then a
/// WebSocket upgrade once it has proved to work; acks, heartbeat, the
/// reconnection policy of the web client. Pure Dart, no app knowledge.
library;

export 'src/backoff.dart' show Backoff;
export 'src/engine_packet.dart' show EnginePacket, EnginePacketType, decodePayload, encodePayload, recordSeparator;
export 'src/engine_socket.dart' show EngineSocket, EngineState, WebSocketConnector;
export 'src/socket_client.dart';
export 'src/socket_packet.dart' show SocketPacket, SocketPacketType;
