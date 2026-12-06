import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/remote_config.dart';
import '../core/socket_service.dart';
import '../core/updater.dart';
import '../theme.dart';
import '../widgets/update_dialog.dart';
import 'room_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final SocketService _socket = SocketService();
  final FoxUpdater _updater = FoxUpdater();
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _codeCtrl = TextEditingController();

  StreamSubscription<Map<String, dynamic>>? _eventSub;
  Timer? _pendingTimer;

  bool _requireApproval = false;
  bool _hostOnlyControl = false;
  bool _busy = false;
  bool _waitingApproval = false;
  String _status = '';

  @override
  void initState() {
    super.initState();
    _loadName();
    _socket.connect();
    _eventSub = _socket.onEvent.listen(_onEvent);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkUpdate());
  }

  Future<void> _loadName() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    _nameCtrl.text = prefs.getString('bn_name') ?? '';
  }

  Future<void> _saveName(String v) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString('bn_name', v);
  }

  Future<void> _checkUpdate() async {
    unawaited(_updater.cleanupStaleUpdates());
    final UpdateInfo? info = await _updater.check();
    if (!mounted || info == null) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => UpdateDialog(info: info, updater: _updater),
    );
  }

  void _onEvent(Map<String, dynamic> e) {
    if (!mounted) return;
    switch (e['type']) {
      case 'room:approved':
        _pendingTimer?.cancel();
        setState(() {
          _waitingApproval = false;
          _busy = false;
        });
        _openRoom('${e['code'] ?? _codeCtrl.text.toUpperCase()}', false);
        break;
      case 'room:rejected':
        _pendingTimer?.cancel();
        setState(() {
          _waitingApproval = false;
          _busy = false;
          _status = 'میزبان اجازهٔ ورود نداد.';
        });
        break;
      case 'room:closed':
        if (_waitingApproval) {
          setState(() {
            _waitingApproval = false;
            _busy = false;
            _status = 'اتاق بسته شد.';
          });
        }
        break;
      case 'error':
        setState(() {
          _busy = false;
          _status = 'اتصال به سرور برقرار نشد. اینترنت را بررسی کن.';
        });
        break;
    }
  }

  void _openRoom(String code, bool isHost) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RoomScreen(socket: _socket, code: code, startedAsHost: isHost),
      ),
    );
  }

  void _create() {
    final String name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _status = 'اول اسمت را بنویس.');
      return;
    }
    _saveName(name);
    setState(() {
      _busy = true;
      _status = '';
    });
    _socket.connect();
    _socket.createRoom(
      name: name,
      requireApproval: _requireApproval,
      hostOnlyControl: _hostOnlyControl,
      onResult: (Map<String, dynamic> res) {
        if (!mounted) return;
        setState(() => _busy = false);
        if (res['ok'] == true) {
          _openRoom('${res['code']}', true);
        } else {
          setState(() => _status = '${res['message'] ?? 'ساخت اتاق ممکن نشد.'}');
        }
      },
    );
  }

  void _join() {
    final String name = _nameCtrl.text.trim();
    final String code = _codeCtrl.text.trim().toUpperCase();
    if (name.isEmpty) {
      setState(() => _status = 'اول اسمت را بنویس.');
      return;
    }
    if (code.length != 6) {
      setState(() => _status = 'کد اتاق باید ۶ حرف باشد.');
      return;
    }
    _saveName(name);
    setState(() {
      _busy = true;
      _status = '';
    });
    _socket.connect();
    _socket.joinRoom(
      name: name,
      code: code,
      onResult: (Map<String, dynamic> res) {
        if (!mounted) return;
        if (res['ok'] != true) {
          setState(() {
            _busy = false;
            _status = '${res['message'] ?? 'اتاقی با این کد پیدا نشد.'}';
          });
          return;
        }
        if (res['pending'] == true) {
          setState(() {
            _waitingApproval = true;
            _status = 'درخواستت فرستاده شد؛ منتظر تأیید میزبان بمان…';
          });
          _pendingTimer?.cancel();
          _pendingTimer = Timer(const Duration(seconds: 90), () {
            if (!mounted || !_waitingApproval) return;
            _socket.cancelJoin();
            setState(() {
              _waitingApproval = false;
              _busy = false;
              _status = 'میزبان جواب نداد. دوباره امتحان کن.';
            });
          });
          return;
        }
        setState(() => _busy = false);
        _openRoom(code, false);
      },
    );
  }

  Future<void> _openLink(String url) async {
    final Uri uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  void dispose() {
    _pendingTimer?.cancel();
    _eventSub?.cancel();
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    _updater.dispose();
    _socket.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Text('🦊', style: TextStyle(fontSize: 30)),
                    const SizedBox(width: 8),
                    const Text('ببینیم',
                        style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                    const Spacer(),
                    IconButton(
                      tooltip: 'کانال تلگرام',
                      onPressed: () => _openLink(RemoteConfig.telegramUrl),
                      icon: const Icon(Icons.telegram_rounded, color: Fox.primary),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'فیلم را با دوستانت همزمان ببین. رایگان، بدون فیلترشکن.',
                  style: TextStyle(color: Fox.muted),
                ),
                const SizedBox(height: 18),
                _card(
                  title: 'نام تو',
                  child: TextField(
                    controller: _nameCtrl,
                    maxLength: 24,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      hintText: 'مثلاً: رضا',
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _card(
                  title: 'ساخت اتاق جدید',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      SwitchListTile(
                        value: _requireApproval,
                        onChanged: (bool v) => setState(() => _requireApproval = v),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        activeColor: Fox.primary,
                        title: const Text('ورود با تأیید من'),
                      ),
                      SwitchListTile(
                        value: _hostOnlyControl,
                        onChanged: (bool v) => setState(() => _hostOnlyControl = v),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        activeColor: Fox.primary,
                        title: const Text('فقط من پخش را کنترل کنم'),
                      ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        onPressed: _busy ? null : _create,
                        icon: const Text('🦊', style: TextStyle(fontSize: 18)),
                        label: const Text('ساخت اتاق'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _card(
                  title: 'ورود به اتاق دوستت',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      TextField(
                        controller: _codeCtrl,
                        maxLength: 6,
                        textAlign: TextAlign.center,
                        textCapitalization: TextCapitalization.characters,
                        style: const TextStyle(letterSpacing: 6, fontSize: 20),
                        decoration: const InputDecoration(
                          hintText: 'کد ۶ حرفی',
                          counterText: '',
                        ),
                        onSubmitted: (_) => _join(),
                      ),
                      const SizedBox(height: 10),
                      FilledButton(
                        onPressed: (_busy || _waitingApproval) ? null : _join,
                        child: _waitingApproval
                            ? const Text('در انتظار تأیید…')
                            : const Text('ورود'),
                      ),
                      if (_waitingApproval)
                        TextButton(
                          onPressed: () {
                            _pendingTimer?.cancel();
                            _socket.cancelJoin();
                            setState(() {
                              _waitingApproval = false;
                              _busy = false;
                              _status = '';
                            });
                          },
                          child: const Text('لغو درخواست',
                              style: TextStyle(color: Fox.danger)),
                        ),
                    ],
                  ),
                ),
                if (_status.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  Text(_status,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Fox.primary)),
                ],
                const SizedBox(height: 24),
                Center(
                  child: TextButton(
                    onPressed: () => _openLink(RemoteConfig.webAppUrl),
                    child:
                        const Text('نسخهٔ وب ببینیم', style: TextStyle(color: Fox.muted)),
                  ),
                ),
                const Center(
                  child: Text('نسخهٔ ${RemoteConfig.appVersion}',
                      style: TextStyle(color: Fox.muted, fontSize: 12)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _card({required String title, required Widget child}) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Fox.surface,
          border: Border.all(color: Fox.line),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            child,
          ],
        ),
      );
}