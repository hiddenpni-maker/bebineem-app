import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../core/local_stream_server.dart';
import '../core/models.dart';
import '../core/persian_srt_fixer.dart';
import '../core/socket_service.dart';
import '../core/voice_wav_helper.dart';
import '../theme.dart';
import '../widgets/bebineem_player.dart';
import '../widgets/chat_panel.dart';

class _FloatingReaction {
  const _FloatingReaction({required this.id, required this.emoji, required this.left});
  final int id;
  final String emoji;
  final double left;
}

class RoomScreen extends StatefulWidget {
  const RoomScreen({
    super.key,
    required this.socket,
    required this.code,
    required this.startedAsHost,
  });

  final SocketService socket;
  final String code;
  final bool startedAsHost;

  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends State<RoomScreen> {
  // Persistent key: keeps the video alive when the keyboard opens.
  final GlobalKey _playerKey = GlobalKey(debugLabel: 'bebineem-player');

  late final Player _player = Player();
  late final VideoController _videoController = VideoController(_player);
  final LocalStreamServer _lanServer = LocalStreamServer();
  final AudioRecorder _voiceRecorder = AudioRecorder();
  final Player _voicePlayer = Player();

  StreamSubscription<RoomStateModel>? _stateSub;
  StreamSubscription<ChatMessageModel>? _chatSub;
  StreamSubscription<Map<String, dynamic>>? _syncSub;
  StreamSubscription<Map<String, dynamic>>? _eventSub;
  StreamSubscription<Map<String, dynamic>>? _pttSub;
  StreamSubscription<Uint8List>? _micSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<bool>? _voiceDoneSub;
  Timer? _micClockTimer;
  Timer? _countdownTimer;

  RoomStateModel _state = const RoomStateModel();
  final List<ChatMessageModel> _messages = <ChatMessageModel>[];
  final Set<String> _seenMessageIds = <String>{};
  List<SubtitleCue> _cues = <SubtitleCue>[];
  String _lastSubContent = '';

  bool _applyingRemote = false;
  bool _micOn = false;
  int _micSeconds = 0;
  int _countdownLeft = 0;
  bool _fullscreen = false;
  double _subFont = 20;
  int _subOffsetMs = 0;
  String _lanUrl = '';

  PollModel? _poll;
  bool _pollDismissed = false;
  final List<_FloatingReaction> _reactions = <_FloatingReaction>[];
  int _reactionSeq = 0;

  final List<Uint8List> _micBuffer = <Uint8List>[];
  int _micBufferedBytes = 0;

  // FIFO playback queue for incoming voice (max 3).
  final List<String> _voiceQueue = <String>[];
  bool _voicePlaying = false;
  String? _currentVoicePath;
  final List<String> _voiceTempFiles = <String>[];

  bool get _isHost => _state.isHost(widget.socket.myId);
  bool get _canControl => _state.canControl(widget.socket.myId);
  bool get _isMuted => _state.isMuted(widget.socket.myId);

  @override
  void initState() {
    super.initState();
    // Replay anything the service buffered before this screen existed.
    final RoomStateModel? cached = widget.socket.lastState;
    if (cached != null) _state = cached;
    for (final ChatMessageModel m in widget.socket.bufferedHistory) {
      if (_seenMessageIds.add(m.id)) _messages.add(m);
    }

    _stateSub = widget.socket.onState.listen(_onState);
    _chatSub = widget.socket.onChat.listen(_onChat);
    _syncSub = widget.socket.onSync.listen(_onSync);
    _eventSub = widget.socket.onEvent.listen(_onEvent);
    _pttSub = widget.socket.onVoicePtt.listen(_onIncomingVoice);

    _playingSub = _player.stream.playing.listen((bool playing) {
      if (_applyingRemote || !_canControl) return;
      widget.socket.pushSync(
        playing: playing,
        position: _player.state.position.inMilliseconds / 1000.0,
        rate: _player.state.rate,
      );
    });
    _bufferingSub = _player.stream.buffering.listen(widget.socket.buffering);
    _voiceDoneSub = _voicePlayer.stream.completed.listen((bool done) {
      if (!done) return;
      final String? played = _currentVoicePath;
      _currentVoicePath = null;
      _voicePlaying = false;
      if (played != null) _deleteTemp(played); // delete right after playback
      _drainVoiceQueue();
    });
  }

  // ---------------- socket handlers ----------------

  void _onState(RoomStateModel st) {
    if (!mounted) return;
    setState(() {
      _state = st;
      _subOffsetMs = st.subtitleOffsetMs;
      if (st.poll != null) _poll = st.poll;
    });
    // Only re-parse when the subtitle text really changed (up to 512 KB).
    if (st.subtitleContent.isNotEmpty && st.subtitleContent != _lastSubContent) {
      _lastSubContent = st.subtitleContent;
      final List<SubtitleCue> parsed = PersianSrtFixer.parse(st.subtitleContent);
      if (mounted) setState(() => _cues = parsed);
    }
  }

  void _onChat(ChatMessageModel m) {
    if (!mounted || !_seenMessageIds.add(m.id)) return;
    setState(() {
      _messages.add(m);
      if (_messages.length > 300) {
        final ChatMessageModel removed = _messages.removeAt(0);
        _seenMessageIds.remove(removed.id);
      }
    });
  }

  Future<void> _onSync(Map<String, dynamic> d) async {
    final bool playing = d['playing'] == true;
    final double position = (d['position'] as num?)?.toDouble() ?? 0;
    final int serverTime = (d['serverTime'] as num?)?.toInt() ?? 0;
    final double rate = (d['rate'] as num?)?.toDouble() ?? 1;
    final double target = widget.socket.sync.targetPosition(
      position: position,
      serverTime: serverTime,
      playing: playing,
      rate: rate,
    );
    _applyingRemote = true;
    try {
      final double current = _player.state.position.inMilliseconds / 1000.0;
      if (widget.socket.sync.shouldSeek(current, target)) {
        await _player.seek(Duration(milliseconds: (target * 1000).round()));
      }
      if (playing && !_player.state.playing) {
        await _player.play();
      } else if (!playing && _player.state.playing) {
        await _player.pause();
      }
    } catch (_) {
    } finally {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      _applyingRemote = false;
    }
  }

  void _onEvent(Map<String, dynamic> e) {
    if (!mounted) return;
    switch (e['type']) {
      case 'media':
        final Map<String, dynamic>? media =
            e['media'] is Map ? Map<String, dynamic>.from(e['media'] as Map) : null;
        if (media != null && '${media['kind']}' == 'url') {
          final String url = '${media['url']}';
          if (url.isNotEmpty) _player.open(Media(url), play: false);
        }
        break;
      case 'countdown':
        _startCountdown((e['seconds'] as num?)?.toInt() ?? 3);
        break;
      case 'subtitle':
        final Map<String, dynamic>? sub =
            e['subtitle'] is Map ? Map<String, dynamic>.from(e['subtitle'] as Map) : null;
        final String content = '${sub?['content'] ?? ''}';
        if (content.isNotEmpty && content != _lastSubContent) {
          _lastSubContent = content;
          setState(() => _cues = PersianSrtFixer.parse(content));
        }
        break;
      case 'subtitle_offset':
        setState(() => _subOffsetMs = (e['offsetMs'] as num?)?.toInt() ?? 0);
        break;
      case 'poll':
        setState(() => _poll =
            PollModel.fromJson(Map<String, dynamic>.from(e)..remove('type')));
        break;
      case 'reaction':
        _showReaction('${e['emoji'] ?? '❤️'}');
        break;
      case 'room:join_request':
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${e['name'] ?? 'یک نفر'} می‌خواهد وارد شود'),
            action: SnackBarAction(
              label: 'بررسی',
              textColor: Fox.primary,
              onPressed: _showPeople,
            ),
          ),
        );
        break;
      case 'room:kicked':
        _leaveWithMessage('میزبان تو را از اتاق بیرون کرد.');
        break;
      case 'room:closed':
        _leaveWithMessage(e['reason'] == 'host_left'
            ? 'میزبان خارج شد؛ اتاق بسته شد.'
            : 'اتاق بسته شد.');
        break;
      case 'room:user_joined':
        _onChat(ChatMessageModel.system('${e['name'] ?? 'یک نفر'} وارد شد'));
        break;
      case 'chat_error':
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${e['message'] ?? 'پیام فرستاده نشد.'}')),
        );
        break;
      case 'voice:peer_joined':
        // Our next chunk is a fresh self-contained WAV, so newcomers hear us
        // without pressing anything.
        break;
    }
  }

  void _showReaction(String emoji) {
    final int id = _reactionSeq++;
    setState(() => _reactions.add(
        _FloatingReaction(id: id, emoji: emoji, left: 0.1 + (id % 7) * 0.11)));
    Timer(const Duration(milliseconds: 1600), () {
      if (mounted) {
        setState(() => _reactions.removeWhere((_FloatingReaction x) => x.id == id));
      }
    });
  }

  void _startCountdown(int seconds) {
    _countdownTimer?.cancel();
    setState(() => _countdownLeft = seconds);
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (Timer t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _countdownLeft--);
      if (_countdownLeft <= 0) {
        t.cancel();
        if (_canControl) _player.play();
      }
    });
  }

  // ---------------- media ----------------

  Future<void> _pickVideo() async {
    final FilePickerResult? res =
        await FilePicker.platform.pickFiles(type: FileType.video);
    final String? path = res?.files.single.path;
    if (path == null) return;
    await _player.open(Media(path), play: false);
    if (!mounted) return;
    widget.socket.setMedia(
      kind: 'local',
      name: res!.files.single.name,
      size: res.files.single.size,
    );
    final String? url = await _lanServer.start(File(path));
    if (mounted && url != null) setState(() => _lanUrl = url);
  }

  Future<void> _pickSubtitle() async {
    final FilePickerResult? res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: <String>['srt', 'vtt'],
    );
    final String? path = res?.files.single.path;
    if (path == null) return;
    final Uint8List bytes = await File(path).readAsBytes();
    final String text = PersianSrtFixer.decodeBytes(bytes);
    if (!mounted) return;
    _lastSubContent = text;
    setState(() => _cues = PersianSrtFixer.parse(text));
    if (_canControl) widget.socket.uploadSubtitle(res!.files.single.name, text);
  }

  Future<void> _openUrlDialog() async {
    final TextEditingController ctrl = TextEditingController();
    final String? url = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: Fox.surface,
        title: const Text('پخش از لینک مستقیم'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(hintText: 'https://…'),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('بی‌خیال')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('پخش'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (url != null && url.startsWith('http')) {
      widget.socket.setMedia(kind: 'url', name: url.split('/').last, url: url);
      await _player.open(Media(url), play: false);
    }
  }

  // ---------------- continuous voice ----------------

  Future<void> _toggleMic() async {
    if (_micOn) {
      await _stopMic();
      return;
    }
    if (_isMuted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('میزبان میکروفون تو را بسته است.')),
      );
      return;
    }
    if (!await _voiceRecorder.hasPermission()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('اجازهٔ میکروفون داده نشد.')),
        );
      }
      return;
    }
    final Stream<Uint8List> stream = await _voiceRecorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: VoiceWavHelper.sampleRate,
        numChannels: VoiceWavHelper.channels,
        echoCancel: true,
        noiseSuppress: true,
        autoGain: true,
      ),
    );
    widget.socket.voiceJoin();
    _micBuffer.clear();
    _micBufferedBytes = 0;
    _micSub = stream.listen(_onMicData, onError: (_) => _stopMic());
    if (!mounted) return;
    setState(() {
      _micOn = true;
      _micSeconds = 0;
    });
    _micClockTimer?.cancel();
    // No time limit: the clock only shows how long you have been talking.
    _micClockTimer = Timer.periodic(const Duration(seconds: 1), (Timer t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _micSeconds++);
    });
  }

  void _onMicData(Uint8List data) {
    _micBuffer.add(data);
    _micBufferedBytes += data.lengthInBytes;
    if (_micBufferedBytes < VoiceWavHelper.chunkBytes) return;

    final Uint8List pcm = Uint8List(_micBufferedBytes);
    int off = 0;
    for (final Uint8List part in _micBuffer) {
      pcm.setRange(off, off + part.lengthInBytes, part);
      off += part.lengthInBytes;
    }
    _micBuffer.clear();
    _micBufferedBytes = 0;

    if (!VoiceWavHelper.hasAudibleVoice(pcm)) return; // software silence gate
    widget.socket.sendPtt(VoiceWavHelper.wrapPcmAsWav(pcm));
  }

  Future<void> _stopMic() async {
    _micClockTimer?.cancel();
    _micClockTimer = null;
    await _micSub?.cancel();
    _micSub = null;
    try {
      await _voiceRecorder.stop();
    } catch (_) {}
    _micBuffer.clear();
    _micBufferedBytes = 0;
    widget.socket.voiceLeave();
    if (mounted) {
      setState(() {
        _micOn = false;
        _micSeconds = 0;
      });
    }
  }

  Future<void> _onIncomingVoice(Map<String, dynamic> evt) async {
    if (evt['senderId'] == widget.socket.myId) return; // zero echo
    final Object? raw = evt['data'] ?? evt['audioBase64'];
    if (raw is! String || raw.isEmpty) return;
    try {
      final Directory dir = await getTemporaryDirectory();
      final String path =
          '${dir.path}${Platform.pathSeparator}rx_${DateTime.now().microsecondsSinceEpoch}.wav';
      await File(path).writeAsBytes(base64Decode(raw), flush: true);
      _voiceTempFiles.add(path);
      _voiceQueue.add(path);
      while (_voiceQueue.length > 3) {
        _deleteTemp(_voiceQueue.removeAt(0));
      }
      _drainVoiceQueue();
    } catch (_) {}
  }

  Future<void> _drainVoiceQueue() async {
    if (_voicePlaying || _voiceQueue.isEmpty) return;
    _voicePlaying = true;
    final String path = _voiceQueue.removeAt(0);
    _currentVoicePath = path;
    try {
      await _voicePlayer.open(Media(path));
      await _voicePlayer.play();
    } catch (_) {
      _currentVoicePath = null;
      _voicePlaying = false;
      _deleteTemp(path);
      _drainVoiceQueue();
    }
  }

  void _deleteTemp(String path) {
    _voiceTempFiles.remove(path);
    try {
      final File f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  // ---------------- leaving ----------------

  Future<bool> _confirmExit() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: Fox.surface,
        title: Text(_isHost ? 'بستن اتاق؟' : 'خروج از اتاق؟'),
        content: Text(_isHost
            ? 'با خروج تو، اتاق برای همه بسته می‌شود.'
            : 'می‌توانی با همین کد دوباره برگردی.'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('نه')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Fox.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('بله'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _exit() async {
    if (_isHost) {
      widget.socket.closeRoom();
    } else {
      widget.socket.leaveRoom();
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _leaveWithMessage(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    Navigator.of(context).popUntil((Route<dynamic> r) => r.isFirst);
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _micClockTimer?.cancel();
    _stateSub?.cancel();
    _chatSub?.cancel();
    _syncSub?.cancel();
    _eventSub?.cancel();
    _pttSub?.cancel();
    _micSub?.cancel();
    _playingSub?.cancel();
    _bufferingSub?.cancel();
    _voiceDoneSub?.cancel();
    _voiceRecorder.dispose();
    _voicePlayer.dispose();
    _player.dispose();
    _lanServer.stop();
    for (final String p in List<String>.from(_voiceTempFiles)) {
      _deleteTemp(p);
    }
    widget.socket.clearRoomCache();
    super.dispose();
  }

  // ---------------- UI ----------------

  @override
  Widget build(BuildContext context) {
    final double width = MediaQuery.sizeOf(context).width;
    final bool narrow = width < 880;
    final bool keyboardOpen = MediaQuery.of(context).viewInsets.bottom > 80;

    final Widget player = BebineemPlayer(
      key: _playerKey,
      controller: _videoController,
      player: _player,
      canControl: _canControl,
      subtitleCues: _cues,
      subtitleFontSize: _subFont,
      onFontSizeChanged: (double v) => setState(() => _subFont = v),
      subtitleOffsetMs: _subOffsetMs,
      onSubtitleOffset: (int ms) {
        setState(() => _subOffsetMs = ms);
        if (_canControl) widget.socket.subtitleOffset(ms);
      },
      onSeekEnd: (double seconds) {
        if (!_canControl || _applyingRemote) return;
        widget.socket.pushSync(
          playing: _player.state.playing,
          position: seconds,
          rate: _player.state.rate,
        );
      },
      onToggleFullscreen: () => setState(() => _fullscreen = !_fullscreen),
      isFullscreen: _fullscreen,
    );

    final Widget chat = ChatPanel(
      messages: _messages,
      myId: widget.socket.myId,
      locked: _state.chatLocked && !_isHost,
      muted: _isMuted,
      onSend: widget.socket.sendChat,
      onReaction: widget.socket.sendReaction,
      onVoiceNote: (Uint8List b, String mime, int s) =>
          widget.socket.sendVoiceNote(bytes: b, mime: mime, durationSec: s),
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? _) async {
        if (didPop) return;
        if (await _confirmExit()) await _exit();
      },
      child: Scaffold(
        appBar: _fullscreen
            ? null
            : AppBar(
                titleSpacing: 0,
                leading: IconButton(
                  tooltip: _isHost ? 'بستن اتاق' : 'خروج',
                  icon: const Icon(Icons.close_rounded, color: Fox.danger),
                  onPressed: () async {
                    if (await _confirmExit()) await _exit();
                  },
                ),
                title: Row(
                  children: <Widget>[
                    const Text('🦊 ', style: TextStyle(fontSize: 16)),
                    const Flexible(
                      child: Text(
                        'ببینیم',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: _state.code));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('کد اتاق کپی شد ✅')),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Fox.bg,
                          border: Border.all(color: Fox.line),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _state.code.isEmpty ? widget.code : _state.code,
                          style: const TextStyle(
                              fontSize: 13,
                              letterSpacing: 2,
                              fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
                actions: <Widget>[
                  // Exactly one compact mic control, so the title never truncates.
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: _micOn ? 'قطع صدا' : 'صحبت کن',
                    onPressed: _toggleMic,
                    icon: Icon(
                      _micOn ? Icons.mic_rounded : Icons.mic_none_rounded,
                      color: _micOn ? Fox.primary : Fox.muted,
                    ),
                  ),
                  if (_micOn)
                    Center(
                      child: Text(
                        VoiceWavHelper.formatClock(_micSeconds),
                        style: const TextStyle(fontSize: 11, color: Fox.primary),
                      ),
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'افراد',
                    onPressed: _showPeople,
                    icon: Badge(
                      backgroundColor: Fox.primary,
                      label: Text('${_state.participants.length}'),
                      child: const Icon(Icons.people_alt_outlined),
                    ),
                  ),
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_vert_rounded),
                    color: Fox.surface,
                    onSelected: _onMenu,
                    itemBuilder: (_) => <PopupMenuEntry<String>>[
                      const PopupMenuItem<String>(
                          value: 'file', child: Text('🎬 انتخاب فیلم')),
                      const PopupMenuItem<String>(
                          value: 'sub', child: Text('🔤 زیرنویس فارسی')),
                      if (_canControl)
                        const PopupMenuItem<String>(
                            value: 'url', child: Text('🔗 پخش از لینک')),
                      if (_canControl)
                        const PopupMenuItem<String>(
                            value: 'cd', child: Text('⏱ شمارش معکوس')),
                      if (_isHost)
                        const PopupMenuItem<String>(
                            value: 'poll', child: Text('📊 نظرسنجی')),
                      if (_lanUrl.isNotEmpty)
                        const PopupMenuItem<String>(
                            value: 'lan', child: Text('📶 لینک وای‌فای')),
                      const PopupMenuItem<String>(
                          value: 'exit', child: Text('🚪 خروج از اتاق')),
                    ],
                  ),
                ],
              ),
        body: SafeArea(
          child: Stack(
            children: <Widget>[
              if (_fullscreen)
                Column(
                  children: <Widget>[
                    Expanded(child: player),
                    SizedBox(
                      height: MediaQuery.sizeOf(context).height * 0.3,
                      child: chat,
                    ),
                  ],
                )
              else if (narrow)
                Column(
                  children: <Widget>[
                    // Collapsed instead of removed: the player never reloads.
                    if (keyboardOpen)
                      SizedBox(height: 112, child: player)
                    else
                      AspectRatio(aspectRatio: 16 / 9, child: player),
                    Expanded(child: chat),
                  ],
                )
              else
                Row(
                  children: <Widget>[
                    Expanded(child: player),
                    SizedBox(
                      width: 340,
                      child: DecoratedBox(
                        decoration: const BoxDecoration(
                          border: Border(right: BorderSide(color: Fox.line)),
                        ),
                        child: chat,
                      ),
                    ),
                  ],
                ),
              for (final _FloatingReaction r in _reactions)
                Positioned(
                  left: MediaQuery.sizeOf(context).width * r.left,
                  bottom: 90,
                  child: IgnorePointer(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween<double>(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 1600),
                      builder: (BuildContext ctx, double v, Widget? child) => Opacity(
                        opacity: (1 - v).clamp(0.0, 1.0),
                        child: Transform.translate(
                          offset: Offset(0, -120 * v),
                          child: child,
                        ),
                      ),
                      child: Text(r.emoji, style: const TextStyle(fontSize: 34)),
                    ),
                  ),
                ),
              if (_poll != null && !_pollDismissed)
                Positioned(top: 10, left: 10, right: 10, child: _pollCard(_poll!)),
              if (_countdownLeft > 0)
                Positioned.fill(
                  child: ColoredBox(
                    color: Colors.black54,
                    child: Center(
                      child: Text(
                        '$_countdownLeft',
                        style: const TextStyle(
                          fontSize: 110,
                          fontWeight: FontWeight.w900,
                          color: Fox.primary,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pollCard(PollModel p) {
    final int total = p.counts.fold<int>(0, (int a, int b) => a + b);
    return Material(
      color: Fox.surface.withValues(alpha: 0.96),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: Fox.primary),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Text('📊 ', style: TextStyle(fontSize: 14)),
                Expanded(
                  child: Text(p.question,
                      style:
                          const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                ),
                if (_isHost && !p.closed)
                  TextButton(
                    onPressed: widget.socket.closePoll,
                    child: const Text('بستن', style: TextStyle(fontSize: 12)),
                  ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, size: 18, color: Fox.muted),
                  onPressed: () => setState(() => _pollDismissed = true),
                ),
              ],
            ),
            for (int i = 0; i < p.options.length; i++)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: InkWell(
                  onTap: p.closed ? null : () => widget.socket.votePoll(i),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${p.options[i]} — ${i < p.counts.length ? p.counts[i] : 0}',
                        style: const TextStyle(fontSize: 13),
                      ),
                      const SizedBox(height: 3),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          minHeight: 6,
                          value: total == 0
                              ? 0
                              : (i < p.counts.length ? p.counts[i] : 0) / total,
                          backgroundColor: Fox.surface2,
                          color: Fox.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (p.closed)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('نظرسنجی بسته شد',
                    style: TextStyle(fontSize: 11, color: Fox.muted)),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _onMenu(String v) async {
    switch (v) {
      case 'file':
        await _pickVideo();
        break;
      case 'sub':
        await _pickSubtitle();
        break;
      case 'url':
        await _openUrlDialog();
        break;
      case 'cd':
        widget.socket.countdown(3);
        break;
      case 'poll':
        await _pollDialog();
        break;
      case 'lan':
        await Clipboard.setData(ClipboardData(text: _lanUrl));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('لینک وای‌فای کپی شد: $_lanUrl')),
          );
        }
        break;
      case 'exit':
        if (await _confirmExit()) await _exit();
        break;
    }
  }

  Future<void> _pollDialog() async {
    final TextEditingController q = TextEditingController();
    final TextEditingController o = TextEditingController();
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: Fox.surface,
        title: const Text('نظرسنجی فیلم'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(controller: q, decoration: const InputDecoration(hintText: 'سؤال')),
            const SizedBox(height: 8),
            TextField(
              controller: o,
              decoration:
                  const InputDecoration(hintText: 'گزینه‌ها با خط تیره: بله-خیر'),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(ctx, false), child: const Text('بی‌خیال')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true), child: const Text('بساز')),
        ],
      ),
    );
    if (ok == true) {
      final List<String> opts = o.text
          .split(RegExp(r'[-،,]'))
          .map((String s) => s.trim())
          .where((String s) => s.isNotEmpty)
          .toList();
      if (q.text.trim().isNotEmpty && opts.length >= 2) {
        setState(() => _pollDismissed = false);
        widget.socket.createPoll(q.text.trim(), opts);
      }
    }
    q.dispose();
    o.dispose();
  }

  Future<void> _showPeople() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Fox.surface,
      isScrollControlled: true,
      builder: (BuildContext ctx) => StreamBuilder<RoomStateModel>(
        stream: widget.socket.onState,
        initialData: _state,
        builder: (BuildContext ctx, AsyncSnapshot<RoomStateModel> snap) {
          final RoomStateModel st = snap.data ?? _state;
          final bool host = st.isHost(widget.socket.myId);
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.7,
              ),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.all(14),
                children: <Widget>[
                  const Text(
                    'افراد اتاق',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                  const SizedBox(height: 10),
                  if (host && st.pendingRequests.isNotEmpty) ...<Widget>[
                    const Text(
                      'در انتظار تأیید',
                      style: TextStyle(color: Fox.primary, fontSize: 13),
                    ),
                    for (final PendingRequest r in st.pendingRequests)
                      ListTile(
                        dense: true,
                        title: Text(r.name),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            IconButton(
                              icon: const Icon(Icons.check_circle, color: Fox.ok),
                              onPressed: () => widget.socket.approve(r.id),
                            ),
                            IconButton(
                              icon: const Icon(Icons.cancel, color: Fox.danger),
                              onPressed: () => widget.socket.reject(r.id),
                            ),
                          ],
                        ),
                      ),
                    const Divider(color: Fox.line),
                  ],
                  for (final ParticipantModel p in st.participants)
                    ListTile(
                      dense: true,
                      leading: Text(
                        p.isHost ? '👑' : '🙂',
                        style: const TextStyle(fontSize: 18),
                      ),
                      title: Text(p.name),
                      subtitle: p.inVoice
                          ? const Text(
                              'در حال صحبت',
                              style: TextStyle(color: Fox.ok, fontSize: 11),
                            )
                          : null,
                      trailing: (host && p.id != widget.socket.myId)
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                IconButton(
                                  tooltip:
                                      p.isMutedByHost ? 'باز کردن صدا' : 'ساکت کردن',
                                  icon: Icon(
                                    p.isMutedByHost
                                        ? Icons.volume_off_rounded
                                        : Icons.volume_up_rounded,
                                    color: p.isMutedByHost
                                        ? Fox.danger
                                        : Fox.muted,
                                  ),
                                  onPressed: () => widget.socket
                                      .muteUser(p.id, !p.isMutedByHost),
                                ),
                                IconButton(
                                  tooltip: 'اخراج',
                                  icon: const Icon(
                                    Icons.block_rounded,
                                    color: Fox.danger,
                                  ),
                                  onPressed: () => widget.socket.kick(p.id),
                                ),
                              ],
                            )
                          : null,
                    ),
                  if (host) ...<Widget>[
                    const Divider(color: Fox.line),
                    SwitchListTile(
                      dense: true,
                      value: st.chatLocked,
                      activeThumbColor: Fox.primary,
                      title: const Text('قفل گفتگو'),
                      onChanged: widget.socket.setChatLocked,
                    ),
                    SwitchListTile(
                      dense: true,
                      value: st.requireApproval,
                      activeThumbColor: Fox.primary,
                      title: const Text('ورود با تأیید من'),
                      onChanged: (bool v) =>
                          widget.socket.setOptions(requireApproval: v),
                    ),
                    SwitchListTile(
                      dense: true,
                      value: st.hostOnlyControl,
                      activeThumbColor: Fox.primary,
                      title: const Text('فقط من پخش را کنترل کنم'),
                      onChanged: (bool v) =>
                          widget.socket.setOptions(hostOnlyControl: v),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}