enum MediaMode { none, local, url }

Map<String, dynamic> _asMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return const {};
}

class MediaSourceModel {
  final MediaMode mode;
  final String title;
  final String? url;
  final double? durationSec;

  const MediaSourceModel({
    required this.mode,
    required this.title,
    this.url,
    this.durationSec,
  });

  factory MediaSourceModel.fromJson(Map<String, dynamic> json) {
    final modeStr = json['mode'] as String? ?? 'none';
    final mode = switch (modeStr) {
      'local' => MediaMode.local,
      'url' => MediaMode.url,
      _ => MediaMode.none,
    };
    return MediaSourceModel(
      mode: mode,
      title: json['title'] as String? ?? '',
      url: json['url'] as String?,
      durationSec: (json['durationSec'] as num?)?.toDouble(),
    );
  }
}

class PlaybackStateModel {
  final bool isPlaying;
  final double positionSec;
  final int updatedAtMs;
  final bool pausedForBuffer;
  final String? bufferingUserName;

  const PlaybackStateModel({
    required this.isPlaying,
    required this.positionSec,
    required this.updatedAtMs,
    this.pausedForBuffer = false,
    this.bufferingUserName,
  });

  factory PlaybackStateModel.fromJson(Map<String, dynamic> json) {
    return PlaybackStateModel(
      isPlaying: json['isPlaying'] as bool? ?? false,
      positionSec: (json['positionSec'] as num?)?.toDouble() ?? 0.0,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
      pausedForBuffer: json['pausedForBuffer'] as bool? ?? false,
      bufferingUserName: json['bufferingUserName'] as String?,
    );
  }
}

class SubtitleModel {
  final String fileName;
  final String content;
  final double offsetSec;
  final int updatedAtMs;

  const SubtitleModel({
    required this.fileName,
    required this.content,
    required this.offsetSec,
    required this.updatedAtMs,
  });

  SubtitleModel copyWith({double? offsetSec}) {
    return SubtitleModel(
      fileName: fileName,
      content: content,
      offsetSec: offsetSec ?? this.offsetSec,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  factory SubtitleModel.fromJson(Map<String, dynamic> json) {
    return SubtitleModel(
      fileName: json['fileName'] as String? ?? 'subtitle.srt',
      content: json['content'] as String? ?? '',
      offsetSec: (json['offsetSec'] as num?)?.toDouble() ?? 0.0,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
    );
  }
}

class ParticipantModel {
  final String id;
  final String name;
  final bool isHost;
  final bool isBuffering;
  final bool isMutedByHost;
  final double? localDurationSec;
  final bool durationMismatch;

  const ParticipantModel({
    required this.id,
    required this.name,
    required this.isHost,
    required this.isBuffering,
    this.isMutedByHost = false,
    this.localDurationSec,
    required this.durationMismatch,
  });

  factory ParticipantModel.fromJson(Map<String, dynamic> json) {
    return ParticipantModel(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'کاربر',
      isHost: json['isHost'] as bool? ?? false,
      isBuffering: json['isBuffering'] as bool? ?? false,
      isMutedByHost: json['isMutedByHost'] as bool? ?? false,
      localDurationSec: (json['localDurationSec'] as num?)?.toDouble(),
      durationMismatch: json['durationMismatch'] as bool? ?? false,
    );
  }
}

class ChatMessageModel {
  final String id;
  final String senderId;
  final String senderName;
  final String text;
  final int sentAtMs;
  final String? audioBase64;
  final String? audioMime;
  final int? durationSec;

  const ChatMessageModel({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.text,
    required this.sentAtMs,
    this.audioBase64,
    this.audioMime,
    this.durationSec,
  });

  factory ChatMessageModel.fromJson(Map<String, dynamic> json) {
    return ChatMessageModel(
      id: json['id'] as String? ?? '',
      senderId: json['senderId'] as String? ?? '',
      senderName: json['senderName'] as String? ?? 'کاربر',
      text: json['text'] as String? ?? '',
      sentAtMs: (json['sentAtMs'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
      audioBase64: json['audioBase64'] as String?,
      audioMime: json['audioMime'] as String?,
      durationSec: (json['durationSec'] as num?)?.toInt(),
    );
  }
}

class FloatingReactionModel {
  final String id;
  final String emoji;
  final String senderName;
  final int sentAtMs;

  const FloatingReactionModel({
    required this.id,
    required this.emoji,
    required this.senderName,
    required this.sentAtMs,
  });

  factory FloatingReactionModel.fromJson(Map<String, dynamic> json) {
    return FloatingReactionModel(
      id: json['id'] as String? ?? '',
      emoji: json['emoji'] as String? ?? '😂',
      senderName: json['senderName'] as String? ?? 'کاربر',
      sentAtMs: (json['sentAtMs'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
    );
  }
}

class QueueItemModel {
  final String id;
  final String title;
  final String url;
  final String addedBy;
  final int addedAtMs;

  const QueueItemModel({
    required this.id,
    required this.title,
    required this.url,
    required this.addedBy,
    required this.addedAtMs,
  });

  factory QueueItemModel.fromJson(Map<String, dynamic> json) {
    return QueueItemModel(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? 'فیلم',
      url: json['url'] as String? ?? '',
      addedBy: json['addedBy'] as String? ?? 'کاربر',
      addedAtMs: (json['addedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class PollOptionModel {
  final String id;
  final String text;
  final List<String> voterIds;

  const PollOptionModel({
    required this.id,
    required this.text,
    required this.voterIds,
  });

  factory PollOptionModel.fromJson(Map<String, dynamic> json) {
    return PollOptionModel(
      id: json['id'] as String? ?? '',
      text: json['text'] as String? ?? '',
      voterIds: ((json['voterIds'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList(),
    );
  }
}

class RoomPollModel {
  final String id;
  final String question;
  final String createdBy;
  final List<PollOptionModel> options;
  final bool isOpen;
  final int createdAtMs;

  const RoomPollModel({
    required this.id,
    required this.question,
    required this.createdBy,
    required this.options,
    required this.isOpen,
    required this.createdAtMs,
  });

  int get totalVotes =>
      options.fold<int>(0, (sum, o) => sum + o.voterIds.length);

  factory RoomPollModel.fromJson(Map<String, dynamic> json) {
    return RoomPollModel(
      id: json['id'] as String? ?? '',
      question: json['question'] as String? ?? '',
      createdBy: json['createdBy'] as String? ?? 'کاربر',
      options: ((json['options'] as List<dynamic>?) ?? const [])
          .map((e) => PollOptionModel.fromJson(_asMap(e)))
          .toList(),
      isOpen: json['isOpen'] as bool? ?? true,
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class CountdownEventModel {
  final int seconds;
  final String actorName;

  const CountdownEventModel({
    required this.seconds,
    required this.actorName,
  });

  factory CountdownEventModel.fromJson(Map<String, dynamic> json) {
    return CountdownEventModel(
      seconds: (json['seconds'] as num?)?.toInt() ?? 3,
      actorName: json['actorName'] as String? ?? 'میزبان',
    );
  }
}

class TypingEventModel {
  final String senderId;
  final String senderName;
  final bool isTyping;

  const TypingEventModel({
    required this.senderId,
    required this.senderName,
    required this.isTyping,
  });

  factory TypingEventModel.fromJson(Map<String, dynamic> json) {
    return TypingEventModel(
      senderId: json['senderId'] as String? ?? '',
      senderName: json['senderName'] as String? ?? '',
      isTyping: json['isTyping'] as bool? ?? false,
    );
  }
}


class PendingJoinRequestModel {
  final String id;
  final String name;
  final int requestedAtMs;

  const PendingJoinRequestModel({
    required this.id,
    required this.name,
    required this.requestedAtMs,
  });

  factory PendingJoinRequestModel.fromJson(Map<String, dynamic> json) {
    return PendingJoinRequestModel(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'مهمان',
      requestedAtMs: (json['requestedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class VoiceParticipantModel {
  final String id;
  final String name;
  final bool muted;

  const VoiceParticipantModel({
    required this.id,
    required this.name,
    required this.muted,
  });

  factory VoiceParticipantModel.fromJson(Map<String, dynamic> json) {
    return VoiceParticipantModel(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'کاربر',
      muted: (json['muted'] as bool?) ?? false,
    );
  }
}

class VoicePttEventModel {
  final String id;
  final String senderId;
  final String senderName;
  final String audioBase64;
  final String audioMime;
  final int durationSec;

  const VoicePttEventModel({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.audioBase64,
    required this.audioMime,
    required this.durationSec,
  });

  factory VoicePttEventModel.fromJson(Map<String, dynamic> json) {
    return VoicePttEventModel(
      id: (json['id'] as String?) ?? '',
      senderId: (json['senderId'] as String?) ?? '',
      senderName: (json['senderName'] as String?) ?? 'کاربر',
      audioBase64: (json['audioBase64'] as String?) ?? '',
      audioMime: (json['audioMime'] as String?) ?? 'audio/mp4',
      durationSec: (json['durationSec'] as num?)?.toInt() ?? 1,
    );
  }
}

class JoinRoomResult {
  final bool ok;
  final bool pending;
  final String? error;
  const JoinRoomResult({required this.ok, this.pending = false, this.error});
}

class RoomStateModel {
  final String code;
  final String hostId;
  final bool hostOnlyControl;
  final bool requireApproval;
  final bool chatLocked;
  final MediaSourceModel media;
  final PlaybackStateModel playback;
  final SubtitleModel? subtitle;
  final List<ParticipantModel> participants;
  final List<PendingJoinRequestModel> pendingRequests;
  final List<VoiceParticipantModel> voiceParticipants;
  final List<ChatMessageModel> recentMessages;
  final List<QueueItemModel> queue;
  final RoomPollModel? poll;

  const RoomStateModel({
    required this.code,
    required this.hostId,
    required this.hostOnlyControl,
    this.requireApproval = false,
    this.chatLocked = false,
    required this.media,
    required this.playback,
    required this.subtitle,
    required this.participants,
    this.pendingRequests = const [],
    this.voiceParticipants = const [],
    required this.recentMessages,
    this.queue = const [],
    this.poll,
  });

  RoomStateModel copyWith({
    PlaybackStateModel? playback,
    SubtitleModel? subtitle,
    List<ChatMessageModel>? recentMessages,
    List<QueueItemModel>? queue,
    RoomPollModel? poll,
  }) {
    return RoomStateModel(
      code: code,
      hostId: hostId,
      hostOnlyControl: hostOnlyControl,
      requireApproval: requireApproval,
      chatLocked: chatLocked,
      media: media,
      playback: playback ?? this.playback,
      subtitle: subtitle ?? this.subtitle,
      participants: participants,
      pendingRequests: pendingRequests,
      voiceParticipants: voiceParticipants,
      recentMessages: recentMessages ?? this.recentMessages,
      queue: queue ?? this.queue,
      poll: poll ?? this.poll,
    );
  }

  factory RoomStateModel.fromJson(Map<String, dynamic> json) {
    return RoomStateModel(
      code: json['code'] as String? ?? '',
      hostId: json['hostId'] as String? ?? '',
      hostOnlyControl: json['hostOnlyControl'] as bool? ?? false,
      requireApproval: json['requireApproval'] as bool? ?? false,
      chatLocked: json['chatLocked'] as bool? ?? false,
      media: MediaSourceModel.fromJson(_asMap(json['media'])),
      playback: PlaybackStateModel.fromJson(_asMap(json['playback'])),
      subtitle: json['subtitle'] != null
          ? SubtitleModel.fromJson(_asMap(json['subtitle']))
          : null,
      participants: ((json['participants'] as List<dynamic>?) ?? const [])
          .map((e) => ParticipantModel.fromJson(_asMap(e)))
          .toList(),
      pendingRequests: ((json['pendingRequests'] as List<dynamic>?) ?? const [])
          .map((e) => PendingJoinRequestModel.fromJson(_asMap(e)))
          .toList(),
      voiceParticipants: ((json['voiceParticipants'] as List<dynamic>?) ?? const [])
          .map((e) => VoiceParticipantModel.fromJson(_asMap(e)))
          .toList(),
      recentMessages: ((json['recentMessages'] as List<dynamic>?) ?? const [])
          .map((e) => ChatMessageModel.fromJson(_asMap(e)))
          .toList(),
      queue: ((json['queue'] as List<dynamic>?) ?? const [])
          .map((e) => QueueItemModel.fromJson(_asMap(e)))
          .toList(),
      poll: json['poll'] != null
          ? RoomPollModel.fromJson(_asMap(json['poll']))
          : null,
    );
  }
}
