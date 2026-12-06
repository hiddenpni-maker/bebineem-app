import 'package:bebineem/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ChatMessageModel history semantics', () {
    test('plain history text is NOT treated as a voice note', () {
      final ChatMessageModel m = ChatMessageModel.fromJson(
        <String, dynamic>{'id': '1', 'senderId': 'a', 'name': 'رضا', 'text': 'سلام'},
        isHistory: true,
      );
      expect(m.isHistory, isTrue);
      expect(m.isVoiceNote, isFalse);
      expect(m.isArchivedVoice, isFalse);
      expect(m.text, 'سلام');
    });

    test('history voice note without base64 is archived, not playable', () {
      final ChatMessageModel m = ChatMessageModel.fromJson(
        <String, dynamic>{
          'id': '2',
          'senderId': 'b',
          'name': 'علی',
          'voiceNote': true,
          'audioMime': 'audio/mp4',
          'durationSec': 7,
        },
        isHistory: true,
      );
      expect(m.isVoiceNote, isTrue);
      expect(m.isPlayableVoice, isFalse);
      expect(m.isArchivedVoice, isTrue);
      expect(m.durationSec, 7);
    });

    test('voiceNote flag alone is enough when the server drops audioMime', () {
      final ChatMessageModel m = ChatMessageModel.fromJson(
          <String, dynamic>{'id': '3', 'senderId': 'c', 'name': 'x', 'voiceNote': true});
      expect(m.isVoiceNote, isTrue);
      expect(m.isArchivedVoice, isTrue);
    });

    test('live voice note with base64 is playable', () {
      final ChatMessageModel m = ChatMessageModel.fromJson(<String, dynamic>{
        'id': '4',
        'senderId': 'd',
        'name': 'y',
        'audioMime': 'audio/mp4',
        'audioBase64': 'AAAA',
        'durationSec': 3,
      });
      expect(m.isPlayableVoice, isTrue);
      expect(m.isArchivedVoice, isFalse);
    });

    test('copyWith preserves every field', () {
      const ChatMessageModel m = ChatMessageModel(
        id: '5',
        senderId: 'e',
        name: 'z',
        audioBase64: 'BBBB',
        audioMime: 'audio/webm',
        durationSec: 11,
        ts: 123,
        isHistory: true,
        isVoiceNote: true,
      );
      final ChatMessageModel c = m.copyWith(name: 'w');
      expect(c.name, 'w');
      expect(c.audioBase64, 'BBBB');
      expect(c.audioMime, 'audio/webm');
      expect(c.durationSec, 11);
      expect(c.ts, 123);
      expect(c.isHistory, isTrue);
      expect(c.isVoiceNote, isTrue);
    });
  });

  group('RoomStateModel parsing and integrity', () {
    final Map<String, dynamic> raw = <String, dynamic>{
      'code': 'ABC234',
      'hostId': 'host1',
      'requireApproval': true,
      'hostOnlyControl': true,
      'chatLocked': true,
      'media': <String, dynamic>{'kind': 'url', 'name': 'film', 'url': 'https://x/y.mp4'},
      'playback': <String, dynamic>{'playing': true, 'position': 12.5, 'rate': 1.0},
      'participants': <dynamic>[
        <String, dynamic>{'id': 'host1', 'name': 'میزبان', 'isHost': true},
        <String, dynamic>{'id': 'u2', 'name': 'مهمان', 'isMutedByHost': true},
      ],
      'pendingRequests': <dynamic>[
        <String, dynamic>{'id': 'u3', 'name': 'تازه‌وارد'},
      ],
      'voiceParticipants': <dynamic>['u2'],
      'subtitle': <String, dynamic>{
        'name': 's.srt',
        'content': '1\n00:00:01,000 --> 00:00:02,000\nمتن\n'
      },
      'subtitleOffsetMs': 250,
      'sharerId': 'host1',
      'serverTime': 999,
    };

    test('parses all moderation and voice fields', () {
      final RoomStateModel s = RoomStateModel.fromJson(raw);
      expect(s.code, 'ABC234');
      expect(s.requireApproval, isTrue);
      expect(s.hostOnlyControl, isTrue);
      expect(s.chatLocked, isTrue);
      expect(s.pendingRequests.length, 1);
      expect(s.pendingRequests.first.name, 'تازه‌وارد');
      expect(s.voiceParticipants, contains('u2'));
      expect(s.subtitleOffsetMs, 250);
      expect(s.sharerId, 'host1');
      expect(s.media?.url, 'https://x/y.mp4');
      expect(s.playback.position, 12.5);
    });

    test('inVoice is derived onto participants', () {
      final RoomStateModel s = RoomStateModel.fromJson(raw);
      expect(s.participants.firstWhere((ParticipantModel p) => p.id == 'u2').inVoice,
          isTrue);
      expect(s.participants.firstWhere((ParticipantModel p) => p.id == 'host1').inVoice,
          isFalse);
    });

    test('host, control and mute helpers', () {
      final RoomStateModel s = RoomStateModel.fromJson(raw);
      expect(s.isHost('host1'), isTrue);
      expect(s.isHost('u2'), isFalse);
      expect(s.canControl('host1'), isTrue);
      expect(s.canControl('u2'), isFalse);
      expect(s.isMuted('u2'), isTrue);
      expect(s.isMuted('host1'), isFalse);
    });

    test('copyWith preserves every field', () {
      final RoomStateModel s = RoomStateModel.fromJson(raw);
      final RoomStateModel c = s.copyWith(chatLocked: false);
      expect(c.chatLocked, isFalse);
      expect(c.requireApproval, isTrue);
      expect(c.hostOnlyControl, isTrue);
      expect(c.pendingRequests.length, 1);
      expect(c.voiceParticipants, contains('u2'));
      expect(c.subtitleOffsetMs, 250);
      expect(c.sharerId, 'host1');
      expect(c.participants.length, 2);
      expect(c.media?.name, 'film');
    });

    test('empty json never throws and gives safe defaults', () {
      final RoomStateModel s = RoomStateModel.fromJson(<String, dynamic>{});
      expect(s.code, '');
      expect(s.participants, isEmpty);
      expect(s.media, isNull);
      expect(s.playback.playing, isFalse);
      expect(s.canControl('anyone'), isTrue);
    });

    test('ParticipantModel copyWith keeps isMutedByHost', () {
      const ParticipantModel p =
          ParticipantModel(id: 'a', name: 'n', isMutedByHost: true, inVoice: true);
      final ParticipantModel c = p.copyWith(name: 'm');
      expect(c.isMutedByHost, isTrue);
      expect(c.inVoice, isTrue);
    });
  });
}