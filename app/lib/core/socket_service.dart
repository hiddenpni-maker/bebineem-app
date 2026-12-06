import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:socket_io_client/socket_io_client.dart' as io;

import 'models.dart';
import 'remote_config.dart';
import 'sync_engine.dart';

/// Single owner of the Socket.IO connection. Mirrors the server protocol 1:1.
class SocketService {
  io.Socket? _socket;
  final SyncEngine sync = SyncEngine();
  Timer? _calibrationTimer;

  String get myId => _socket?.id ?? '';
  bool get connected => _socket?.connected ?? false;

  // Broadcast streams drop events that arrive before anyone listens, so the
  // room screen replays these caches in initState.
  final List<ChatMessageModel> _history = <ChatMessageModel>[];
  RoomStateModel? _lastState;

  List<ChatMessageModel> get bufferedHistory =>
      List<ChatMessageModel>.unmodifiable(_history);
  RoomStateModel? get lastState => _lastState;

  final StreamController<RoomStateModel> _state =
      StreamController<RoomStateModel>.broadcast();
  final StreamController<ChatMessageModel> _chat =
      StreamController<ChatMessageModel>.broadcast();
  final StreamController<Map<String, dynamic>> _syncUpdate =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _voicePtt =
      StreamController<Map<String, dynamic>>.broadcast();

  Stream<RoomStateModel> get onState => _state.stream;
  Stream<ChatMessageModel> get onChat => _chat.stream;
  Stream<Map<String, dynamic>> get onSync => _syncUpdate.stream;
  Stream<Map<String, dynamic>> get onEvent => _events.stream;
  Stream<Map<String, dynamic>> get onVoicePtt => _voicePtt.stream;

  Map<String, dynamic> _map(dynamic d) =>
      d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};

  void _cacheChat(ChatMessageModel m) {
    _history.add(m);
    if (_history.length > 80) _history.removeAt(0);
  }

  void clearRoomCache() {
    _history.clear();
    _lastState = null;
    sync.reset();
  }

  void connect() {
    if (_socket != null) return;
    final io.Socket s = io.io(
      RemoteConfig.serverUrl,
      io.OptionBuilder()
          .setTransports(<String>['websocket', 'polling'])
          .enableReconnection()
          .setReconnectionDelay(1200)
          .build(),
    );
    _socket = s;

    s.onConnect((_) {
      _events.add(<String, dynamic>{'type': 'connected'});
      _calibrate();
    });
    s.onDisconnect((_) => _events.add(<String, dynamic>{'type': 'disconnected'}));
    s.onConnectError(
        (dynamic e) => _events.add(<String, dynamic>{'type': 'error', 'message': '$e'}));

    void stateHandler(dynamic d) {
      final RoomStateModel st = RoomStateModel.fromJson(_map(d));
      _lastState = st;
      _state.add(st);
    }

    s.on('room:state', stateHandler);
    s.on('room:updated', stateHandler); // legacy v2.9.3 alias

    s.on('chat:message', (dynamic d) {
      final ChatMessageModel m = ChatMessageModel.fromJson(_map(d));
      _cacheChat(m);
      _chat.add(m);
    });
    s.on('chat:history', (dynamic d) {
      for (final dynamic raw in (_map(d)['messages'] as List<dynamic>? ?? <dynamic>[])) {
        final ChatMessageModel m =
            ChatMessageModel.fromJson(_map(raw), isHistory: true);
        _cacheChat(m);
        _chat.add(m);
      }
    });
    s.on('chat:error',
        (dynamic d) => _events.add(<String, dynamic>{'type': 'chat_error', ..._map(d)}));
    s.on('chat:reaction',
        (dynamic d) => _events.add(<String, dynamic>{'type': 'reaction', ..._map(d)}));

    s.on('sync:update', (dynamic d) => _syncUpdate.add(_map(d)));
    s.on('media:set',
        (dynamic d) => _events.add(<String, dynamic>{'type': 'media', ..._map(d)}));
    s.on('room:countdown',
        (dynamic d) => _events.add(<String, dynamic>{'type': 'countdown', ..._map(d)}));
    s.on('poll:update',
        (dynamic d) => _events.add(<String, dynamic>{'type': 'poll', ..._map(d)}));
    s.on('subtitle:upload',
        (dynamic d) => _events.add(<String, dynamic>{'type': 'subtitle', ..._map(d)}));
    s.on(
        'subtitle:offset',
        (dynamic d) =>
            _events.add(<String, dynamic>{'type': 'subtitle_offset', ..._map(d)}));

    for (final String e in <String>[
      'room:approved',
      'room:rejected',
      'room:kicked',
      'room:closed',
      'room:join_request',
      'room:user_joined',
      'room:user_left',
      'voice:peer_joined',
      'voice:joined',
      'voice:left',
    ]) {
      s.on(e, (dynamic d) => _events.add(<String, dynamic>{'type': e, ..._map(d)}));
    }

    s.on('voice:ptt', (dynamic d) {
      final Map<String, dynamic> m = _map(d);
      if (m['senderId'] == myId) return; // zero echo
      _voicePtt.add(m);
    });
  }

  void _calibrate() {
    int done = 0;
    _calibrationTimer?.cancel();
    _calibrationTimer = Timer.periodic(const Duration(milliseconds: 150), (Timer t) {
      if (done >= 5 || _socket == null) {
        t.cancel();
        return;
      }
      done++;
      final int t0 = DateTime.now().millisecondsSinceEpoch;
      _socket!.emitWithAck('time:ping', t0, ack: (dynamic res) {
        final Map<String, dynamic> m = _map(res);
        final int serverTs = m['serverTs'] is int ? m['serverTs'] as int : 0;
        if (serverTs > 0) {
          sync.addSample(t0, serverTs, DateTime.now().millisecondsSinceEpoch);
        }
      });
    });
  }

  void createRoom({
    required String name,
    required bool requireApproval,
    required bool hostOnlyControl,
    required void Function(Map<String, dynamic>) onResult,
  }) {
    clearRoomCache();
    _socket?.emitWithAck(
      'room:create',
      <String, dynamic>{
        'name': name,
        'requireApproval': requireApproval,
        'hostOnlyControl': hostOnlyControl,
      },
      ack: (dynamic res) => onResult(_map(res)),
    );
  }

  void joinRoom({
    required String name,
    required String code,
    required void Function(Map<String, dynamic>) onResult,
  }) {
    clearRoomCache();
    _socket?.emitWithAck(
      'room:join',
      <String, dynamic>{'name': name, 'code': code.toUpperCase()},
      ack: (dynamic res) => onResult(_map(res)),
    );
  }

  void emit(String event, [dynamic data]) => _socket?.emit(event, data);

  void leaveRoom() {
    emit('room:leave');
    clearRoomCache();
  }

  void closeRoom() {
    emit('room:close');
    clearRoomCache();
  }

  void cancelJoin() => emit('room:cancel_join');
  void approve(String id) => emit('room:approve_join', <String, dynamic>{'id': id});
  void reject(String id) => emit('room:reject_join', <String, dynamic>{'id': id});
  void kick(String id) => emit('room:kick', <String, dynamic>{'id': id});
  void muteUser(String id, bool muted) =>
      emit('room:mute_user', <String, dynamic>{'id': id, 'muted': muted});
  void setChatLocked(bool locked) =>
      emit('room:set_chat_locked', <String, dynamic>{'locked': locked});
  void setOptions({bool? requireApproval, bool? hostOnlyControl}) =>
      emit('room:set_options', <String, dynamic>{
        if (requireApproval != null) 'requireApproval': requireApproval,
        if (hostOnlyControl != null) 'hostOnlyControl': hostOnlyControl,
      });

  void setMedia({required String kind, String name = '', int size = 0, String url = ''}) =>
      emit('media:set',
          <String, dynamic>{'kind': kind, 'name': name, 'size': size, 'url': url});

  void pushSync({required bool playing, required double position, double rate = 1}) =>
      emit('sync:state',
          <String, dynamic>{'playing': playing, 'position': position, 'rate': rate});

  void buffering(bool v) => emit('sync:buffer', <String, dynamic>{'buffering': v});
  void countdown([int seconds = 3]) =>
      emit('room:countdown', <String, dynamic>{'seconds': seconds});

  void sendChat(String text) => emit('chat:message', <String, dynamic>{'text': text});
  void sendReaction(String emoji) =>
      emit('chat:reaction', <String, dynamic>{'emoji': emoji});

  void sendVoiceNote({
    required Uint8List bytes,
    required String mime,
    required int durationSec,
  }) =>
      emit('chat:voice', <String, dynamic>{
        'audioBase64': base64Encode(bytes),
        'audioMime': mime,
        'durationSec': durationSec,
      });

  /// Continuous native voice. socket.to() on the server guarantees no echo.
  void sendPtt(Uint8List wav, {String mime = 'audio/wav'}) =>
      emit('voice:ptt', <String, dynamic>{'mime': mime, 'data': base64Encode(wav)});

  void voiceJoin() => emit('voice:join');
  void voiceLeave() => emit('voice:leave');

  void uploadSubtitle(String name, String content) =>
      emit('subtitle:upload', <String, dynamic>{'name': name, 'content': content});
  void subtitleOffset(int ms) =>
      emit('subtitle:offset', <String, dynamic>{'offsetMs': ms});

  void createPoll(String q, List<String> options) =>
      emit('poll:create', <String, dynamic>{'question': q, 'options': options});
  void votePoll(int index) => emit('poll:vote', <String, dynamic>{'optionIndex': index});
  void closePoll() => emit('poll:close');

  void dispose() {
    _calibrationTimer?.cancel();
    _calibrationTimer = null;
    _history.clear();
    _lastState = null;
    _socket?.dispose();
    _socket = null;
    _state.close();
    _chat.close();
    _syncUpdate.close();
    _events.close();
    _voicePtt.close();
  }
}