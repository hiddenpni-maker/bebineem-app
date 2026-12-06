import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../core/persian_srt_fixer.dart';
import '../theme.dart';

class BebineemPlayer extends StatefulWidget {
  const BebineemPlayer({
    super.key,
    required this.controller,
    required this.player,
    required this.canControl,
    required this.subtitleCues,
    required this.subtitleFontSize,
    required this.onFontSizeChanged,
    required this.onSubtitleOffset,
    required this.subtitleOffsetMs,
    required this.onToggleFullscreen,
    required this.onSeekEnd,
    this.isFullscreen = false,
  });

  final VideoController controller;
  final Player player;
  final bool canControl;
  final List<SubtitleCue> subtitleCues;
  final double subtitleFontSize;
  final ValueChanged<double> onFontSizeChanged;
  final ValueChanged<int> onSubtitleOffset;
  final int subtitleOffsetMs;
  final VoidCallback onToggleFullscreen;

  /// Fired after the user releases the seek bar, so the room can sync it.
  final ValueChanged<double> onSeekEnd;
  final bool isFullscreen;

  @override
  State<BebineemPlayer> createState() => _BebineemPlayerState();
}

class _BebineemPlayerState extends State<BebineemPlayer> {
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<bool>? _playSub;
  Timer? _hideTimer;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  bool _controlsVisible = true;
  bool _dragging = false;
  double _volume = 100;

  @override
  void initState() {
    super.initState();
    _posSub = widget.player.stream.position.listen((Duration d) {
      if (mounted && !_dragging) setState(() => _position = d);
    });
    _durSub = widget.player.stream.duration.listen((Duration d) {
      if (mounted) setState(() => _duration = d);
    });
    _playSub = widget.player.stream.playing.listen((bool p) {
      if (mounted) setState(() => _playing = p);
    });
    _restartHideTimer();
  }

  void _restartHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _playing) setState(() => _controlsVisible = false);
    });
  }

  void _poke() {
    setState(() => _controlsVisible = true);
    _restartHideTimer();
  }

  String _fmt(Duration d) {
    final int h = d.inHours;
    final String mm = (d.inMinutes % 60).toString().padLeft(2, '0');
    final String ss = (d.inSeconds % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  Future<void> _pickAudioDevice() async {
    final List<AudioDevice> devices = widget.player.state.audioDevices;
    if (!mounted) return;
    if (devices.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('خروجی صدایی پیدا نشد.')),
      );
      return;
    }
    final AudioDevice current = widget.player.state.audioDevice;
    final AudioDevice? picked = await showModalBottomSheet<AudioDevice>(
      context: context,
      backgroundColor: Fox.surface,
      builder: (BuildContext ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text('صدا از کجا پخش شود؟',
                  style: TextStyle(fontWeight: FontWeight.w700)),
            ),
            for (final AudioDevice d in devices)
              ListTile(
                leading: Icon(
                  d.name == current.name ? Icons.check_circle : Icons.speaker_outlined,
                  color: d.name == current.name ? Fox.primary : Fox.muted,
                ),
                title: Text(
                  d.description.isEmpty ? d.name : d.description,
                  style: const TextStyle(fontSize: 14),
                ),
                onTap: () => Navigator.of(ctx).pop(d),
              ),
          ],
        ),
      ),
    );
    if (picked != null) {
      await widget.player.setAudioDevice(picked);
    }
  }

  Future<void> _subtitleSettings() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Fox.surface,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, StateSetter setLocal) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('تنظیم زیرنویس',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
                Text('اندازهٔ متن: ${widget.subtitleFontSize.toStringAsFixed(0)}'),
                Slider(
                  value: widget.subtitleFontSize,
                  min: 12,
                  max: 34,
                  divisions: 22,
                  activeColor: Fox.primary,
                  onChanged: (double v) {
                    widget.onFontSizeChanged(v);
                    setLocal(() {});
                  },
                ),
                const SizedBox(height: 4),
                Text('تأخیر زیرنویس: ${widget.subtitleOffsetMs} میلی‌ثانیه'),
                Row(
                  children: <Widget>[
                    OutlinedButton(
                      onPressed: () {
                        widget.onSubtitleOffset(widget.subtitleOffsetMs - 500);
                        setLocal(() {});
                      },
                      child: const Text('−۵۰۰'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () {
                        widget.onSubtitleOffset(0);
                        setLocal(() {});
                      },
                      child: const Text('صفر'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () {
                        widget.onSubtitleOffset(widget.subtitleOffsetMs + 500);
                        setLocal(() {});
                      },
                      child: const Text('+۵۰۰'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _playSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double width = MediaQuery.sizeOf(context).width;
    final bool narrow = width < 520;
    final String? cue = PersianSrtFixer.cueAt(
      widget.subtitleCues,
      _position.inMilliseconds + widget.subtitleOffsetMs,
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _poke,
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Video(
              controller: widget.controller,
              controls: NoVideoControls,
              fit: BoxFit.contain,
            ),
            if (cue != null)
              Positioned(
                left: 8,
                right: 8,
                bottom: _controlsVisible ? 68 : 18,
                child: IgnorePointer(
                  child: Text(
                    cue,
                    textAlign: TextAlign.center,
                    textDirection: TextDirection.rtl,
                    style: TextStyle(
                      fontSize: widget.subtitleFontSize,
                      color: Colors.white,
                      height: 1.5,
                      shadows: const <Shadow>[
                        Shadow(blurRadius: 6, color: Colors.black),
                        Shadow(blurRadius: 2, color: Colors.black),
                      ],
                    ),
                  ),
                ),
              ),
            AnimatedOpacity(
              opacity: _controlsVisible ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              child: IgnorePointer(
                ignoring: !_controlsVisible,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: <Color>[Colors.black87, Colors.transparent],
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        IconButton(
                          iconSize: 26,
                          color: Colors.white,
                          onPressed: widget.canControl
                              ? () {
                                  widget.player.playOrPause();
                                  _poke();
                                }
                              : null,
                          icon: Icon(
                              _playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                        ),
                        Text(
                          '${_fmt(_position)} / ${_fmt(_duration)}',
                          style: const TextStyle(color: Colors.white, fontSize: 11),
                          textDirection: TextDirection.ltr,
                        ),
                        Expanded(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 2.5,
                              thumbShape:
                                  const RoundSliderThumbShape(enabledThumbRadius: 6),
                              overlayShape:
                                  const RoundSliderOverlayShape(overlayRadius: 12),
                            ),
                            child: Slider(
                              value: _duration.inMilliseconds == 0
                                  ? 0
                                  : (_position.inMilliseconds /
                                          _duration.inMilliseconds)
                                      .clamp(0.0, 1.0),
                              activeColor: Fox.primary,
                              inactiveColor: Colors.white24,
                              onChanged: widget.canControl
                                  ? (double v) {
                                      _poke();
                                      setState(() {
                                        _dragging = true;
                                        _position = Duration(
                                            milliseconds:
                                                (_duration.inMilliseconds * v).round());
                                      });
                                    }
                                  : null,
                              onChangeEnd: widget.canControl
                                  ? (double v) async {
                                      final Duration target = Duration(
                                          milliseconds:
                                              (_duration.inMilliseconds * v).round());
                                      setState(() => _dragging = false);
                                      await widget.player.seek(target);
                                      widget.onSeekEnd(
                                          target.inMilliseconds / 1000.0);
                                    }
                                  : null,
                            ),
                          ),
                        ),
                        // Hidden under 520px to prevent a horizontal RenderFlex overflow.
                        if (!narrow)
                          SizedBox(
                            width: 72,
                            child: Slider(
                              value: _volume,
                              min: 0,
                              max: 100,
                              activeColor: Fox.primary,
                              inactiveColor: Colors.white24,
                              onChanged: (double v) {
                                setState(() => _volume = v);
                                widget.player.setVolume(v);
                                _poke();
                              },
                            ),
                          ),
                        IconButton(
                          iconSize: 20,
                          color: Colors.white,
                          tooltip: 'خروجی صدا',
                          onPressed: _pickAudioDevice,
                          icon: const Icon(Icons.headphones_rounded),
                        ),
                        IconButton(
                          iconSize: 20,
                          color: Colors.white,
                          tooltip: 'زیرنویس',
                          onPressed: _subtitleSettings,
                          icon: const Icon(Icons.subtitles_rounded),
                        ),
                        IconButton(
                          iconSize: 20,
                          color: Colors.white,
                          tooltip: 'تمام‌صفحه',
                          onPressed: widget.onToggleFullscreen,
                          icon: Icon(widget.isFullscreen
                              ? Icons.fullscreen_exit_rounded
                              : Icons.fullscreen_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}