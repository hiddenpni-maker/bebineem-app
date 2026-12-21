import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/room_models.dart';
import '../../core/services/socket_service.dart';
import '../../core/theme/app_theme.dart';
import '../subtitle/persian_srt_fixer.dart';
import 'sync_engine.dart';

class BebineemPlayer extends StatefulWidget {
  final SocketService socketService;
  final AppStrings strings;
  final String? localFilePath;
  final bool isFullscreen;
  final VoidCallback onToggleFullscreen;
  final VoidCallback? onToggleFullscreenChat;
  final bool isFullscreenChatOpen;
  final VoidCallback onPickLocalFile;
  final VoidCallback onLanShareFile;
  final VoidCallback onEnterDirectUrl;

  const BebineemPlayer({
    super.key,
    required this.socketService,
    required this.strings,
    required this.localFilePath,
    required this.isFullscreen,
    required this.onToggleFullscreen,
    this.onToggleFullscreenChat,
    this.isFullscreenChatOpen = false,
    required this.onPickLocalFile,
    required this.onLanShareFile,
    required this.onEnterDirectUrl,
  });

  @override
  State<BebineemPlayer> createState() => BebineemPlayerState();
}

class BebineemPlayerState extends State<BebineemPlayer> {
  Future<void> forceResyncNow() async {
    final room = widget.socketService.room;
    if (room == null) return;
    await _applyRemotePlayback(room.playback);
  }
  late final Player _player;
  late final VideoController _videoController;

  StreamSubscription<PlaybackStateModel>? _playbackSub;
  StreamSubscription<SubtitleModel>? _subtitleSub;
  StreamSubscription<FloatingReactionModel>? _reactionSub;
  StreamSubscription<CountdownEventModel>? _countdownSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;
  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<bool>? _playingSub;

  Timer? _driftTimer;
  Timer? _countdownTimer;
  Timer? _seekFlashTimer;
  Timer? _controlsHideTimer;
  bool _controlsVisible = true;

  String? _loadedSourceKey;
  bool _applyingRemoteSync = false;
  bool _isBufferingLocal = false;
  bool _isPlayingLocal = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _currentRate = 1.0;
  double _volume = 100.0;
  double _subtitleFontSize = 22.0;
  String? _syncBadgeOverride;
  bool _isDraggingSlider = false;
  double _dragSliderValue = 0.0;
  int _countdownValue = 0;
  String? _seekFlashText;

  final List<_ActiveReaction> _activeReactions = [];

  @override
  void initState() {
    super.initState();
    _player = Player(
      configuration: const PlayerConfiguration(
        title: 'Bebineem',
      ),
    );
    _videoController = VideoController(_player);

    _bindPlayerStreams();
    _bindSocketStreams();

    _driftTimer = Timer.periodic(
      const Duration(milliseconds: 1200),
      (_) => _runSmoothDriftCheck(),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncMediaSourceIfNeeded();
      final room = widget.socketService.room;
      if (room?.subtitle != null) {
        _applySubtitle(room!.subtitle!);
      }
    });
  }

  @override
  void didUpdateWidget(covariant BebineemPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.localFilePath != widget.localFilePath) {
      _syncMediaSourceIfNeeded();
    }
  }

  void _bindPlayerStreams() {
    _positionSub = _player.stream.position.listen((pos) {
      if (!mounted) return;
      setState(() => _position = pos);
    });

    _durationSub = _player.stream.duration.listen((dur) {
      if (!mounted) return;
      setState(() => _duration = dur);
      if (dur.inSeconds > 1) {
        widget.socketService.reportLocalDuration(dur.inMilliseconds / 1000.0);
      }
    });

    _playingSub = _player.stream.playing.listen((playing) {
      if (!mounted) return;
      setState(() {
        _isPlayingLocal = playing;
        if (!playing) _controlsVisible = true;
      });
      if (playing) _showControlsTemporarily();
    });

    _bufferingSub = _player.stream.buffering.listen((buffering) {
      if (_isBufferingLocal == buffering) return;
      _isBufferingLocal = buffering;
      if (_loadedSourceKey != null) {
        widget.socketService.sendBufferingState(buffering);
      }
    });
  }

  void _bindSocketStreams() {
    widget.socketService.addListener(_onRoomChanged);

    _playbackSub = widget.socketService.playbackUpdates.listen((playback) {
      _applyRemotePlayback(playback);
    });

    _subtitleSub = widget.socketService.subtitleUpdates.listen((subtitle) {
      _applySubtitle(subtitle);
    });

    _reactionSub = widget.socketService.reactionUpdates.listen((reaction) {
      if (!mounted) return;
      final item = _ActiveReaction(reaction: reaction);
      setState(() => _activeReactions.add(item));
      Future.delayed(const Duration(milliseconds: 2600), () {
        if (!mounted) return;
        setState(() => _activeReactions.remove(item));
      });
    });

    _countdownSub = widget.socketService.countdownUpdates.listen((evt) {
      if (!mounted) return;
      _startCountdownOverlay(evt.seconds);
    });
  }

  void _startCountdownOverlay(int seconds) {
    _countdownTimer?.cancel();
    setState(() => _countdownValue = seconds);
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_countdownValue <= 1) {
        t.cancel();
        setState(() => _countdownValue = 0);
        // If host triggered countdown while paused, auto-start playback at 0!
        if (widget.socketService.isHost &&
            _loadedSourceKey != null &&
            !_isPlayingLocal) {
          _togglePlayPause();
        }
      } else {
        setState(() => _countdownValue -= 1);
      }
    });
  }

  void _showControlsTemporarily() {
    _controlsHideTimer?.cancel();
    if (mounted && !_controlsVisible) {
      setState(() => _controlsVisible = true);
    }
    if (_isPlayingLocal && !_isDraggingSlider) {
      _controlsHideTimer = Timer(const Duration(seconds: 3), () {
        if (mounted && _isPlayingLocal && !_isDraggingSlider) {
          setState(() => _controlsVisible = false);
        }
      });
    }
  }

  void _flashSeek(String text) {
    _seekFlashTimer?.cancel();
    _controlsHideTimer?.cancel();
    setState(() => _seekFlashText = text);
    _seekFlashTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _seekFlashText = null);
    });
  }

  void _onRoomChanged() {
    if (!mounted) return;
    _syncMediaSourceIfNeeded();
    setState(() {});
  }

  Future<void> _syncMediaSourceIfNeeded() async {
    final room = widget.socketService.room;
    if (room == null) return;

    String? targetUri;
    if (room.media.mode == MediaMode.url &&
        (room.media.url?.isNotEmpty ?? false)) {
      targetUri = room.media.url;
    } else if (widget.localFilePath != null &&
        widget.localFilePath!.isNotEmpty) {
      targetUri = widget.localFilePath;
    }

    if (targetUri == null || targetUri == _loadedSourceKey) return;

    _loadedSourceKey = targetUri;
    _applyingRemoteSync = true;
    try {
      await _player.open(Media(targetUri), play: false);
      if (room.subtitle != null) {
        await _applySubtitle(room.subtitle!);
      }
      await _applyRemotePlayback(room.playback);
    } finally {
      _applyingRemoteSync = false;
    }
  }

  Future<void> _applyRemotePlayback(PlaybackStateModel playback) async {
    if (_loadedSourceKey == null) return;
    _applyingRemoteSync = true;
    try {
      final targetSec = SmoothSyncEngine.computeTargetPositionSec(
        playback,
        widget.socketService.estimatedServerNowMs,
      );
      final localSec = _position.inMilliseconds / 1000.0;
      final drift = (targetSec - localSec).abs();

      if (drift > 1.0) {
        await _player.seek(Duration(milliseconds: (targetSec * 1000).round()));
      }

      if (_currentRate != 1.0) {
        _currentRate = 1.0;
        await _player.setRate(1.0);
      }

      if (playback.isPlaying && !_isPlayingLocal) {
        await _player.play();
      } else if (!playback.isPlaying && _isPlayingLocal) {
        await _player.pause();
      }

      if (mounted) {
        setState(() {
          if (playback.pausedForBuffer) {
            _syncBadgeOverride = widget.strings.waitingBufferBadge(
              playback.bufferingUserName ?? '...',
            );
          } else {
            _syncBadgeOverride = widget.strings.syncedBadge;
          }
        });
      }
    } finally {
      _applyingRemoteSync = false;
    }
  }

  Future<void> _runSmoothDriftCheck() async {
    final room = widget.socketService.room;
    if (room == null || _loadedSourceKey == null || _applyingRemoteSync) return;
    if (!room.playback.isPlaying || _isBufferingLocal || _isDraggingSlider) {
      return;
    }

    final localSec = _position.inMilliseconds / 1000.0;
    final decision = SmoothSyncEngine.evaluate(
      localPositionSec: localSec,
      remoteState: room.playback,
      estimatedServerNowMs: widget.socketService.estimatedServerNowMs,
    );

    if (decision.action == SyncActionType.hardSeek) {
      _applyingRemoteSync = true;
      try {
        await _player.seek(
          Duration(milliseconds: (decision.targetPositionSec * 1000).round()),
        );
        if (_currentRate != 1.0) {
          _currentRate = 1.0;
          await _player.setRate(1.0);
        }
        if (mounted) {
          setState(() => _syncBadgeOverride = widget.strings.resyncBadge);
        }
      } finally {
        _applyingRemoteSync = false;
      }
      return;
    }

    if ((decision.targetRate - _currentRate).abs() > 0.005) {
      _currentRate = decision.targetRate;
      await _player.setRate(decision.targetRate);
      if (mounted) {
        setState(() {
          if (decision.action == SyncActionType.smoothSpeedUp) {
            _syncBadgeOverride = widget.strings.smoothFastBadge;
          } else if (decision.action == SyncActionType.smoothSlowDown) {
            _syncBadgeOverride = widget.strings.smoothSlowBadge;
          } else {
            _syncBadgeOverride = widget.strings.syncedBadge;
          }
        });
      }
    }
  }

  Future<void> _applySubtitle(SubtitleModel subtitle) async {
    if (_loadedSourceKey == null) return;
    final shiftedSrt = subtitle.offsetSec.abs() > 0.01
        ? PersianSrtFixer.shiftSrtTimestamps(
            subtitle.content,
            subtitle.offsetSec,
          )
        : subtitle.content;

    final tempDir = await getTemporaryDirectory();
    final subFile = File('${tempDir.path}/bebineem_room_sub.srt');
    await subFile.writeAsString(shiftedSrt, flush: true);

    await _player.setSubtitleTrack(
      SubtitleTrack.uri(
        subFile.path,
        title: subtitle.fileName,
        language: 'fa',
      ),
    );
  }

  void _togglePlayPause() {
    if (!widget.socketService.canControl) {
      _showControlDenied();
      return;
    }
    final nextPlaying = !_isPlayingLocal;
    final currentSec = _position.inMilliseconds / 1000.0;
    widget.socketService.sendPlaybackState(
      isPlaying: nextPlaying,
      positionSec: currentSec,
    );
  }

  void _seekTo(double seconds) {
    if (!widget.socketService.canControl) {
      _showControlDenied();
      return;
    }
    final clamped = seconds.clamp(
      0.0,
      _duration.inMilliseconds > 0 ? _duration.inMilliseconds / 1000.0 : 0.0,
    );
    widget.socketService.sendPlaybackState(
      isPlaying: _isPlayingLocal,
      positionSec: clamped,
    );
  }

  void _showControlDenied() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(widget.strings.onlyHostControlToast),
        backgroundColor: AppTheme.accent,
      ),
    );
  }

  void _openTracksAndSubSheet(AppStrings s) {
    final audioDevices = _player.state.audioDevices;
    final audioTracks = _player.state.tracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    final subTracks = _player.state.tracks.subtitle
        .where((t) => t.id != 'auto')
        .toList();

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  s.subSizeLabel,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Slider(
                    value: _subtitleFontSize,
                    min: 14,
                    max: 36,
                    divisions: 11,
                    label: '${_subtitleFontSize.round()}px',
                    activeColor: AppTheme.primary,
                    onChanged: (v) {
                      setState(() => _subtitleFontSize = v);
                      setSheetState(() {});
                    },
                  ),
                ),
                const Divider(color: Color(0xFF23293A)),
                Text(
                  s.fa ? '🔊 خروجی صدا (بلندگو / هدفون / باند دوم)' : '🔊 Audio Output Device',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 8),
                if (audioDevices.isEmpty)
                  Text(
                    s.fa ? 'خروجی پیش‌فرض سیستم فعال است.' : 'System default output active.',
                    style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: audioDevices.map((dev) {
                      final selected = _player.state.audioDevice.name == dev.name;
                      final label = dev.description.isNotEmpty
                          ? dev.description
                          : (dev.name == 'auto'
                              ? (s.fa ? 'خودکار (پیش‌فرض)' : 'Auto')
                              : dev.name);
                      return ChoiceChip(
                        label: Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        selected: selected,
                        selectedColor: AppTheme.primary.withOpacity(0.28),
                        onSelected: (_) async {
                          await _player.setAudioDevice(dev);
                          setSheetState(() {});
                        },
                      );
                    }).toList(),
                  ),
                const SizedBox(height: 14),
                const Divider(color: Color(0xFF23293A)),
                Text(
                  s.audioTracksTitle,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 8),
                if (audioTracks.isEmpty)
                  Text(
                    s.noTracksFound,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: audioTracks.map((track) {
                      final selected = _player.state.track.audio.id == track.id;
                      final label = [
                        if (track.title != null && track.title!.isNotEmpty)
                          track.title!,
                        if (track.language != null &&
                            track.language!.isNotEmpty)
                          track.language!.toUpperCase(),
                      ].join(' • ');
                      return ChoiceChip(
                        label: Text(label.isEmpty ? 'Track ${track.id}' : label),
                        selected: selected,
                        selectedColor: AppTheme.primary.withOpacity(0.28),
                        onSelected: (_) async {
                          await _player.setAudioTrack(track);
                          setSheetState(() {});
                        },
                      );
                    }).toList(),
                  ),
                const SizedBox(height: 16),
                Text(
                  s.embeddedSubTitle,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 8),
                if (subTracks.isEmpty)
                  Text(
                    s.noTracksFound,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: subTracks.map((track) {
                      final selected =
                          _player.state.track.subtitle.id == track.id;
                      final label = track.id == 'no'
                          ? (s.fa ? 'خاموش' : 'Off')
                          : [
                              if (track.title != null &&
                                  track.title!.isNotEmpty)
                                track.title!,
                              if (track.language != null &&
                                  track.language!.isNotEmpty)
                                track.language!.toUpperCase(),
                            ].join(' • ');
                      return ChoiceChip(
                        label: Text(label.isEmpty ? 'Sub ${track.id}' : label),
                        selected: selected,
                        selectedColor: AppTheme.primary.withOpacity(0.28),
                        onSelected: (_) async {
                          await _player.setSubtitleTrack(track);
                          setSheetState(() {});
                        },
                      );
                    }).toList(),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _formatDuration(Duration d) {
    final totalSec = d.inSeconds.clamp(0, 86400);
    final h = totalSec ~/ 3600;
    final m = (totalSec % 3600) ~/ 60;
    final s = totalSec % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  @override
  void dispose() {
    widget.socketService.removeListener(_onRoomChanged);
    _driftTimer?.cancel();
    _countdownTimer?.cancel();
    _seekFlashTimer?.cancel();
    _controlsHideTimer?.cancel();
    _playbackSub?.cancel();
    _subtitleSub?.cancel();
    _reactionSub?.cancel();
    _countdownSub?.cancel();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _bufferingSub?.cancel();
    _playingSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    final room = widget.socketService.room;
    final hasVideo = _loadedSourceKey != null;
    final maxSeconds = _duration.inMilliseconds > 0
        ? _duration.inMilliseconds / 1000.0
        : 1.0;
    final currentSeconds = _isDraggingSlider
        ? _dragSliderValue.clamp(0.0, maxSeconds)
        : (_position.inMilliseconds / 1000.0).clamp(0.0, maxSeconds);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): () {
          if (hasVideo) _togglePlayPause();
        },
        const SingleActivator(LogicalKeyboardKey.arrowRight): () {
          if (hasVideo) {
            _seekTo((currentSeconds + 10).clamp(0, maxSeconds));
            _flashSeek('+10s');
          }
        },
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
          if (hasVideo) {
            _seekTo((currentSeconds - 10).clamp(0, maxSeconds));
            _flashSeek('-10s');
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyF):
            widget.onToggleFullscreen,
        const SingleActivator(LogicalKeyboardKey.keyM): () {
          final nextVol = _volume > 0 ? 0.0 : 100.0;
          setState(() => _volume = nextVol);
          _player.setVolume(nextVol);
        },
      },
      child: Focus(
        autofocus: false,
        child: Column(
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius:
                      BorderRadius.circular(widget.isFullscreen ? 0 : 16),
                  border: widget.isFullscreen
                      ? null
                      : Border.all(color: const Color(0xFF23293A)),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (hasVideo)
                      Video(
                        controller: _videoController,
                        controls: NoVideoControls,
                        subtitleViewConfiguration: SubtitleViewConfiguration(
                          style: GoogleFonts.vazirmatn(
                            fontSize: _subtitleFontSize,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                            backgroundColor: const Color(0x99000000),
                            height: 1.4,
                          ),
                          textAlign: TextAlign.center,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 22,
                          ),
                        ),
                      )
                    else
                      _buildEmptyVideoState(room, s),

                    // Double-tap Left (-10s) / Right (+10s) gesture zones
                    if (hasVideo)
                      Positioned.fill(
                        child: Directionality(
                          textDirection: TextDirection.ltr,
                          child: Row(
                            children: [
                              Expanded(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  onTap: () {
                                    if (_controlsVisible && _isPlayingLocal) {
                                      setState(() => _controlsVisible = false);
                                    } else {
                                      _showControlsTemporarily();
                                    }
                                  },
                                  onDoubleTap: () {
                                    _seekTo((currentSeconds - 10)
                                        .clamp(0, maxSeconds));
                                    _flashSeek('-10s');
                                  },
                                ),
                              ),
                              Expanded(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  onTap: () {
                                    if (_controlsVisible && _isPlayingLocal) {
                                      setState(() => _controlsVisible = false);
                                    } else {
                                      _showControlsTemporarily();
                                    }
                                  },
                                  onDoubleTap: () {
                                    _seekTo((currentSeconds + 10)
                                        .clamp(0, maxSeconds));
                                    _flashSeek('+10s');
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                    // Auto-hiding Top Overlay Bar (Sync Badge + Subtitle Offset Pill)
                    if (hasVideo)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: AnimatedOpacity(
                          opacity: _controlsVisible ? 1.0 : 0.0,
                          duration: const Duration(milliseconds: 220),
                          child: IgnorePointer(
                            ignoring: !_controlsVisible,
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(10, 8, 10, 14),
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Color(0xC8080B10),
                                    Color(0x44080B10),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                              child: Row(
                                children: [
                                  Flexible(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withOpacity(0.58),
                                        borderRadius: BorderRadius.circular(20),
                                        border: Border.all(
                                          color: (_syncBadgeOverride == s.syncedBadge)
                                              ? AppTheme.success.withOpacity(0.65)
                                              : AppTheme.primary.withOpacity(0.65),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.sync,
                                            size: 13,
                                            color: (_syncBadgeOverride == s.syncedBadge)
                                                ? AppTheme.success
                                                : AppTheme.primary,
                                          ),
                                          const SizedBox(width: 5),
                                          Flexible(
                                            child: Text(
                                              _syncBadgeOverride ?? s.readyBadge,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  if (room?.subtitle != null)
                                    _buildSubtitleOffsetControls(room!.subtitle!, s),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),

                    // Centered Play/Pause Overlay Button when paused (easy tap on mobile & desktop)
                    if (hasVideo && !_isPlayingLocal && _countdownValue == 0 && _seekFlashText == null)
                      Center(
                        child: Material(
                          color: Colors.black.withOpacity(0.52),
                          shape: CircleBorder(
                            side: BorderSide(
                              color: AppTheme.primary.withOpacity(0.85),
                              width: 1.5,
                            ),
                          ),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: _togglePlayPause,
                            child: const Padding(
                              padding: EdgeInsets.all(14),
                              child: Icon(
                                Icons.play_arrow_rounded,
                                size: 36,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),

                    // Seek ±10s flash badge
                    if (_seekFlashText != null)
                      Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.72),
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Text(
                            _seekFlashText!,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.primary,
                            ),
                          ),
                        ),
                      ),

                    // 3-2-1 Cinema Countdown Overlay
                    if (_countdownValue > 0)
                      Container(
                        color: Colors.black.withOpacity(0.55),
                        child: Center(
                          child: TweenAnimationBuilder<double>(
                            key: ValueKey(_countdownValue),
                            tween: Tween(begin: 1.5, end: 1.0),
                            duration: const Duration(milliseconds: 450),
                            builder: (_, scale, child) =>
                                Transform.scale(scale: scale, child: child),
                            child: Container(
                              width: 110,
                              height: 110,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: AppTheme.primary.withOpacity(0.9),
                                boxShadow: [
                                  BoxShadow(
                                    color: AppTheme.primary.withOpacity(0.5),
                                    blurRadius: 30,
                                  ),
                                ],
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                '$_countdownValue',
                                style: const TextStyle(
                                  fontSize: 54,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),

                    // Translucent floating reactions
                    Positioned(
                      left: 14,
                      bottom: _controlsVisible ? 84 : 18,
                      child: IgnorePointer(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: _activeReactions
                              .map((item) =>
                                  _FloatingReactionBubble(item: item))
                              .toList(),
                        ),
                      ),
                    ),

                    // Auto-hiding Compact Bottom Controls Bar (zero overflow on Android & Windows)
                    if (hasVideo)
                      Positioned.fill(
                        child: LayoutBuilder(
                          builder: (ctx, box) {
                            // When mobile keyboard shrinks video height below 135px, skip bottom bar to avoid vertical overflow.
                            if (box.maxHeight < 135) return const SizedBox.shrink();
                            final compact = box.maxWidth < 480;
                            final btnSize = compact ? 34.0 : 38.0;
                            final iconSize = compact ? 19.0 : 21.0;

                            return Align(
                              alignment: Alignment.bottomCenter,
                              child: MouseRegion(
                                onHover: (_) => _showControlsTemporarily(),
                                child: AnimatedOpacity(
                                  opacity: _controlsVisible ? 1.0 : 0.0,
                                  duration: const Duration(milliseconds: 220),
                                  child: IgnorePointer(
                                    ignoring: !_controlsVisible,
                                    child: Container(
                                      padding: EdgeInsets.fromLTRB(
                                        compact ? 10 : 14,
                                        14,
                                        compact ? 10 : 14,
                                        compact ? 6 : 8,
                                      ),
                                      decoration: const BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.bottomCenter,
                                          end: Alignment.topCenter,
                                          colors: [
                                            Color(0xF0080B10),
                                            Color(0xB8080B10),
                                            Colors.transparent,
                                          ],
                                        ),
                                      ),
                                      child: Directionality(
                                        textDirection: TextDirection.ltr,
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            // Sleek compact timeline
                                            Row(
                                              children: [
                                                Text(
                                                  _formatDuration(_position),
                                                  style: TextStyle(
                                                    fontSize: compact ? 10.5 : 11.5,
                                                    fontWeight: FontWeight.w600,
                                                    color: Colors.white70,
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  child: SliderTheme(
                                                    data: SliderTheme.of(ctx).copyWith(
                                                      trackHeight: 3.5,
                                                      thumbShape: const RoundSliderThumbShape(
                                                        enabledThumbRadius: 6,
                                                      ),
                                                      overlayShape: const RoundSliderOverlayShape(
                                                        overlayRadius: 12,
                                                      ),
                                                      activeTrackColor: AppTheme.primary,
                                                      inactiveTrackColor: Colors.white24,
                                                      thumbColor: AppTheme.primary,
                                                    ),
                                                    child: Slider(
                                                      value: currentSeconds,
                                                      min: 0.0,
                                                      max: maxSeconds,
                                                      onChangeStart: (v) {
                                                        _controlsHideTimer?.cancel();
                                                        setState(() {
                                                          _isDraggingSlider = true;
                                                          _dragSliderValue = v;
                                                        });
                                                      },
                                                      onChanged: (v) {
                                                        setState(() => _dragSliderValue = v);
                                                      },
                                                      onChangeEnd: (v) {
                                                        setState(() => _isDraggingSlider = false);
                                                        _seekTo(v);
                                                        _showControlsTemporarily();
                                                      },
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Text(
                                                  _formatDuration(_duration),
                                                  style: TextStyle(
                                                    fontSize: compact ? 10.5 : 11.5,
                                                    fontWeight: FontWeight.w600,
                                                    color: Colors.white70,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 2),
                                            // Clean LTR media control row
                                            Row(
                                              children: [
                                                SizedBox(
                                                  width: btnSize,
                                                  height: btnSize,
                                                  child: IconButton.filled(
                                                    onPressed: _togglePlayPause,
                                                    padding: EdgeInsets.zero,
                                                    style: IconButton.styleFrom(
                                                      backgroundColor: AppTheme.primary,
                                                      foregroundColor: Colors.white,
                                                    ),
                                                    icon: Icon(
                                                      _isPlayingLocal
                                                          ? Icons.pause_rounded
                                                          : Icons.play_arrow_rounded,
                                                      size: iconSize + 2,
                                                    ),
                                                    tooltip: _isPlayingLocal
                                                        ? s.pauseTooltip
                                                        : s.playTooltip,
                                                  ),
                                                ),
                                                const SizedBox(width: 4),
                                                SizedBox(
                                                  width: btnSize,
                                                  height: btnSize,
                                                  child: IconButton(
                                                    padding: EdgeInsets.zero,
                                                    onPressed: () {
                                                      _seekTo((currentSeconds - 10)
                                                          .clamp(0, maxSeconds));
                                                      _flashSeek('-10s');
                                                    },
                                                    icon: Icon(
                                                      Icons.replay_10_rounded,
                                                      size: iconSize,
                                                      color: Colors.white,
                                                    ),
                                                    tooltip: s.back10Tooltip,
                                                  ),
                                                ),
                                                SizedBox(
                                                  width: btnSize,
                                                  height: btnSize,
                                                  child: IconButton(
                                                    padding: EdgeInsets.zero,
                                                    onPressed: () {
                                                      _seekTo((currentSeconds + 10)
                                                          .clamp(0, maxSeconds));
                                                      _flashSeek('+10s');
                                                    },
                                                    icon: Icon(
                                                      Icons.forward_10_rounded,
                                                      size: iconSize,
                                                      color: Colors.white,
                                                    ),
                                                    tooltip: s.forward10Tooltip,
                                                  ),
                                                ),
                                                if (!compact) ...[
                                                  const SizedBox(width: 4),
                                                  SizedBox(
                                                    width: 32,
                                                    height: btnSize,
                                                    child: IconButton(
                                                      padding: EdgeInsets.zero,
                                                      onPressed: () {
                                                        final nextVol = _volume > 0 ? 0.0 : 100.0;
                                                        setState(() => _volume = nextVol);
                                                        _player.setVolume(nextVol);
                                                      },
                                                      icon: Icon(
                                                        _volume == 0
                                                            ? Icons.volume_off_rounded
                                                            : Icons.volume_up_rounded,
                                                        size: 18,
                                                        color: Colors.white70,
                                                      ),
                                                    ),
                                                  ),
                                                  SizedBox(
                                                    width: 72,
                                                    child: SliderTheme(
                                                      data: SliderTheme.of(ctx).copyWith(
                                                        trackHeight: 2.5,
                                                        thumbShape: const RoundSliderThumbShape(
                                                          enabledThumbRadius: 5,
                                                        ),
                                                        overlayShape: const RoundSliderOverlayShape(
                                                          overlayRadius: 10,
                                                        ),
                                                      ),
                                                      child: Slider(
                                                        value: _volume,
                                                        min: 0,
                                                        max: 100,
                                                        activeColor: Colors.white70,
                                                        inactiveColor: Colors.white24,
                                                        onChanged: (v) {
                                                          setState(() => _volume = v);
                                                          _player.setVolume(v);
                                                        },
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                                const Spacer(),
                                                SizedBox(
                                                  width: btnSize,
                                                  height: btnSize,
                                                  child: IconButton(
                                                    padding: EdgeInsets.zero,
                                                    onPressed: () => _openTracksAndSubSheet(s),
                                                    icon: Icon(
                                                      Icons.tune_rounded,
                                                      size: iconSize - 1,
                                                      color: Colors.white,
                                                    ),
                                                    tooltip: s.tracksTooltip,
                                                  ),
                                                ),
                                                if (widget.isFullscreen &&
                                                    widget.onToggleFullscreenChat != null)
                                                  SizedBox(
                                                    width: btnSize,
                                                    height: btnSize,
                                                    child: IconButton(
                                                      padding: EdgeInsets.zero,
                                                      onPressed: widget.onToggleFullscreenChat,
                                                      icon: Icon(
                                                        widget.isFullscreenChatOpen
                                                            ? Icons.chat_bubble_rounded
                                                            : Icons.chat_bubble_outline_rounded,
                                                        size: iconSize - 1,
                                                        color: widget.isFullscreenChatOpen
                                                            ? AppTheme.primary
                                                            : Colors.white,
                                                      ),
                                                      tooltip: s.fa ? 'چت کنار ویدیو' : 'Side Chat',
                                                    ),
                                                  ),
                                                SizedBox(
                                                  width: btnSize,
                                                  height: btnSize,
                                                  child: IconButton(
                                                    padding: EdgeInsets.zero,
                                                    onPressed: widget.onToggleFullscreen,
                                                    icon: Icon(
                                                      widget.isFullscreen
                                                          ? Icons.fullscreen_exit_rounded
                                                          : Icons.fullscreen_rounded,
                                                      size: iconSize + 1,
                                                      color: Colors.white,
                                                    ),
                                                    tooltip: widget.isFullscreen
                                                        ? s.exitFullscreenTooltip
                                                        : s.fullscreenTooltip,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSubtitleOffsetControls(SubtitleModel subtitle, AppStrings s) {
    final canControl = widget.socketService.canControl;
    final sign = subtitle.offsetSec >= 0 ? '+' : '';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.subtitles, size: 15, color: AppTheme.primary),
          const SizedBox(width: 4),
          Text(
            '$sign${subtitle.offsetSec.toStringAsFixed(1)}s',
            style: const TextStyle(fontSize: 11),
          ),
          if (canControl) ...[
            IconButton(
              constraints: const BoxConstraints(),
              padding: const EdgeInsets.symmetric(horizontal: 3),
              icon: const Icon(Icons.remove, size: 15),
              tooltip: s.subEarlierTooltip,
              onPressed: () => widget.socketService
                  .setSubtitleOffset(subtitle.offsetSec - 0.5),
            ),
            IconButton(
              constraints: const BoxConstraints(),
              padding: const EdgeInsets.symmetric(horizontal: 3),
              icon: const Icon(Icons.add, size: 15),
              tooltip: s.subLaterTooltip,
              onPressed: () => widget.socketService
                  .setSubtitleOffset(subtitle.offsetSec + 0.5),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEmptyVideoState(RoomStateModel? room, AppStrings s) {
    final isLocalModeWaiting = room != null &&
        room.media.mode == MediaMode.local &&
        widget.localFilePath == null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final tight = constraints.maxHeight < 230;
        final ultraTight = constraints.maxHeight < 145;
        final btnStyle = tight
            ? ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                minimumSize: const Size(0, 34),
                textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              )
            : null;
        final outStyle = tight
            ? OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                minimumSize: const Size(0, 34),
                textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              )
            : null;

        return Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: 16,
              vertical: tight ? 10 : 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!ultraTight) ...[
                  Icon(
                    Icons.movie_creation_outlined,
                    size: tight ? 28 : 42,
                    color: AppTheme.primary,
                  ),
                  SizedBox(height: tight ? 6 : 12),
                ],
                Text(
                  isLocalModeWaiting
                      ? s.hostPickedLocal(room.media.title)
                      : s.noMovieYet,
                  textAlign: TextAlign.center,
                  maxLines: tight ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: tight ? 13.5 : 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (!ultraTight) ...[
                  SizedBox(height: tight ? 4 : 6),
                  Text(
                    isLocalModeWaiting ? s.pickLocalHint : s.pickAnySourceHint,
                    textAlign: TextAlign.center,
                    maxLines: tight ? 2 : 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: tight ? 11.5 : 13,
                    ),
                  ),
                ],
                SizedBox(height: tight ? 8 : 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    ElevatedButton.icon(
                      onPressed: widget.onPickLocalFile,
                      style: btnStyle,
                      icon: Icon(Icons.folder_open, size: tight ? 15 : 18),
                      label: Text(s.pickLocalBtn),
                    ),
                    if (widget.socketService.canControl) ...[
                      OutlinedButton.icon(
                        onPressed: widget.onLanShareFile,
                        style: outStyle,
                        icon: Icon(Icons.wifi_tethering, size: tight ? 15 : 18),
                        label: Text(s.lanShareBtn),
                      ),
                      OutlinedButton.icon(
                        onPressed: widget.onEnterDirectUrl,
                        style: outStyle,
                        icon: Icon(Icons.link, size: tight ? 15 : 18),
                        label: Text(s.pickUrlBtn),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ActiveReaction {
  final FloatingReactionModel reaction;
  _ActiveReaction({required this.reaction});
}

class _FloatingReactionBubble extends StatelessWidget {
  final _ActiveReaction item;

  const _FloatingReactionBubble({required this.item});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 2400),
      builder: (context, t, child) {
        final opacity =
            t < 0.7 ? 0.92 : (1.0 - (t - 0.7) / 0.3).clamp(0.0, 1.0);
        return Transform.translate(
          offset: Offset(0, -t * 54),
          child: Opacity(opacity: opacity, child: child),
        );
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.55),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(item.reaction.emoji, style: const TextStyle(fontSize: 20)),
            const SizedBox(width: 6),
            Text(
              item.reaction.senderName,
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
      ),
    );
  }
}
