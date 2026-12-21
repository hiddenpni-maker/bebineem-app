import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../l10n/app_strings.dart';
import '../theme/app_theme.dart';

/// Visual, zero-jargon in-app Guide & FAQ for Android & Windows (v2.9.2).
Future<void> showBebineemGuideDialog(BuildContext context, AppStrings s) {
  final fa = s.fa;
  return showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: AppTheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 620),
        child: DefaultTabController(
          length: 2,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 10, 6),
                child: Row(
                  children: [
                    const Icon(Icons.menu_book_rounded, color: AppTheme.primary, size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        fa ? 'راهنمای تصویری و ساده ببینیم' : 'Visual Guide',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              TabBar(
                labelColor: AppTheme.primary,
                unselectedLabelColor: AppTheme.textSecondary,
                indicatorColor: AppTheme.primary,
                labelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                tabs: [
                  Tab(text: fa ? 'حالت‌های تماشا' : 'Watch Modes'),
                  Tab(text: fa ? 'سوالات رایج' : 'FAQ'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _VisualModesTab(fa: fa),
                    _FaqTab(fa: fa),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(fa ? 'گرفتم، بزن بریم!' : 'Got it!'),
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

class _VisualModesTab extends StatelessWidget {
  final bool fa;
  const _VisualModesTab({required this.fa});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ModeDiagramCard(
            badge: fa ? '⚡ حالت ۱: هر دو فایل فیلم رو دارید' : '⚡ Mode 1: Both have the movie',
            badgeColor: AppTheme.success,
            leftIcon: Icons.smartphone_rounded,
            leftLabel: fa ? 'فایل روی گوشی تو' : 'Your file',
            centerIcon: Icons.sync_rounded,
            centerLabel: fa ? 'مصرف نت ≈ ۰' : '~0 MB Data',
            rightIcon: Icons.laptop_rounded,
            rightLabel: fa ? 'فایل روی دستگاه دوستت' : "Friend's file",
            title: fa ? '⏯️ هر دو دقیقاً یک نسخه از فیلم رو دارید' : '⏯️ Everyone has the exact same file',
            body: fa
                ? 'هر کس همون فایل فیلم رو از دستگاه خودش باز می‌کنه؛ دکمه‌های پخش، توقف و جلو/عقب بردن برای همه هم‌زمان کار می‌کنه و مصرف اینترنت تقریباً صفره. نکته مهم: فیلم رو از یک سایت و یک نسخه دانلود کنید!'
                : 'Each person opens the exact same file. Play/Pause/Seek stay in sync with original quality and almost zero internet usage.',
          ),
          const SizedBox(height: 10),
          _ModeDiagramCard(
            badge: fa ? '📡 حالت ۲: فقط یک نفر فیلم رو داره' : '📡 Mode 2: Only one person has it',
            badgeColor: AppTheme.primary,
            leftIcon: Icons.cast_connected_rounded,
            leftLabel: fa ? 'دستگاه میزبان' : 'Host device',
            centerIcon: Icons.wifi_tethering_rounded,
            centerLabel: fa ? 'پخش زنده' : 'Live Stream',
            rightIcon: Icons.ondemand_video_rounded,
            rightLabel: fa ? 'تماشای زنده دوستت' : 'Friend watches live',
            title: fa ? '🖥️ دوستت لازم نیست چیزی دانلود کنه!' : '🖥️ Your friend does not need to download',
            body: fa
                ? '• تو یه خونه هستید: دکمه «پخش روی وای‌فای خونه» رو بزن تا فیلم مستقیم برای دوستت پخش بشه.\n'
                    '• دو تا شهر مختلف هستید: توی نسخه وب ببینیم دکمه «پخش زنده» رو بزن (با تیک صدا)؛ فیلم بدون فیلترشکن زنده برای دوستت پخش می‌شه!'
                : '• Same Wi-Fi: Tap Wi-Fi Share to stream directly.\n'
                    '• Different cities: Use Screen Share in the web app to stream live with sound (VPN-free).',
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF2AABEE).withOpacity(0.12),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF2AABEE).withOpacity(0.45)),
            ),
            child: Row(
              children: [
                const Icon(Icons.send_rounded, color: Color(0xFF2AABEE), size: 28),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        fa ? 'کانال تلگرام ما (@otaqe_pni)' : 'Telegram Channel (@otaqe_pni)',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                      ),
                      Text(
                        fa ? 'آپدیت‌های جدید و آموزش‌ها اینجاست' : 'Latest updates & tips',
                        style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => launchUrl(
                    Uri.parse('https://t.me/otaqe_pni'),
                    mode: LaunchMode.externalApplication,
                  ),
                  child: Text(fa ? 'عضویت' : 'Join'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeDiagramCard extends StatelessWidget {
  final String badge;
  final Color badgeColor;
  final IconData leftIcon;
  final String leftLabel;
  final IconData centerIcon;
  final String centerLabel;
  final IconData rightIcon;
  final String rightLabel;
  final String title;
  final String body;

  const _ModeDiagramCard({
    required this.badge,
    required this.badgeColor,
    required this.leftIcon,
    required this.leftLabel,
    required this.centerIcon,
    required this.centerLabel,
    required this.rightIcon,
    required this.rightLabel,
    required this.title,
    required this.body,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: badgeColor.withOpacity(0.42)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: badgeColor.withOpacity(0.16),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              badge,
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: badgeColor),
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF0B0E14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                Column(
                  children: [
                    Icon(leftIcon, color: badgeColor, size: 24),
                    const SizedBox(height: 4),
                    Text(leftLabel, style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary)),
                  ],
                ),
                Column(
                  children: [
                    Icon(centerIcon, color: badgeColor, size: 20),
                    const SizedBox(height: 2),
                    Text(centerLabel, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: badgeColor)),
                  ],
                ),
                Column(
                  children: [
                    Icon(rightIcon, color: Colors.lightBlueAccent, size: 24),
                    const SizedBox(height: 4),
                    Text(rightLabel, style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(title, style: const TextStyle(fontSize: 12.8, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(
            body,
            style: const TextStyle(fontSize: 11.8, color: AppTheme.textSecondary, height: 1.55),
          ),
        ],
      ),
    );
  }
}

class _FaqTab extends StatelessWidget {
  final bool fa;
  const _FaqTab({required this.fa});

  @override
  Widget build(BuildContext context) {
    final items = fa
        ? [
            (
              'اگه من و دوستم فیلم رو از دو سایت مختلف دانلود کنیم می‌شه با هم ببینیم؟',
              'چون تبلیغ اول یا ثانیه‌های فیلم تو سایت‌های مختلف فرق داره، ممکنه چند ثانیه از هم عقب و جلو بیفتید. راه‌حل راحت: یا هر دو دقیقاً همون یک فایل رو از یک سایت دانلود کنید، یا فقط یک نفر فیلم رو باز کنه و از «پخش روی وای‌فای خونه» (یا «پخش زنده» در نسخه وب) استفاده کنید!',
            ),
            (
              'فیلم من جایی آپلود می‌شه؟',
              'نه اصلاً! هیچ فیلمی جایی آپلود یا ذخیره نمی‌شه. فیلم روی دستگاه خودت پخش می‌شه و سرور فقط ثانیه پخش و پیام‌های چت رو هماهنگ می‌کنه.',
            ),
            (
              'چقدر حجم اینترنت مصرف می‌کنه؟',
              'وقتی هر دو نفر فایل فیلم رو دارید یا روی وای‌فای خونه هستید، مصرف اینترنت تقریباً صفره (فقط در حد چت کردن).',
            ),
            (
              'در حالت تمام‌صفحه چطور چت رو کنار ویدیو ببینم؟',
              'وقتی فیلم تمام‌صفحه شد، روی صفحه بزن تا نوار پایین بیاد و آیکون چت (💬) کنار دکمه تمام‌صفحه رو بزن تا چت زنده مثل کیک و یوتیوب کنار ویدیو باز بشه!',
            ),
            (
              'آپدیت برنامه چطوری انجام می‌شه؟',
              'هر وقت نسخه جدیدی منتشر بشه، خود برنامه مثل دیسکورد هنگام باز شدن بهت اطلاع می‌ده و با یک کلیک دانلود و نصب می‌شه. از صفحه اصلی هم می‌تونی دستی بررسی کنی.',
            ),
          ]
        : [
            (
              'Is my movie uploaded anywhere?',
              'Never! Your file stays private on your device. Only playback timestamps and chat messages are synced.',
            ),
            (
              'How do I show chat in fullscreen?',
              'Tap the screen in fullscreen mode and press the chat icon next to the fullscreen button.',
            ),
          ];

    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final item = items[i];
        return Container(
          decoration: BoxDecoration(
            color: AppTheme.surfaceElevated,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF2B3245)),
          ),
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              iconColor: AppTheme.primary,
              collapsedIconColor: AppTheme.textSecondary,
              title: Text(
                item.$1,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    item.$2,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                      height: 1.6,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
