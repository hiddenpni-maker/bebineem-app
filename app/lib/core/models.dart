int _asInt(dynamic v, [int d = 0]) =>
    v is int ? v : (v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? d);
double _asDouble(dynamic v, [double d = 0]) =>
    v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? d;
bool _asBool(dynamic v, [bool d = false]) => v is bool ? v : d;
String _asStr(dynamic v, [String d = '']) => v is String ? v : (v == null ? d : '$v');

class ParticipantModel {
  const ParticipantModel({
    required this.id,
    required this.name,
    this.isHost = false,
    this.isMutedByHost = false,
    this.inVoice = false,
  });

  final String id;
  final String name;
  final bool isHost;
  final bool isMutedByHost;
  final bool inVoice;

  factory ParticipantModel.fromJson(Map<String, dynamic> j) => ParticipantModel(
        id: _asStr(j['id']),
        name: _asStr(j['name'], 'مهمان'),
        isHost: _asBool(j['isHost']),
        isMutedByHost: _asBool(j['isMutedByHost']),
        inVoice: _asBool(j['inVoice']),
      );

  ParticipantModel copyWith({
    String? id,
    String? name,
    bool? isHost,
    bool? isMutedByHost,
    bool? inVoice,
  }) =>
      ParticipantModel(
        id: id ?? this.id,
        name: name ?? this.name,
        isHost: isHost ?? this.isHost,
        isMutedByHost: isMutedByHost ?? this.isMutedByHost,
        inVoice: inVoice ?? this.inVoice,
      );
}

class ChatMessageModel {
  const ChatMessageModel({
    required this.id,
    required this.senderId,
    required this.name,
    this.text = '',
    this.audioBase64,
    this.audioMime,
    this.durationSec = 0,
    this.ts = 0,
    this.isSystem = false,
    this.isHistory = false,
    this.isVoiceNote = false,
  });

  final String id;
  final String senderId;
  final String name;
  final String text;
  final String? audioBase64;
  final String? audioMime;
  final int durationSec;
  final int ts;
  final bool isSystem;
  final bool isHistory;
  final bool isVoiceNote;

  bool get isPlayableVoice => isVoiceNote && (audioBase64 ?? '').isNotEmpty;

  /// Voice note sent before we joined: show a label, not a player.
  bool get isArchivedVoice => isVoiceNote && !isPlayableVoice;

  factory ChatMessageModel.fromJson(Map<String, dynamic> j, {bool isHistory = false}) {
    final String? mime = j['audioMime'] is String ? j['audioMime'] as String : null;
    return ChatMessageModel(
      id: _asStr(j['id'], '${DateTime.now().microsecondsSinceEpoch}'),
      senderId: _asStr(j['senderId']),
      name: _asStr(j['name'], 'مهمان'),
      text: _asStr(j['text']),
      audioBase64: j['audioBase64'] is String ? j['audioBase64'] as String : null,
      audioMime: mime,
      durationSec: _asInt(j['durationSec']),
      ts: _asInt(j['ts'], DateTime.now().millisecondsSinceEpoch),
      isSystem: _asBool(j['isSystem']),
      isHistory: isHistory,
      isVoiceNote: _asBool(j['voiceNote']) || (mime ?? '').isNotEmpty,
    );
  }

  factory ChatMessageModel.system(String body) => ChatMessageModel(
        id: 'sys-${DateTime.now().microsecondsSinceEpoch}',
        senderId: '',
        name: '',
        text: body,
        ts: DateTime.now().millisecondsSinceEpoch,
        isSystem: true,
      );

  ChatMessageModel copyWith({
    String? id,
    String? senderId,
    String? name,
    String? text,
    String? audioBase64,
    String? audioMime,
    int? durationSec,
    int? ts,
    bool? isSystem,
    bool? isHistory,
    bool? isVoiceNote,
  }) =>
      ChatMessageModel(
        id: id ?? this.id,
        senderId: senderId ?? this.senderId,
        name: name ?? this.name,
        text: text ?? this.text,
        audioBase64: audioBase64 ?? this.audioBase64,
        audioMime: audioMime ?? this.audioMime,
        durationSec: durationSec ?? this.durationSec,
        ts: ts ?? this.ts,
        isSystem: isSystem ?? this.isSystem,
        isHistory: isHistory ?? this.isHistory,
        isVoiceNote: isVoiceNote ?? this.isVoiceNote,
      );
}

class MediaInfo {
  const MediaInfo({this.kind = 'local', this.name = '', this.size = 0, this.url = ''});
  final String kind;
  final String name;
  final int size;
  final String url;

  factory MediaInfo.fromJson(Map<String, dynamic> j) => MediaInfo(
        kind: _asStr(j['kind'], 'local'),
        name: _asStr(j['name']),
        size: _asInt(j['size']),
        url: _asStr(j['url']),
      );

  MediaInfo copyWith({String? kind, String? name, int? size, String? url}) => MediaInfo(
        kind: kind ?? this.kind,
        name: name ?? this.name,
        size: size ?? this.size,
        url: url ?? this.url,
      );
}

class PlaybackState {
  const PlaybackState({
    this.playing = false,
    this.position = 0,
    this.rate = 1,
    this.updatedAt = 0,
  });
  final bool playing;
  final double position;
  final double rate;
  final int updatedAt;

  factory PlaybackState.fromJson(Map<String, dynamic> j) => PlaybackState(
        playing: _asBool(j['playing']),
        position: _asDouble(j['position']),
        rate: _asDouble(j['rate'], 1),
        updatedAt: _asInt(j['updatedAt']),
      );

  PlaybackState copyWith({bool? playing, double? position, double? rate, int? updatedAt}) =>
      PlaybackState(
        playing: playing ?? this.playing,
        position: position ?? this.position,
        rate: rate ?? this.rate,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}

class PendingRequest {
  const PendingRequest(this.id, this.name);
  final String id;
  final String name;
}

class PollModel {
  const PollModel({
    required this.id,
    required this.question,
    required this.options,
    required this.counts,
    this.closed = false,
  });
  final String id;
  final String question;
  final List<String> options;
  final List<int> counts;
  final bool closed;

  factory PollModel.fromJson(Map<String, dynamic> j) => PollModel(
        id: _asStr(j['id']),
        question: _asStr(j['question']),
        options: (j['options'] as List<dynamic>? ?? <dynamic>[])
            .map((dynamic e) => _asStr(e))
            .toList(),
        counts: (j['counts'] as List<dynamic>? ?? <dynamic>[])
            .map((dynamic e) => _asInt(e))
            .toList(),
        closed: _asBool(j['closed']),
      );

  PollModel copyWith({
    String? id,
    String? question,
    List<String>? options,
    List<int>? counts,
    bool? closed,
  }) =>
      PollModel(
        id: id ?? this.id,
        question: question ?? this.question,
        options: options ?? this.options,
        counts: counts ?? this.counts,
        closed: closed ?? this.closed,
      );
}

class RoomStateModel {
  const RoomStateModel({
    this.code = '',
    this.hostId = '',
    this.requireApproval = false,
    this.hostOnlyControl = false,
    this.chatLocked = false,
    this.media,
    this.playback = const PlaybackState(),
    this.participants = const <ParticipantModel>[],
    this.pendingRequests = const <PendingRequest>[],
    this.voiceParticipants = const <String>[],
    this.queue = const <Map<String, dynamic>>[],
    this.poll,
    this.subtitleName = '',
    this.subtitleContent = '',
    this.subtitleOffsetMs = 0,
    this.sharerId = '',
    this.serverTime = 0,
  });

  final String code;
  final String hostId;
  final bool requireApproval;
  final bool hostOnlyControl;
  final bool chatLocked;
  final MediaInfo? media;
  final PlaybackState playback;
  final List<ParticipantModel> participants;
  final List<PendingRequest> pendingRequests;
  final List<String> voiceParticipants;
  final List<Map<String, dynamic>> queue;
  final PollModel? poll;
  final String subtitleName;
  final String subtitleContent;
  final int subtitleOffsetMs;
  final String sharerId;
  final int serverTime;

  bool isHost(String myId) => hostId.isNotEmpty && hostId == myId;
  bool canControl(String myId) => !hostOnlyControl || isHost(myId);
  bool isMuted(String myId) =>
      participants.any((ParticipantModel p) => p.id == myId && p.isMutedByHost);

  factory RoomStateModel.fromJson(Map<String, dynamic> j) {
    final List<String> voices = (j['voiceParticipants'] as List<dynamic>? ?? <dynamic>[])
        .map((dynamic e) => _asStr(e))
        .toList();
    final Map<String, dynamic>? sub =
        j['subtitle'] is Map ? Map<String, dynamic>.from(j['subtitle'] as Map) : null;
    return RoomStateModel(
      code: _asStr(j['code']),
      hostId: _asStr(j['hostId']),
      requireApproval: _asBool(j['requireApproval']),
      hostOnlyControl: _asBool(j['hostOnlyControl']),
      chatLocked: _asBool(j['chatLocked']),
      media: j['media'] is Map
          ? MediaInfo.fromJson(Map<String, dynamic>.from(j['media'] as Map))
          : null,
      playback: j['playback'] is Map
          ? PlaybackState.fromJson(Map<String, dynamic>.from(j['playback'] as Map))
          : const PlaybackState(),
      participants: (j['participants'] as List<dynamic>? ?? <dynamic>[])
          .map((dynamic e) =>
              ParticipantModel.fromJson(Map<String, dynamic>.from(e as Map)))
          .map((ParticipantModel p) => p.copyWith(inVoice: voices.contains(p.id)))
          .toList(),
      pendingRequests: (j['pendingRequests'] as List<dynamic>? ?? <dynamic>[])
          .map((dynamic e) => PendingRequest(
                _asStr((e as Map)['id']),
                _asStr(e['name'], 'مهمان'),
              ))
          .toList(),
      voiceParticipants: voices,
      queue: (j['queue'] as List<dynamic>? ?? <dynamic>[])
          .map((dynamic e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      poll: j['poll'] is Map
          ? PollModel.fromJson(Map<String, dynamic>.from(j['poll'] as Map))
          : null,
      subtitleName: _asStr(sub?['name']),
      subtitleContent: _asStr(sub?['content']),
      subtitleOffsetMs: _asInt(j['subtitleOffsetMs']),
      sharerId: _asStr(j['sharerId']),
      serverTime: _asInt(j['serverTime']),
    );
  }

  RoomStateModel copyWith({
    String? code,
    String? hostId,
    bool? requireApproval,
    bool? hostOnlyControl,
    bool? chatLocked,
    MediaInfo? media,
    PlaybackState? playback,
    List<ParticipantModel>? participants,
    List<PendingRequest>? pendingRequests,
    List<String>? voiceParticipants,
    List<Map<String, dynamic>>? queue,
    PollModel? poll,
    String? subtitleName,
    String? subtitleContent,
    int? subtitleOffsetMs,
    String? sharerId,
    int? serverTime,
  }) =>
      RoomStateModel(
        code: code ?? this.code,
        hostId: hostId ?? this.hostId,
        requireApproval: requireApproval ?? this.requireApproval,
        hostOnlyControl: hostOnlyControl ?? this.hostOnlyControl,
        chatLocked: chatLocked ?? this.chatLocked,
        media: media ?? this.media,
        playback: playback ?? this.playback,
        participants: participants ?? this.participants,
        pendingRequests: pendingRequests ?? this.pendingRequests,
        voiceParticipants: voiceParticipants ?? this.voiceParticipants,
        queue: queue ?? this.queue,
        poll: poll ?? this.poll,
        subtitleName: subtitleName ?? this.subtitleName,
        subtitleContent: subtitleContent ?? this.subtitleContent,
        subtitleOffsetMs: subtitleOffsetMs ?? this.subtitleOffsetMs,
        sharerId: sharerId ?? this.sharerId,
        serverTime: serverTime ?? this.serverTime,
      );
}