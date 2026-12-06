import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../models/room_models.dart';

class SocketService extends ChangeNotifier {
  static const String _prefServerUrl = 'bebineem_server_url';
  static const String _prefDisplayName = 'bebineem_display_name';
  static const String _prefRecentRooms = 'bebineem_recent_rooms';
  static const String defaultServerUrl =
      'https://bebineem-production.up.railway.app';

  io.Socket? _socket;
  String _serverUrl = defaultServerUrl;
  List<String> _fallbackServers = const [];
  String _displayName = '';
  List<String> _recentRooms = const [];
  bool _isConnected = false;
  bool _isConnecting = false;
  String? _lastError;
  RoomStateModel? _room;

  /// Estimated offset in ms: `serverTimeMs - clientTimeMs`.
  int _clockOffsetMs = 0;

  final StreamController<PlaybackStateModel> _playbackUpdates =
      StreamController<PlaybackStateModel>.broadcast();
  final StreamController<SubtitleModel> _subtitleUpdates =
      StreamController<SubtitleModel>.broadcast();
  final StreamController<FloatingReactionModel> _reactionUpdates =
      StreamController<FloatingReactionModel>.broadcast();
  final StreamController<CountdownEventModel> _countdownUpdates =
      StreamController<CountdownEventModel>.broadcast();
  final StreamController<TypingEventModel> _typingUpdates =
      StreamController<TypingEventModel>.broadcast();
  final StreamController<String> _errorMessages =
      StreamController<String>.broadcast();
  final StreamController<String> _roomClosedController =
      StreamController<String>.broadcast();
  final StreamController<RoomStateModel> _joinApprovedController =
      StreamController<RoomStateModel>.broadcast();
  final StreamController<String> _joinRejectedController =
      StreamController<String>.broadcast();
  final StreamController<PendingJoinRequestModel> _joinRequestController =
      StreamController<PendingJoinRequestModel>.broadcast();
  final StreamController<VoicePttEventModel> _voicePttController =
      StreamController<VoicePttEventModel>.broadcast();

  String get serverUrl => _serverUrl;
  List<String> get fallbackServers => _fallbackServers;
  String get displayName => _displayName;
  List<String> get recentRooms => _recentRooms;
  bool get isConnected => _isConnected;
  bool get isConnecting => _isConnecting;
  String? get lastError => _lastError;
  RoomStateModel? get room => _room;
  String? get socketId => _socket?.id;
  int get clockOffsetMs => _clockOffsetMs;

  int get estimatedServerNowMs =>
      DateTime.now().millisecondsSinceEpoch + _clockOffsetMs;

  bool get isHost =>
      _room != null && socketId != null && _room!.hostId == socketId;

  bool get isMutedByHost {
    if (_room == null || socketId == null) return false;
    for (final p in _room!.participants) {
      if (p.id == socketId) return p.isMutedByHost;
    }
    return false;
  }

  bool get canControl {
    if (_room == null) return false;
    if (!_room!.hostOnlyControl) return true;
    return isHost;
  }

  Stream<PlaybackStateModel> get playbackUpdates => _playbackUpdates.stream;
  Stream<SubtitleModel> get subtitleUpdates => _subtitleUpdates.stream;
  Stream<FloatingReactionModel> get reactionUpdates => _reactionUpdates.stream;
  Stream<CountdownEventModel> get countdownUpdates => _countdownUpdates.stream;
  Stream<TypingEventModel> get typingUpdates => _typingUpdates.stream;
  Stream<String> get errorMessages => _errorMessages.stream;
  Stream<String> get roomClosedEvents => _roomClosedController.stream;
  Stream<RoomStateModel> get joinApprovedEvents => _joinApprovedController.stream;
  Stream<String> get joinRejectedEvents => _joinRejectedController.stream;
  Stream<PendingJoinRequestModel> get joinRequestEvents => _joinRequestController.stream;
  Stream<VoicePttEventModel> get voicePttEvents => _voicePttController.stream;

  Future<void> loadSavedSettings() async {
    final prefs = await SharedPreferences.getInstance();
    _serverUrl = prefs.getString(_prefServerUrl) ?? defaultServerUrl;
    _displayName = prefs.getString(_prefDisplayName) ?? '';
    _recentRooms = prefs.getStringList(_prefRecentRooms) ?? const [];
    notifyListeners();
  }

  Future<void> _recordRecentRoom(String code) async {
    final cleaned = extractRoomCode(code);
    if (cleaned.length != 6) return;
    final next = [
      cleaned,
      ..._recentRooms.where((c) => c != cleaned),
    ].take(5).toList();
    _recentRooms = next;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_prefRecentRooms, next);
  }

  Future<void> applyRemoteServers({
    required String activeUrl,
    required List<String> fallbackList,
  }) async {
    _fallbackServers = fallbackList;
    if (_serverUrl == defaultServerUrl || fallbackList.contains(_serverUrl)) {
      _serverUrl = activeUrl;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefServerUrl, activeUrl);
    }
    notifyListeners();
  }

  Future<void> saveSettings({
    required String serverUrl,
    required String displayName,
  }) async {
    final cleanedUrl = serverUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final prefs = await SharedPreferences.getInstance();
    if (cleanedUrl.isNotEmpty) {
      _serverUrl = cleanedUrl;
      await prefs.setString(_prefServerUrl, cleanedUrl);
    }
    _displayName = displayName.trim();
    await prefs.setString(_prefDisplayName, _displayName);
    notifyListeners();
  }

  Future<bool> ensureConnected() async {
    if (_socket != null && _isConnected) {
      return true;
    }

    final candidates = <String>[
      _serverUrl,
      ..._fallbackServers.where((u) => u != _serverUrl),
    ];

    for (final candidate in candidates) {
      final ok = await _connectToUrl(candidate);
      if (ok) {
        _serverUrl = candidate;
        return true;
      }
    }
    return false;
  }

  Future<bool> _connectToUrl(String targetUrl) async {
    _disconnectInternal();
    _isConnecting = true;
    _lastError = null;
    notifyListeners();

    final completer = Completer<bool>();
    final socket = io.io(
      targetUrl,
      io.OptionBuilder()
          .setTransports(['websocket'])
          .disableAutoConnect()
          .enableReconnection()
          .setReconnectionAttempts(6)
          .setTimeout(6000)
          .build(),
    );

    _socket = socket;

    socket.onConnect((_) {
      _isConnected = true;
      _isConnecting = false;
      _lastError = null;
      _calibrateClock();

      // Seamlessly rejoin the active room if mobile OS briefly slept the socket.
      final activeCode = _room?.code;
      if (activeCode != null && activeCode.isNotEmpty) {
        socket.emitWithAck(
          'room:join',
          {'code': activeCode, 'name': _displayName},
          ack: (res) {
            if (res is Map<String, dynamic> && res['ok'] == true) {
              _room =
                  RoomStateModel.fromJson(res['room'] as Map<String, dynamic>);
              notifyListeners();
            }
          },
        );
      }

      notifyListeners();
      if (!completer.isCompleted) {
        completer.complete(true);
      }
    });

    socket.onConnectError((_) {
      _isConnected = false;
      _isConnecting = false;
      _lastError = 'اتصال به سرور برقرار نشد. آدرس سرور را بررسی کنید.';
      notifyListeners();
      if (!completer.isCompleted) {
        completer.complete(false);
      }
    });

    socket.onDisconnect((_) {
      _isConnected = false;
      notifyListeners();
    });

    _bindRoomListeners(socket);
    socket.connect();

    return completer.future.timeout(
      const Duration(seconds: 7),
      onTimeout: () {
        _isConnecting = false;
        _lastError = 'پاسخی از سرور دریافت نشد (Timeout).';
        notifyListeners();
        return false;
      },
    );
  }

  void _bindRoomListeners(io.Socket socket) {
    socket.on('room:updated', (data) {
      if (data is Map) {
        _room = RoomStateModel.fromJson(Map<String, dynamic>.from(data));
        _playbackUpdates.add(_room!.playback);
        if (_room!.subtitle != null) {
          _subtitleUpdates.add(_room!.subtitle!);
        }
        notifyListeners();
      }
    });

    socket.on('sync:update', (data) {
      if (data is Map && _room != null) {
        final playbackRaw = data['playback'];
        final playbackJson = playbackRaw is Map ? Map<String, dynamic>.from(playbackRaw) : null;
        if (playbackJson != null) {
          final playback = PlaybackStateModel.fromJson(playbackJson);
          _room = _room!.copyWith(playback: playback);
          _playbackUpdates.add(playback);
          notifyListeners();
        }
      }
    });

    socket.on('subtitle:broadcast', (data) {
      if (data is Map && _room != null) {
        final subtitle = SubtitleModel.fromJson(Map<String, dynamic>.from(data));
        _room = _room!.copyWith(subtitle: subtitle);
        _subtitleUpdates.add(subtitle);
        notifyListeners();
      }
    });

    socket.on('subtitle:offset_updated', (data) {
      if (data is Map && _room?.subtitle != null) {
        final offset = (data['offsetSec'] as num?)?.toDouble() ?? 0.0;
        final updated = _room!.subtitle!.copyWith(offsetSec: offset);
        _room = _room!.copyWith(subtitle: updated);
        _subtitleUpdates.add(updated);
        notifyListeners();
      }
    });

    socket.on('chat:message', (data) {
      if (data is Map && _room != null) {
        final msg = ChatMessageModel.fromJson(Map<String, dynamic>.from(data));
        final merged = [..._room!.recentMessages, msg];
        final nextMessages = merged.length > 60 ? merged.sublist(merged.length - 60) : merged;
        _room = _room!.copyWith(recentMessages: nextMessages);
        notifyListeners();
      }
    });

    socket.on('chat:reaction', (data) {
      if (data is Map) {
        _reactionUpdates.add(FloatingReactionModel.fromJson(Map<String, dynamic>.from(data)));
      }
    });

    socket.on('chat:typing', (data) {
      if (data is Map) {
        _typingUpdates.add(TypingEventModel.fromJson(Map<String, dynamic>.from(data)));
      }
    });

    socket.on('room:countdown', (data) {
      if (data is Map) {
        _countdownUpdates.add(CountdownEventModel.fromJson(Map<String, dynamic>.from(data)));
      }
    });

    socket.on('room:closed', (data) {
      final map = data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
      final reason = (map['reason'] as String?) ?? 'اتاق توسط میزبان بسته شد.';
      _room = null;
      notifyListeners();
      _roomClosedController.add(reason);
    });

    socket.on('room:join_request', (data) {
      if (data is Map) {
        _joinRequestController.add(
          PendingJoinRequestModel.fromJson(Map<String, dynamic>.from(data)),
        );
      }
    });

    socket.on('room:join_approved', (data) {
      if (data is Map && data['room'] is Map) {
        final r = RoomStateModel.fromJson(Map<String, dynamic>.from(data['room'] as Map));
        _room = r;
        _recordRecentRoom(r.code);
        notifyListeners();
        _joinApprovedController.add(r);
      }
    });

    socket.on('room:join_rejected', (data) {
      final map = data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
      final msg = (map['message'] as String?) ?? 'میزبان اجازه ورود نداد.';
      _joinRejectedController.add(msg);
    });

    socket.on('voice:ptt', (data) {
      if (data is Map) {
        final evt = VoicePttEventModel.fromJson(Map<String, dynamic>.from(data));
        if (evt.audioBase64.isNotEmpty && evt.senderId != socketId) {
          _voicePttController.add(evt);
        }
      }
    });

    socket.on('room:error', (data) {
      if (data is Map) {
        final msg = data['message'] as String? ?? 'خطایی رخ داد.';
        _errorMessages.add(msg);
      }
    });
  }

  void _calibrateClock() {
    final socket = _socket;
    if (socket == null || !_isConnected) return;
    final t0 = DateTime.now().millisecondsSinceEpoch;
    socket.emitWithAck('time:ping', {'clientTimeMs': t0}, ack: (res) {
      if (res is Map<String, dynamic>) {
        final t1 = DateTime.now().millisecondsSinceEpoch;
        final serverTime = (res['serverTimeMs'] as num?)?.toInt();
        if (serverTime != null) {
          final rtt = t1 - t0;
          _clockOffsetMs = serverTime - (t0 + (rtt ~/ 2));
        }
      }
    });
  }

  Future<String?> createRoom({required String name}) async {
    await saveSettings(serverUrl: _serverUrl, displayName: name);
    final connected = await ensureConnected();
    if (!connected) {
      return _lastError ?? 'اتصال به سرور ممکن نیست.';
    }

    final completer = Completer<String?>();
    _socket!.emitWithAck('room:create', {'name': name}, ack: (res) {
      if (completer.isCompleted) return;
      if (res is Map<String, dynamic> && res['ok'] == true) {
        _room = RoomStateModel.fromJson(res['room'] as Map<String, dynamic>);
        _recordRecentRoom(_room!.code);
        notifyListeners();
        completer.complete(null);
      } else {
        completer.complete('ساخت اتاق با خطا مواجه شد.');
      }
    });
    return completer.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => 'پاسخی از سرور دریافت نشد. دوباره تلاش کن.',
    );
  }

  Future<String?> joinRoom({
    required String code,
    required String name,
  }) async {
    await saveSettings(serverUrl: _serverUrl, displayName: name);
    final connected = await ensureConnected();
    if (!connected) {
      return _lastError ?? 'اتصال به سرور ممکن نیست.';
    }

    final normalizedCode = extractRoomCode(code);
    if (normalizedCode.length != 6) {
      return 'کد اتاق باید دقیقاً ۶ کاراکتر باشد.';
    }

    final completer = Completer<String?>();
    _socket!.emitWithAck(
      'room:join',
      {'code': normalizedCode, 'name': name},
      ack: (res) {
        if (completer.isCompleted) return;
        if (res is Map<String, dynamic> && res['ok'] == true) {
          _room = RoomStateModel.fromJson(res['room'] as Map<String, dynamic>);
          _recordRecentRoom(_room!.code);
          notifyListeners();
          completer.complete(null);
        } else {
          final error =
              (res is Map<String, dynamic> ? res['error'] as String? : null) ??
                  'ورود به اتاق انجام نشد.';
          completer.complete(error);
        }
      },
    );
    return completer.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => 'پاسخی از سرور دریافت نشد. دوباره تلاش کن.',
    );
  }

  /// Extracts a clean 6-character uppercase alphanumeric room code from raw
  /// codes, spaced text, invite messages, or `bebineem://room/ABC123` links.
  static String extractRoomCode(String input) {
    final linkMatch = RegExp(r'room/([A-Za-z0-9]{6})', caseSensitive: false)
        .firstMatch(input);
    if (linkMatch != null) {
      return linkMatch.group(1)!.toUpperCase();
    }
    final wordMatch = RegExp(r'\b([A-Za-z0-9]{6})\b').firstMatch(input);
    if (wordMatch != null) {
      return wordMatch.group(1)!.toUpperCase();
    }
    final stripped = input.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
    return stripped.length > 6 ? stripped.substring(0, 6) : stripped;
  }

  Future<JoinRoomResult> joinRoomWithStatus({
    required String code,
    required String displayName,
  }) async {
    final socket = _socket;
    if (socket == null || !socket.connected) {
      return const JoinRoomResult(ok: false, error: 'اتصال به سرور برقرار نیست.');
    }
    final completer = Completer<JoinRoomResult>();
    socket.emitWithAck(
      'room:join',
      {'code': code, 'name': displayName},
      ack: (dynamic response) {
        if (response is Map) {
          final map = Map<String, dynamic>.from(response);
          if (map['ok'] == true && map['pending'] == true) {
            completer.complete(const JoinRoomResult(ok: true, pending: true));
            return;
          }
          if (map['ok'] == true && map['room'] is Map) {
            _room = RoomStateModel.fromJson(Map<String, dynamic>.from(map['room'] as Map));
            _recordRecentRoom(_room!.code);
            notifyListeners();
            completer.complete(const JoinRoomResult(ok: true));
            return;
          }
          completer.complete(JoinRoomResult(
            ok: false,
            error: (map['error'] as String?) ?? 'اتاق پیدا نشد.',
          ));
          return;
        }
        completer.complete(const JoinRoomResult(ok: false, error: 'پاسخ نامعتبر از سرور.'));
      },
    );
    return completer.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => const JoinRoomResult(ok: false, error: 'پاسخی از سرور دریافت نشد.'),
    );
  }

  void cancelJoinRequest() {
    _socket?.emit('room:cancel_join');
  }

  void setChatLocked(bool chatLocked) {
    _socket?.emit('room:set_chat_locked', {'chatLocked': chatLocked});
  }

  void setUserMutedByHost(String targetId, bool muted) {
    _socket?.emit('room:mute_user', {'targetId': targetId, 'muted': muted});
  }

  void sendVoiceMessage({
    required String audioBase64,
    required String audioMime,
    required int durationSec,
  }) {
    _socket?.emit('chat:voice', {
      'audioBase64': audioBase64,
      'audioMime': audioMime,
      'durationSec': durationSec,
    });
  }

  void sendVoicePtt({
    required String audioBase64,
    required String audioMime,
    required int durationSec,
  }) {
    _socket?.emit('voice:ptt', {
      'audioBase64': audioBase64,
      'audioMime': audioMime,
      'durationSec': durationSec,
    });
  }

  void setRequireApproval(bool requireApproval) {
    _socket?.emit('room:set_approval_mode', {'requireApproval': requireApproval});
  }

  void approveJoin(String targetId) {
    _socket?.emit('room:approve_join', {'targetId': targetId});
  }

  void rejectJoin(String targetId) {
    _socket?.emit('room:reject_join', {'targetId': targetId});
  }

  void kickParticipant(String targetId) {
    _socket?.emit('room:kick', {'targetId': targetId});
  }

  void closeRoom() {
    _socket?.emit('room:close');
    _room = null;
    notifyListeners();
  }

  void leaveRoom() {
    _socket?.emit('room:leave');
    _room = null;
    notifyListeners();
  }

  void setHostOnlyControl(bool hostOnly) {
    _socket?.emit('room:set_control_mode', {'hostOnlyControl': hostOnly});
  }

  void triggerCountdown({int seconds = 3}) {
    _socket?.emit('room:countdown', {'seconds': seconds});
  }

  void setLocalMedia({required String title, double? durationSec}) {
    _socket?.emit('media:set', {
      'mode': 'local',
      'title': title,
      if (durationSec != null) 'durationSec': durationSec,
    });
  }

  void setDirectUrlMedia({required String url, required String title}) {
    _socket?.emit('media:set', {
      'mode': 'url',
      'url': url,
      'title': title,
    });
  }

  void reportLocalDuration(double durationSec) {
    _socket?.emit('media:duration', {'durationSec': durationSec});
  }

  void sendPlaybackState({
    required bool isPlaying,
    required double positionSec,
  }) {
    _socket?.emit('sync:state', {
      'isPlaying': isPlaying,
      'positionSec': positionSec,
    });
  }

  void sendBufferingState(bool isBuffering) {
    _socket?.emit('sync:buffer', {'isBuffering': isBuffering});
  }

  void uploadSubtitle({
    required String fileName,
    required String cleanedUtf8Content,
  }) {
    _socket?.emit('subtitle:upload', {
      'fileName': fileName,
      'content': cleanedUtf8Content,
    });
  }

  void setSubtitleOffset(double offsetSec) {
    _socket?.emit('subtitle:offset', {'offsetSec': offsetSec});
  }

  void sendChatMessage(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    _socket?.emit('chat:send', {'text': trimmed});
  }

  void sendTyping(bool isTyping) {
    _socket?.emit('chat:typing', {'isTyping': isTyping});
  }

  void sendReaction(String emoji) {
    _socket?.emit('chat:reaction', {'emoji': emoji});
  }

  // --- Queue ---
  void addToQueue({required String url, required String title}) {
    _socket?.emit('queue:add', {'url': url, 'title': title});
  }

  void removeFromQueue(String id) {
    _socket?.emit('queue:remove', {'id': id});
  }

  void playNextFromQueue() {
    _socket?.emit('queue:play_next');
  }

  // --- Polls ---
  void createPoll({required String question, required List<String> options}) {
    _socket?.emit('poll:create', {'question': question, 'options': options});
  }

  void votePoll(String optionId) {
    _socket?.emit('poll:vote', {'optionId': optionId});
  }

  void closePoll() {
    _socket?.emit('poll:close');
  }

  void _disconnectInternal() {
    _socket?.dispose();
    _socket = null;
    _isConnected = false;
  }

  @override
  void dispose() {
    _disconnectInternal();
    _playbackUpdates.close();
    _subtitleUpdates.close();
    _reactionUpdates.close();
    _countdownUpdates.close();
    _typingUpdates.close();
    _errorMessages.close();
    _roomClosedController.close();
    _joinApprovedController.close();
    _joinRejectedController.close();
    _joinRequestController.close();
    _voicePttController.close();
    super.dispose();
  }
}
