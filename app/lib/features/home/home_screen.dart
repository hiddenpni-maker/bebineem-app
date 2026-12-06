import 'package:flutter/material.dart';
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/socket_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fox_mascot.dart';
import '../../core/widgets/guide_dialog.dart';
import '../../core/models/room_models.dart';
import '../../core/services/remote_config_service.dart';
import '../room/room_screen.dart';
import '../updater/fox_updater_screen.dart';

/// Strips whitespace, invalid characters, and full invite text automatically,
/// forcing uppercase and capping strictly at 6 characters.
class RoomCodeInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final cleaned = SocketService.extractRoomCode(newValue.text);
    return TextEditingValue(
      text: cleaned,
      selection: TextSelection.collapsed(offset: cleaned.length),
    );
  }
}

class HomeScreen extends StatefulWidget {
  final SocketService socketService;
  final LocaleController localeController;

  const HomeScreen({
    super.key,
    required this.socketService,
    required this.localeController,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _codeController = TextEditingController();
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _nameController.text = widget.socketService.displayName;
    widget.socketService.addListener(_onServiceUpdate);
  }

  void _onServiceUpdate() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.socketService.removeListener(_onServiceUpdate);
    _nameController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _handleCreateRoom() async {
    setState(() => _isBusy = true);
    final error = await widget.socketService.createRoom(
      name: _nameController.text.trim(),
    );
    if (!mounted) return;
    setState(() => _isBusy = false);

    if (error != null) {
      _showError(error);
      return;
    }
    _openRoom();
  }

  Future<void> _handleJoinRoom(AppStrings s, {String? overrideCode}) async {
    final raw = overrideCode ?? _codeController.text;
    final code = SocketService.extractRoomCode(raw);
    if (code.length != 6) {
      _showError(s.enterCodeError);
      return;
    }
    _codeController.text = code;

    setState(() => _isBusy = true);
    await widget.socketService.saveSettings(
      serverUrl: widget.socketService.serverUrl,
      displayName: _nameController.text.trim(),
    );
    await widget.socketService.ensureConnected();
    final res = await widget.socketService.joinRoomWithStatus(
      code: code,
      displayName: _nameController.text.trim(),
    );
    if (!mounted) return;
    setState(() => _isBusy = false);

    if (!res.ok) {
      _showError(res.error ?? 'اتاق پیدا نشد.');
      return;
    }
    if (res.pending) {
      _showWaitingForApprovalDialog(code, s);
      return;
    }
    _openRoom();
  }

  Future<void> _showWaitingForApprovalDialog(String code, AppStrings s) async {
    StreamSubscription<RoomStateModel>? approvedSub;
    StreamSubscription<String>? rejectedSub;
    bool closed = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        approvedSub ??= widget.socketService.joinApprovedEvents.listen((_) {
          if (!closed && ctx.mounted) {
            closed = true;
            Navigator.of(ctx).pop();
            _openRoom();
          }
        });
        rejectedSub ??= widget.socketService.joinRejectedEvents.listen((msg) {
          if (!closed && ctx.mounted) {
            closed = true;
            Navigator.of(ctx).pop();
            _showError(msg);
          }
        });
        return AlertDialog(
          backgroundColor: AppTheme.surface,
          title: Text(s.fa ? '⏳ در انتظار اجازه میزبان...' : '⏳ Waiting for host...'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(color: AppTheme.primary),
              const SizedBox(height: 16),
              Text(
                s.fa
                    ? 'درخواست ورود به اتاق $code ارسال شد. به محض تأیید میزبان وارد می‌شی!'
                    : 'Join request sent for room $code. You will enter once approved.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                closed = true;
                widget.socketService.cancelJoinRequest();
                Navigator.of(ctx).pop();
              },
              child: Text(s.cancel),
            ),
          ],
        );
      },
    );

    await approvedSub?.cancel();
    await rejectedSub?.cancel();
  }

  Future<void> _checkUpdateManually(AppStrings s) async {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(s.fa ? '🔍 در حال بررسی نسخه جدید...' : '🔍 Checking for updates...'),
        duration: const Duration(seconds: 2),
      ),
    );
    final cfg = await RemoteConfigService().fetchConfig();
    if (!mounted) return;
    if (cfg != null &&
        RemoteConfigService.isNewerVersion(
          cfg.latestVersion,
          RemoteConfigService.currentAppVersion,
        )) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => FoxUpdaterScreen(
            socketService: widget.socketService,
            localeController: widget.localeController,
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(s.fa
              ? '✅ شما روی آخرین نسخه (${RemoteConfigService.currentAppVersion}) هستید!'
              : '✅ You are on the latest version (${RemoteConfigService.currentAppVersion})!'),
          backgroundColor: AppTheme.success,
        ),
      );
    }
  }

  Future<void> _pasteRoomCode() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.isEmpty) return;
    final cleaned = SocketService.extractRoomCode(text);
    _codeController.text = cleaned;
    _codeController.selection = TextSelection.collapsed(offset: cleaned.length);
  }

  void _openRoom() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RoomScreen(
          socketService: widget.socketService,
          localeController: widget.localeController,
        ),
      ),
    );
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppTheme.accent,
      ),
    );
  }

  Future<void> _openServerSettingsDialog(AppStrings s) async {
    final controller =
        TextEditingController(text: widget.socketService.serverUrl);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: Text(s.serverSettingsTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.serverSettingsDesc,
              style:
                  const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 12),
            Directionality(
              textDirection: TextDirection.ltr,
              child: TextField(
                controller: controller,
                decoration: const InputDecoration(
                  hintText: 'https://bebineem-production.up.railway.app',
                ),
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
              await widget.socketService.saveSettings(
                serverUrl: controller.text,
                displayName: _nameController.text,
              );
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text(s.save),
          ),
        ],
      ),
    );
    controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings(widget.localeController.isPersian);
    final recent = widget.socketService.recentRooms;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 12,
        title: Row(
          children: [
            const FoxMascot(size: 28, animate: false),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                s.appName,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 19),
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: AppTheme.primary.withOpacity(0.16),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'v${RemoteConfigService.currentAppVersion}',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primary,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: widget.localeController.toggleLanguage,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 36),
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.language, size: 17, color: AppTheme.primary),
            label: Text(
              s.langBadge,
              style: const TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          IconButton(
            tooltip: s.fa ? 'راهنمای استفاده' : 'How to use',
            visualDensity: VisualDensity.compact,
            onPressed: () => showBebineemGuideDialog(context, s),
            icon: const Icon(Icons.help_outline_rounded, size: 21, color: AppTheme.primary),
          ),
          IconButton(
            tooltip: s.serverSettingsTitle,
            visualDensity: VisualDensity.compact,
            onPressed: () => _openServerSettingsDialog(s),
            icon: const Icon(Icons.settings_outlined, size: 21),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -0.45),
            radius: 1.15,
            colors: [
              Color(0xFF1A1625),
              AppTheme.background,
            ],
          ),
        ),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Center(child: FoxMascot(size: 72, animate: false)),
                      const SizedBox(height: 16),
                      Text(
                        s.homeHeadline,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        s.homeSubtitle,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 24),
                      TextField(
                        controller: _nameController,
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(
                          labelText: s.nameLabel,
                          hintText: s.nameHint,
                          prefixIcon: const Icon(Icons.person_outline),
                        ),
                      ),
                      const SizedBox(height: 18),
                      ElevatedButton.icon(
                        onPressed: _isBusy ? null : _handleCreateRoom,
                        icon: _isBusy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.add_circle_outline),
                        label: Text(s.createRoomBtn),
                      ),
                      const SizedBox(height: 22),
                      Row(
                        children: [
                          const Expanded(child: Divider(color: Color(0xFF2B3245))),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              s.orJoinDivider,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                          const Expanded(child: Divider(color: Color(0xFF2B3245))),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Directionality(
                        textDirection: TextDirection.ltr,
                        child: TextField(
                          controller: _codeController,
                          textAlign: TextAlign.center,
                          maxLength: 6,
                          inputFormatters: [RoomCodeInputFormatter()],
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 4,
                          ),
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _handleJoinRoom(s),
                          decoration: InputDecoration(
                            counterText: '',
                            hintText: s.roomCodeHint,
                            hintStyle: const TextStyle(
                              fontSize: 13,
                              letterSpacing: 0,
                              fontWeight: FontWeight.normal,
                            ),
                            suffixIcon: IconButton(
                              tooltip: s.pasteTooltip,
                              onPressed: _pasteRoomCode,
                              icon: const Icon(
                                Icons.content_paste_rounded,
                                size: 20,
                                color: AppTheme.primary,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: _isBusy ? null : () => _handleJoinRoom(s),
                        icon: const Icon(Icons.login),
                        label: Text(s.joinRoomBtn),
                      ),
                      const SizedBox(height: 14),
                      TextButton(
                        onPressed: () => showBebineemGuideDialog(context, s),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.help_outline_rounded, size: 18, color: AppTheme.primary),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                s.fa
                                    ? 'ببینیم چیه و چطور کار می‌کنه؟ (راهنما و سوالات رایج)'
                                    : 'How does Bebineem work? (Guide & FAQ)',
                                textAlign: TextAlign.center,
                                softWrap: true,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => launchUrl(
                              Uri.parse('https://t.me/otaqe_pni'),
                              mode: LaunchMode.externalApplication,
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF6BD0FF),
                              side: BorderSide(color: const Color(0xFF2AABEE).withOpacity(0.55)),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            ),
                            icon: const Icon(Icons.send_rounded, size: 18),
                            label: Text(
                              s.fa ? 'کانال تلگرام (@otaqe_pni)' : 'Telegram (@otaqe_pni)',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _checkUpdateManually(s),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.textSecondary,
                              side: const BorderSide(color: Color(0xFF2B3245)),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            ),
                            icon: const Icon(Icons.system_update_rounded, size: 17),
                            label: Text(
                              s.fa
                                  ? 'بررسی آپدیت (v${RemoteConfigService.currentAppVersion})'
                                  : 'Check Update (v${RemoteConfigService.currentAppVersion})',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                      if (recent.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text(
                          s.recentRoomsLabel,
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: recent
                              .map(
                                (code) => ActionChip(
                                  backgroundColor: AppTheme.surfaceElevated,
                                  side: const BorderSide(
                                    color: Color(0xFF2B3245),
                                  ),
                                  label: Text(
                                    code,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 1.5,
                                    ),
                                  ),
                                  onPressed: _isBusy
                                      ? null
                                      : () => _handleJoinRoom(
                                            s,
                                            overrideCode: code,
                                          ),
                                ),
                              )
                              .toList(),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
