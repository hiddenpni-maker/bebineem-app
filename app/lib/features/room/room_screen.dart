import 'dart:async';
import 'dart:convert';
import 'dart:collection';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/room_models.dart';
import '../../core/services/local_stream_server.dart';
import '../../core/services/socket_service.dart';
import '../../core/services/voice_wav_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/guide_dialog.dart';
import '../chat/chat_panel.dart';
import '../player/bebineem_player.dart';
import '../subtitle/persian_srt_fixer.dart';

class RoomScreen extends StatefulWidget {
  final SocketService socketService;
  final LocaleController localeController;

  const RoomScreen({
    super.key,
    required this.socketService,
    required this.localeController,
  });

  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends State<RoomScreen> {
  final LocalStreamServer _lanServer = LocalStreamServer();
  final GlobalKey<BebineemPlayerState> _playerKey = GlobalKey<BebineemPlayerState>();
  String? _localFilePath;
  bool _showChat = true;
  bool _isFullscreen = false;
  bool _showFullscreenChat = false;
  StreamSubscription<String>? _errorSub;
  StreamSubscription<String>? _closedSub;
  StreamSubscription<PendingJoinRequestModel>? _joinReqSub;
  StreamSubscription<VoicePttEventModel>? _voicePttSub;
  StreamSubscription<Uint8List>? _micStreamSub;
  StreamSubscription<bool>? _pttCompletedSub;
  final AudioRecorder _pttRecorder = AudioRecorder();
  Player? _pttPlayer;
  final Queue<VoicePttEventModel> _voicePlayQueue = Queue<VoicePttEventModel>();
  bool _isPlayingVoiceQueue = false;
  bool _isTalkingPtt = false;
  int _pttSec = 0;
  Timer? _pttTimer;
  final BytesBuilder _pcmBuffer = BytesBuilder(copy: false);
  String? _activeSpeakerName;
  Timer? _speakerClearTimer;

  String _formatVoiceClock(int totalSec) {
    final m = (totalSec ~/ 60).toString().padLeft(2, '0');
    final s = (totalSec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  void initState() {
    super.initState();
    widget.socketService.addListener(_onRoomUpdate);
    _errorSub = widget.socketService.errorMessages.listen((msg) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: AppTheme.accent),
      );
    });
    _closedSub = widget.socketService.roomClosedEvents.listen((reason) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(reason), backgroundColor: AppTheme.accent),
      );
      Navigator.of(context).maybePop();
    });
    _joinReqSub = widget.socketService.joinRequestEvents.listen((req) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('🔔 «${req.name}» درخواست ورود به اتاق داد!'),
          backgroundColor: AppTheme.primary,
        ),
      );
    });
    _voicePttSub = widget.socketService.voicePttEvents.listen(_playIncomingVoicePtt);
  }

  Future<void> _playIncomingVoicePtt(VoicePttEventModel evt) async {
    if (!mounted || evt.audioBase64.isEmpty) return;
    if (evt.senderId == widget.socketService.socketId) return;
    if (_voicePlayQueue.length >= 3) {
      _voicePlayQueue.removeFirst();
    }
    _voicePlayQueue.addLast(evt);
    if (!_isPlayingVoiceQueue) {
      _drainVoicePlayQueue();
    }
  }

  Future<void> _drainVoicePlayQueue() async {
    if (_isPlayingVoiceQueue) return;
    _isPlayingVoiceQueue = true;
    try {
      while (_voicePlayQueue.isNotEmpty && mounted) {
        final evt = _voicePlayQueue.removeFirst();
        try {
          _pttPlayer ??= Player();
          final bytes = base64Decode(evt.audioBase64);
          final dir = await getTemporaryDirectory();
          final mime = evt.audioMime.toLowerCase();
          final ext = mime.contains('wav')
              ? 'wav'
              : ((mime.contains('mp4') || mime.contains('m4a') || mime.contains('aac'))
                  ? 'm4a'
                  : (mime.contains('ogg') ? 'ogg' : 'webm'));
          final file = File(
            '${dir.path}${Platform.pathSeparator}vc_${DateTime.now().microsecondsSinceEpoch}.$ext',
          );
          await file.writeAsBytes(bytes, flush: true);
          if (mounted) {
            setState(() => _activeSpeakerName = evt.senderName);
          }
          _speakerClearTimer?.cancel();
          _speakerClearTimer = Timer(Duration(seconds: evt.durationSec + 2), () {
            if (mounted && _voicePlayQueue.isEmpty) {
              setState(() => _activeSpeakerName = null);
            }
          });
          final done = Completer<void>();
          _pttCompletedSub?.cancel();
          _pttCompletedSub = _pttPlayer!.stream.completed.listen((completed) {
            if (completed && !done.isCompleted) done.complete();
          });
          await _pttPlayer!.open(Media(file.path), play: true);
          await done.future.timeout(
            Duration(seconds: (evt.durationSec + 3).clamp(3, 18)),
            onTimeout: () {},
          );
          try {
            if (await file.exists()) await file.delete();
          } catch (_) {}
        } catch (_) {}
      }
    } finally {
      _isPlayingVoiceQueue = false;
    }
  }

  void _flushPcmVoicePacket({bool force = false}) {
    if (_pcmBuffer.isEmpty) return;
    const targetBytes = 38400; // ~1.2s of 16kHz 16-bit mono PCM (~51KB base64)
    if (!force && _pcmBuffer.length < targetBytes) return;
    final pcm = _pcmBuffer.takeBytes();
    if (pcm.length < 3200) return;
    if (!VoiceWavHelper.hasAudibleVoice(pcm)) return;
    final wav = VoiceWavHelper.wrapPcmAsWav(pcm, sampleRate: 16000, numChannels: 1);
    final b64 = base64Encode(wav);
    if (b64.length > 350000) return;
    final dur = (pcm.length / 32000).ceil().clamp(1, 5);
    widget.socketService.sendVoicePtt(
      audioBase64: b64,
      audioMime: 'audio/wav',
      durationSec: dur,
    );
  }

  Future<void> _togglePttVoice(AppStrings s) async {
    if (_isTalkingPtt) {
      await _finishPttVoice(s);
      return;
    }
    if (widget.socketService.isMutedByHost) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(s.fa ? '🔇 شما توسط میزبان میوت شده‌اید.' : '🔇 You are muted by host.'),
            backgroundColor: AppTheme.accent,
          ),
        );
      }
      return;
    }
    try {
      final permitted = await _pttRecorder.hasPermission();
      if (!permitted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(s.fa ? 'دسترسی میکروفون داده نشد. لطفاً در تنظیمات اجازه بده.' : 'Microphone permission denied.'),
              backgroundColor: AppTheme.accent,
            ),
          );
        }
        return;
      }
      _pcmBuffer.clear();
      final stream = await _pttRecorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
          echoCancel: true,
          noiseSuppress: true,
          autoGain: true,
        ),
      );
      if (!mounted) return;
      setState(() {
        _isTalkingPtt = true;
        _pttSec = 0;
      });
      _micStreamSub?.cancel();
      _micStreamSub = stream.listen(
        (chunk) {
          if (!_isTalkingPtt) return;
          if (widget.socketService.isMutedByHost) {
            _finishPttVoice(s);
            return;
          }
          _pcmBuffer.add(chunk);
          if (_pcmBuffer.length >= 38400) {
            _flushPcmVoicePacket();
          }
        },
        onError: (_) => _finishPttVoice(s),
      );
      _pttTimer?.cancel();
      _pttTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || !_isTalkingPtt) return;
        setState(() => _pttSec += 1);
      });
    } catch (_) {
      if (mounted) {
        setState(() => _isTalkingPtt = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(s.fa ? 'میکروفون در دسترس نیست.' : 'Microphone unavailable.'),
            backgroundColor: AppTheme.accent,
          ),
        );
      }
    }
  }

  Future<void> _finishPttVoice(AppStrings s) async {
    _pttTimer?.cancel();
    _pttTimer = null;
    final wasTalking = _isTalkingPtt;
    if (mounted) setState(() => _isTalkingPtt = false);
    if (!wasTalking) return;
    try {
      await _micStreamSub?.cancel();
      _micStreamSub = null;
      await _pttRecorder.stop();
      _flushPcmVoicePacket(force: true);
    } catch (_) {}
  }

  void _onRoomUpdate() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _confirmAndLeaveRoom(AppStrings s) async {
    final isHost = widget.socketService.isHost;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: Text(
          isHost
              ? (s.fa ? '🚪 بستن اتاق برای همه؟' : '🚪 Close room for everyone?')
              : (s.fa ? 'خروج از اتاق؟' : 'Leave room?'),
        ),
        content: Text(
          isHost
              ? (s.fa
                  ? 'چون میزبان اتاق هستید، با خروج شما اتاق برای همه بسته می‌شود.'
                  : 'As host, leaving will close the room for all participants.')
              : (s.fa
                  ? 'مطمئن هستید می‌خواهید از این اتاق خارج شوید؟'
                  : 'Are you sure you want to leave this room?'),
          style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.cancel),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: isHost ? AppTheme.accent : AppTheme.primary,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              isHost
                  ? (s.fa ? 'بله، اتاق بسته شود' : 'Close Room')
                  : (s.fa ? 'خروج' : 'Leave'),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      if (isHost) {
        widget.socketService.closeRoom();
      } else {
        widget.socketService.leaveRoom();
      }
      Navigator.of(context).pop();
    }
  }

  Future<void> _toggleFullscreen() async {
    final next = !_isFullscreen;
    setState(() => _isFullscreen = next);
    if (Platform.isAndroid || Platform.isIOS) {
      if (next) {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      } else {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      }
    }
  }

  Future<void> _pickLocalVideoFile() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['mkv', 'mp4', 'avi', 'mov', 'webm', 'm4v'],
    );
    if (file == null || file.path == null) return;

    await _lanServer.stop();
    setState(() => _localFilePath = file.path);

    if (widget.socketService.canControl) {
      widget.socketService.setLocalMedia(title: file.name);
    }
  }

  Future<void> _shareLocalFileOverLan(AppStrings s) async {
    if (!widget.socketService.canControl) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(s.onlyHostControlToast)),
      );
      return;
    }

    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['mkv', 'mp4', 'avi', 'mov', 'webm', 'm4v'],
    );
    if (file == null || file.path == null) return;

    final lanUrl = await _lanServer.startSharing(file.path!);
    if (!mounted) return;

    if (lanUrl == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(s.lanShareFailed),
          backgroundColor: AppTheme.accent,
        ),
      );
      return;
    }

    setState(() => _localFilePath = null);
    widget.socketService.setDirectUrlMedia(
      url: lanUrl,
      title: '${file.name} (Wi-Fi)',
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${s.lanShareActive}\n$lanUrl'),
        backgroundColor: AppTheme.success,
      ),
    );
  }

  Future<void> _openDirectUrlDialog(AppStrings s) async {
    final urlController = TextEditingController();
    final titleController = TextEditingController();

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: Text(s.directUrlDialogTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              s.directUrlDialogDesc,
              style:
                  const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 12),
            Directionality(
              textDirection: TextDirection.ltr,
              child: TextField(
                controller: urlController,
                decoration: const InputDecoration(
                  hintText: 'https://example.com/movie.mkv',
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: titleController,
              decoration: InputDecoration(
                hintText: s.movieNameOptional,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          ElevatedButton(
            onPressed: () async {
              final url = urlController.text.trim();
              if (url.isNotEmpty) {
                await _lanServer.stop();
                widget.socketService.setDirectUrlMedia(
                  url: url,
                  title: titleController.text.trim().isEmpty
                      ? s.directLinkTooltip
                      : titleController.text.trim(),
                );
                if (mounted) setState(() => _localFilePath = null);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text(s.playForRoom),
          ),
        ],
      ),
    );
    urlController.dispose();
    titleController.dispose();
  }

  Future<void> _pickAndBroadcastSubtitle(AppStrings s) async {
    if (!widget.socketService.canControl) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(s.onlyHostSubError)),
      );
      return;
    }

    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['srt'],
    );
    if (file == null) return;

    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) return;

    final repairedUtf8 = PersianSrtFixer.repairBytes(bytes);
    widget.socketService.uploadSubtitle(
      fileName: file.name,
      cleanedUtf8Content: repairedUtf8,
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(s.subtitleSent(file.name)),
        backgroundColor: AppTheme.success,
      ),
    );
  }

  void _copyInviteCode(String code, AppStrings s) {
    Clipboard.setData(ClipboardData(text: code));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(s.inviteCopied),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  void dispose() {
    if (_isFullscreen && (Platform.isAndroid || Platform.isIOS)) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
    _lanServer.stop();
    widget.socketService.removeListener(_onRoomUpdate);
    _errorSub?.cancel();
    _closedSub?.cancel();
    _joinReqSub?.cancel();
    _voicePttSub?.cancel();
    _micStreamSub?.cancel();
    _pttCompletedSub?.cancel();
    _pttTimer?.cancel();
    _speakerClearTimer?.cancel();
    _pttRecorder.dispose();
    _pttPlayer?.dispose();
    widget.socketService.leaveRoom();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings(widget.localeController.isPersian);
    final room = widget.socketService.room;
    if (room == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final screenWidth = MediaQuery.of(context).size.width;
    final isWide = screenWidth >= 880;
    final keyboardOpen = MediaQuery.of(context).viewInsets.bottom > 80;
    final myParticipant =
        room.participants.cast<ParticipantModel?>().firstWhere(
              (p) => p?.id == widget.socketService.socketId,
              orElse: () => null,
            );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_isFullscreen) {
          _toggleFullscreen();
        } else {
          _confirmAndLeaveRoom(s);
        }
      },
      child: Scaffold(
      appBar: _isFullscreen
          ? null
          : AppBar(
              backgroundColor: AppTheme.surface,
              titleSpacing: 4,
              leading: IconButton(
                onPressed: () => _confirmAndLeaveRoom(s),
                icon: Icon(
                  widget.socketService.isHost
                      ? Icons.exit_to_app_rounded
                      : Icons.logout_rounded,
                  color: widget.socketService.isHost
                      ? AppTheme.accent
                      : Colors.white,
                ),
                tooltip: widget.socketService.isHost
                    ? (s.fa ? 'بستن اتاق برای همه' : 'Close room')
                    : (s.fa ? 'خروج از اتاق' : 'Leave room'),
              ),
              title: isWide
                  ? SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${s.roomLabel} ',
                            style: const TextStyle(fontSize: 14),
                          ),
                          _buildCodePill(room.code, s),
                          const SizedBox(width: 8),
                          _buildParticipantsBadge(room, s),
                          if (_lanServer.isRunning) ...[
                            const SizedBox(width: 8),
                            _buildLanBadge(s),
                          ],
                        ],
                      ),
                    )
                  : Text(
                      s.appName,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
              actions: isWide
                  ? [
                      // 1. Clean Film & Subtitle Menu (Google Meet / Discord style)
                      PopupMenuButton<String>(
                        tooltip: s.fa ? 'انتخاب فیلم و زیرنویس' : 'Movie & Subtitles',
                        color: AppTheme.surface,
                        offset: const Offset(0, 44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: const BorderSide(color: Color(0xFF2B3245)),
                        ),
                        onSelected: (val) {
                          if (val == 'local') {
                            _pickLocalVideoFile();
                          } else if (val == 'lan') {
                            _shareLocalFileOverLan(s);
                          } else if (val == 'url') {
                            _openDirectUrlDialog(s);
                          } else if (val == 'sub') {
                            _pickAndBroadcastSubtitle(s);
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'local',
                            child: Text(s.fa ? '📂 انتخاب فایل فیلم' : '📂 Open Movie File'),
                          ),
                          if (widget.socketService.canControl) ...[
                            PopupMenuItem(
                              value: 'lan',
                              child: Text(s.fa ? '📡 پخش روی وای‌فای خونه' : '📡 Share on Wi-Fi'),
                            ),
                            PopupMenuItem(
                              value: 'url',
                              child: Text(s.fa ? '🔗 پخش با لینک فیلم' : '🔗 Paste Movie Link'),
                            ),
                            PopupMenuItem(
                              value: 'sub',
                              child: Text(s.fa ? '💬 گذاشتن زیرنویس فارسی' : '💬 Pick Subtitle'),
                            ),
                          ],
                        ],
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceElevated,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFF2B3245)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.movie_outlined, size: 16, color: AppTheme.primary),
                              const SizedBox(width: 6),
                              Text(
                                s.fa ? 'فیلم' : 'Movie',
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(width: 2),
                              const Icon(Icons.keyboard_arrow_down_rounded, size: 16),
                            ],
                          ),
                        ),
                      ),
                      // 2. Voice Talk Button
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                        child: ElevatedButton.icon(
                          onPressed: () => _togglePttVoice(s),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _isTalkingPtt
                                ? AppTheme.accent
                                : AppTheme.primary.withOpacity(0.22),
                            foregroundColor: _isTalkingPtt
                                ? Colors.white
                                : AppTheme.primary,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            elevation: 0,
                          ),
                          icon: Icon(
                            _isTalkingPtt ? Icons.stop_rounded : Icons.mic_rounded,
                            size: 17,
                          ),
                          label: Text(
                            _isTalkingPtt
                                ? _formatVoiceClock(_pttSec)
                                : (s.fa ? 'صحبت' : 'Talk'),
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      // 3. Toggle Chat Panel
                      IconButton(
                        onPressed: () => setState(() => _showChat = !_showChat),
                        icon: Icon(
                          _showChat ? Icons.chat_bubble : Icons.chat_bubble_outline,
                          color: _showChat ? AppTheme.primary : null,
                        ),
                        tooltip: s.toggleChatTooltip,
                      ),
                      // 4. More Tools & Host Settings Menu
                      PopupMenuButton<String>(
                        tooltip: s.fa ? 'ابزارها و تنظیمات اتاق' : 'More & Settings',
                        icon: const Icon(Icons.tune_rounded),
                        color: AppTheme.surface,
                        offset: const Offset(0, 44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: const BorderSide(color: Color(0xFF2B3245)),
                        ),
                        onSelected: (val) async {
                          if (val == 'resync') {
                            await _playerKey.currentState?.forceResyncNow();
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(s.fa ? '🔄 زمان فیلم با اتاق هماهنگ شد!' : '🔄 Resynced with room!'),
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            }
                          } else if (val == 'countdown') {
                            widget.socketService.triggerCountdown();
                          } else if (val == 'guide') {
                            showBebineemGuideDialog(context, s);
                          } else if (val == 'approval') {
                            widget.socketService.setRequireApproval(!room.requireApproval);
                          } else if (val == 'host_only') {
                            widget.socketService.setHostOnlyControl(!room.hostOnlyControl);
                          } else if (val == 'chat_lock') {
                            widget.socketService.setChatLocked(!room.chatLocked);
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'resync',
                            child: Text(s.fa ? '🔄 هماهنگ کردن دوباره' : '🔄 Resync now'),
                          ),
                          if (widget.socketService.canControl)
                            PopupMenuItem(
                              value: 'countdown',
                              child: Text(s.fa ? '⏱️ شمارش ۳-۲-۱' : '⏱️ 3-2-1 Countdown'),
                            ),
                          PopupMenuItem(
                            value: 'guide',
                            child: Text(s.fa ? '❓ راهنمای ساده' : '❓ Simple Guide'),
                          ),
                          if (widget.socketService.isHost) ...[
                            const PopupMenuDivider(),
                            PopupMenuItem(
                              value: 'approval',
                              child: Text(room.requireApproval
                                  ? (s.fa ? '🔓 برداشتن تأیید ورود' : '🔓 Disable Join Approval')
                                  : (s.fa ? '🔒 تأیید ورود اعضا' : '🔒 Require Join Approval')),
                            ),
                            PopupMenuItem(
                              value: 'host_only',
                              child: Text(room.hostOnlyControl
                                  ? (s.fa ? '🔓 کنترل فیلم برای همه' : '🔓 Everyone can control')
                                  : (s.fa ? '👑 کنترل فقط دست میزبان' : '👑 Host-only control')),
                            ),
                            PopupMenuItem(
                              value: 'chat_lock',
                              child: Text(room.chatLocked
                                  ? (s.fa ? '💬 باز کردن چت اتاق' : '💬 Unlock chat')
                                  : (s.fa ? '💬🔒 بستن چت مهمان‌ها' : '💬🔒 Lock chat')),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(width: 4),
                    ]
                  : [
                      IconButton(
                        onPressed: () => _togglePttVoice(s),
                        icon: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                          decoration: BoxDecoration(
                            color: _isTalkingPtt
                                ? AppTheme.accent
                                : AppTheme.primary.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _isTalkingPtt ? Icons.stop_rounded : Icons.mic_rounded,
                                size: 17,
                                color: _isTalkingPtt ? Colors.white : AppTheme.primary,
                              ),
                              if (_isTalkingPtt) ...[
                                const SizedBox(width: 3),
                                Text(
                                  _formatVoiceClock(_pttSec),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        tooltip: _isTalkingPtt
                            ? (s.fa ? 'توقف و ارسال صدا' : 'Stop & send')
                            : (s.fa ? 'ویس چت (بزن و حرف بزن)' : 'Voice chat (Tap to talk)'),
                      ),
                      IconButton(
                        onPressed: () => _openParticipantsSheet(room, s),
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.group_rounded, size: 21),
                        tooltip: s.fa ? 'اعضای اتاق و مدیریت' : 'Participants',
                      ),
                      IconButton(
                        onPressed: () => setState(() => _showChat = !_showChat),
                        icon: Icon(
                          _showChat ? Icons.chat_bubble : Icons.chat_bubble_outline,
                          size: 21,
                          color: _showChat ? AppTheme.primary : null,
                        ),
                        tooltip: s.toggleChatTooltip,
                      ),
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert_rounded),
                        color: AppTheme.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: const BorderSide(color: Color(0xFF2B3245)),
                        ),
                        onSelected: (val) async {
                          switch (val) {
                            case 'local':
                              _pickLocalVideoFile();
                              break;
                            case 'lan':
                              _shareLocalFileOverLan(s);
                              break;
                            case 'url':
                              _openDirectUrlDialog(s);
                              break;
                            case 'sub':
                              _pickAndBroadcastSubtitle(s);
                              break;
                            case 'resync':
                              await _playerKey.currentState?.forceResyncNow();
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(s.fa ? '🔄 زمان فیلم با اتاق هماهنگ شد!' : '🔄 Resynced with room!'),
                                    duration: const Duration(seconds: 2),
                                  ),
                                );
                              }
                              break;
                            case 'countdown':
                              widget.socketService.triggerCountdown();
                              break;
                            case 'host_only':
                              widget.socketService.setHostOnlyControl(!room.hostOnlyControl);
                              break;
                            case 'approval':
                              widget.socketService.setRequireApproval(!room.requireApproval);
                              break;
                            case 'chat_lock':
                              widget.socketService.setChatLocked(!room.chatLocked);
                              break;
                            case 'leave':
                              _confirmAndLeaveRoom(s);
                              break;
                            case 'participants':
                              _openParticipantsSheet(room, s);
                              break;
                            case 'guide':
                              showBebineemGuideDialog(context, s);
                              break;
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'local',
                            child: Text(s.fa ? '📂 انتخاب فایل فیلم' : '📂 Open Movie File'),
                          ),
                          if (widget.socketService.canControl) ...[
                            PopupMenuItem(
                              value: 'lan',
                              child: Text(s.fa ? '📡 پخش روی وای‌فای خونه' : '📡 Share on Wi-Fi'),
                            ),
                            PopupMenuItem(
                              value: 'url',
                              child: Text(s.fa ? '🔗 پخش با لینک فیلم' : '🔗 Paste Movie Link'),
                            ),
                            PopupMenuItem(
                              value: 'sub',
                              child: Text(s.fa ? '💬 گذاشتن زیرنویس فارسی' : '💬 Pick Subtitle'),
                            ),
                          ],
                          const PopupMenuDivider(),
                          PopupMenuItem(
                            value: 'resync',
                            child: Text(s.fa ? '🔄 هماهنگ کردن دوباره' : '🔄 Resync now'),
                          ),
                          if (widget.socketService.canControl)
                            PopupMenuItem(
                              value: 'countdown',
                              child: Text(s.fa ? '⏱️ شمارش ۳-۲-۱' : '⏱️ 3-2-1 Countdown'),
                            ),
                          PopupMenuItem(
                            value: 'participants',
                            child: Text(s.fa ? '👥 اعضای اتاق (${room.participants.length})' : '👥 Participants'),
                          ),
                          PopupMenuItem(
                            value: 'guide',
                            child: Text(s.fa ? '❓ راهنمای ساده' : '❓ Simple Guide'),
                          ),
                          if (widget.socketService.isHost) ...[
                            const PopupMenuDivider(),
                            PopupMenuItem(
                              value: 'approval',
                              child: Text(room.requireApproval
                                  ? (s.fa ? '🔓 برداشتن تأیید ورود' : '🔓 Disable Join Approval')
                                  : (s.fa ? '🔒 تأیید ورود اعضا' : '🔒 Require Join Approval')),
                            ),
                            PopupMenuItem(
                              value: 'chat_lock',
                              child: Text(room.chatLocked
                                  ? (s.fa ? '💬 باز کردن چت اتاق' : '💬 Unlock chat')
                                  : (s.fa ? '💬🔒 بستن چت مهمان‌ها' : '💬🔒 Lock chat')),
                            ),
                            PopupMenuItem(
                              value: 'host_only',
                              child: Text(room.hostOnlyControl
                                  ? (s.fa ? '🔓 کنترل فیلم برای همه' : '🔓 Everyone can control')
                                  : (s.fa ? '👑 کنترل فقط دست میزبان' : '👑 Host-only control')),
                            ),
                          ],
                          const PopupMenuDivider(),
                          PopupMenuItem(
                            value: 'leave',
                            child: Text(
                              widget.socketService.isHost
                                  ? (s.fa ? '🚪 بستن اتاق برای همه' : '🚪 Close room')
                                  : (s.fa ? '🚪 خروج از اتاق' : '🚪 Leave room'),
                              style: const TextStyle(color: AppTheme.accent, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                    ],
            ),
      body: SafeArea(
        top: !_isFullscreen,
        bottom: !_isFullscreen,
        child: Padding(
          padding: EdgeInsets.all(_isFullscreen ? 0 : 10),
          child: Column(
            children: [
              // Always-visible Room Code + Participants Bar on Mobile Portrait!
              if (!isWide && !_isFullscreen && !keyboardOpen)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF23293A)),
                  ),
                  child: Row(
                    children: [
                      _buildCodePill(room.code, s),
                      const SizedBox(width: 6),
                      if (_lanServer.isRunning)
                        Flexible(
                          child: Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: _buildLanBadge(s),
                          ),
                        ),
                      const Spacer(),
                      _buildParticipantsBadge(room, s),
                    ],
                  ),
                ),

              if (!_isFullscreen &&
                  widget.socketService.isHost &&
                  room.pendingRequests.isNotEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withOpacity(0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.primary.withOpacity(0.55)),
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 130),
                    child: SingleChildScrollView(
                      child: Column(
                        children: room.pendingRequests.map((req) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                s.fa
                                    ? '🔔 «${req.name}» می‌خواد وارد اتاق بشه'
                                    : '🔔 "${req.name}" wants to join',
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                              ),
                            ),
                            TextButton(
                              onPressed: () => widget.socketService.approveJoin(req.id),
                              style: TextButton.styleFrom(
                                foregroundColor: AppTheme.success,
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              child: Text(s.fa ? '✅ قبول' : 'Approve'),
                            ),
                            TextButton(
                              onPressed: () => widget.socketService.rejectJoin(req.id),
                              style: TextButton.styleFrom(
                                foregroundColor: AppTheme.accent,
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              child: Text(s.fa ? '❌ رد' : 'Reject'),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                      ),
                    ),
                  ),
                ),

              if (_activeSpeakerName != null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppTheme.success.withOpacity(0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppTheme.success.withOpacity(0.5)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.graphic_eq_rounded, color: AppTheme.success, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          s.fa
                              ? '🎙️ $_activeSpeakerName در حال صحبت است...'
                              : '🎙️ $_activeSpeakerName is speaking...',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.success,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

              if (!_isFullscreen && (myParticipant?.durationMismatch ?? false))
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.warning.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.warning),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        color: AppTheme.warning,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          s.durationMismatchWarning,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),

              Expanded(
                child: _isFullscreen
                    ? Row(
                        children: [
                          Expanded(
                            child: BebineemPlayer(
                              key: _playerKey,
                              socketService: widget.socketService,
                              strings: s,
                              localFilePath: _localFilePath,
                              isFullscreen: true,
                              isFullscreenChatOpen: _showFullscreenChat,
                              onToggleFullscreenChat: () => setState(
                                () => _showFullscreenChat = !_showFullscreenChat,
                              ),
                              onToggleFullscreen: _toggleFullscreen,
                              onPickLocalFile: _pickLocalVideoFile,
                              onLanShareFile: () => _shareLocalFileOverLan(s),
                              onEnterDirectUrl: () => _openDirectUrlDialog(s),
                            ),
                          ),
                          if (_showFullscreenChat)
                            SizedBox(
                              width: screenWidth > 720 ? 310 : 240,
                              child: ChatPanel(
                                socketService: widget.socketService,
                                strings: s,
                                compactOverlay: true,
                              ),
                            ),
                        ],
                      )
                    : isWide
                        ? Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: BebineemPlayer(
                                  key: _playerKey,
                                  socketService: widget.socketService,
                                  strings: s,
                                  localFilePath: _localFilePath,
                                  isFullscreen: false,
                                  onToggleFullscreen: _toggleFullscreen,
                                  onPickLocalFile: _pickLocalVideoFile,
                                  onLanShareFile: () =>
                                      _shareLocalFileOverLan(s),
                                  onEnterDirectUrl: () =>
                                      _openDirectUrlDialog(s),
                                ),
                              ),
                              if (_showChat) ...[
                                const SizedBox(width: 12),
                                SizedBox(
                                  width: 330,
                                  child: ChatPanel(
                                    socketService: widget.socketService,
                                    strings: s,
                                  ),
                                ),
                              ],
                            ],
                          )
                        : Column(
                            children: [
                              if (!_showChat)
                                Expanded(
                                  child: BebineemPlayer(
                                    key: _playerKey,
                                    socketService: widget.socketService,
                                    strings: s,
                                    localFilePath: _localFilePath,
                                    isFullscreen: false,
                                    onToggleFullscreen: _toggleFullscreen,
                                    onPickLocalFile: _pickLocalVideoFile,
                                    onLanShareFile: () =>
                                        _shareLocalFileOverLan(s),
                                    onEnterDirectUrl: () =>
                                        _openDirectUrlDialog(s),
                                  ),
                                )
                              else if (keyboardOpen)
                                SizedBox(
                                  height: 112,
                                  child: BebineemPlayer(
                                    key: _playerKey,
                                    socketService: widget.socketService,
                                    strings: s,
                                    localFilePath: _localFilePath,
                                    isFullscreen: false,
                                    onToggleFullscreen: _toggleFullscreen,
                                    onPickLocalFile: _pickLocalVideoFile,
                                    onLanShareFile: () =>
                                        _shareLocalFileOverLan(s),
                                    onEnterDirectUrl: () =>
                                        _openDirectUrlDialog(s),
                                  ),
                                )
                              else
                                AspectRatio(
                                  aspectRatio: 16 / 9,
                                  child: BebineemPlayer(
                                    key: _playerKey,
                                    socketService: widget.socketService,
                                    strings: s,
                                    localFilePath: _localFilePath,
                                    isFullscreen: false,
                                    onToggleFullscreen: _toggleFullscreen,
                                    onPickLocalFile: _pickLocalVideoFile,
                                    onLanShareFile: () =>
                                        _shareLocalFileOverLan(s),
                                    onEnterDirectUrl: () =>
                                        _openDirectUrlDialog(s),
                                  ),
                                ),
                              if (_showChat) ...[
                                const SizedBox(height: 6),
                                Expanded(
                                  child: ChatPanel(
                                    socketService: widget.socketService,
                                    strings: s,
                                  ),
                                ),
                              ],
                            ],
                          ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildCodePill(String code, AppStrings s) {
    return InkWell(
      onTap: () => _copyInviteCode(code, s),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: AppTheme.primary.withOpacity(0.18),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTheme.primary.withOpacity(0.55)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                code,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                  letterSpacing: 2,
                  color: AppTheme.primary,
                ),
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.copy, size: 14, color: AppTheme.primary),
          ],
        ),
      ),
    );
  }

  Widget _buildLanBadge(AppStrings s) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppTheme.success.withOpacity(0.16),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.success.withOpacity(0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.wifi_tethering, size: 13, color: AppTheme.success),
          const SizedBox(width: 4),
          Text(
            s.lanShareBadge,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppTheme.success,
            ),
          ),
        ],
      ),
    );
  }

  void _openParticipantsSheet(RoomStateModel room, AppStrings s) {
    final isHost = widget.socketService.isHost;
    final myId = widget.socketService.socketId;
    final voiceIds = room.voiceParticipants.map((v) => v.id).toSet();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.65,
          ),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.group_rounded, color: AppTheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        s.fa ? 'اعضای داخل اتاق (${room.participants.length})' : 'Participants (${room.participants.length})',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ...room.participants.map((p) {
                final inVoice = voiceIds.contains(p.id);
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    radius: 16,
                    backgroundColor: p.isHost
                        ? AppTheme.primary.withOpacity(0.22)
                        : AppTheme.surfaceElevated,
                    child: Icon(
                      p.isHost ? Icons.star_rounded : Icons.person_rounded,
                      size: 18,
                      color: p.isHost ? AppTheme.primary : AppTheme.textSecondary,
                    ),
                  ),
                  title: Text(
                    '${p.name}${p.id == myId ? (s.fa ? ' (شما)' : ' (You)') : ''}${inVoice ? ' 🎙️' : ''}',
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                  ),
                  subtitle: p.isHost
                      ? Text(s.fa ? 'میزبان اتاق' : 'Host',
                          style: const TextStyle(fontSize: 11, color: AppTheme.primary))
                      : null,
                  trailing: (isHost && p.id != myId)
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              onPressed: () {
                                widget.socketService.setUserMutedByHost(
                                  p.id,
                                  !p.isMutedByHost,
                                );
                                Navigator.pop(ctx);
                              },
                              icon: Icon(
                                p.isMutedByHost
                                    ? Icons.volume_off_rounded
                                    : Icons.mic_off_outlined,
                                size: 20,
                                color: p.isMutedByHost
                                    ? AppTheme.warning
                                    : AppTheme.textSecondary,
                              ),
                              tooltip: p.isMutedByHost
                                  ? (s.fa ? 'برداشتن میوت' : 'Unmute')
                                  : (s.fa ? 'میوت کردن کاربر' : 'Mute user'),
                            ),
                            IconButton(
                              onPressed: () {
                                widget.socketService.kickParticipant(p.id);
                                Navigator.pop(ctx);
                              },
                              icon: const Icon(
                                Icons.person_remove_rounded,
                                size: 20,
                                color: AppTheme.accent,
                              ),
                              tooltip: s.fa ? 'اخراج از اتاق' : 'Kick',
                            ),
                          ],
                        )
                      : null,
                );
              }),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildParticipantsBadge(RoomStateModel room, AppStrings s) {
    return InkWell(
      onTap: () => _openParticipantsSheet(room, s),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFF2B3245)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.people_outline,
              size: 15,
              color: AppTheme.primary,
            ),
            const SizedBox(width: 4),
            Text(
              s.participantsCount(room.participants.length),
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }

}
