import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../core/models.dart';
import '../theme.dart';

class ChatPanel extends StatefulWidget {
  const ChatPanel({
    super.key,
    required this.messages,
    required this.myId,
    required this.locked,
    required this.muted,
    required this.onSend,
    required this.onReaction,
    required this.onVoiceNote,
  });

  final List<ChatMessageModel> messages;
  final String myId;
  final bool locked;
  final bool muted;
  final ValueChanged<String> onSend;
  final ValueChanged<String> onReaction;
  final void Function(Uint8List bytes, String mime, int seconds) onVoiceNote;

  @override
  State<ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends State<ChatPanel> {
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final AudioRecorder _noteRecorder = AudioRecorder();
  final Player _voicePlayer = Player();

  StreamSubscription<bool>? _completedSub;
  Timer? _noteTimer;

  int _lastMessageCount = 0;
  bool _trayOpen = false;
  bool _recording = false;
  int _recSeconds = 0;
  String? _playingVoiceId;
  final List<String> _tempFiles = <String>[];

  static const List<String> _reactions = <String>['❤️', '😂', '😮', '🔥', '👏'];
  static const List<String> _quick = <String>[
    'صداش نمیاد',
    'یه لحظه نگه‌دار',
    'آماده‌ام',
    'عقبی، جلو بزن',
  ];

  @override
  void initState() {
    super.initState();
    _lastMessageCount = widget.messages.length;
    // One managed subscription; reset ONLY on a real completion, never with .first.
    _completedSub = _voicePlayer.stream.completed.listen((bool completed) {
      if (completed && mounted) {
        setState(() => _playingVoiceId = null);
      }
    });
  }

  @override
  void didUpdateWidget(covariant ChatPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Auto-scroll ONLY on genuinely new messages, never on playback sync rebuilds.
    if (widget.messages.length > _lastMessageCount) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
        }
      });
    }
    _lastMessageCount = widget.messages.length;
  }

  void _send() {
    final String text = _input.text.trim();
    if (text.isEmpty) return;
    widget.onSend(text);
    _input.clear();
  }

  Future<void> _toggleNote() async {
    if (_recording) {
      await _stopNote();
      return;
    }
    if (!await _noteRecorder.hasPermission()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('اجازهٔ میکروفون داده نشد.')),
        );
      }
      return;
    }
    final Directory dir = await getTemporaryDirectory();
    final String path =
        '${dir.path}${Platform.pathSeparator}note_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _noteRecorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc, sampleRate: 44100, numChannels: 1),
      path: path,
    );
    if (!mounted) return;
    setState(() {
      _recording = true;
      _recSeconds = 0;
    });
    _noteTimer?.cancel();
    _noteTimer = Timer.periodic(const Duration(seconds: 1), (Timer t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _recSeconds++);
      if (_recSeconds >= 60) _stopNote();
    });
  }

  Future<void> _stopNote() async {
    _noteTimer?.cancel();
    _noteTimer = null;
    final String? path = await _noteRecorder.stop();
    final int seconds = _recSeconds;
    if (mounted) {
      setState(() {
        _recording = false;
        _recSeconds = 0;
      });
    }
    if (path == null) return;
    final File f = File(path);
    if (!await f.exists()) return;
    final Uint8List bytes = await f.readAsBytes();
    try {
      await f.delete();
    } catch (_) {}
    if (bytes.lengthInBytes < 600 || seconds < 1) return;
    widget.onVoiceNote(bytes, 'audio/mp4', seconds);
  }

  Future<void> _playVoice(ChatMessageModel m) async {
    if (_playingVoiceId == m.id) {
      await _voicePlayer.stop();
      if (mounted) setState(() => _playingVoiceId = null);
      return;
    }
    final String? b64 = m.audioBase64;
    if (b64 == null || b64.isEmpty) return;
    try {
      final Directory dir = await getTemporaryDirectory();
      final String mime = (m.audioMime ?? '').toLowerCase();
      final String ext = mime.contains('webm')
          ? 'webm'
          : mime.contains('ogg')
              ? 'ogg'
              : mime.contains('wav')
                  ? 'wav'
                  : 'm4a';
      final String path = '${dir.path}${Platform.pathSeparator}play_${m.id}.$ext';
      final File f = File(path);
      await f.writeAsBytes(base64Decode(b64), flush: true);
      _tempFiles.add(path);
      await _voicePlayer.open(Media(path));
      await _voicePlayer.play();
      if (mounted) setState(() => _playingVoiceId = m.id);
    } catch (_) {
      if (mounted) setState(() => _playingVoiceId = null);
    }
  }

  String _hhmm(int ts) {
    final DateTime d = DateTime.fromMillisecondsSinceEpoch(ts);
    return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _noteTimer?.cancel();
    _completedSub?.cancel();
    _input.dispose();
    _scroll.dispose();
    _voicePlayer.dispose();
    _noteRecorder.dispose();
    for (final String p in _tempFiles) {
      try {
        final File f = File(p);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool blocked = widget.muted || widget.locked;
    return Column(
      children: <Widget>[
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            itemCount: widget.messages.length,
            itemBuilder: (BuildContext context, int i) => _bubble(widget.messages[i]),
          ),
        ),
        if (_trayOpen)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            color: Fox.surface,
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final String e in _reactions)
                  _chip(e, () => widget.onReaction(e), big: true),
                for (final String q in _quick)
                  _chip(q, () {
                    if (!blocked) widget.onSend(q);
                  }),
              ],
            ),
          ),
        Container(
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
          decoration: const BoxDecoration(
            color: Fox.surface,
            border: Border(top: BorderSide(color: Fox.line)),
          ),
          child: Row(
            children: <Widget>[
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _trayOpen = !_trayOpen),
                icon: Icon(
                  _trayOpen
                      ? Icons.keyboard_arrow_down_rounded
                      : Icons.emoji_emotions_outlined,
                  color: _trayOpen ? Fox.primary : Fox.muted,
                ),
              ),
              Expanded(
                child: _recording
                    ? Row(
                        children: <Widget>[
                          const Icon(Icons.fiber_manual_record,
                              color: Fox.danger, size: 14),
                          const SizedBox(width: 6),
                          Text('در حال ضبط… ${_recSeconds}s / 60',
                              style: const TextStyle(fontSize: 13)),
                        ],
                      )
                    : TextField(
                        controller: _input,
                        enabled: !blocked,
                        maxLength: 500,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        decoration: InputDecoration(
                          counterText: '',
                          isDense: true,
                          hintText: widget.muted
                              ? 'میزبان تو را ساکت کرده'
                              : widget.locked
                                  ? 'گفتگو قفل است'
                                  : 'پیام…',
                        ),
                      ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'پیام صوتی',
                onPressed: blocked ? null : _toggleNote,
                icon: Icon(
                  _recording ? Icons.stop_circle_rounded : Icons.mic_none_rounded,
                  color: _recording ? Fox.danger : Fox.muted,
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: blocked ? null : _send,
                icon: const Icon(Icons.send_rounded, color: Fox.primary),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _chip(String label, VoidCallback onTap, {bool big = false}) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: Fox.surface2,
            border: Border.all(color: Fox.line),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(label, style: TextStyle(fontSize: big ? 18 : 13)),
        ),
      );

  Widget _bubble(ChatMessageModel m) {
    if (m.isSystem) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Center(
          child: Text(m.text, style: const TextStyle(color: Fox.muted, fontSize: 11)),
        ),
      );
    }
    final bool mine = m.senderId == widget.myId;
    final bool playing = _playingVoiceId == m.id;
    return Align(
      alignment: mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: mine ? const Color(0xFF223042) : Fox.surface2,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              m.name,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: mine ? Fox.ok : Fox.primary,
              ),
            ),
            const SizedBox(height: 2),
            if (m.isPlayableVoice)
              InkWell(
                onTap: () => _playVoice(m),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      playing
                          ? Icons.stop_circle_rounded
                          : Icons.play_circle_fill_rounded,
                      color: playing ? Fox.ok : Fox.primary,
                      size: 28,
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.graphic_eq_rounded, color: Fox.muted, size: 18),
                    const SizedBox(width: 6),
                    Text(
                      playing ? 'در حال پخش...' : '${m.durationSec} ثانیه',
                      style: TextStyle(
                        fontSize: 12,
                        color: playing ? Fox.ok : Fox.muted,
                      ),
                    ),
                  ],
                ),
              )
            else if (m.isArchivedVoice)
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.mic_off_rounded, color: Fox.muted, size: 16),
                  SizedBox(width: 6),
                  Text('پیام صوتی (قبل از ورود تو)',
                      style: TextStyle(fontSize: 12, color: Fox.muted)),
                ],
              )
            else
              Text(m.text, style: const TextStyle(fontSize: 14, height: 1.5)),
            const SizedBox(height: 2),
            Text(_hhmm(m.ts), style: const TextStyle(fontSize: 9, color: Fox.muted)),
          ],
        ),
      ),
    );
  }
}