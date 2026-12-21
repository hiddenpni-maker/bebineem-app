import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AppLang { fa, en }

class LocaleController extends ChangeNotifier {
  static const String _prefLang = 'bebineem_app_lang';
  AppLang _lang = AppLang.fa;

  AppLang get lang => _lang;
  bool get isPersian => _lang == AppLang.fa;
  Locale get locale =>
      isPersian ? const Locale('fa', 'IR') : const Locale('en', 'US');
  TextDirection get textDirection =>
      isPersian ? TextDirection.rtl : TextDirection.ltr;

  Future<void> loadSavedLanguage() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefLang);
    if (saved == 'en') {
      _lang = AppLang.en;
    } else {
      _lang = AppLang.fa;
    }
    notifyListeners();
  }

  Future<void> toggleLanguage() async {
    _lang = isPersian ? AppLang.en : AppLang.fa;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefLang, isPersian ? 'fa' : 'en');
  }
}

/// Casual, friendly bilingual strings (Persian + English) for Bebineem v2.0.
class AppStrings {
  final bool fa;
  const AppStrings(this.fa);

  String get appName => fa ? 'ببینیم' : 'Bebineem';
  String get langBadge => fa ? 'EN' : 'FA';

  // Splash & Fox Updater
  List<String> get wittyLines => fa
      ? const [
          'روباه داره پاپ‌کورن آماده می‌کنه...',
          'داریم دنبال سریع‌ترین سرور می‌گردیم...',
          'زیرنویس فارسی داره مرتب میشه...',
          'چراغ‌های سینما داره کم میشه...',
        ]
      : const [
          'The fox is popping some popcorn...',
          'Finding the fastest server for you...',
          'Polishing subtitles and sync engine...',
          'Dimming the cinema lights...',
        ];

  String get checkingServers => fa
      ? 'داریم سرورها و آپدیت جدید رو چک می‌کنیم...'
      : 'Checking servers and updates...';
  String get pickingFastestServer =>
      fa ? 'در حال انتخاب سریع‌ترین سرور...' : 'Picking the healthiest server...';
  String updateFound(String ver) =>
      fa ? 'نسخه جدید $ver اومده!' : 'New version $ver is ready!';
  String resumeUpdateHeadline(String ver) =>
      fa ? 'ادامه دانلود نسخه $ver' : 'Resuming download for v$ver';
  String versionChip(String ver) => fa ? 'نسخه $ver' : 'v$ver';
  String get resumedBadge =>
      fa ? 'ادامه از قبل (بدون دانلود مجدد)' : 'Resumed where you left off';
  String get downloadComplete =>
      fa ? 'دانلود تموم شد! آماده‌ست برای نصب' : 'Download complete (100%)';
  String downloadProgress(int pct, String done, String total) =>
      fa ? '$pct٪  •  $done از $total' : '$pct%  •  $done of $total';
  String get installNow => fa ? 'نصب نسخه جدید' : 'Install Update';
  String get pauseDownload => fa ? 'توقف موقت' : 'Pause';
  String get resumeDownload => fa ? 'ادامه دانلود' : 'Resume';
  String get later => fa ? 'بعداً' : 'Later';

  // Home Screen
  String get homeHeadline => fa
      ? 'با دوستات فیلم ببین، بدون لگ و دردسر زیرنویس'
      : 'Watch together with zero lag and clean subtitles';
  String get homeSubtitle => fa
      ? 'نه ثبت‌نام می‌خواد نه رمز! یه اتاق بساز، کد ۶ رقمی‌اش رو بفرست و بزن بریم.'
      : 'No sign-up, no password. Make a room, share the 6-char code, and hit play.';
  String get nameLabel =>
      fa ? 'اسمت چی باشه؟ (اختیاری)' : 'Your nickname (optional)';
  String get nameHint =>
      fa ? 'مثلاً: سارا، علی، پنی...' : 'e.g. Alex, Sara...';
  String get createRoomBtn =>
      fa ? 'ساخت اتاق جدید با یک کلیک' : 'Create Room in 1 Click';
  String get orJoinDivider =>
      fa ? 'یا برو تو اتاق دوستات' : 'or join a friend’s room';
  String get roomCodeHint => fa
      ? 'کد ۶ رقمی اتاق (مثلاً K7M4P9)'
      : '6-char room code (e.g. K7M4P9)';
  String get pasteTooltip => fa ? 'چسباندن کد از کلیپ‌بورد' : 'Paste code';
  String get recentRoomsLabel => fa ? 'اتاق‌های اخیر:' : 'Recent rooms:';
  String get joinRoomBtn => fa ? 'ورود به اتاق' : 'Join Room';
  String get enterCodeError => fa
      ? 'کد اتاق باید ۶ کاراکتر باشد!'
      : 'Room code must be 6 characters!';
  String get serverSettingsTitle =>
      fa ? 'تنظیمات آدرس سرور' : 'Server Address Settings';
  String get serverSettingsDesc => fa
      ? 'آدرس سرور ببینیم رو اینجا بذار (اگه سرور پشتیبان باشه خودکار وصل میشه به سالم‌ترینش):'
      : 'Set your Bebineem sync server URL (backup servers auto-failover if configured):';
  String get cancel => fa ? 'بی‌خیال' : 'Cancel';
  String get save => fa ? 'ذخیره' : 'Save';

  // Room Screen
  String get roomLabel => fa ? 'اتاق' : 'Room';
  String get hostOnlyLabel => fa ? 'فقط میزبان' : 'Host only';
  String get hostOnlyTooltip => fa
      ? 'اگه روشن باشه فقط میزبان می‌تونه فیلم رو استپ یا جلو/عقب کنه'
      : 'Only the host can play, pause, or seek';
  String get pickLocalTooltip => fa ? 'انتخاب فایل فیلم' : 'Pick local movie';
  String get lanShareTooltip =>
      fa ? 'پخش مستقیم فایل من در Wi-Fi / شبکه محلی' : 'Stream my file over Wi-Fi / LAN';
  String get lanShareActive =>
      fa ? 'پخش مستقیم Wi-Fi فعال شد! همه در این شبکه می‌تونن ببینن.' : 'LAN Wi-Fi stream active for room!';
  String get lanShareFailed =>
      fa ? 'آی‌پی شبکه محلی پیدا نشد. به Wi-Fi وصل شو.' : 'Could not detect LAN IP. Connect to Wi-Fi.';
  String get lanShareBadge => fa ? 'پخش زنده Wi-Fi' : 'LAN Live';
  String get directLinkTooltip => fa ? 'لینک مستقیم فیلم' : 'Direct movie link';
  String get uploadSubTooltip =>
      fa ? 'ارسال زیرنویس فارسی (.srt)' : 'Send subtitle (.srt)';
  String get countdownTooltip =>
      fa ? 'شمارش معکوس هماهنگ ۳-۲-۱' : 'Synced 3-2-1 Countdown';
  String get toggleChatTooltip =>
      fa ? 'باز و بسته کردن پنل اجتماعی' : 'Show/hide social panel';
  String participantsCount(int n) => fa ? '$n نفر' : '$n online';
  String get hostTag => fa ? ' (میزبان)' : ' (Host)';
  String get bufferingTag => fa ? ' • بافر' : ' • buffering';
  String get durationMismatchWarning => fa
      ? 'طول این فایل با فایل میزبان فرق داره! احتمالاً از دو سایت مختلف دانلود کردید و ممکنه چند ثانیه عقب و جلو بشه.'
      : 'Your file duration differs from the host’s video. You might have downloaded from different sources.';
  String get inviteCopied => fa
      ? 'کد ۶ رقمی اتاق کپی شد! بفرست برای دوستات.'
      : '6-char room code copied!';
  String get onlyHostSubError => fa
      ? 'فقط میزبان می‌تونه زیرنویس اتاق رو عوض کنه.'
      : 'Only the host can change the room subtitle.';
  String subtitleSent(String name) => fa
      ? 'زیرنویس «$name» مرتب شد و برای همه فرستاده شد!'
      : 'Subtitle "$name" repaired and sent to everyone!';
  String get directUrlDialogTitle =>
      fa ? 'پخش از لینک مستقیم' : 'Stream from Direct URL';
  String get directUrlDialogDesc => fa
      ? 'لینک دانلود فیلم رو اینجا بذار تا همه‌تون با هم و هم‌زمان ببینید:'
      : 'Paste a direct video link to watch together:';
  String get movieNameOptional =>
      fa ? 'اسم فیلم (اختیاری)' : 'Movie title (optional)';
  String get playForRoom => fa ? 'پخش برای اتاق' : 'Play for Room';

  // Player
  String get readyBadge => fa ? 'آماده' : 'Ready';
  String get syncedBadge => fa ? 'همگام' : 'Synced';
  String get resyncBadge => fa ? 'همگام‌سازی مجدد' : 'Resynced';
  String get smoothFastBadge =>
      fa ? 'تنظیم نرم (1.05x)' : 'Smooth catch-up (1.05x)';
  String get smoothSlowBadge =>
      fa ? 'تنظیم نرم (0.95x)' : 'Smooth slow-down (0.95x)';
  String waitingBufferBadge(String name) =>
      fa ? 'صبر برای اینترنت $name...' : 'Waiting for $name...';
  String get onlyHostControlToast => fa
      ? 'توی این اتاق فقط میزبان می‌تونه پخش رو کنترل کنه.'
      : 'Only the host can control playback in this room.';
  String get playTooltip => fa ? 'پخش' : 'Play';
  String get pauseTooltip => fa ? 'توقف' : 'Pause';
  String get back10Tooltip => fa ? '۱۰ ثانیه عقب' : 'Back 10s';
  String get forward10Tooltip => fa ? '۱۰ ثانیه جلو' : 'Forward 10s';
  String get fullscreenTooltip => fa ? 'تمام‌صفحه' : 'Fullscreen';
  String get exitFullscreenTooltip => fa ? 'خروج از تمام‌صفحه' : 'Exit fullscreen';
  String get tracksTooltip =>
      fa ? 'انتخاب صدا (دوبله/اصلی) و زیرنویس داخلی' : 'Audio & subtitle tracks';
  String get audioTracksTitle => fa ? 'ترک صدا (دوبله / زبان اصلی)' : 'Audio Tracks';
  String get embeddedSubTitle => fa ? 'زیرنویس‌های داخلی فایل' : 'Embedded Subtitles';
  String get subSizeLabel => fa ? 'اندازه زیرنویس' : 'Subtitle size';
  String get noTracksFound => fa ? 'ترک دیگری داخل این فایل نیست.' : 'No extra tracks found.';
  String subtitleOffsetLabel(String sign, double offset) => fa
      ? 'زیرنویس: $sign${offset.toStringAsFixed(1)}s'
      : 'Sub: $sign${offset.toStringAsFixed(1)}s';
  String get subEarlierTooltip => fa ? '۰.۵ ثانیه عقب‌تر' : '0.5s earlier';
  String get subLaterTooltip => fa ? '۰.۵ ثانیه جلوتر' : '0.5s later';
  String hostPickedLocal(String title) => fa
      ? 'میزبان فایل «$title» رو انتخاب کرده'
      : 'Host picked "$title"';
  String get noMovieYet =>
      fa ? 'چطوری می‌خواید فیلم ببینید؟' : 'How do you want to watch?';
  String get pickLocalHint => fa
      ? 'همون نسخه از فایل فیلم رو از دستگاهت انتخاب کن (اگه نسخه دیگه داری، از پخش وای‌فای یا پخش زنده وب استفاده کنید).'
      : 'Pick the exact same movie file on your device, or ask the host to stream over Wi-Fi.';
  String get pickAnySourceHint => fa
      ? 'اگه هر دو دقیقاً یک نسخه فیلم دارید هر کس فایل خودش رو باز کنه (نت تقریباً صفر). اگه کنار همید از پخش وای‌فای استفاده کن!'
      : 'If everyone has the exact same file, open it locally (~0 data), or share over Wi-Fi / direct link.';
  String get pickLocalBtn =>
      fa ? 'فایل فیلم رو دارم' : 'Open Movie File';
  String get lanShareBtn =>
      fa ? 'پخش روی وای‌فای خونه' : 'Share on Wi-Fi';
  String get pickUrlBtn => fa ? 'لینک فیلم دارم' : 'Paste Movie Link';

  // Social Panel (Chat / Poll / Queue)
  String get tabChat => fa ? 'گپ' : 'Chat';
  String get tabPoll => fa ? 'نظرسنجی' : 'Poll';
  String get tabQueue => fa ? 'صف پخش' : 'Queue';
  String get chatEmpty => fa
      ? 'گپ رو شروع کن یا یه ری‌اکشن بفرست!'
      : 'Say hi or drop a reaction!';
  String get chatHint => fa ? 'یه چیزی بنویس...' : 'Type a message...';
  String typingIndicator(String name) =>
      fa ? '$name در حال نوشتن...' : '$name is typing...';

  // Poll
  String get noPollYet => fa
      ? 'هنوز نظرسنجی ساخته نشده! برای انتخاب فیلم امشب یه نظرسنجی بساز.'
      : 'No active poll yet. Create one to vote on tonight’s movie!';
  String get createPollBtn => fa ? 'ساخت نظرسنجی جدید' : 'New Movie Poll';
  String get pollQuestionHint =>
      fa ? 'سؤال (مثلاً: امشب چی ببینیم؟)' : 'Question (e.g. Tonight’s movie?)';
  String pollOptionHint(int i) => fa ? 'گزینه $i' : 'Option $i';
  String get createBtn => fa ? 'ساخت' : 'Create';
  String get closePollBtn => fa ? 'بستن نظرسنجی' : 'Close Poll';
  String get pollClosedBadge => fa ? 'بسته شد' : 'Closed';
  String totalVotesLabel(int n) => fa ? '$n رأی' : '$n votes';

  // Queue
  String get queueEmpty => fa
      ? 'صف پخش خالیه! لینک قسمت‌های بعدی سریال رو اضافه کن.'
      : 'Queue is empty. Add direct links for your next episodes!';
  String get addToQueueBtn => fa ? 'افزودن به صف' : 'Add to Queue';
  String get playNextBtn => fa ? 'پخش بعدی' : 'Play Next';
}
