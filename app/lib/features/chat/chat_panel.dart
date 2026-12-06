import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:flutter/material.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/room_models.dart';
import '../../core/services/socket_service.dart';
import '../../core/theme/app_theme.dart';

class ChatPanel extends StatefulWidget {
  final SocketService socketService;
  final AppStrings strings;
  final bool compactOverlay;

  const ChatPanel({
    super.key,
    required this.socketService,
    required this.strings,
    this.compactOverlay = false,
  });

  @override
  State<ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends State<ChatPanel> {
  static const List<String> _quickPhrasesFa = [
    '😍 این صحنه رو!',
    '😂 دوباره ببین!',
    '😱 یا خدا!',
    '🔥 چه خفن بود!',
  ];
  static const List<String> _quickPhrasesEn = [
    '😍 Look at this!',
    '😂 Replay that!',
    '😱 OMG!',
    '🔥 So good!',
  ];

  String _formatMsgTime(int ms) {
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  Future<void> _togglePlayVoiceNote(ChatMessageModel msg) async {
    if (msg.audioBase64 == null || msg.audioBase64!.isEmpty) return;
    if (_playingVoiceId == msg.id) {
      await _voicePlayer?.stop();
      if (mounted) setState(() => _playingVoiceId = null);
      return;
    }
    try {
      _voicePlayer ??= Player();
      final bytes = base64Decode(msg.audioBase64!);
      final dir = await getTemporaryDirectory();
      final mime = (msg.audioMime ?? '').toLowerCase();
      final ext = (mime.contains('mp4') || mime.contains('m4a') || mime.contains('aac')) ? 'm4a' : (mime.contains('ogg') ? 'ogg' : 'webm');
      final file = File('${dir.path}${Platform.pathSeparator}vn_${msg.id}.$ext');
      await file.writeAsBytes(bytes, flush: true);
      await _voiceCompletedSub?.cancel();
      if (mounted) setState(() => _playingVoiceId = msg.id);
      _voiceCompletedSub = _voicePlayer!.stream.completed.listen((completed) {
        if (completed && mounted && _playingVoiceId == msg.id) {
          setState(() => _playingVoiceId = null);
        }
      });
      await _voicePlayer!.open(Media(file.path), play: true);
      final safetySec = ((msg.durationSec ?? 5) + 4).clamp(5, 65);
      Future.delayed(Duration(seconds: safetySec), () {
        if (mounted && _playingVoiceId == msg.id) {
          setState(() => _playingVoiceId = null);
        }
      });
    } catch (_) {
      if (mounted) setState(() => _playingVoiceId = null);
    }
  }

  static const List<String> _reactions = [
    '😂',
    '😮',
    '😢',
    '🔥',
    '❤️',
    '👏',
    '🍿',
    '🤯',
  ];

  final TextEditingController _msgController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  int _selectedTab = 0; // 0 = Chat, 1 = Poll, 2 = Queue
  int _lastMessageCount = 0;
  bool _showEmojiTray = false;
  StreamSubscription<TypingEventModel>? _typingSub;
  String? _typingUserName;
  Timer? _typingClearTimer;
  Timer? _localTypingThrottle;
  bool _isLocalTyping = false;
  Player? _voicePlayer;
  String? _playingVoiceId;
  StreamSubscription<bool>? _voiceCompletedSub;
  final AudioRecorder _voiceRecorder = AudioRecorder();
  bool _isRecordingVoice = false;
  int _recordSec = 0;
  Timer? _recordTimer;
  String? _recordPath;

  Future<void> _toggleVoiceNoteRecording(AppStrings s) async {
    if (_isRecordingVoice) {
      await _finishVoiceNoteRecording(s);
      return;
    }
    final room = widget.socketService.room;
    if (room == null) return;
    if (room.chatLocked && !widget.socketService.isHost) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(s.fa ? '🔒 چت توسط میزبان بسته شده است.' : '🔒 Chat is locked by host.')),
        );
      }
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
      final permitted = await _voiceRecorder.hasPermission();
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
      final dir = await getTemporaryDirectory();
      final path = '${dir.path}${Platform.pathSeparator}bebineem_vn_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _voiceRecorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 32000,
          sampleRate: 16000,
          numChannels: 1,
          echoCancel: true,
          noiseSuppress: true,
          autoGain: true,
        ),
        path: path,
      );
      if (!mounted) return;
      setState(() {
        _isRecordingVoice = true;
        _recordSec = 0;
        _recordPath = path;
      });
      _recordTimer?.cancel();
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _recordSec += 1);
        if (_recordSec >= 60) {
          _finishVoiceNoteRecording(s);
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() => _isRecordingVoice = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(s.fa ? 'امکان ضبط صدا روی این دستگاه وجود نداشت.' : 'Could not start recording.'),
            backgroundColor: AppTheme.accent,
          ),
        );
      }
    }
  }

  Future<void> _finishVoiceNoteRecording(AppStrings s) async {
    _recordTimer?.cancel();
    _recordTimer = null;
    final dur = _recordSec < 1 ? 1 : _recordSec;
    if (mounted) setState(() => _isRecordingVoice = false);
    try {
      final savedPath = await _voiceRecorder.stop() ?? _recordPath;
      if (savedPath == null) return;
      final file = File(savedPath);
      if (!await file.exists()) return;
      final bytes = await file.readAsBytes();
      try {
        await file.delete();
      } catch (_) {}
      if (bytes.length < 250) return;
      final b64 = base64Encode(bytes);
      if (b64.length > 880000) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(s.fa ? 'پیام صوتی بیش از حد طولانی است.' : 'Voice note is too long.')),
          );
        }
        return;
      }
      widget.socketService.sendVoiceMessage(
        audioBase64: b64,
        audioMime: 'audio/mp4',
        durationSec: dur,
      );
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    widget.socketService.addListener(_onUpdate);
    _typingSub = widget.socketService.typingUpdates.listen((evt) {
      if (!mounted) return;
      _typingClearTimer?.cancel();
      if (evt.isTyping) {
        setState(() => _typingUserName = evt.senderName);
        _typingClearTimer = Timer(const Duration(seconds: 3), () {
          if (mounted) setState(() => _typingUserName = null);
        });
      } else if (_typingUserName == evt.senderName) {
        setState(() => _typingUserName = null);
      }
    });
  }

  void _onUpdate() {
    if (!mounted) return;
    final count = widget.socketService.room?.recentMessages.length ?? 0;
    final hasNewMessage = count > _lastMessageCount;
    _lastMessageCount = count;
    setState(() {});
    if (hasNewMessage && _selectedTab == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients) {
          _scrollController.animateTo(
            _scrollController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  void _onTextChanged(String val) {
    final hasText = val.trim().isNotEmpty;
    if (hasText && !_isLocalTyping) {
      _isLocalTyping = true;
      widget.socketService.sendTyping(true);
    }
    _localTypingThrottle?.cancel();
    _localTypingThrottle = Timer(const Duration(seconds: 2), () {
      if (_isLocalTyping) {
        _isLocalTyping = false;
        widget.socketService.sendTyping(false);
      }
    });
  }

  void _submitChat() {
    final text = _msgController.text.trim();
    if (text.isEmpty) return;
    if (_isLocalTyping) {
      _isLocalTyping = false;
      widget.socketService.sendTyping(false);
    }
    widget.socketService.sendChatMessage(text);
    _msgController.clear();
  }

  Future<void> _openCreatePollDialog(AppStrings s) async {
    final qCtrl = TextEditingController();
    final optCtrls = [
      TextEditingController(),
      TextEditingController(),
      TextEditingController(),
    ];

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: Text(s.createPollBtn),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: qCtrl,
                decoration: InputDecoration(hintText: s.pollQuestionHint),
              ),
              const SizedBox(height: 12),
              for (int i = 0; i < optCtrls.length; i++) ...[
                TextField(
                  controller: optCtrls[i],
                  decoration: InputDecoration(hintText: s.pollOptionHint(i + 1)),
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          ElevatedButton(
            onPressed: () {
              final q = qCtrl.text.trim();
              final opts = optCtrls
                  .map((c) => c.text.trim())
                  .where((t) => t.isNotEmpty)
                  .toList();
              if (q.isNotEmpty && opts.length >= 2) {
                widget.socketService.createPoll(question: q, options: opts);
                Navigator.pop(ctx);
              }
            },
            child: Text(s.createBtn),
          ),
        ],
      ),
    );

    qCtrl.dispose();
    for (final c in optCtrls) {
      c.dispose();
    }
  }

  Future<void> _openAddQueueDialog(AppStrings s) async {
    final urlCtrl = TextEditingController();
    final titleCtrl = TextEditingController();

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: Text(s.addToQueueBtn),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Directionality(
              textDirection: TextDirection.ltr,
              child: TextField(
                controller: urlCtrl,
                decoration: const InputDecoration(
                  hintText: 'https://example.com/episode2.mkv',
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: titleCtrl,
              decoration: InputDecoration(hintText: s.movieNameOptional),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          ElevatedButton(
            onPressed: () {
              final url = urlCtrl.text.trim();
              if (url.isNotEmpty) {
                widget.socketService.addToQueue(
                  url: url,
                  title: titleCtrl.text.trim().isEmpty
                      ? s.directLinkTooltip
                      : titleCtrl.text.trim(),
                );
                Navigator.pop(ctx);
              }
            },
            child: Text(s.addToQueueBtn),
          ),
        ],
      ),
    );
    urlCtrl.dispose();
    titleCtrl.dispose();
  }

  @override
  void dispose() {
    widget.socketService.removeListener(_onUpdate);
    _typingSub?.cancel();
    _typingClearTimer?.cancel();
    _localTypingThrottle?.cancel();
    _recordTimer?.cancel();
    _voiceRecorder.dispose();
    _voiceCompletedSub?.cancel();
    _voicePlayer?.dispose();
    _msgController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    final room = widget.socketService.room;
    final pollCount = (room?.poll != null && room!.poll!.isOpen) ? 1 : 0;
    final queueCount = room?.queue.length ?? 0;

    return Container(
      decoration: BoxDecoration(
        color: widget.compactOverlay ? Colors.black.withOpacity(0.76) : AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF23293A)),
      ),
      child: Column(
        children: [
          // Top Segmented Tabs: Chat | Poll | Queue
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0xFF23293A))),
            ),
            child: Row(
              children: [
                _buildTabButton(0, Icons.chat_bubble_outline, s.tabChat, 0),
                const SizedBox(width: 4),
                _buildTabButton(1, Icons.poll_outlined, s.tabPoll, pollCount),
                const SizedBox(width: 4),
                _buildTabButton(
                  2,
                  Icons.queue_play_next_rounded,
                  s.tabQueue,
                  queueCount,
                ),
              ],
            ),
          ),
          if (_selectedTab == 0) ...[
            if (_showEmojiTray)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Color(0xFF23293A))),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _reactions
                      .map(
                        (emoji) => InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () => widget.socketService.sendReaction(emoji),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 4,
                            ),
                            child: Text(emoji, style: const TextStyle(fontSize: 19)),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ),
            Expanded(child: _buildChatBody(s, room)),
          ] else if (_selectedTab == 1) ...[
            Expanded(child: _buildPollBody(s, room)),
          ] else ...[
            Expanded(child: _buildQueueBody(s, room)),
          ],
        ],
      ),
    );
  }

  Widget _buildTabButton(int index, IconData icon, String label, int badge) {
    final active = _selectedTab == index;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => setState(() => _selectedTab = index),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 6),
          decoration: BoxDecoration(
            color: active
                ? AppTheme.primary.withOpacity(0.18)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: active
                  ? AppTheme.primary.withOpacity(0.5)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 15,
                color: active ? AppTheme.primary : AppTheme.textSecondary,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active ? AppTheme.primary : AppTheme.textSecondary,
                  ),
                ),
              ),
              if (badge > 0) ...[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: AppTheme.primary,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '$badge',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChatBody(AppStrings s, RoomStateModel? room) {
    final messages = room?.recentMessages ?? const [];
    final myId = widget.socketService.socketId;

    return Column(
      children: [
        Expanded(
          child: messages.isEmpty
              ? Center(
                  child: Text(
                    s.chatEmpty,
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                )
              : ListView.builder(
                  controller: _scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final msg = messages[index];
                    final isMe = msg.senderId == myId;
                    return Align(
                      alignment:
                          isMe ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        constraints: BoxConstraints(
                          maxWidth: widget.compactOverlay ? 195 : 260,
                        ),
                        decoration: BoxDecoration(
                          color: isMe
                              ? AppTheme.primary.withOpacity(0.18)
                              : AppTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isMe
                                ? AppTheme.primary.withOpacity(0.4)
                                : const Color(0xFF2B3245),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    msg.senderName,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: isMe
                                          ? AppTheme.primary
                                          : AppTheme.textSecondary,
                                    ),
                                  ),
                                ),
                                if (msg.sentAtMs > 0) ...[
                                  const SizedBox(width: 8),
                                  Text(
                                    _formatMsgTime(msg.sentAtMs),
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 3),
                            if (msg.audioBase64 != null && msg.audioBase64!.isNotEmpty)
                              InkWell(
                                onTap: () => _togglePlayVoiceNote(msg),
                                borderRadius: BorderRadius.circular(10),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 180),
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: _playingVoiceId == msg.id
                                        ? AppTheme.success.withOpacity(0.22)
                                        : AppTheme.primary.withOpacity(0.16),
                                    borderRadius: BorderRadius.circular(10),
                                    border: _playingVoiceId == msg.id
                                        ? Border.all(color: AppTheme.success.withOpacity(0.7))
                                        : null,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        _playingVoiceId == msg.id
                                            ? Icons.stop_circle_rounded
                                            : Icons.play_circle_fill_rounded,
                                        color: _playingVoiceId == msg.id
                                            ? AppTheme.success
                                            : AppTheme.primary,
                                        size: 22,
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          _playingVoiceId == msg.id
                                              ? (s.fa ? 'در حال پخش...' : 'Playing...')
                                              : (s.fa
                                                  ? 'پیام صوتی (${msg.durationSec ?? 1} ثانیه)'
                                                  : 'Voice note (${msg.durationSec ?? 1}s)'),
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: _playingVoiceId == msg.id
                                                ? AppTheme.success
                                                : null,
                                          ),
                                        ),
                                      ),
                                      if (_playingVoiceId == msg.id) ...[
                                        const SizedBox(width: 6),
                                        const Icon(
                                          Icons.graphic_eq_rounded,
                                          size: 16,
                                          color: AppTheme.success,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              )
                            else if (msg.durationSec != null)
                              Text(
                                s.fa
                                    ? '🎤 پیام صوتی آرشیوشده (${msg.durationSec} ثانیه)'
                                    : '🎤 Archived voice note (${msg.durationSec}s)',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontStyle: FontStyle.italic,
                                  color: AppTheme.textSecondary,
                                ),
                              )
                            else
                              Text(msg.text, style: const TextStyle(fontSize: 13)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        if (!widget.compactOverlay && _showEmojiTray)
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              children: (s.fa ? _quickPhrasesFa : _quickPhrasesEn).map((phrase) {
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: ActionChip(
                    label: Text(phrase, style: const TextStyle(fontSize: 11)),
                    backgroundColor: AppTheme.surfaceElevated,
                    side: const BorderSide(color: Color(0xFF2B3245)),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onPressed: () => widget.socketService.sendChatMessage(phrase),
                  ),
                );
              }).toList(),
            ),
          ),
        if (_typingUserName != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            child: Align(
              alignment: Alignment.centerRight,
              child: Text(
                s.typingIndicator(_typingUserName!),
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTheme.primary,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Row(
            children: [
              IconButton(
                onPressed: () => setState(() => _showEmojiTray = !_showEmojiTray),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                icon: Icon(
                  _showEmojiTray
                      ? Icons.keyboard_hide_rounded
                      : Icons.emoji_emotions_outlined,
                  size: 20,
                  color: _showEmojiTray ? AppTheme.primary : AppTheme.textSecondary,
                ),
                tooltip: s.fa ? 'ایموجی و پیام سریع' : 'Emojis & quick replies',
              ),
              const SizedBox(width: 4),
              Expanded(
                child: (room != null && room.chatLocked && !widget.socketService.isHost)
                    ? Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFF2B3245)),
                        ),
                        child: Text(
                          s.fa ? '🔒 چت توسط میزبان بسته شده است' : '🔒 Chat locked by host',
                          style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                        ),
                      )
                    : TextField(
                  controller: _msgController,
                  onChanged: _onTextChanged,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _submitChat(),
                  decoration: InputDecoration(
                    hintText: s.chatHint,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (room == null || !room.chatLocked || widget.socketService.isHost) ...[
                InkWell(
                  onTap: () => _toggleVoiceNoteRecording(s),
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: _isRecordingVoice ? 10 : 8,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: _isRecordingVoice
                          ? AppTheme.accent
                          : AppTheme.surfaceElevated,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: _isRecordingVoice
                            ? AppTheme.accent
                            : const Color(0xFF2B3245),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _isRecordingVoice
                              ? Icons.stop_rounded
                              : Icons.mic_rounded,
                          size: 18,
                          color: _isRecordingVoice
                              ? Colors.white
                              : AppTheme.primary,
                        ),
                        if (_isRecordingVoice) ...[
                          const SizedBox(width: 4),
                          Text(
                            '${_recordSec}s',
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
                ),
                const SizedBox(width: 6),
                IconButton.filled(
                  onPressed: _submitChat,
                  style: IconButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.send_rounded, size: 18),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPollBody(AppStrings s, RoomStateModel? room) {
    final poll = room?.poll;
    final myId = widget.socketService.socketId;

    if (poll == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.poll_outlined, size: 42, color: AppTheme.primary),
              const SizedBox(height: 10),
              Text(
                s.noPollYet,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: () => _openCreatePollDialog(s),
                icon: const Icon(Icons.add, size: 18),
                label: Text(s.createPollBtn),
              ),
            ],
          ),
        ),
      );
    }

    final totalVotes = poll.totalVotes;

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  poll.question,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (!poll.isOpen)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppTheme.accent.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    s.pollClosedBadge,
                    style: const TextStyle(fontSize: 11, color: AppTheme.accent),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            s.totalVotesLabel(totalVotes),
            style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ListView.separated(
              itemCount: poll.options.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, idx) {
                final opt = poll.options[idx];
                final pct = totalVotes > 0
                    ? (opt.voterIds.length / totalVotes)
                    : 0.0;
                final votedByMe = myId != null && opt.voterIds.contains(myId);

                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: poll.isOpen
                      ? () => widget.socketService.votePoll(opt.id)
                      : null,
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceElevated,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: votedByMe
                            ? AppTheme.primary
                            : const Color(0xFF2B3245),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                opt.text,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Text(
                              '${(pct * 100).round()}%',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: votedByMe
                                    ? AppTheme.primary
                                    : AppTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: pct,
                            minHeight: 6,
                            backgroundColor: const Color(0xFF23293A),
                            valueColor: AlwaysStoppedAnimation<Color>(
                              votedByMe
                                  ? AppTheme.primary
                                  : AppTheme.primary.withOpacity(0.55),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _openCreatePollDialog(s),
                  icon: const Icon(Icons.add, size: 16),
                  label: Text(s.createPollBtn, style: const TextStyle(fontSize: 12)),
                ),
              ),
              if (poll.isOpen && widget.socketService.canControl) ...[
                const SizedBox(width: 8),
                TextButton(
                  onPressed: widget.socketService.closePoll,
                  child: Text(
                    s.closePollBtn,
                    style: const TextStyle(color: AppTheme.accent, fontSize: 12),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildQueueBody(AppStrings s, RoomStateModel? room) {
    final queue = room?.queue ?? const [];
    final canControl = widget.socketService.canControl;

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (queue.isEmpty)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.queue_play_next_rounded,
                      size: 40,
                      color: AppTheme.primary,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      s.queueEmpty,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            Expanded(
              child: ListView.separated(
                itemCount: queue.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, idx) {
                  final item = queue[idx];
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceElevated,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF2B3245)),
                    ),
                    child: Row(
                      children: [
                        Text(
                          '${idx + 1}.',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                item.addedBy,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (canControl)
                          IconButton(
                            icon: const Icon(
                              Icons.delete_outline,
                              size: 18,
                              color: AppTheme.textSecondary,
                            ),
                            onPressed: () =>
                                widget.socketService.removeFromQueue(item.id),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          if (canControl) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _openAddQueueDialog(s),
                    icon: const Icon(Icons.add_link, size: 16),
                    label: Text(s.addToQueueBtn, style: const TextStyle(fontSize: 12)),
                  ),
                ),
                if (queue.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: widget.socketService.playNextFromQueue,
                    icon: const Icon(Icons.skip_next, size: 16),
                    label: Text(s.playNextBtn, style: const TextStyle(fontSize: 12)),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}
