
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:socket_io_client/socket_io_client.dart' as io;

import 'api_client.dart';

/// One event from a room: `{room, type, data, at}` (RealtimeService.publish).
typedef RealtimeEvent = ({String room, String type, Object? data});

/// The API's live updates: Socket.IO at `<API_URL>/realtime` (what Supabase
/// Realtime did). One connection for the app; rooms such as `user:<id>` or
/// `match:<id>` are joined with [subscribe] and joined again after every
/// reconnect. The handshake carries a fresh access token each time, and the
/// connection starts again when the person signs in or out.
class ApiRealtime {
  ApiRealtime._();
  static final instance = ApiRealtime._();

  io.Socket? _socket;
  String? _forSession;
  final _rooms = <String, Set<void Function(RealtimeEvent)>>{};

  /// Starts listening to [room]. Returns a function that stops.
  void Function() subscribe(String room, void Function(RealtimeEvent) onEvent) {
    final first = !_rooms.containsKey(room);
    _rooms.putIfAbsent(room, () => {}).add(onEvent);
    _ensure();
    if (first && _socket?.connected == true) _join(room);
    return () {
      final set = _rooms[room];
      set?.remove(onEvent);
      if (set != null && set.isEmpty) {
        _rooms.remove(room);
        _socket?.emit('unsubscribe', {'room': room});
      }
      if (_rooms.isEmpty) close();
    };
  }

  void _ensure() {
    final api = ApiClient.instance;
    final session = api.current?.sessionId;
    if (_socket != null && _forSession == session) return;
    _socket?.dispose();
    _forSession = session;
    api.session.removeListener(_sessionChanged);
    api.session.addListener(_sessionChanged);
    final s = io.io(
      '${api.base}/realtime',
      io.OptionBuilder()
          .setTransports(['websocket'])
          .setAuthFn((send) {
            // A token good for a minute or more, for each (re)connect.
            api.accessToken().then((t) => send({'token': ?t}), onError: (_) => send({}));
          })
          .enableReconnection()
          .build(),
    );
    s.onConnect((_) {
      for (final room in _rooms.keys) {
        _join(room);
      }
    });
    s.on('event', (raw) {
      if (raw is! Map) return;
      final room = '${raw['room']}';
      final e = (room: room, type: '${raw['type']}', data: raw['data']);
      for (final f in [...?_rooms[room]]) {
        try {
          f(e);
        } catch (err) {
          debugPrint('realtime $room: $err');
        }
      }
    });
    s.on('auth_error', (e) => debugPrint('realtime auth: $e'));
    _socket = s;
  }

  void _join(String room) {
    _socket?.emitWithAck('subscribe', {'room': room}, ack: (r) {
      if (r is Map && r['ok'] != true) debugPrint('realtime: $room refused (${r['error']})');
    });
  }

  /// Signed in, out, or as someone else: connect again with the new token.
  /// (A refresh keeps the session id, and the socket stays.)
  void _sessionChanged() {
    final session = ApiClient.instance.current?.sessionId;
    if (session == _forSession) return;
    if (_rooms.isEmpty) return close();
    _ensure();
  }

  void close() {
    _socket?.dispose();
    _socket = null;
    _forSession = null;
    ApiClient.instance.session.removeListener(_sessionChanged);
  }
}
