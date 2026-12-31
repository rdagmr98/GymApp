import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:archive/archive.dart' as arc;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/gestures.dart' show ScaleGestureRecognizer, GestureDisposition;
import 'package:vibration/vibration.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:math' as scala;
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture, TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:camera/camera.dart';
// ignore: deprecated_member_use
import 'js_stub.dart' if (dart.library.js) 'dart:js' as js;
import 'gif_exercise_catalog.dart';
import 'exercise_catalog.dart';
import 'workout_templates.dart';
import 'app_l.dart';
import 'foto_filtro.dart';
import 'progression.dart';
import 'progress_analysis.dart';
import 'coach_sync.dart';

// Colore accento globale (tema)
/// Superserie coerenti: ogni gruppo è una fila di almeno 2 esercizi consecutivi, numerati 1, 2, 3… in ordine.
/// Dopo elimina e riordina non restano gruppi da un esercizio solo (il runner li tratterebbe da superserie).
void sistemaSuperserie(List<ExerciseConfig> ex) {
  var n = 0;
  for (var i = 0; i < ex.length;) {
    final g = ex[i].supersetGroup;
    var j = i + 1;
    while (g > 0 && j < ex.length && ex[j].supersetGroup == g) {
      j++;
    }
    final nuovo = j - i >= 2 ? ++n : 0;
    for (var k = i; k < j; k++) {
      ex[k].supersetGroup = nuovo;
    }
    i = j;
  }
}

/// Returns true if dark mode is active
bool _isDarkCtx(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark;

/// Contenuto alto almeno quanto la viewport e nativo dopo: la pubblicità si vede solo scorrendo.
Widget _belowFold({
  required Widget ad,
  required List<Widget> children,
  EdgeInsets padding = EdgeInsets.zero,
}) => LayoutBuilder(
  builder: (_, box) => SingleChildScrollView(
    padding: padding,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: scala.max(0.0, box.maxHeight - padding.vertical)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
        _SottoPiega(ad),
      ],
    ),
  ),
);

/// Come ListView.builder, con il nativo dopo uno spazio che riempie la viewport: si vede solo scorrendo.
Widget _listBelowFold({
  required Widget ad,
  required EdgeInsets padding,
  required int itemCount,
  required NullableIndexedWidgetBuilder itemBuilder,
}) => CustomScrollView(
  slivers: [
    SliverPadding(
      padding: padding,
      sliver: SliverList(delegate: SliverChildBuilderDelegate(itemBuilder, childCount: itemCount)),
    ),
    const SliverFillRemaining(hasScrollBody: false, child: SizedBox.shrink()),
    SliverToBoxAdapter(child: _SottoPiega(ad)),
  ],
);

/// Mostra un nativo già caricato e chiama [onGone] quando esce di scena (popup chiuso, recupero finito, esercizio lasciato).
class _AdSlot extends StatefulWidget {
  const _AdSlot(this.ad, this.onGone);
  final NativeAd ad;
  final void Function(NativeAd ad) onGone;

  @override
  State<_AdSlot> createState() => _AdSlotState();
}

class _AdSlotState extends State<_AdSlot> {
  @override
  void dispose() {
    final ad = widget.ad;
    final onGone = widget.onGone;
    WidgetsBinding.instance.addPostFrameCallback((_) => onGone(ad));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AdWidget(ad: widget.ad);
}

/// Nativo che si carica da solo, per le schermate senza un nativo già caricato. Solo sotto la piega.
class _SelfNativeAd extends StatefulWidget {
  const _SelfNativeAd(this.adUnitId);
  final String adUnitId;

  @override
  State<_SelfNativeAd> createState() => _SelfNativeAdState();
}

class _SelfNativeAdState extends State<_SelfNativeAd> {
  NativeAd? _ad;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) return;
    _ad = NativeAd(
      adUnitId: widget.adUnitId,
      factoryId: kWorkoutNativeAdFactoryId,
      request: const AdRequest(),
      listener: NativeAdListener(
        onAdLoaded: (_) {
          if (mounted) setState(() => _loaded = true);
        },
        onAdFailedToLoad: (ad, error) {
          ad.dispose();
          _ad = null;
          debugPrint('native ad failed to load: $error');
        },
      ),
    );
    _ad!.load().catchError((_) {});
  }

  @override
  void dispose() {
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded || _ad == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      child: SizedBox(
        width: double.infinity,
        height: 260,
        child: ClipRRect(borderRadius: BorderRadius.circular(16), child: AdWidget(ad: _ad!)),
      ),
    );
  }
}

/// Pill unica per valori (ultima volta, conferma) e suggerimenti in allenamento.
/// Senza [color] è neutra; con [color] è tinta (suggerimenti).
Widget _pill(BuildContext context, String text,
    {IconData? icon, Color? color, double fontSize = 13, VoidCallback? onTap}) {
  final dark = _isDarkCtx(context);
  final fg = color ?? (dark ? Colors.white : Colors.black87);
  final box = Container(
    padding: EdgeInsets.symmetric(horizontal: fontSize * 0.95, vertical: fontSize * 0.45),
    decoration: BoxDecoration(
      color: color?.withAlpha(dark ? 30 : 24) ?? (dark ? Colors.white.withAlpha(16) : Colors.black.withAlpha(10)),
      border: Border.all(color: color?.withAlpha(90) ?? (dark ? Colors.white12 : Colors.black12)),
      borderRadius: BorderRadius.circular(100),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: fontSize + 2, color: fg),
          SizedBox(width: fontSize * 0.4),
        ],
        Text(text, style: TextStyle(color: fg, fontSize: fontSize, fontWeight: FontWeight.w700)),
        if (onTap != null) Icon(Icons.chevron_right_rounded, size: fontSize + 2, color: fg.withAlpha(160)),
      ],
    ),
  );
  return onTap == null ? box : GestureDetector(onTap: onTap, child: box);
}

/// Serie dell'esercizio a pallini: fatte piene, la prossima allungata; tutte verdi a esercizio finito.
Widget _setDots(BuildContext context, int done, int tot) {
  final accent = Theme.of(context).colorScheme.primary;
  final off = _isDarkCtx(context) ? Colors.white24 : Colors.black26;
  return Semantics(
    label: '${AppL.setsDone}: $done ${AppL.of} $tot',
    child: Wrap(
      alignment: WrapAlignment.center,
      spacing: 5,
      runSpacing: 5,
      children: [
        for (var i = 0; i < tot; i++)
          Container(
            width: i == done ? 22 : 9,
            height: 9,
            decoration: BoxDecoration(
              color: done >= tot ? const Color(0xFF00C46A) : i < done ? accent : i == done ? accent.withAlpha(130) : off,
              borderRadius: BorderRadius.circular(100),
            ),
          ),
      ],
    ),
  );
}

/// Preferenze del backup completo, con il tipo atteso ('s' testo, 'j' lista o mappa JSON, 'b' sì/no, 'i' intero).
/// Fuori di proposito: collegamento al coach, donazioni web, widget, allenamento in corso, percorso della suoneria.
const Map<String, String> _kBackup = {
  'client_routine': 'j', 'client_history': 'j', 'carryover_weights': 'j', 'body_weight': 'j',
  'microcycle_done': 'j', 'microcycle_last_sessions': 'j',
  'athlete_name': 's', 'app_lang': 's', 'alarm_sound_type': 's', 'microcycle_completed_at': 's', 'last_workout_date': 's',
  'streak_count': 'i', 'accent_color': 'i',
  'timer_sound_enabled': 'b', 'vibration_enabled': 'b', 'wakelock_enabled': 'b', 'auto_start_timer': 'b',
  'confirm_series_enabled': 'b', 'show_weight_suggestion': 'b', 'progression_preset': 'b', 'use_pounds': 'b',
  'disable_weight_keyboard': 'b', 'dark_mode': 'b', 'weight_first_seen': 'b', 'warmup_scelto': 'b',
  'progression_asked': 'b', 'share_layout': 'i',
  'share_filtro': 'i', 'share_coach': 'b', 'coach_donna': 'b', 'coach_scelto': 'b',
  'coach_ciao': 'b', 'coach_progressi': 'b', 'coach_share_no': 's',
};
String? _tipoBackup(String k) => k.startsWith('last_session_date_') ? 's' : _kBackup[k];

/// Scheda, storico, streak, peso e impostazioni in un testo solo.
String creaBackup(SharedPreferences p) => jsonEncode({
  'tipo': 'BACKUP_GYMAPP',
  'creato': DateTime.now().toIso8601String(),
  'dati': {for (final k in p.getKeys()) if (_tipoBackup(k) != null) k: p.get(k)},
});

/// Valori del backup, già controllati: un valore del tipo sbagliato bloccherebbe l'app all'avvio.
Map<String, Object> leggiBackup(String text) {
  final m = jsonDecode(text.replaceFirst('\uFEFF', '').trim());
  if (m is! Map || m['tipo'] != 'BACKUP_GYMAPP' || m['dati'] is! Map) throw const FormatException();
  final out = <String, Object>{};
  (m['dati'] as Map).forEach((k, v) {
    final ok = switch (_tipoBackup('$k')) {
      's' => v is String,
      'j' => v is String && (k == 'carryover_weights' ? jsonDecode(v) is Map : jsonDecode(v) is List),
      'b' => v is bool,
      'i' => v is int,
      _ => null, // chiave di una versione più nuova: si ignora
    };
    if (ok == false) throw const FormatException();
    if (ok == true) out['$k'] = v as Object;
  });
  if (!out.containsKey('client_routine') && !out.containsKey('client_history')) throw const FormatException();
  for (final d in jsonDecode('${out['client_routine'] ?? '[]'}') as List) {
    WorkoutDay.fromJson(Map<String, dynamic>.from(d as Map));
  }
  for (final h in jsonDecode('${out['client_history'] ?? '[]'}') as List) {
    if (h is! Map || h['series'] is! List) throw const FormatException();
  }
  return out;
}

Future<void> applicaBackup(SharedPreferences p, Map<String, Object> dati) async {
  // prima si scrive, poi si toglie ciò che nel backup non c'era
  for (final MapEntry(key: k, value: v) in dati.entries) {
    if (v is bool) await p.setBool(k, v);
    if (v is int) await p.setInt(k, v);
    if (v is String) await p.setString(k, v);
  }
  for (final k in p.getKeys().toList()) {
    if ((_tipoBackup(k) != null && !dati.containsKey(k)) || k.startsWith('workout_in_progress')) await p.remove(k);
  }
}

typedef PesoCorporeo = ({DateTime d, double kg});

/// Peso corporeo salvato (sempre in kg), dal più vecchio; le voci rovinate si saltano.
List<PesoCorporeo> leggiPesi(String? raw) {
  final out = <PesoCorporeo>[];
  try {
    for (final e in jsonDecode(raw ?? '[]') as List) {
      final d = e is Map ? DateTime.tryParse('${e['d']}') : null;
      final kg = e is Map ? e['kg'] : null;
      if (d != null && kg is num) out.add((d: d, kg: kg.toDouble()));
    }
  } catch (_) {}
  return out..sort((a, b) => a.d.compareTo(b.d));
}

String scriviPesi(List<PesoCorporeo> l) =>
    jsonEncode([for (final p in l) {'d': p.d.toIso8601String().substring(0, 10), 'kg': p.kg}]);

/// Miniatura dell'esercizio su fondo bianco, come nelle liste della scheda.
Widget _exThumb(String name, String? gif, {double size = 44}) {
  final g = exerciseGifPath(name, gif);
  final icon = Icon(Icons.fitness_center, size: scala.min(20.0, size * 0.6), color: Colors.black26);
  return Container(
    width: size,
    height: size,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(scala.min(12.0, size * 0.27))),
    child: g == null
        ? icon
        : Image.asset(g, fit: BoxFit.contain, cacheWidth: (size * 3).round(), errorBuilder: (_, __, ___) => icon),
  );
}

/// Bottom inset under CTAs.
/// Web: always 0 (no iPhone home-indicator detach).
/// Android: content already sits above the nav bar via
/// WindowCompat.setDecorFitsSystemWindows(true) — only padding.bottom remains
/// (usually 0). Never use viewPadding or a floor-64 (would double-lift CTAs).
double _bottomNavInset(BuildContext context) {
  if (kIsWeb) return 0;
  return MediaQuery.paddingOf(context).bottom;
}

final ValueNotifier<Color> appAccentNotifier = ValueNotifier<Color>(
  const Color(0xFF00F2FF),
);
final ValueNotifier<ThemeMode> appThemeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
final coachDonna = ValueNotifier<bool>(false); // quale coach accompagna l'utente

// Istanza globale del plugin
final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin =
    FlutterLocalNotificationsPlugin();

String _limitToOneEmoji(String s) {
  final RegExp emojiRe = RegExp(
    r'[\u{1F300}-\u{1F9FF}]|[\u{2600}-\u{27BF}]|[\u{FE00}-\u{FE0F}]',
    unicode: true,
  );
  final matches = emojiRe.allMatches(s).toList();
  if (matches.length <= 1) return s;
  String result = s;
  for (int i = matches.length - 1; i >= 1; i--) {
    result = result.replaceRange(matches[i].start, matches[i].end, '');
  }
  return result.trim();
}

// Canale nativo: beep/notifiche timer, widget, schede .workout aperte da fuori (getPendingScheda)
const _gymFileChannel = MethodChannel('gym_file_reader');

Future<void> cercaEsercizioSuYoutube(String nomeEsercizio) async {
  String query = Uri.encodeComponent("esecuzione $nomeEsercizio");
  final Uri url = Uri.parse(
    "https://www.youtube.com/results?search_query=$query",
  );

  if (kIsWeb) {
    // Se sei su WEB, apre una nuova scheda del browser
    await launchUrl(url, webOnlyWindowName: '_blank');
  } else {
    // Se sei su APP, usa la modalità esterna per non bloccare l'app
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
      throw Exception('Errore apertura YouTube');
    }
  }
}

// Flag globale: notifiche pronte
bool _notificationsReady = false;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // niente rotazione: in palestra il telefono si gira di continuo (utente 2026-12-06)
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  tz_data.initializeTimeZones();

  // Inizializza notifiche prima di runApp — stesso pattern di app_cliente (funziona!)
  const AndroidInitializationSettings initAndroid =
      AndroidInitializationSettings('ic_notification');
  const InitializationSettings initSettings = InitializationSettings(
    android: initAndroid,
  );
  await flutterLocalNotificationsPlugin.initialize(initSettings);
  _notificationsReady = true;

  if (!kIsWeb && Platform.isAndroid) {
    final androidPlugin = flutterLocalNotificationsPlugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    // permesso notifiche: al primo allenamento, con spiegazione (chiediNotificheUnaVolta), non all'avvio
    // Canali con importanza corretta — allineati ad app_cliente
    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        'timer_gym',
        'Timer Recupero',
        importance: Importance.max,
      ),
    );
    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        'timer_gym_alert',
        'Timer Fine Recupero',
        importance: Importance.max,
      ),
    );
    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        'timer_gym_cd',
        'Timer in corso',
        importance: Importance.defaultImportance,
      ),
    );
    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        'streak_reminder',
        'Streak Reminder',
        importance: Importance.high,
      ),
    );
  }

  // Inizializza MobileAds PRIMA di runApp — stesso pattern di app_cliente (evita crash ads)
  try {
    if (!kIsWeb) {
      await MobileAds.instance.initialize();
      // Registra il telefono di sviluppo come test device AdMob: gli annunci
      // mostrati qui diventano test ads, i click accidentali non contano
      // come invalid traffic e non rischiano il ban dell'account.
      await MobileAds.instance.updateRequestConfiguration(
        RequestConfiguration(
          testDeviceIds: ['AB9A963A409B8CE72B2204636633BD87'],
        ),
      );
    }
  } catch (_) {}

  // App content above system bars (not edge-to-edge under nav bar).
  await SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.manual,
    overlays: SystemUiOverlay.values,
  );
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarIconBrightness: Brightness.light,
    ),
  );

  runApp(const ClientGymApp());
  _initPluginsBackground();
}

Future<void> _initPluginsBackground() async {
  // Precarica annuncio interstitial (MobileAds già inizializzato in main)
  if (!kIsWeb) {
    try {
      AdManager.instance.loadInterstitial();
    } catch (_) {}
  }
}

class ClientGymApp extends StatefulWidget {
  const ClientGymApp({super.key});
  @override
  State<ClientGymApp> createState() => _ClientGymAppState();
}

class _ClientGymAppState extends State<ClientGymApp> {
  @override
  void initState() {
    super.initState();
    _loadAccentColor();
  }

  Future<void> _loadAccentColor() async {
    final prefs = await SharedPreferences.getInstance();
    final hex = prefs.getInt('accent_color') ?? 0xFF00F2FF;
    appAccentNotifier.value = Color(hex);
    final dark = prefs.getBool('dark_mode') ?? true;
    appThemeModeNotifier.value = dark ? ThemeMode.dark : ThemeMode.light;
    coachDonna.value = prefs.getBool('coach_donna') ?? false;
  }

  ThemeData _buildLightTheme(Color accent) => gymLightTheme(accent);
  ThemeData _buildTheme(Color accent) => gymDarkTheme(accent);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appThemeModeNotifier,
      builder: (_, themeMode, __) => ValueListenableBuilder<Color>(
        valueListenable: appAccentNotifier,
        builder: (_, accent, __) => MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _buildLightTheme(accent),
          darkTheme: _buildTheme(accent),
          themeMode: themeMode,
          // Android 15+ con targetSdk 35+ impone l'edge-to-edge (setDecorFitsSystemWindows ignorato): con i 3 tasti
          // la barra copriva i pulsanti in fondo. Tutto sopra la barra, anche bottom sheet e dialog.
          builder: (context, child) => CoachSopra(
            child: ColoredBox(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: SafeArea(top: false, left: false, right: false, child: child!),
            ),
          ),
          home: const GymAppHome(),
        ),
      ),
    );
  }
}

/// Pulsanti uguali in tutta l'app (utente 2026-12-08: «sembrano fatti da persone diverse»):
/// raggio 14, testo w800, pieno = accento con testo nero (gli accenti sono tutti chiari), contorno = accento.
/// Negli styleFrom locali solo colori e dimensioni, mai shape o textStyle.
ThemeData _withGymButtons(ThemeData t, Color accent) {
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  // dal textTheme: stessa famiglia di font del resto dell'app (uno stile senza famiglia usa quello di sistema)
  final text = t.textTheme.labelLarge!.merge(const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, letterSpacing: 0.2));
  const pad = EdgeInsets.symmetric(horizontal: 18, vertical: 12);
  const minSize = Size(64, 48);
  return t.copyWith(
    appBarTheme: t.appBarTheme.copyWith(titleTextStyle: t.textTheme.titleLarge!.merge(t.appBarTheme.titleTextStyle)),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: accent,
        foregroundColor: Colors.black,
        elevation: 0,
        shape: shape,
        textStyle: text,
        padding: pad,
        minimumSize: minSize,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: accent,
        foregroundColor: Colors.black,
        shape: shape,
        textStyle: text,
        padding: pad,
        minimumSize: minSize,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: accent,
        side: BorderSide(color: accent.withAlpha(150)),
        shape: shape,
        textStyle: text,
        padding: pad,
        minimumSize: minSize,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: accent, shape: shape, textStyle: text),
    ),
  );
}

// Titoli delle intestazioni: uno stile solo, nessun override locale.
const _gymAppBarTitle = TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -0.2);

ThemeData gymLightTheme(Color accent) => _withGymButtons(
      ThemeData.light().copyWith(
      scaffoldBackgroundColor: const Color(0xFFF2F2F7),
      primaryColor: accent,
      colorScheme: ColorScheme.light(
        primary: accent,
        surface: Colors.white,
        onSurface: Colors.black87,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        centerTitle: true,
        iconTheme: const IconThemeData(color: Colors.black87),
        titleTextStyle: _gymAppBarTitle.copyWith(color: Colors.black87),
        systemOverlayStyle: const SystemUiOverlayStyle(
          statusBarIconBrightness: Brightness.dark,
          statusBarBrightness: Brightness.light,
          systemNavigationBarIconBrightness: Brightness.dark,
        ),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: Colors.white,
        selectedItemColor: accent,
        unselectedItemColor: Colors.black38,
      ),
      drawerTheme: const DrawerThemeData(
        backgroundColor: Colors.white,
      ),
      dividerTheme: const DividerThemeData(color: Color(0xFFE0E0E0)),
      cardTheme: const CardThemeData(color: Colors.white),
      listTileTheme: const ListTileThemeData(
        textColor: Colors.black87,
        iconColor: Colors.black54,
      ),
      ),
      accent,
    );

ThemeData gymDarkTheme(Color accent) => _withGymButtons(
      ThemeData.dark().copyWith(
        scaffoldBackgroundColor: Colors.black,
        primaryColor: accent,
        colorScheme: ColorScheme.dark(
          primary: accent,
          surface: const Color(0xFF1C1C1E),
        ),
        appBarTheme: AppBarTheme(
          // trasparente: l'intestazione prende lo sfondo della pagina, qualunque sia
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          elevation: 0,
          centerTitle: true,
          iconTheme: const IconThemeData(color: Colors.white),
          titleTextStyle: _gymAppBarTitle.copyWith(color: Colors.white),
          systemOverlayStyle: const SystemUiOverlayStyle(
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
            systemNavigationBarIconBrightness: Brightness.light,
          ),
        ),
      ),
      accent,
    );


double kgToLb(double kg) => kg * 2.2046226218;

double lbToKg(double lb) => lb / 2.2046226218;

String formatWeightValue(
  double kg, {
  bool usePounds = false,
  int maxDecimals = 2,
}) {
  final value = usePounds ? kgToLb(kg) : kg;
  final fixed = value.toStringAsFixed(maxDecimals);
  return fixed.contains('.')
      ? fixed.replaceFirst(RegExp(r'\.?0+$'), '')
      : fixed;
}

const String kWorkoutNativeAdFactoryId = 'workout_native';
const String kWorkoutInlineNativeAdUnitId =
    'ca-app-pub-2556899149200560/1884973095';
const String kConfirmPopupNativeAdUnitId =
    'ca-app-pub-2556899149200560/9356269000';
const String kTimerRestNativeAdUnitId =
    'ca-app-pub-2556899149200560/7742361478';
const String kWorkoutStartNativeAdUnitId =
    'ca-app-pub-2556899149200560/1171323500';
const String kWorkoutRecapNativeAdUnitId =
    'ca-app-pub-2556899149200560/8785030152';
const String kExerciseListNativeAdUnitId =
    'ca-app-pub-2556899149200560/5601523103';
const String kChartsNativeAdUnitId = 'ca-app-pub-2556899149200560/5601523103';
const String kWorkoutProgressNativeAdUnitId =
    'ca-app-pub-2556899149200560/3760460847';
const String kOverallProgressNativeAdUnitId =
    'ca-app-pub-2556899149200560/8735561710';
const String kTutorialNativeAdUnitId = 'ca-app-pub-2556899149200560/4047708794';
const String kChooseExerciseNativeAdUnitId = 'ca-app-pub-2556899149200560/4310484557';
const String _webDonationPromptedAtKey = 'web_donation_prompted_at';
const String _webDonationProceededAtKey = 'web_donation_proceeded_at';
const String _webDonationReceiptKey = 'web_donation_receipt_id';
const String _webIosInstallHintSeenKey = 'web_ios_install_hint_seen';
const String _webDonationBannerDismissedAtKey = 'web_donation_banner_dismissed_at';
const Duration _webDonationGracePeriod = Duration(days: 30);
const Duration _webDonationBannerHideDuration = Duration(days: 7);
// ponytail: blocco donazione disattivato, riattivare mettendo true per ripristinare l'app che si blocca
const bool kWebDonationLockEnabled = false;
const String _webDonationVoluntaryLastShownKey = 'web_donation_voluntary_last_shown_at';
const String _webWorkoutsDoneKey = 'web_workouts_done';

/// [eur]: importo già compilato su paypal.me, altrimenti importo libero.
Future<void> openPaypalDonationPage([int? eur]) async {
  final uri = Uri.parse('https://paypal.me/gianmarcosare${eur == null ? '' : '/${eur}EUR'}');
  if (kIsWeb) {
    await launchUrl(uri, webOnlyWindowName: '_blank');
    return;
  }
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

Future<void> _recordWebDonationPromptIfNeeded() async {
  if (!kIsWeb) return;
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getString(_webDonationPromptedAtKey) == null) {
    await prefs.setString(
      _webDonationPromptedAtKey,
      DateTime.now().toIso8601String(),
    );
  }
}

Future<void> _recordWebDonationProceed(String receiptId) async {
  if (!kIsWeb) return;
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(
    _webDonationProceededAtKey,
    DateTime.now().toIso8601String(),
  );
  await prefs.setString(_webDonationReceiptKey, receiptId.trim().toUpperCase());
}

Future<bool> _isWebDonationLocked() async {
  if (!kIsWeb) return false;
  final prefs = await SharedPreferences.getInstance();
  final acknowledgedAtRaw = prefs.getString(_webDonationProceededAtKey);
  final receiptId = prefs.getString(_webDonationReceiptKey)?.trim() ?? '';
  if (acknowledgedAtRaw != null && receiptId.isNotEmpty) return false;
  final promptedAtRaw = prefs.getString(_webDonationPromptedAtKey);
  if (promptedAtRaw == null) return false;
  final promptedAt = DateTime.tryParse(promptedAtRaw);
  if (promptedAt == null) return false;
  return DateTime.now().difference(promptedAt) >= _webDonationGracePeriod;
}

Future<({bool locked, bool acknowledged, int daysLeft})>
getWebDonationGateState() async {
  if (!kIsWeb || !kWebDonationLockEnabled) {
    return (locked: false, acknowledged: true, daysLeft: 999);
  }
  final prefs = await SharedPreferences.getInstance();
  final now = DateTime.now();
  final promptedAtRaw = prefs.getString(_webDonationPromptedAtKey);
  final acknowledgedAtRaw = prefs.getString(_webDonationProceededAtKey);
  final receiptId = prefs.getString(_webDonationReceiptKey)?.trim() ?? '';

  DateTime? promptedAt = DateTime.tryParse(promptedAtRaw ?? '');
  final acknowledgedAt = DateTime.tryParse(acknowledgedAtRaw ?? '');
  if (promptedAt == null) {
    promptedAt = now;
    await prefs.setString(_webDonationPromptedAtKey, now.toIso8601String());
  }

  final anchor = acknowledgedAt ?? promptedAt;
  final daysSince = now.difference(anchor).inDays;
  final daysLeft = scala.max(0, _webDonationGracePeriod.inDays - daysSince);
  return (
    locked: acknowledgedAt == null || receiptId.isEmpty
        ? daysSince >= _webDonationGracePeriod.inDays
        : false,
    acknowledged: acknowledgedAt != null && receiptId.isNotEmpty,
    daysLeft: daysLeft,
  );
}

/// Offerta libera sul web (iPhone): nei momenti felici, traguardi di allenamenti o un record, mai un blocco.
/// Traguardo al massimo una volta a settimana, record al massimo una volta al mese.
Future<void> maybeShowVoluntaryDonationReminder(BuildContext context, {bool record = false}) async {
  if (!kIsWeb || kWebDonationLockEnabled) return;
  final prefs = await SharedPreferences.getInstance();
  final done = (prefs.getInt(_webWorkoutsDoneKey) ?? 0) + 1;
  await prefs.setInt(_webWorkoutsDoneKey, done);
  final milestone = const {5, 10, 25}.contains(done) || done % 50 == 0;
  final lastShown = DateTime.tryParse(prefs.getString(_webDonationVoluntaryLastShownKey) ?? '');
  final since = lastShown == null ? null : DateTime.now().difference(lastShown);
  final show = milestone
      ? (since == null || since.inDays >= 7)
      : record && (since == null || since.inDays >= 30);
  if (!show) return;
  await prefs.setString(_webDonationVoluntaryLastShownKey, DateTime.now().toIso8601String());
  if (!context.mounted) return;
  final isDark = Theme.of(context).brightness == Brightness.dark;
  Widget amount(BuildContext c, int eur) => OutlinedButton(
    onPressed: () {
      Navigator.pop(c);
      openPaypalDonationPage(eur);
    },
    child: Text('$eur €', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
  );
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: isDark ? const Color(0xFF1C1C1E) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(
        milestone
            ? AppL.workoutsCount(done)
            : AppL.newPersonalRecordTitle,
        textAlign: TextAlign.center,
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            AppL.supportCoffeeMsg,
            textAlign: TextAlign.center,
            style: TextStyle(color: isDark ? Colors.white70 : Colors.black87, height: 1.4),
          ),
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [amount(c, 1), amount(c, 3), amount(c, 5)],
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () {
              Navigator.pop(c);
              openPaypalDonationPage();
            },
            child: Text(AppL.anotherAmount),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(AppL.maybeLater),
        ),
      ],
    ),
  );
}

/// Permesso notifiche chiesto una volta sola, al primo allenamento e spiegando a cosa serve (prima era in main(),
/// prima ancora della scelta della lingua). Su web non serve.
Future<void> chiediNotificheUnaVolta(BuildContext context) async {
  if (kIsWeb) return;
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool('exact_asked') ?? false) return;
  await prefs.setBool('exact_asked', true);
  final android = flutterLocalNotificationsPlugin
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  if (android == null) return;
  // chi aggiorna ha già le notifiche, ma da Android 14 gli allarmi esatti vanno concessi a mano
  final notifiche = await android.areNotificationsEnabled() ?? false;
  final esatti = await android.canScheduleExactNotifications() ?? true;
  if (notifiche && esatti) return;
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      icon: const Icon(Icons.notifications_active_rounded, size: 36),
      title: Text(AppL.restTimerAlerts, textAlign: TextAlign.center),
      content: Text(
        AppL.restTimerAlertsMsg,
        textAlign: TextAlign.center,
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(AppL.continueBtn))],
    ),
  );
  if (!notifiche) await android.requestNotificationsPermission();
  if (!esatti) await android.requestExactAlarmsPermission();
}

/// Allenamenti senza pubblicità a schermo intero, per la prima impressione.
const int kNoInterstitialSessions = 3;

/// Allenamenti fatti: sessioni distinte dello storico (le voci vecchie senza session_id contano per data).
int sessioniFatte(List<dynamic> history) =>
    {for (final e in history) if (e is Map) e['session_id'] ?? e['date']}.length;

class AdManager {
  AdManager._();
  static final AdManager instance = AdManager._();

  InterstitialAd? _finishInterstitialAd;
  InterstitialAd? _startInterstitialAd;
  bool _isFinishAdLoaded = false;
  bool _isStartAdLoaded = false;

  static const String _finishInterstitialAdUnitId =
      'ca-app-pub-2556899149200560/4751310597';
  static const String _startInterstitialAdUnitId =
      'ca-app-pub-2556899149200560/8622605985';
  static const String bannerAdUnitId = 'ca-app-pub-2556899149200560/2699862325';

  void loadInterstitial() {
    _loadFinishInterstitial();
    _loadStartInterstitial();
  }

  void _loadFinishInterstitial() {
    InterstitialAd.load(
      adUnitId: _finishInterstitialAdUnitId,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          _finishInterstitialAd = ad;
          _isFinishAdLoaded = true;
          ad.fullScreenContentCallback = FullScreenContentCallback(
            onAdDismissedFullScreenContent: (ad) {
              ad.dispose();
              _finishInterstitialAd = null;
              _isFinishAdLoaded = false;
              _loadFinishInterstitial();
            },
            onAdFailedToShowFullScreenContent: (ad, error) {
              ad.dispose();
              _finishInterstitialAd = null;
              _isFinishAdLoaded = false;
              _loadFinishInterstitial();
            },
          );
        },
        onAdFailedToLoad: (error) {
          _isFinishAdLoaded = false;
          debugPrint('Finish interstitial failed to load: $error');
        },
      ),
    );
  }

  void _loadStartInterstitial() {
    InterstitialAd.load(
      adUnitId: _startInterstitialAdUnitId,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          _startInterstitialAd = ad;
          _isStartAdLoaded = true;
          ad.fullScreenContentCallback = FullScreenContentCallback(
            onAdDismissedFullScreenContent: (ad) {
              ad.dispose();
              _startInterstitialAd = null;
              _isStartAdLoaded = false;
              _loadStartInterstitial();
            },
            onAdFailedToShowFullScreenContent: (ad, error) {
              ad.dispose();
              _startInterstitialAd = null;
              _isStartAdLoaded = false;
              _loadStartInterstitial();
            },
          );
        },
        onAdFailedToLoad: (error) {
          _isStartAdLoaded = false;
          debugPrint('Start interstitial failed to load: $error');
        },
      ),
    );
  }

  void showInterstitialThenRun(VoidCallback onComplete) {
    if (kIsWeb) {
      onComplete();
      return;
    }
    if (_isFinishAdLoaded && _finishInterstitialAd != null) {
      _finishInterstitialAd!.fullScreenContentCallback =
          FullScreenContentCallback(
            onAdDismissedFullScreenContent: (ad) {
              ad.dispose();
              _finishInterstitialAd = null;
              _isFinishAdLoaded = false;
              _loadFinishInterstitial();
              onComplete();
            },
            onAdFailedToShowFullScreenContent: (ad, error) {
              ad.dispose();
              _finishInterstitialAd = null;
              _isFinishAdLoaded = false;
              _loadFinishInterstitial();
              onComplete();
            },
          );
      _finishInterstitialAd!.show();
    } else {
      _loadFinishInterstitial();
      onComplete();
    }
  }

  void showStartInterstitialThenRun(VoidCallback onComplete) {
    if (kIsWeb) {
      onComplete();
      return;
    }
    if (_isStartAdLoaded && _startInterstitialAd != null) {
      _startInterstitialAd!.fullScreenContentCallback =
          FullScreenContentCallback(
            onAdDismissedFullScreenContent: (ad) {
              ad.dispose();
              _startInterstitialAd = null;
              _isStartAdLoaded = false;
              _loadStartInterstitial();
              onComplete();
            },
            onAdFailedToShowFullScreenContent: (ad, error) {
              ad.dispose();
              _startInterstitialAd = null;
              _isStartAdLoaded = false;
              _loadStartInterstitial();
              onComplete();
            },
          );
      _startInterstitialAd!.show();
    } else {
      _loadStartInterstitial();
      onComplete();
    }
  }
}

class GymAppHome extends StatefulWidget {
  const GymAppHome({super.key});
  @override
  State<GymAppHome> createState() => _GymAppHomeState();
}

class _GymAppHomeState extends State<GymAppHome> {
  bool _loading = true;
  bool _langChosen = false;
  bool _onboardingDone = false;

  @override
  void initState() {
    super.initState();
    _checkOnboarding();
  }

  Future<void> _checkOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    final langChosen = prefs.getBool('lang_chosen') ?? false;
    final done = prefs.getBool('onboarding_done') ?? false;
    final lang = prefs.getString('app_lang') ?? 'it';
    AppL.setLang(lang);
    if (mounted)
      setState(() {
        _langChosen = langChosen;
        _onboardingDone = done;
        _loading = false;
      });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        backgroundColor: _isDarkCtx(context) ? const Color(0xFF0A0A0A) : Colors.white,
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (!_langChosen) {
      return const LanguagePickerScreen();
    }
    if (!_onboardingDone) {
      return const OnboardingScreen();
    }
    return const ClientMainPage();
  }
}

class LanguagePickerScreen extends StatelessWidget {
  const LanguagePickerScreen({super.key});

  Future<void> _choose(BuildContext context, String lang) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('app_lang', lang);
    await prefs.setBool('lang_chosen', true);
    AppL.setLang(lang);
    if (!context.mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const OnboardingScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = _isDarkCtx(context);
    const langs = [
      ('it', '🇮🇹', 'Italiano'),
      ('en', '🇬🇧', 'English'),
      ('es', '🇪🇸', 'Español'),
      ('pt', '🇧🇷', 'Português'),
      ('fr', '🇫🇷', 'Français'),
      ('de', '🇩🇪', 'Deutsch'),
      ('el', '🇬🇷', 'Ελληνικά'),
      ('ar', '🇸🇦', 'العربية'),
      ('pl', '🇵🇱', 'Polski'),
      ('ro', '🇷🇴', 'Română'),
      ('hu', '🇭🇺', 'Magyar'),
    ];
    return Scaffold(
      backgroundColor: dark ? const Color(0xFF0A0A0A) : Colors.white,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox(height: 32),
              Icon(Icons.language_rounded, size: 72),
              const SizedBox(height: 20),
              Text(
                'Scegli la lingua / Choose your language',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: dark ? Colors.white : Colors.black87,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 28),
              Expanded(
                child: ListView.separated(
                  itemCount: langs.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (ctx, i) {
                    final (code, flag, name) = langs[i];
                    final isPrimary = i == 0;
                    return SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton(
                        onPressed: () => _choose(ctx, code),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isPrimary ? const Color(0xFF00F2FF) : Colors.transparent,
                          foregroundColor: isPrimary ? Colors.black : (dark ? Colors.white : Colors.black87),
                          elevation: 0,
                        ),
                        child: Text(
                          '$flag  $name',
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});
  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final PageController _pageCtrl = PageController();
  final TextEditingController _nameCtrl = TextEditingController();
  int _currentPage = 0;

  @override
  void dispose() {
    _pageCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  List<_OnboardingPage> get _pages => [
    _OnboardingPage(
      coach: 'ciao',
      title: AppL.welcomeTitle,
      text: AppL.coachHello,
    ),
    _OnboardingPage(
      coach: 'spiega',
      title: AppL.onboardingScheduleTitle,
      text: AppL.onboardingScheduleText,
    ),
    _OnboardingPage(
      coach: 'recupero',
      title: AppL.onboardingTrainTitle,
      text: AppL.onboardingTrainText,
      askName: true,
    ),
  ];
  // ponytail: 3 pagine (erano 5): progressi si scoprono usando l'app, la promo PT sta nel menu GYMAPP PRO


  Future<void> _completeOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('onboarding_done', true);
    await prefs.setBool('coach_scelto', true); // si è già presentato qui
    // nome facoltativo: intestazione del menu, schede condivise, progressi mandati al coach
    if (_nameCtrl.text.trim().isNotEmpty) await prefs.setString('athlete_name', _nameCtrl.text.trim());
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const ClientMainPage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF00F2FF);
    return Scaffold(
      backgroundColor: _isDarkCtx(context) ? const Color(0xFF0A0A0A) : Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: Visibility(
                visible: _currentPage < _pages.length - 1,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: TextButton(
                  onPressed: () => _pageCtrl.animateToPage(
                    _pages.length - 1,
                    duration: const Duration(milliseconds: 400),
                    curve: Curves.easeInOut,
                  ),
                  child: Text(AppL.skip, style: TextStyle(color: _isDarkCtx(context) ? Colors.white54 : Colors.black45)),
                ),
              ),
            ),
            Expanded(
              child: PageView.builder(
                controller: _pageCtrl,
                onPageChanged: (i) { if (mounted) setState(() => _currentPage = i); },
                itemCount: _pages.length,
                itemBuilder: (_, i) => _buildPage(_pages[i], accent),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(
                _pages.length,
                (i) => AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  margin: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 16,
                  ),
                  width: _currentPage == i ? 24 : 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: _currentPage == i ? accent : (_isDarkCtx(context) ? Colors.white24 : Colors.black26),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
              child: _currentPage == _pages.length - 1
                  ? SizedBox(
                      width: double.infinity,
                      height: 56,
                      child: ElevatedButton(
                        onPressed: _completeOnboarding,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: accent,
                          foregroundColor: Colors.black,
                        ),
                        child: Text(
                          AppL.startBtn,
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 18,
                            letterSpacing: 2,
                          ),
                        ),
                      ),
                    )
                  : SizedBox(
                      width: double.infinity,
                      height: 56,
                      child: ElevatedButton(
                        onPressed: () => _pageCtrl.nextPage(
                          duration: const Duration(milliseconds: 400),
                          curve: Curves.easeInOut,
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: accent,
                          foregroundColor: Colors.black,
                        ),
                        child: Text(
                          AppL.nextBtn,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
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

  Widget _buildPage(_OnboardingPage page, Color accent) {
    final dark = _isDarkCtx(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              page.title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: dark ? Colors.white : Colors.black87,
                fontSize: 26,
                fontWeight: FontWeight.w900,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 18),
            if (page.coach == 'ciao') ...[
              _Fumetto(page.text, size: 18, sotto: true),
              const SizedBox(height: 6),
              _CoachScelta(height: MediaQuery.sizeOf(context).height * (MediaQuery.sizeOf(context).height < 700 ? 0.21 : 0.34)),
            ] else
              _CoachDice.sotto(page.coach, page.text, height: MediaQuery.sizeOf(context).height * (page.askName ? 0.3 : 0.44)),
            if (page.askName) ...[
              const SizedBox(height: 20),
              TextField(
                controller: _nameCtrl,
                textAlign: TextAlign.center,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _completeOnboarding(),
                decoration: InputDecoration(
                  hintText: AppL.yourNameOptional,
                  prefixIcon: Icon(Icons.person_rounded, color: accent),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                AppL.shownWhenSharingSchedule,
                textAlign: TextAlign.center,
                style: TextStyle(color: dark ? Colors.white60 : Colors.black54, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _OnboardingPage {
  final String coach;
  final String title;
  final String text;
  final bool askName;
  const _OnboardingPage({
    required this.coach,
    required this.title,
    required this.text,
    this.askName = false,
  });
}

// --- STREAK SYSTEM ---

/// Aggiorna la streak dopo aver completato una sessione.
/// [dayName] = nome del giorno completato
/// [totalSessionNames] = nomi di tutti i giorni nella scheda
Future<int> updateStreak(String dayName, List<String> totalSessionNames) async {
  final prefs = await SharedPreferences.getInstance();
  final now = DateTime.now();
  int streak = prefs.getInt('streak_count') ?? 0;

  // Sessioni già completate nel microciclo corrente
  final microJson = prefs.getString('microcycle_done') ?? '[]';
  Set<String> microDone = Set<String>.from(jsonDecode(microJson));
  // Rimuovi sessioni non più presenti nella scheda
  if (totalSessionNames.isNotEmpty) {
    microDone = microDone.intersection(Set<String>.from(totalSessionNames));
  }

  // REGOLA 7 GIORNI: se una sessione del piano non è stata fatta da >7 giorni → reset streak
  for (final name in totalSessionNames) {
    if (name == dayName) continue;
    final lastStr = prefs.getString('last_session_date_$name');
    if (lastStr != null) {
      final last = DateTime.tryParse(lastStr);
      if (last != null && now.difference(last).inDays > 13) {
        streak = 0;
        break;
      }
    }
  }

  // LOGICA MICROCICLO
  final bool newCycleStarting = microDone.isEmpty;
  if (microDone.contains(dayName)) {
    // Sessione ripetuta nel microciclo corrente → il vecchio ciclo non è stato completato,
    // si ricomincia da capo con questa sessione.
    streak = 0;
    microDone = {dayName};
    await prefs.remove('microcycle_completed_at');
  } else {
    if (newCycleStarting) {
      // Prima sessione del nuovo microciclo — cancella lo stato "appena completato"
      await prefs.remove('microcycle_completed_at');
    }
    microDone.add(dayName);
    // Microciclo completo quando tutte le sessioni sono state fatte
    if (totalSessionNames.isNotEmpty &&
        totalSessionNames.every((n) => microDone.contains(n))) {
      streak++;
      await prefs.setString('microcycle_completed_at', now.toIso8601String());
      await prefs.setString('microcycle_last_sessions', jsonEncode(microDone.toList()));
      microDone = {}; // Azzera per il prossimo microciclo
    }
  }

  await prefs.setInt('streak_count', streak);
  await prefs.setString('microcycle_done', jsonEncode(microDone.toList()));
  await prefs.setString('last_session_date_$dayName', now.toIso8601String());
  await prefs.setString('last_workout_date', now.toIso8601String());

  return streak;
}

/// Legge il valore attuale della streak.
Future<int> getStreak() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getInt('streak_count') ?? 0;
}

/// Legge streak count + sessioni completate nel microciclo corrente.
Future<({int count, Set<String> done})> getStreakData() async {
  final prefs = await SharedPreferences.getInstance();
  final count = prefs.getInt('streak_count') ?? 0;
  final json = prefs.getString('microcycle_done') ?? '[]';
  Set<String> done = Set<String>.from(jsonDecode(json));
  // Se il microciclo è stato appena completato (< 2 giorni fa) e non è ancora
  // iniziato il successivo, mostra tutti i badge come conquistati
  if (done.isEmpty) {
    final completedAtStr = prefs.getString('microcycle_completed_at');
    if (completedAtStr != null) {
      final completedAt = DateTime.tryParse(completedAtStr);
      if (completedAt != null && DateTime.now().difference(completedAt).inDays < 2) {
        final lastJson = prefs.getString('microcycle_last_sessions') ?? '[]';
        done = Set<String>.from(jsonDecode(lastJson));
      }
    }
  }
  return (count: count, done: done);
}

/// Controlla se l'utente non si allena da più di 2 giorni e mostra notifica giornaliera.
Future<void> checkAndScheduleStreakNotification(String lang) async {
  if (kIsWeb) return;
  final prefs = await SharedPreferences.getInstance();
  final lastStr = prefs.getString('last_workout_date');
  if (lastStr == null) return;
  final last = DateTime.tryParse(lastStr);
  if (last == null) return;
  final daysSince = DateTime.now().difference(last).inDays;
  // Don't show immediate notification — AlarmManager handles background delivery.
  // Only reschedule if no alarm is pending (alarm was somehow missed).
  if (daysSince >= 2) {
    final nextFireStr = prefs.getString('streak_reminder_next_fire');
    final nextFireMs = int.tryParse(nextFireStr ?? '0') ?? 0;
    if (nextFireMs <= DateTime.now().millisecondsSinceEpoch) {
      await scheduleStreakReminder(lang, force: true);
    }
  }
}

/// Pianifica notifica streak giornaliera 48h dopo l'ultimo allenamento, poi ripete ogni giorno.
/// Chiamare dopo ogni allenamento completato per resettare il timer.
Future<void> scheduleStreakReminder(String lang, {bool force = false}) async {
  if (kIsWeb) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    // Se non è forzato (es. apertura app), non riprogrammare se c'è già un allarme in futuro.
    // Questo evita che ogni apertura dell'app resetti l'allarme e lo mandi a delay=0.
    if (!force) {
      final nextFireStr = prefs.getString('streak_reminder_next_fire');
      final nextFireMs = int.tryParse(nextFireStr ?? '0') ?? 0;
      if (nextFireMs > DateTime.now().millisecondsSinceEpoch) return;
    }
    try {
      await flutterLocalNotificationsPlugin.cancel(9901);
    } catch (_) {}
    try {
      await _gymFileChannel.invokeMethod('cancelStreakReminderNotification');
    } catch (_) {}
    final lastStr = prefs.getString('last_workout_date');
    final lastWorkout =
        DateTime.tryParse(lastStr ?? '')?.toLocal() ?? DateTime.now();
    final scheduledDate = lastWorkout.add(const Duration(hours: 48));
    // Salva l'orario pianificato in modo che il receiver e l'apertura successiva sappiano che c'è un allarme attivo
    await prefs.setString('streak_reminder_next_fire', scheduledDate.millisecondsSinceEpoch.toString());
    final title = AppL.t(lang, 'keepStreakAlive');
    final body = AppL.t(lang, 'streakReminderBody').replaceAll('{days}', '2');
    if (Platform.isAndroid) {
      final delayMs = scheduledDate
          .difference(DateTime.now())
          .inMilliseconds
          .clamp(0, 2147483647);
      await _gymFileChannel.invokeMethod('scheduleStreakReminderNotification', {
        'delayMs': delayMs,
        'title': title,
        'body': body,
      });
      return;
    }
    await flutterLocalNotificationsPlugin.zonedSchedule(
      9901,
      title,
      body,
      tz.TZDateTime.from(scheduledDate, tz.local),
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'streak_reminder',
          'Streak Reminder',
          channelDescription: 'Remind user to train to keep their streak',
          importance: Importance.high,
          priority: Priority.high,
          icon: 'ic_notification',
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
    );
  } catch (e) {
    debugPrint('scheduleStreakReminder: $e');
  }
}

// --- TRADUZIONE MUSCOLI E TESTO ESERCIZI IT → EN ---

/// Traduce i nomi dei muscoli dall'italiano all'inglese quando la lingua è EN.
String translateMuscle(String italian) {
  if (AppL.lang == 'it' || italian.isEmpty) return italian;
  const Map<String, Map<String, String>> _langMuscles = {
    'en': {
      'Gran dorsale': 'Latissimus Dorsi', 'Romboidi': 'Rhomboids',
      'Grande pettorale': 'Pectoralis Major', 'Gran pettorale': 'Pectoralis Major',
      'Pettorale minore': 'Pectoralis Minor', 'Bicipiti': 'Biceps', 'Tricipiti': 'Triceps',
      'Deltoidi anteriori': 'Front Deltoids', 'Deltoide anteriore': 'Front Deltoid',
      'Deltoide laterale': 'Lateral Deltoid', 'Deltoide posteriore': 'Rear Deltoid',
      'Brachioradiale': 'Brachioradialis',
      'Deltoide (fascio anteriore e laterale)': 'Deltoid (front & lateral)',
      'Deltoide (tutte le fasce)': 'Deltoid (all heads)', 'Deltoide': 'Deltoid',
      'Trapezio superiore': 'Upper Trapezius', 'Trapezio medio': 'Mid Trapezius', 'Trapezio': 'Trapezius',
      'Gran dentato': 'Serratus Anterior', 'Quadricipiti': 'Quadriceps',
      'Femorali': 'Hamstrings', 'Ischiocrurali': 'Hamstrings',
      'Gluteo grande': 'Gluteus Maximus', 'Gluteo medio': 'Gluteus Medius',
      'Gluteo minore': 'Gluteus Minimus', 'Glutei': 'Glutes',
      'Polpacci': 'Calves', 'Gastrocnemio': 'Gastrocnemius', 'Soleo': 'Soleus',
      "Adduttori dell'anca": 'Hip Adductors', 'Adduttori': 'Adductors', 'Abduttori': 'Abductors',
      'Flessori anca': 'Hip Flexors', 'Flessori avambraccio': 'Forearm Flexors', 'Avambracci': 'Forearms',
      'Lombari': 'Lower Back', 'Erettori spinali': 'Spinal Erectors',
      'Rettosaddominale (fascio inferiore)': 'Lower Rectus Abdominis',
      'Rettosaddominale': 'Rectus Abdominis', 'Obliqui': 'Obliques',
      'Trasverso addome': 'Transverse Abdominis', 'Sovraspinato': 'Supraspinatus',
      'Grande rotondo': 'Teres Major', 'Piccolo rotondo': 'Teres Minor', 'Piriforme': 'Piriformis',
      'Gracile': 'Gracilis', 'Pettineo': 'Pectineus',
      'Bicipiti (picco)': 'Biceps (peak)', 'Bicipiti, Brachioradiale': 'Biceps, Brachioradialis',
      'Tricipiti (capo laterale)': 'Triceps (lateral head)', 'Tricipiti (capo lungo)': 'Triceps (long head)',
      'Capo laterale e mediale': 'Lateral and medial heads',
      'Petto superiore (clavicolare)': 'Upper chest (clavicular head)',
      'Petto (grande pettorale)': 'Chest (pectoralis major)',
      'Glutei (grande gluteo)': 'Glutes (gluteus maximus)',
      'Muscolatura principale coinvolta': 'Main muscles', 'Muscolatura di supporto': 'Supporting muscles',
      'Mobilità articolare generale': 'General joint mobility',
      'Infraspinato': 'Infraspinatus', 'Sottoscapolare': 'Subscapularis', 'Cuffia dei rotatori': 'Rotator cuff',
      'Estensori del collo': 'Neck extensors', 'Flessori del collo': 'Neck flexors',
      'Tensore fascia lata': 'Tensor fasciae latae', 'Tibiale anteriore': 'Tibialis anterior', 'Quadrato dei lombi': 'Quadratus lumborum',
      'Sistema cardiovascolare': 'Cardiovascular system',
      'Polpacci, Sistema cardiovascolare': 'Calves, Cardiovascular system',
      'Core': 'Core', 'Spalle': 'Shoulders', 'Dorso': 'Back', 'Gambe': 'Legs', 'Braccia': 'Arms',
    },
    'es': {
      'Gran dorsale': 'Dorsal ancho', 'Romboidi': 'Romboides',
      'Grande pettorale': 'Pectoral mayor', 'Gran pettorale': 'Pectoral mayor',
      'Pettorale minore': 'Pectoral menor', 'Bicipiti': 'B\u00edceps', 'Tricipiti': 'Tr\u00edceps',
      'Deltoidi anteriori': 'Deltoides anteriores', 'Deltoide anteriore': 'Deltoides anterior',
      'Deltoide laterale': 'Deltoides lateral', 'Deltoide posteriore': 'Deltoides posterior',
      'Brachioradiale': 'Braquiorradial',
      'Deltoide (fascio anteriore e laterale)': 'Deltoides (fasc\u00edculo anterior y lateral)',
      'Deltoide (tutte le fasce)': 'Deltoides (todas las cabezas)', 'Deltoide': 'Deltoides',
      'Trapezio superiore': 'Trapecio superior', 'Trapezio medio': 'Trapecio medio', 'Trapezio': 'Trapecio',
      'Gran dentato': 'Serrato anterior', 'Quadricipiti': 'Cu\u00e1driceps',
      'Femorali': 'Isquiotibiales', 'Ischiocrurali': 'Isquiotibiales',
      'Gluteo grande': 'Gl\u00fateo mayor', 'Gluteo medio': 'Gl\u00fateo medio',
      'Gluteo minore': 'Gl\u00fateo menor', 'Glutei': 'Gl\u00fateos',
      'Polpacci': 'Pantorrillas', 'Gastrocnemio': 'Gastrocnemio', 'Soleo': 'S\u00f3leo',
      "Adduttori dell'anca": 'Aductores de cadera', 'Adduttori': 'Aductores', 'Abduttori': 'Abductores',
      'Flessori anca': 'Flexores de cadera', 'Flessori avambraccio': 'Flexores del antebrazo',
      'Avambracci': 'Antebrazos', 'Lombari': 'Lumbar', 'Erettori spinali': 'Erectores espinales',
      'Rettosaddominale (fascio inferiore)': 'Recto abdominal (inferior)',
      'Rettosaddominale': 'Recto abdominal', 'Obliqui': 'Oblicuos',
      'Trasverso addome': 'Transverso abdominal', 'Sovraspinato': 'Supraespinoso',
      'Grande rotondo': 'Redondo mayor', 'Piccolo rotondo': 'Redondo menor', 'Piriforme': 'Piriforme',
      'Gracile': 'Gr\u00e1cil', 'Pettineo': 'Pect\u00edneo',
      'Bicipiti (picco)': 'B\u00edceps (pico)', 'Bicipiti, Brachioradiale': 'B\u00edceps, Braquiorradial',
      'Tricipiti (capo laterale)': 'Tr\u00edceps (cabeza lateral)',
      'Tricipiti (capo lungo)': 'Tr\u00edceps (cabeza larga)',
      'Capo laterale e mediale': 'Cabeza lateral y medial',
      'Petto superiore (clavicolare)': 'Pectoral superior (clavicular)',
      'Petto (grande pettorale)': 'Pecho (pectoral mayor)',
      'Glutei (grande gluteo)': 'Gl\u00fateos (gl\u00fateo mayor)',
      'Muscolatura principale coinvolta': 'M\u00fasculos principales',
      'Muscolatura di supporto': 'M\u00fasculos de apoyo',
      'Mobilità articolare generale': 'Movilidad articular general',
      'Infraspinato': 'Infraespinoso', 'Sottoscapolare': 'Subescapular', 'Cuffia dei rotatori': 'Manguito rotador',
      'Estensori del collo': 'Extensores del cuello', 'Flessori del collo': 'Flexores del cuello',
      'Tensore fascia lata': 'Tensor de la fascia lata', 'Tibiale anteriore': 'Tibial anterior', 'Quadrato dei lombi': 'Cuadrado lumbar',
      'Sistema cardiovascolare': 'Sistema cardiovascular',
      'Polpacci, Sistema cardiovascolare': 'Pantorrillas, Sistema cardiovascular',
      'Core': 'Core', 'Spalle': 'Hombros', 'Dorso': 'Espalda', 'Gambe': 'Piernas', 'Braccia': 'Brazos',
    },
    'pt': {
      'Gran dorsale': 'Grande dorsal', 'Romboidi': 'Romboides',
      'Grande pettorale': 'Peitoral maior', 'Gran pettorale': 'Peitoral maior',
      'Pettorale minore': 'Peitoral menor', 'Bicipiti': 'B\u00edceps', 'Tricipiti': 'Tr\u00edceps',
      'Deltoidi anteriori': 'Deltoides anteriores', 'Deltoide anteriore': 'Delt\u00f3ide anterior',
      'Deltoide laterale': 'Delt\u00f3ide lateral', 'Deltoide posteriore': 'Delt\u00f3ide posterior',
      'Brachioradiale': 'Braquiorradial',
      'Deltoide (fascio anteriore e laterale)': 'Delt\u00f3ide (feixe anterior e lateral)',
      'Deltoide (tutte le fasce)': 'Delt\u00f3ide (todas as cabe\u00e7as)', 'Deltoide': 'Delt\u00f3ide',
      'Trapezio superiore': 'Trap\u00e9zio superior', 'Trapezio medio': 'Trap\u00e9zio m\u00e9dio',
      'Trapezio': 'Trap\u00e9zio', 'Gran dentato': 'Serr\u00e1til anterior',
      'Quadricipiti': 'Quadr\u00edceps', 'Femorali': 'Isquiotibiais', 'Ischiocrurali': 'Isquiotibiais',
      'Gluteo grande': 'Gl\u00fateo m\u00e1ximo', 'Gluteo medio': 'Gl\u00fateo m\u00e9dio',
      'Gluteo minore': 'Gl\u00fateo m\u00ednimo', 'Glutei': 'Gl\u00fateos',
      'Polpacci': 'Panturrilhas', 'Gastrocnemio': 'Gastrocn\u00eamio', 'Soleo': 'S\u00f3leo',
      "Adduttori dell'anca": 'Adutores do quadril', 'Adduttori': 'Adutores', 'Abduttori': 'Abdutores',
      'Flessori anca': 'Flexores do quadril', 'Flessori avambraccio': 'Flexores do antebra\u00e7o',
      'Avambracci': 'Antebra\u00e7os', 'Lombari': 'Lombar', 'Erettori spinali': 'Eretores da espinha',
      'Rettosaddominale (fascio inferiore)': 'Reto abdominal (inferior)',
      'Rettosaddominale': 'Reto abdominal', 'Obliqui': 'Obl\u00edquos',
      'Trasverso addome': 'Transverso abdominal', 'Sovraspinato': 'Supraespinhoso',
      'Grande rotondo': 'Redondo maior', 'Piccolo rotondo': 'Redondo menor', 'Piriforme': 'Piriforme',
      'Gracile': 'Gr\u00e1cil', 'Pettineo': 'Pect\u00edneo',
      'Bicipiti (picco)': 'B\u00edceps (pico)', 'Bicipiti, Brachioradiale': 'B\u00edceps, Braquiorradial',
      'Tricipiti (capo laterale)': 'Tr\u00edceps (cabe\u00e7a lateral)',
      'Tricipiti (capo lungo)': 'Tr\u00edceps (cabe\u00e7a longa)',
      'Capo laterale e mediale': 'Cabe\u00e7a lateral e medial',
      'Petto superiore (clavicolare)': 'Peito superior (clavicular)',
      'Petto (grande pettorale)': 'Peito (peitoral maior)',
      'Glutei (grande gluteo)': 'Gl\u00fateos (gl\u00fateo m\u00e1ximo)',
      'Muscolatura principale coinvolta': 'M\u00fasculos principais',
      'Muscolatura di supporto': 'M\u00fasculos de suporte',
      'Mobilità articolare generale': 'Mobilidade articular geral',
      'Sistema cardiovascolare': 'Sistema cardiovascular',
      'Polpacci, Sistema cardiovascolare': 'Panturrilhas, Sistema cardiovascular',
      'Core': 'Core', 'Spalle': 'Ombros', 'Dorso': 'Costas', 'Gambe': 'Pernas', 'Braccia': 'Bra\u00e7os',
    },
    'fr': {
      'Gran dorsale': 'Grand dorsal', 'Romboidi': 'Rho\u00efdo\u00efdes',
      'Grande pettorale': 'Grand pectoral', 'Gran pettorale': 'Grand pectoral',
      'Pettorale minore': 'Petit pectoral', 'Bicipiti': 'Biceps', 'Tricipiti': 'Triceps',
      'Deltoidi anteriori': 'Delto\u00efdes ant\u00e9rieurs', 'Deltoide anteriore': 'Delto\u00efde ant\u00e9rieur',
      'Deltoide laterale': 'Delto\u00efde lat\u00e9ral', 'Deltoide posteriore': 'Delto\u00efde post\u00e9rieur',
      'Brachioradiale': 'Brachio-radial',
      'Deltoide (fascio anteriore e laterale)': 'Delto\u00efde (faisceau ant\u00e9rieur et lat\u00e9ral)',
      'Deltoide (tutte le fasce)': 'Delto\u00efde (toutes les t\u00eates)', 'Deltoide': 'Delto\u00efde',
      'Trapezio superiore': 'Trap\u00e8ze sup\u00e9rieur', 'Trapezio medio': 'Trap\u00e8ze moyen',
      'Trapezio': 'Trap\u00e8ze', 'Gran dentato': 'Serratus ant\u00e9rieur',
      'Quadricipiti': 'Quadriceps', 'Femorali': 'Ischio-jambiers', 'Ischiocrurali': 'Ischio-jambiers',
      'Gluteo grande': 'Grand fessier', 'Gluteo medio': 'Moyen fessier',
      'Gluteo minore': 'Petit fessier', 'Glutei': 'Fessiers',
      'Polpacci': 'Mollets', 'Gastrocnemio': 'Gastrocn\u00e9mien', 'Soleo': 'Sol\u00e9aire',
      "Adduttori dell'anca": 'Adducteurs de la hanche', 'Adduttori': 'Adducteurs', 'Abduttori': 'Abducteurs',
      'Flessori anca': 'Fl\u00e9chisseurs de la hanche',
      "Flessori avambraccio": "Fl\u00e9chisseurs de l'avant-bras",
      'Avambracci': 'Avant-bras', 'Lombari': 'Lombaires', 'Erettori spinali': '\u00c9recteurs du rachis',
      'Rettosaddominale (fascio inferiore)': 'Droit abdominal (inf\u00e9rieur)',
      'Rettosaddominale': 'Droit abdominal', 'Obliqui': 'Obliques',
      'Trasverso addome': 'Transverse abdominal', 'Sovraspinato': 'Sus-\u00e9pineux',
      'Grande rotondo': 'Grand rond', 'Piccolo rotondo': 'Petit rond', 'Piriforme': 'Pyramidal',
      'Gracile': 'Gracile', 'Pettineo': 'Pectin\u00e9',
      'Bicipiti (picco)': 'Biceps (pic)', 'Bicipiti, Brachioradiale': 'Biceps, Brachio-radial',
      'Tricipiti (capo laterale)': 'Triceps (chef lat\u00e9ral)',
      'Tricipiti (capo lungo)': 'Triceps (chef long)',
      'Capo laterale e mediale': 'Chef lat\u00e9ral et m\u00e9dial',
      'Petto superiore (clavicolare)': 'Pectoral sup\u00e9rieur (claviculaire)',
      'Petto (grande pettorale)': 'Pectoraux (grand pectoral)',
      'Glutei (grande gluteo)': 'Fessiers (grand fessier)',
      'Muscolatura principale coinvolta': 'Muscles principaux',
      'Muscolatura di supporto': 'Muscles de soutien',
      'Mobilità articolare generale': 'Mobilit\u00e9 articulaire g\u00e9n\u00e9rale',
      'Sistema cardiovascolare': 'Syst\u00e8me cardiovasculaire',
      'Polpacci, Sistema cardiovascolare': 'Mollets, Syst\u00e8me cardiovasculaire',
      'Core': 'Gainage', 'Spalle': '\u00c9paules', 'Dorso': 'Dos', 'Gambe': 'Jambes', 'Braccia': 'Bras',
    },
    'de': {
      'Gran dorsale': 'Breiter R\u00fcckenmuskel', 'Romboidi': 'Rhomboiden',
      'Grande pettorale': 'Gro\u00dfer Brustmuskel', 'Gran pettorale': 'Gro\u00dfer Brustmuskel',
      'Pettorale minore': 'Kleiner Brustmuskel', 'Bicipiti': 'Bizeps', 'Tricipiti': 'Trizeps',
      'Deltoidi anteriori': 'Vordere Deltoiden', 'Deltoide anteriore': 'Vorderer Deltamuskel',
      'Deltoide laterale': 'Seitlicher Deltamuskel', 'Deltoide posteriore': 'Hinterer Deltamuskel',
      'Brachioradiale': 'Brachioradialis',
      'Deltoide (fascio anteriore e laterale)': 'Deltamuskel (vorderer & seitlicher Kopf)',
      'Deltoide (tutte le fasce)': 'Deltamuskel (alle K\u00f6pfe)', 'Deltoide': 'Deltamuskel',
      'Trapezio superiore': 'Oberer Trapezmuskel', 'Trapezio medio': 'Mittlerer Trapezmuskel',
      'Trapezio': 'Trapezmuskel', 'Gran dentato': 'S\u00e4gemuskel',
      'Quadricipiti': 'Quadrizeps', 'Femorali': 'Ischiokrurale', 'Ischiocrurali': 'Ischiokrurale',
      'Gluteo grande': 'Gro\u00dfer Ges\u00e4\u00dfmuskel', 'Gluteo medio': 'Mittlerer Ges\u00e4\u00dfmuskel',
      'Gluteo minore': 'Kleiner Ges\u00e4\u00dfmuskel', 'Glutei': 'Ges\u00e4\u00dfmuskeln',
      'Polpacci': 'Waden', 'Gastrocnemio': 'Zwillingswadenmuskel', 'Soleo': 'Schollenmuskel',
      "Adduttori dell'anca": 'H\u00fcftadduktoren', 'Adduttori': 'Adduktoren', 'Abduttori': 'Abduktoren',
      'Flessori anca': 'H\u00fcftbeuger', 'Flessori avambraccio': 'Unterarmbeuger', 'Avambracci': 'Unterarme',
      'Lombari': 'Lendenmuskel', 'Erettori spinali': 'R\u00fcckenstrecker',
      'Rettosaddominale (fascio inferiore)': 'Gerader Bauchmuskel (unterer Bereich)',
      'Rettosaddominale': 'Gerader Bauchmuskel', 'Obliqui': 'Schr\u00e4gbauchmuskel',
      'Trasverso addome': 'Quer verlaufender Bauchmuskel', 'Sovraspinato': 'Supraspinatus',
      'Grande rotondo': 'Gro\u00dfer Rundmuskel', 'Piccolo rotondo': 'Kleiner Rundmuskel',
      'Piriforme': 'Birnenf\u00f6rmiger Muskel', 'Gracile': 'Schlankmuskel', 'Pettineo': 'Kammmuskel',
      'Bicipiti (picco)': 'Bizeps (Spitze)', 'Bicipiti, Brachioradiale': 'Bizeps, Brachioradialis',
      'Tricipiti (capo laterale)': 'Trizeps (lateraler Kopf)',
      'Tricipiti (capo lungo)': 'Trizeps (langer Kopf)',
      'Capo laterale e mediale': 'Lateraler und medialer Kopf',
      'Petto superiore (clavicolare)': 'Obere Brust (Schl\u00fcsselbein)',
      'Petto (grande pettorale)': 'Brust (Gro\u00dfer Brustmuskel)',
      'Glutei (grande gluteo)': 'Ges\u00e4\u00df (Gro\u00dfer Ges\u00e4\u00dfmuskel)',
      'Muscolatura principale coinvolta': 'Hauptmuskeln', 'Muscolatura di supporto': 'St\u00fctzmuskulatur',
      'Mobilità articolare generale': 'Allgemeine Gelenkbeweglichkeit',
      'Sistema cardiovascolare': 'Herz-Kreislauf-System',
      'Polpacci, Sistema cardiovascolare': 'Waden, Herz-Kreislauf-System',
      'Core': 'Rumpfmuskulatur', 'Spalle': 'Schultern', 'Dorso': 'R\u00fccken', 'Gambe': 'Beine', 'Braccia': 'Arme',
    },
    'el': {
      'Gran dorsale': '\u03a0\u03bb\u03b1\u03c4\u03cd\u03c2 \u03c1\u03b1\u03c7\u03b9\u03b1\u03af\u03bf\u03c2',
      'Romboidi': '\u03a1\u03bf\u03bc\u03b2\u03bf\u03b5\u03b9\u03b4\u03b5\u03af\u03c2',
      'Grande pettorale': '\u039c\u03b5\u03af\u03b6\u03c9\u03bd \u03b8\u03c9\u03c1\u03b1\u03ba\u03b9\u03ba\u03cc\u03c2',
      'Gran pettorale': '\u039c\u03b5\u03af\u03b6\u03c9\u03bd \u03b8\u03c9\u03c1\u03b1\u03ba\u03b9\u03ba\u03cc\u03c2',
      'Pettorale minore': '\u0395\u03bb\u03ac\u03c3\u03c3\u03c9\u03bd \u03b8\u03c9\u03c1\u03b1\u03ba\u03b9\u03ba\u03cc\u03c2',
      'Bicipiti': '\u0394\u03b9\u03ba\u03ad\u03c6\u03b1\u03bb\u03bf\u03c2 \u03b2\u03c1\u03b1\u03c7\u03b9\u03cc\u03bd\u03b9\u03bf\u03c2',
      'Tricipiti': '\u03a4\u03c1\u03b9\u03ba\u03ad\u03c6\u03b1\u03bb\u03bf\u03c2 \u03b2\u03c1\u03b1\u03c7\u03b9\u03cc\u03bd\u03b9\u03bf\u03c2',
      'Deltoide anteriore': '\u03a0\u03c1\u03cc\u03c3\u03b8\u03b9\u03bf \u03c4\u03bc\u03ae\u03bc\u03b1 \u03b4\u03b5\u03bb\u03c4\u03bf\u03b5\u03b9\u03b4\u03bf\u03cd\u03c2',
      'Deltoide laterale': '\u03a0\u03bb\u03ac\u03b3\u03b9\u03bf \u03c4\u03bc\u03ae\u03bc\u03b1 \u03b4\u03b5\u03bb\u03c4\u03bf\u03b5\u03b9\u03b4\u03bf\u03cd\u03c2',
      'Deltoide posteriore': '\u039f\u03c0\u03af\u03c3\u03b8\u03b9\u03bf \u03c4\u03bc\u03ae\u03bc\u03b1 \u03b4\u03b5\u03bb\u03c4\u03bf\u03b5\u03b9\u03b4\u03bf\u03cd\u03c2',
      'Deltoide': '\u0394\u03b5\u03bb\u03c4\u03bf\u03b5\u03b9\u03b4\u03ae\u03c2',
      'Brachioradiale': '\u0392\u03c1\u03b1\u03c7\u03b9\u03bf\u03ba\u03b5\u03c1\u03ba\u03b9\u03b4\u03b9\u03ba\u03cc\u03c2',
      'Trapezio superiore': '\u0386\u03bd\u03c9 \u03c4\u03c1\u03b1\u03c0\u03b5\u03b6\u03bf\u03b5\u03b9\u03b4\u03ae\u03c2',
      'Trapezio medio': '\u039c\u03ad\u03c3\u03bf \u03c4\u03c1\u03b1\u03c0\u03b5\u03b6\u03bf\u03b5\u03b9\u03b4\u03ae\u03c2',
      'Trapezio': '\u03a4\u03c1\u03b1\u03c0\u03b5\u03b6\u03bf\u03b5\u03b9\u03b4\u03ae\u03c2',
      'Quadricipiti': '\u03a4\u03b5\u03c4\u03c1\u03b1\u03ba\u03ad\u03c6\u03b1\u03bb\u03bf\u03c2 \u03bc\u03b7\u03c1\u03b9\u03b1\u03af\u03bf\u03c2',
      'Femorali': '\u039f\u03c0\u03af\u03c3\u03b8\u03b9\u03bf\u03b9 \u03bc\u03b7\u03c1\u03b9\u03b1\u03af\u03bf\u03b9',
      'Ischiocrurali': '\u0399\u03c3\u03c7\u03b9\u03bf\u03ba\u03bd\u03b7\u03bc\u03b9\u03b1\u03af\u03bf\u03b9',
      'Gluteo grande': '\u039c\u03b5\u03af\u03b6\u03c9\u03bd \u03b3\u03bb\u03bf\u03c5\u03c4\u03b9\u03b1\u03af\u03bf\u03c2',
      'Gluteo medio': '\u039c\u03ad\u03c3\u03bf\u03c2 \u03b3\u03bb\u03bf\u03c5\u03c4\u03b9\u03b1\u03af\u03bf\u03c2',
      'Gluteo minore': '\u0395\u03bb\u03ac\u03c3\u03c3\u03c9\u03bd \u03b3\u03bb\u03bf\u03c5\u03c4\u03b9\u03b1\u03af\u03bf\u03c2',
      'Glutei': '\u0393\u03bb\u03bf\u03c5\u03c4\u03b9\u03b1\u03af\u03bf\u03b9',
      'Polpacci': '\u0393\u03b1\u03c3\u03c4\u03c1\u03bf\u03ba\u03bd\u03ae\u03bc\u03b9\u03bf\u03c2',
      'Gastrocnemio': '\u0393\u03b1\u03c3\u03c4\u03c1\u03bf\u03ba\u03bd\u03ae\u03bc\u03b9\u03bf\u03c2',
      'Adduttori': '\u03a0\u03c1\u03bf\u03c3\u03b1\u03b3\u03c9\u03b3\u03bf\u03af',
      'Abduttori': '\u0391\u03c0\u03b1\u03b3\u03c9\u03b3\u03bf\u03af',
      'Avambracci': '\u0391\u03bd\u03c4\u03b9\u03b2\u03c1\u03ac\u03c7\u03b9\u03b1',
      'Lombari': '\u039f\u03c3\u03c6\u03c5\u03ca\u03ba\u03bf\u03af',
      'Rettosaddominale': '\u039f\u03c1\u03b8\u03cc\u03c2 \u03ba\u03bf\u03b9\u03bb\u03b9\u03b1\u03ba\u03cc\u03c2',
      'Obliqui': '\u039b\u03bf\u03be\u03bf\u03af \u03ba\u03bf\u03b9\u03bb\u03b9\u03b1\u03ba\u03bf\u03af',
      'Muscolatura principale coinvolta': '\u039a\u03cd\u03c1\u03b9\u03bf\u03b9 \u03bc\u03cd\u03b5\u03c2',
      'Muscolatura di supporto': '\u0392\u03bf\u03b7\u03b8\u03b7\u03c4\u03b9\u03ba\u03bf\u03af \u03bc\u03cd\u03b5\u03c2',
      'Sistema cardiovascolare': '\u039a\u03b1\u03c1\u03b4\u03b9\u03b1\u03b3\u03b3\u03b5\u03b9\u03b1\u03ba\u03cc \u03c3\u03cd\u03c3\u03c4\u03b7\u03bc\u03b1',
      'Core': 'Core (\u03ba\u03b5\u03bd\u03c4\u03c1\u03b9\u03ba\u03bf\u03af \u03bc\u03cd\u03b5\u03c2)',
      'Spalle': '\u038f\u03bc\u03bf\u03b9', 'Dorso': '\u03a0\u03bb\u03ac\u03c4\u03b7',
      'Gambe': '\u03a0\u03cc\u03b4\u03b9\u03b1', 'Braccia': '\u039c\u03c0\u03c1\u03ac\u03c4\u03c3\u03b1',
      'Deltoidi anteriori': 'Μπροστινοί δελτοειδή',
      'Deltoide (fascio anteriore e laterale)': 'Δελτοειδής (εμπρός και πλάγιος)',
      'Deltoide (tutte le fasce)': 'Δελτοειδής (όλα τα κεφάλια)',
      'Gran dentato': 'Serratus Anterior',
      'Soleo': 'Σολεύς',
      'Adduttori dell\'anca': 'Προσαγωγοί ισχίου',
      'Flessori anca': 'Καμπτήρες ισχίου',
      'Flessori avambraccio': 'Καμπτήρες αντιβραχίου',
      'Erettori spinali': 'Σπονδυλικοί Στέκτες',
      'Rettosaddominale (fascio inferiore)': 'Κάτω Ορθός Κοιλιάς',
      'Trasverso addome': 'Εγκάρσια κοιλιά',
      'Sovraspinato': 'Υπερακάνθιος',
      'Grande rotondo': 'Teres Major',
      'Piccolo rotondo': 'Teres Minor',
      'Piriforme': 'Πιριφόρμης',
      'Gracile': 'Gracilis',
      'Pettineo': 'Πηκτίνος',
      'Bicipiti (picco)': 'Δικέφαλος (αιχμή)',
      'Bicipiti, Brachioradiale': 'Δικέφαλος, Brachioradialis',
      'Tricipiti (capo laterale)': 'Τρικέφαλος μυς (πλευρική κεφαλή)',
      'Tricipiti (capo lungo)': 'Τρικέφαλος μυς (μακρύ κεφάλι)',
      'Capo laterale e mediale': 'Πλευρικές και μεσαίες κεφαλές',
      'Petto superiore (clavicolare)': 'Άνω στήθος (κλείδιο κεφάλι)',
      'Petto (grande pettorale)': 'Στήθος (μείζων θωρακικός)',
      'Glutei (grande gluteo)': 'Γλουτιαίοι (γλουτιαίος μέγιστος)',
      'Mobilità articolare generale': 'Γενική κινητικότητα των αρθρώσεων',
      'Polpacci, Sistema cardiovascolare': 'Μόσχοι, Καρδιαγγειακό σύστημα',
    },
    'ar': {
      'Gran dorsale': '\u0627\u0644\u0639\u0636\u0644\u0629 \u0627\u0644\u0639\u0631\u064a\u0636\u0629 \u0644\u0644\u0638\u0647\u0631',
      'Grande pettorale': '\u0627\u0644\u0639\u0636\u0644\u0629 \u0627\u0644\u0635\u062f\u0631\u064a\u0629 \u0627\u0644\u0643\u0628\u0631\u0649',
      'Gran pettorale': '\u0627\u0644\u0639\u0636\u0644\u0629 \u0627\u0644\u0635\u062f\u0631\u064a\u0629 \u0627\u0644\u0643\u0628\u0631\u0649',
      'Pettorale minore': '\u0627\u0644\u0639\u0636\u0644\u0629 \u0627\u0644\u0635\u062f\u0631\u064a\u0629 \u0627\u0644\u0635\u063a\u0631\u0649',
      'Bicipiti': '\u0627\u0644\u0639\u0636\u0644\u0629 \u0630\u0627\u062a \u0627\u0644\u0631\u0623\u0633\u064a\u0646',
      'Tricipiti': '\u0627\u0644\u0639\u0636\u0644\u0629 \u062b\u0644\u0627\u062b\u064a\u0629 \u0627\u0644\u0631\u0624\u0648\u0633',
      'Deltoide': '\u0627\u0644\u0639\u0636\u0644\u0629 \u0627\u0644\u062f\u0627\u0644\u064a\u0629',
      'Trapezio': '\u0627\u0644\u0639\u0636\u0644\u0629 \u0634\u0628\u064a\u0647\u0629 \u0628\u0627\u0644\u0645\u0646\u062d\u0631\u0641',
      'Quadricipiti': '\u0627\u0644\u0639\u0636\u0644\u0629 \u0627\u0644\u0631\u0628\u0627\u0639\u064a\u0629 \u0627\u0644\u0631\u0624\u0648\u0633',
      'Femorali': '\u0623\u0648\u062a\u0627\u0631 \u0627\u0644\u0631\u0643\u0628\u0629',
      'Ischiocrurali': '\u0623\u0648\u062a\u0627\u0631 \u0627\u0644\u0631\u0643\u0628\u0629',
      'Gluteo grande': '\u0627\u0644\u0639\u0636\u0644\u0629 \u0627\u0644\u0623\u0644\u0648\u064a\u0629 \u0627\u0644\u0643\u0628\u0631\u0649',
      'Glutei': '\u0639\u0636\u0644\u0627\u062a \u0627\u0644\u0623\u0631\u062f\u0627\u0641',
      'Polpacci': '\u0639\u0636\u0644\u0627\u062a \u0627\u0644\u0633\u0627\u0642',
      'Adduttori': '\u0627\u0644\u0639\u0636\u0644\u0627\u062a \u0627\u0644\u0645\u0642\u0631\u0628\u0629',
      'Abduttori': '\u0627\u0644\u0639\u0636\u0644\u0627\u062a \u0627\u0644\u0645\u0628\u0639\u062f\u0629',
      'Avambracci': '\u0627\u0644\u0633\u0648\u0627\u0639\u062f',
      'Lombari': '\u0623\u0633\u0641\u0644 \u0627\u0644\u0638\u0647\u0631',
      'Rettosaddominale': '\u0627\u0644\u0639\u0636\u0644\u0629 \u0627\u0644\u0645\u0633\u062a\u0642\u064a\u0645\u0629 \u0627\u0644\u0628\u0637\u0646\u064a\u0629',
      'Obliqui': '\u0639\u0636\u0644\u0627\u062a \u0627\u0644\u0628\u0637\u0646 \u0627\u0644\u0645\u0627\u0626\u0644\u0629',
      'Muscolatura principale coinvolta': '\u0627\u0644\u0639\u0636\u0644\u0627\u062a \u0627\u0644\u0631\u0626\u064a\u0633\u064a\u0629',
      'Muscolatura di supporto': '\u0639\u0636\u0644\u0627\u062a \u0627\u0644\u062f\u0639\u0645',
      'Sistema cardiovascolare': '\u0627\u0644\u062c\u0647\u0627\u0632 \u0627\u0644\u0642\u0644\u0628\u064a \u0627\u0644\u0648\u0639\u0627\u0626\u064a',
      'Core': '\u0639\u0636\u0644\u0627\u062a \u0627\u0644\u062c\u0630\u0639',
      'Spalle': '\u0627\u0644\u0623\u0643\u062a\u0627\u0641', 'Dorso': '\u0627\u0644\u0638\u0647\u0631',
      'Gambe': '\u0627\u0644\u0633\u0627\u0642\u0627\u0646', 'Braccia': '\u0627\u0644\u0630\u0631\u0627\u0639\u0627\u0646',
      'Romboidi': 'المعينية',
      'Deltoidi anteriori': 'الدالية الأمامية',
      'Deltoide anteriore': 'الدالية الأمامية',
      'Deltoide laterale': 'الدالية الجانبية',
      'Deltoide posteriore': 'الدالية الخلفية',
      'Brachioradiale': 'العضدية',
      'Deltoide (fascio anteriore e laterale)': 'الدالية (الأمامية والجانبية)',
      'Deltoide (tutte le fasce)': 'الدالية (جميع الرؤوس)',
      'Trapezio superiore': 'شبه منحرف العلوي',
      'Trapezio medio': 'منتصف شبه منحرف',
      'Gran dentato': 'سيراتوس الأمامي',
      'Gluteo medio': 'الألوية المتوسطة',
      'Gluteo minore': 'الألوية الصغيرة',
      'Gastrocnemio': 'المعدة',
      'Soleo': 'سوليوس',
      'Adduttori dell\'anca': 'مقربات الورك',
      'Flessori anca': 'عضلات الورك',
      'Flessori avambraccio': 'عضلات الساعد',
      'Erettori spinali': 'منتصبو العمود الفقري',
      'Rettosaddominale (fascio inferiore)': 'البطن المستقيمة السفلية',
      'Trasverso addome': 'البطن المستعرضة',
      'Sovraspinato': 'فوق الشوكة',
      'Grande rotondo': 'تيري ميجور',
      'Piccolo rotondo': 'تيريس مينور',
      'Piriforme': 'الكمثري',
      'Gracile': 'جراسيليس',
      'Pettineo': 'العكتيني',
      'Bicipiti (picco)': 'العضلة ذات الرأسين (الذروة)',
      'Bicipiti, Brachioradiale': 'العضلة ذات الرأسين، العضدية',
      'Tricipiti (capo laterale)': 'ثلاثية الرؤوس (الرأس الجانبي)',
      'Tricipiti (capo lungo)': 'ثلاثية الرؤوس (الرأس الطويل)',
      'Capo laterale e mediale': 'الرؤوس الجانبية والوسطى',
      'Petto superiore (clavicolare)': 'الجزء العلوي من الصدر (رأس الترقوة)',
      'Petto (grande pettorale)': 'الصدر (الصدرية الكبرى)',
      'Glutei (grande gluteo)': 'الألوية (العضلة الألوية الكبرى)',
      'Mobilità articolare generale': 'الحركة المشتركة العامة',
      'Polpacci, Sistema cardiovascolare': 'العجول، نظام القلب والأوعية الدموية',
    },
    'pl': {
      'Gran dorsale': 'Mi\u0119sie\u0144 najszerszy grzbietu', 'Romboidi': 'Mi\u0119\u015bnie r\u00f3wnoleglob\u00f3czne',
      'Grande pettorale': 'Mi\u0119sie\u0144 piersiowy wi\u0119kszy', 'Gran pettorale': 'Mi\u0119sie\u0144 piersiowy wi\u0119kszy',
      'Pettorale minore': 'Mi\u0119sie\u0144 piersiowy mniejszy',
      'Bicipiti': 'Biceps (dwug\u0142owy)', 'Tricipiti': 'Triceps (tr\u00f3jg\u0142owy)',
      'Deltoide anteriore': 'Przednia g\u0142owa naramiennego',
      'Deltoide laterale': 'Boczna g\u0142owa naramiennego', 'Deltoide posteriore': 'Tylna g\u0142owa naramiennego',
      'Deltoide': 'Mi\u0119sie\u0144 naramienny',
      'Trapezio superiore': 'G\u00f3rna cz\u0119\u015b\u0107 czworobocznego',
      'Trapezio': 'Mi\u0119sie\u0144 czworoboczny',
      'Quadricipiti': 'Mi\u0119sie\u0144 czworog\u0142owy uda',
      'Femorali': 'Mi\u0119\u015bnie kulszowo-goleniowe', 'Ischiocrurali': 'Mi\u0119\u015bnie kulszowo-goleniowe',
      'Gluteo grande': 'Mi\u0119sie\u0144 po\u015bladkowy wielki',
      'Glutei': 'Po\u015bladki', 'Polpacci': '\u0141ydki',
      'Gastrocnemio': 'Mi\u0119sie\u0144 brzuchaty \u0142ydki',
      'Adduttori': 'Przywodziciele', 'Abduttori': 'Odwodziciele',
      'Avambracci': 'Przedramiona', 'Lombari': 'Mi\u0119\u015bnie l\u0119d\u017awiowe',
      'Erettori spinali': 'Prostowniki kr\u0119gos\u0142upa',
      'Rettosaddominale': 'Mi\u0119sie\u0144 prosty brzucha',
      'Obliqui': 'Mi\u0119\u015bnie sko\u015bne brzucha',
      'Muscolatura principale coinvolta': 'G\u0142\u00f3wne mi\u0119\u015bnie',
      'Muscolatura di supporto': 'Mi\u0119\u015bnie pomocnicze',
      'Sistema cardiovascolare': 'Uk\u0142ad sercowo-naczyniowy',
      'Core': 'Mi\u0119\u015bnie g\u0142\u0119bokie (Core)',
      'Spalle': 'Barki', 'Dorso': 'Plecy', 'Gambe': 'Nogi', 'Braccia': 'Ramiona',
      'Deltoidi anteriori': 'Przednie mięśnie naramienne',
      'Brachioradiale': 'Brachioradialis',
      'Deltoide (fascio anteriore e laterale)': 'Mięsień naramienny (przód i bok)',
      'Deltoide (tutte le fasce)': 'Mięsień naramienny (wszystkie głowy)',
      'Trapezio medio': 'Środkowy trapez',
      'Gran dentato': 'Ząbkowaty Przedni',
      'Gluteo medio': 'Pośladek średni',
      'Gluteo minore': 'Mięsień pośladkowy mały',
      'Soleo': 'Soleusa',
      'Adduttori dell\'anca': 'Przywodziciele bioder',
      'Flessori anca': 'Zginacze bioder',
      'Flessori avambraccio': 'Zginacze przedramion',
      'Rettosaddominale (fascio inferiore)': 'Dolny mięsień prosty brzucha',
      'Trasverso addome': 'Poprzeczne mięśnie brzucha',
      'Sovraspinato': 'Nadgrzebieniowy',
      'Grande rotondo': 'Teresy Major',
      'Piccolo rotondo': 'Teres Minor',
      'Piriforme': 'Piriformis',
      'Gracile': 'Gracilis',
      'Pettineo': 'Pektyn',
      'Bicipiti (picco)': 'Biceps (szczyt)',
      'Bicipiti, Brachioradiale': 'Biceps, mięsień ramienno-promieniowy',
      'Tricipiti (capo laterale)': 'Triceps (głowa boczna)',
      'Tricipiti (capo lungo)': 'Triceps (głowa długa)',
      'Capo laterale e mediale': 'Głowy boczne i przyśrodkowe',
      'Petto superiore (clavicolare)': 'Górna część klatki piersiowej (głowa obojczykowa)',
      'Petto (grande pettorale)': 'Klatka piersiowa (piersiowy większy)',
      'Glutei (grande gluteo)': 'Pośladki (gluteus maximus)',
      'Mobilità articolare generale': 'Ogólna mobilność stawów',
      'Polpacci, Sistema cardiovascolare': 'Łydki, Układ sercowo-naczyniowy',
    },
    'ro': {
      'Gran dorsale': 'Marele dorsal', 'Romboidi': 'Romboizi',
      'Grande pettorale': 'Marele pectoral', 'Gran pettorale': 'Marele pectoral',
      'Pettorale minore': 'Micul pectoral', 'Bicipiti': 'Biceps', 'Tricipiti': 'Triceps',
      'Deltoide': 'Deltoid', 'Trapezio': 'Trapez', 'Quadricipiti': 'Cvadriceps',
      'Femorali': 'Ischiogambieri', 'Ischiocrurali': 'Ischiogambieri',
      'Gluteo grande': 'Marele fesier', 'Glutei': 'Fesieri',
      'Polpacci': 'Gambe (mole\u0163e)', 'Gastrocnemio': 'Gastrocnemian',
      'Adduttori': 'Adductori', 'Abduttori': 'Abductori',
      'Avambracci': 'Antebra\u0163e', 'Lombari': 'Lombar',
      'Erettori spinali': 'Erectorii coloanei', 'Rettosaddominale': 'Dreptul abdominal',
      'Obliqui': 'Oblici',
      'Muscolatura principale coinvolta': 'Mu\u015fchii principali',
      'Muscolatura di supporto': 'Mu\u015fchi de sus\u0163inere',
      'Sistema cardiovascolare': 'Sistem cardiovascular',
      'Core': 'Core', 'Spalle': 'Umeri', 'Dorso': 'Spate', 'Gambe': 'Picioare', 'Braccia': 'Bra\u0163e',
      'Deltoidi anteriori': 'Deltoizi frontali',
      'Deltoide anteriore': 'Deltoid frontal',
      'Deltoide laterale': 'Deltoid lateral',
      'Deltoide posteriore': 'Deltoidul din spate',
      'Brachioradiale': 'Brahioradial',
      'Deltoide (fascio anteriore e laterale)': 'Deltoid (în față și lateral)',
      'Deltoide (tutte le fasce)': 'Deltoid (toate capetele)',
      'Trapezio superiore': 'Trapezul superior',
      'Trapezio medio': 'Trapezul mijlociu',
      'Gran dentato': 'Serratus anterior',
      'Gluteo medio': 'Gluteus Medius',
      'Gluteo minore': 'Gluteus Minimus',
      'Soleo': 'Soleus',
      'Adduttori dell\'anca': 'Adductori de șold',
      'Flessori anca': 'Flexori ai șoldului',
      'Flessori avambraccio': 'Flexori antebrațului',
      'Rettosaddominale (fascio inferiore)': 'Rectusul abdominal inferior',
      'Trasverso addome': 'Abdominul transversal',
      'Sovraspinato': 'Supraspinatus',
      'Grande rotondo': 'Teres Major',
      'Piccolo rotondo': 'Teres Minor',
      'Piriforme': 'Piriformis',
      'Gracile': 'Gracilis',
      'Pettineo': 'Pectineus',
      'Bicipiti (picco)': 'Biceps (vârf)',
      'Bicipiti, Brachioradiale': 'Biceps, brahioradial',
      'Tricipiti (capo laterale)': 'Triceps (cap lateral)',
      'Tricipiti (capo lungo)': 'Triceps (cap lung)',
      'Capo laterale e mediale': 'Capetele laterale și mediale',
      'Petto superiore (clavicolare)': 'Partea superioară a pieptului (capul clavicular)',
      'Petto (grande pettorale)': 'Piept (pectoral mare)',
      'Glutei (grande gluteo)': 'Fesieri (gluteus maximus)',
      'Mobilità articolare generale': 'Mobilitatea generală a articulațiilor',
      'Polpacci, Sistema cardiovascolare': 'Viței, Sistem cardiovascular',
    },
    'hu': {
      'Gran dorsale': 'Sz\u00e9les h\u00e1tizom', 'Romboidi': 'Rombuszizmok',
      'Grande pettorale': 'Nagy mellizom', 'Gran pettorale': 'Nagy mellizom',
      'Pettorale minore': 'Kis mellizom', 'Bicipiti': 'Bicepsz', 'Tricipiti': 'Tricepsz',
      'Deltoide': 'Deltaizom', 'Trapezio': 'Trap\u00e9zizom', 'Quadricipiti': 'N\u00e9gyf\u00e9j\u0171 combizom',
      'Femorali': 'Combhajl\u00edt\u00f3k', 'Ischiocrurali': 'Combhajl\u00edt\u00f3k',
      'Gluteo grande': 'Nagy farizom', 'Glutei': 'Farizom',
      'Polpacci': 'V\u00e1dli', 'Gastrocnemio': 'K\u00e9tf\u00e9j\u0171 l\u00e1bikraizom',
      'Adduttori': 'K\u00f6zel\u00edt\u0151 izmok', 'Abduttori': 'T\u00e1vol\u00edt\u00f3 izmok',
      'Avambracci': 'Alkarok', 'Lombari': '\u00c1gy\u00e9ki izmok',
      'Erettori spinali': 'Gerincegyenes\u00edt\u0151k', 'Rettosaddominale': 'Egyenes hasizom',
      'Obliqui': 'Ferde hasizmok',
      'Muscolatura principale coinvolta': 'F\u0151 izmok',
      'Muscolatura di supporto': 'Kiseg\u00edt\u0151 izmok',
      'Sistema cardiovascolare': 'Sz\u00edv- \u00e9s \u00e9rrendszer',
      'Core': 'T\u00f6rzs (core) izmok',
      'Spalle': 'V\u00e1llak', 'Dorso': 'H\u00e1t', 'Gambe': 'L\u00e1bak', 'Braccia': 'Karok',
      'Deltoidi anteriori': 'Elülső deltoidok',
      'Deltoide anteriore': 'Elülső Deltoid',
      'Deltoide laterale': 'Oldalsó deltoid',
      'Deltoide posteriore': 'Hátsó Deltoid',
      'Brachioradiale': 'Brachioradialis',
      'Deltoide (fascio anteriore e laterale)': 'Deltoid (elülső és oldalsó)',
      'Deltoide (tutte le fasce)': 'Deltoid (minden fej)',
      'Trapezio superiore': 'Felső Trapéz',
      'Trapezio medio': 'Trapéz közepén',
      'Gran dentato': 'Serratus Anterior',
      'Gluteo medio': 'Gluteus Medius',
      'Gluteo minore': 'Gluteus Minimus',
      'Soleo': 'Soleus',
      'Adduttori dell\'anca': 'Csípőcsatlakozók',
      'Flessori anca': 'Csípőhajlítók',
      'Flessori avambraccio': 'Forearm Flexors',
      'Rettosaddominale (fascio inferiore)': 'Alsó rectus has',
      'Trasverso addome': 'Keresztirányú has',
      'Sovraspinato': 'Supraspinatus',
      'Grande rotondo': 'Teres Major',
      'Piccolo rotondo': 'Teres Minor',
      'Piriforme': 'Piriformis',
      'Gracile': 'Gracilis',
      'Pettineo': 'Pectineus',
      'Bicipiti (picco)': 'Bicepsz (csúcs)',
      'Bicipiti, Brachioradiale': 'Bicepsz, Brachioradialis',
      'Tricipiti (capo laterale)': 'Tricepsz (oldalsó fej)',
      'Tricipiti (capo lungo)': 'Tricepsz (hosszú fej)',
      'Capo laterale e mediale': 'Oldalsó és mediális fejek',
      'Petto superiore (clavicolare)': 'Felső mellkas (clavicularis fej)',
      'Petto (grande pettorale)': 'Mellkas (pectoralis major)',
      'Glutei (grande gluteo)': 'Fánk (gluteus maximus)',
      'Mobilità articolare generale': 'Általános ízületi mobilitás',
      'Polpacci, Sistema cardiovascolare': 'Borjak, Szív- és érrendszer',
    },
  };
  final langMap = _langMuscles[AppL.lang] ?? _langMuscles['en']!;
  // Sort by length descending to match longer phrases first
  final sorted = langMap.entries.toList()
    ..sort((a, b) => b.key.length.compareTo(a.key.length));
  String result = italian;
  for (final e in sorted) {
    if (result.contains(e.key)) {
      result = result.replaceAll(e.key, e.value);
    }
  }
  return result;
}



/// Restituisce il nome del gruppo muscolare localizzato.
String bodyPartName(String key) {
  const Map<String, Map<String, String>> _bpLangs = {
    'en': {'nessuno':'None','petto':'Chest','dorso':'Back','gambe':'Legs','spalle':'Shoulders','braccia':'Arms','core':'Core','full_body':'Full Body','cardio':'Cardio','glutei':'Glutes','altro':'Other'},
    'es': {'nessuno':'Ninguno','petto':'Pecho','dorso':'Espalda','gambe':'Piernas','spalle':'Hombros','braccia':'Brazos','core':'Core','full_body':'Cuerpo completo','cardio':'Cardio','glutei':'Gl\u00fateos','altro':'Otro'},
    'pt': {'nessuno':'Nenhum','petto':'Peito','dorso':'Costas','gambe':'Pernas','spalle':'Ombros','braccia':'Bra\u00e7os','core':'Core','full_body':'Corpo inteiro','cardio':'Cardio','glutei':'Gl\u00fateos','altro':'Outro'},
    'fr': {'nessuno':'Aucun','petto':'Pectoraux','dorso':'Dos','gambe':'Jambes','spalle':'\u00c9paules','braccia':'Bras','core':'Gainage','full_body':'Corps entier','cardio':'Cardio','glutei':'Fessiers','altro':'Autre'},
    'de': {'nessuno':'Keiner','petto':'Brust','dorso':'R\u00fccken','gambe':'Beine','spalle':'Schultern','braccia':'Arme','core':'Rumpf','full_body':'Ganzer K\u00f6rper','cardio':'Cardio','glutei':'Ges\u00e4\u00df','altro':'Andere'},
    'el': {'nessuno':'\u039a\u03b1\u03bd\u03ad\u03bd\u03b1\u03c2','petto':'\u03a3\u03c4\u03ae\u03b8\u03bf\u03c2','dorso':'\u03a0\u03bb\u03ac\u03c4\u03b7','gambe':'\u03a0\u03cc\u03b4\u03b9\u03b1','spalle':'\u038f\u03bc\u03bf\u03b9','braccia':'\u039c\u03c0\u03c1\u03ac\u03c4\u03c3\u03b1','core':'Core','full_body':'\u039f\u03bb\u03cc\u03c3\u03c9\u03bc\u03bf','cardio':'\u039a\u03b1\u03c1\u03b4\u03b9\u03bf','glutei':'\u0393\u03bb\u03bf\u03c5\u03c4\u03b1\u03af\u03bf\u03b9','altro':'\u0386\u03bb\u03bb\u03bf'},
    'ar': {'nessuno':'\u0644\u0627 \u0634\u064a\u0621','petto':'\u0627\u0644\u0635\u062f\u0631','dorso':'\u0627\u0644\u0638\u0647\u0631','gambe':'\u0627\u0644\u0633\u0627\u0642\u0627\u0646','spalle':'\u0627\u0644\u0623\u0643\u062a\u0627\u0641','braccia':'\u0627\u0644\u0630\u0631\u0627\u0639\u0627\u0646','core':'\u0639\u0636\u0644\u0627\u062a \u0627\u0644\u062c\u0630\u0639','full_body':'\u0627\u0644\u062c\u0633\u0645 \u0643\u0627\u0645\u0644\u0627\u064b','cardio':'\u0643\u0627\u0631\u062f\u064a\u0648','glutei':'\u0627\u0644\u0623\u0631\u062f\u0627\u0641','altro':'\u0623\u062e\u0631\u0649'},
    'pl': {'nessuno':'\u017badne','petto':'Klatka piersiowa','dorso':'Plecy','gambe':'Nogi','spalle':'Barki','braccia':'Ramiona','core':'Core','full_body':'Ca\u0142e cia\u0142o','cardio':'Cardio','glutei':'Po\u015bladki','altro':'Inne'},
    'ro': {'nessuno':'Niciunul','petto':'Piept','dorso':'Spate','gambe':'Picioare','spalle':'Umeri','braccia':'Bra\u0163e','core':'Core','full_body':'Corp complet','cardio':'Cardio','glutei':'Fesieri','altro':'Altele'},
    'hu': {'nessuno':'Egyik sem','petto':'Mell','dorso':'H\u00e1t','gambe':'L\u00e1bak','spalle':'V\u00e1llak','braccia':'Karok','core':'T\u00f6rzs','full_body':'Eg\u00e9sz test','cardio':'Cardio','glutei':'Fart','altro':'Egy\u00e9b'},
  };
  final lang = AppL.lang;
  if (lang != 'it') {
    final map = _bpLangs[lang] ?? _bpLangs['en']!;
    return map[key] ?? key;
  }
  return kBodyPartNames[key] ?? key;
}

/// Restituisce il label dell'immagine muscolo localizzato.
String muscleImageLabel(Map<String, String> m) {
  if (AppL.lang == 'en') {
    const en = {
      'petto.png': 'Chest',
      'dorso.png': 'Back',
      'spalle.png': 'Shoulders',
      'braccia.png': 'Arms',
      'bicipiti.png': 'Biceps',
      'tricipiti.png': 'Triceps',
      'gambe.png': 'Legs',
      'quadricipiti.png': 'Quads',
      'femorali.png': 'Hamstrings',
      'glutei.png': 'Glutes',
      'push.png': 'Push',
      'pull.png': 'Pull',
    };
    return en[m['file']] ?? m['label'] ?? '';
  }
  return m['label'] ?? '';
}

ExerciseInfo? resolveExerciseInfo(String rawName) {
  final cleaned = rawName.trim();
  final direct = findAnyExercise(cleaned);
  if (direct != null) return direct;
  for (final part in cleaned.split('/')) {
    final normalizedPart = part.trim();
    final info = findAnyExercise(normalizedPart);
    if (info != null) return info;
  }
  final normalized = normalizeExerciseLookup(cleaned);
  for (final ex in [...kGifCatalog, ...kExerciseCatalog]) {
    final candidates = <String>{ex.name, ex.nameEn, ...ex.aliases, ex.gifSlug};
    for (final candidate in candidates) {
      if (normalizeExerciseLookup(candidate) == normalized) {
        return ex;
      }
    }
  }
  return null;
}

String localizeMixedLabel(String raw) {
  final cleaned = raw.trim();
  if (!cleaned.contains('/')) return cleaned;
  final parts = cleaned
      .split('/')
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return cleaned;
  if (AppL.lang == 'en') return parts.length > 1 ? parts.last : parts.first;
  return parts.first;
}

String localizedExerciseName(String rawName) {
  final info = resolveExerciseInfo(rawName);
  if (info != null) {
    return AppL.lang == 'en' ? info.nameEn : info.name;
  }
  return localizeMixedLabel(rawName);
}

const String kExerciseAnimationExtension = 'webp';

/// Animazioni identiche tenute una volta sola (-6,6 MB): lo slug duplicato punta al file rimasto.
/// Serve anche per gli slug italiani delle vecchie schede salvate (es. panca_piana).
const Map<String, String> _kGifAlias = {
  'affondi': 'dumbbell-lunge', 'alzate_di_spalle': 'barbell-shrug',
  'alzate_frontali': 'dumbbell-front-raise', 'alzate_laterali': 'dumbbell-lateral-raise',
  'arnold_press': 'arnold-press', 'back_extension': 'hyperextension',
  'barbell-glute-bridge-two-legs-on-bench': 'barbell-glute-bridge-on-bench',
  'bulgarian_split_squat': 'split-squat', 'calf_raise': 'calf-raise', 'calf_raises': 'calf-raise',
  'chest_press_macchina': 'chest-press-machine', 'concentration_curl': 'concentration-curl',
  'croci_ai_cavi': 'cable-crossover', 'croci_con_manubri': 'dumbbell-fly',
  'curl_con_bilanciere': 'barbell-curl', 'curl_con_manubri': 'dumbbell-curl',
  'curl_con_manubri_alternati': 'dumbbell-curl', 'curl_martello': 'hammer-curl', 'dip': 'parallel-bar-dips',
  'dip_alle_parallele': 'parallel-bar-dips', 'distensioni_con_manubri': 'dumbbell-press',
  'donkey_kick': 'donkey-kick-on-smith-machine', 'face_pull': 'face-pull',
  'french_press': 'barbell-reverse-grip-skullcrusher', 'goblet_squat': 'dumbbell-goblet-squat',
  'good_morning': 'good-morning', 'handstand-push-up': 'adho-mukha-vrksasana-yoga-handstand-pose',
  'hip_abductor': 'side-hip-abduction', 'hip_thrust': 'glute-bridge', 'isometric-pull-up': 'dead-hang',
  'kneeling-hip-flexor-stretch': 'anjaneyasana-low-lunge-pose', 'lat_machine': 'lat-pulldown',
  'leg_curl': 'leg-curl', 'leg_extension': 'leg-extension', 'leg_press': 'leg-press',
  'leg_raise': 'leg-raise', 'lento_avanti': 'barbell-military-press',
  'makarasana-crocodile-pose': 'floor-hyperextension', 'mountain_climber': 'mountain-climber',
  'overhead_tricep_extension': 'cable-one-arm-overhead-triceps-extension',
  'panca_declinata': 'decline-barbell-bench-press', 'panca_inclinata': 'smith-machine-incline-bench-press',
  'panca_piana': 'bench-press', 'parsva-balasana-thread-the-needle-pose': 'kneeling-t-spine-rotation',
  'peck_deck': 'pec-deck-fly', 'plank_laterale': 'side-plank-hip-adduction', 'pull_over': 'barbell-pullover',
  'pulley_basso': 'seated-cable-row', 'push_up': 'push-up', 'push_up_diamante': 'diamond-push-up',
  'rematore_con_bilanciere': 'barbell-bent-over-row', 'rematore_con_manubrio': 'dumbbell-row',
  'romanian_deadlift': 'romanian-deadlift', 'russian_twist': 'russian-twist',
  'scott_curl': 'z-bar-preacher-curl', 'smith-machine-shoulder-press': 'shoulder_press_macchina',
  'spider-plank': 'plank-knee-to-elbow', 'squat_con_bilanciere': 'squat', 'stacchi_da_terra': 'deadlift',
  'stacchi_rumeni': 'romanian-deadlift',
  'standing-cross-leg-hamstring-stretch': 'pada-hastasana-hands-to-feet-pose', 'step_up': 'dumbbell-step-up',
  'sumo_deadlift': 'sumo-deadlift', 't-bar-row': 'landmine-t-bar-row',
  'titli-asana-butterfly-pose': 'butterfly-stretch', 'trazioni': 'pull-up',
  'trazioni_alla_sbarra': 'pull-up', 'trazioni_presa_neutra': 'neutral-grip-pull-up',
  'tricipiti_ai_cavi': 'one-arm-triceps-pushdown', 'tricipiti_alla_fune': 'rope-pushdown',
};

String exerciseAnimationAssetPath(String slug) =>
    'assets/gif/${_kGifAlias[slug] ?? slug}.$kExerciseAnimationExtension';

String muscleAssetPath(String? fileName) =>
    'assets/muscle/${fileName!.replaceAll(RegExp(r"\.png$", caseSensitive: false), ".webp")}';

/// Le info seguono la GIF assegnata, altrimenti il nome.
ExerciseInfo? exerciseInfoFor(String name, String? gif) =>
    (gif != null ? findByGifSlug(gif) : null) ?? findAnyExercise(name);

/// Righe e riquadri con cui [n] GIF quadrate riempiono w × h venendo il più grandi possibile. Sotto i 30 px di
/// lato se ne mostrano meno, e l'ultimo riquadro è il «+N».
(int, int) grigliaGif(int n, double w, double h, double gap) {
  for (int m = n; ; m--) {
    var (righe, lato) = (1, 0.0);
    for (int r = 1; r <= m; r++) {
      final k = (m / r).ceil();
      final l = scala.min((w - gap * (k - 1)) / k, (h - gap * (r - 1)) / r);
      if (l > lato) (righe, lato) = (r, l);
    }
    if (lato >= 30 || m <= 2) return (righe, m);
  }
}

String? exerciseGifPath(String name, String? gif) {
  if (gif != null) return exerciseAnimationAssetPath(gif);
  final info = findAnyExercise(name);
  return info != null ? exerciseAnimationAssetPath(info.gifSlug) : null;
}

/// Dettaglio esercizio unico: dalla scheda (con [ex]) e durante l'allenamento.
void showExerciseDetail(BuildContext context, {required String name, String? gifFilename, ExerciseConfig? ex}) {
  if (name.isEmpty) return;
  final accent = Theme.of(context).colorScheme.primary;
  final dark = _isDarkCtx(context);
  final fg = dark ? Colors.white : Colors.black87;
  final muted = dark ? Colors.white54 : Colors.black54;
  final card = dark ? const Color(0xFF1C1C1E) : const Color(0xFFF4F4F6);
  final info = exerciseInfoFor(name, gifFilename);
  final gifPath = exerciseGifPath(name, gifFilename);

  Widget chip(String label, IconData icon, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: color.withAlpha(20),
      border: Border.all(color: color.withAlpha(60)),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 13, color: color),
      const SizedBox(width: 4),
      Text(label, style: TextStyle(color: color, fontSize: 11)),
    ]),
  );

  Widget muscleLine(IconData icon, String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, size: 14, color: accent),
      const SizedBox(width: 6),
      Text('$label: ', style: TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.bold)),
      Expanded(child: Text(value, style: TextStyle(color: fg, fontSize: 12))),
    ]),
  );

  showModalBottomSheet(
    context: context,
    backgroundColor: dark ? const Color(0xFF0E0E10) : Colors.white,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (c) => DraggableScrollableSheet(
      initialChildSize: 0.8,
      maxChildSize: 0.95,
      minChildSize: 0.4,
      expand: false,
      // nativo sotto la piega: si vede solo scorrendo oltre il pulsante YouTube
      builder: (_, scrollCtrl) => CustomScrollView(
        controller: scrollCtrl,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            sliver: SliverList(delegate: SliverChildListDelegate([
          Center(
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 12),
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: dark ? Colors.white12 : Colors.black12, borderRadius: BorderRadius.circular(12)),
            ),
          ),
          Row(children: [
            Container(width: 3, height: 22, decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                localizedExerciseName(name).toUpperCase(),
                style: TextStyle(color: accent, fontSize: 16, fontWeight: FontWeight.w900, letterSpacing: 1.5),
              ),
            ),
          ]),
          if (info != null) ...[
            const SizedBox(height: 4),
            Text(
              AppL.lang == 'en' ? info.nameEn : info.name,
              style: TextStyle(color: muted, fontSize: 12, fontStyle: FontStyle.italic),
            ),
          ],
          if (ex != null) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 6, children: [
              chip('${ex.targetSets} ${AppL.sets.toLowerCase()}', Icons.repeat_rounded, accent),
              chip('${ex.repsList.isNotEmpty ? ex.repsList.join('-') : '?'} ${AppL.reps.toLowerCase()}', Icons.numbers_rounded, accent),
              if (ex.recoveryTime > 0) chip('${ex.recoveryTime}s ${AppL.recoverySuffix}', Icons.timer_outlined, muted),
            ]),
            if (ex.notePT.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.amber.withAlpha(20),
                  borderRadius: BorderRadius.circular(12),
                  border: const Border(left: BorderSide(color: Colors.amber, width: 3)),
                ),
                child: Text(
                  '${AppL.coachNote}: ${ex.notePT}',
                  style: TextStyle(color: dark ? Colors.amber : Colors.brown.shade700, fontSize: 13),
                ),
              ),
            ],
          ],
          const SizedBox(height: 14),
          if (gifPath != null)
            Container(
              height: 300,
              decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(16)),
              clipBehavior: Clip.antiAlias,
              child: Image.asset(
                gifPath,
                width: double.infinity,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => Icon(Icons.fitness_center, size: 80, color: muted),
              ),
            ),
          if (info != null) ...[
            const SizedBox(height: 12),
            _CoachSpiega(info),
          ],
          if (info != null && info.muscleImages.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(children: [
              for (int i = 0; i < info.muscleImages.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    // ponytail: rapporto delle immagini in assets/muscle (1118×944), intere senza tagli
                    child: AspectRatio(
                      aspectRatio: 1118 / 944,
                      child: Image.asset(muscleAssetPath(info.muscleImages[i]), fit: BoxFit.contain),
                    ),
                  ),
                ),
              ],
            ]),
          ],
          const SizedBox(height: 14),
          if (info != null) ...[
            muscleLine(Icons.fitness_center_rounded, AppL.primaryMuscle, translateMuscle(info.primaryMuscle)),
            if (info.secondaryMuscles.isNotEmpty)
              muscleLine(Icons.grain_rounded, AppL.secondaryMuscles, translateMuscle(info.secondaryMuscles)),
          ] else
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(12)),
              child: Text(AppL.notInCatalog, style: TextStyle(color: muted, fontSize: 13), textAlign: TextAlign.center),
            ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: () {
              Navigator.pop(c);
              final q = info?.nameEn ?? name;
              cercaEsercizioSuYoutube(q); // app YouTube o browser: niente webview interna
            },
            icon: const Icon(Icons.play_circle_outline_rounded, color: Colors.red),
            label: Text(AppL.watchOnYoutube, style: const TextStyle(color: Colors.red)),
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: Colors.red.withAlpha(80)),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
            ])),
          ),
          const SliverFillRemaining(hasScrollBody: false, child: SizedBox.shrink()),
          SliverPadding(
            padding: EdgeInsets.only(bottom: _bottomNavInset(c)),
            sliver: const SliverToBoxAdapter(child: _SelfNativeAd(kExerciseListNativeAdUnitId)),
          ),
        ],
      ),
    ),
  );
}

/// Returns all category labels an exercise belongs to, derived from its
/// primary [category] and its [muscleImages] list. Used by the browse screen
/// so that e.g. a "petto" exercise with tricipiti.webp also appears under
/// "braccia".
Set<String> exerciseAllCategories(ExerciseInfo e) {
  final cats = <String>{e.category};
  for (final img in e.muscleImages) {
    final base = img.replaceAll(RegExp(r'\.(png|webp)$', caseSensitive: false), '');
    switch (base) {
      case 'petto': cats.add('petto');
      case 'dorso': cats.add('dorso');
      case 'spalle': cats.add('spalle');
      case 'braccia':
      case 'bicipiti':
      case 'tricipiti': cats.add('braccia');
      case 'gambe':
      case 'quadricipiti':
      case 'femorali': cats.add('gambe');
      case 'glutei': cats.add('glutei');
      case 'addome':
      case 'core': cats.add('core');
      case 'cardio': cats.add('cardio');
      case 'pull': cats.add('dorso');
      case 'push': cats.add('petto');
    }
  }
  return cats;
}

bool usesQuarterStepIncrement(double valueKg) {
  final centiKg = (valueKg.abs() * 100).round();
  if (centiKg % 125 != 0) return false;
  // Values like 1.25, 3.75, 6.25… (odd multiples of 1.25)
  if (centiKg % 250 == 125) return true;
  // Above 100 kg the standard wheel steps are 5 kg, so 2.5-step values need quarter wheel
  if (valueKg.abs() > 100.0 && centiKg % 500 == 250) return true;
  return false;
}

bool usesEvenStepIncrement(double valueKg) {
  final milliKg = (valueKg.abs() * 1000).round();
  return milliKg % 1000 == 0 &&
      valueKg.abs() >= 2 &&
      valueKg.toInt().isEven &&
      valueKg.toInt() % 10 != 0;
}

bool usesSingleStepIncrement(double valueKg) {
  final centiKg = (valueKg.abs() * 100).round();
  // Standard 2.5-step values (multiples of 250 centi-kg) that are NOT quarter-step
  final isStandardStep = centiKg % 250 == 0 && !usesQuarterStepIncrement(valueKg);
  return !usesQuarterStepIncrement(valueKg) &&
      !usesEvenStepIncrement(valueKg) &&
      !isStandardStep;
}

// --- MODELLI DATI (SINCRONIZZATI AL 100% CON APP PT) ---
class ExerciseConfig {
  String name;
  int targetSets;
  List<int> repsList;
  int recoveryTime;
  int interExercisePause;
  String notePT;
  String noteCliente;
  // 0 = normale, 1+ = gruppo superserie (stessi numeri = stesso gruppo)
  int supersetGroup;
  List<Map<String, dynamic>> results = [];

  /// GIF slug personalizzato (es. 'barbell-curl') per esercizi non in catalogo.
  /// Se null, viene cercato il GIF tramite il catalogo.
  String? gifFilename;
  bool useQuarterStep;
  bool useEvenStep;
  bool useSingleStep;
  // 0 = strength exercise; >0 = cardio duration in seconds
  int cardioSeconds;

  bool get isCardio => cardioSeconds > 0;

  /// Propone le serie di avvicinamento prima di questo esercizio (scelto nella scheda).
  bool warmup;

  ExerciseConfig({
    required this.name,
    required this.targetSets,
    required this.repsList,
    required this.recoveryTime,
    this.interExercisePause = 120,
    this.notePT = "",
    this.noteCliente = "",
    this.supersetGroup = 0,
    this.gifFilename,
    this.useQuarterStep = false,
    this.useEvenStep = false,
    this.useSingleStep = false,
    this.cardioSeconds = 0,
    this.warmup = false,
  });

  Map<String, dynamic> toJson() => {
    'name': name,
    'targetSets': targetSets,
    'repsList': repsList,
    'recoveryTime': recoveryTime,
    'interExercisePause': interExercisePause,
    'notePT': notePT,
    'noteCliente': noteCliente,
    'supersetGroup': supersetGroup,
    'results': results,
    if (gifFilename != null) 'gifFilename': gifFilename,
    if (useQuarterStep) 'useQuarterStep': useQuarterStep,
    if (useEvenStep) 'useEvenStep': useEvenStep,
    if (useSingleStep) 'useSingleStep': useSingleStep,
    if (cardioSeconds > 0) 'cardioSeconds': cardioSeconds,
    'warmup': warmup,
  };

  factory ExerciseConfig.fromJson(Map<String, dynamic> json) {
    var ex = ExerciseConfig(
      name: json['name'] ?? "Esercizio",
      targetSets:
          (json['targetSets'] as num? ?? json['sets'] as num?)?.toInt() ?? 0,
      repsList:
          (json['repsList'] as List? ?? json['reps'] as List?)
              ?.map((e) => (e as num).toInt())
              .toList() ??
          [],
      recoveryTime:
          (json['recoveryTime'] as num? ?? json['rest'] as num?)?.toInt() ?? 90,
      interExercisePause:
          (json['interExercisePause'] as num? ?? json['pause'] as num?)
              ?.toInt() ??
          120,
      notePT: json['notePT'] ?? "",
      noteCliente: json['noteCliente'] ?? "",
      supersetGroup: (json['supersetGroup'] as num?)?.toInt() ?? 0,
      gifFilename: json['gifFilename'] as String?,
      useQuarterStep: json['useQuarterStep'] == true,
      useEvenStep: json['useEvenStep'] == true,
      useSingleStep: json['useSingleStep'] == true,
      cardioSeconds: (json['cardioSeconds'] as num?)?.toInt() ?? 0,
      warmup: json['warmup'] == true,
    );
    if (json['results'] != null) {
      ex.results = List<Map<String, dynamic>>.from(json['results']);
    }
    return ex;
  }
}

class WorkoutDay {
  String dayName;
  List<String> bodyParts;
  /// Immagine scelta dall'utente; se manca la si ricava dagli esercizi (segue le modifiche alla scheda).
  String? chosenMuscleImage;
  String? get muscleImage => chosenMuscleImage ?? autoMuscleImage(exercises);
  set muscleImage(String? v) => chosenMuscleImage = v;
  List<ExerciseConfig> exercises;

  WorkoutDay({
    required this.dayName,
    List<String>? bodyParts,
    String? muscleImage,
    required this.exercises,
  }) : bodyParts = bodyParts ?? [],
       chosenMuscleImage = muscleImage;

  Map<String, dynamic> toJson() => {
    'dayName': dayName,
    'bodyParts': bodyParts,
    'muscleImage': chosenMuscleImage,
    'exercises': exercises.map((e) => e.toJson()).toList(),
  };

  factory WorkoutDay.fromJson(Map<String, dynamic> json) {
    return WorkoutDay(
      dayName: json['dayName'] ?? 'Giorno',
      bodyParts: json['bodyParts'] != null
          ? List<String>.from(json['bodyParts'])
          : (json['bodyPart'] != null &&
                    json['bodyPart'] != 'altro' &&
                    json['bodyPart'] != 'nessuno'
                ? [json['bodyPart'] as String]
                : []),
      muscleImage: json['muscleImage'] as String?,
      exercises: (json['exercises'] as List? ?? json['esercizi'] as List? ?? [])
          .map((e) => ExerciseConfig.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

const Map<String, IconData> kBodyPartIcons = {
  'petto': Icons.fitness_center_rounded,
  'dorso': Icons.rowing_rounded,
  'gambe': Icons.directions_walk_rounded,
  'spalle': Icons.accessibility_new_rounded,
  'braccia': Icons.sports_gymnastics_rounded,
  'core': Icons.self_improvement_rounded,
  'full_body': Icons.accessibility_new_rounded,
  'cardio': Icons.favorite_border_rounded,
  'glutei': Icons.directions_run_rounded,
  'altro': Icons.bolt_rounded,
};
const Map<String, String> kBodyPartNames = {
  'nessuno': 'Nessuna',
  'petto': 'Petto',
  'dorso': 'Dorso',
  'gambe': 'Gambe',
  'spalle': 'Spalle',
  'braccia': 'Braccia',
  'core': 'Core',
  'full_body': 'Full Body',
  'cardio': 'Cardio',
  'glutei': 'Glutei',
  'altro': 'Altro',
};

const List<Map<String, String>> kMuscleImages = [
  {'file': 'petto.png', 'label': 'Petto'},
  {'file': 'dorso.png', 'label': 'Dorso'},
  {'file': 'spalle.png', 'label': 'Spalle'},
  {'file': 'braccia.png', 'label': 'Braccia'},
  {'file': 'bicipiti.png', 'label': 'Bicipiti'},
  {'file': 'tricipiti.png', 'label': 'Tricipiti'},
  {'file': 'gambe.png', 'label': 'Gambe'},
  {'file': 'quadricipiti.png', 'label': 'Quadricipiti'},
  {'file': 'femorali.png', 'label': 'Femorali'},
  {'file': 'glutei.png', 'label': 'Glutei'},
  {'file': 'push.png', 'label': 'Push'},
  {'file': 'pull.png', 'label': 'Pull'},
];





/// Selettore immagine del giorno: «Automatica» (null) segue gli esercizi. true se cambiata.
Future<bool> pickMuscleImage(BuildContext context, WorkoutDay day) async {
  final auto = autoMuscleImage(day.exercises);
  final accent = appAccentNotifier.value;
  final picked = await showModalBottomSheet<String>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(AppL.workoutImage, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 4,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 0.78,
            children: [
              for (final m in [{'file': '', 'label': AppL.automaticImage}, ...kMuscleImages])
                Builder(builder: (_) {
                  final file = m['file']!;
                  final img = file.isEmpty ? auto : file;
                  final sel = (day.chosenMuscleImage ?? '') == file;
                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => Navigator.pop(c, file),
                    child: Column(children: [
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: sel ? accent : Colors.transparent, width: 2.5),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: img == null
                                ? const Center(child: Icon(Icons.auto_awesome_rounded))
                                : Stack(fit: StackFit.expand, children: [
                                    Image.asset(muscleAssetPath(img), fit: BoxFit.cover),
                                    if (file.isEmpty)
                                      const Align(
                                        alignment: Alignment.topRight,
                                        child: Padding(
                                          padding: EdgeInsets.all(4),
                                          child: Icon(Icons.auto_awesome_rounded, size: 16, color: Colors.white),
                                        ),
                                      ),
                                  ]),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        file.isEmpty ? m['label']! : muscleImageLabel(m),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, fontWeight: sel ? FontWeight.w800 : FontWeight.w500),
                      ),
                    ]),
                  );
                }),
            ],
          ),
        ]),
      ),
    ),
  );
  if (picked == null || picked == (day.chosenMuscleImage ?? '')) return false;
  day.chosenMuscleImage = picked.isEmpty ? null : picked;
  return true;
}

List<dynamic> _templateDays(Map<String, dynamic> template) {
  final directDays = template['days'];
  if (directDays is List) return directDays;
  final payload = template['payload'] as String?;
  if (payload == null || payload.isEmpty) return const [];
  final decoded = _decodeSchedaJson(payload);
  if (decoded is Map<String, dynamic>) {
    final routine = decoded['routine'];
    if (routine is List) return routine;
  }
  return decoded is List ? decoded : const [];
}

/// JSON di una scheda: in chiaro o codice GYM1: (gzip + base64url).
dynamic _decodeSchedaJson(String payload) {
  var raw = payload.trim();
  if (raw.startsWith('GYM1:')) {
    final b64 = raw.substring(5).replaceAll(RegExp(r'\s'), '');
    final padded = b64.padRight(b64.length + (4 - b64.length % 4) % 4, '=');
    raw = utf8.decode(arc.GZipDecoder().decodeBytes(base64Url.decode(padded)));
  }
  return jsonDecode(raw);
}

/// Testo incollato/file → payload della scheda (senza BOM, intestazione .workout e testo prima del GYM1:).
String _schedaPayload(String text) {
  var t = text.replaceFirst('\uFEFF', '').trim();
  // messaggio intero di «Condividi scheda» incollato: il codice sta in fondo
  final g = t.indexOf('GYM1:');
  if (g > 0) t = t.substring(g);
  if (t.startsWith('TIPO:SCHEDA_GYM')) t = t.substring(15).trim();
  return t;
}

/// Collegamento in tempo reale messo dal coach nella scheda, null se assente.
Map<String, String>? coachLinkDaScheda(String text) {
  try {
    return coachLinkFrom(_decodeSchedaJson(_schedaPayload(text)));
  } catch (_) {
    return null;
  }
}

/// Giorni di una scheda GymCoach (.workout = "TIPO:SCHEDA_GYM" + JSON, codice GYM1:, o lista).
/// Lancia un'eccezione se il testo non è una scheda (es. file progressi .gymlog).
List<dynamic> parseSchedaCoach(String text) {
  final t = _schedaPayload(text);
  if (t.startsWith('TIPO:')) throw const FormatException('non è una scheda');
  final days = _templateDays({'payload': t});
  if (days.isEmpty ||
      days.any((d) => d is! Map || (d['exercises'] ?? d['esercizi']) is! List)) {
    throw const FormatException('non è una scheda');
  }
  return days;
}

/// Link pubblico del QR: Android -> Play Store, iPhone -> web app (vedi QR download.html FIX nel vault).
const String kInviteUrl = 'https://rdagmr98.github.io/gymapplogbook/download.html';

/// Codice GYM1 (gzip + base64url) di una scheda in JSON: quello che decodifica _templateDays.
String codiceScheda(String json) =>
    'GYM1:${base64Url.encode(arc.GZipEncoder().encode(utf8.encode(json))).replaceAll('=', '')}';

/// Invito per un amico: solo il link che porta all'app giusta per il suo telefono.
Future<void> invitaAmico() => Share.share(AppL.inviteFriendShareText(kInviteUrl));

/// Scheda per un amico, senza storico e note personali: file .workout (si apre con GymApp) e, nel testo,
/// il codice GYM1 che «Incolla codice» accetta anche dentro il messaggio intero (web app su iPhone).
Future<void> condividiScheda(BuildContext context, List<WorkoutDay> days) async {
  if (days.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppL.scheduleEmpty)),
    );
    return;
  }
  final json = jsonEncode([
    for (final d in days)
      {
        ...d.toJson(),
        'exercises': [
          for (final e in d.exercises) {...e.toJson(), 'results': const [], 'noteCliente': ''},
        ],
      },
  ]);
  final code = codiceScheda(json);
  final name = ((await SharedPreferences.getInstance()).getString('athlete_name') ?? '').trim();
  final text = name.isEmpty
      ? AppL.shareScheduleMsg(kInviteUrl, code)
      : AppL.shareScheduleNamedMsg(name, kInviteUrl, code);
  if (kIsWeb) {
    // web: niente file temporanei; se il browser non condivide, il messaggio va negli appunti
    try {
      await Share.share(text);
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppL.messageCopiedPasteChat)),
        );
      }
    }
    return;
  }
  final file = File('${(await getTemporaryDirectory()).path}/scheda.workout');
  await file.writeAsString('TIPO:SCHEDA_GYM\n$json');
  await Share.shareXFiles([XFile(file.path, mimeType: 'application/octet-stream')], text: text);
}

/// Voci di storico da un file .gymlog ("TIPO:PROGRESSI_GYM\n" + JSON List o Map con 'logs').
List<Map<String, dynamic>> parseProgressiGym(String text) {
  final t = text.replaceFirst('\uFEFF', '').trim();
  final nl = t.indexOf('\n');
  if (!t.startsWith('TIPO:PROGRESSI_GYM') || nl < 0) {
    throw const FormatException('non sono progressi');
  }
  final decoded = jsonDecode(t.substring(nl + 1));
  final rawList = decoded is List
      ? decoded
      : (decoded is Map && decoded['logs'] is List ? decoded['logs'] as List : null);
  if (rawList == null) throw const FormatException('non sono progressi');
  final out = <Map<String, dynamic>>[];
  for (final item in rawList) {
    if (item is! Map) continue;
    final ex = item['exercise'];
    if (ex is! String || ex.trim().isEmpty || item['series'] is! List) continue;
    final date = '${item['date']}'; // senza data le schermate dei progressi non saprebbero dove metterla
    if (date.length < 10 || DateTime.tryParse(date) == null) continue;
    final m = Map<String, dynamic>.from(item);
    m['exercise'] = resolveExerciseInfo(ex)?.nameEn ?? ex.trim();
    out.add(m);
  }
  if (out.isEmpty) throw const FormatException('nessun progresso valido');
  return out;
}

/// Streak e badge del microciclo da mettere nel .gymlog (stessi campi di Gym Logbook).
/// lastSessionDates serve alla regola dei 13 giorni di [updateStreak]: senza, dopo un cambio app
/// i giorni sembrerebbero fermi e il primo allenamento azzererebbe lo streak.
Future<Map<String, dynamic>> streakPerGymlog() async {
  final p = await SharedPreferences.getInstance();
  const pre = 'last_session_date_';
  return {
    'streak': p.getInt('streak_count') ?? 0,
    'streakDone': jsonDecode(p.getString('microcycle_done') ?? '[]'),
    'streakCompletedAt': p.getString('microcycle_completed_at'),
    'streakLastCycle': jsonDecode(p.getString('microcycle_last_sessions') ?? '[]'),
    'lastSessionDates': {
      for (final k in p.getKeys())
        if (k.startsWith(pre)) k.substring(pre.length): p.getString(k),
    },
  };
}

/// Streak e badge da un .gymlog: per ogni giorno tiene la data più recente; numero e badge
/// si prendono dal file solo se è più avanti (streak più alto, o pari con più giorni fatti).
Future<void> importaStreakDaGymlog(String text) async {
  Map? d;
  try {
    final t = text.replaceFirst('\uFEFF', '').trim();
    final j = jsonDecode(t.substring(t.indexOf('\n') + 1));
    if (j is Map) d = j;
  } catch (_) {}
  if (d == null || d['streak'] is! int) return; // file vecchio, senza streak
  final p = await SharedPreferences.getInstance();
  final dates = d['lastSessionDates'];
  if (dates is Map) {
    for (final e in dates.entries) {
      final k = 'last_session_date_${e.key}';
      final inc = DateTime.tryParse('${e.value}');
      final cur = DateTime.tryParse(p.getString(k) ?? '');
      if (inc != null && (cur == null || inc.isAfter(cur))) await p.setString(k, inc.toIso8601String());
    }
  }
  final st = d['streak'] as int, cur = p.getInt('streak_count') ?? 0;
  final done = [for (final x in (d['streakDone'] is List ? d['streakDone'] as List : const [])) '$x'];
  final curDone = (jsonDecode(p.getString('microcycle_done') ?? '[]') as List).length;
  if (st < cur || (st == cur && done.length <= curDone)) return;
  await p.setInt('streak_count', st);
  await p.setString('microcycle_done', jsonEncode(done));
  final at = d['streakCompletedAt'];
  if (at is String) {
    await p.setString('microcycle_completed_at', at);
  } else {
    await p.remove('microcycle_completed_at');
  }
  await p.setString('microcycle_last_sessions', jsonEncode(d['streakLastCycle'] is List ? d['streakLastCycle'] : const []));
}

/// Unisce incoming a history senza duplicati (chiave session_id|exercise|date) e riordina per date crescente stabile.
int mergeProgressi(List<dynamic> history, List<Map<String, dynamic>> incoming) {
  String key(Map m) => '${m['session_id'] ?? ''}|${m['exercise'] ?? ''}|${m['date'] ?? ''}';
  final seen = <String>{
    for (final e in history)
      if (e is Map) key(e),
  };
  var added = 0;
  for (final v in incoming) {
    if (seen.add(key(v))) {
      history.add(v);
      added++;
    }
  }
  final indexed = [for (int i = 0; i < history.length; i++) (i, history[i])];
  indexed.sort((a, b) {
    final da = a.$2 is Map ? (a.$2['date'] as String? ?? '') : '';
    final db = b.$2 is Map ? (b.$2['date'] as String? ?? '') : '';
    final c = da.compareTo(db);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  for (int i = 0; i < indexed.length; i++) {
    history[i] = indexed[i].$2;
  }
  return added;
}

/// Aggiorna in-place la voce di storico con stesso [sessionId] ed [exercise] (o `slot`, se ripetuto) sostituendo 'series'.
bool updateHistoryEntrySeries(
  List<dynamic> history,
  String sessionId,
  String exercise,
  List<Map<String, dynamic>> series,
) {
  for (int i = history.length - 1; i >= 0; i--) {
    final h = history[i];
    if (h is Map &&
        h['session_id']?.toString() == sessionId &&
        (h['slot'] ?? h['exercise'])?.toString() == exercise) {
      final copy = [for (final s in series) Map<String, dynamic>.from(s)];
      if (h is Map<String, dynamic>) {
        h['series'] = copy;
      } else {
        history[i] = {...Map<String, dynamic>.from(h), 'series': copy};
      }
      return true;
    }
  }
  return false;
}

final Map<String, String?> _autoImgCache = {};

/// Durata stimata della sessione: ~40 s a serie + recupero + cambio esercizio, cardio a tempo.
// ponytail: stima grezza (ignora superserie e avvicinamento), basta per l'ordine di grandezza
int sessionMinutes(WorkoutDay d) => (d.exercises.fold<int>(0, (s, e) =>
    s + (e.isCardio ? e.cardioSeconds : e.targetSets * (40 + e.recoveryTime)) + e.interExercisePause) / 60).round();

int sessionSets(WorkoutDay d) => d.exercises.fold(0, (s, e) => s + (e.isCardio ? 0 : e.targetSets));

/// Serie per gruppo muscolare (categoria del catalogo) su tutta la scheda, cardio e "altro" esclusi.
Map<String, int> setsPerGroup(List<WorkoutDay> days) {
  final n = <String, int>{};
  for (final e in days.expand((d) => d.exercises)) {
    final c = e.isCardio ? null : exerciseInfoFor(e.name, e.gifFilename)?.category;
    if (c == null || c == 'cardio' || c == 'altro') continue;
    n[c] = (n[c] ?? 0) + e.targetSets;
  }
  return n;
}

/// In quanti giorni della scheda compare il gruppo.
int groupFrequency(List<WorkoutDay> days, String group) => days.where((d) => setsPerGroup([d]).containsKey(group)).length;

/// Colore per fascia di serie a settimana: sotto 10 poche, 10-20 fascia tipica per la crescita, oltre 20 tante.
// ponytail: soglie fisse da letteratura ipertrofia, assume un giro di scheda a settimana
Color volumeColor(int sets, bool dark) => sets < 10
    ? (dark ? Colors.white60 : Colors.black54)
    : sets <= 20
        ? (dark ? Colors.greenAccent : Colors.green.shade700)
        : (dark ? Colors.orangeAccent : Colors.deepOrange);

/// Immagine muscoli del giorno dagli esercizi (categoria del catalogo): petto+spalle+tricipiti = push,
/// dorso+bicipiti = pull, gambe+glutei = gambe, altrimenti il muscolo più presente.
String? autoMuscleImage(List<ExerciseConfig> ex) {
  if (ex.isEmpty) return null;
  final key = ex.map((e) => '${e.name}#${e.gifFilename}').join('|');
  return _autoImgCache.putIfAbsent(key, () {
    const known = {'petto', 'dorso', 'spalle', 'braccia', 'bicipiti', 'tricipiti', 'gambe', 'glutei'};
    final n = <String, int>{};
    for (final e in ex) {
      final info = (e.gifFilename != null ? findByGifSlug(e.gifFilename!) : null) ?? findAnyExercise(e.name);
      if (info == null) continue;
      var c = info.category;
      if (c == 'braccia' && info.muscleImages.isNotEmpty) c = info.muscleImages.first.replaceAll('.png', '');
      if (known.contains(c)) n[c] = (n[c] ?? 0) + 1;
    }
    if (n.isEmpty) return _inferMuscleImage('', ex.map((e) => e.toJson()).toList());
    final k = n.keys.toSet();
    bool only(Set<String> s) => k.length > 1 && k.difference(s).isEmpty;
    if (k.contains('petto') && only({'petto', 'spalle', 'tricipiti'})) return 'push.png';
    if (k.contains('dorso') && only({'dorso', 'bicipiti'})) return 'pull.png';
    if (only({'bicipiti', 'tricipiti', 'braccia'})) return 'braccia.png';
    if (only({'gambe', 'glutei'})) return 'gambe.png';
    return '${n.entries.reduce((a, b) => a.value >= b.value ? a : b).key}.png';
  });
}

/// Infers a muscle image filename from the day name and exercise list.
/// Used to provide a background image for curated template days that lack muscleImage.
String? _inferMuscleImage(String dayName, List<dynamic> exercises) {
  final dn = dayName.toLowerCase();
  // Direct name matches
  if (dn.contains('push') || dn.contains('petto') || dn.contains('chest')) return 'push.png';
  if (dn.contains('pull') || dn.contains('dorso') || dn.contains('back') || dn.contains('schiena')) return 'pull.png';
  if (dn.contains('leg') || dn.contains('gamb') || dn.contains('squat')) return 'gambe.png';
  if (dn.contains('spall') || dn.contains('shoulder')) return 'spalle.png';
  if (dn.contains('bracc') || dn.contains('bicep') || dn.contains('tricep')) return 'braccia.png';
  if (dn.contains('glut') || dn.contains('boot')) return 'glutei.png';
  if (dn.contains('core') || dn.contains('abs') || dn.contains('addome')) return null;
  if (dn.contains('full') || dn.contains('corpo')) return null;

  // Infer from exercise names and gif filenames
  final exText = exercises.map((e) {
    final ex = e as Map<String, dynamic>;
    return '${(ex['name'] as String? ?? '')} ${(ex['gifFilename'] as String? ?? '')}'.toLowerCase();
  }).join(' ');

  int push = 0, pull = 0, legs = 0, shoulders = 0, arms = 0;
  for (final kw in ['bench', 'panca', 'peck', 'fly', 'dip', 'crossover']) if (exText.contains(kw)) push++;
  for (final kw in ['lat', 'pulldown', 'row', 'stacco', 'deadlift', 'seated-cable', 'pulley']) if (exText.contains(kw)) pull++;
  for (final kw in ['leg-press', 'leg press', 'leg-extension', 'leg-curl', 'squat', 'lunge', 'affondi', 'calf', 'hip']) if (exText.contains(kw)) legs++;
  for (final kw in ['shoulder', 'lateral', 'alzate', 'rear', 'upright']) if (exText.contains(kw)) shoulders++;
  for (final kw in ['curl', 'bicep', 'tricep', 'pressdown', 'skull']) if (exText.contains(kw)) arms++;

  final counts = {'push': push, 'pull': pull, 'legs': legs, 'shoulders': shoulders, 'arms': arms};
  if (counts.values.every((v) => v == 0)) return null;
  final top = counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  switch (top) {
    case 'push': return 'push.png';
    case 'pull': return 'pull.png';
    case 'legs': return 'gambe.png';
    case 'shoulders': return 'spalle.png';
    case 'arms': return 'braccia.png';
    default: return null;
  }
}


// --- DASHBOARD ---
class ClientMainPage extends StatefulWidget {
  const ClientMainPage({super.key});
  @override
  State<ClientMainPage> createState() => _ClientMainPageState();
}

class _ClientMainPageState extends State<ClientMainPage>
    with WidgetsBindingObserver {
  List<WorkoutDay> myRoutine = [];
  List<dynamic> history = [];
  Map<String, Map<String, dynamic>> _carryoverWeights = {};
  int _currentIndex = 0;
  int _streak = 0; // streak corrente
  Set<String> _streakDone = {}; // sessioni completate questa settimana

  // Impostazioni
  int _progressRev = 0; // dopo un ripristino la pagina Progressi rilegge il peso
  bool _stTimerSound = true;
  bool _stVibration = true;
  bool _stWakelock = true;
  bool _stAutoTimer = true;
  bool _stConfirmSeries = true;
  bool _stWeightHint = true;
  bool _stProgPreset = true;
  bool _stUsePounds = false;
  bool _stDisableWeightKeyboard = false;
  bool _stDarkMode = true;
  String _stAlarmType = 'beep';
  String _stAlarmPath = '';

  String _appLang = 'it';
  BannerAd? _bannerAd;
  bool _bannerAdLoaded = false;
  static const Map<String, String> _libraryAdUnits = {
    'graph': kChartsNativeAdUnitId,
    'workout-progress': kWorkoutProgressNativeAdUnitId,
    'overall-progress': kOverallProgressNativeAdUnitId,
    'train-page': kWorkoutStartNativeAdUnitId,
  };
  final Map<String, NativeAd> _libraryAds = {}; // solo i nativi già caricati
  final Set<Ad> _libraryImpressed = {};
  bool _webDonationLocked = false;
  bool _webDonationAcknowledged = false;
  bool _webDonationBannerHidden = false;
  int _webDonationDaysLeft = _webDonationGracePeriod.inDays;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadData();
    coachSyncResume();
    coachPlanPull(_applyCoachPlan);
    _loadMainSettings();
    _loadLanguage();
    _loadBannerAd();
    _loadLibraryNativeAds();
    getStreakData().then((d) {
      if (mounted)
        setState(() {
          _streak = d.count;
          _streakDone = d.done;
        });
    });
    checkAndScheduleStreakNotification(_appLang);
    scheduleStreakReminder(_appLang);
    _refreshWebDonationGate();
    _maybeShowIosInstallHint();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkMiuiWidget());
    // chi aveva già l'app non ha scelto il coach nel benvenuto: lo sceglie una volta qui
    WidgetsBinding.instance.addPostFrameCallback((_) => coachUnaVolta(context, 'coach_scelto', 'ciao', AppL.coachChoose, scelta: true));
    if (!kIsWeb) {
      // Handle widget play button warm-start (app already running)
      _gymFileChannel.setMethodCallHandler((call) async {
        if (call.method == 'startWorkout') await _maybeStartWorkoutFromWidget();
        if (call.method == 'openScheda') await _apriSchedaInArrivo();
        return null;
      });
    }
    try {
      AdManager.instance.loadInterstitial();
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _applyWakelock(_stWakelock);
      coachPlanPull(_applyCoachPlan);
    }
  }

  /// Scheda modificata dal coach: sostituisce la attuale tenendo lo storico. Solo con la home
  /// in primo piano, mai durante un allenamento o con la scheda aperta in modifica.
  Future<bool> _applyCoachPlan(String json) async {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return false;
    final days = parseSchedaCoach(json).map(dayFromTemplate).toList();
    if (days.isEmpty) return true;
    final prefs = await SharedPreferences.getInstance();
    await saveRoutineKeepingHistory(prefs, jsonEncode(days.map((d) => d.toJson()).toList()));
    await _loadData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppL.coachPlanUpdated)));
    }
    return true;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bannerAd?.dispose();
    for (final ad in _libraryAds.values) {
      ad.dispose();
    }
    super.dispose();
  }

  void _mostraMessaggio(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _loadLanguage() async {
    final prefs = await SharedPreferences.getInstance();
    final lang = prefs.getString('app_lang') ?? 'it';
    AppL.setLang(lang);
    if (mounted) {
      setState(() => _appLang = lang);
      _refreshWebDonationGate();
    }
  }

  void _loadBannerAd() {
    if (kIsWeb) return;
    try {
      _bannerAd = BannerAd(
        adUnitId: AdManager.bannerAdUnitId,
        request: const AdRequest(),
        size: AdSize.banner,
        listener: BannerAdListener(
          onAdLoaded: (_) {
            if (mounted) setState(() => _bannerAdLoaded = true);
          },
          onAdFailedToLoad: (ad, error) {
            ad.dispose();
            _bannerAd = null;
          },
        ),
      )..load();
    } catch (_) {
      _bannerAd = null;
    }
  }

  void _loadLibraryNativeAds() {
    if (kIsWeb) return;
    _libraryAdUnits.keys.forEach(_loadLibraryNativeAd);
  }

  void _loadLibraryNativeAd(String placement) {
    NativeAd(
      adUnitId: _libraryAdUnits[placement]!,
      factoryId: kWorkoutNativeAdFactoryId,
      request: const AdRequest(),
      listener: NativeAdListener(
        onAdLoaded: (ad) {
          if (!mounted) {
            ad.dispose();
            return;
          }
          setState(() => _libraryAds[placement] = ad as NativeAd);
        },
        onAdImpression: (ad) => _libraryImpressed.add(ad),
        onAdFailedToLoad: (ad, error) {
          ad.dispose();
          debugPrint('$placement native ad failed to load: $error');
        },
      ),
    ).load();
  }

  /// Il nativo di [placement] è uscito di scena: se è stato visto lo sostituisce con uno nuovo.
  void _onLibraryAdGone(String placement, NativeAd ad) {
    if (!mounted || _libraryAds[placement] != ad || !_libraryImpressed.remove(ad)) return;
    setState(() => _libraryAds.remove(placement));
    // dispose dopo il frame che lo toglie dall'albero
    WidgetsBinding.instance.addPostFrameCallback((_) => ad.dispose());
    _loadLibraryNativeAd(placement);
  }

  Widget _buildGraphNativeAd() {
    final ad = _libraryAds['graph'];
    if (kIsWeb || ad == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: SizedBox(
        width: double.infinity,
        height: 260,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: _AdSlot(ad, (a) => _onLibraryAdGone('graph', a)),
        ),
      ),
    );
  }

  Widget _buildWorkoutProgressNativeAd() {
    final ad = _libraryAds['workout-progress'];
    if (kIsWeb || ad == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: SizedBox(height: 260, child: _AdSlot(ad, (a) => _onLibraryAdGone('workout-progress', a))),
    );
  }

  Widget _buildOverallProgressNativeAd() {
    final ad = _libraryAds['overall-progress'];
    if (kIsWeb || ad == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: SizedBox(
        width: double.infinity,
        height: 250,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: _AdSlot(ad, (a) => _onLibraryAdGone('overall-progress', a)),
        ),
      ),
    );
  }

  Widget _buildTrainPageNativeAd() {
    final ad = _libraryAds['train-page'];
    if (kIsWeb || ad == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      child: SizedBox(
        width: double.infinity,
        height: 260,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: _AdSlot(ad, (a) => _onLibraryAdGone('train-page', a)),
        ),
      ),
    );
  }

  void _apriCostruttoreScheda({bool modelli = false, bool guidata = false}) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ScheduleBuilderScreen(modelli: modelli, guidata: guidata)),
    ).then((_) => _loadData());
  }

  void _mostraPromoScreen() {
    final accent = Theme.of(context).colorScheme.primary;
    showModalBottomSheet(
      context: context,
      backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.workspace_premium_outlined, size: 56),
            const SizedBox(height: 16),
            Text(
              AppL.proTrainer,
              style: TextStyle(
                color: _isDarkCtx(context) ? Colors.white : Colors.black87,
                fontSize: 22,
                fontWeight: FontWeight.w900,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Text(
              AppL.promoText,
              style: TextStyle(
                color: _isDarkCtx(context) ? Colors.white60 : Colors.black54,
                fontSize: 15,
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            ...[
              AppL.proFeature1,
              AppL.proFeature2,
              AppL.proFeature3,
              AppL.proFeature4,
            ].map(
              (v) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        v,
                        style: TextStyle(
                          color: _isDarkCtx(context) ? Colors.white70 : Colors.black87,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () async {
                  final uri = Uri.parse('mailto:osare199@gmail.com');
                  if (await canLaunchUrl(uri)) await launchUrl(uri);
                },
                icon: Icon(Icons.mail_outline_rounded, size: 16),
                label: Text(AppL.contactGianmarco),
                style: ElevatedButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Nome dell'atleta: intestazione del menu, schede condivise, progressi per il coach.
  Future<void> _modificaNome() async {
    final prefs = await SharedPreferences.getInstance();
    final c = TextEditingController(text: prefs.getString('athlete_name') ?? '');
    if (!mounted) return;
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(AppL.yourName),
        content: TextField(
          controller: c,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          onSubmitted: (t) => Navigator.pop(ctx, t.trim()),
          decoration: InputDecoration(
            hintText: AppL.shownWhenSharingShort,
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(AppL.cancel)),
          TextButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('OK')),
        ],
      ),
    );
    c.dispose();
    if (v == null) return;
    await prefs.setString('athlete_name', v);
    if (mounted) setState(() {});
  }

  void _mostraAdEAvviaAllenamento(WorkoutDay day) {
    // prima impressione: niente pubblicità a schermo intero nei primi allenamenti
    if (sessioniFatte(history) < kNoInterstitialSessions) return _startWorkout(day);
    AdManager.instance.showStartInterstitialThenRun(() => _startWorkout(day));
  }

  double _menuDrag = 0;

  /// Menu di sinistra: la persona e gli altri. Le impostazioni stanno in quello di destra.
  Widget _buildProfileDrawer() {
    final accent = appAccentNotifier.value;
    final isDark = _isDarkCtx(context);
    final textColor = isDark ? Colors.white : Colors.black87;
    final subColor = isDark ? Colors.white60 : Colors.black54;
    return Drawer(
      backgroundColor: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        // stesso nativo del menu di destra: i due non sono mai aperti insieme
        child: _belowFold(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
          ad: const _SelfNativeAd(kTutorialNativeAdUnitId),
          children: [
            FutureBuilder<SharedPreferences>(
              future: SharedPreferences.getInstance(),
              builder: (ctx, snap) {
                final name = (snap.data?.getString('athlete_name') ?? '').trim();
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _modificaNome,
                  child: Row(children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: accent.withAlpha(40),
                    child: name.isNotEmpty
                        ? Text(
                            name.characters.first.toUpperCase(),
                            style: TextStyle(color: accent, fontSize: 20, fontWeight: FontWeight.w800),
                          )
                        : Icon(Icons.person_rounded, color: accent),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name.isNotEmpty ? name : AppL.athleteFallback,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: textColor, fontSize: 18, fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.edit_rounded, size: 18, color: subColor),
                ]),
                );
              },
            ),
            _settingsGroup(AppL.friendsSection, [
              _navSettingRow(
                Icons.group_rounded,
                AppL.trainWithFriend,
                () => condividiScheda(context, myRoutine),
                sub: AppL.trainWithFriendSub,
              ),
              _navSettingRow(
                Icons.send_rounded,
                AppL.sendProgressToCoach,
                _esportaProgressi,
                sub: AppL.sendProgressToCoachSub,
              ),
              FutureBuilder(
                future: coachLinkSaved(),
                builder: (c, snap) => snap.data == null
                    ? const SizedBox(width: double.infinity)
                    : _navSettingRow(Icons.sync_rounded, AppL.coachUnlink, () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (d) => AlertDialog(
                            content: Text('${AppL.coachUnlink}?'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(d, false), child: Text(AppL.cancel)),
                              TextButton(onPressed: () => Navigator.pop(d, true), child: Text(AppL.coachUnlink)),
                            ],
                          ),
                        );
                        if (ok != true) return;
                        await coachLinkRemove();
                        if (mounted) setState(() {});
                      }, sub: AppL.coachLinked),
              ),
              _navSettingRow(
                Icons.person_add_alt_1_rounded,
                AppL.inviteFriend,
                invitaAmico,
                sub: AppL.inviteFriendSub,
              ),
            ]),
            _settingsGroup(AppL.dataSection, [
              _navSettingRow(Icons.save_alt_rounded, AppL.backupSave, _salvaBackup),
              _navSettingRow(Icons.settings_backup_restore_rounded, AppL.backupRestore, _ripristinaBackup),
              _navSettingRow(Icons.file_open_rounded, AppL.importProgressGymlog, _importaProgressiDaFile),
              _navSettingRow(Icons.storage_rounded, AppL.dataManagement, _openDataManagement, color: Colors.redAccent),
            ]),
            _settingsGroup('GymApp', [
              _navSettingRow(Icons.school_outlined, AppL.watchTutorial, _openTutorialFromSettings),
              _navSettingRow(
                Icons.workspace_premium_outlined,
                AppL.gymAppPro,
                () {
                  Navigator.pop(context);
                  _mostraPromoScreen();
                },
                sub: AppL.proTrainer,
              ),
              // Google Play la vuole raggiungibile anche dall'app
              _navSettingRow(
                Icons.privacy_tip_outlined,
                'Privacy policy',
                () => launchUrl(
                  Uri.parse('https://rdagmr98.github.io/privacy-policy.html'),
                  mode: LaunchMode.externalApplication,
                ),
              ),
              // web (iPhone): offerta libera sempre a portata, mai blocchi
              if (kIsWeb)
                _navSettingRow(
                  Icons.favorite_rounded,
                  AppL.supportGymApp,
                  openPaypalDonationPage,
                  sub: AppL.supportGymAppSub,
                ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _buildMainSettingsDrawer() {
    final Color accent = appAccentNotifier.value;
    final List<Color> presets = [
      const Color(0xFF00F2FF), // ciano originale
      const Color(0xFF00E676), // verde lime
      const Color(0xFFFFD740), // giallo ambra
      const Color(0xFFFF6D00), // arancione
      const Color(0xFFEA80FC), // viola chiaro
      const Color(0xFFFF4081), // rosa
      const Color(0xFF448AFF), // blu elettrico
      const Color(0xFF69FF47), // verde neon
      const Color(0xFFFF6E40), // corallo
      const Color(0xFFE040FB), // viola neon
    ];
    const langs = {
      'it': 'Italiano',
      'en': 'English',
      'es': 'Español',
      'pt': 'Português',
      'fr': 'Français',
      'de': 'Deutsch',
      'el': 'Ελληνικά',
      'ar': 'العربية',
      'pl': 'Polski',
      'ro': 'Română',
      'hu': 'Magyar',
    };
    final bool isDark = _isDarkCtx(context);
    final Color textColor = isDark ? Colors.white : Colors.black87;
    return Drawer(
      backgroundColor: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        // ponytail: unit id del vecchio nativo del video YouTube, tolto il 2026-11-21
        child: _belowFold(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
          ad: const _SelfNativeAd(kTutorialNativeAdUnitId),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Text(AppL.settings, style: TextStyle(color: textColor, fontSize: 20, fontWeight: FontWeight.w800)),
            ),
            _settingsGroup(AppL.sets, [
              _mainSegmentSettingRow(
                Icons.straighten_rounded,
                AppL.weightUnit,
                selectedKey: _stUsePounds ? 'lb' : 'kg',
                options: {'kg': 'KG', 'lb': AppL.pounds},
                onChanged: (value) {
                  setState(() => _stUsePounds = value == 'lb');
                  _saveMainSettings();
                },
              ),
              _mainSegmentSettingRow(
                Icons.tune_rounded,
                AppL.progressionMode,
                sub: _stProgPreset
                    ? AppL.wheelOnTarget
                    : AppL.wheelOnLastWeight,
                selectedKey: _stProgPreset ? 'preset' : 'nudge',
                options: {'preset': AppL.progPreset, 'nudge': AppL.progNudge},
                onChanged: (value) {
                  setState(() => _stProgPreset = value == 'preset');
                  _saveMainSettings();
                },
              ),
              _mainSettingRow(Icons.trending_up_rounded, AppL.weightSuggestion, _stWeightHint, (v) {
                setState(() => _stWeightHint = v);
                _saveMainSettings();
              }),
              _mainSettingRow(Icons.check_circle_outline_rounded, AppL.confirmSeriesWindow, _stConfirmSeries, (v) {
                setState(() => _stConfirmSeries = v);
                _saveMainSettings();
              }),
              _mainSettingRow(Icons.keyboard_hide_outlined, AppL.noKeyboard, _stDisableWeightKeyboard, (v) {
                setState(() => _stDisableWeightKeyboard = v);
                _saveMainSettings();
              }),
            ]),
            _settingsGroup(AppL.sectionTimer, [
              _mainSettingRow(Icons.timer_outlined, AppL.autoStartTimer, _stAutoTimer, (v) {
                setState(() => _stAutoTimer = v);
                _saveMainSettings();
              }),
              _mainSettingRow(Icons.notifications_active_outlined, AppL.timerSound, _stTimerSound, (v) {
                setState(() => _stTimerSound = v);
                _saveMainSettings();
              }),
              if (_stTimerSound) _alarmSoundSettingRow(),
              _mainSettingRow(Icons.vibration_rounded, AppL.timerVibration, _stVibration, (v) {
                setState(() => _stVibration = v);
                _saveMainSettings();
              }),
              _mainSettingRow(Icons.screen_lock_portrait_outlined, AppL.screenAlwaysOn, _stWakelock, (v) {
                setState(() => _stWakelock = v);
                _saveMainSettings();
                _applyWakelock(v);
              }),
            ]),
            _settingsGroup(AppL.sectionAppearance, [
              _mainSettingRow(Icons.brightness_medium_rounded, AppL.darkTheme, _stDarkMode, (v) async {
                setState(() => _stDarkMode = v);
                appThemeModeNotifier.value = v ? ThemeMode.dark : ThemeMode.light;
                final prefs = await SharedPreferences.getInstance();
                await prefs.setBool('dark_mode', v);
              }),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Icon(Icons.palette_outlined, color: accent, size: 20),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          AppL.sectionAccentColor[0] + AppL.sectionAccentColor.substring(1).toLowerCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: textColor, fontSize: 14),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: presets.map((c) {
                        final selected = accent.toARGB32() == c.toARGB32();
                        return GestureDetector(
                          onTap: () async {
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setInt('accent_color', c.toARGB32());
                            appAccentNotifier.value = c;
                            setState(() {});
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: c,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: selected ? textColor : Colors.transparent,
                                width: 2.5,
                              ),
                            ),
                            child: selected ? const Icon(Icons.check, color: Colors.black, size: 16) : null,
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 10, 4),
                child: Row(children: [
                  Icon(Icons.language_rounded, color: accent, size: 20),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      AppL.language,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: textColor, fontSize: 14),
                    ),
                  ),
                  DropdownButton<String>(
                    value: _appLang,
                    dropdownColor: Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(12),
                    style: TextStyle(color: textColor, fontSize: 14),
                    underline: const SizedBox(),
                    items: [
                      for (final e in langs.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) async {
                      if (v == null) return;
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setString('app_lang', v);
                      AppL.setLang(v);
                      setState(() => _appLang = v);
                    },
                  ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                child: Column(children: [
                  Row(children: [
                    Icon(Icons.sports_gymnastics_rounded, color: accent, size: 20),
                    const SizedBox(width: 14),
                    Expanded(child: Text('Coach', style: TextStyle(color: textColor, fontSize: 14))),
                  ]),
                  const SizedBox(height: 8),
                  const _CoachScelta(height: 120),
                ]),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _settingsGroup(String title, List<Widget> rows) {
    final dark = _isDarkCtx(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 6),
          child: Text(
            title.toUpperCase(),
            style: TextStyle(
              color: dark ? Colors.white60 : Colors.black54,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.2,
            ),
          ),
        ),
        Material(
          color: dark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7),
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (int i = 0; i < rows.length; i++) ...[
              if (i > 0) Divider(height: 1, thickness: 0.5, indent: 48, color: dark ? Colors.white12 : Colors.black12),
              rows[i],
            ],
          ]),
        ),
      ],
    );
  }

  Widget _navSettingRow(IconData icon, String label, VoidCallback onTap, {String? sub, Color? color}) {
    return Builder(builder: (ctx) {
      final onSurface = Theme.of(ctx).colorScheme.onSurface;
      final subClr = onSurface.withAlpha(140);
      return InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(children: [
            Icon(icon, color: color ?? appAccentNotifier.value, size: 20),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: color ?? onSurface, fontSize: 14),
                  ),
                  if (sub != null)
                    Text(
                      sub,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: subClr, fontSize: 12),
                    ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: subClr, size: 20),
          ]),
        ),
      );
    });
  }

  Future<void> _openTutorialFromSettings() => runWorkoutDemo(context);

  void _openDataManagement() {
    Navigator.pop(context);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CancellazioneScreen(
          history: history,
          routine: myRoutine,
          onSave: (newHistory) async {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString('client_history', jsonEncode(newHistory));
            coachSyncSchedule();
            if (mounted) {
              setState(() {
                history = newHistory;
              });
            }
          },
        ),
      ),
    ).then((didChange) {
      if (didChange == true) {
        _loadData();
      }
    });
  }

  /// Stesso formato di "Invia progressi" di Gym Logbook: "TIPO:PROGRESSI_GYM\n" + {clientName, logs}.
  Future<void> _esportaProgressi() async {
    Navigator.pop(context);
    final messenger = ScaffoldMessenger.of(context);
    final logs = history.whereType<Map>().toList();
    if (logs.isEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(AppL.noWorkoutsToSend)));
      return;
    }
    final name = ((await SharedPreferences.getInstance()).getString('athlete_name') ?? '').trim();
    final text = 'TIPO:PROGRESSI_GYM\n${jsonEncode({if (name.isNotEmpty) 'clientName': name, ...await streakPerGymlog(), 'logs': logs})}';
    await Clipboard.setData(ClipboardData(text: text));
    if (kIsWeb) {
      messenger.showSnackBar(SnackBar(
        content: Text(AppL.progressCopiedPasteCoach),
        backgroundColor: Colors.green,
      ));
      return;
    }
    try {
      final file = File('${(await getTemporaryDirectory()).path}/miei_progressi.gymlog');
      await file.writeAsString(text, flush: true);
      await Share.shareXFiles([XFile(file.path, mimeType: 'application/octet-stream')]);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('${AppL.exportError}: $e')));
    }
  }

  Future<void> _salvaBackup() async {
    Navigator.pop(context);
    final messenger = ScaffoldMessenger.of(context);
    final d = DateTime.now();
    final name = 'gymapp_backup_${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}.json';
    try {
      final bytes = utf8.encode(creaBackup(await SharedPreferences.getInstance()));
      if (kIsWeb) {
        await FilePicker.platform.saveFile(fileName: name, bytes: bytes);
      } else {
        final file = File('${(await getTemporaryDirectory()).path}/$name');
        await file.writeAsBytes(bytes, flush: true);
        await Share.shareXFiles([XFile(file.path, mimeType: 'application/octet-stream')]);
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('${AppL.exportError}: $e')));
    }
  }

  Future<void> _ripristinaBackup() async {
    Navigator.pop(context);
    final messenger = ScaffoldMessenger.of(context);
    final Map<String, Object> dati;
    try {
      final bytes = (await FilePicker.platform.pickFiles(withData: true))?.files.single.bytes;
      if (bytes == null) return;
      dati = leggiBackup(utf8.decode(bytes, allowMalformed: true));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(AppL.backupInvalid), backgroundColor: Colors.red));
      return;
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('${AppL.backupRestore}?'),
        content: Text(AppL.backupRestoreMsg),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(AppL.cancel)),
          ElevatedButton(onPressed: () => Navigator.pop(c, true), child: Text(AppL.backupRestore)),
        ],
      ),
    );
    if (ok != true) return;
    final prefs = await SharedPreferences.getInstance();
    await applicaBackup(prefs, dati);
    appAccentNotifier.value = Color(prefs.getInt('accent_color') ?? 0xFF00F2FF);
    appThemeModeNotifier.value = (prefs.getBool('dark_mode') ?? true) ? ThemeMode.dark : ThemeMode.light;
    coachDonna.value = prefs.getBool('coach_donna') ?? false;
    final lang = prefs.getString('app_lang') ?? 'it';
    AppL.setLang(lang);
    final sd = await getStreakData();
    if (!mounted) return;
    setState(() {
      _appLang = lang;
      _streak = sd.count;
      _streakDone = sd.done;
      _progressRev++;
    });
    await _loadMainSettings();
    await _loadData();
    coachSyncSchedule();
    messenger.showSnackBar(SnackBar(content: Text(AppL.backupRestored), backgroundColor: Colors.green.shade700));
  }

  Future<void> _importaProgressiDaFile() async {
    Navigator.pop(context);
    try {
      final res = await FilePicker.platform.pickFiles(withData: true);
      final bytes = res?.files.single.bytes;
      if (bytes == null || !mounted) return;
      _importaProgressi(utf8.decode(bytes, allowMalformed: true));
    } catch (_) {
      if (mounted) _importaProgressi('');
    }
  }

  void _importaProgressi(String text) {
    final List<Map<String, dynamic>> voci;
    try {
      voci = parseProgressiGym(text);
    } catch (_) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppL.invalidGymlogFile,
          ),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    final accent = appAccentNotifier.value;
    final dark = _isDarkCtx(context);
    final nSess = voci.map((v) => '${v['session_id'] ?? ''}').toSet().length;
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: dark ? const Color(0xFF1C1C1E) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          AppL.importProgressTitle,
          style: TextStyle(color: dark ? Colors.white : Colors.black87, fontSize: 16),
        ),
        content: Text(
          AppL.importProgressBody(nSess, voci.length),
          style: TextStyle(color: dark ? Colors.white54 : Colors.black54, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(
              AppL.cancel,
              style: TextStyle(color: dark ? Colors.white60 : Colors.black54),
            ),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(c);
              final n = mergeProgressi(history, voci);
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('client_history', jsonEncode(history));
              coachSyncSchedule();
              await importaStreakDaGymlog(text);
              final sd = await getStreakData();
              _streak = sd.count;
              _streakDone = sd.done;
              if (!mounted) return;
              setState(() {});
              _loadData();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    n == 0
                        ? AppL.nothingNewAlreadyPresent
                        : AppL.importedExercisesCount(n),
                  ),
                  backgroundColor: Colors.green.shade700,
                ),
              );
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.black,
            ),
            child: Text(AppL.importBtn),
          ),
        ],
      ),
    );
  }

  Widget _alarmSoundSettingRow() {
    final labelMap = {
      'beep': AppL.alarmBeep,
      'long': AppL.alarmLongBeep,
      'triple': AppL.alarmTripleBeep,
      'custom': AppL.alarmCustomFile,
    };
    return Builder(
      builder: (ctx) => _navSettingRow(
        Icons.music_note_outlined,
        AppL.alarmSound,
        () => _showAlarmSoundSheet(ctx),
        sub: labelMap[_stAlarmType] ?? AppL.alarmBeep,
      ),
    );
  }

  void _showAlarmSoundSheet(BuildContext ctx) {
    final options = [
      ('beep', AppL.alarmBeep),
      ('long', AppL.alarmLongBeep),
      ('triple', AppL.alarmTripleBeep),
      ('custom', AppL.alarmCustomFile),
    ];
    showModalBottomSheet(
      context: ctx,
      backgroundColor: Theme.of(ctx).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => StatefulBuilder(
        builder: (bCtx, setSheetState) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(AppL.alarmSound,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: Theme.of(bCtx).colorScheme.onSurface,
                      )),
                  const SizedBox(height: 12),
                  ...options.map((opt) {
                    final isSelected = _stAlarmType == opt.$1;
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                        color: isSelected ? appAccentNotifier.value : null,
                      ),
                      title: Text(opt.$2),
                      subtitle: opt.$1 == 'custom' && _stAlarmType == 'custom' && _stAlarmPath.isNotEmpty
                          ? Text(
                              _stAlarmPath.split('/').last,
                              style: const TextStyle(fontSize: 11),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            )
                          : null,
                      onTap: () async {
                        if (opt.$1 == 'custom') {
                          final picked = await FilePicker.platform.pickFiles(
                            type: FileType.audio,
                            allowMultiple: false,
                          );
                          if (picked != null && picked.files.isNotEmpty) {
                            final path = picked.files.single.path ?? '';
                            if (path.isNotEmpty) {
                              setState(() {
                                _stAlarmType = 'custom';
                                _stAlarmPath = path;
                              });
                              setSheetState(() {});
                              _saveMainSettings();
                            }
                          }
                        } else {
                          setState(() {
                            _stAlarmType = opt.$1;
                            _stAlarmPath = '';
                          });
                          setSheetState(() {});
                          _saveMainSettings();
                          Navigator.of(bCtx).pop();
                        }
                      },
                    );
                  }),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _mainSettingRow(
    IconData icon,
    String label,
    bool value,
    ValueChanged<bool> onChanged, {
    String? sub,
  }) {
    return Builder(builder: (ctx) {
      final textClr = Theme.of(ctx).colorScheme.onSurface;
      final subClr = textClr.withAlpha(140);
      return InkWell(
        onTap: () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
          child: Row(children: [
            Icon(icon, color: appAccentNotifier.value, size: 20),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: textClr, fontSize: 14),
                  ),
                  if (sub != null)
                    Text(
                      sub,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: subClr, fontSize: 12),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Switch(
              value: value,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onChanged: onChanged,
              activeTrackColor: appAccentNotifier.value,
            ),
          ]),
        ),
      );
    });
  }

  Widget _mainSegmentSettingRow(
    IconData icon,
    String label, {
    String? sub,
    required String selectedKey,
    required Map<String, String> options,
    required ValueChanged<String> onChanged,
  }) {
    final dark = _isDarkCtx(context);
    final accent = appAccentNotifier.value;
    final fg = dark ? Colors.white : Colors.black87;
    final subClr = fg.withAlpha(140);
    // Con il sottotitolo il selettore va su una riga sua a tutta larghezza, altrimenti il testo va a capo.
    final stacked = sub != null;
    final segments = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: dark ? Colors.black26 : Colors.black.withAlpha(12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: stacked ? MainAxisSize.max : MainAxisSize.min,
        children: options.entries.map((entry) {
          final selected = selectedKey == entry.key;
          final seg = GestureDetector(
            onTap: () => onChanged(entry.key),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              alignment: stacked ? Alignment.center : null,
              decoration: BoxDecoration(
                color: selected ? accent : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                entry.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected ? Colors.black : (dark ? Colors.white70 : Colors.black54),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          );
          return stacked ? Expanded(child: seg) : seg;
        }).toList(),
      ),
    );
    final head = Row(children: [
      Icon(icon, color: accent, size: 20),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: stacked ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: fg, fontSize: 14),
            ),
            if (sub != null)
              Text(
                sub,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: subClr, fontSize: 12),
              ),
          ],
        ),
      ),
      if (!stacked) ...[const SizedBox(width: 8), segments],
    ]);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
      child: stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                head,
                const SizedBox(height: 8),
                Padding(padding: const EdgeInsets.only(left: 34), child: segments),
              ],
            )
          : head,
    );
  }

  Future<void> _loadMainSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _stTimerSound = prefs.getBool('timer_sound_enabled') ?? true;
      _stVibration = prefs.getBool('vibration_enabled') ?? true;
      _stWakelock = prefs.getBool('wakelock_enabled') ?? true;
      _applyWakelock(_stWakelock);
      _stAutoTimer = prefs.getBool('auto_start_timer') ?? true;
      _stConfirmSeries = prefs.getBool('confirm_series_enabled') ?? true;
      _stWeightHint = prefs.getBool('show_weight_suggestion') ?? true;
      _stProgPreset = prefs.getBool('progression_preset') ?? true;
      _stUsePounds = prefs.getBool('use_pounds') ?? false;
      _stDisableWeightKeyboard =
          prefs.getBool('disable_weight_keyboard') ?? false;
      _stDarkMode = prefs.getBool('dark_mode') ?? true;
      _stAlarmType = prefs.getString('alarm_sound_type') ?? 'beep';
      _stAlarmPath = prefs.getString('alarm_sound_path') ?? '';
    });
  }

  Future<void> _saveMainSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('timer_sound_enabled', _stTimerSound);
    await prefs.setBool('vibration_enabled', _stVibration);
    await prefs.setBool('wakelock_enabled', _stWakelock);
    await prefs.setBool('auto_start_timer', _stAutoTimer);
    await prefs.setBool('confirm_series_enabled', _stConfirmSeries);
    await prefs.setBool('show_weight_suggestion', _stWeightHint);
    await prefs.setBool('progression_preset', _stProgPreset);
    await prefs.setBool('use_pounds', _stUsePounds);
    await prefs.setBool('disable_weight_keyboard', _stDisableWeightKeyboard);
    await prefs.setBool('dark_mode', _stDarkMode);
    await prefs.setString('alarm_sound_type', _stAlarmType);
    await prefs.setString('alarm_sound_path', _stAlarmPath);
  }

  // Schermo acceso per tutta la sessione app (non solo durante il countdown
  // del timer di recupero): altrimenti si spegne proprio mentre si inseriscono
  // le serie tra un timer e l'altro.
  void _applyWakelock(bool enabled) {
    try {
      if (enabled) {
        WakelockPlus.enable();
      } else {
        WakelockPlus.disable();
      }
    } catch (_) {}
  }

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();

    // Recuperiamo le stringhe, se sono null usiamo una stringa che rappresenta una lista vuota "[]"
    final String routineString = prefs.getString('client_routine') ?? "[]";
    final String historyString = prefs.getString('client_history') ?? "[]";
    final String carryoverString = prefs.getString('carryover_weights') ?? "{}";

    // Ogni chiave si decodifica da sola: prima un errore nella scheda azzerava
    // anche lo storico in memoria e il primo allenamento salvato lo sovrascriveva.
    bool usable(String s) => s.trim().isNotEmpty && s != "null";
    List<WorkoutDay> routine = [];
    List<dynamic> hist = [];
    Map<String, Map<String, dynamic>> carry = {};
    try {
      if (usable(routineString)) {
        routine = (jsonDecode(routineString) as List)
            .map((i) => WorkoutDay.fromJson(i))
            .toList();
      }
    } catch (e) {
      debugPrint("Errore nel caricamento scheda: $e");
      await prefs.setString('client_routine_corrupt_backup', routineString);
    }
    try {
      if (usable(historyString)) hist = jsonDecode(historyString) as List;
    } catch (e) {
      debugPrint("Errore nel caricamento storico: $e");
      await prefs.setString('client_history_corrupt_backup', historyString);
    }
    try {
      if (usable(carryoverString)) {
        final raw = jsonDecode(carryoverString) as Map<String, dynamic>;
        carry = raw.map(
          (k, v) => MapEntry(k, Map<String, dynamic>.from(v as Map)),
        );
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      myRoutine = routine;
      history = hist;
      _carryoverWeights = carry;
    });
    if (!kIsWeb) _updateWidgetData();
    if (!kIsWeb) _maybeStartWorkoutFromWidget();
    if (!kIsWeb) _apriSchedaInArrivo();
    await _chiediAvvicinamentoScheda(prefs);
    // Solo al primo caricamento: _loadData torna anche a ogni esercizio finito (onDone del motore)
    // e troverebbe lo snapshot dell'allenamento in corso, aprendo l'avviso sopra il motore.
    _loadResume(ask: !_resumeAsked);
    _resumeAsked = true;
  }

  WorkoutDay? _resumeDay;
  bool _resumeAsked = false; // avviso una volta per apertura
  int _resumeDone = 0;

  /// Allenamento lasciato a metà (snapshot sotto le 12 ore): lo mostra la card in cima a La mia scheda.
  Future<void> _loadResume({bool ask = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now().millisecondsSinceEpoch;
    WorkoutDay? day;
    int done = 0;
    for (final k in prefs.getKeys().where((k) => k.startsWith('workout_in_progress_')).toList()) {
      Map snap = const {};
      try {
        snap = jsonDecode(prefs.getString(k) ?? '{}') as Map;
      } catch (_) {}
      final ts = (snap['ts'] as num?)?.toInt() ?? 0;
      final match = myRoutine.where((d) => 'workout_in_progress_${d.dayName}' == k);
      // ponytail: oltre 12 ore lo snapshot è un allenamento abbandonato, si scarta
      if (day != null || match.isEmpty || now - ts > 12 * 3600 * 1000) {
        await prefs.remove(k);
      } else {
        day = match.first;
        done = (snap['eserciziCompletati'] as List?)?.length ?? 0;
      }
    }
    if (mounted) setState(() {
      _resumeDay = day;
      _resumeDone = done;
    });
    if (ask && day != null && mounted) {
      _askResume(day, done);
    }
  }

  // Allenamento lasciato a metà: avviso come la «Novità»; fuori dal dialog resta la card Riprendi.
  Future<void> _askResume(WorkoutDay day, int done) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: Icon(Icons.play_circle_outline_rounded, color: appAccentNotifier.value),
        title: Text(AppL.resumeWorkoutTitle, textAlign: TextAlign.center),
        content: Text('${day.dayName} · $done/${day.exercises.length}\n\n${AppL.resumeWorkoutMsg}',
            textAlign: TextAlign.center),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(AppL.resumeWorkoutNo)),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(AppL.resumeWorkoutYes)),
        ],
      ),
    );
    if (!mounted || go == null) return;
    if (go) {
      _startWorkout(day, resume: true);
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('workout_in_progress_${day.dayName}');
    if (mounted) setState(() => _resumeDay = null);
  }

  Future<void> _discardResume() async {
    final day = _resumeDay;
    if (day == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: _isDarkCtx(c) ? const Color(0xFF1C1C1E) : Colors.white,
        title: Text(AppL.resumeWorkoutTitle),
        content: Text(day.dayName),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(AppL.cancel)),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(AppL.resumeWorkoutNo)),
        ],
      ),
    );
    if (ok != true) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('workout_in_progress_${day.dayName}');
    if (mounted) setState(() => _resumeDay = null);
  }


  /// File .workout o .gymlog aperto con "Apri con" / condivisione.
  Future<void> _apriSchedaInArrivo() async {
    String? text;
    try {
      text = await _gymFileChannel.invokeMethod<String>('getPendingScheda');
    } catch (_) {}
    if (text == null || !mounted) return;
    if (text.replaceFirst('\uFEFF', '').trimLeft().startsWith('TIPO:PROGRESSI_GYM')) {
      _importaProgressi(text);
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ScheduleBuilderScreen(importText: text)),
    );
    _loadData();
  }

  /// Widget home (GymWidgetProvider.kt): stesso giorno, immagine e «N giorni fa» della card
  /// «Allenamento di oggi», badge come la streak della Home. Le etichette vanno nella lingua dell'app.
  Future<void> _updateWidgetData() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final streak = await getStreakData();
      final day = _widgetDay();
      final last = day == null ? null : _lastTrainedDate(day);
      await prefs.setInt('widget_streak', streak.count);
      await prefs.setString('widget_next_workout', day?.dayName ?? '—');
      await prefs.setString('widget_next_muscle', (day?.muscleImage ?? '').split('.').first.toLowerCase());
      await prefs.setString('widget_next_last', last == null ? '' : '${last.millisecondsSinceEpoch}');
      await prefs.setString('widget_session_names', jsonEncode(myRoutine.take(7).map((d) => d.dayName).toList()));
      await prefs.setString('widget_done', jsonEncode(streak.done.toList()));
      await prefs.setString('widget_next_gifs', jsonEncode([
        for (final e in day?.exercises ?? const <ExerciseConfig>[]) ?exerciseGifPath(e.name, e.gifFilename),
      ].take(8).toList()));
      await prefs.setString('widget_labels', jsonEncode([
        AppL.todaysWorkout.toUpperCase(), AppL.today, AppL.yesterday, AppL.daysAgo, AppL.neverTrained,
      ]));
      // Widget Progressi: stessi numeri della card Progressi in Home.
      final scores = progressPoints(history, myRoutine).map((p) => p.score).toList();
      final gain = scores.length >= 2 && scores.first > 0 ? (scores.last - scores.first) / scores.first * 100 : null;
      await prefs.setString('widget_progress', jsonEncode(scores.length > 12 ? scores.sublist(scores.length - 12) : scores));
      await prefs.setString('widget_progress_title', AppL.progress.toUpperCase());
      await prefs.setString('widget_progress_gain', gain == null ? '${sessioniFatte(history)}' : '${gain >= 0 ? '+' : ''}${gain.toStringAsFixed(0)}%');
      await prefs.setString('widget_progress_sub', gain == null ? AppL.sessionsDone : '${scores.length} ${AppL.microcycles.toLowerCase()}');
      await _gymFileChannel.invokeMethod('updateWidget');
    } catch (_) {}
  }

  WorkoutDay? _widgetDay() {
    if (myRoutine.isEmpty) return null;
    final name = _suggestedWorkoutName();
    return myRoutine.firstWhere((d) => d.dayName == name, orElse: () => myRoutine.first);
  }

  /// Una volta sola, dopo l'aggiornamento che ha portato l'avvicinamento per esercizio: chi ha già una scheda
  /// sceglie su quali esercizi farlo (preselezionato il primo di ogni giorno), senza modificarla a mano.
  Future<void> _chiediAvvicinamentoScheda(SharedPreferences prefs) async {
    if (prefs.getBool('warmup_scelto') == true || !mounted) return;
    await prefs.setBool('warmup_scelto', true);
    final tutti = [for (final d in myRoutine) ...d.exercises.where((e) => !e.isCardio)];
    if (tutti.isEmpty || tutti.any((e) => e.warmup)) return;
    final scelti = {
      for (final d in myRoutine)
        for (final e in d.exercises.where((e) => !e.isCardio).take(1)) e,
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(AppL.warmupSwitch),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                Text(AppL.warmupPickMsg, style: TextStyle(fontSize: 13, color: _isDarkCtx(ctx) ? Colors.white60 : Colors.black54)),
                for (final d in myRoutine) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 14, bottom: 2),
                    child: Text(d.dayName, style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                  for (final e in d.exercises.where((e) => !e.isCardio))
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      checkboxShape: const CircleBorder(),
                      value: scelti.contains(e),
                      secondary: _exThumb(e.name, e.gifFilename),
                      title: Text(
                        localizedExerciseName(e.name),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, height: 1.15),
                      ),
                      onChanged: (v) => setD(() => v == true ? scelti.add(e) : scelti.remove(e)),
                    ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(AppL.warmupNone)),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text(AppL.save)),
          ],
        ),
      ),
    );
    // chiuso senza scegliere: resta la preselezione
    for (final e in tutti) {
      e.warmup = ok != false && scelti.contains(e);
    }
    await _saveMyRoutine();
  }

  Future<void> _maybeStartWorkoutFromWidget() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final tsStr = prefs.getString('widget_start_workout_ts');
      if (tsStr == null) return;
      final ts = int.tryParse(tsStr) ?? 0;
      if (DateTime.now().millisecondsSinceEpoch - ts > 10000) return;
      await prefs.remove('widget_start_workout_ts');
      if (myRoutine.isEmpty || !mounted) return;
      final nextDay = _widgetDay();
      if (nextDay == null || !mounted) return;
      // stessa strada del pulsante in app: interstitial di inizio compreso
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _mostraAdEAvviaAllenamento(nextDay);
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    // indietro da una sezione torna alla home
    return PopScope(
      canPop: _currentIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _currentIndex = 0);
      },
      child: Scaffold(
      drawer: _currentIndex == 0 ? _buildProfileDrawer() : null, // nelle sezioni a sinistra c'è indietro
      endDrawer: _buildMainSettingsDrawer(),
      appBar: AppBar(
        leading: _currentIndex == 0
            ? Builder(
                builder: (ctx) => IconButton(
                  icon: const Icon(Icons.account_circle_outlined, size: 24),
                  onPressed: () => Scaffold.of(ctx).openDrawer(),
                ),
              )
            : IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => setState(() => _currentIndex = 0),
              ),
        title: Text(
          _currentIndex == 0
              ? "GymApp"
              : [AppL.train, AppL.mySchedule, AppL.progress, AppL.exercises][_currentIndex - 1],
        ),
        automaticallyImplyLeading: false,
        actions: [
          Builder(
            builder: (ctx) => IconButton(
              icon: const Icon(Icons.settings_outlined, size: 22),
              onPressed: () => Scaffold.of(ctx).openEndDrawer(),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              if (kIsWeb && _currentIndex == 0) _buildWebDonationBanner(),
              // streak in vista sulle sezioni di allenamento; Progressi ha la sua
              if (myRoutine.isNotEmpty && _currentIndex <= 2)
                _buildCoachStreak(),
              Expanded(
                // Swipe da qualunque punto (il bordo è del gesto indietro di Android); grafici e filtri che
                // scorrono di lato hanno la precedenza. Non drawerEdgeDragWidth: con due menu si rubano il gesto
                child: _CoachDavanti(child: Builder(builder: (ctx) => GestureDetector(
                  onHorizontalDragStart: (_) => _menuDrag = 0,
                  onHorizontalDragUpdate: (d) {
                    final prima = _menuDrag;
                    _menuDrag += Directionality.of(ctx) == TextDirection.rtl ? -d.delta.dx : d.delta.dx;
                    if (prima > -40 && _menuDrag <= -40) Scaffold.of(ctx).openEndDrawer();
                    if (prima < 40 && _menuDrag >= 40 && _currentIndex == 0) Scaffold.of(ctx).openDrawer();
                  },
                  child: switch (_currentIndex) {
                  0 => _buildHomePage(),
                  1 || 2 => _buildTrainPage(),
                  3 => _OverallProgressPage(
                    key: ValueKey(_progressRev),
                    history: history,
                    routine: myRoutine,
                    streak: _streak,
                    accent: appAccentNotifier.value,
                    usePounds: _stUsePounds,
                    buildAd: _buildOverallProgressNativeAd,
                    embedded: true,
                    onOpenSession: kIsWeb ? null : (c, dayName, sid) => _shareSession(c, dayName, sid: sid),
                  ),
                  _ => const _CatalogoEsercizi(),
                },
                ))),
              ),
              if (_bannerAdLoaded && _bannerAd != null && !kIsWeb)
                SizedBox(
                  width: _bannerAd!.size.width.toDouble(),
                  height: _bannerAd!.size.height.toDouble(),
                  child: AdWidget(ad: _bannerAd!),
                ),
            ],
          ),
          _buildWebDonationOverlay(),
        ],
      ),
    ));
  }

  /// Home (utente 2026-12-06): streak, avvio rapido dell'allenamento del giorno e le 4 sezioni.
  /// I riquadri sono pieni di immagini (muscoli e GIF, il segno di GymApp): la versione con miniature
  /// in fondo a riquadri vuoti è stata bocciata. Le sezioni si aprono da qui e con indietro tornano qui.
  Widget _buildHomePage() {
    final accent = appAccentNotifier.value;
    final dark = _isDarkCtx(context);
    final suggested = _suggestedWorkoutName();
    final want = _resumeDay?.dayName ?? suggested;
    final WorkoutDay? day = myRoutine.isEmpty
        ? null
        : myRoutine.firstWhere((d) => d.dayName == want, orElse: () => myRoutine.first);

    Widget pic(String p, {bool white = false}) => Container(
          margin: const EdgeInsets.all(1),
          color: white ? Colors.white : Colors.black,
          child: Image.asset(p, fit: white ? BoxFit.contain : BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
        );
    // collage che riempie il riquadro: 1-2 immagini affiancate, 3-4 in griglia 2x2
    Widget collage(List<String> paths, {bool white = false}) {
      final c = [for (final p in paths.take(4)) pic(p, white: white)];
      if (c.isEmpty) return Container(color: dark ? const Color(0xFF1C1C1E) : const Color(0xFFF4F4F6));
      Widget row(List<Widget> r) => Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final w in r) Expanded(child: w)],
          );
      return c.length < 3
          ? row(c)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [Expanded(child: row(c.sublist(0, 2))), Expanded(child: row(c.sublist(2)))],
            );
    }

    Widget tile(int idx, IconData icon, String label, String sub, Widget visual) => GestureDetector(
          onTap: () => setState(() => _currentIndex = idx),
          child: Container(
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: dark ? Colors.white12 : Colors.black12),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  visual,
                  // velo scuro in basso: l'etichetta si legge su qualsiasi immagine
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.45, 1],
                        colors: [Colors.transparent, Color(0xE6000000)],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 12,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(children: [
                          Icon(icon, color: accent, size: 20),
                          const SizedBox(width: 6),
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: AlignmentDirectional.centerStart,
                              child: Text(
                                label,
                                maxLines: 1,
                                style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w900),
                              ),
                            ),
                          ),
                        ]),
                        Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

    final dayImgs = [for (final d in myRoutine) if (d.muscleImage != null) muscleAssetPath(d.muscleImage)];
    final sessions = sessioniFatte(history);
    // lo stesso grafico della pagina Progressi (punteggio per sessione/microciclo)
    final scores = progressPoints(history, myRoutine).map((p) => p.score).toList();
    final gain = scores.length >= 2 && scores.first > 0 ? (scores.last - scores.first) / scores.first * 100 : null;
    final progressVisual = Container(
      color: dark ? const Color(0xFF111113) : const Color(0xFFF4F4F6),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 60),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            gain == null ? '$sessions' : '${gain >= 0 ? '+' : ''}${gain.toStringAsFixed(0)}%',
            style: TextStyle(color: accent, fontSize: 40, fontWeight: FontWeight.w900, height: 1.1),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: scores.isEmpty
                ? const SizedBox.shrink()
                : CustomPaint(size: Size.infinite, painter: _SparkPainter(scores, accent, width: 3, fill: true)),
          ),
        ],
      ),
    );

    return LayoutBuilder(
      builder: (_, box) {
        // ponytail: alta quanto intestazione + una fila di GIF; il resto va ai riquadri
        const heroH = 172.0;
        final tilesH = scala.max(350.0, box.maxHeight - heroH - 42);
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (day != null) ...[
                _trainDayCard(day, heroH, suggested, accent),
              ] else
                _buildTrainPage(),
              const SizedBox(height: 14),
              SizedBox(
                height: tilesH,
                child: Column(
                  children: [
                    // lo spazio del coach lo cedono Progressi ed Esercizi, non la scheda (utente 2026-12-27)
                    Expanded(flex: 4, child: tile(2, Icons.view_list_rounded, AppL.mySchedule, AppL.chooseAndStartShort, collage(dayImgs))),
                    const SizedBox(height: 12),
                    Expanded(
                      flex: 3,
                      child: Row(children: [
                        Expanded(child: _CoachMira('progressi', child: tile(3, Icons.bar_chart_rounded, AppL.progress, AppL.chartsAndRecords, progressVisual))),
                        const SizedBox(width: 12),
                        Expanded(
                          child: tile(
                            4,
                            Icons.menu_book_rounded,
                            AppL.exercises,
                            AppL.byMuscleWithGifs,
                            // esercizio del giorno: una GIF grande, diversa ogni giorno (Allenati ha il collage delle GIF della scheda)
                            Container(
                              color: Colors.white,
                              padding: const EdgeInsets.fromLTRB(8, 8, 8, 52),
                              child: Image.asset(
                                exerciseAnimationAssetPath(
                                  kGifCatalog[DateTime.now().difference(DateTime(2026)).inDays.abs() % kGifCatalog.length].gifSlug,
                                ),
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Icon(Icons.fitness_center_rounded, color: Colors.black26, size: 48),
                              ),
                            ),
                          ),
                        ),
                      ]),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Intestazione fissa di home e scheda: la streak, e cosa dice il coach in primo piano.
  Widget _buildCoachStreak() {
    final oggi = DateTime.now().toIso8601String().substring(0, 10);
    final giorno = localizeMixedLabel(_resumeDay?.dayName ?? _suggestedWorkoutName() ?? myRoutine.first.dayName).replaceAll(' · ', '\u00a0· ');
    final (clip, testo, mira) = _currentIndex != 0
        ? ('spiega', AppL.coachPick, 'play')
        : _resumeDay != null
            ? ('spiega', AppL.coachResume.replaceAll('{n}', giorno), 'play')
            : history.any((h) => h is Map && '${h['date']}'.startsWith(oggi))
                ? ('fine', AppL.coachRest.replaceAll('{p}', AppL.progress), 'progressi')
                : ('ciao', AppL.coachToday.replaceAll('{n}', giorno), 'play');
    return _CoachFrase(clip, testo, mira: mira, sopra: _buildStreakBanner());
  }

  /// Streak: badge dei giorni fatti nel microciclo.
  Widget _buildStreakBanner() {
    return GestureDetector(
      onTap: _showStreakInfo,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 8,
        ),
        decoration: BoxDecoration(
          color: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: _streak > 0
                ? const Color(0xFFFF6B00).withAlpha(80)
                : Colors.white12,
          ),
        ),
        child: Row(
          children: [
            const Icon(Icons.local_fire_department_rounded, size: 22, color: Colors.orange),
            const SizedBox(width: 2),
            Text(
              '$_streak',
              style: const TextStyle(
                color: Colors.orange,
                fontSize: 30,
                fontWeight: FontWeight.w900,
                height: 1.0,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: _streakBadges(myRoutine.map((d) => d.dayName).toList(), _streakDone)),
            const SizedBox(width: 6),
            Icon(
              Icons.info_outline,
              color: _isDarkCtx(context) ? Colors.white24 : Colors.black26,
              size: 15,
            ),
          ],
        ),
      ),
    );
  }

  void _showWorkoutProgress(WorkoutDay day) {
    final accent = Theme.of(context).colorScheme.primary;
    showModalBottomSheet(
      useSafeArea: true,
      context: context,
      backgroundColor: _isDarkCtx(context) ? const Color(0xFF0E0E10) : Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (c) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.85,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Handle bar
            Center(
              child: Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 4),
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: _isDarkCtx(context) ? Colors.white12 : Colors.black12,
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            // Header: nome + link esercizi
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 16, 8),
              child: Row(
                children: [
                  if (day.muscleImage != null)
                    GestureDetector(
                      onTap: () {
                        Navigator.pop(c);
                        _showImageFullscreen(context, day.muscleImage!, day.dayName);
                      },
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.asset(
                          muscleAssetPath(day.muscleImage),
                          width: 52,
                          height: 44,
                          fit: BoxFit.contain,
                        ),
                      ),
                    )
                  else
                    Container(
                      width: 3,
                      height: 22,
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      day.dayName.toUpperCase(),
                      style: TextStyle(
                        color: accent,
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 2,
                      ),
                    ),
                  ),
                  Text(
                    '${day.exercises.length} ${AppL.exercises.toLowerCase()}',
                    style: TextStyle(color: _isDarkCtx(context) ? Colors.white60 : Colors.black54, fontSize: 12),
                  ),
                ],
              ),
            ),
            Divider(color: _isDarkCtx(context) ? Colors.white12 : Colors.black87.withAlpha(10), height: 1),
            Expanded(
              child: _belowFold(
                // righe esercizio a filo del bordo sinistro, il resto rientrato di 24
                padding: EdgeInsets.fromLTRB(0, 16, 0, _bottomNavInset(c) + 24),
                ad: _buildWorkoutProgressNativeAd(),
                children: [
                  // ponytail: righe che crescono finché gli esercizi riempiono la pagina, come la vecchia lista (52-96)
                  for (int idx = 0; idx < day.exercises.length; idx++)
                    _dayExRow(c, day, idx, ((MediaQuery.of(c).size.height * 0.85 - 110) / day.exercises.length - 17).clamp(52.0, 96.0), accent),
                  Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Icon(
                        Icons.trending_up_rounded,
                        color: _isDarkCtx(context) ? Colors.white60 : Colors.black54,
                        size: 16,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        AppL.workoutProgress,
                        style: TextStyle(
                          color: _isDarkCtx(context) ? Colors.white60 : Colors.black54,
                          fontSize: 11,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _WorkoutProgressChart(
                    day: day,
                    history: history,
                    accent: accent,
                    usePounds: _stUsePounds,
                  ),
                  if (!kIsWeb) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(child: _tonalButton(Icons.share_rounded, AppL.share, accent, () => _shareSession(context, day.dayName))),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _tonalButton(Icons.bar_chart_rounded, AppL.progress, accent, () {
                            Navigator.pop(c);
                            setState(() => _currentIndex = 3);
                          }),
                        ),
                      ],
                    ),
                  ],
                  ]),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showImageFullscreen(BuildContext ctx, String imageFile, String label) {
    Navigator.push(
      ctx,
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.black87,
        barrierDismissible: true,
        pageBuilder: (_, __, ___) => GestureDetector(
          onTap: () => Navigator.pop(ctx),
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: SafeArea(
              child: Stack(
                children: [
                  Center(
                    child: Hero(
                      tag: 'muscle_$imageFile',
                      child: InteractiveViewer(
                        child: Image.asset(
                          muscleAssetPath(imageFile),
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 12,
                    left: 16,
                    child: Text(
                      label,
                      style: TextStyle(
                        color: _isDarkCtx(context) ? Colors.white : Colors.black87,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        shadows: [Shadow(blurRadius: 8, color: Colors.black)],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 12,
                    right: 16,
                    child: Icon(Icons.close, color: _isDarkCtx(context) ? Colors.white70 : Colors.black87, size: 28),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Riga esercizio nella pagina del giorno: GIF, nome, schema; modifica e grafico.
  Widget _dayExRow(BuildContext c, WorkoutDay day, int idx, double t, Color accent) {
      final ex = day.exercises[idx];
      final dark = _isDarkCtx(context);
      final gif = exerciseGifPath(ex.name, ex.gifFilename);
      return InkWell(
        onTap: () => showExerciseDetail(context, name: ex.name, gifFilename: ex.gifFilename, ex: ex),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 4,
                color: ex.supersetGroup > 0 ? Colors.deepPurpleAccent : Colors.transparent,
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 16, 8),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: t,
                          height: t,
                          color: dark ? const Color(0xFF1C1C1E) : const Color(0xFFF4F4F6),
                          child: gif == null
                              ? Icon(Icons.fitness_center_rounded, size: 22, color: dark ? Colors.white24 : Colors.black26)
                              : Image.asset(
                                  gif,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                                ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              localizedExerciseName(ex.name),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: t > 70 ? 16 : 14,
                                color: dark ? Colors.white : Colors.black87,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _repsSchemeText(ex),
                              style: TextStyle(color: dark ? Colors.white60 : Colors.black54, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(100),
                        onTap: () async {
                          Navigator.pop(c);
                          final dayIdx = myRoutine.indexOf(day);
                          if (dayIdx < 0) return;
                          await Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => ScheduleBuilderScreen(editDay: dayIdx, editEx: idx)),
                          );
                          await _loadData();
                          if (mounted && dayIdx < myRoutine.length) _showWorkoutProgress(myRoutine[dayIdx]);
                        },
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: dark ? Colors.white10 : Colors.black12,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(Icons.edit_rounded, color: dark ? Colors.white60 : Colors.black54, size: 16),
                        ),
                      ),
                      const SizedBox(width: 6),
                      InkWell(
                        borderRadius: BorderRadius.circular(100),
                        onTap: () => _showGraph(ex.name),
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: accent.withAlpha(18),
                            shape: BoxShape.circle,
                            border: Border.all(color: accent.withAlpha(40)),
                          ),
                          child: Icon(Icons.insights_rounded, color: accent, size: 18),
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

  void _showGraph(String name) {
    final accent = Theme.of(context).colorScheme.primary;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _isDarkCtx(context) ? const Color(0xFF0E0E10) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (c) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.72,
        child: _belowFold(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          ad: _buildGraphNativeAd(),
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: _isDarkCtx(context) ? Colors.white12 : Colors.black12,
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Icon(Icons.insights_rounded, color: accent, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    name,
                    style: TextStyle(
                      color: _isDarkCtx(context) ? Colors.white : Colors.black87,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              AppL.chartTapHint,
              style: TextStyle(color: _isDarkCtx(context) ? Colors.white60 : Colors.black54, fontSize: 11),
            ),
            const SizedBox(height: 16),
            PTGraphWidget(
              exerciseName: name,
              history: history,
              usePounds: _stUsePounds,
              gif: [for (final d in myRoutine) for (final e in d.exercises) if (e.name == name) e.gifFilename].firstOrNull,
            ),
          ],
        ),
      ),
    );
  }

  String _repsSchemeText(ExerciseConfig ex) {
    if (ex.repsList.isEmpty) return '${ex.targetSets}×?';
    final reps = ex.repsList.take(ex.targetSets).toList();
    if (reps.every((r) => r == reps.first))
      return '${reps.length}×${reps.first}';
    return reps.join('–');
  }

  DateTime? _lastTrainedDate(WorkoutDay day) =>
      lastTrainedDate(history, day.dayName, day.exercises.map((e) => e.name));

  /// Workout completed furthest in the past (never done = oldest).
  String? _suggestedWorkoutName() {
    if (myRoutine.isEmpty) return null;
    String? pick;
    DateTime? oldest;
    for (final d in myRoutine) {
      final last =
          _lastTrainedDate(d) ?? DateTime.fromMillisecondsSinceEpoch(0);
      if (oldest == null || last.isBefore(oldest)) {
        oldest = last;
        pick = d.dayName;
      }
    }
    return pick;
  }

  String _lastTrainedLabel(WorkoutDay day) {
    final latest = _lastTrainedDate(day);
    if (latest == null) return AppL.neverTrained;
    final diff = DateTime.now().difference(latest).inDays;
    if (diff == 0) return AppL.today;
    if (diff == 1) return AppL.yesterday;
    return '$diff ${AppL.daysAgo}';
  }

  Future<void> _dismissWebDonationBanner() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _webDonationBannerDismissedAtKey,
      DateTime.now().toIso8601String(),
    );
    if (mounted) setState(() => _webDonationBannerHidden = true);
  }

  Future<void> _refreshWebDonationGate() async {
    if (!kIsWeb) return;
    final gate = await getWebDonationGateState();
    if (!mounted) return;
    bool bannerHidden = false;
    if (!gate.locked) {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_webDonationBannerDismissedAtKey);
      if (raw != null) {
        final dismissedAt = DateTime.tryParse(raw);
        if (dismissedAt != null &&
            DateTime.now().difference(dismissedAt) < _webDonationBannerHideDuration) {
          bannerHidden = true;
        }
      }
    }
    setState(() {
      _webDonationLocked = gate.locked;
      _webDonationAcknowledged = gate.acknowledged;
      _webDonationDaysLeft = gate.daysLeft;
      _webDonationBannerHidden = bannerHidden;
    });
  }

  Future<void> _maybeShowIosInstallHint() async {
    if (!kIsWeb) return;
    try {
      final ua = js.context['navigator']['userAgent'] as String? ?? '';
      final isIos = ua.contains('iPhone') || ua.contains('iPad');
      final isStandalone = js.context['navigator']['standalone'];
      if (!isIos || isStandalone == true) return;
    } catch (_) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_webIosInstallHintSeenKey) ?? false) return;
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Text(
            AppL.iPhoneWebAppTitle,
            textAlign: TextAlign.center,
          ),
          content: Text(
            AppL.iPhoneWebAppMsg,
            textAlign: TextAlign.center,
            style: TextStyle(color: _isDarkCtx(context) ? Colors.white70 : Colors.black87, height: 1.4),
          ),
          actions: [
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(c),
                child: Text(AppL.gotIt),
              ),
            ),
          ],
        ),
      );
      await prefs.setBool(_webIosInstallHintSeenKey, true);
    });
  }

  Future<void> _checkMiuiWidget() async {
    if (kIsWeb) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('widget_hint_shown') ?? false) return;

    bool isMiui = false;
    bool isSamsung = false;
    try {
      isMiui = await _gymFileChannel.invokeMethod<bool>('isMiui') ?? false;
      isSamsung = await _gymFileChannel.invokeMethod<bool>('isSamsung') ?? false;
    } catch (_) {}

    if ((!isMiui && !isSamsung) || !mounted) return;

    final isDark = _isDarkCtx(context);
    final bgColor = isDark ? const Color(0xFF1C1C1E) : Colors.white;
    final textColor = isDark ? Colors.white70 : Colors.black87;

    final String title;
    final String message;
    final String buttonLabel;
    final String channelMethod;

    if (isMiui) {
      title = AppL.widgetGymAppTitle;
      message = AppL.widgetMiuiMsg;
      buttonLabel = AppL.openSettingsBtn;
      channelMethod = 'openAutoStartSettings';
    } else {
      title = AppL.widgetGymAppTitle;
      message = AppL.widgetSamsungMsg;
      buttonLabel = AppL.openBatteryBtn;
      channelMethod = 'openBatterySettings';
    }

    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: bgColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(title, textAlign: TextAlign.center),
        content: Text(message,
          textAlign: TextAlign.center,
          style: TextStyle(color: textColor, height: 1.45),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(AppL.laterBtn)),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(c);
              try { await _gymFileChannel.invokeMethod(channelMethod); } catch (_) {}
            },
            child: Text(buttonLabel),
          ),
        ],
      ),
    );
    await prefs.setBool('widget_hint_shown', true);
  }

  Future<bool> _acknowledgeWebDonation() async {
    final textCtrl = TextEditingController();
    final receiptId = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          AppL.enterPaypalTxIdTitle,
          textAlign: TextAlign.center,
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppL.enterPaypalTxIdDesc,
              textAlign: TextAlign.center,
              style: TextStyle(color: _isDarkCtx(context) ? Colors.white70 : Colors.black87, fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: textCtrl,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
              decoration: InputDecoration(
                hintText: AppL.paypalTxIdExample,
                hintStyle: TextStyle(color: _isDarkCtx(context) ? Colors.white38 : Colors.black38),
                enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: _isDarkCtx(context) ? Colors.white24 : Colors.black26),
                  borderRadius: BorderRadius.circular(12),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide(
                    color: Theme.of(c).colorScheme.primary,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(AppL.cancel),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(c, textCtrl.text.trim()),
            child: Text(AppL.confirm),
          ),
        ],
      ),
    );
    final normalized = receiptId?.trim().toUpperCase() ?? '';
    if (!RegExp(r'^[A-Z0-9]{10,24}$').hasMatch(normalized)) {
      if (mounted && normalized.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppL.enterValidPaypalTxId,
            ),
          ),
        );
      }
      return false;
    }
    await _recordWebDonationProceed(normalized);
    await _refreshWebDonationGate();
    return true;
  }

  Future<bool> _handleWebDonationStartGate() async {
    final gate = await getWebDonationGateState();
    if (!gate.locked) return true;
    if (!mounted) return false;
    final proceed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          AppL.monthlyDonationRequired,
          textAlign: TextAlign.center,
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppL.monthlyDonationBody,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Text(
              AppL.monthlyDonationAfterHint,
              textAlign: TextAlign.center,
              style: TextStyle(color: _isDarkCtx(context) ? Colors.white60 : Colors.black54, fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(AppL.closeApp),
          ),
          OutlinedButton(
            onPressed: () async {
              await openPaypalDonationPage();
            },
            child: Text(AppL.openPayPal),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(
              AppL.enterTxIdBtn,
            ),
          ),
        ],
      ),
    );
    if (proceed == true) {
      return _acknowledgeWebDonation();
    }
    return false;
  }

  Widget _buildWebDonationBanner() {
    if (!kIsWeb || !kWebDonationLockEnabled) return const SizedBox.shrink();
    if (_webDonationBannerHidden && !_webDonationLocked) return const SizedBox.shrink();
    final accent = Theme.of(context).colorScheme.primary;
    final dueLabel = _webDonationAcknowledged
        ? AppL.nextDonationDue(_webDonationDaysLeft)
        : AppL.donateWithin(_webDonationDaysLeft);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: _webDonationLocked ? Colors.redAccent : accent.withAlpha(90),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  AppL.webRequiresMonthlyDonation,
                  style: TextStyle(
                    color: _webDonationLocked ? Colors.redAccent : accent,
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
              ),
              if (!_webDonationLocked)
                IconButton(
                  icon: Icon(Icons.close_rounded, color: _isDarkCtx(context) ? Colors.white60 : Colors.black54, size: 20),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: _dismissWebDonationBanner,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            AppL.webDonationWarningMsg,
            style: TextStyle(
              color: _isDarkCtx(context) ? Colors.white70 : Colors.black87,
              fontSize: 12,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            dueLabel,
            style: TextStyle(
              color: _webDonationLocked ? Colors.redAccent : Colors.white60,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: openPaypalDonationPage,
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: Text(AppL.openPayPal),
                style: OutlinedButton.styleFrom(
                  foregroundColor: accent,
                  side: BorderSide(color: accent),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton(
                  onPressed: _acknowledgeWebDonation,
                  child: Text(
                    AppL.enterTxIdBtn,
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildWebDonationOverlay() {
    if (!kIsWeb || !kWebDonationLockEnabled || !_webDonationLocked) return const SizedBox.shrink();
    final accent = Theme.of(context).colorScheme.primary;
    return Positioned.fill(
      child: Container(
        color: Colors.black.withAlpha(220),
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.redAccent.withAlpha(180)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.lock_outline_rounded,
                    color: Colors.redAccent,
                    size: 42,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    AppL.webLockedUntilDonation,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: _isDarkCtx(context) ? Colors.white : Colors.black87,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    AppL.webLockedBody,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: _isDarkCtx(context) ? Colors.white70 : Colors.black87, height: 1.35),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: openPaypalDonationPage,
                      icon: const Icon(Icons.open_in_new_rounded),
                      label: Text(
                        AppL.openPaypalMe,
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: accent,
                        side: BorderSide(color: accent),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _acknowledgeWebDonation,
                      child: Text(
                        AppL.enterTxIdBtn,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Avviso a chi aggiorna: true = vuole la prova guidata
  Future<bool> _weightFirstNotice() async =>
      await coachDialog(context, 'spiega', AppL.weightFirstBody, no: AppL.tutorialStartDemo) == false;

  /// true = Impostata, false = Suggerita, null = chiuso senza scegliere (resta com'è).
  Future<bool?> _askProgressionMode() {
    final unit = _stUsePounds ? 'lb' : 'kg';
    return showDialog<bool>(
      context: context,
      builder: (c) {
        final accent = appAccentNotifier.value;
        final dark = _isDarkCtx(c);
        final muted = dark ? Colors.white60 : Colors.black54;
        // esempio a numeri: la volta scorsa 80, oggi si propone 82.5
        Widget scelta(bool preset, String titolo, String sub) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Material(
            color: accent.withAlpha(24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: accent.withAlpha(110)),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => Navigator.pop(c, preset),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(titolo, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 3),
                          Text(sub, style: TextStyle(fontSize: 12.5, color: muted, height: 1.25)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    _pill(c, preset ? '82.5 $unit' : '80 $unit', icon: preset ? Icons.check_rounded : Icons.arrow_upward_rounded),
                  ],
                ),
              ),
            ),
          ),
        );
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          title: Text(AppL.wheelAskTitle, textAlign: TextAlign.center, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  scelta(true, AppL.progPreset, AppL.wheelAskPreset),
                  scelta(false, AppL.progNudge, AppL.wheelAskNudge),
                  Text(AppL.wheelAskLater, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: muted)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _startWorkout(WorkoutDay d, {bool resume = false}) async {
    if (d.exercises.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(AppL.addAtLeastOneExercise),
      ));
      return;
    }
    if (!await _handleWebDonationStartGate()) return;
    if (!mounted) return;
    await chiediNotificheUnaVolta(context);
    if (!mounted) return;
    
    // Una volta sola: chi è nuovo fa la prova guidata, chi aggiorna legge la novità del peso prima della serie
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool('weight_first_seen') ?? false)) {
      await prefs.setBool('weight_first_seen', true);
      if (!mounted) return;
      final demo = history.isEmpty ? !kIsWeb : await _weightFirstNotice();
      if (demo && mounted) await runWorkoutDemo(context);
      if (!mounted) return;
    }
    // Una volta sola, dopo la prova. Chi è già su Suggerita l'ha scelta: non si richiede
    if (!(prefs.getBool('progression_asked') ?? false)) {
      await prefs.setBool('progression_asked', true);
      if (prefs.getBool('progression_preset') ?? true) {
        if (!mounted) return;
        final preset = await _askProgressionMode();
        if (preset != null) await prefs.setBool('progression_preset', preset);
        if (!mounted) return;
        if (preset != null) setState(() => _stProgPreset = preset);
      }
    }
    
    // Cancella SEMPRE lo snapshot precedente: ogni tap su "Allena ora" è una nuova sessione.
    // Il ripristino automatico avviene solo se l'app viene chiusa MID-workout.
    // resume: lo snapshot resta e lo ripristina WorkoutEngine all'avvio
    if (!resume) await prefs.remove('workout_in_progress_${d.dayName}');
    // Resetta i risultati in memoria dell'allenamento precedente
    for (final ex in d.exercises) {
      ex.results = [];
    }
    if (!mounted) return;
    Navigator.push(
      context,
      PageRouteBuilder(
        pageBuilder: (c, anim, _) => WorkoutEngine(
          day: d,
          history: history,
          carryoverWeights: _carryoverWeights,
          allSessionNames: myRoutine.map((r) => r.dayName).toList(),
          onDone: (session) async {
            history.add(session);
            final prefs2 = await SharedPreferences.getInstance();
            await prefs2.setString('client_history', jsonEncode(history));
            coachSyncSchedule();
            _loadData();
          },
          onEditEntry: (sessionId, exercise, series) async {
            if (updateHistoryEntrySeries(history, sessionId, exercise, series)) {
              final prefs2 = await SharedPreferences.getInstance();
              await prefs2.setString('client_history', jsonEncode(history));
              coachSyncSchedule();
              _loadData();
            }
          },
        ),
        transitionsBuilder: (c, anim, _, child) => SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 1),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
          child: child,
        ),
      ),
    ).then((_) async {
      _loadResume();
      // Ricarica streak aggiornata quando si torna dalla schermata allenamento
      final d = await getStreakData();
      if (mounted)
        setState(() {
          _streak = d.count;
          _streakDone = d.done;
        });
    });
  }

  /// Card di fine allenamento: dell'ultima sessione di [dayName] o della sessione [sid] (calendario).
  void _shareSession(BuildContext ctx, String dayName, {String? sid}) {
    final Map<String, List<Map<String, dynamic>>> bySid = {};
    final Map<String, DateTime> sidDate = {};
    for (final h in history) {
      if ((h['dayName'] as String?) != dayName) continue;
      final rawDate = (h['date'] as String?) ?? '';
      final sid = (h['session_id'] as String?)?.isNotEmpty == true
          ? h['session_id'] as String
          : (rawDate.length >= 10 ? rawDate.substring(0, 10) : rawDate);
      bySid.putIfAbsent(sid, () => []).add(Map<String, dynamic>.from(h));
      // la data della sessione è quella dell'ultimo esercizio: col primo la durata usciva di 4 minuti
      final d = DateTime.tryParse(rawDate) ?? DateTime(2000);
      sidDate.update(sid, (v) => d.isAfter(v) ? d : v, ifAbsent: () => d);
    }
    if (bySid.isEmpty || (sid != null && !bySid.containsKey(sid))) return;
    final lastSid = sid ?? sidDate.entries.reduce((a, b) => a.value.isAfter(b.value) ? a : b).key;
    final lastDate = sidDate[lastSid] ?? DateTime.now();
    final exercises = bySid[lastSid]!
        .map((h) => <String, dynamic>{
              'exercise': h['exercise'] as String? ?? '',
              'series': (h['series'] as List?) ?? [],
            })
        .toList();
    if (exercises.isEmpty) return;

    // Ricostruisce i risultati della sessione precedente per evidenziare i miglioramenti.
    final prevResults = <String, List<Map<String, dynamic>>>{};
    for (final ex in exercises) {
      final exName = ex['exercise'] as String;
      Map<String, dynamic>? prevEntry;
      DateTime? prevDate;
      for (final h in history) {
        if (h is! Map || h['exercise'] != exName) continue;
        final hSid = (h['session_id'] as String?)?.isNotEmpty == true
            ? h['session_id'] as String
            : ((h['date'] as String?) ?? '').substring(0, 10);
        if (hSid == lastSid) continue;
        final d = DateTime.tryParse((h['date'] as String?) ?? '');
        if (d != null && d.isAfter(lastDate)) continue;
        if (prevEntry == null || (d != null && (prevDate == null || d.isAfter(prevDate)))) {
          prevEntry = Map<String, dynamic>.from(h);
          prevDate = d;
        }
      }
      if (prevEntry != null && prevEntry['series'] is List) {
        prevResults[exName] = (prevEntry['series'] as List)
            .map((s) => Map<String, dynamic>.from(s as Map))
            .toList();
      }
    }

    double currScore = 0;
    double prevScore = 0;
    for (final ex in exercises) {
      final p = bestSet(prevResults[ex['exercise']]);
      final c = bestSet(ex['series'] as List?);
      if (p == null || c == null) continue;
      currScore += c.score;
      prevScore += p.score;
    }
    final progressPct = prevScore > 0 ? (currScore / prevScore - 1) * 100 : null;
    final startMs = int.tryParse(lastSid);
    final rawMins = startMs != null && startMs > 1000000000000
        ? lastDate.difference(DateTime.fromMillisecondsSinceEpoch(startMs)).inMinutes
        : 0;
    final durationMinutes = rawMins > 0 && rawMins <= 240 ? rawMins : null;
    final records = sessionRecords(history, exercises, lastSid);

    final allNames = myRoutine.map((r) => r.dayName).toList();
    showModalBottomSheet(
      useSafeArea: true,
      context: ctx,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _WorkoutShareSheet(
        exercises: exercises,
        previousResults: prevResults,
        durationMinutes: durationMinutes,
        records: records,
        usePounds: _stUsePounds,
        streak: _streak,
        accent: appAccentNotifier.value,
        streakDoneNames: Set<String>.from(_streakDone),
        progressPercent: progressPct,
        allSessionNames: allNames,
        gifs: {for (final d in myRoutine) for (final e in d.exercises) e.name: e.gifFilename},
      ),
    );
  }

  void _shareStreakFromHome(BuildContext ctx, List<dynamic> routine) {
    final allNames = routine.map<String>((d) => d.dayName as String).toList();
    showModalBottomSheet(
      useSafeArea: true,
      context: ctx,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (c) => _StreakShareSheet(
        streak: _streak,
        streakDoneNames: Set<String>.from(_streakDone),
        allSessionNames: allNames,
        accent: appAccentNotifier.value,
      ),
    );
  }

  void _showStreakInfo() {
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Column(
          children: [
            Icon(Icons.local_fire_department_rounded, size: 36, color: Colors.orange),
            const SizedBox(height: 4),
            Text(
              '$_streak',
              style: const TextStyle(
                color: Colors.orange,
                fontSize: 48,
                fontWeight: FontWeight.w900,
                height: 1.0,
              ),
            ),
            Text(
              _streak == 1 ? AppL.streakCountSingular : AppL.streakCountPlural,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.orange,
                fontWeight: FontWeight.bold,
                fontSize: 16,
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppL.streakInfoMsg,
              style: TextStyle(color: _isDarkCtx(context) ? Colors.white70 : Colors.black87, fontSize: 13),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            // Mini progress strip
            if (myRoutine.isNotEmpty) ...[
              Text(
                '${_streakDone.where((n) => myRoutine.any((d) => d.dayName == n)).length}/${myRoutine.length} ${AppL.sessionsThisMicrocycle}',
                style: TextStyle(color: _isDarkCtx(context) ? Colors.white54 : Colors.black54, fontSize: 11),
              ),
              const SizedBox(height: 6),
              LayoutBuilder(
                builder: (ctx, constraints) {
                  final n = myRoutine.length;
                  final iconSize = n > 0
                      ? (constraints.maxWidth / n - 8).clamp(20.0, 48.0)
                      : 48.0;
                  return Row(
                    children: List.generate(n, (i) {
                      final name = myRoutine[i].dayName;
                      final done = _streakDone.contains(name);
                      return Expanded(
                        child: Center(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 300),
                            width: iconSize,
                            height: iconSize,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              gradient: done
                                  ? const LinearGradient(
                                      colors: [
                                        Color(0xFFFF6B00),
                                        Color(0xFFFFAB00),
                                      ],
                                    )
                                  : null,
                              color: done ? null : const Color(0xFF2C2C2E),
                              boxShadow: done
                                  ? [
                                      BoxShadow(
                                        color: Colors.orange.withAlpha(80),
                                        blurRadius: 6,
                                      ),
                                    ]
                                  : null,
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Opacity(
                                opacity: done ? 1.0 : 0.2,
                                child: Image.asset(
                                  'assets/icon_client.png',
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  );
                },
              ),
            ],
          ],
        ),
        actions: [
          if (!kIsWeb)
            _tonalButton(Icons.local_fire_department_rounded, AppL.shareStreak, Colors.orange, () {
              Navigator.pop(c);
              _shareStreakFromHome(context, myRoutine);
            }, height: 40),
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('OK', style: TextStyle(color: Colors.orange)),
          ),
        ],
      ),
    );
  }

  Widget _trainPageButton(IconData icon, String label, VoidCallback onTap, Color accent) => Expanded(
        child: OutlinedButton.icon(
          onPressed: onTap,
          icon: Icon(icon, size: 18),
          label: Text(label, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          style: OutlinedButton.styleFrom(
            foregroundColor: accent,
            side: BorderSide(color: accent.withAlpha(100)),
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
          ),
        ),
      );

  // ponytail: senza server si condivide la scheda (l'amico la apre e fate lo stesso allenamento) e si invita;
  // sfida e allenamento dal vivo aspettano il backend (vault: Allenarsi con un amico)
  void _allenatiConAmico() {
    final dark = _isDarkCtx(context);
    final accent = appAccentNotifier.value;
    Widget row(BuildContext c, IconData icon, String title, String sub, VoidCallback onTap) => ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          leading: Icon(icon, color: accent),
          title: Text(title, style: TextStyle(fontWeight: FontWeight.w600, color: dark ? Colors.white : Colors.black87)),
          subtitle: Text(sub, style: TextStyle(fontSize: 12, color: dark ? Colors.white54 : Colors.black54)),
          onTap: () {
            Navigator.pop(c);
            onTap();
          },
        );
    showModalBottomSheet(
      context: context,
      backgroundColor: dark ? const Color(0xFF1C1C1E) : Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(AppL.trainWithFriend, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: accent)),
              const SizedBox(height: 8),
              row(c, Icons.share_rounded, AppL.shareMySchedule, AppL.shareMyScheduleSub,
                  () => condividiScheda(context, myRoutine)),
              row(c, Icons.person_add_alt_1_rounded, AppL.inviteFriend, AppL.inviteFriendSub, invitaAmico),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTrainPage() {
    final Color accent = appAccentNotifier.value;
    if (myRoutine.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _CoachDice.sotto('ciao', AppL.coachFirstPlan, height: scala.min(260, MediaQuery.sizeOf(context).height * 0.32)),
            const SizedBox(height: 16),
            // avvio rapido: un programma pronto (o una scheda ricevuta) e subito ad allenarsi
            _TapHere(on: true, dito: true, child: ElevatedButton.icon(
              onPressed: () => _apriCostruttoreScheda(modelli: true),
              icon: const Icon(Icons.bolt_rounded, size: 20),
              label: Text(AppL.readyMadeOrImport),
              style: ElevatedButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              ),
            )),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => _apriCostruttoreScheda(guidata: true),
              icon: const Icon(Icons.add_circle_outline, size: 18),
              label: Text(AppL.createSchedule.toUpperCase()),
              style: OutlinedButton.styleFrom(
                foregroundColor: accent,
                side: BorderSide(color: accent.withAlpha(120)),
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              ),
            ),
          ],
        ),
      );
    }
    final suggestedName = _suggestedWorkoutName();
    return CustomScrollView(
      slivers: [
        // ponytail: le card si dividono l'altezza sotto l'intestazione e riempiono la pagina; sotto il minimo scorrono
        SliverLayoutBuilder(
          builder: (ctx, sc) {
            final n = myRoutine.length;
            // Fold aperto: due giorni per riga, così le GIF restano grandi
            final cols = sc.crossAxisExtent >= 600 && n > 1 ? 2 : 1;
            final righe = (n / cols).ceil();
            final free = sc.viewportMainAxisExtent - sc.precedingScrollExtent - 112 - (righe - 1) * 10;
            final h = (free / righe).clamp(MediaQuery.textScalerOf(ctx).scale(100) + 24, 360.0);
            return SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (_, i) => Padding(
                    padding: EdgeInsets.only(bottom: i == righe - 1 ? 0 : 10),
                    child: Row(
                      children: [
                        for (int k = i * cols; k < scala.min(n, (i + 1) * cols); k++) ...[
                          if (k > i * cols) const SizedBox(width: 10),
                          Expanded(child: _trainDayCard(myRoutine[k], h, suggestedName, accent, menuIndex: k)),
                        ],
                      ],
                    ),
                  ),
                  childCount: righe,
                ),
              ),
            );
          },
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          sliver: SliverToBoxAdapter(
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _trainPageButton(Icons.edit_note_rounded, AppL.editOrCreate, _apriCostruttoreScheda, accent),
                  const SizedBox(width: 10),
                  _trainPageButton(Icons.group_rounded, AppL.trainWithFriend, _allenatiConAmico, accent),
                ],
              ),
            ),
          ),
        ),
        const SliverFillRemaining(hasScrollBody: false, child: SizedBox.shrink()),
        SliverToBoxAdapter(child: _buildTrainPageNativeAd()),
      ],
    );
  }

  // ponytail: card di Allenati ad altezza h (calcolata per riempire la pagina): muscoli + miniature esercizi
  /// [menuIndex] (pagina Scheda): tocco = pagina del giorno, play = avvia, ⋮ = azioni del giorno.
  /// Senza (card di oggi in home): tutta la card avvia.
  Widget _trainDayCard(WorkoutDay d, double h, String? suggestedName, Color accent, {int? menuIndex}) {
    // Allenamento interrotto: la sua card riprende da dove eri rimasto (pressione lunga per scartarlo).
    final paused = _resumeDay?.dayName == d.dayName;
    final label = paused ? '${AppL.resumeWorkoutYes} · $_resumeDone/${d.exercises.length}' : _lastTrainedLabel(d);
    final isToday = paused || label == AppL.today;
    final isSuggested = _resumeDay != null ? paused : d.dayName == suggestedName;
    final dark = _isDarkCtx(context);
    final muted = dark ? Colors.white60 : Colors.black54;
    final mus = (h * 0.4).clamp(44.0, MediaQuery.textScalerOf(context).scale(1) > 1.15 ? 52.0 : 72.0);
    // sfondo bianco come le GIF: il riquadro è pieno anche se è più largo che alto
    Widget tile(ExerciseConfig e, double w, double hh, {String? more}) {
      final gif = exerciseGifPath(e.name, e.gifFilename);
      final lato = scala.min(w, hh);
      return Container(
        width: w,
        height: hh,
        clipBehavior: Clip.antiAlias,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: more != null ? (dark ? const Color(0xFF1C1C1E) : const Color(0xFFF4F4F6)) : Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: dark || more != null ? null : Border.all(color: Colors.black12),
        ),
        child: more != null
            ? Text(more, style: TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w700))
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: gif == null
                        ? Icon(Icons.fitness_center_rounded, size: lato * 0.45, color: Colors.black38)
                        : Image.asset(gif, width: lato, height: hh, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                  ),
                  if (w - lato >= 84)
                    SizedBox(
                      width: w - lato - 2,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          localizedExerciseName(e.name),
                          maxLines: scala.max(1, hh ~/ MediaQuery.textScalerOf(context).scale(17)),
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.black87, fontSize: 12, fontWeight: FontWeight.w700, height: 1.2),
                        ),
                      ),
                    ),
                ],
              ),
      );
    }

    void avvia() => paused ? _startWorkout(d, resume: true) : _mostraAdEAvviaAllenamento(d);
    return GestureDetector(
      onTap: menuIndex != null ? () => _showWorkoutProgress(d) : avvia,
      onLongPress: paused ? _discardResume : (menuIndex != null ? () => _showDayActions(menuIndex) : null),
      child: Container(
        height: h,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF111113) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSuggested ? accent.withAlpha(120) : (dark ? Colors.white.withAlpha(15) : Colors.black12),
            width: isSuggested ? 1.5 : 1,
          ),
          boxShadow: isSuggested ? [BoxShadow(color: accent.withAlpha(40), blurRadius: 16)] : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (d.muscleImage != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.asset(
                      muscleAssetPath(d.muscleImage),
                      width: mus,
                      height: mus,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => SizedBox(width: mus, height: mus),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d.dayName.toUpperCase(),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 2,
                        style: TextStyle(
                          color: isSuggested ? accent : (dark ? Colors.white : Colors.black87),
                          fontSize: 16,
                          height: 1.15,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(paused ? Icons.pause_circle_rounded : isToday ? Icons.check_circle : Icons.history, size: 12, color: isToday ? accent : muted),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              label,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                              style: TextStyle(color: isToday ? accent : muted, fontSize: 11, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (menuIndex != null)
                  IconButton(
                    tooltip: AppL.optionsLabel,
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _showDayActions(menuIndex),
                    icon: Icon(Icons.more_vert_rounded, color: muted),
                  )
                else
                  const SizedBox(width: 8),
                _CoachMira(
                  isSuggested || menuIndex == null ? 'play' : null,
                  radius: 22,
                  child: GestureDetector(
                    onTap: avvia,
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: isSuggested ? accent : accent.withAlpha(30),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.play_arrow_rounded, size: 26, color: isSuggested ? Colors.black : accent),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: LayoutBuilder(
                builder: (_, c) {
                  final ex = d.exercises;
                  if (ex.isEmpty || c.maxHeight < 28) return const SizedBox.shrink();
                  const gap = 6.0;
                  final (righe, vis) = grigliaGif(ex.length, c.maxWidth, c.maxHeight, gap);
                  final hh = (c.maxHeight - gap * (righe - 1)) / righe;
                  return Column(
                    children: [
                      for (int q = 0, da = 0; q < righe; q++) ...[
                        if (q > 0) const SizedBox(height: gap),
                        () {
                          final k = vis ~/ righe + (q < vis % righe ? 1 : 0); // le righe si dividono gli esercizi
                          final w = (c.maxWidth - gap * (k - 1)) / k;
                          final primo = da;
                          da += k;
                          return Row(
                            children: [
                              for (int i = primo; i < primo + k; i++) ...[
                                if (i > primo) const SizedBox(width: gap),
                                tile(ex[i], w, hh, more: vis < ex.length && i == vis - 1 ? '+${ex.length - vis + 1}' : null),
                              ],
                            ],
                          );
                        }(),
                      ],
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _saveMyRoutine() async {
    final prefs = await SharedPreferences.getInstance();
    await saveRoutineKeepingHistory(prefs, jsonEncode(myRoutine.map((d) => d.toJson()).toList()));
  }

  /// Pressione lunga su un giorno di La mia scheda: rinomina (lo storico segue) o sposta.
  void _showDayActions(int i) {
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Row(children: [
                if (myRoutine[i].muscleImage != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.asset(muscleAssetPath(myRoutine[i].muscleImage), width: 48, height: 48, fit: BoxFit.cover),
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(
                      localizeMixedLabel(myRoutine[i].dayName),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                    Text(
                      '${myRoutine[i].exercises.length} ${AppL.exercises.toLowerCase()}',
                      style: TextStyle(color: _isDarkCtx(context) ? Colors.white60 : Colors.black54, fontSize: 12),
                    ),
                  ]),
                ),
              ]),
            ),
            const Divider(height: 1),
            ListTile(
              leading: Icon(Icons.play_arrow_rounded, color: appAccentNotifier.value),
              title: Text(AppL.startWorkout, style: const TextStyle(fontWeight: FontWeight.w700)),
              onTap: () {
                Navigator.pop(c);
                _mostraAdEAvviaAllenamento(myRoutine[i]);
              },
            ),
            ListTile(
              leading: const Icon(Icons.insights_rounded),
              title: Text('${AppL.exercises} · ${AppL.progress}'),
              onTap: () {
                Navigator.pop(c);
                _showWorkoutProgress(myRoutine[i]);
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_note_rounded),
              title: Text(AppL.editOrCreate),
              onTap: () {
                Navigator.pop(c);
                _apriCostruttoreScheda();
              },
            ),
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: Text(AppL.changeImage),
              onTap: () async {
                Navigator.pop(c);
                if (await pickMuscleImage(context, myRoutine[i])) {
                  await _saveMyRoutine();
                  _loadData();
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_rounded),
              title: Text(AppL.renameSession),
              onTap: () {
                Navigator.pop(c);
                _renameSession(i);
              },
            ),
            if (i > 0)
              ListTile(
                leading: const Icon(Icons.arrow_upward_rounded),
                title: Text(AppL.moveUp),
                onTap: () {
                  Navigator.pop(c);
                  _moveDay(i, -1);
                },
              ),
            if (i < myRoutine.length - 1)
              ListTile(
                leading: const Icon(Icons.arrow_downward_rounded),
                title: Text(AppL.moveDown),
                onTap: () {
                  Navigator.pop(c);
                  _moveDay(i, 1);
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _moveDay(int i, int d) async {
    setState(() => myRoutine.insert(i + d, myRoutine.removeAt(i)));
    await _saveMyRoutine();
    _loadData();
  }

  void _renameSession(int idx) async {
    final ctrl = TextEditingController(text: myRoutine[idx].dayName);
    final accent = appAccentNotifier.value;
    final result = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
        title: Text(
          AppL.renameSession,
          style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
          decoration: InputDecoration(
            enabledBorder: OutlineInputBorder(
              borderSide: BorderSide(color: accent.withAlpha(100)),
            ),
            focusedBorder: OutlineInputBorder(
              borderSide: BorderSide(color: accent),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(AppL.cancel),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, ctrl.text.trim()),
            style: ElevatedButton.styleFrom(backgroundColor: accent),
            child: Text(AppL.save, style: const TextStyle(color: Colors.black)),
          ),
        ],
      ),
    );
    // Nome già usato da un altro giorno: lo storico dei due si mescolerebbe.
    if (result != null && result.isNotEmpty && !myRoutine.any((d) => d.dayName == result)) {
      setState(() => myRoutine[idx].dayName = result);
      await _saveMyRoutine();
      _loadData();
    }
  }
}

// --- COSTRUTTORE SCHEDA AUTONOMO ---
class ScheduleBuilderScreen extends StatefulWidget {
  const ScheduleBuilderScreen({super.key, this.importText, this.modelli = false, this.guidata = false, this.editDay, this.editEx});
  /// Parte subito la creazione guidata (scheda vuota: «Crea scheda»).
  final bool guidata;
  /// Apre subito l'editor di quell'esercizio e, chiuso l'editor, torna indietro (modifica dalla pagina del giorno).
  final int? editDay, editEx;
  /// Testo di una scheda .workout aperta da fuori (Apri con / condividi): propone subito l'import.
  final String? importText;
  /// Apre subito i modelli pronti (avvio rapido dalla scheda vuota).
  final bool modelli;
  @override
  State<ScheduleBuilderScreen> createState() => _ScheduleBuilderScreenState();
}

class _ScheduleBuilderScreenState extends State<ScheduleBuilderScreen>
    with SingleTickerProviderStateMixin {
  List<WorkoutDay> _days = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadExisting();
  }

  Future<void> _loadExisting() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('client_routine') ?? '[]';
    try {
      final list = jsonDecode(raw) as List;
      _days = list
          .map((e) => WorkoutDay.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      _days = [];
    }
    if (mounted) setState(() => _loading = false);
    if (mounted && widget.importText != null) _importaScheda(widget.importText!);
    if (mounted && widget.modelli) _mostraTemplateDialog();
    if (mounted && widget.guidata && _days.isEmpty) _creaSchedaGuidata();
    final ed = widget.editDay, ee = widget.editEx;
    if (mounted && ed != null && ee != null && ed < _days.length && ee < _days[ed].exercises.length) {
      _aggiungiEsercizio(ed, editIdx: ee).then((_) {
        if (mounted) Navigator.pop(context);
      });
    }
  }

  /// Esercizio dal catalogo con valori di partenza (3x10, 90 s): si cambiano toccandolo.
  /// [p] = serie, reps, recupero, pausa (da _chiediParametri).
  ExerciseConfig _esercizioBase(ExerciseInfo e, [(int, int, int, int) p = (3, 10, 90, 120)]) => e.category == 'cardio'
      ? ExerciseConfig(name: e.name, gifFilename: e.gifFilename, targetSets: 1, repsList: [1], recoveryTime: 60, cardioSeconds: 300)
      : ExerciseConfig(
          name: e.name,
          gifFilename: e.gifFilename,
          targetSets: p.$1,
          repsList: List.filled(p.$1, p.$2),
          recoveryTime: p.$3,
          interExercisePause: p.$4,
        );

  /// Serie, reps, recupero e pausa per gli esercizi appena scelti (gli stessi per tutti; si cambiano uno per uno dopo).
  /// Chiuso senza «Aggiungi» = i valori mostrati, la scelta fatta nel catalogo non si perde.
  Future<(int, int, int, int)> _chiediParametri(List<ExerciseInfo> list) async {
    final v = [3, 10, 90, 120];
    const step = [1, 1, 15, 15], lo = [1, 1, 0, 0], hi = [10, 50, 600, 900];
    final labels = [AppL.sets, AppL.reps, AppL.recovery, AppL.pause];
    final dark = _isDarkCtx(context);
    final accent = appAccentNotifier.value;
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          backgroundColor: dark ? const Color(0xFF1C1C1E) : Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            list.map((e) => localizedExerciseName(e.name)).join(', '),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 16, color: dark ? Colors.white : Colors.black87),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 4; i++)
                Row(
                  children: [
                    Expanded(child: Text(labels[i], style: TextStyle(color: dark ? Colors.white70 : Colors.black87))),
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline_rounded),
                      color: accent,
                      onPressed: v[i] > lo[i] ? () => setS(() => v[i] -= step[i]) : null,
                    ),
                    SizedBox(
                      width: 44,
                      child: Text('${v[i]}',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: dark ? Colors.white : Colors.black87)),
                    ),
                    IconButton(
                      icon: const Icon(Icons.add_circle_outline_rounded),
                      color: accent,
                      onPressed: v[i] < hi[i] ? () => setS(() => v[i] += step[i]) : null,
                    ),
                  ],
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(AppL.add, style: TextStyle(color: accent, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
    return (v[0], v[1], v[2], v[3]);
  }

  /// «Aggiungi esercizi» del giorno: subito il catalogo a selezione multipla (il modulo completo con «Personalizzato»).
  void _aggiungiDalCatalogo(int dayIdx, {String? title, String? categoria, VoidCallback? poi}) {
    _apriArchivioEsercizi(
      context,
      setState,
      (_) {},
      title: title ?? AppL.chooseExercises,
      initialCategory: categoria ?? (_days[dayIdx].bodyParts.isNotEmpty ? _days[dayIdx].bodyParts.first : null),
      onCustom: () => _aggiungiEsercizio(dayIdx),
      onSelectMany: (list) async {
        final p = list.every((e) => e.category == 'cardio') ? null : await _chiediParametri(list);
        if (!mounted) return;
        setState(() => _days[dayIdx].exercises.addAll(list.map((e) => p == null ? _esercizioBase(e) : _esercizioBase(e, p))));
        _save();
        poi?.call();
      },
    );
  }

  /// Creazione guidata: quanti giorni → giorni con nome pronto → per ogni giorno il catalogo già sul muscolo giusto.
  Future<void> _creaSchedaGuidata() async {
    final p = bodyPartName;
    final splits = <int, List<(String, String?)>>{
      1: [('Full body', null)],
      2: [(AppL.upperBody, 'petto'), (p('gambe'), 'gambe')],
      3: [('Push', 'petto'), ('Pull', 'dorso'), (p('gambe'), 'gambe')],
      4: [('Push', 'petto'), ('Pull', 'dorso'), (p('gambe'), 'gambe'), (p('spalle'), 'spalle')],
      5: [(p('petto'), 'petto'), (p('dorso'), 'dorso'), (p('gambe'), 'gambe'), (p('spalle'), 'spalle'), (p('braccia'), 'braccia')],
      6: [('Push A', 'petto'), ('Pull A', 'dorso'), ('${p('gambe')} A', 'gambe'), ('Push B', 'petto'), ('Pull B', 'dorso'), ('${p('gambe')} B', 'gambe')],
    };
    final accent = appAccentNotifier.value;
    final n = await showDialog<int>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(AppL.howManyDaysPerWeek),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final e in splits.entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: accent,
                  child: Text('${e.key}', style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w900)),
                ),
                title: Text(e.value.map((d) => d.$1).join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.pop(c, e.key),
              ),
          ],
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(AppL.cancel))],
      ),
    );
    if (n == null || !mounted) return;
    final plan = splits[n]!;
    final first = _days.length;
    setState(() => _days.addAll([for (final d in plan) WorkoutDay(dayName: d.$1, exercises: [])]));
    await _save();
    void passo(int i) {
      if (!mounted) return;
      if (i >= plan.length) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 6),
          content: Text(AppL.scheduleReadyHint),
        ));
        return;
      }
      _aggiungiDalCatalogo(
        first + i,
        title: '${AppL.day} ${i + 1}/${plan.length} · ${plan[i].$1}',
        categoria: plan[i].$2,
        poi: () => passo(i + 1),
      );
    }
    passo(0);
  }

  int _nuovoGruppo(List<ExerciseConfig> ex) => ex.fold(0, (m, e) => scala.max(m, e.supersetGroup)) + 1;

  /// Collega l'esercizio i al successivo (stesso gruppo: 2 = superserie, 3+ = circuito) o, se già collegati, li separa.
  void _collega(int dayIdx, int i) {
    final ex = _days[dayIdx].exercises;
    final a = ex[i], b = ex[i + 1];
    setState(() {
      if (a.supersetGroup > 0 && a.supersetGroup == b.supersetGroup) {
        final g = a.supersetGroup, g2 = _nuovoGruppo(ex);
        for (int k = i + 1; k < ex.length && ex[k].supersetGroup == g; k++) {
          ex[k].supersetGroup = g2;
        }
        for (final x in [g, g2]) {
          final m = ex.where((e) => e.supersetGroup == x).toList();
          if (m.length < 2) {
            for (final e in m) {
              e.supersetGroup = 0;
            }
          }
        }
      } else {
        final g = a.supersetGroup > 0 ? a.supersetGroup : (b.supersetGroup > 0 ? b.supersetGroup : _nuovoGruppo(ex));
        final old = b.supersetGroup;
        if (old > 0 && old != g) {
          for (final e in ex) {
            if (e.supersetGroup == old) e.supersetGroup = g;
          }
        }
        a.supersetGroup = g;
        b.supersetGroup = g;
      }
    });
    _save();
  }

  /// Tra due esercizi del costruttore: «Collega» li mette in superserie; collegati mostra il gruppo e «Scollega».
  Widget _collegaRow(int dayIdx, int i) {
    final ex = _days[dayIdx].exercises;
    final g = ex[i].supersetGroup;
    final linked = g > 0 && g == ex[i + 1].supersetGroup;
    final size = linked ? ex.where((e) => e.supersetGroup == g).length : 0;
    final muted = _isDarkCtx(context) ? Colors.white60 : Colors.black54;
    return Padding(
      padding: const EdgeInsets.only(left: 16),
      child: Row(
        children: [
          Flexible(
            child: TextButton.icon(
            onPressed: () => _collega(dayIdx, i),
            style: TextButton.styleFrom(
              foregroundColor: linked ? Colors.deepPurpleAccent : muted,
              visualDensity: VisualDensity.compact,
            ),
            icon: Icon(linked ? Icons.link_rounded : Icons.add_link_rounded, size: 18),
            label: Text(
              linked
                  ? '${size > 2 ? AppL.circuitUpper : AppL.supersetPrefix} · ${AppL.unlinkLabel}'
                  : AppL.linkAsSuperset,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, fontWeight: linked ? FontWeight.w800 : FontWeight.w500),
            ),
          ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            color: muted,
            icon: const Icon(Icons.help_outline_rounded),
            onPressed: _spiegaSuperserie,
          ),
        ],
      ),
    );
  }

  void _spiegaSuperserie() {
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(AppL.supersetsAndCircuits),
        content: Text(AppL.supersetsAndCircuitsBody),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
      ),
    );
  }


  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await saveRoutineKeepingHistory(prefs, jsonEncode(_days.map((d) => d.toJson()).toList()));
  }

  /// Nuovo giorno: solo il nome (immagine e muscoli vengono dagli esercizi, autoMuscleImage), poi subito il catalogo.
  Future<void> _aggiungiGiorno() async {
    final nameCtrl = TextEditingController();
    final dark = _isDarkCtx(context);
    final accent = appAccentNotifier.value;
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: dark ? const Color(0xFF1C1C1E) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(AppL.workoutNameStep, style: TextStyle(color: dark ? Colors.white : Colors.black87)),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          style: TextStyle(color: dark ? Colors.white : Colors.black87),
          decoration: InputDecoration(
            hintText: 'Es. Push, Petto & Tricipiti…',
            hintStyle: TextStyle(color: dark ? Colors.white38 : Colors.black38, fontSize: 13),
            enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: dark ? Colors.white24 : Colors.black26)),
            focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: accent)),
          ),
          onSubmitted: (v) => Navigator.pop(c, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(AppL.cancel, style: TextStyle(color: dark ? Colors.white54 : Colors.black54)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, nameCtrl.text.trim()),
            child: Text(AppL.add, style: TextStyle(color: accent, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    setState(() => _days.add(WorkoutDay(dayName: name, exercises: [])));
    _save();
    _aggiungiDalCatalogo(_days.length - 1);
  }

  void _eliminaGiorno(int idx) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
        title: Text(
          AppL.deleteDay,
          style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppL.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              AppL.delete,
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _days.removeAt(idx));
    _save();
  }

  // ponytail: niente wiggle (ruotava ogni riga a ogni frame e ricostruiva lo
  // schermo a inizio/fine drag): si solleva solo l'elemento trascinato.
  Widget _dragProxy(Widget child, int index, Animation<double> anim) {
    final bg = _isDarkCtx(context) ? const Color(0xFF2A2A2E) : Colors.white;
    return AnimatedBuilder(
      animation: anim,
      child: child,
      builder: (_, c) {
        final t = Curves.easeOut.transform(anim.value);
        return Transform.scale(
          scale: 1 + 0.03 * t,
          child: Material(
            color: bg,
            elevation: 10 * t,
            shadowColor: Colors.black54,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: c,
          ),
        );
      },
    );
  }

  /// Giorno di template/scheda coach → WorkoutDay con nomi esercizio normalizzati sul catalogo.

  Future<void> _importaSchedaDaFile() async {
    try {
      final res = await FilePicker.platform.pickFiles(withData: true);
      final bytes = res?.files.single.bytes;
      if (bytes == null) return;
      _importaScheda(utf8.decode(bytes, allowMalformed: true));
    } catch (_) {
      _importaScheda('');
    }
  }

  Future<void> _importaSchedaDaAppunti() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    _importaScheda(data?.text ?? '');
  }

  /// Scheda creata con GymCoach: chiede se sostituire la scheda attuale o aggiungerne i giorni.
  /// Lo storico resta intatto (è indicizzato per nome esercizio, non per scheda).
  /// Scheda del coach con collegamento: chiede il consenso una volta per coach/cliente.
  Future<void> _chiediCollegamentoCoach(Map<String, String> link) async {
    final cur = await coachLinkSaved();
    if (cur != null && cur['repo'] == link['repo'] && cur['id'] == link['id']) {
      if (cur['token'] != link['token']) await coachLinkSave(link); // token rinnovato dal coach
      return;
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(AppL.coachLinkTitle, style: const TextStyle(fontSize: 17)),
        content: Text(AppL.coachLinkBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(AppL.coachLinkNo)),
          ElevatedButton(
            onPressed: () => Navigator.pop(c, true),
            style: ElevatedButton.styleFrom(backgroundColor: appAccentNotifier.value, foregroundColor: Colors.black),
            child: Text(AppL.coachLinkYes),
          ),
        ],
      ),
    );
    if (ok == true) await coachLinkSave(link);
  }

  void _importaScheda(String text) {
    final List<dynamic> days;
    try {
      days = parseSchedaCoach(text);
    } catch (_) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppL.invalidWorkoutSchedule,
          ),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    final accent = appAccentNotifier.value;
    final dark = _isDarkCtx(context);
    Future<void> applica(bool sostituisci) async {
      Navigator.pop(context);
      setState(() {
        if (sostituisci) _days = [];
        _days.addAll(days.map(dayFromTemplate));
      });
      await _save();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppL.scheduleLoaded),
          backgroundColor: Colors.green.shade700,
        ),
      );
      final link = coachLinkDaScheda(text);
      if (link != null) await _chiediCollegamentoCoach(link);
    }

    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: dark ? const Color(0xFF1C1C1E) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          AppL.loadCoachScheduleTitle,
          style: TextStyle(color: dark ? Colors.white : Colors.black87, fontSize: 16),
        ),
        content: Text(
          AppL.sessionsCountPrefix(days.length) +
              days.map((d) => localizeMixedLabel('${d['dayName'] ?? ''}')).join(', ') +
              (_days.isEmpty
                  ? ''
                  : AppL.replaceOrAddSchedulePrompt),
          style: TextStyle(color: dark ? Colors.white54 : Colors.black54, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(
              AppL.cancel,
              style: TextStyle(color: dark ? Colors.white60 : Colors.black54),
            ),
          ),
          if (_days.isNotEmpty)
            TextButton(
              onPressed: () => applica(false),
              child: Text(AppL.add, style: TextStyle(color: accent)),
            ),
          ElevatedButton(
            onPressed: () => applica(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.black,
            ),
            child: Text(_days.isEmpty ? AppL.load : AppL.replaceBtn),
          ),
        ],
      ),
    );
  }

  void _mostraTemplateDialog() {
    final accent = appAccentNotifier.value;
    final it = AppL.lang == 'it';
    // giorni contati una volta: i modelli GYM1 vanno decompressi
    final all = [for (final t in kAllWorkoutTemplates) {...t, 'nDays': _templateDays(t).length}];
    bool fits(Map<String, dynamic> t, int? lv, int? days, bool? split, bool? mono) =>
        (lv == null || t['level'] == lv) &&
        (days == null || t['nDays'] == days) &&
        (split == null || t['split'] == split) &&
        (mono == null || t['mono'] == mono);
    int? fLv, fDays;
    bool? fSplit, fMono;
    showModalBottomSheet(
      context: context,
      backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (c) => StatefulBuilder(builder: (c, setS) {
        final list = all.where((t) => fits(t, fLv, fDays, fSplit, fMono)).toList();
        // ripremere il chip scelto toglie il filtro; un chip che non darebbe nessuna scheda (es. full body
        // monofrequenza) è spento
        Widget chips<T>(List<(T, String)> opts, T? sel, void Function(T?) set, bool Function(T) ok) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final o in opts)
                  Padding(
                    padding: const EdgeInsets.only(right: 6, bottom: 6),
                    child: ChoiceChip(
                      label: Text(o.$2),
                      selected: sel == o.$1,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      selectedColor: accent.withAlpha(50),
                      onSelected: sel == o.$1 || ok(o.$1) ? (_) => setS(() => set(sel == o.$1 ? null : o.$1)) : null,
                    ),
                  ),
              ]),
            );
        return Container(
          padding: EdgeInsets.fromLTRB(24, 24, 24, 12 + _bottomNavInset(c)),
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(c).size.height * 0.85,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    AppL.templateChoose,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: accent,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: Icon(Icons.close, color: _isDarkCtx(context) ? Colors.white60 : Colors.black54),
                    onPressed: () => Navigator.pop(c),
                  ),
                ],
              ),
              Text(
                AppL.templateDesc,
                style: TextStyle(color: _isDarkCtx(context) ? Colors.white60 : Colors.black54, fontSize: 12),
              ),
              const SizedBox(height: 16),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final opt in [
                      (Icons.file_open_rounded, AppL.openWorkoutFile, _importaSchedaDaFile),
                      (Icons.content_paste_rounded, AppL.pasteCopiedSchedule, _importaSchedaDaAppunti),
                    ])
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        leading: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: accent.withAlpha(20),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: accent.withAlpha(60)),
                          ),
                          child: Icon(opt.$1, color: accent),
                        ),
                        title: Text(
                          opt.$2,
                          overflow: TextOverflow.ellipsis,
                          maxLines: 2,
                          style: TextStyle(
                            color: _isDarkCtx(context) ? Colors.white : Colors.black87,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onTap: () {
                          Navigator.pop(c);
                          opt.$3();
                        },
                      ),
                    const Divider(),
                    chips([(0, it ? 'Principiante' : 'Beginner'), (1, it ? 'Intermedio' : 'Intermediate'), (2, it ? 'Avanzato' : 'Advanced')], fLv, (v) => fLv = v,
                        (v) => all.any((t) => fits(t, v, fDays, fSplit, fMono))),
                    chips([for (final d in [2, 3, 4, 5]) (d, it ? '$d giorni' : '$d days')], fDays, (v) => fDays = v,
                        (v) => all.any((t) => fits(t, fLv, v, fSplit, fMono))),
                    chips([(false, 'Full body'), (true, 'Split')], fSplit, (v) => fSplit = v,
                        (v) => all.any((t) => fits(t, fLv, fDays, v, fMono))),
                    chips([(false, it ? 'Multifrequenza' : 'Multi-frequency'), (true, it ? 'Monofrequenza' : 'Once a week')], fMono, (v) => fMono = v,
                        (v) => all.any((t) => fits(t, fLv, fDays, fSplit, v))),
                    if (list.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text(
                          it ? 'Nessuna scheda con questi filtri' : 'No plan matches these filters',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _isDarkCtx(context) ? Colors.white60 : Colors.black54),
                        ),
                      ),
                    ...list.map(
                    (t) => ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      leading: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: accent.withAlpha(20),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: accent.withAlpha(60)),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          t['author'] == true
                              ? Icons.star_rounded
                              : switch (t['level']) {
                                  0 => Icons.signal_cellular_alt_1_bar_rounded,
                                  1 => Icons.signal_cellular_alt_2_bar_rounded,
                                  2 => Icons.signal_cellular_alt_rounded,
                                  _ => Icons.fitness_center_rounded,
                                },
                          color: accent,
                        ),
                      ),
                      title: Text(
                        localizeMixedLabel(t['name'] as String),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: TextStyle(
                          color: _isDarkCtx(context) ? Colors.white : Colors.black87,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        [
                          if ((t['levelName'] as String?)?.isNotEmpty ?? false)
                            '${t['levelName']} · ${t['mono'] == true ? (it ? 'monofrequenza' : 'once a week') : (it ? 'multifrequenza' : 'multi-frequency')}',
                          t['desc'] as String,
                        ].join('\n'),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: _isDarkCtx(context) ? Colors.white60 : Colors.black54, fontSize: 12),
                      ),
                      trailing: Icon(
                        Icons.arrow_forward_ios,
                        size: 14,
                        color: _isDarkCtx(context) ? Colors.white24 : Colors.black26,
                      ),
                      onTap: () {
                        Navigator.pop(c);
                        _confermaCaricaTemplate(t);
                      },
                    ),
                  ),
                  ],
                ),
              ),
            ],
          ),
        );
      }),
    );
  }

  void _confermaCaricaTemplate(Map<String, dynamic> template) {
    final accent = appAccentNotifier.value;
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          '"${localizeMixedLabel(template['name'] as String)}"?',
          style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87, fontSize: 16),
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final k in ['desc', 'info'])
                if ((template[k] as String?)?.isNotEmpty ?? false)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(template[k] as String,
                        style: TextStyle(color: _isDarkCtx(context) ? Colors.white70 : Colors.black87, fontSize: 13, height: 1.35)),
                  ),
              for (final d in _templateDays(template).cast<Map>()) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 2),
                  child: Text(localizeMixedLabel('${d['dayName'] ?? ''}'),
                      style: TextStyle(color: accent, fontWeight: FontWeight.w700, fontSize: 13)),
                ),
                // GIF di ogni esercizio: chi inizia capisce che allenamento sta scegliendo
                for (final e in ((d['exercises'] as List?) ?? const []).cast<Map>())
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          width: 56,
                          height: 56,
                          color: Colors.white,
                          child: switch (exerciseGifPath('${e['name']}', e['gifFilename'] as String?)) {
                            final g? => Image.asset(g, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                            null => const Icon(Icons.fitness_center_rounded, color: Colors.black26),
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(
                            localizedExerciseName('${e['name']}'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87, fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                          Text(
                            '${e['targetSets']}×${{...(e['repsList'] as List? ?? const [])}.join('/')}',
                            style: TextStyle(color: _isDarkCtx(context) ? Colors.white54 : Colors.black54, fontSize: 12),
                          ),
                        ]),
                      ),
                    ]),
                  ),
              ],
              const SizedBox(height: 12),
              Text(
                AppL.templateAddSessionsInfo(_templateDays(template).length),
                style: TextStyle(color: _isDarkCtx(context) ? Colors.white60 : Colors.black54, fontSize: 12),
              ),
            ],
          ),
        ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(
              AppL.cancel,
              style: TextStyle(color: _isDarkCtx(context) ? Colors.white60 : Colors.black54),
            ),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(c);
              setState(() {
                _days.addAll(_templateDays(template).map(dayFromTemplate));
              });
              await _save();
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      AppL.templateLoadedMsg(localizeMixedLabel(template['name'] as String)),
                    ),
                    backgroundColor: Colors.amber.shade800,
                    duration: const Duration(seconds: 3),
                  ),
                );
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.black,
            ),
            child: Text(AppL.load),
          ),
        ],
      ),
    );
  }

  /// Form unico per aggiungere ([editIdx] null) o modificare un esercizio.
  Future<void> _aggiungiEsercizio(int dayIdx, {int? editIdx}) {
    final accent = appAccentNotifier.value;
    final orig = editIdx == null ? null : _days[dayIdx].exercises[editIdx];
    final nameCtrl = TextEditingController(text: orig?.name ?? '');
    final setsCtrl = TextEditingController(text: '${orig?.targetSets ?? 3}');
    final recoveryCtrl = TextEditingController(text: '${orig?.recoveryTime ?? 90}');
    final pausaCtrl = TextEditingController(text: '${orig?.interExercisePause ?? 120}');
    final noteCtrl = TextEditingController(text: orig?.notePT ?? '');
    final cardioCtrl = TextEditingController(
      text: '${orig != null && orig.cardioSeconds > 0 ? orig.cardioSeconds : 300}',
    );
    bool isCardioMode = orig != null &&
        (orig.isCardio || resolveExerciseInfo(orig.name)?.category == 'cardio');
    int supersetGroup = orig?.supersetGroup ?? 0;
    // nuovo esercizio in un giorno vuoto: avvicinamento acceso (di base solo sul primo)
    bool warmup = orig?.warmup ?? _days[dayIdx].exercises.isEmpty;

    int currentSets = orig?.targetSets ?? 3;
    List<TextEditingController> repsCtrls = [
      for (int i = 0; i < currentSets; i++)
        TextEditingController(
          text: '${orig == null || orig.repsList.isEmpty ? 10 : orig.repsList[scala.min(i, orig.repsList.length - 1)]}',
        ),
    ];
    ExerciseInfo? selectedExInfo =
        orig?.gifFilename != null ? findByGifSlug(orig!.gifFilename!) : null;
    List<ExerciseInfo> suggestions = [];

    ExerciseConfig buildEx(String name, String? gif) => ExerciseConfig(
      name: name,
      targetSets: isCardioMode ? 1 : (int.tryParse(setsCtrl.text) ?? 3).clamp(1, 20),
      repsList: isCardioMode ? [1] : repsCtrls.map((c) => int.tryParse(c.text) ?? 10).toList(),
      recoveryTime: int.tryParse(recoveryCtrl.text) ?? 90,
      interExercisePause: int.tryParse(pausaCtrl.text) ?? 120,
      notePT: noteCtrl.text.trim(),
      noteCliente: orig?.noteCliente ?? '',
      supersetGroup: supersetGroup,
      gifFilename: gif,
      useQuarterStep: orig?.useQuarterStep ?? false,
      useEvenStep: orig?.useEvenStep ?? false,
      useSingleStep: orig?.useSingleStep ?? false,
      cardioSeconds: isCardioMode ? (int.tryParse(cardioCtrl.text) ?? 300).clamp(1, 86400) : 0,
      warmup: !isCardioMode && warmup,
    );

    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (c) => StatefulBuilder(
        builder: (ctx, setS) {
          void updateSets(String val) {
            final n = (int.tryParse(val) ?? 1).clamp(1, 20);
            setS(() {
              currentSets = n;
              while (repsCtrls.length < n) {
                repsCtrls.add(
                  TextEditingController(
                    text: repsCtrls.isNotEmpty ? repsCtrls.last.text : '10',
                  ),
                );
              }
              while (repsCtrls.length > n) {
                repsCtrls.last.dispose();
                repsCtrls.removeLast();
              }
            });
          }

          void setAllReps(String v) => setS(() {
            for (final r in repsCtrls) {
              r.text = v;
            }
          });

          void applyPreset(int s, int r) {
            setsCtrl.text = '$s';
            updateSets('$s');
            setAllReps('$r');
          }

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: DraggableScrollableSheet(
              initialChildSize: 0.9,
              minChildSize: 0.5,
              maxChildSize: 0.95,
              expand: false,
              builder: (_, scrollCtrl) => Column(children: [
                Expanded(child: ListView(
                controller: scrollCtrl,
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 16),
                      decoration: BoxDecoration(
                        color: _isDarkCtx(context) ? Colors.white24 : Colors.black26,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Text(
                    editIdx != null ? AppL.editExercise : AppL.exercises,
                    style: TextStyle(
                      color: accent,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 16),

                  // — Nome esercizio
                  TextField(
                    controller: nameCtrl,
                    style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
                    decoration: InputDecoration(
                      labelText: AppL.exerciseName,
                      labelStyle: TextStyle(color: _isDarkCtx(context) ? Colors.white54 : Colors.black54),
                      suffixIcon: nameCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: Icon(
                                Icons.clear,
                                color: _isDarkCtx(context) ? Colors.white60 : Colors.black54,
                              ),
                              onPressed: () {
                                nameCtrl.clear();
                                setS(() {
                                  suggestions = [];
                                  selectedExInfo = null;
                                });
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: _isDarkCtx(context) ? Colors.black26 : Colors.black.withAlpha(10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onChanged: (v) => setS(
                      () =>
                          suggestions = searchExercises(v, limit: 6),
                    ),
                  ),

                  // — Suggerimenti con GIF
                  if (suggestions.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(top: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2C2C2E),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      constraints: const BoxConstraints(maxHeight: 300),
                      child: ListView.separated(
                        shrinkWrap: true,
                        physics: const ClampingScrollPhysics(),
                        itemCount: suggestions.length,
                        separatorBuilder: (_, __) =>
                            Divider(color: _isDarkCtx(context) ? Colors.white10 : Colors.black12, height: 1),
                        itemBuilder: (_, i) {
                          final ex = suggestions[i];
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            leading: ex.gifFilename != null
                                ? ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.asset(
                                      exerciseAnimationAssetPath(
                                        ex.gifFilename!,
                                      ),
                                      width: 64,
                                      height: 64,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) =>
                                          const SizedBox(
                                            width: 64,
                                            height: 64,
                                            child: Icon(
                                              Icons.fitness_center,
                                              color: Colors.white30,
                                            ),
                                          ),
                                    ),
                                  )
                                : const SizedBox(
                                    width: 64,
                                    height: 64,
                                    child: Icon(
                                      Icons.fitness_center,
                                      color: Colors.white30,
                                    ),
                                  ),
                            title: Text(
                              ex.name,
                              style: TextStyle(
                                color: _isDarkCtx(context) ? Colors.white : Colors.black87,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle:
                                ex.primaryMuscle.isNotEmpty &&
                                    ex.primaryMuscle !=
                                        'Muscolatura principale coinvolta'
                                ? Text(
                                    translateMuscle(ex.primaryMuscle),
                                    style: TextStyle(
                                      color: _isDarkCtx(context) ? Colors.white60 : Colors.black54,
                                      fontSize: 11,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  )
                                : null,
                            onTap: () {
                              nameCtrl.text = ex.name;
                              setS(() {
                                suggestions = [];
                                selectedExInfo = ex;
                              });
                            },
                          );
                        },
                      ),
                    ),

                  const SizedBox(height: 8),

                  // — Sfoglia archivio per gruppo muscolare
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _apriArchivioEsercizi(ctx, setS, (ex) {
                            nameCtrl.text = ex.name;
                            setS(() {
                              selectedExInfo = ex;
                              suggestions = [];
                            });
                          }),
                          icon: const Icon(Icons.library_books_rounded, size: 18),
                          label: Text(AppL.browseArchive),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: accent,
                            side: BorderSide(color: accent.withAlpha(80)),
                          ),
                        ),
                      ),
                      if (editIdx == null) ...[
                      const SizedBox(width: 8),
                      // Selezione multipla: aggiunge tutti con serie/reps/recupero del modulo
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _apriArchivioEsercizi(
                            ctx,
                            setS,
                            (_) {},
                            onSelectMany: (list) {
                              Navigator.pop(c);
                              setState(() => _days[dayIdx].exercises.addAll([
                                // avvicinamento al massimo sul primo dei selezionati
                                for (final (i, e) in list.indexed)
                                  buildEx(e.name, e.gifFilename)..warmup = !isCardioMode && warmup && i == 0,
                              ]));
                              _save();
                            },
                          ),
                          icon: const Icon(Icons.playlist_add_rounded, size: 18),
                          label: Text(AppL.moreExercises),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: accent,
                            side: BorderSide(color: accent.withAlpha(80)),
                          ),
                        ),
                      ),
                      ],
                    ],
                  ),

                  const SizedBox(height: 12),

                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeThumbColor: accent,
                    title: Text(
                      AppL.timedCardio,
                      style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
                    ),
                    value: isCardioMode,
                    onChanged: (v) => setS(() => isCardioMode = v),
                  ),
                  if (isCardioMode) ...[
                    TextField(
                      controller: cardioCtrl,
                      keyboardType: TextInputType.number,
                      style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
                      decoration: InputDecoration(
                        labelText: AppL.cardioDurationSec,
                        labelStyle: TextStyle(color: _isDarkCtx(context) ? Colors.white54 : Colors.black54),
                        filled: true,
                        fillColor: _isDarkCtx(context) ? Colors.black26 : Colors.black.withAlpha(10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: pausaCtrl,
                      keyboardType: TextInputType.number,
                      style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
                      decoration: InputDecoration(
                        labelText: AppL.pauseSec,
                        labelStyle: TextStyle(color: _isDarkCtx(context) ? Colors.white54 : Colors.black54),
                        filled: true,
                        fillColor: _isDarkCtx(context) ? Colors.black26 : Colors.black.withAlpha(10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                      ),
                    ),
                  ],
                  if (!isCardioMode) ...[
                  // — Preset serie x reps e recupero
                  Wrap(
                    runSpacing: 6,
                    children: [
                      for (final p in const [[3, 10], [4, 8], [3, 12], [5, 5]])
                        _archiveChip(
                          label: '${p[0]}×${p[1]}',
                          selected: currentSets == p[0] &&
                              repsCtrls.every((r) => r.text == '${p[1]}'),
                          onTap: () => applyPreset(p[0], p[1]),
                          accent: accent,
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    runSpacing: 6,
                    children: [
                      for (final v in const [60, 90, 120, 180])
                        _archiveChip(
                          label: '$v s',
                          selected: recoveryCtrl.text == '$v',
                          onTap: () => setS(() => recoveryCtrl.text = '$v'),
                          accent: accent,
                        ),
                    ],
                  ),

                  const SizedBox(height: 12),

                  ],
                  // — Preview GIF selezionata
                  if (selectedExInfo != null &&
                      selectedExInfo!.gifFilename != null) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.asset(
                        exerciseAnimationAssetPath(
                          selectedExInfo!.gifFilename!,
                        ),
                        height: 160,
                        width: double.infinity,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                      ),
                    ),
                    if (selectedExInfo!.primaryMuscle.isNotEmpty &&
                        selectedExInfo!.primaryMuscle !=
                            'Muscolatura principale coinvolta')
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          translateMuscle(selectedExInfo!.primaryMuscle),
                          style: TextStyle(
                            color: _isDarkCtx(context) ? Colors.white54 : Colors.black54,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    const SizedBox(height: 12),
                  ],

                  if (!isCardioMode) ...[
                  // — Serie
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: setsCtrl,
                          keyboardType: TextInputType.number,
                          style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
                          decoration: InputDecoration(
                            labelText: AppL.sets,
                            labelStyle: TextStyle(color: _isDarkCtx(context) ? Colors.white54 : Colors.black54),
                            filled: true,
                            fillColor: _isDarkCtx(context) ? Colors.black26 : Colors.black.withAlpha(10),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                          ),
                          onChanged: updateSets,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: recoveryCtrl,
                          keyboardType: TextInputType.number,
                          style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
                          decoration: InputDecoration(
                            labelText: AppL.recovery,
                            labelStyle: TextStyle(color: _isDarkCtx(context) ? Colors.white54 : Colors.black54),
                            filled: true,
                            fillColor: _isDarkCtx(context) ? Colors.black26 : Colors.black.withAlpha(10),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: pausaCtrl,
                          keyboardType: TextInputType.number,
                          style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
                          decoration: InputDecoration(
                            labelText: AppL.pauseSec,
                            labelStyle: TextStyle(color: _isDarkCtx(context) ? Colors.white54 : Colors.black54),
                            filled: true,
                            fillColor: _isDarkCtx(context) ? Colors.black26 : Colors.black.withAlpha(10),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 12),

                  // — Reps per serie (il campo a destra le imposta tutte insieme)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          AppL.repsPerSet,
                          style: TextStyle(color: _isDarkCtx(context) ? Colors.white54 : Colors.black54, fontSize: 12),
                        ),
                      ),
                      SizedBox(
                        width: 90,
                        child: TextField(
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87, fontSize: 13),
                          decoration: InputDecoration(
                            hintText: 'tutte',
                            hintStyle: TextStyle(color: _isDarkCtx(context) ? Colors.white38 : Colors.black38, fontSize: 12),
                            isDense: true,
                            filled: true,
                            fillColor: _isDarkCtx(context) ? Colors.black26 : Colors.black.withAlpha(10),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                          ),
                          onChanged: (v) {
                            if (int.tryParse(v) != null) setAllReps(v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: List.generate(
                      currentSets,
                      (i) => SizedBox(
                        width: 58,
                        child: TextField(
                          controller: repsCtrls[i],
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: _isDarkCtx(context) ? Colors.white : Colors.black87,
                            fontSize: 13,
                          ),
                          decoration: InputDecoration(
                            labelText: 'S${i + 1}',
                            labelStyle: TextStyle(
                              color: _isDarkCtx(context) ? Colors.white60 : Colors.black54,
                              fontSize: 11,
                            ),
                            filled: true,
                            fillColor: _isDarkCtx(context) ? Colors.black26 : Colors.black.withAlpha(10),
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 8,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeThumbColor: accent,
                    secondary: Icon(Icons.stairs_rounded, color: accent),
                    title: Text(
                      AppL.warmupSwitch,
                      style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
                    ),
                    subtitle: Text(
                      AppL.warmupSwitchSub,
                      style: TextStyle(color: _isDarkCtx(context) ? Colors.white54 : Colors.black54, fontSize: 12),
                    ),
                    value: warmup,
                    onChanged: (v) => setS(() => warmup = v),
                  ),

                  const SizedBox(height: 16),

                  ],
                  // — Note
                  TextField(
                    controller: noteCtrl,
                    maxLines: 3,
                    style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
                    decoration: InputDecoration(
                      labelText: AppL.notes,
                      labelStyle: TextStyle(color: _isDarkCtx(context) ? Colors.white54 : Colors.black54),
                      filled: true,
                      fillColor: _isDarkCtx(context) ? Colors.black26 : Colors.black.withAlpha(10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),

                  // superserie e circuiti: pulsante «collega» tra un esercizio e l'altro nella scheda
                  Row(children: [
                    const Icon(Icons.link_rounded, size: 18, color: Colors.deepPurpleAccent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        AppL.supersetOrCircuitHint,
                        style: TextStyle(color: _isDarkCtx(context) ? Colors.white54 : Colors.black54, fontSize: 12),
                      ),
                    ),
                  ]),
                ],
              )),
              // Salva fisso in basso, sempre visibile
              Padding(
                padding: EdgeInsets.fromLTRB(20, 8, 20, 12 + MediaQuery.of(ctx).padding.bottom),
                child: SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () {
                        final name = nameCtrl.text.trim();
                        if (name.isEmpty) return;
                        final ex = buildEx(name, selectedExInfo?.gifFilename ?? orig?.gifFilename);
                        Navigator.pop(c);
                        setState(() {
                          if (editIdx != null) {
                            _days[dayIdx].exercises[editIdx] = ex;
                          } else {
                            _days[dayIdx].exercises.add(ex);
                          }
                        });
                        _save();
                      },
                      child: Text(
                        AppL.save,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ),
                  ),
              ),
              ]),
            ),
          );
        },
      ),
    );
  }

  void _apriArchivioEsercizi(
    BuildContext context,
    StateSetter setS,
    Function(ExerciseInfo) onSelect, {
    void Function(List<ExerciseInfo>)? onSelectMany,
    String? title,
    String? initialCategory,
    VoidCallback? onCustom,
  }) {
    final picked = <ExerciseInfo>[];
    String? selectedCategory = initialCategory;
    String? selectedEquipment;
    String searchQuery = '';

    final List<ExerciseInfo> archiveAll = kAllExercises;

    showModalBottomSheet(
      context: context,
      backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (c) => StatefulBuilder(
        builder: (ctx, setA) {
          final cats =
              archiveAll
                  .map((e) => e.category)
                  .toSet()
                  .where((c) => c.isNotEmpty)
                  .toList()
                ..sort();

          List<ExerciseInfo> filtered = selectedCategory != null
              ? archiveAll
                    .where(
                      (e) => exerciseAllCategories(e).contains(selectedCategory),
                    )
                    .toList()
              : archiveAll;

          if (selectedEquipment != null) {
            filtered = filtered
                .where((e) => exerciseEquipment(e) == selectedEquipment)
                .toList();
          }

          if (searchQuery.trim().length >= 2) {
            filtered = searchExercises(searchQuery, pool: filtered);
          }

          return Container(
            height: MediaQuery.of(ctx).size.height * 0.85,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: _isDarkCtx(context) ? Colors.white24 : Colors.black26,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                if (title != null || onCustom != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(children: [
                      Expanded(
                        child: Text(title ?? '', style: TextStyle(color: appAccentNotifier.value, fontSize: 16, fontWeight: FontWeight.w900)),
                      ),
                      // esercizio che non è nel catalogo: il modulo completo
                      if (onCustom != null)
                        TextButton.icon(
                          onPressed: () {
                            Navigator.pop(c);
                            onCustom();
                          },
                          icon: const Icon(Icons.edit_rounded, size: 16),
                          label: Text(AppL.customLabel),
                        ),
                    ]),
                  ),
                TextField(
                  style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
                  decoration: InputDecoration(
                    hintText: AppL.searchExerciseHint,
                    hintStyle: TextStyle(color: _isDarkCtx(context) ? Colors.white38 : Colors.black38),
                    prefixIcon: Icon(Icons.search, color: _isDarkCtx(context) ? Colors.white60 : Colors.black54),
                    filled: true,
                    fillColor: Colors.white10,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                  onChanged: (v) => setA(() => searchQuery = v),
                ),
                const SizedBox(height: 10),
                Text(
                  AppL.muscleGroup.toUpperCase(),
                  style: TextStyle(
                    color: _isDarkCtx(context) ? Colors.white60 : Colors.black54,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 4),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _archiveChip(
                        label: AppL.all,
                        selected: selectedCategory == null,
                        onTap: () => setA(() => selectedCategory = null),
                        accent: appAccentNotifier.value,
                      ),
                      ...cats.map(
                        (cat) => _archiveChip(
                          label:
                              bodyPartName(cat),
                          selected: selectedCategory == cat,
                          onTap: () => setA(() => selectedCategory = cat),
                          accent: appAccentNotifier.value,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  AppL.equipment.toUpperCase(),
                  style: TextStyle(
                    color: _isDarkCtx(context) ? Colors.white60 : Colors.black54,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 4),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _archiveChip(
                        label: 'Corpo libero',
                        selected: selectedEquipment == 'corpo_libero',
                        onTap: () => setA(
                          () => selectedEquipment =
                              selectedEquipment == 'corpo_libero' ? null : 'corpo_libero',
                        ),
                        accent: appAccentNotifier.value,
                      ),
                      _archiveChip(
                        label: 'Manubri',
                        selected: selectedEquipment == 'manubri',
                        onTap: () => setA(
                          () => selectedEquipment =
                              selectedEquipment == 'manubri' ? null : 'manubri',
                        ),
                        accent: appAccentNotifier.value,
                      ),
                      _archiveChip(
                        label: 'Bilanciere',
                        selected: selectedEquipment == 'bilanciere',
                        onTap: () => setA(
                          () => selectedEquipment =
                              selectedEquipment == 'bilanciere' ? null : 'bilanciere',
                        ),
                        accent: appAccentNotifier.value,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: GridView.builder(
                    // colonne secondo la larghezza: 2 sul telefono, 3-4 sul Fold aperto
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 200,
                          childAspectRatio: 0.85,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                        ),
                    itemCount: filtered.length,
                    itemBuilder: (_, i) {
                      final ex = filtered[i];
                      final isPicked = picked.contains(ex);
                      final dark = _isDarkCtx(context);
                      void info() => showExerciseDetail(context, name: ex.name, gifFilename: ex.gifSlug);
                      return GestureDetector(
                        onLongPress: info,
                        onTap: () {
                          if (onSelectMany != null) {
                            setA(() => isPicked ? picked.remove(ex) : picked.add(ex));
                            return;
                          }
                          Navigator.pop(c);
                          setS(() => onSelect(ex));
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            color: dark ? Colors.white10 : Colors.grey.shade100,
                            borderRadius: BorderRadius.circular(12),
                            border: isPicked
                                ? Border.all(color: appAccentNotifier.value, width: 2.5)
                                : Border.all(color: dark ? Colors.white10 : Colors.black12),
                          ),
                          child: Column(
                            children: [
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(12),
                                  ),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      Container(
                                        color: Colors.white,
                                        child: Image.asset(
                                          exerciseAnimationAssetPath(ex.gifSlug),
                                          fit: BoxFit.contain,
                                          errorBuilder: (_, __, ___) => const Center(
                                            child: Icon(Icons.fitness_center, color: Colors.black26, size: 32),
                                          ),
                                        ),
                                      ),
                                      // esecuzione e consigli prima di scegliere (anche col tocco prolungato)
                                      Positioned(
                                        top: 2,
                                        left: 2,
                                        child: IconButton(
                                          visualDensity: VisualDensity.compact,
                                          onPressed: info,
                                          icon: const Icon(Icons.info_outline_rounded, color: Colors.black45, size: 20),
                                        ),
                                      ),
                                      if (ex.muscleImages.isNotEmpty)
                                        Positioned(
                                          right: 4,
                                          bottom: 4,
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(8),
                                            child: Image.asset(
                                              muscleAssetPath(ex.muscleImages.first),
                                              width: 30,
                                              height: 30,
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                                            ),
                                          ),
                                        ),
                                      if (isPicked)
                                        Positioned(
                                          top: 6,
                                          right: 6,
                                          child: CircleAvatar(
                                            radius: 13,
                                            backgroundColor: appAccentNotifier.value,
                                            child: Text(
                                              '${picked.indexOf(ex) + 1}',
                                              style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w900, fontSize: 13),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.all(6),
                                child: Text(
                                  localizedExerciseName(ex.name),
                                  style: TextStyle(
                                    color: _isDarkCtx(context) ? Colors.white : Colors.black87,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                if (onSelectMany != null && picked.isNotEmpty)
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: () {
                            Navigator.pop(c);
                            onSelectMany(List.of(picked));
                          },
                          child: Text(
                            '${AppL.add} ${picked.length}',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _archiveChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    required Color accent,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? accent.withAlpha(40) : (_isDarkCtx(context) ? Colors.white10 : Colors.black.withAlpha(8)),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? accent : (_isDarkCtx(context) ? Colors.white24 : Colors.black26),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? accent : (_isDarkCtx(context) ? Colors.white60 : Colors.black54),
            fontSize: 12,
            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  void _eliminaEsercizio(int dayIdx, int exIdx) {
    final day = _days[dayIdx];
    final gruppi = [for (final e in day.exercises) e.supersetGroup];
    final ex = day.exercises.removeAt(exIdx);
    setState(() => sistemaSuperserie(day.exercises));
    _save();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('${localizeMixedLabel(ex.name)} ${AppL.removedLabel}'),
        action: SnackBarAction(
          label: AppL.undoAction.toUpperCase(),
          onPressed: () {
            if (!mounted) return;
            setState(() {
              day.exercises.insert(exIdx.clamp(0, day.exercises.length), ex);
              if (day.exercises.length == gruppi.length) {
                for (var k = 0; k < gruppi.length; k++) {
                  day.exercises[k].supersetGroup = gruppi[k];
                }
              }
            });
            _save();
          },
        ),
      ));
  }

  void _duplicaGiorno(int dayIdx) {
    final d = _days[dayIdx];
    // nome unico: lo storico segue il nome del giorno
    var n = 2;
    while (_days.any((x) => x.dayName == '${d.dayName} ($n)')) {
      n++;
    }
    final copia = WorkoutDay.fromJson(jsonDecode(jsonEncode(d.toJson())))..dayName = '${d.dayName} ($n)';
    setState(() => _days.insert(dayIdx + 1, copia));
    _save();
  }

  /// Serie per gruppo muscolare su tutta la scheda.
  Widget _volumeCard(Color accent) {
    final g = setsPerGroup(_days).entries.toList()..sort((a, b) => b.value - a.value);
    if (g.isEmpty) return const SizedBox.shrink();
    final dark = _isDarkCtx(context);
    return Card(
      color: dark ? const Color(0xFF1C1C1E) : Colors.white,
      margin: const EdgeInsets.only(bottom: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(AppL.setsPerGroup.toUpperCase(),
                style: TextStyle(color: dark ? Colors.white54 : Colors.black54, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 0.5)),
            const SizedBox(height: 2),
            Text(AppL.volumeHint, style: TextStyle(color: dark ? Colors.white60 : Colors.black54, fontSize: 11)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final e in g)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: accent.withAlpha(20),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: accent.withAlpha(60)),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(kBodyPartIcons[e.key] ?? Icons.fitness_center_rounded, size: 14, color: accent),
                      const SizedBox(width: 6),
                      Text('${bodyPartName(e.key)} ', style: TextStyle(color: dark ? Colors.white70 : Colors.black87, fontSize: 12)),
                      Text('${e.value}', style: TextStyle(color: volumeColor(e.value, dark), fontSize: 12, fontWeight: FontWeight.bold)),
                      Text(' ×${groupFrequency(_days, e.key)}', style: TextStyle(color: dark ? Colors.white60 : Colors.black54, fontSize: 11)),
                    ]),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _riordinaGiorni(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) newIndex -= 1;
    setState(() {
      final day = _days.removeAt(oldIndex);
      _days.insert(newIndex, day);
    });
    _save();
  }

  void _riordinaEsercizi(int dayIdx, int oldIndex, int newIndex) {
    if (newIndex > oldIndex) newIndex -= 1;
    setState(() {
      final ex = _days[dayIdx].exercises.removeAt(oldIndex);
      _days[dayIdx].exercises.insert(newIndex, ex);
      sistemaSuperserie(_days[dayIdx].exercises);
    });
    _save();
  }

  void _rinominaGiorno(int dayIdx) {
    final ctrl = TextEditingController(text: _days[dayIdx].dayName);
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
        title: Text(
          AppL.renameSession,
          style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
          decoration: InputDecoration(
            labelText: AppL.sessionName,
            labelStyle: TextStyle(color: _isDarkCtx(context) ? Colors.white54 : Colors.black54),
            filled: true,
            fillColor: _isDarkCtx(context) ? Colors.black26 : Colors.black.withAlpha(10),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(AppL.cancel),
          ),
          TextButton(
            onPressed: () {
              final name = ctrl.text.trim();
              if (name.isEmpty) return;
              setState(() => _days[dayIdx].dayName = _limitToOneEmoji(name));
              _save();
              Navigator.pop(context);
            },
            child: Text(
              AppL.save,
              style: TextStyle(
                color: appAccentNotifier.value,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _modificaEsercizio(int dayIdx, int exIdx) => _aggiungiEsercizio(dayIdx, editIdx: exIdx);

  @override
  Widget build(BuildContext context) {
    final accent = appAccentNotifier.value;
    return Scaffold(
      backgroundColor: _isDarkCtx(context) ? const Color(0xFF0A0A0A) : Colors.white,
      appBar: AppBar(
        title: Text(AppL.mySchedule),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          // ogni modifica si salva da sola: niente pulsante Salva, l'indietro salva per sicurezza
          onPressed: () async {
            await _save();
            if (mounted) Navigator.pop(context);
          },
        ),
        actions: [
          IconButton(
            tooltip: AppL.shareWithFriend,
            icon: Icon(Icons.share_rounded, color: accent),
            onPressed: () => condividiScheda(context, _days),
          ),
        ],
      ),
      bottomNavigationBar: Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 12 + _bottomNavInset(context)),
        child: Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _mostraTemplateDialog,
              style: OutlinedButton.styleFrom(foregroundColor: accent, minimumSize: const Size(0, 50)),
              icon: const Icon(Icons.auto_awesome_rounded, size: 20),
              label: FittedBox(fit: BoxFit.scaleDown, child: Text(AppL.templates)),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ElevatedButton.icon(
              onPressed: _aggiungiGiorno,
              style: ElevatedButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.black,
                minimumSize: const Size(0, 50),
              ),
              icon: const Icon(Icons.add_rounded, size: 22),
              label: FittedBox(fit: BoxFit.scaleDown, child: Text(AppL.day)),
            ),
          ),
        ]),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _days.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: _CoachDice.sotto('ciao', AppL.coachFirstPlan, height: scala.min(240, MediaQuery.sizeOf(context).height * 0.28)),
                  ),
                  const SizedBox(height: 16),
                  _TapHere(on: true, dito: true, child: ElevatedButton.icon(
                    onPressed: _creaSchedaGuidata,
                    icon: const Icon(Icons.auto_fix_high_rounded),
                    label: Text(AppL.guidedSetupUpper),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
                    ),
                  )),
                ],
              ),
            )
          : ReorderableListView.builder(
              buildDefaultDragHandles: false,
              padding: const EdgeInsets.all(16),
              header: _volumeCard(accent),
              itemCount: _days.length,
              proxyDecorator: _dragProxy,
              onReorder: _riordinaGiorni,
              itemBuilder: (_, dayIdx) {
                final day = _days[dayIdx];
                final dayCard = Card(
                  key: ObjectKey(day),
                  color: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
                  margin: const EdgeInsets.only(bottom: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: ExpansionTile(
                    tilePadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    leading: GestureDetector(
                      onTap: () async {
                        if (await pickMuscleImage(context, day)) {
                          setState(() {});
                          _save();
                        }
                      },
                      child: day.muscleImage != null && day.muscleImage!.isNotEmpty
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.asset(
                              muscleAssetPath(day.muscleImage),
                              width: 42,
                              height: 42,
                              fit: BoxFit.cover,
                            ),
                          )
                        : day.bodyParts.isNotEmpty
                        ? Icon(kBodyPartIcons[day.bodyParts.first] ?? Icons.fitness_center_rounded, size: 22, color: Theme.of(context).colorScheme.primary)
                        : Icon(
                            Icons.fitness_center,
                            color: _isDarkCtx(context) ? Colors.white60 : Colors.black54,
                          ),
                    ),
                    title: Text(
                      localizeMixedLabel(day.dayName),
                      style: TextStyle(
                        color: _isDarkCtx(context) ? Colors.white : Colors.black87,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      day.exercises.isEmpty
                          ? '0 ${AppL.exercises.toLowerCase()}'
                          : '${day.exercises.length} ${AppL.exercises.toLowerCase()} · ${sessionSets(day)} ${AppL.sets.toLowerCase()} · ~${sessionMinutes(day)} min',
                      style: TextStyle(
                        color: _isDarkCtx(context) ? Colors.white60 : Colors.black54,
                        fontSize: 12,
                      ),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: Icon(
                            Icons.edit_rounded,
                            color: _isDarkCtx(context) ? Colors.white60 : Colors.black54,
                            size: 20,
                          ),
                          // stretti: sul Fold chiuso il nome del giorno ha bisogno di spazio
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(width: 36, height: 48),
                          style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                          onPressed: () => _rinominaGiorno(dayIdx),
                        ),
                        IconButton(
                          icon: const Icon(
                            Icons.delete_outline,
                            color: Colors.redAccent,
                            size: 20,
                          ),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(width: 36, height: 48),
                          style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                          onPressed: () => _eliminaGiorno(dayIdx),
                        ),
                        ReorderableDragStartListener(
                          index: dayIdx,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                            child: Icon(
                              Icons.drag_indicator_rounded,
                              color: _isDarkCtx(context) ? Colors.white54 : Colors.black45,
                              size: 22,
                            ),
                          ),
                        ),
                        Icon(Icons.expand_more, color: _isDarkCtx(context) ? Colors.white60 : Colors.black54),
                      ],
                    ),
                    children: [
                      ReorderableListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        buildDefaultDragHandles: false,
                        itemCount: day.exercises.length,
                        proxyDecorator: _dragProxy,
                        onReorder: (oldIndex, newIndex) =>
                            _riordinaEsercizi(dayIdx, oldIndex, newIndex),
                        itemBuilder: (_, exIdx) {
                          final ex = day.exercises[exIdx];
                          final exerciseTile = ListTile(
                            key: ObjectKey(ex),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                            ),
                            leading: ex.gifFilename != null
                                ? ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.asset(
                                      exerciseAnimationAssetPath(
                                        ex.gifFilename!,
                                      ),
                                      width: 40,
                                      height: 40,
                                      fit: BoxFit.cover,
                                      gaplessPlayback: true,
                                      filterQuality: FilterQuality.high,
                                      errorBuilder: (_, __, ___) => const Icon(
                                        Icons.fitness_center,
                                        color: Colors.white30,
                                        size: 28,
                                      ),
                                    ),
                                  )
                                : const Icon(
                                    Icons.fitness_center_rounded,
                                    color: Colors.white30,
                                  ),
                            title: Text(
                              localizedExerciseName(ex.name),
                              style: TextStyle(
                                color: _isDarkCtx(context) ? Colors.white : Colors.black87,
                                fontSize: 14,
                              ),
                            ),
                            subtitle: Builder(
                              builder: (context) {
                                final exInfo = findAnyExercise(ex.name);
                                return Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        '${ex.targetSets}x${ex.repsList.isNotEmpty ? ex.repsList.first : "?"} | ${ex.recoveryTime}s',
                                        overflow: TextOverflow.ellipsis,
                                        maxLines: 1,
                                        style: TextStyle(
                                          color: _isDarkCtx(context) ? Colors.white60 : Colors.black54,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                    if (exInfo != null &&
                                        exInfo.muscleImages.isNotEmpty) ...[
                                      const SizedBox(width: 6),
                                      Image.asset(
                                        muscleAssetPath(
                                          exInfo.muscleImages.first,
                                        ),
                                        height: 20,
                                        width: 20,
                                        fit: BoxFit.contain,
                                        errorBuilder: (_, __, ___) =>
                                            const SizedBox.shrink(),
                                      ),
                                    ],
                                  ],
                                );
                              },
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: Icon(
                                    Icons.edit_rounded,
                                    color: _isDarkCtx(context) ? Colors.white60 : Colors.black54,
                                    size: 18,
                                  ),
                                  onPressed: () =>
                                      _modificaEsercizio(dayIdx, exIdx),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.remove_circle_outline,
                                    color: Colors.redAccent,
                                    size: 20,
                                  ),
                                  onPressed: () =>
                                      _eliminaEsercizio(dayIdx, exIdx),
                                ),
                                ReorderableDragStartListener(
                                  index: exIdx,
                                  child: Padding(
                                    padding: const EdgeInsets.all(6),
                                    child: Icon(
                                      Icons.drag_indicator_rounded,
                                      color: _isDarkCtx(context) ? Colors.white54 : Colors.black45,
                                      size: 22,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                          return ReorderableDelayedDragStartListener(
                            key: ObjectKey(ex),
                            index: exIdx,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  decoration: BoxDecoration(
                                    border: Border(
                                      left: BorderSide(
                                        color: ex.supersetGroup > 0 ? Colors.deepPurpleAccent : Colors.transparent,
                                        width: 4,
                                      ),
                                    ),
                                  ),
                                  child: exerciseTile,
                                ),
                                if (exIdx < day.exercises.length - 1) _collegaRow(dayIdx, exIdx),
                              ],
                            ),
                          );
                        },
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () => _aggiungiDalCatalogo(dayIdx),
                                icon: Icon(Icons.add, color: accent, size: 18),
                                label: Text(
                                  '${AppL.add} ${AppL.exercises.toLowerCase()}',
                                  style: TextStyle(color: accent),
                                ),
                                style: OutlinedButton.styleFrom(
                                  side: BorderSide(color: accent.withAlpha(80)),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton.outlined(
                              tooltip: AppL.duplicateDay,
                              onPressed: () => _duplicaGiorno(dayIdx),
                              icon: Icon(Icons.copy_rounded, color: accent, size: 18),
                              style: IconButton.styleFrom(side: BorderSide(color: accent.withAlpha(80))),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
                return ReorderableDelayedDragStartListener(
                  key: ObjectKey(day),
                  index: dayIdx,
                  child: dayCard,
                );
              },
            ),
    );
  }
}



/// Giorno di una scheda coach/template → WorkoutDay (nomi esercizi risolti, avvicinamento sul primo).
WorkoutDay dayFromTemplate(dynamic dayData) {
  final rawDay = Map<String, dynamic>.from(dayData as Map);
  rawDay['dayName'] = localizeMixedLabel(
    rawDay['dayName'] as String? ?? 'Giorno',
  );
  final exercises =
      ((rawDay['exercises'] ?? rawDay['esercizi']) as List? ?? <dynamic>[])
          .map((e) {
            final rawEx = Map<String, dynamic>.from(e as Map);
            final rawName = rawEx['name'] as String? ?? 'Exercise';
            final resolved = resolveExerciseInfo(rawName);
            rawEx['name'] = resolved?.nameEn ?? rawName.trim();
            rawEx['gifFilename'] ??=
                resolved?.gifFilename ?? resolved?.gifSlug;
            return rawEx;
          })
          .toList();
  rawDay['exercises'] = exercises;
  // template e schede coach senza scelta: avvicinamento solo sul primo esercizio a serie (utente 2026-12-14)
  if (!exercises.any((e) => e.containsKey('warmup'))) {
    for (final e in exercises) {
      if (((e['cardioSeconds'] as num?) ?? 0) == 0 && ((e['supersetGroup'] as num?) ?? 0) == 0) {
        e['warmup'] = true;
        break;
      }
    }
  }
  // senza muscleImage resta automatica: segue gli esercizi anche dopo le modifiche
  return WorkoutDay.fromJson(rawDay);
}

// --- MOTORE ALLENAMENTO ---
/// Salva la scheda [routineJson] al posto di quella attuale. Se un giorno ha solo cambiato nome
/// ([renamedDays]), storico e microciclo lo seguono: trend, grafici e suggerimento contano il `dayName`.
Future<void> saveRoutineKeepingHistory(SharedPreferences prefs, String routineJson) async {
  try {
    final oldDays = (jsonDecode(prefs.getString('client_routine') ?? '[]') as List).cast<Map>();
    final newDays = (jsonDecode(routineJson) as List).cast<Map>();
    Map<String, Set<String>> names(List<Map> ds) => {
      for (final d in ds)
        '${d['dayName']}': {for (final e in (d['exercises'] as List? ?? const []).cast<Map>()) '${e['name']}'},
    };
    final ren = renamedDays(names(oldDays), names(newDays));
    if (ren.isNotEmpty) {
      final hist = jsonDecode(prefs.getString('client_history') ?? '[]') as List;
      if (renameDaysInHistory(hist, ren) > 0) {
        await prefs.setString('client_history', jsonEncode(hist));
        coachSyncSchedule();
      }
      final micro = (jsonDecode(prefs.getString('microcycle_done') ?? '[]') as List).map((d) => ren[d] ?? d).toList();
      await prefs.setString('microcycle_done', jsonEncode(micro));
    }
  } catch (_) {
    // Storico illeggibile: la scheda si salva comunque.
  }
  await prefs.setString('client_routine', routineJson);
}

class WorkoutEngine extends StatefulWidget {
  final WorkoutDay day;
  final List<dynamic> history;
  final Map<String, Map<String, dynamic>> carryoverWeights;
  final Function(Map<String, dynamic>) onDone;
  final void Function(
    String sessionId,
    String exercise,
    List<Map<String, dynamic>> series,
  )? onEditEntry;
  final List<String> allSessionNames; // per calcolo streak
  final bool demoMode; // se true, nessun dato viene salvato (tutorial)
  /// Solo test: parte già dal riepilogo con questi esercizi fatti e questo microciclo.
  final ({List<Map<String, dynamic>> done, Set<String> doneNames, int streak, int minutes})? recapSeed;
  const WorkoutEngine({
    super.key,
    required this.day,
    required this.history,
    required this.onDone,
    this.onEditEntry,
    this.carryoverWeights = const {},
    this.allSessionNames = const [],
    this.demoMode = false,
    this.recapSeed,
  });
  @override
  State<WorkoutEngine> createState() => _WorkoutEngineState();
}

class _WorkoutEngineState extends State<WorkoutEngine>
    with WidgetsBindingObserver {
  int exI = 0;
  int? _lastExecutedExI;
  int setN = 1;
  String _infoProssimo = ""; // Serve per far vedere cosa fare dopo nel timer
  String _prossimoNome =
      ""; // Nome esercizio prossimo (per aprire dettaglio dal timer)
  List<Map<String, dynamic>> currentExSeries = [];
  final TextEditingController wC = TextEditingController();
  final TextEditingController rC = TextEditingController();
  int _bgCounter = 0;
  int _maxTime = 1;
  DateTime? _endTime;
  Timer? _bgTimer;
  bool isRestingFullScreen = false;
  bool timerActive = false;
  List<String> eserciziCompletati = [];
  final Map<String, TextEditingController> _noteControllers = {};
  List<Map<String, dynamic>> _allCompletedExercises = [];
  bool _isNewRecord = false;
  int _currentStreak = 0; // streak aggiornata dopo fine allenamento
  int _streakDoneCount = 0;
  int _streakTotalCount = 0;
  Set<String> _streakDoneNames = {};
  final Map<int, List<Map<String, dynamic>>> _supersetAccumulated = {};
  // Risultati sessione precedente: nome esercizio → lista serie {w, r}
  final Map<String, List<Map<String, dynamic>>> _previousResults = {};
  final Set<String> _shownSuggestions = {}; // true if 2+ microcycles with no workout-wide improvement
  // Chiave persistenza allenamento in corso
  String get _inProgressKey => 'workout_in_progress_${widget.day.dayName}';
  // Suono fine timer
  bool _timerSoundEnabled = true;
  bool _vibrationEnabled = true;
  // Alarm sound customization
  String _alarmSoundType = 'beep';
  String _alarmSoundPath = '';
  // Cardio countdown timer
  Timer? _cardioCountdownTimer;
  int _cardioCountdownRemaining = 0;
  bool _cardioTimerRunning = false;
  AppLifecycleState _appLifecycleState = AppLifecycleState.resumed;
  // Contatore generazione notifica (annulla notifiche di timer precedenti)
  int _notifGen = 0;
  int _timerRunId = 0;
  int _newTimerRunId() => DateTime.now().microsecondsSinceEpoch;
  // ID univoco sessione (per separare sessioni stessa giornata nei grafici)
  // Non final: alla ripresa di un allenamento interrotto torna l'id salvato nello snapshot,
  // altrimenti lo storico si spezza in due sessioni (trend falsato).
  late String _sessionId;
  /// Fissata alla prima apertura del riepilogo: condividendo più tardi la durata non deve crescere.
  late final DateTime _fine = DateTime.now();
  bool _autoStartTimer = true;
  bool _confirmSeriesEnabled = true;
  bool _showWeightSuggestion = true;
  bool _progressionPreset = true; // ruota già sulla proposta, oppure sul peso della volta scorsa con il rimbalzo
  bool _displayInPounds = false;
  bool _disableWeightKeyboard = false;
  bool _awaitingFirstExerciseStart = true;
  // Avvicinamento ai carichi: serie di riscaldamento ancora da fare sull'esercizio corrente, mai salvate
  List<WarmupSet> _warmup = [];
  int _warmupTot = 0;
  final Set<String> _warmupAsked = {};
  /// Ordine della scheda. La sessione può cambiarlo (Occupato, parti da un altro), il disco no.
  late final List<ExerciseConfig> _origExercises;
  /// Esercizi cambiati solo per oggi: posizione nella scheda → esercizio vero, che resta quello salvato.
  final Map<int, ExerciseConfig> _sostituiti = {};
  List<ExerciseConfig> get _scheda => [for (final (i, e) in _origExercises.indexed) _sostituiti[i] ?? e];

  /// Che cosa identifica un esercizio nella sessione: il nome, o nome#2, #3… se la scheda lo ripete
  /// nello stesso giorno (prima il secondo risultava già fatto e l'allenamento non finiva mai).
  String _slot(ExerciseConfig ex) {
    final n = _origExercises
        .take(_origExercises.indexOf(ex) + 1)
        .where((e) => e.name == ex.name)
        .length;
    return n > 1 ? '${ex.name}#$n' : ex.name;
  }

  /// Voce di un esercizio finito; `slot` c'è solo per le ripetizioni.
  Map<String, dynamic> _voceFatta(ExerciseConfig ex, List<Map<String, dynamic>> series) => {
    'exercise': ex.name,
    if (_slot(ex) != ex.name) 'slot': _slot(ex),
    'series': List<Map<String, dynamic>>.from(series),
  };
  // ponytail: un nativo caricato per posizione; visto e uscito di scena se ne carica uno nuovo
  static const Map<String, String> _workoutAdUnits = {
    'inline': kWorkoutInlineNativeAdUnitId,
    'confirm': kConfirmPopupNativeAdUnitId,
    'timer': kTimerRestNativeAdUnitId,
    'recap': kWorkoutRecapNativeAdUnitId,
    'choose': kChooseExerciseNativeAdUnitId,
  };
  final Map<String, NativeAd> _workoutAds = {}; // solo i nativi già caricati
  final Set<Ad> _impressedAds = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this); // per didChangeAppLifecycleState
    _sessionId = DateTime.now().millisecondsSinceEpoch.toString();
    _origExercises = List.of(widget.day.exercises);
    exI = 0;
    currentExSeries = [];
    setN = 1;
    // Popola _previousResults dall'ultima sessione dello storico
    for (var ex in widget.day.exercises) {
      _caricaPrecedenti(ex);
      ex.results = [];
    }
    if (widget.recapSeed case final s?) {
      _sessionId = DateTime.now().subtract(Duration(minutes: s.minutes)).millisecondsSinceEpoch.toString();
      _allCompletedExercises = s.done;
      _currentStreak = s.streak;
      _streakDoneNames = s.doneNames;
      _streakDoneCount = s.doneNames.length;
      _streakTotalCount = widget.allSessionNames.length;
      _finished = _unlockReady = true;
    }
    _loadSettings();
    if (!widget.demoMode) _loadWorkoutNativeAds();
    if (!widget.demoMode) _restoreInProgressWorkout();
  }

  /// Serie dell'ultima volta di [ex], dallo storico.
  void _caricaPrecedenti(ExerciseConfig ex) {
    Map<String, dynamic>? lastEntry;
    for (final h in widget.history) {
      if ((h as Map<String, dynamic>)['exercise'] == ex.name) {
        if (lastEntry == null) {
          lastEntry = h;
        } else {
          try {
            final dLast = DateTime.parse(lastEntry['date'] as String);
            final dH = DateTime.parse(h['date'] as String);
            if (dH.isAfter(dLast)) lastEntry = h;
          } catch (_) {}
        }
      }
    }
    if (lastEntry != null) {
      _previousResults[ex.name] = (lastEntry['series'] as List)
          .map((s) => Map<String, dynamic>.from(s as Map))
          .toList();
    }
  }

  /// Si può cambiare finché l'esercizio non è iniziato.
  // ponytail: superserie e nomi ripetuti nel giorno esclusi, _slot conta sui nomi
  bool _puoCambiare(ExerciseConfig ex) =>
      !widget.demoMode && !ex.isCardio && ex.supersetGroup == 0 && setN == 1 &&
      currentExSeries.isEmpty && _warmup.isEmpty && !eserciziCompletati.contains(_slot(ex)) &&
      _origExercises.where((e) => e.name == ex.name).length == 1;

  void _sostituisci(int orig, ExerciseConfig nuovo) {
    final vecchio = _origExercises[orig];
    _sostituiti.putIfAbsent(orig, () => vecchio);
    _origExercises[orig] = nuovo;
    final i = widget.day.exercises.indexOf(vecchio);
    if (i >= 0) widget.day.exercises[i] = nuovo;
    _caricaPrecedenti(nuovo);
  }

  Future<void> _cambiaEsercizio() async {
    final ex = widget.day.exercises[exI];
    if (!_puoCambiare(ex)) return;
    final orig = _origExercises.indexOf(ex);
    final info = exerciseInfoFor(ex.name, ex.gifFilename);
    final nelGiorno = {
      for (final e in _origExercises) ...[e.name, exerciseInfoFor(e.name, e.gifFilename)?.name],
    };
    // già fatti: dal più recente, stesso muscolo
    final muscolo = info == null ? null : muscleKey(info.primaryMuscle);
    final fatti = <String, (ExerciseInfo, ({double w, int r, double score}))>{};
    if (muscolo != null) {
      final h = widget.history.whereType<Map>().toList()
        ..sort((a, b) => '${b['date']}'.compareTo('${a['date']}'));
      for (final e in h) {
        final n = '${e['exercise']}';
        if (nelGiorno.contains(n) || fatti.containsKey(n)) continue;
        final x = findAnyExercise(n);
        final best = bestSet(e['series'] as List?);
        if (x == null || best == null || nelGiorno.contains(x.name) || muscleKey(x.primaryMuscle) != muscolo) continue;
        fatti[n] = (x, best);
        if (fatti.length == 4) break;
      }
    }
    final giaVisti = {for (final f in fatti.values) f.$1.name};
    final simili = info == null
        ? const <ExerciseInfo>[]
        : similarExercises(info, exclude: {...nelGiorno.nonNulls, ...giaVisti}, limit: 8 - fatti.length);

    final scelto = await showModalBottomSheet<({String name, ExerciseInfo info})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (c) {
        var query = '';
        final muted = _isDarkCtx(c) ? Colors.white60 : Colors.black54;
        Widget titolo(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
          child: Text(t, style: TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w700)),
        );
        Widget voce(String name, ExerciseInfo x, [({double w, int r, double score})? best]) => InkWell(
          onTap: () => Navigator.pop(c, (name: name, info: x)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 7),
            child: Row(children: [
              _exThumb(name, x.gifSlug, size: 52),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    localizedExerciseName(name),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, height: 1.15),
                  ),
                  if (best != null) ...[
                    const SizedBox(height: 5),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      if (best.w > 0) _pill(c, _kg(best.w), fontSize: 12),
                      _pill(c, '${best.r} reps', fontSize: 12),
                    ]),
                  ],
                ]),
              ),
            ]),
          ),
        );
        return StatefulBuilder(
          builder: (c, setS) => Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(c).viewInsets.bottom),
            child: SizedBox(
              height: MediaQuery.of(c).size.height * 0.75,
              child: ListView(
                padding: EdgeInsets.only(top: 18, bottom: 16 + _bottomNavInset(c)),
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text(AppL.swapEx, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    child: TextField(
                      onChanged: (v) => setS(() => query = v),
                      decoration: InputDecoration(
                        hintText: AppL.searchExerciseHint,
                        prefixIcon: const Icon(Icons.search_rounded),
                        isDense: true,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                  if (query.trim().length >= 2)
                    for (final x in searchExercises(query, limit: 30))
                      if (!nelGiorno.contains(x.name)) voce(x.name, x),
                  if (query.trim().length < 2) ...[
                    if (fatti.isNotEmpty) titolo(AppL.swapDone),
                    for (final MapEntry(key: n, value: f) in fatti.entries) voce(n, f.$1, f.$2),
                    if (simili.isNotEmpty) titolo(AppL.swapSame),
                    for (final x in simili) voce(x.name, x),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
    if (scelto == null || !mounted || widget.day.exercises[exI] != ex || !_puoCambiare(ex)) return;
    final nuovo = ExerciseConfig.fromJson({
      ...ex.toJson(),
      'name': scelto.name,
      'gifFilename': scelto.info.gifSlug,
      'notePT': '',
      'noteCliente': '',
      'useQuarterStep': false,
      'useEvenStep': false,
      'useSingleStep': false,
      'results': [],
    });
    setState(() => _sostituisci(orig, nuovo));
    _setDrumValues(exI, 1);
    _persistInProgress();
  }

  // Prova guidata: il riquadro spiega il passo, _TapHere fa pulsare ciò che va toccato.
  bool _demoKg = false, _demoReps = false;
  // 0 avvio, 1 ruota kg, 2 ruota reps, 3 conferma, 4 recupero
  int get _demoStep => isRestingFullScreen
      ? 4
      : _showWorkoutReadyScreen
      ? 0
      : !_demoKg
      ? 1
      : !_demoReps
      ? 2
      : 3;

  String _demoText() => [
        AppL.demoGuideReady,
        AppL.demoGuideSet,
        currentExSeries.isEmpty ? AppL.demoGuideReps : AppL.demoGuideNext,
        AppL.demoGuideConfirm,
        AppL.demoGuideRest,
      ][_demoStep];

  // il testo sta vicino a ciò che va toccato (_TapHere); qui solo l'uscita dalla prova
  Widget _demoGuide() {
    if (!widget.demoMode) return const SizedBox.shrink();
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: IconButton(
        onPressed: _saveAndExit,
        icon: Icon(Icons.close_rounded, color: _isDarkCtx(context) ? Colors.white54 : Colors.black45),
      ),
    );
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted)
      setState(() {
        _timerSoundEnabled = prefs.getBool('timer_sound_enabled') ?? true;
        _vibrationEnabled = prefs.getBool('vibration_enabled') ?? true;
        _autoStartTimer = prefs.getBool('auto_start_timer') ?? true;
        _confirmSeriesEnabled = prefs.getBool('confirm_series_enabled') ?? true;
        _showWeightSuggestion = prefs.getBool('show_weight_suggestion') ?? true;
        _progressionPreset = prefs.getBool('progression_preset') ?? true;
        _displayInPounds = prefs.getBool('use_pounds') ?? false;
        _disableWeightKeyboard =
            prefs.getBool('disable_weight_keyboard') ?? false;
        _alarmSoundType = prefs.getString('alarm_sound_type') ?? 'beep';
        _alarmSoundPath = prefs.getString('alarm_sound_path') ?? '';
      });
  }

  void _loadWorkoutNativeAds() {
    if (kIsWeb) return;
    _workoutAdUnits.keys.forEach(_loadWorkoutNativeAd);
  }

  void _loadWorkoutNativeAd(String placement) {
    NativeAd(
      adUnitId: _workoutAdUnits[placement]!,
      factoryId: kWorkoutNativeAdFactoryId,
      request: const AdRequest(),
      listener: NativeAdListener(
        onAdLoaded: (ad) {
          if (!mounted) {
            ad.dispose();
            return;
          }
          setState(() => _workoutAds[placement] = ad as NativeAd);
        },
        onAdImpression: (ad) => _impressedAds.add(ad),
        onAdFailedToLoad: (ad, error) {
          ad.dispose();
          debugPrint('$placement workout native ad failed to load: $error');
        },
      ),
    ).load();
  }

  /// Il nativo di [placement] è uscito di scena: se è stato visto lo sostituisce con uno nuovo.
  void _onWorkoutAdGone(String placement, NativeAd ad) {
    if (!mounted || _workoutAds[placement] != ad || !_impressedAds.remove(ad)) return;
    setState(() => _workoutAds.remove(placement));
    // dispose dopo il frame che lo toglie dall'albero
    WidgetsBinding.instance.addPostFrameCallback((_) => ad.dispose());
    _loadWorkoutNativeAd(placement);
  }

  /// Cambio esercizio senza recupero (frecce, superserie): il nativo sotto le ruote resta montato, va rinnovato qui.
  void _renewInlineAd() {
    final ad = _workoutAds['inline'];
    if (ad != null) _onWorkoutAdGone('inline', ad);
  }

  /// Nativo di allenamento (alto 260 se non indicato), oppure niente finché non è caricato.
  Widget _workoutAd(String placement, EdgeInsets padding, {double? width, double height = 260, double radius = 16}) {
    final ad = _workoutAds[placement];
    if (kIsWeb || ad == null) return const SizedBox.shrink();
    return Padding(
      padding: padding,
      child: SizedBox(
        width: width ?? double.infinity,
        height: height,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: _AdSlot(ad, (a) => _onWorkoutAdGone(placement, a)),
        ),
      ),
    );
  }

  /// Salva lo stato corrente dell'allenamento in SharedPreferences
  Future<void> _persistInProgress() async {
    if (widget.demoMode) return;
    final prefs = await SharedPreferences.getInstance();
    final snapshot = {
      'exI': exI,
      'lastExecutedExI': _lastExecutedExI,
      'order': [for (final e in widget.day.exercises) _origExercises.indexOf(e)],
      if (_sostituiti.isNotEmpty)
        'sostituiti': {for (final i in _sostituiti.keys) '$i': _origExercises[i].toJson()},
      'setN': setN,
      'eserciziCompletati': eserciziCompletati,
      'currentExSeries': currentExSeries,
      'supersetAccumulated': _supersetAccumulated.map(
        (k, v) => MapEntry(k.toString(), v),
      ),
      'allCompletedExercises': _allCompletedExercises,
      'sessionId': _sessionId,
      'ts': DateTime.now().millisecondsSinceEpoch,
    };
    await prefs.setString(_inProgressKey, jsonEncode(snapshot));
  }

  /// Ripristina un allenamento in corso (se esiste) all'avvio
  Future<void> _restoreInProgressWorkout() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_inProgressKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final snap = jsonDecode(raw) as Map<String, dynamic>;
      final savedExI = (snap['exI'] as num).toInt();
      final savedSetN = (snap['setN'] as num).toInt();
      final savedCompleted = (snap['eserciziCompletati'] as List)
          .cast<String>();
      final savedCurrent = (snap['currentExSeries'] as List)
          .cast<Map<String, dynamic>>();
      final savedSuperset =
          (snap['supersetAccumulated'] as Map<String, dynamic>).map(
            (k, v) => MapEntry(
              int.parse(k),
              (v as List).cast<Map<String, dynamic>>(),
            ),
          );
      final savedAllDone = (snap['allCompletedExercises'] as List)
          .cast<Map<String, dynamic>>();

      // Difesa: se lo snapshot contiene un allenamento già completato, cancella e riparte
      if (savedCompleted.length >= widget.day.exercises.length) {
        await prefs.remove(_inProgressKey);
        return;
      }

      if (!mounted) return;
      setState(() {
        if (snap['sessionId'] is String) _sessionId = snap['sessionId'] as String;
        (snap['sostituiti'] as Map? ?? const {}).forEach((k, v) {
          final i = int.parse('$k');
          if (i < _origExercises.length) {
            _sostituisci(i, ExerciseConfig.fromJson(Map<String, dynamic>.from(v as Map))..results = []);
          }
        });
        final order = [for (final i in (snap['order'] as List? ?? const [])) (i as num).toInt()];
        if (order.length == _origExercises.length &&
            order.toSet().length == order.length &&
            order.every((i) => i >= 0 && i < order.length)) {
          widget.day.exercises
            ..clear()
            ..addAll(order.map((i) => _origExercises[i]));
        }
        exI = savedExI.clamp(0, widget.day.exercises.length - 1);
        _lastExecutedExI = (snap['lastExecutedExI'] as num?)?.toInt();
        setN = savedSetN;
        eserciziCompletati = savedCompleted;
        currentExSeries = savedCurrent;
        _supersetAccumulated.addAll(savedSuperset);
        _allCompletedExercises = savedAllDone;
        _awaitingFirstExerciseStart = false;
        // Ripristina i risultati degli esercizi completati nel modello
        for (final done in savedAllDone) {
          final name = done['slot'] ?? done['exercise'];
          final series = (done['series'] as List).cast<Map<String, dynamic>>();
          final ex = widget.day.exercises.firstWhere(
            (e) => _slot(e) == name,
            orElse: () => widget.day.exercises.first,
          );
          ex.results = series;
        }
        if (currentExSeries.isNotEmpty) {
          widget.day.exercises[exI].results = currentExSeries;
        }
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppL.restoreWorkout),
            duration: const Duration(seconds: 3),
            backgroundColor: const Color(0xFF1C1C2E),
          ),
        );
      }
    } catch (_) {
      // Snapshot corrotto: ignora
      final prefs2 = await SharedPreferences.getInstance();
      await prefs2.remove(_inProgressKey);
    }
  }

  Future<void> _saveAndExit() async {
    if (widget.demoMode) {
      _timerRunId = _newTimerRunId();
      _bgTimer?.cancel();
    _stopCardioTimer();
      timerActive = false;
      _bgCounter = 0;
      _endTime = null;
      await _clearTimerNotifications();
      if (mounted) Navigator.pop(context);
      return;
    }
    final prefs = await SharedPreferences.getInstance();

    // Sincronizza l'esercizio corrente prima di chiudere
    widget.day.exercises[exI].results = List.from(currentExSeries);

    // Recupera la routine dal disco (quella che leggono i grafici)
    String? routineString = prefs.getString('client_routine');
    if (routineString != null) {
      List<dynamic> fullRoutine = jsonDecode(routineString);

      // Trova il giorno attuale e aggiornalo con i nuovi risultati (serie e note)
      for (int i = 0; i < fullRoutine.length; i++) {
        if (fullRoutine[i]['dayName'] == widget.day.dayName) {
          fullRoutine[i] = _dayJson();
          break;
        }
      }

      // Sovrascrivi il file sul disco: ora i grafici vedranno le modifiche!
      await prefs.setString('client_routine', jsonEncode(fullRoutine));
    }
    await prefs.remove(_inProgressKey); // uscita voluta: non chiedere di riprendere

    _timerRunId = _newTimerRunId();
    _bgTimer?.cancel();
    _stopCardioTimer();
    timerActive = false;
    _bgCounter = 0;
    _endTime = null;
    await _clearTimerNotifications();
    if (mounted) Navigator.pop(context);
  }

  Future<bool> _mostraDialogConfermaUscita() async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
            title: Text(
              AppL.quitWorkout,
              style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
            ),
            content: Text(
              AppL.quitWorkoutMsg,
              style: TextStyle(color: _isDarkCtx(context) ? Colors.white70 : Colors.black87),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(
                  AppL.cancel.toUpperCase(),
                  style: TextStyle(color: _isDarkCtx(context) ? Colors.white60 : Colors.black54),
                ),
              ),
              // Nel metodo _mostraDialogConfermaUscita
              TextButton(
                onPressed: () async {
                  // 1. Chiudi il Dialog immediatamente
                  Navigator.of(context).pop();

                  // 2. Esegui il salvataggio e la chiusura della pagina
                  await _saveAndExit();
                },
                child: Text(
                  AppL.exitAndSave,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            ],
          ),
        ) ??
        false;
  }

  // --- NUOVA FUNZIONE NOTIFICA ---
  Future<void> _programmaNotificaFine(int secondi, int timerRunId) async {
    ++_notifGen;
    final gen = _notifGen;
    if (kIsWeb) {
      await Future.delayed(Duration(seconds: secondi));
      if (gen != _notifGen || timerRunId != _timerRunId || _endTime == null) {
        return;
      }
      _showWebTimerNotification();
      return;
    }

    // Cancella notifica finale precedente
    try {
      await flutterLocalNotificationsPlugin.cancel(0);
      await flutterLocalNotificationsPlugin.cancel(2);
    } catch (_) {}
    try {
      await _gymFileChannel.invokeMethod('cancelTimerFinishedNotification');
    } catch (_) {}

    try {
      await _gymFileChannel.invokeMethod('scheduleTimerFinishedNotification', {
        'delayMs': secondi * 1000,
        'title': AppL.getBackToWorkout,
        'body': '',
      });
    } catch (e) {
      debugPrint("Errore notifica: $e");
    }
  }

  Future<void> _showTimerFinishedNotificationNow() async {
    if (kIsWeb) return;
    try {
      await flutterLocalNotificationsPlugin.cancel(2);
    } catch (_) {}
    try {
      await _gymFileChannel.invokeMethod('cancelTimerFinishedNotification');
      await flutterLocalNotificationsPlugin.show(
        0,
        AppL.getBackToWorkout,
        null, // solo il titolo (utente 2026-12-08)
        NotificationDetails(
          android: AndroidNotificationDetails(
            'timer_gym_alert',
            'Timer Fine Recupero',
            importance: Importance.max,
            priority: Priority.max,
            icon: 'ic_notification',
            playSound: true,
            enableVibration: true,
            category: AndroidNotificationCategory.message,
            visibility: NotificationVisibility.public,
            ticker: AppL.backToWorkoutTicker,
            usesChronometer: true, // da quanto è finito il recupero
            when: DateTime.now().millisecondsSinceEpoch,
          ),
        ),
      );
    } catch (_) {}
  }

  // Aggiorna la notifica countdown nel pannello con il tempo rimanente grande (nativo)
  void _aggiornaCountdown(int remaining, int timerRunId) {
    if (kIsWeb) return;
    if (timerRunId != _timerRunId || !timerActive || _endTime == null) return;
    final mins = remaining ~/ 60;
    final secs = remaining % 60;
    final timeStr =
        '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
    final subtitle = AppL.restInProgress;
    try {
      _gymFileChannel.invokeMethod('showTimerNotification', {
        'time': timeStr,
        'subtitle': subtitle,
        'title': AppL.getBackToWorkout,
        'channel': 'timer_gym_cd',
        'remainingSeconds': remaining,
        'token': timerRunId,
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    // Il giorno è lo stesso oggetto della Home: torna nell'ordine della scheda.
    widget.day.exercises
      ..clear()
      ..addAll(_scheda);
    WidgetsBinding.instance.removeObserver(this);
    if (_bgTimer != null) _bgTimer!.cancel();
    _cardioCountdownTimer?.cancel();
    _clearTimerNotifications();
    for (final ad in _workoutAds.values) {
      ad.dispose();
    }
    wC.dispose();
    rC.dispose();
    for (final ctrl in _noteControllers.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  // Questo metodo rileva quando l'utente esce dall'app (va su YouTube)
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appLifecycleState = state;
    if (state == AppLifecycleState.resumed) {
      // Only clear notifications when the timer is NOT active.
      // If timerActive == true the user may have just closed the notification
      // shade and returned to the app — cancelling here would remove the
      // running countdown notification.
      if (!timerActive) {
        _clearTimerNotifications();
      }
    }
  }

  Future<void> _clearCountdownNotification() async {
    if (kIsWeb) return;
    // Solo il countdown (id 1, canale timer_gym_cd), mai l'id 0: è «TORNA AD ALLENARTI!» appena
    // mostrata da TimerFinishedReceiver. In background il processo è congelato e il tick Dart arriva
    // dopo l'allarme: cancellava la notifica appena comparsa (dal fix R8 del 06/12 cancel funziona).
    try {
      await _gymFileChannel.invokeMethod('cancelCountdownNotification');
    } catch (_) {}
  }

  Future<void> _clearTimerNotifications() async {
    if (kIsWeb) {
      ++_notifGen;
      return;
    }
    ++_notifGen;
    try {
      await flutterLocalNotificationsPlugin.cancel(0);
    } catch (_) {}
    try {
      await flutterLocalNotificationsPlugin.cancel(1);
    } catch (_) {}
    try {
      await flutterLocalNotificationsPlugin.cancel(2);
    } catch (_) {}
    try {
      await _gymFileChannel.invokeMethod('cancelTimerFinishedNotification');
    } catch (_) {}
    try {
      await _gymFileChannel.invokeMethod('cancelTimerNotification');
    } catch (_) {}
  }

  void _prepareWebTimerFeedback() {
    if (!kIsWeb) return;
    try {
      js.context.callMethod('eval', [
        """
(() => {
  try {
    if ('Notification' in window && Notification.permission === 'default') {
      Notification.requestPermission();
    }
    const Ctx = window.AudioContext || window.webkitAudioContext;
    if (Ctx) {
      const ctx = window.__gymTimerAudioCtx || (window.__gymTimerAudioCtx = new Ctx());
      if (ctx.state === 'suspended') ctx.resume();
    }
  } catch (_) {}
})();
""",
      ]);
    } catch (_) {}
  }

  void _showWebTimerNotification() {
    if (!kIsWeb) return;
    final title = jsonEncode(AppL.getBackToWorkout);
    final body = jsonEncode('');
    try {
      js.context.callMethod('eval', [
        """
(() => {
  try {
    if (!('Notification' in window)) return;
    const show = () => new Notification($title, {
      body: $body,
      tag: 'gymapp-rest-timer',
      renotify: true,
    });
    if (Notification.permission === 'granted') {
      show();
    } else if (Notification.permission !== 'denied') {
      Notification.requestPermission().then((permission) => {
        if (permission === 'granted') show();
      });
    }
  } catch (_) {}
})();
""",
      ]);
    } catch (_) {}
  }

  void _playWebTimerBeep() {
    if (!kIsWeb) return;
    try {
      js.context.callMethod('eval', [
        """
(() => {
  try {
    const Ctx = window.AudioContext || window.webkitAudioContext;
    if (!Ctx) return;
    const ctx = window.__gymTimerAudioCtx || (window.__gymTimerAudioCtx = new Ctx());
    const base = ctx.currentTime + 0.01;
    [740, 740, 880].forEach((freq, index) => {
      const offset = index * 0.35;
      const osc = ctx.createOscillator();
      const gain = ctx.createGain();
      osc.type = 'sine';
      osc.frequency.value = freq;
      gain.gain.setValueAtTime(0.0001, base + offset);
      gain.gain.exponentialRampToValueAtTime(0.12, base + offset + 0.02);
      gain.gain.exponentialRampToValueAtTime(0.0001, base + offset + 0.28);
      osc.connect(gain);
      gain.connect(ctx.destination);
      osc.start(base + offset);
      osc.stop(base + offset + 0.30);
    });
    if (ctx.state === 'suspended') ctx.resume();
  } catch (_) {}
})();
""",
      ]);
    } catch (_) {}
  }

  void _vibrateWebTimer() {
    if (!kIsWeb) return;
    try {
      js.context.callMethod('eval', [
        "try { if (navigator.vibrate) navigator.vibrate([0, 500, 200, 500, 200, 500]); } catch (_) {}",
      ]);
    } catch (_) {}
  }

  String _formatWeightLabel(double kg) =>
      '${formatWeightValue(kg, usePounds: _displayInPounds)} ${_displayInPounds ? 'lb' : 'kg'}';

  // Stesso metro del grafico Andamento: somma delle serie migliori degli esercizi rifatti, oggi contro la volta scorsa.
  // Variazione in %, null se nessun esercizio ha una volta scorsa. La usano riepilogo e card da condividere.
  double? _sessionProgressPct() {
    double curr = 0, prev = 0;
    for (final ex in _allCompletedExercises) {
      final p = bestSet(_previousResults[ex['exercise']]);
      final c = bestSet(ex['series'] as List?);
      if (p == null || c == null) continue;
      curr += c.score;
      prev += p.score;
    }
    return prev > 0 ? (curr / prev - 1) * 100 : null;
  }

  // Ritorna lista dettagli miglioramenti per esercizio
  /// Dettaglio serie per serie: pagina vera (era un dialog di sole righe di testo), una card per esercizio
  /// con foto, kg e reps in _pill e la differenza con la stessa serie della volta scorsa.
  void _showDettagliMiglioramenti(BuildContext ctx) {
    final byName = {for (final e in widget.day.exercises) e.name: e};
    Navigator.of(ctx).push(MaterialPageRoute(builder: (c) {
      final dark = _isDarkCtx(c);
      final fg = dark ? Colors.white : Colors.black87;
      final muted = dark ? Colors.white54 : Colors.black54;
      final up = dark ? const Color(0xFF4CD97B) : const Color(0xFF1E8E4E);
      final down = dark ? const Color(0xFFFF6B6B) : const Color(0xFFC62828);

      Widget card(Map ex) {
        final name = ex['exercise'] as String;
        final cfg = byName[name];
        final gif = exerciseGifPath(name, cfg?.gifFilename);
        final series = ex['series'] as List;
        final prev = _previousResults[name];
        final ph = Icon(Icons.fitness_center, color: Colors.black26, size: 24);
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: dark ? const Color(0xFF111113) : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: dark ? Colors.white12 : Colors.black12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                    clipBehavior: Clip.antiAlias,
                    child: gif == null
                        ? ph
                        : Image.asset(gif, fit: BoxFit.contain, errorBuilder: (_, __, ___) => ph),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      localizedExerciseName(name),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: fg, height: 1.15),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              for (int si = 0; si < series.length; si++)
                Builder(builder: (_) {
                  final w = ((series[si] as Map)['w'] as num).toDouble();
                  final r = ((series[si] as Map)['r'] as num).toInt();
                  String? delta;
                  Color deltaColor = muted;
                  if (prev != null && si < prev.length) {
                    final pw = (prev[si]['w'] as num).toDouble();
                    final pr = (prev[si]['r'] as num).toInt();
                    final dW = w - pw, dR = r - pr;
                    final dS = setScore(w, r) - setScore(pw, pr); // il peso conta più delle reps
                    delta = [
                      if (dW.abs() > 0.05) '${dW > 0 ? '+' : '-'}${_formatWeightLabel(dW.abs())}',
                      if (dR != 0) '${dR > 0 ? '+' : ''}$dR reps',
                    ].join('  ');
                    if (delta.isEmpty) delta = '=';
                    deltaColor = dS > 0.01 ? up : (dS < -0.01 ? down : muted);
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 34,
                          child: Text('S${si + 1}',
                              style: TextStyle(color: muted, fontSize: 13, fontWeight: FontWeight.w800)),
                        ),
                        Expanded(
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              if (w > 0) _pill(c, _formatWeightLabel(w), fontSize: 14),
                              _pill(c, '$r reps', fontSize: 14),
                            ],
                          ),
                        ),
                        if (delta != null)
                          Text(delta, style: TextStyle(color: deltaColor, fontSize: 14, fontWeight: FontWeight.w800)),
                      ],
                    ),
                  );
                }),
            ],
          ),
        );
      }

      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(c),
          ),
          title: Text(AppL.workoutSummary),
        ),
        body: SafeArea(
          top: false,
          child: _belowFold(
            ad: const _SelfNativeAd(kWorkoutRecapNativeAdUnitId),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            children: [for (final ex in _allCompletedExercises) card(ex)],
          ),
        ),
      );
    }));
  }

  Future<void> _showDemoRecapDialog() async {
    await coachDialog(context, 'fine', AppL.demoCompleteBody, ok: AppL.startRealWorkout);
    if (mounted) Navigator.pop(context);
  }

  bool _finished = false;
  // il badge di oggi si sblocca quando il riepilogo si vede davvero, cioè dopo l'interstitial
  bool _unlockReady = false;
  bool _condiviso = false; // aperta la card: il dito sul pulsante ha finito

  // Pubblicità e promemoria donazione a fine allenamento; il riepilogo è già la schermata del motore.
  void _afterFinish() {
    void unlock() {
      if (!mounted) return;
      setState(() => _unlockReady = true);
      _invitaACondividere();
    }
    if (!kIsWeb) {
      // lo storico contiene già questo allenamento
      if (sessioniFatte(widget.history) > kNoInterstitialSessions) {
        AdManager.instance.showInterstitialThenRun(unlock);
      } else {
        unlock();
      }
      return;
    }
    unlock();
    if (kWebDonationLockEnabled) {
      _recordWebDonationPromptIfNeeded();
    } else {
      maybeShowVoluntaryDonationReminder(
        context,
        record: sessionRecords(widget.history, _allCompletedExercises, _sessionId).isNotEmpty,
      );
    }
  }

  /// A fine allenamento il coach propone la sharecard (sul web non c'è). Dopo un «no» torna a chiederlo
  /// per i record, altrimenti dopo due settimane; il dito sul pulsante Condividi c'è sempre.
  Future<void> _invitaACondividere() async {
    if (kIsWeb || widget.demoMode) return;
    final record = sessionRecords(widget.history, _allCompletedExercises, _sessionId).isNotEmpty;
    final prefs = await SharedPreferences.getInstance();
    final no = DateTime.tryParse(prefs.getString('coach_share_no') ?? '');
    if (!record && no != null && DateTime.now().difference(no).inDays < 14) return;
    await Future<void>.delayed(const Duration(milliseconds: 1500)); // prima si guarda il riepilogo
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final si = await coachDialog(context, 'condividi', record ? AppL.coachShare : AppL.coachShareDone, ok: AppL.share, no: AppL.coachLinkNo);
    if (si == false) await prefs.setString('coach_share_no', DateTime.now().toIso8601String());
    if (si == true && mounted) await _shareWorkoutResult(context);
  }

  /// Serie migliorate oggi rispetto alla stessa serie della volta scorsa (stesso metro di Dettagli):
  /// per esercizio, (numero serie, kg × reps di oggi, differenza).
  List<(String, List<(int, String, String, double)>)> _improvements() {
    final out = <(String, List<(int, String, String, double)>)>[];
    for (final ex in _allCompletedExercises) {
      final name = ex['exercise'] as String;
      final prev = _previousResults[name];
      if (prev == null) continue;
      final curr = ex['series'] as List;
      final sets = <(int, String, String, double)>[];
      for (var i = 0; i < curr.length && i < prev.length; i++) {
        final w = ((curr[i] as Map)['w'] as num).toDouble();
        final r = ((curr[i] as Map)['r'] as num).toInt();
        final pw = (prev[i]['w'] as num).toDouble();
        final pr = (prev[i]['r'] as num).toInt();
        final gain = setScore(w, r) - setScore(pw, pr);
        if (gain <= 0.01) continue;
        final dW = w - pw, dR = r - pr;
        final delta = [
          if (dW.abs() > 0.05) '${dW > 0 ? '+' : '-'}${_formatWeightLabel(dW.abs())}',
          if (dR != 0) '${dR > 0 ? '+' : ''}$dR reps',
        ].join('  ');
        sets.add((i + 1, w > 0 ? '${_formatWeightLabel(w)} × $r' : '$r reps', delta, gain));
      }
      if (sets.isNotEmpty) out.add((name, sets));
    }
    return out;
  }

  Widget _buildRecap(BuildContext c) {
    final pct = _sessionProgressPct(); // null = prima volta
    // ponytail: durata dall'avvio (_sessionId = ms di inizio, sopravvive alla ripresa); oltre 4 h
    // è un allenamento ripreso il giorno dopo e il numero non dice nulla, quindi non si mostra.
    final minutes = _fine
        .difference(DateTime.fromMillisecondsSinceEpoch(int.tryParse(_sessionId) ?? 0))
        .inMinutes;
    IconData perfIcon;
    Color perfColor;
    String perfLabel;
    // la % è la stessa del grafico Andamento e della card da condividere
    final pctLabel = pct == null ? '' : '${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(1)}%';
    if (pct == null) {
      perfIcon = Icons.fitness_center;
      perfColor = Theme.of(c).colorScheme.primary;
      perfLabel = AppL.firstSession;
    } else if (pct >= 0.05) {
      perfIcon = Icons.trending_up;
      perfColor = const Color(0xFF4CD97B);
      perfLabel = AppL.improving;
    } else if (pct <= -0.05) {
      perfIcon = Icons.trending_down;
      perfColor = const Color(0xFFFF6B6B);
      perfLabel = AppL.declining;
    } else {
      perfIcon = Icons.trending_flat;
      perfColor = const Color(0xFFE0A458);
      perfLabel = AppL.plateau;
    }
    final dark = _isDarkCtx(context);
    final primary = Theme.of(c).colorScheme.primary;
    final fg = dark ? Colors.white : Colors.black87;
    final muted = dark ? Colors.white54 : Colors.black54;
    final cardBg = dark ? const Color(0xFF111113) : Colors.white;
    final cardBorder = dark ? Colors.white12 : Colors.black12;
    final records = sessionRecords(widget.history, _allCompletedExercises, _sessionId);
    final improved = _improvements();
    final green = dark ? const Color(0xFF4CD97B) : const Color(0xFF1E8E4E);
    final showDuration = minutes > 0 && minutes <= 240;
    final cycleComplete = _streakDoneCount >= _streakTotalCount && _streakTotalCount > 0;

    final heroCard = Container(
      width: double.infinity,
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cardBorder),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        // solo figli Positioned: lo Stack non ha altezza intrinseca, la decide il contenitore esterno
        child: Stack(
          children: [
            Positioned.fill(child: _recapCollage()),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              // la sfumatura segue l'altezza del testo: il titolo bianco non finisce mai sulla GIF chiara
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 36, 14, 14),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0, 0.3, 1],
                    colors: [Colors.transparent, Color(0xB3000000), Color(0xE6000000)],
                  ),
                ),
                child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _Coach('fine', height: MediaQuery.textScalerOf(context).scale(1) > 1.15 ? 110 : 160),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          AppL.workoutComplete,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w900,
                            height: 1.1,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          localizeMixedLabel(widget.day.dayName),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        _Fumetto(
                          records.isNotEmpty
                              ? AppL.coachRecord
                              : improved.isNotEmpty
                              ? AppL.coachBetter.replaceAll('{n}', '${improved.length}')
                              : AppL.coachSame,
                          size: 14,
                        ),
                      ],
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

    final unitStyle = TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: muted);
    final durationTile = _recapTile(
      Icons.timer_outlined,
      AppL.workoutDuration,
      '',
      richValue: TextSpan(
        children: minutes >= 60
            ? [
                TextSpan(text: '${minutes ~/ 60}'),
                TextSpan(text: ' h ', style: unitStyle),
                TextSpan(text: '${minutes % 60}'),
                TextSpan(text: ' min', style: unitStyle),
              ]
            : [
                TextSpan(text: '$minutes'),
                TextSpan(text: ' min', style: unitStyle),
              ],
      ),
    );
    final progressTile = _recapTile(
      perfIcon,
      pct == null ? '' : perfLabel,
      pct == null ? perfLabel : pctLabel,
      color: perfColor,
      phrase: pct == null,
    );

    final recBy = {for (final r in records) r.exercise: r};
    final impBy = {for (final (name, sets) in improved) name: sets};
    final seriesByName = {
      for (final ex in _allCompletedExercises) ex['exercise'] as String: ex['series'] as List,
    };
    final improvedNames = [...recBy.keys, ...impBy.keys.where((n) => !recBy.containsKey(n))];

    // È la schermata del motore a fine allenamento: niente riquadro verde «Esercizio completato» sotto,
    // e il tasto indietro esce dal motore invece di chiudere un dialog.
    return Scaffold(
      backgroundColor: Theme.of(c).scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              // ponytail: contenuto alto almeno quanto lo schermo, la pubblicità sta sotto e si vede solo scorrendo
              child: LayoutBuilder(
                builder: (_, box) {
                  final isWide = box.maxWidth >= 540;
                  // la foto è la parte più grande; badge e testi alla loro misura naturale (utente 2026-12-08).
                  // La foto prende tutto lo spazio che resta (schermata a tutto schermo, utente 2026-12-10):
                  // heroMin è solo il minimo quando il contenuto è lungo e si scorre.
                  final heroMin = (isWide
                      ? (box.maxHeight * 0.28).clamp(170.0, 280.0)
                      : (box.maxHeight * 0.26).clamp(150.0, 260.0)) * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);
                  final minPageH = scala.max(0.0, box.maxHeight - 24.0);
                  final badgeAreaW = scala.max(120.0, box.maxWidth - 66.0);
                  final pillsMaxW = scala.max(180.0, (box.maxWidth - 60.0) * 0.52);

                  return SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(minHeight: minPageH),
                          // tutto alla misura naturale tranne la foto, che prende lo spazio che resta (prima lo
                          // prendeva il riquadro microciclo e i badge diventavano enormi). IntrinsicHeight: se
                          // sovrastima i Wrap di chip, l'eccesso va nella foto, non in un vuoto.
                          child: IntrinsicHeight(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (isWide)
                                  Expanded(
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(
                                          flex: 5,
                                          child: ConstrainedBox(
                                            constraints: BoxConstraints(minHeight: heroMin),
                                            child: heroCard,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          flex: 4,
                                          child: showDuration
                                              ? Column(
                                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                                  children: [
                                                    Expanded(child: durationTile),
                                                    const SizedBox(height: 10),
                                                    Expanded(child: progressTile),
                                                  ],
                                                )
                                              : progressTile,
                                        ),
                                      ],
                                    ),
                                  )
                                else ...[
                                  Expanded(
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(minHeight: heroMin),
                                      child: heroCard,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  IntrinsicHeight(
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        if (showDuration) ...[
                                          Expanded(child: durationTile),
                                          const SizedBox(width: 10),
                                        ],
                                        Expanded(child: progressTile),
                                      ],
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 10),
                                // microciclo: streak in stile home e badge, alla sua altezza naturale
                                Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                                    decoration: BoxDecoration(
                                      color: cardBg,
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(
                                        color: _currentStreak > 0 || _streakDoneCount > 0
                                            ? const Color(0xFFFF6B00).withAlpha(80)
                                            : cardBorder,
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        Row(
                                          crossAxisAlignment: CrossAxisAlignment.center,
                                          children: [
                                            Expanded(
                                              child: Text(
                                                '$_streakDoneCount/$_streakTotalCount ${AppL.thisMicrocycleLabel}'.toUpperCase(),
                                                style: TextStyle(
                                                  color: muted,
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w800,
                                                  letterSpacing: 1.2,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              crossAxisAlignment: CrossAxisAlignment.center,
                                              children: [
                                                const Icon(Icons.local_fire_department_rounded, size: 26, color: Colors.orange),
                                                const SizedBox(width: 2),
                                                Text(
                                                  '$_currentStreak',
                                                  style: const TextStyle(
                                                    color: Colors.orange,
                                                    fontSize: 30,
                                                    fontWeight: FontWeight.w900,
                                                    height: 1.0,
                                                  ),
                                                ),
                                                if (_currentStreak > 0) ...[
                                                  const SizedBox(width: 4),
                                                  Text(
                                                    AppL.microAbbr,
                                                    style: TextStyle(
                                                      color: dark ? Colors.orange.withAlpha(200) : const Color(0xFFD95B00),
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.w800,
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ],
                                        ),
                                        if (widget.allSessionNames.isNotEmpty) ...[
                                          const SizedBox(height: 12),
                                          Center(child: _recapBadges(badgeAreaW)),
                                        ],
                                        const SizedBox(height: 10),
                                        Text(
                                          cycleComplete
                                              ? AppL.microcycleCompleteStreak
                                              : AppL.completeMoreSessions
                                                  .replaceAll('{n}', '${_streakTotalCount - _streakDoneCount}'),
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: cycleComplete
                                                ? (dark ? Colors.orange : const Color(0xFFD95B00))
                                                : (dark ? Colors.white70 : Colors.black54),
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            height: 1.3,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                // migliorati e record in un solo riquadro: una riga per esercizio, coppa sui record,
                                // pesi e reps sempre in due _pill separati; il dettaglio serie per serie è in «Dettagli»
                                if (improvedNames.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                                    decoration: BoxDecoration(
                                      color: cardBg,
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(color: green.withAlpha(dark ? 90 : 110)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          AppL.improvedToday.toUpperCase(),
                                          style: TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 11,
                                            letterSpacing: 1.2,
                                            color: green,
                                          ),
                                        ),
                                        for (int idx = 0; idx < improvedNames.length; idx++)
                                          Builder(builder: (_) {
                                            final name = improvedNames[idx];
                                            final rec = recBy[name];
                                            final sets = impBy[name];
                                            final best = sets == null || sets.isEmpty
                                                ? null
                                                : sets.reduce((a, b) => b.$4 > a.$4 ? b : a);
                                            double w = 0;
                                            int r = 0;
                                            if (rec != null) {
                                              w = rec.w;
                                              r = rec.r;
                                            } else if (best != null) {
                                              final sList = seriesByName[name];
                                              final si = best.$1 - 1;
                                              if (sList != null && si >= 0 && si < sList.length) {
                                                final s = sList[si] as Map;
                                                w = (s['w'] as num).toDouble();
                                                r = (s['r'] as num).toInt();
                                              }
                                            }
                                            final pillItems = [
                                                if (w > 0) _pill(context, _formatWeightLabel(w), fontSize: 15),
                                                _pill(context, '$r reps', fontSize: 15),
                                                if (best != null && best.$3.isNotEmpty)
                                                  Padding(
                                                    padding: const EdgeInsets.only(left: 2),
                                                    child: Text(
                                                      best.$3,
                                                      style: TextStyle(
                                                        fontSize: 14,
                                                        color: green,
                                                        fontWeight: FontWeight.w800,
                                                      ),
                                                    ),
                                                  ),
                                            ];
                                            // largo: una riga che si rimpicciolisce se serve. Un Wrap dentro la Row fa
                                            // sovrastimare l'altezza intrinseca (~26 dp a esercizio) e la foto che riempie
                                            // lo schermo spingeva il resto oltre il bordo.
                                            final Widget pills = isWide
                                                ? FittedBox(
                                                    fit: BoxFit.scaleDown,
                                                    alignment: Alignment.centerRight,
                                                    child: Row(
                                                      mainAxisSize: MainAxisSize.min,
                                                      spacing: 6,
                                                      children: pillItems,
                                                    ),
                                                  )
                                                : Wrap(
                                                    spacing: 6,
                                                    runSpacing: 6,
                                                    crossAxisAlignment: WrapCrossAlignment.center,
                                                    children: pillItems,
                                                  );
                                            final titleRow = Row(
                                              children: [
                                                Icon(
                                                  rec != null ? Icons.emoji_events_rounded : Icons.trending_up_rounded,
                                                  size: 18,
                                                  color: rec != null ? const Color(0xFFFFAB00) : green,
                                                ),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: Text(
                                                    localizedExerciseName(name),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: fg),
                                                  ),
                                                ),
                                              ],
                                            );
                                            return Padding(
                                              padding: const EdgeInsets.only(top: 10),
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  if (idx > 0) ...[
                                                    Divider(height: 1, color: dark ? Colors.white10 : Colors.black12),
                                                    const SizedBox(height: 10),
                                                  ],
                                                  if (isWide)
                                                    Row(
                                                      crossAxisAlignment: CrossAxisAlignment.center,
                                                      children: [
                                                        Expanded(child: titleRow),
                                                        const SizedBox(width: 12),
                                                        ConstrainedBox(
                                                          constraints: BoxConstraints(maxWidth: pillsMaxW),
                                                          child: pills,
                                                        ),
                                                      ],
                                                    )
                                                  else ...[
                                                    titleRow,
                                                    const SizedBox(height: 6),
                                                    Padding(
                                                      padding: const EdgeInsets.only(left: 26),
                                                      child: pills,
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            );
                                          }),
                                      ],
                                    ),
                                  ),
                                ],
                                if (_allCompletedExercises.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  Material(
                                    color: cardBg,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(16),
                                      side: BorderSide(color: cardBorder),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: InkWell(
                                      onTap: () => _showDettagliMiglioramenti(c),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                                        child: Row(
                                          children: [
                                            Icon(Icons.format_list_bulleted_rounded, color: primary, size: 22),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Text(
                                                AppL.workoutSummary,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: fg),
                                              ),
                                            ),
                                            Icon(Icons.chevron_right_rounded, color: muted),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                                if (kIsWeb && kWebDonationLockEnabled) ...[
                                  const SizedBox(height: 10),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: cardBg,
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(color: primary.withAlpha(80)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          AppL.webMonthlyDonationRequired,
                                          style: TextStyle(
                                            color: primary,
                                            fontWeight: FontWeight.w800,
                                            fontSize: 13,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          AppL.webMonthlyDonationDialogBody,
                                          style: TextStyle(
                                            color: dark ? Colors.white70 : Colors.black87,
                                            fontSize: 12,
                                            height: 1.35,
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: OutlinedButton.icon(
                                                onPressed: openPaypalDonationPage,
                                                icon: const Icon(Icons.open_in_new_rounded),
                                                label: Text(AppL.openPaypal),
                                                style: OutlinedButton.styleFrom(
                                                  foregroundColor: primary,
                                                  side: BorderSide(color: primary),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: ElevatedButton(
                                                onPressed: () async {
                                                  await openPaypalDonationPage();
                                                },
                                                child: Text(
                                                  AppL.donateOnPaypal,
                                                  textAlign: TextAlign.center,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          AppL.noServerAutoVerifyNote,
                                          style: TextStyle(
                                            color: dark ? Colors.white60 : Colors.black54,
                                            fontSize: 11,
                                            height: 1.3,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        // top 24 ≥ padding 12 + 12 tolti da minPageH: con 10 l'annuncio sporgeva di 2 dp sopra i pulsanti
                        _workoutAd('recap', const EdgeInsets.only(top: 24)),
                      ],
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Row(
                children: [
                  if (!kIsWeb) ...[
                    Expanded(
                      child: _TapHere(
                        on: _unlockReady && !_condiviso && !widget.demoMode,
                        dito: true,
                        radius: 14,
                        child: _tonalButton(Icons.share_rounded, AppL.share, primary, () => _shareWorkoutResult(c), height: 52),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primary,
                        foregroundColor: Colors.black,
                        minimumSize: const Size(0, 52),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      ),
                      onPressed: () => Navigator.pop(context),
                      child: Text(
                        AppL.greatWork,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Giorno da salvare su disco: i risultati di oggi nell'ordine della scheda,
  /// non in quello scelto per la sessione.
  Map<String, dynamic> _dayJson() =>
      widget.day.toJson()..['exercises'] = [for (final e in _scheda) e.toJson()];

  /// Esercizi della sessione a blocchi: singolo o superserie intera (stesso gruppo, contigui).
  List<List<ExerciseConfig>> get _blocks {
    final out = <List<ExerciseConfig>>[];
    for (final e in widget.day.exercises) {
      final g = e.supersetGroup;
      if (g > 0 && out.isNotEmpty && out.last.last.supersetGroup == g) {
        out.last.add(e);
      } else {
        out.add([e]);
      }
    }
    return out;
  }

  /// Sposta il blocco [from] in posizione [to], solo per questa sessione (prima di iniziare).
  void _moveBlock(int from, int to) {
    final b = _blocks;
    b.insert(to, b.removeAt(from));
    setState(() {
      widget.day.exercises
        ..clear()
        ..addAll(b.expand((x) => x));
      exI = 0;
      setN = 1;
    });
    _setDrumValues(0, 1);
  }

  /// Schermata iniziale: «Occupato» e l'elenco degli altri esercizi, nell'ordine in cui arriveranno.
  /// Toccandone uno si parte da lui (con la sua superserie), gli altri restano in ordine.
  List<Widget> _upNext(Color accent) {
    final dark = _isDarkCtx(context);
    final muted = dark ? Colors.white54 : Colors.black54;
    final blocks = _blocks;
    Widget thumb(ExerciseConfig e) {
      final g = exerciseGifPath(e.name, e.gifFilename);
      const icon = Icon(Icons.fitness_center, size: 22, color: Colors.black26);
      return g == null ? icon : Image.asset(g, fit: BoxFit.contain, errorBuilder: (_, __, ___) => icon);
    }

    final rows = <Widget>[
      for (var bi = 0; bi < blocks.length; bi++)
        for (final e in blocks[bi])
          if (!identical(e, widget.day.exercises.first))
            InkWell(
              onTap: bi == 0 ? null : () => _moveBlock(bi, 0),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                      child: thumb(e),
                    ),
                    const SizedBox(width: 12),
                    if (blocks[bi].length > 1)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Icon(Icons.link_rounded, size: 16, color: accent),
                      ),
                    Expanded(
                      child: Text(
                        localizedExerciseName(e.name),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: dark ? Colors.white : Colors.black87,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          height: 1.15,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      e.cardioSeconds > 0
                          ? '${(e.cardioSeconds / 60).round()} min'
                          : '${e.targetSets}×${e.repsList.toSet().join('-')}',
                      style: TextStyle(color: muted, fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ),
    ];

    return [
      if (blocks.length > 1) ...[
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () => _moveBlock(0, 1),
          icon: const Icon(Icons.schedule_rounded),
          label: Text(AppL.busyDoSecond),
        ),
      ],
      if (_puoCambiare(widget.day.exercises[exI])) ...[
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _cambiaEsercizio,
          icon: const Icon(Icons.swap_horiz_rounded),
          label: Text(AppL.swapEx),
        ),
      ],
      if (rows.isNotEmpty) ...[
        const SizedBox(height: 22),
        Text(
          AppL.thenInOrder.toUpperCase(),
          style: TextStyle(color: muted, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.2),
        ),
        const SizedBox(height: 8),
        // stile delle card home: un riquadro, righe separate da un filo
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: dark ? const Color(0xFF111113) : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: dark ? Colors.white12 : Colors.black12),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0) Divider(height: 1, indent: 80, color: dark ? Colors.white10 : Colors.black12),
                  rows[i],
                ],
              ],
            ),
          ),
        ),
      ],
    ];
  }

  /// Schermata «Pronto?» prima del primo esercizio: GIF grande in stile home, poi la volta scorsa,
  /// la nota del coach, il via e gli altri esercizi in ordine. Il nativo sta sotto, si vede scorrendo.
  Widget _buildWorkoutReadyScreen(
    ExerciseConfig ex,
    double lastW,
    int lastR,
    bool suggerisciAumento,
    bool suggerisciReps,
    int targetR,
    Color accent,
  ) {
    final dark = _isDarkCtx(context);
    final gifPath = exerciseGifPath(ex.name, ex.gifFilename);
    const placeholder = Icon(Icons.fitness_center, size: 72, color: Colors.black26);
    final nome = Text(
      localizedExerciseName(ex.name),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: dark ? Colors.white : Colors.black87, fontSize: 24, fontWeight: FontWeight.w900, height: 1.1),
    );
    final pagina = LayoutBuilder(
      builder: (ctx, box) {
        // la GIF prende lo spazio: sul Fold esterno quasi metà schermo, sul tablet non oltre 460
        final gifH = (box.maxHeight * 0.42).clamp(190.0, 460.0);
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: scala.max(0.0, box.maxHeight - 20)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // nella prova guidata il coach parla già accanto al pulsante
                    if (widget.demoMode) ...[
                      Text(
                        AppL.getReadyFirstEx.toUpperCase(),
                        style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2),
                      ),
                      const SizedBox(height: 4),
                      nome,
                      const SizedBox(height: 12),
                    ],
                    // le animazioni hanno il fondo bianco: riquadro bianco anche col tema scuro
                    GestureDetector(
                      onTap: () => showExerciseDetail(context, name: ex.name, gifFilename: ex.gifFilename, ex: ex),
                      child: Container(
                        height: gifH,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: dark ? Colors.white12 : Colors.black12),
                        ),
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: gifPath == null
                                  ? placeholder
                                  : Image.asset(gifPath, fit: BoxFit.contain, errorBuilder: (_, __, ___) => placeholder),
                            ),
                            const Positioned(
                              top: 10,
                              right: 10,
                              child: Icon(Icons.open_in_full_rounded, size: 18, color: Colors.black38),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (lastR > 0) ...[
                      const SizedBox(height: 12),
                      _lastVsGoal(ex),
                    ],
                    if (ex.notePT.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 3,
                            height: 16,
                            margin: const EdgeInsets.only(top: 1, right: 8),
                            decoration: BoxDecoration(color: Colors.amber, borderRadius: BorderRadius.circular(2)),
                          ),
                          Expanded(
                            child: Text(
                              'COACH: ${ex.notePT}',
                              style: TextStyle(
                                color: dark ? Colors.amber : const Color(0xFF9A6700),
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 16),
                    _TapHere(
                      on: true,
                      dito: !widget.demoMode,
                      hint: widget.demoMode ? AppL.demoGuideReady : null,
                      coach: 'ciao',
                      child: SizedBox(
                        height: 56,
                        child: ElevatedButton.icon(
                          onPressed: () {
                            if (suggerisciAumento && _showWeightSuggestion) _showSuggestionOverlay(isWeight: true, targetReps: targetR);
                            setState(() {
                              _awaitingFirstExerciseStart = false;
                            });
                          },
                          icon: const Icon(Icons.play_arrow_rounded, size: 26),
                          label: Text(AppL.startFirstEx),
                        ),
                      ),
                    ),
                    ..._upNext(accent),
                  ],
                ),
              ),
              _workoutAd('choose', const EdgeInsets.only(top: 12)),
            ],
          ),
        );
      },
    );
    if (widget.demoMode) return pagina;
    return Column(children: [
      _CoachTesta('ciao', AppL.coachReady, sopra: Padding(padding: const EdgeInsetsDirectional.only(start: 8), child: nome)),
      Expanded(child: pagina),
    ]);
  }

  /// GIF della sessione, prima gli esercizi fatti: stesso collage delle card home (1-2 affiancate, 3-4 in griglia).
  Widget _recapCollage() {
    final done = {for (final e in _allCompletedExercises) e['exercise']};
    final ex = [
      ...widget.day.exercises.where((e) => done.contains(e.name)),
      ...widget.day.exercises.where((e) => !done.contains(e.name)),
    ];
    final paths = ex.map((e) => exerciseGifPath(e.name, e.gifFilename)).whereType<String>().toSet().take(4).toList();
    if (paths.isEmpty) {
      return Container(color: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : const Color(0xFFF4F4F6));
    }
    Widget pic(String p) => Container(
          margin: const EdgeInsets.all(1),
          color: Colors.white,
          child: Image.asset(p, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
        );
    Widget row(List<String> r) => Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final p in r) Expanded(child: pic(p))],
        );
    return paths.length < 3
        ? row(paths)
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [Expanded(child: row(paths.sublist(0, 2))), Expanded(child: row(paths.sublist(2)))],
          );
  }

  Widget _recapTile(
    IconData icon,
    String label,
    String value, {
    Color? color,
    InlineSpan? richValue,
    bool phrase = false,
  }) {
    final dark = _isDarkCtx(context);
    final fg = color ?? (dark ? Colors.white : Colors.black87);
    final muted = dark ? Colors.white54 : Colors.black54;
    final bigStyle = TextStyle(fontSize: 36, fontWeight: FontWeight.w900, color: fg, height: 1.05);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF111113) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: dark ? Colors.white12 : Colors.black12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(icon, size: 15, color: color ?? muted),
              ),
              if (label.isNotEmpty) ...[
                const SizedBox(width: 6),
                // su una riga: «IN MIGLIORAMENTO!» andando a capo si spezzava a metà parola
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      label.toUpperCase(),
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1,
                        color: muted,
                        height: 1.2,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          if (phrase)
            Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: fg, height: 1.15))
          else
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              // maxLines 1: senza, l'altezza intrinseca conta il testo a capo e la tile si allunga (IntrinsicHeight)
              child: richValue != null
                  ? Text.rich(richValue, style: bigStyle, maxLines: 1)
                  : Text(value, style: bigStyle, maxLines: 1),
            ),
        ],
      ),
    );
  }

  /// Badge grandi del microciclo nel riepilogo (1 fila fino a 4-5 giorni, 2 file se sono tanti).
  /// Il giorno appena completato usa [_UnlockBadge] per l'animazione di sblocco.
  Widget _recapBadges(double areaW) {
    final names = widget.allSessionNames;
    if (names.isEmpty) return const SizedBox.shrink();
    final n = names.length;
    const gap1 = 10.0;
    final singleSize = (areaW - gap1 * (n - 1)) / n;
    final lines = (n > 4 && singleSize < 46.0) ? 2 : 1;
    final perRow = (n / lines).ceil();
    final gap = lines == 1 ? 10.0 : 8.0;
    // badge misurati: prima dominavano lo schermo (utente 2026-12-08)
    final maxSize = lines == 1 ? (areaW >= 480 ? 72.0 : 56.0) : 48.0;
    final size = scala.min(maxSize, scala.max(16.0, (areaW - gap * (perRow - 1)) / perRow));
    final today = widget.day.dayName;

    Widget item(int i) {
      final name = names[i];
      final done = _streakDoneNames.contains(name);
      if (name == today) {
        return _UnlockBadge(key: ValueKey('recap_unlock_$i'), size: size, unlocked: done && _unlockReady);
      }
      return _UnlockBadge.face(size: size, lit: done ? 1.0 : 0.0);
    }

    Widget buildRow(int start, int end) => Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (int i = start; i < end; i++) ...[
              if (i > start) SizedBox(width: gap),
              item(i),
            ],
          ],
        );

    if (lines == 1) return buildRow(0, n);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        buildRow(0, perRow),
        const SizedBox(height: 10),
        buildRow(perRow, n),
      ],
    );
  }

  Future<void> _shareWorkoutResult(BuildContext ctx) async {
    setState(() => _condiviso = true);
    final startMs = int.tryParse(_sessionId);
    final rawMins = startMs == null
        ? 0
        : _fine
            .difference(DateTime.fromMillisecondsSinceEpoch(startMs))
            .inMinutes;
    final durationMinutes = rawMins > 0 && rawMins <= 240 ? rawMins : null;
    final records = sessionRecords(
      widget.history,
      _allCompletedExercises,
      _sessionId,
    );
    await showModalBottomSheet(
      useSafeArea: true,
      context: ctx,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (c) {
        // stessa % del riepilogo e del grafico Andamento
        final progressPct = _sessionProgressPct();
        return _WorkoutShareSheet(
          exercises: List.from(_allCompletedExercises),
          previousResults: Map<String, List<Map<String, dynamic>>>.from(_previousResults),
          durationMinutes: durationMinutes,
          records: records,
          usePounds: _displayInPounds,
          streak: _currentStreak,
          accent: Theme.of(ctx).colorScheme.primary,
          streakDoneNames: Set<String>.from(_streakDoneNames),
          progressPercent: progressPct,
          allSessionNames: List<String>.from(widget.allSessionNames),
          gifs: {for (final e in widget.day.exercises) e.name: e.gifFilename},
        );
      },
    );
  }

  // Avvia il timer al primo tocco — se è già attivo non fa nulla
  void _avviaTimerSeNonAttivo(int sec) {
    if (timerActive) return; // già in corso, non azzerare
    _triggerTimer(sec, force: true);
  }

  // Avvia timer con il tempo specificato; se il timer è attivo con tempo diverso, lo sostituisce
  void _avviaTimerConTempo(int sec) {
    if (timerActive && _maxTime == sec) return;
    _bgTimer?.cancel();
    _stopCardioTimer();
    timerActive = false;
    setState(() { _maxTime = sec; });
    _avviaTimerSeNonAttivo(sec);
  }

  // Pre-avvia il timer di pausa inter-esercizio se siamo sull'ultima serie
  void _avviaPausaSeUltimaSerie() {
    if (!mounted || isRestingFullScreen) return;
    final ex = widget.day.exercises[exI];
    if (setN < ex.targetSets) return;
    if (eserciziCompletati.contains(_slot(ex))) return;
    if (ex.supersetGroup > 0) return; // le superserie gestiscono il timer in modo diverso
    final pause = ex.interExercisePause > 0 ? ex.interExercisePause : 120;
    _avviaTimerConTempo(pause);
  }

  String _kg(double w) => '${formatWeightValue(w, usePounds: _displayInPounds)} ${_displayInPounds ? 'lb' : 'kg'}';

  /// Avvicinamento possibile: esercizio a serie non ancora iniziato, fuori dalle superserie.
  bool _puoAvvicinamento(ExerciseConfig ex) =>
      !widget.demoMode && !ex.isCardio && ex.supersetGroup == 0 && setN == 1 &&
      currentExSeries.isEmpty && _warmup.isEmpty && !eserciziCompletati.contains(_slot(ex));

  /// Propone l'avvicinamento al top set: da solo sugli esercizi scelti nella scheda (una volta), a mano dall'icona.
  void _forseProponiAvvicinamento({bool manuale = false}) {
    if (isRestingFullScreen || _showWorkoutReadyScreen) return;
    final ex = widget.day.exercises[exI];
    if (!_puoAvvicinamento(ex)) return;
    if (!manuale && (!ex.warmup || !_warmupAsked.add(ex.name))) return;
    // ponytail: senza storico non c'è un top set da cui partire, niente proposta
    final top = _plan(ex, 1).kg;
    final step = ex.useQuarterStep ? 1.25 : ex.useEvenStep ? 2.0 : ex.useSingleStep ? 1.0 : 2.5;
    final info = exerciseInfoFor(ex.name, ex.gifFilename);
    final bar = RegExp('barbell|bilanciere', caseSensitive: false)
        .hasMatch('${ex.name} ${info?.name ?? ''} ${info?.nameEn ?? ''}');
    final sets = warmupSets(top, step: step, bar: bar);
    if (sets.isEmpty) {
      if (manuale) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppL.warmupNoTop)));
      return;
    }
    final at = exI;
    Widget riga(BuildContext ctx, String n, double kg, String reps, String pausa, {bool top = false}) {
      final accent = Theme.of(ctx).colorScheme.primary;
      final muted = _isDarkCtx(ctx) ? Colors.white60 : Colors.black54;
      return Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: top ? accent.withAlpha(30) : (_isDarkCtx(ctx) ? Colors.white.withAlpha(10) : Colors.black.withAlpha(8)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(children: [
          SizedBox(
            width: 24,
            child: top
                ? Icon(Icons.star_rounded, size: 18, color: accent)
                : Text(n, style: TextStyle(color: muted, fontWeight: FontWeight.w800)),
          ),
          Expanded(
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              _pill(ctx, _kg(kg), fontSize: 15, color: top ? accent : null),
              if (reps.isNotEmpty) _pill(ctx, reps, fontSize: 15, color: top ? accent : null),
            ]),
          ),
          if (pausa.isNotEmpty) ...[
            Icon(Icons.timer_outlined, size: 14, color: muted),
            const SizedBox(width: 4),
            Text(pausa, style: TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w600)),
          ],
        ]),
      );
    }

    final reps = _plan(ex, 1).target;
    showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(children: [
          _exThumb(ex.name, ex.gifFilename, size: 52),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(AppL.warmupSwitch, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, height: 1.15)),
              Text(
                localizedExerciseName(ex.name),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: _isDarkCtx(ctx) ? Colors.white60 : Colors.black54),
              ),
            ]),
          ),
        ]),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, w) in sets.indexed) riga(ctx, '${i + 1}', w.w, '${w.r} reps', '${w.rest}″'),
                riga(ctx, '', top, reps > 0 ? '$reps reps' : '', '', top: true),
                const SizedBox(height: 4),
                Text(
                  AppL.warmupMsg,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: _isDarkCtx(ctx) ? Colors.white60 : Colors.black54),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(AppL.skip)),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text(AppL.warmupStart)),
        ],
      ),
    ).then((ok) {
      if (ok == true && mounted && exI == at && currentExSeries.isEmpty) {
        setState(() {
          _warmup = List.of(sets);
          _warmupTot = sets.length;
        });
      }
    });
  }

  /// Serie di avvicinamento fatta: non si salva, parte il suo recupero.
  void _fattaAvvicinamento() {
    final s = _warmup.removeAt(0);
    setState(() => isRestingFullScreen = true);
    _triggerTimer(s.rest, force: true);
  }

  Widget _buildWarmupPanel(Color accent) {
    final s = _warmup.first;
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${AppL.warmupUpper} ${_warmupTot - _warmup.length + 1}/$_warmupTot',
              style: TextStyle(color: accent, fontSize: 14, letterSpacing: 3, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 18),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 14,
              runSpacing: 10,
              children: [_pill(context, _kg(s.w), fontSize: 34), _pill(context, '${s.r} reps', fontSize: 34)],
            ),
            const SizedBox(height: 14),
            TextButton(onPressed: () => setState(() => _warmup = []), child: Text(AppL.skip.toUpperCase())),
          ],
        ),
      ),
    );
  }

  void _cambiaEsercizioMethod(int nuovoIndice) {
    _shownSuggestions.clear();
    _stopCardioTimer();
    setState(() {
      _warmup = [];
      widget.day.exercises[exI].results = List.from(currentExSeries);
      exI = nuovoIndice;
      var nuovoEx = widget.day.exercises[exI];
      currentExSeries = List.from(nuovoEx.results);
      if (eserciziCompletati.contains(_slot(nuovoEx))) {
        setN = nuovoEx.targetSets;
      } else {
        setN = currentExSeries.length + 1;
      }
    });
    _setDrumValues(nuovoIndice, setN);
    _renewInlineAd();
  }

  void _triggerTimer(int sec, {bool force = false}) {
    // Se il timer è già attivo e NON stiamo forzando, usciamo subito
    // SENZA cancellare il timer che sta correndo.
    if (timerActive && !force) return;
    if (!_autoStartTimer && !force) return;
    _prepareWebTimerFeedback();

    _bgTimer?.cancel();
    _stopCardioTimer();

    // 1. Calcoliamo l'orario esatto di fine
    _endTime = DateTime.now().add(Duration(seconds: sec));

    setState(() {
      _bgCounter = sec;
      _maxTime = sec;
      timerActive = true;
    });

    final timerRunId = _newTimerRunId();
    _timerRunId = timerRunId;

    // 2. Programmiamo la notifica finale (Future.delayed) e mostriamo countdown
    _programmaNotificaFine(sec, timerRunId);
    _aggiornaCountdown(
      sec,
      timerRunId,
    ); // countdown iniziale nel pannello notifiche

    // 3. Timer visivo
    _bgTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (timerRunId != _timerRunId || _endTime == null) {
        t.cancel();
        return;
      }

      final remaining = _endTime!.difference(DateTime.now()).inSeconds;

      if (remaining <= 0) {
        // In background ci pensa Android (TimerFinishedReceiver): togliere qui il countdown toglierebbe
        // anche la sua scadenza, cioè l'avviso.
        if (_appLifecycleState == AppLifecycleState.resumed) {
          if (DateTime.now().difference(_endTime!).inSeconds < 2) {
            _clearCountdownNotification();
            _showTimerFinishedNotificationNow();
          } else {
            _clearTimerNotifications(); // rientro a recupero già finito: avviso già dato
          }
        }
        _eseguiFeedbackFineTimer();
        t.cancel();
        if (mounted) {
          setState(() {
            timerActive = false;
            isRestingFullScreen = false;
            _bgCounter = 0;
            _endTime = null;
          });
        }
      } else {
        if (mounted) {
          setState(() {
            _bgCounter = remaining;
          });
        }
      }
    });
  }

  // Suono di avviso tramite ToneGenerator nativo Android
  Future<void> _playBeep() async {
    if (kIsWeb) {
      _playWebTimerBeep();
      return;
    }
    try {
      await _gymFileChannel.invokeMethod('playAlarm', {
        'type': _alarmSoundType,
        'path': _alarmSoundPath,
      });
    } catch (e) {
      debugPrint("Errore beep: $e");
    }
  }

  void _eseguiFeedbackFineTimer() async {
    if (kIsWeb) {
      _showWebTimerNotification();
      if (_timerSoundEnabled) _playWebTimerBeep();
      if (_vibrationEnabled) _vibrateWebTimer();
    } else {
      if (_timerSoundEnabled) _playBeep();
      if (_vibrationEnabled && (await Vibration.hasVibrator()) == true) {
        Vibration.vibrate(pattern: [0, 500, 200, 500, 200, 500]);
      }
      HapticFeedback.heavyImpact();
      Future.delayed(
        const Duration(milliseconds: 300),
        () => HapticFeedback.heavyImpact(),
      );
    }
  }

  void _stopCardioTimer() {
    _cardioCountdownTimer?.cancel();
    _cardioCountdownTimer = null;
    _cardioTimerRunning = false; // altrimenti il pulsante resta bloccato al cardio dopo
  }

  void _startCardioCountdown() {
    final ex = widget.day.exercises[exI];
    final secs = ex.cardioSeconds;
    _cardioCountdownTimer?.cancel();
    setState(() {
      _cardioCountdownRemaining = secs;
      _cardioTimerRunning = true;
    });
    // sull'orario di fine: a schermo spento il timer può fermarsi, il tempo no
    final end = DateTime.now().add(Duration(seconds: secs));
    _cardioCountdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) { t.cancel(); return; }
      final left = (end.difference(DateTime.now()).inMilliseconds / 1000).round();
      if (left > 0) {
        setState(() => _cardioCountdownRemaining = left);
        return;
      }
      setState(() {
        _cardioCountdownRemaining = 0;
        _stopCardioTimer();
      });
      _eseguiFeedbackFineTimer();
      wC.text = '0';
      rC.text = '${ex.cardioSeconds}';
      _saveSet();
    });
  }

  String _formatCardioTime(int secs) {
    final m = secs ~/ 60;
    final s = secs % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  Widget _buildCardioCountdownWidget(ExerciseConfig ex, Color accent) {
    final total = ex.cardioSeconds;
    final remaining = _cardioTimerRunning ? _cardioCountdownRemaining : total;
    final progress = total > 0 ? (total - remaining) / total : 0.0;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          _formatCardioTime(remaining),
          style: TextStyle(
            fontSize: 72,
            fontWeight: FontWeight.bold,
            color: accent,
            fontFeatures: const [ui.FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: progress.clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: accent.withAlpha(40),
              valueColor: AlwaysStoppedAnimation<Color>(accent),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _aggiornaJsonSuDisco() async {
    if (widget.demoMode) return;
    final prefs = await SharedPreferences.getInstance();
    String? routineString = prefs.getString('client_routine');

    if (routineString != null) {
      List<dynamic> fullRoutine = jsonDecode(routineString);

      // Cerchiamo il giorno corrente (es. "Push") nella lista globale
      for (int i = 0; i < fullRoutine.length; i++) {
        if (fullRoutine[i]['dayName'] == widget.day.dayName) {
          // Sovrascriviamo il giorno vecchio con quello aggiornato (che ha i nuovi results)
          fullRoutine[i] = _dayJson();
          break;
        }
      }

      // Scriviamo il JSON aggiornato sul telefono
      await prefs.setString('client_routine', jsonEncode(fullRoutine));
      debugPrint("Grafici aggiornati sul disco!");
    }
  }

  void _confermaSerie() {
    final currentEx = widget.day.exercises[exI];
    if (currentEx.isCardio) {
      if (!_cardioTimerRunning) _startCardioCountdown();
      return;
    }
    final double w = double.tryParse(wC.text) ?? -1;
    final int r = int.tryParse(rC.text) ?? 0;
    if (w < 0 || r <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppL.enterKgReps),
          backgroundColor: Colors.orange,
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }
    _setExerciseWeightMode(
      currentEx,
      useQuarterStep: _usesQuarterStepForExercise(currentEx, w),
      useEvenStep: _usesEvenStepForExercise(currentEx, w),
      useSingleStep: _usesSingleStepForExercise(currentEx, w),
    );
    if (!_confirmSeriesEnabled) {
      _saveSet();
      return;
    }

    // Start rest timer immediately so the chip appears on screen during the popup
    final bool _isLastSet = setN >= currentEx.targetSets;
    final int _timerSec = _isLastSet
        ? (currentEx.interExercisePause > 0 ? currentEx.interExercisePause : 120)
        : (currentEx.recoveryTime > 0 ? currentEx.recoveryTime : 90);
    _avviaTimerSeNonAttivo(_timerSec);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          24,
          20,
          24,
          24 + _bottomNavInset(ctx),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: _isDarkCtx(context) ? Colors.white24 : Colors.black26,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      localizedExerciseName(currentEx.name).toUpperCase(),
                      style: TextStyle(
                        color: _isDarkCtx(context) ? Colors.white54 : Colors.black54,
                        fontSize: 12,
                        letterSpacing: 1,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      "${AppL.sets} $setN",
                      style: TextStyle(color: _isDarkCtx(context) ? Colors.white60 : Colors.black54, fontSize: 13),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _pill(ctx, _kg(w), fontSize: 20),
                        const SizedBox(width: 14),
                        _pill(ctx, "$r reps", fontSize: 20),
                      ],
                    ),
                    _workoutAd('confirm', const EdgeInsets.fromLTRB(0, 6, 0, 6)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      // Annulla: il timer continua a scorrere
                      Navigator.pop(ctx);
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _isDarkCtx(context) ? Colors.white54 : Colors.black54,
                      side: BorderSide(color: _isDarkCtx(context) ? Colors.white24 : Colors.black26),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: Text(AppL.cancel.toUpperCase()),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: _TapHere(
                    on: widget.demoMode,
                    radius: 12,
                    child: ElevatedButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      // Il timer è già avviato, _saveSet non deve riavviarlo
                      _saveSet();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF00C853),
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: Text(
                      AppL.saveSeries,
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }



  void _showSuggestionOverlay({required bool isWeight, required int targetReps, bool force = false}) {
    final key = isWeight ? 'peso_$exI' : 'reps_${exI}_${currentExSeries.length}';
    if (!force && _shownSuggestions.contains(key)) return;
    _shownSuggestions.add(key);
    OverlayEntry? entry;
    entry = OverlayEntry(
      builder: (ctx) => _SuggestionOverlay(
        isWeight: isWeight,
        targetReps: targetReps,
        onDismiss: () { entry?.remove(); },
      ),
    );
    Overlay.of(context).insert(entry);
  }

  void _showNewRecordOverlay() {
    HapticFeedback.heavyImpact();
    final overlay = Overlay.of(context);
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _RecordOverlay(
        lang: AppL.lang,
        onDone: () {
          if (entry.mounted) entry.remove();
        },
      ),
    );
    overlay.insert(entry);
    Future.delayed(const Duration(milliseconds: 4300), () {
      if (entry.mounted) entry.remove();
    });
  }

  bool _usesQuarterStepForExercise(ExerciseConfig ex, double fallbackWeight) {
    if (ex.useQuarterStep || ex.useEvenStep || ex.useSingleStep) {
      return ex.useQuarterStep;
    }
    return ex.useQuarterStep || usesQuarterStepIncrement(fallbackWeight);
  }

  bool _usesEvenStepForExercise(ExerciseConfig ex, double fallbackWeight) {
    if (ex.useQuarterStep || ex.useEvenStep || ex.useSingleStep) {
      return ex.useEvenStep;
    }
    if (_displayInPounds || _usesQuarterStepForExercise(ex, fallbackWeight)) {
      return false;
    }
    return usesEvenStepIncrement(fallbackWeight);
  }

  bool _usesSingleStepForExercise(ExerciseConfig ex, double fallbackWeight) {
    if (ex.useQuarterStep || ex.useEvenStep || ex.useSingleStep) {
      return ex.useSingleStep;
    }
    if (_displayInPounds ||
        _usesQuarterStepForExercise(ex, fallbackWeight) ||
        _usesEvenStepForExercise(ex, fallbackWeight)) {
      return false;
    }
    return usesSingleStepIncrement(fallbackWeight);
  }

  void _setExerciseWeightMode(
    ExerciseConfig ex, {
    required bool useQuarterStep,
    required bool useEvenStep,
    required bool useSingleStep,
  }) {
    setState(() {
      ex.useQuarterStep = useQuarterStep;
      ex.useEvenStep = !useQuarterStep && useEvenStep;
      ex.useSingleStep = !useQuarterStep && !useEvenStep && useSingleStep;
    });
    _aggiornaJsonSuDisco();
  }

  bool get _showWorkoutReadyScreen =>
      _awaitingFirstExerciseStart &&
      setN == 1 &&
      currentExSeries.isEmpty &&
      widget.day.exercises.isNotEmpty &&
      !eserciziCompletati.contains(_slot(widget.day.exercises[exI]));


  void _saveSet() async {
    double w = double.tryParse(wC.text) ?? 0.0;
    int r = int.tryParse(rC.text) ?? 0;
    if (w < 0 || r <= 0) return;
    _awaitingFirstExerciseStart = false;
    _demoReps = false; // prova guidata: alla serie dopo si rigirano le reps

    final currentEx = widget.day.exercises[exI];
    // secondo tocco mentre l'ultima serie si sta chiudendo: l'esercizio finirebbe due volte nello storico
    if (eserciziCompletati.contains(_slot(currentEx))) return;
    _lastExecutedExI = exI;

    // Controlla record personale rispetto all'ultima sessione
    final suggest = _getSuggest(currentEx.name, setN);
    final lastW = (suggest['w'] as num?)?.toDouble() ?? 0.0;
    final lastR = (suggest['r'] as num?)?.toInt() ?? 0;
    setState(
      () => _isNewRecord = (lastW > 0 || lastR > 0) && (w > lastW || r > lastR),
    );
    if (_isNewRecord && mounted) {
      _showNewRecordOverlay();
    }

    final entry = {'s': setN, 'w': w, 'r': r};

    // ========== SUPERSERIE / CIRCUITO (round-robin) ==========
    final currentGroup = currentEx.supersetGroup;
    if (currentGroup > 0) {
      _supersetAccumulated.putIfAbsent(exI, () => []);
      _supersetAccumulated[exI]!.add(entry);
      currentEx.results = List<Map<String, dynamic>>.from(_supersetAccumulated[exI]!);

      // Trova confini del gruppo
      int groupStart = exI;
      while (groupStart > 0 &&
          widget.day.exercises[groupStart - 1].supersetGroup == currentGroup) {
        groupStart--;
      }
      int groupEnd = exI;
      while (groupEnd < widget.day.exercises.length - 1 &&
          widget.day.exercises[groupEnd + 1].supersetGroup == currentGroup) {
        groupEnd++;
      }

      int maxRounds = widget.day.exercises
          .sublist(groupStart, groupEnd + 1)
          .map((e) => e.targetSets)
          .reduce((a, b) => a > b ? a : b);
      int maxRecovery = widget.day.exercises
          .sublist(groupStart, groupEnd + 1)
          .map((e) => e.recoveryTime)
          .reduce((a, b) => a > b ? a : b);

      // Prossimo esercizio nel round corrente con ancora serie da fare (gestisce set diversi)
      int? nextExInRound;
      for (int i = exI + 1; i <= groupEnd; i++) {
        if (setN <= widget.day.exercises[i].targetSets) {
          nextExInRound = i;
          break;
        }
      }

      if (nextExInRound != null) {
        // Vai al prossimo esercizio nel round, senza riposo
        _stopCardioTimer();
        setState(() {
          exI = nextExInRound!;
          currentExSeries = List.from(_supersetAccumulated[exI] ?? []);
          _isNewRecord = false;
        });
        _setDrumValues(nextExInRound, setN);
        _renewInlineAd();
      } else if (setN < maxRounds) {
        // Fine del round corrente, riposa e ricomincia al prossimo round
        final nextRound = setN + 1;
        // Trova il primo esercizio del prossimo round (skippa quelli con meno serie)
        int firstExNextRound = groupStart;
        for (int i = groupStart; i <= groupEnd; i++) {
          if (nextRound <= widget.day.exercises[i].targetSets) {
            firstExNextRound = i;
            break;
          }
        }
        _stopCardioTimer();
        setState(() {
          setN = nextRound;
          exI = firstExNextRound;
          currentExSeries = List.from(
            _supersetAccumulated[firstExNextRound] ?? [],
          );
          isRestingFullScreen = true;
          _isNewRecord = false;
        });
        _setDrumValues(firstExNextRound, nextRound);
        _avviaTimerSeNonAttivo(maxRecovery);
      } else {
        // Superserie/Circuito completato! Salva tutti gli esercizi del gruppo
        for (int i = groupStart; i <= groupEnd; i++) {
          final s = List<Map<String, dynamic>>.from(
            _supersetAccumulated[i] ?? [],
          );
          if (s.isNotEmpty) {
            widget.day.exercises[i].results = List<Map<String, dynamic>>.from(s);
            _allCompletedExercises.add(_voceFatta(widget.day.exercises[i], s));
            widget.onDone({
              ..._voceFatta(widget.day.exercises[i], s),
              'date': DateTime.now().toIso8601String(),
              'dayName': widget.day.dayName,
              'session_id': _sessionId,
            });
            if (!eserciziCompletati.contains(_slot(widget.day.exercises[i])))
              eserciziCompletati.add(_slot(widget.day.exercises[i]));
          }
        }
        _supersetAccumulated.clear();
        final bool tuttoFinito =
            eserciziCompletati.length == widget.day.exercises.length;
        if (tuttoFinito) {
          _bgTimer?.cancel();
    _stopCardioTimer();
          await _clearTimerNotifications();
          if (widget.demoMode) {
            if (mounted) _showDemoRecapDialog();
            return;
          }
          if (mounted) setState(() => _finished = true);
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove(
            _inProgressKey,
          ); // Cancella snapshot: permette di rifare l'allenamento
          final routineStr = prefs.getString('client_routine');
          if (routineStr != null) {
            List<dynamic> full = jsonDecode(routineStr);
            for (int i = 0; i < full.length; i++) {
              if (full[i]['dayName'] == widget.day.dayName)
                full[i] = _dayJson();
            }
            await prefs.setString('client_routine', jsonEncode(full));
          }
          // Aggiorna streak
          final streak = await updateStreak(
            widget.day.dayName,
            widget.allSessionNames,
          );
          final sData = await getStreakData();
          scheduleStreakReminder(AppL.lang, force: true); // reset reminder: prossimo in 48h
          // Aggiorna widget home screen
          if (!kIsWeb) {
            try {
              await _gymFileChannel.invokeMethod('updateWidget');
            } catch (_) {}
          }
          if (mounted)
            setState(() {
              _currentStreak= streak;
              _streakDoneCount = sData.done.length;
              _streakTotalCount = widget.allSessionNames.length;
              _streakDoneNames = sData.done;
            });
          if (mounted) _afterFinish();
          return; // Non salvare stato dopo workout completato
        } else if (_nextPendingExerciseIndex(fromExclusive: groupEnd)
            case final nextIndex?) {
          final pause = widget.day.exercises[groupEnd].interExercisePause > 0
              ? widget.day.exercises[groupEnd].interExercisePause
              : 120;
          _stopCardioTimer();
          setState(() {
            exI = nextIndex;
            setN = 1;
            currentExSeries = [];
            isRestingFullScreen = true;
            _isNewRecord = false;
          });
          _setDrumValues(nextIndex, 1);
          _avviaTimerConTempo(pause);
        } else {}
      }
      _persistInProgress();
      return; // Fine branch superserie/circuito
    }

    // ========== ESERCIZIO NORMALE ==========
    currentExSeries.add(entry);
    currentEx.results = List<Map<String, dynamic>>.from(currentExSeries);

    if (setN < currentEx.targetSets) {
      setState(() {
        isRestingFullScreen = true;
        setN++;
      });
      _setDrumValues(exI, setN);
      _avviaTimerSeNonAttivo(currentEx.recoveryTime);
    } else {
      _allCompletedExercises.add(_voceFatta(currentEx, currentExSeries));
      widget.onDone({
        ..._voceFatta(currentEx, currentExSeries),
        'date': DateTime.now().toIso8601String(),
        'dayName': widget.day.dayName,
        'session_id': _sessionId,
      });
      if (!eserciziCompletati.contains(_slot(currentEx))) {
        eserciziCompletati.add(_slot(currentEx));
      }

      final bool tuttoFinito =
          eserciziCompletati.length == widget.day.exercises.length;
      if (tuttoFinito) {
        if (_bgTimer != null) _bgTimer!.cancel();
        _stopCardioTimer();
        await _clearTimerNotifications();
        if (widget.demoMode) {
          if (mounted) _showDemoRecapDialog();
          return;
        }
        if (mounted) setState(() => _finished = true);
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(
          _inProgressKey,
        ); // Cancella snapshot: permette di rifare l'allenamento
        final routineStr = prefs.getString('client_routine');
        if (routineStr != null) {
          List<dynamic> full = jsonDecode(routineStr);
          for (int i = 0; i < full.length; i++) {
            if (full[i]['dayName'] == widget.day.dayName) {
              full[i] = _dayJson();
            }
          }
          await prefs.setString('client_routine', jsonEncode(full));
        }
        // Aggiorna streak
        final streak = await updateStreak(
          widget.day.dayName,
          widget.allSessionNames,
        );
        final sData = await getStreakData();
        scheduleStreakReminder(AppL.lang, force: true); // reset reminder: prossimo in 48h
        if (mounted)
          setState(() {
            _currentStreak = streak;
            _streakDoneCount = sData.done.length;
            _streakTotalCount = widget.allSessionNames.length;
            _streakDoneNames = sData.done;
          });
        if (mounted) _afterFinish();
        return; // Non salvare stato dopo workout completato
      } else if (_nextPendingExerciseIndex(fromExclusive: exI)
          case final nextIndex?) {
        final pauseTime = currentEx.interExercisePause > 0
            ? currentEx.interExercisePause
            : 120;
        _stopCardioTimer();
        setState(() {
          isRestingFullScreen = true;
          exI = nextIndex;
          setN = 1;
          currentExSeries = [];
          _isNewRecord = false;
        });
        _setDrumValues(nextIndex, 1);
        _avviaTimerConTempo(pauseTime);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.orange,
            content: Text(AppL.workoutNotDone),
          ),
        );
      }
    }
    _persistInProgress();
  }

  Future<void> _skipRest() async {
    ++_notifGen; // previene notifica Future.delayed pendente
    _timerRunId = _newTimerRunId();
    _bgTimer?.cancel();
    _stopCardioTimer();
    setState(() {
      isRestingFullScreen = false;
      timerActive = false;
      _bgCounter = 0;
      _endTime = null;
    });
    await _clearTimerNotifications();
  }

  @override
  Widget build(BuildContext context) {
    if (_finished) return _buildRecap(context);
    // 1. DEFINIAMO L'ESERCIZIO ATTUALE
    var ex = widget.day.exercises[exI];

    void _cambiaEsercizio(int nuovoIndice) {
      _cambiaEsercizioMethod(nuovoIndice);
    }

    Widget _buildBoxEsercizioCompletato() {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(30),
        margin: const EdgeInsets.symmetric(vertical: 20),
        decoration: BoxDecoration(
          color: const Color(0xFF00FF88).withOpacity(0.1),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFF00FF88).withOpacity(0.5)),
        ),
        child: Column(
          children: [
            const Icon(Icons.check_circle, color: Color(0xFF00FF88), size: 50),
            const SizedBox(height: 15),
            Text(
              AppL.exerciseComplete,
              style: const TextStyle(
                color: Color(0xFF00FF88),
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              AppL.exerciseCompleteMsg,
              textAlign: TextAlign.center,
              style: TextStyle(color: _isDarkCtx(context) ? Colors.white60 : Colors.black54, fontSize: 12),
            ),
          ],
        ),
      );
    }

    // 2. CALCOLIAMO COSA FARE DOPO(Logica originale)
    if (setN <= ex.targetSets) {
      _infoProssimo =
          "${localizedExerciseName(ex.name).toUpperCase()}\n${AppL.sets} $setN ${AppL.of} ${ex.targetSets}";
      _prossimoNome = ex.name;
    } else if (_nextPendingExerciseIndex(fromExclusive: exI)
        case final nextIndex?) {
      var prossimoEs = widget.day.exercises[nextIndex];
      _infoProssimo =
          "${AppL.changeExercise}:\n${localizedExerciseName(prossimoEs.name).toUpperCase()}";
      _prossimoNome = prossimoEs.name;
    } else {
      _infoProssimo = AppL.workoutComplete;
      _prossimoNome = '';
    }

    // 3. SE IL TIMER È ATTIVO, MOSTRA LA SCHERMATA NERA (Tua logica originale)
    if (isRestingFullScreen) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(AppL.skipUseButton)));
        },
        child: _buildRestUI(),
      );
    }

    // --- DA QUI IN POI CONTINUA IL TUO CODICE ORIGINALE ---
    // var suggest = _getSuggest(ex.name, setN);
    // ... rest of your code ...

    // Suggerimento basato sullo storico (se esiste)
    var suggest = _getSuggest(ex.name, setN);
    double lastW = (suggest['w'] as num?)?.toDouble() ?? 0.0;
    int lastR = (suggest['r'] as num?)?.toInt() ?? 0;

    final plan = _plan(ex, setN);
    bool suggerisciAumento = plan.aumento;
    bool suggerisciReps = plan.provaReps != null;
    // ai pannelli serve il numero da mostrare in "prova N reps"
    final int targetR = plan.provaReps ?? plan.target;
    // Impostata: le ruote partono dalla proposta (peso alzato o rep in più). Suggerita: da kg e reps della
    // volta scorsa, e la ruota da alzare rimbalza finché l'utente non sale. Se la proposta è un peso più basso
    // (oggi non si arriva al target) le ruote ci vanno in tutte e due le modalità.
    final bool suggerita = !_progressionPreset && lastR > 0 && plan.kg >= lastW;
    final double startKg = suggerita ? lastW : plan.kg;
    final int startReps = suggerita ? lastR : plan.reps;

    bool isLastSet = (setN >= ex.targetSets);
    int timeToUse = isLastSet
        ? (ex.interExercisePause > 0 ? ex.interExercisePause : 120)
        : (ex.recoveryTime > 0 ? ex.recoveryTime : 90);
    final Color accent = Theme.of(context).colorScheme.primary;

    // CONTROLLO CRUCIALE: L'esercizio attuale è nella lista dei completati?
    bool giaFatto = eserciziCompletati.contains(_slot(ex));
    if (ex.warmup && !_warmupAsked.contains(ex.name)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _forseProponiAvvicinamento();
      });
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        bool conferma = await _mostraDialogConfermaUscita();
        if (conferma) {
          _bgTimer?.cancel();
    _stopCardioTimer();
          timerActive = false;
          _bgCounter = 0;
          _endTime = null;
          await _clearTimerNotifications();
          if (mounted) Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // FRECCIA SINISTRA
              IconButton(
                icon: const Icon(Icons.chevron_left_rounded, size: 28),
                onPressed: exI <= 0 ? null : () => _cambiaEsercizio(exI - 1),
              ),

              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      localizedExerciseName(ex.name),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, height: 1.1),
                    ),
                    const SizedBox(height: 5),
                    _setDots(context, currentExSeries.length, ex.targetSets),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right_rounded, size: 28),
                onPressed: exI >= widget.day.exercises.length - 1
                    ? null
                    : () => _cambiaEsercizio(exI + 1),
              ),
            ],
          ),
          leading: IconButton(
            icon: const Icon(Icons.close_rounded),
            onPressed: () async {
              bool conferma = await _mostraDialogConfermaUscita();
              if (conferma) {
                _bgTimer?.cancel();
    _stopCardioTimer();
                timerActive = false;
                _bgCounter = 0;
                _endTime = null;
                await _clearTimerNotifications();
                if (mounted) Navigator.pop(context);
              }
            },
          ),
          actions: const [],
        ),
        // ruote alte quanto la schermata, nativo sotto la piega (utente 2026-12-14: accanto alla GIF dava fastidio)
        body: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              child: Column(
                children: [
                  SizedBox(
                    height: box.maxHeight,
                    child: Column(
            children: [
              _demoGuide(),
              // Compact badges row (only superset, record badge removed - shown as overlay at save time)
              if (ex.supersetGroup > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.deepPurple,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.link,
                              color: _isDarkCtx(context) ? Colors.white : Colors.black87,
                              size: 14,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${AppL.supersetPrefix} ${ex.supersetGroup}',
                              style: TextStyle(
                                color: _isDarkCtx(context) ? Colors.white : Colors.black87,
                                fontWeight: FontWeight.bold,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

              if (_showWorkoutReadyScreen)
                Expanded(
                  child: _buildWorkoutReadyScreen(
                    ex,
                    lastW,
                    lastR,
                    suggerisciAumento,
                    suggerisciReps,
                    targetR,
                    accent,
                  ),
                )
              else ...[
                // la GIF prende l'altezza che avanza lasciando ~484 dp a nome, note, ruote e pulsante
                _buildExerciseHeader(ex, timeToUse, (box.maxHeight - 484).clamp(200.0, 360.0)),
                if (giaFatto)
                  Expanded(child: Center(child: _buildBoxEsercizioCompletato()))
                else if (ex.isCardio)
                  Expanded(child: _buildCardioCountdownWidget(ex, accent))
                else if (_warmup.isNotEmpty)
                  Expanded(child: _buildWarmupPanel(accent))
                else
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: _DrumPickers(
                            key: ValueKey('drum_${exI}_${setN}_${startKg}_$startReps'),
                            initialKg: startKg,
                            initialReps: startReps,
                            repsOnWeightUp: plan.target,
                            suggerisciAumento:
                                plan.kg > startKg && _showWeightSuggestion,
                            suggerisciReps: suggerita && plan.provaReps != null,
                            useQuarterStep: _usesQuarterStepForExercise(ex, lastW),
                            useEvenStep: _usesEvenStepForExercise(ex, lastW),
                            useSingleStep: _usesSingleStepForExercise(ex, lastW),
                            displayInPounds: _displayInPounds,
                            allowKeyboardInput: !_disableWeightKeyboard,
                            accent: accent,
                            onKgChanged: (v) {
                              wC.text = formatWeightValue(v, maxDecimals: 2);
                            },
                            onRepsChanged: (v) {
                              rC.text = v.toString();
                            },
                            onWeightModeChanged:
                                (useQuarterStep, useEvenStep, useSingleStep) {
                                  _setExerciseWeightMode(
                                    ex,
                                    useQuarterStep: useQuarterStep,
                                    useEvenStep: useEvenStep,
                                    useSingleStep: useSingleStep,
                                  );
                                },
                            tapHint: widget.demoMode && _demoStep <= 2 ? _demoStep : 0,
                            tapText: widget.demoMode ? _demoText() : null,
                            onKgInteraction: widget.demoMode && !_demoKg
                                ? () => setState(() => _demoKg = true)
                                : null,
                            // solo le reps: il peso si imposta prima della serie, le reps a serie finita
                            onRepsInteraction: () {
                              if (widget.demoMode && !_demoReps) setState(() => _demoReps = true);
                              _avviaTimerConTempo(timeToUse);
                            },
                          ),
                        ),
                        if (!giaFatto && timerActive)
                          Positioned(
                            bottom: 0,
                            left: 0,
                            right: 0,
                            child: _buildFloatingTimerChip(accent),
                          ),
                      ],
                    ),
                  ),
                if (!giaFatto)
                  Container(
                    padding: EdgeInsets.fromLTRB(
                      24,
                      12,
                      24,
                      _bottomNavInset(context) + 16,
                    ),
                    decoration: BoxDecoration(
                      color: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
                      border: Border(
                        top: BorderSide(color: _isDarkCtx(context) ? Colors.white12 : Colors.black12, width: 1),
                      ),
                    ),
                    child: SizedBox(
                      width: double.infinity,
                      height: 56,
                      child: ex.isCardio
                          ? ElevatedButton(
                              onPressed: _cardioTimerRunning ? null : _confermaSerie,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _cardioTimerRunning ? Colors.grey.shade700 : accent,
                                foregroundColor: Colors.black,
                              ),
                              child: Text(
                                _cardioTimerRunning
                                    ? _formatCardioTime(_cardioCountdownRemaining)
                                    : AppL.startCardio,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                              ),
                            )
                          : _TapHere(
                              on: widget.demoMode && _demoStep == 3,
                        hint: AppL.demoGuideConfirm,
                              child: ElevatedButton(
                                onPressed: _warmup.isNotEmpty ? _fattaAvvicinamento : _confermaSerie,
                                child: Text(_warmup.isNotEmpty ? AppL.warmupDone : AppL.confirmSeries),
                              ),
                            ),
                    ),
                  ),
              ],
            ],
                    ),
                  ),
                  if (!giaFatto) _workoutAd('inline', EdgeInsets.fromLTRB(16, 16, 16, _bottomNavInset(context) + 24)),
                ],
              ),
            ),
        ),
      ), // closes Scaffold
    ); // chiude PopScope
  }

  Widget _buildFloatingTimerChip(Color accent) {
    final int s = _bgCounter;
    final String label = s >= 60
        ? '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}'
        : '$s s';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          decoration: BoxDecoration(
            color: accent.withAlpha(230),
            borderRadius: BorderRadius.circular(20),
            boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8)],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.timer, color: Colors.black, size: 22),
              const SizedBox(width: 8),
              Text(
                label,
                style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 22),
              ),
              const SizedBox(width: 12),
              GestureDetector(
                onTap: () {
                  _bgTimer?.cancel();
    _stopCardioTimer();
                  setState(() { timerActive = false; _bgCounter = 0; _endTime = null; });
                  _clearTimerNotifications();
                },
                child: const Icon(Icons.close, color: Colors.black, size: 22),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _setDrumValues(int targetExI, int targetSetN) {
    if (targetExI >= widget.day.exercises.length) return;
    final ex = widget.day.exercises[targetExI];
    final p = _plan(ex, targetSetN);
    wC.text = formatWeightValue(p.kg, maxDecimals: 2);
    rC.text = p.reps.toString();
  }

  int? _nextPendingExerciseIndex({int fromExclusive = -1}) {
    for (int i = fromExclusive + 1; i < widget.day.exercises.length; i++) {
      if (!eserciziCompletati.contains(_slot(widget.day.exercises[i]))) return i;
    }
    for (
      int i = 0;
      i <= fromExclusive && i < widget.day.exercises.length;
      i++
    ) {
      if (!eserciziCompletati.contains(_slot(widget.day.exercises[i]))) return i;
    }
    return null;
  }

  /// Serie già fatte per l'esercizio [targetExI], sia in corso che appena completato.
  List<Map<String, dynamic>> _doneSeriesFor(int targetExI) {
    if (targetExI < 0 || targetExI >= widget.day.exercises.length) return const [];
    final ex = widget.day.exercises[targetExI];
    if (targetExI == exI && currentExSeries.isNotEmpty) return currentExSeries;
    final sup = _supersetAccumulated[targetExI];
    if (sup != null && sup.isNotEmpty) return sup;
    for (int i = _allCompletedExercises.length - 1; i >= 0; i--) {
      if ((_allCompletedExercises[i]['slot'] ?? _allCompletedExercises[i]['exercise']) == _slot(ex)) {
        return (_allCompletedExercises[i]['series'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      }
    }
    return ex.results;
  }

  /// Aggiorna peso/reps di una serie già eseguita ovunque sia salvata (memoria, snapshot, storico).
  void _updateCompletedSet(int targetExI, int serieIdx, double newW, int newR) {
    if (targetExI < 0 || targetExI >= widget.day.exercises.length) return;
    final ex = widget.day.exercises[targetExI];
    Map<String, dynamic> updatedEntry(Map<String, dynamic> old) => {
      ...old,
      's': old['s'] ?? (serieIdx + 1),
      'w': newW,
      'r': newR,
    };

    List<Map<String, dynamic>>? latestSeries;

    if (targetExI == exI && serieIdx < currentExSeries.length) {
      currentExSeries[serieIdx] = updatedEntry(currentExSeries[serieIdx]);
      latestSeries = [for (final s in currentExSeries) Map<String, dynamic>.from(s)];
    }
    final sup = _supersetAccumulated[targetExI];
    if (sup != null && serieIdx < sup.length) {
      sup[serieIdx] = updatedEntry(sup[serieIdx]);
      latestSeries ??= [for (final s in sup) Map<String, dynamic>.from(s)];
    }
    for (int i = _allCompletedExercises.length - 1; i >= 0; i--) {
      if ((_allCompletedExercises[i]['slot'] ?? _allCompletedExercises[i]['exercise']) == _slot(ex)) {
        final rawList = _allCompletedExercises[i]['series'] as List;
        if (serieIdx < rawList.length) {
          rawList[serieIdx] = updatedEntry(Map<String, dynamic>.from(rawList[serieIdx] as Map));
          final copy = [for (final s in rawList) Map<String, dynamic>.from(s as Map)];
          _allCompletedExercises[i]['series'] = copy;
          latestSeries ??= copy;
        }
        break;
      }
    }
    if (serieIdx < ex.results.length) {
      ex.results[serieIdx] = updatedEntry(ex.results[serieIdx]);
      latestSeries ??= [for (final s in ex.results) Map<String, dynamic>.from(s)];
    } else if (latestSeries != null) {
      ex.results = [for (final s in latestSeries) Map<String, dynamic>.from(s)];
    }

    final suggest = _getSuggest(ex.name, serieIdx + 1);
    final lastW = (suggest['w'] as num?)?.toDouble() ?? 0.0;
    final lastR = (suggest['r'] as num?)?.toInt() ?? 0;
    setState(() {
      _isNewRecord = (lastW > 0 || lastR > 0) && (newW > lastW || newR > lastR);
    });
    if (targetExI == exI && !eserciziCompletati.contains(_slot(ex))) {
      _setDrumValues(exI, setN);
    }

    if (latestSeries != null &&
        (eserciziCompletati.contains(_slot(ex)) ||
            _allCompletedExercises.any((e) => (e['slot'] ?? e['exercise']) == _slot(ex)))) {
      updateHistoryEntrySeries(widget.history, _sessionId, _slot(ex), latestSeries);
      widget.onEditEntry?.call(_sessionId, _slot(ex), latestSeries);
    }
    _persistInProgress();
    _aggiornaJsonSuDisco();
  }

  Future<void> _mostraDialogModificaSerie(int targetExI, int serieIdx) async {
    final series = _doneSeriesFor(targetExI);
    if (serieIdx < 0 || serieIdx >= series.length) return;
    final ex = widget.day.exercises[targetExI];
    final s = series[serieIdx];
    double editKg = (s['w'] as num?)?.toDouble() ?? 0.0;
    int editReps = ((s['r'] as num?)?.toInt() ?? 1).clamp(1, 50);
    final accent = Theme.of(context).colorScheme.primary;
    final dark = _isDarkCtx(context);

    final canPick = _eserciziConSerieFatte().fold<int>(0, (n, i) => n + _doneSeriesFor(i).length) > 1;

    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: dark ? const Color(0xFF1C1C1E) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        title: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              localizedExerciseName(ex.name).toUpperCase(),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: dark ? Colors.white54 : Colors.black54,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${AppL.setLabel} ${serieIdx + 1}',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: dark ? Colors.white : Colors.black87,
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
            if (canPick)
              TextButton.icon(
                onPressed: () => Navigator.pop(ctx, 'pick'),
                icon: Icon(Icons.list_rounded, size: 18, color: accent),
                label: Text(
                  AppL.pickAnotherSet,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: accent, fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
          ],
        ),
        content: SizedBox(
          width: 320,
          height: 220,
          child: _DrumPickers(
            initialKg: editKg,
            initialReps: editReps,
            suggerisciAumento: false,
            useQuarterStep: _usesQuarterStepForExercise(ex, editKg),
            useEvenStep: _usesEvenStepForExercise(ex, editKg),
            useSingleStep: _usesSingleStepForExercise(ex, editKg),
            displayInPounds: _displayInPounds,
            allowKeyboardInput: !_disableWeightKeyboard,
            accent: accent,
            onKgChanged: (v) => editKg = v,
            onRepsChanged: (v) => editReps = v,
            onWeightModeChanged: (q, e, s) => _setExerciseWeightMode(
              ex,
              useQuarterStep: q,
              useEvenStep: e,
              useSingleStep: s,
            ),
            onRepsInteraction: () {},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              AppL.cancel.toUpperCase(),
              style: TextStyle(color: dark ? Colors.white60 : Colors.black54),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, 'save'),
            style: ElevatedButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.black,
            ),
            child: Text(
              AppL.save.toUpperCase(),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (result == 'save') {
      _updateCompletedSet(targetExI, serieIdx, editKg, editReps);
    } else if (result == 'pick') {
      final scelta = await _scegliSerieFatta(targetExI, serieIdx);
      if (scelta != null && mounted) _mostraDialogModificaSerie(scelta.$1, scelta.$2);
    }
  }

  /// Esercizi con almeno una serie fatta, nell'ordine in cui sono stati eseguiti.
  List<int> _eserciziConSerieFatte() {
    final out = <int>[];
    void add(int i) {
      if (i >= 0 && !out.contains(i) && _doneSeriesFor(i).isNotEmpty) out.add(i);
    }
    for (final e in _allCompletedExercises) {
      add(widget.day.exercises.indexWhere((x) => x.name == e['exercise']));
    }
    for (final i in _supersetAccumulated.keys) {
      add(i);
    }
    if (currentExSeries.isNotEmpty) add(exI);
    return out;
  }

  /// Ultima serie fatta nell'allenamento: (indice esercizio, indice serie).
  (int, int)? _ultimaSerieFatta() {
    final last = _lastExecutedExI;
    if (last != null && last < widget.day.exercises.length && _doneSeriesFor(last).isNotEmpty) {
      return (last, _doneSeriesFor(last).length - 1);
    }
    final all = _eserciziConSerieFatte();
    if (all.isEmpty) return null;
    return (all.last, _doneSeriesFor(all.last).length - 1);
  }

  void _apriModificaUltimaSerie() {
    final u = _ultimaSerieFatta();
    if (u != null) _mostraDialogModificaSerie(u.$1, u.$2);
  }

  /// Elenco di tutte le serie fatte finora, raggruppate per esercizio; restituisce quella scelta.
  Future<(int, int)?> _scegliSerieFatta(int curExI, int curIdx) {
    final dark = _isDarkCtx(context);
    final accent = Theme.of(context).colorScheme.primary;
    final muted = dark ? Colors.white54 : Colors.black54;
    final unit = _displayInPounds ? 'lb' : 'kg';
    return showDialog<(int, int)>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: dark ? const Color(0xFF1C1C1E) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          AppL.setsDoneTitle,
          style: TextStyle(
            color: dark ? Colors.white : Colors.black87,
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
        children: [
          for (final i in _eserciziConSerieFatte()) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 24, 2),
              child: Text(
                localizedExerciseName(widget.day.exercises[i].name).toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: muted,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                ),
              ),
            ),
            for (final (j, s) in _doneSeriesFor(i).indexed)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, (i, j)),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'S${j + 1}  ${formatWeightValue((s['w'] as num?)?.toDouble() ?? 0.0, usePounds: _displayInPounds)} $unit x ${(s['r'] as num?)?.toInt() ?? 0}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: dark ? Colors.white : Colors.black87,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (i == curExI && j == curIdx)
                      Icon(Icons.check_rounded, size: 18, color: accent),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  /// Volta scorsa della serie [cur]: kg e reps in due pill. Niente «oggi»: l'obiettivo è già sulle ruote.
  Widget _lastSets(ExerciseConfig ex, int cur) {
    final l = _getSuggest(ex.name, cur);
    final w = (l['w'] as num?)?.toDouble() ?? 0;
    final r = (l['r'] as num?)?.toInt() ?? 0;
    if (r <= 0) return const SizedBox.shrink();
    final muted = _isDarkCtx(context) ? Colors.white.withAlpha(70) : Colors.black45;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.history_rounded, size: 11, color: muted),
            const SizedBox(width: 4),
            Text(AppL.lastTime, style: TextStyle(color: muted, fontSize: 11, letterSpacing: 2)),
          ],
        ),
        const SizedBox(height: 4),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            if (w > 0) _pill(context, '${formatWeightValue(w, usePounds: _displayInPounds)} ${_displayInPounds ? 'lb' : 'kg'}'),
            _pill(context, '$r reps'),
          ],
        ),
      ],
    );
  }

  /// Volta scorsa della serie corrente. Toccando spiega il suggerimento.
  Widget _lastVsGoal(ExerciseConfig ex) {
    final p = _plan(ex, setN);
    final tip = p.aumento || p.provaReps != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: tip
          ? () => _showSuggestionOverlay(isWeight: p.aumento, targetReps: p.provaReps ?? p.target, force: true)
          : null,
      child: _lastSets(ex, setN),
    );
  }

  /// Testata della schermata ruote: GIF grande (tocco = dettaglio) col nativo stretto accanto,
  /// sotto una riga con la volta scorsa e il pulsante note, poi la nota del coach se c'è.
  Widget _buildExerciseHeader(ExerciseConfig ex, int timeToUse, double gifH) {
    final dark = _isDarkCtx(context);
    final accent = Theme.of(context).colorScheme.primary;
    final muted = dark ? Colors.white60 : Colors.black54;
    final gif = exerciseGifPath(ex.name, ex.gifFilename);
    final note = ex.noteCliente.trim();
    final noteFg = note.isEmpty ? muted : accent;
    // le animazioni hanno il fondo bianco: riquadro bianco anche col tema scuro, come le miniature della home
    const placeholder = Icon(Icons.fitness_center, size: 64, color: Colors.black26);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: gifH,
            child: GestureDetector(
              onTap: () => showExerciseDetail(context, name: ex.name, gifFilename: ex.gifFilename, ex: ex),
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: dark ? Colors.white10 : Colors.black12),
                ),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: gif == null
                          ? placeholder
                          : Image.asset(gif, fit: BoxFit.contain, errorBuilder: (_, __, ___) => placeholder),
                    ),
                    const Positioned(top: 8, right: 8, child: Icon(Icons.open_in_full_rounded, size: 16, color: Colors.black38)),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          // niente volta scorsa: kg e reps sono già sulle ruote (richiesta utente 2026-12-06)
          Row(
            crossAxisAlignment: ex.notePT.isEmpty ? CrossAxisAlignment.center : CrossAxisAlignment.start,
            children: [
              Expanded(
                child: ex.notePT.isEmpty
                    // nella prova guidata parla già accanto alle ruote
                    ? (widget.demoMode || ex.isCardio
                        ? const SizedBox.shrink()
                        : GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => showExerciseDetail(context, name: ex.name, gifFilename: ex.gifFilename, ex: ex),
                            child: LayoutBuilder(
                              builder: (_, box) => Row(children: [
                                _Coach('spiega', height: gifH > 200 ? 60 : 44),
                                // stretto: basta il punto interrogativo, strettissimo solo lui
                                if (box.maxWidth >= 85) const SizedBox(width: 4),
                                if (box.maxWidth >= 85)
                                Flexible(child: Semantics(label: AppL.coachHow, button: true, child: _Fumetto(box.maxWidth >= 150 ? AppL.coachHow : '?', size: 13))),
                              ]),
                            ),
                          ))
                    : GestureDetector(
                        onTap: () => _editaNote(ex, timeToUse),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 3,
                              height: 14,
                              margin: const EdgeInsets.only(top: 1, right: 6),
                              decoration: BoxDecoration(color: Colors.amber, borderRadius: BorderRadius.circular(2)),
                            ),
                            Expanded(
                              child: Text(
                                'COACH: ${ex.notePT}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.amber, fontSize: 12, height: 1.3),
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
              const SizedBox(width: 8),
              // avvicinamento a mano su qualsiasi esercizio (utente 2026-12-14)
              if (_puoCambiare(ex)) ...[
                IconButton.outlined(
                  onPressed: _cambiaEsercizio,
                  tooltip: AppL.swapEx,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.swap_horiz_rounded, size: 18, color: accent),
                  style: IconButton.styleFrom(side: BorderSide(color: accent.withAlpha(90))),
                ),
                const SizedBox(width: 6),
              ],
              if (_puoAvvicinamento(ex)) ...[
                IconButton.outlined(
                  onPressed: () => _forseProponiAvvicinamento(manuale: true),
                  tooltip: AppL.warmupSwitch,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.stairs_rounded, size: 18, color: accent),
                  style: IconButton.styleFrom(side: BorderSide(color: accent.withAlpha(90))),
                ),
                const SizedBox(width: 6),
              ],
              GestureDetector(
                onTap: () => _editaNote(ex, timeToUse),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 170),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: noteFg.withAlpha(dark ? 30 : 20),
                    border: Border.all(color: noteFg.withAlpha(90)),
                    borderRadius: BorderRadius.circular(100),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(note.isEmpty ? Icons.edit_note_rounded : Icons.sticky_note_2_rounded, size: 16, color: noteFg),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          note.isEmpty ? AppL.myNotes : note,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: noteFg, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Le mie note in un foglio (con la nota del coach intera): si salvano mentre si scrive e avviano il recupero.
  void _editaNote(ExerciseConfig ex, int timeToUse) {
    final c = _noteControllers.putIfAbsent(ex.name, () => TextEditingController(text: ex.noteCliente));
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(ctx).viewInsets.bottom + 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (ex.notePT.isNotEmpty) ...[
              Text('COACH: ${ex.notePT}', style: const TextStyle(color: Colors.amber, fontSize: 14, height: 1.35)),
              const SizedBox(height: 14),
            ],
            TextField(
              controller: c,
              autofocus: true,
              minLines: 3,
              maxLines: 6,
              decoration: InputDecoration(
                hintText: AppL.myNotes,
                prefixIcon: const Icon(Icons.edit_note_rounded),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onChanged: (v) {
                ex.noteCliente = v;
                _aggiornaJsonSuDisco();
                _avviaTimerConTempo(timeToUse > 0 ? timeToUse : 90);
              },
            ),
          ],
        ),
      ),
    ).then((_) {
      if (mounted) setState(() {});
    });
  }

  /// Doppia progressione, serie per serie, contro la stessa serie della volta scorsa (regole in progressionPlan):
  /// sempre un passo avanti, +1 rep oppure, a target+2, più peso con le reps di nuovo al target.
  /// Va chiamata con ex = esercizio corrente (usa currentExSeries).
  final Map<String, double> _steps = {}; // salto di peso abituale per esercizio (weightStep)
  ProgressionPlan _plan(ExerciseConfig ex, int s) {
    double w(Map m) => (m['w'] as num?)?.toDouble() ?? 0.0;
    int r(Map m) => (m['r'] as num?)?.toInt() ?? 0;
    final p = _getSuggest(ex.name, s);
    final today = currentExSeries.where((e) => (e['s'] as num?)?.toInt() == s - 1);
    // la serie prima, oggi e la volta scorsa: dice com'è la forma di oggi (progressionPlan)
    final lp = s > 1 ? _getSuggest(ex.name, s - 1) : const {};
    // le serie dopo della volta scorsa allo stesso peso contano anche per questa (refReps)
    final prev = _previousResults[ex.name] ?? const <Map>[];
    return progressionPlan(
      target: ex.repsList.isEmpty ? 10 : ex.repsList[scala.min(s, ex.repsList.length) - 1],
      lastKg: w(p),
      lastReps: refReps(prev, s, w(p), r(p)),
      todayPrevKg: today.isEmpty ? null : w(today.last),
      todayPrevReps: today.isEmpty ? 0 : r(today.last),
      lastPrevKg: w(lp),
      lastPrevReps: s > 1 ? refReps(prev, s - 1, w(lp), r(lp)) : 0,
      step: _steps.putIfAbsent(ex.name, () => weightStep(widget.history, ex.name)),
    );
  }

  Widget _buildRestUI() {
    var ex = widget.day.exercises[exI];
    // Durante il recupero avvisa solo per l'aumento di peso; le reps restano nella pill.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final suggDelay = _isNewRecord ? const Duration(milliseconds: 2000) : Duration.zero;
      Future.delayed(suggDelay, () {
        if (!mounted || !_showWeightSuggestion) return;
        final p = _plan(ex, setN);
        // in avvicinamento il «più peso» arriva al recupero prima del top set
        if (p.aumento && _warmup.isEmpty) _showSuggestionOverlay(isWeight: true, targetReps: p.target);
      });
    });
    // GIF del prossimo esercizio
    ExerciseConfig? prossimoConfig;
    if (_prossimoNome.isNotEmpty) {
      try {
        prossimoConfig = widget.day.exercises.firstWhere(
          (e) => e.name == _prossimoNome,
        );
      } catch (_) {}
    }
    final prossimoInfo = _prossimoNome.isNotEmpty
        ? ((prossimoConfig?.gifFilename != null
                  ? findByGifSlug(prossimoConfig!.gifFilename!)
                  : null) ??
              findAnyExercise(_prossimoNome))
        : null;
    final prossimoGifPath = prossimoConfig?.gifFilename != null
        ? exerciseAnimationAssetPath(prossimoConfig!.gifFilename!)
        : prossimoInfo != null
        ? exerciseAnimationAssetPath(prossimoInfo.gifSlug)
        : null;

    final accent = Theme.of(context).colorScheme.primary;
    final progress = timerActive
        ? (_bgCounter / _maxTime).clamp(0.0, 1.0)
        : 0.0;
    final bool hasDoneSeries = _ultimaSerieFatta() != null;
    // superserie: al recupero exI è già sull'esercizio del round dopo, quindi stesso nome = serie setN
    final bool sameEx = prossimoConfig != null && prossimoConfig.name == ex.name;
    final int nextSet = sameEx ? setN : 1;
    final int totSets = prossimoConfig?.targetSets ?? 0;
    final WarmupSet? wu = sameEx && _warmup.isNotEmpty ? _warmup.first : null;
    final ProgressionPlan? nextPlan =
        prossimoConfig == null || prossimoConfig.isCardio ? null : _plan(prossimoConfig, nextSet);
    final bool dark = _isDarkCtx(context);
    final Color fg = dark ? Colors.white : Colors.black87;
    final Color muted = dark ? Colors.white60 : Colors.black54;

    // Volta scorsa della serie che viene dopo; senza storico le reps obiettivo della scheda.
    final last = prossimoConfig == null ? const <String, dynamic>{} : _getSuggest(prossimoConfig.name, nextSet);
    final double lastKg = (last['w'] as num?)?.toDouble() ?? 0;
    final int lastReps = (last['r'] as num?)?.toInt() ?? 0;
    final Widget gifBox = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: prossimoGifPath == null
          ? const Icon(Icons.fitness_center, size: 64, color: Colors.black26)
          : Image.asset(
              prossimoGifPath,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const Icon(Icons.fitness_center, size: 64, color: Colors.black26),
            ),
    );

    return Scaffold(
      backgroundColor: dark ? Colors.black : Colors.white,
      body: SafeArea(
        // Tutta la schermata alta come lo schermo: la GIF prende lo spazio che resta (Fold molto alto o telefoni
        // normali); scorrendo, sotto, la pubblicità.
        child: LayoutBuilder(
          builder: (ctx, box) {
            // cerchio grande come prima: 85% della metà alta (richiesta utente 2026-12-06)
            // solo su schermi bassi col testo ingrandito cede un po' di posto alla card, che altrimenti non ci sta
            final quota = box.maxHeight / MediaQuery.textScalerOf(ctx).scale(1) < 560 ? 0.68 : 0.85;
            final double ringSize = scala.min((box.maxHeight - 40) / 2 * quota, box.maxWidth * 0.85).clamp(80.0, 320.0);
            return SingleChildScrollView(
              child: Column(
                children: [
                  SizedBox(
                    height: box.maxHeight,
                    child: Column(
                      children: [
                        _demoGuide(),
                        const SizedBox(height: 8),
                        Text(
                          'REST',
                          style: TextStyle(
                            color: dark ? Colors.white.withAlpha(80) : Colors.black54,
                            fontSize: 12,
                            letterSpacing: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: ringSize,
                          height: ringSize,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Positioned.fill(
                                child: CustomPaint(painter: _RestRingPainter(progress: progress, color: accent)),
                              ),
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // nella prova guidata sta già accanto a SALTA
                                  if (!widget.demoMode) _Coach('recupero', height: ringSize * 0.42),
                                  Text(
                                    '$_bgCounter',
                                    textScaler: TextScaler.noScaling, // è già in proporzione all'anello
                                    style: TextStyle(
                                      fontSize: ringSize * (widget.demoMode ? 0.38 : 0.3),
                                      fontWeight: widget.demoMode ? FontWeight.w100 : FontWeight.w300,
                                      height: 1.1,
                                      color: fg,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                            child: Column(
                              children: [
                                // Navigazione esercizio durante riposo inter-esercizio - solo prima della prima serie
                                if (widget.day.exercises.length > 1 && setN == 1)
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      IconButton(
                                        padding: EdgeInsets.zero,
                                        icon: Icon(Icons.chevron_left_rounded, color: muted, size: 34),
                                        onPressed: () {
                                          final total = widget.day.exercises.length;
                                          int c = (exI - 1 + total) % total;
                                          for (int i = 0; i < total - 1; i++) {
                                            if (!eserciziCompletati.contains(_slot(widget.day.exercises[c]))) break;
                                            c = (c - 1 + total) % total;
                                          }
                                          if (c != exI) _cambiaEsercizioMethod(c);
                                        },
                                      ),
                                      Flexible(
                                        child: Text(
                                          AppL.changeExercise,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(color: muted, fontSize: 10, letterSpacing: 2),
                                        ),
                                      ),
                                      IconButton(
                                        padding: EdgeInsets.zero,
                                        icon: Icon(Icons.chevron_right_rounded, color: muted, size: 34),
                                        onPressed: () {
                                          final total = widget.day.exercises.length;
                                          int c = (exI + 1) % total;
                                          for (int i = 0; i < total - 1; i++) {
                                            if (!eserciziCompletati.contains(_slot(widget.day.exercises[c]))) break;
                                            c = (c + 1) % total;
                                          }
                                          if (c != exI) _cambiaEsercizioMethod(c);
                                        },
                                      ),
                                    ],
                                  ),
                                // Card prossima serie: GIF grande quanto lo spazio libero, volta scorsa, a che serie si è
                                Expanded(
                                  child: GestureDetector(
                                    onTap: _prossimoNome.isNotEmpty
                                        ? () => showExerciseDetail(
                                            context,
                                            name: _prossimoNome,
                                            gifFilename: prossimoConfig?.gifFilename,
                                            ex: prossimoConfig,
                                          )
                                        : null,
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(14),
                                      decoration: BoxDecoration(
                                        color: dark ? Colors.white.withAlpha(8) : Colors.grey.shade100,
                                        borderRadius: BorderRadius.circular(20),
                                        border: Border.all(
                                          color: _prossimoNome.isNotEmpty
                                              ? accent.withAlpha(60)
                                              : (dark ? Colors.white10 : Colors.black12),
                                        ),
                                      ),
                                      child: prossimoConfig == null
                                          ? Center(
                                              child: Text(
                                                _infoProssimo,
                                                textAlign: TextAlign.center,
                                                style: TextStyle(color: accent, fontSize: 20, fontWeight: FontWeight.w700),
                                              ),
                                            )
                                          : Column(
                                              children: [
                                                Row(
                                                  children: [
                                                    Expanded(
                                                      child: Text(
                                                        sameEx
                                                            ? AppL.nextSetUpper
                                                            : AppL.nextExerciseUpper,
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: TextStyle(color: muted, fontSize: 12, letterSpacing: 3, fontWeight: FontWeight.w600),
                                                      ),
                                                    ),
                                                    if (wu == null && totSets > 0)
                                                      ConstrainedBox(
                                                        constraints: const BoxConstraints(maxWidth: 150),
                                                        child: _setDots(context, nextSet - 1, totSets),
                                                      ),
                                                    if (wu != null)
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                                        decoration: BoxDecoration(
                                                          color: accent.withAlpha(30),
                                                          borderRadius: BorderRadius.circular(100),
                                                        ),
                                                        child: Text(
                                                          '${AppL.warmupUpper} ${_warmupTot - _warmup.length + 1}/$_warmupTot',
                                                          style: TextStyle(color: accent, fontSize: 13, fontWeight: FontWeight.w800),
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                                const SizedBox(height: 12),
                                                Expanded(child: Center(child: AspectRatio(aspectRatio: 1, child: gifBox))),
                                                const SizedBox(height: 12),
                                                Text(
                                                  localizedExerciseName(prossimoConfig.name),
                                                  maxLines: 2,
                                                  overflow: TextOverflow.ellipsis,
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(color: fg, fontSize: 18, fontWeight: FontWeight.w700, height: 1.2),
                                                ),
                                                if (wu != null) ...[
                                                  const SizedBox(height: 12),
                                                  Wrap(
                                                    alignment: WrapAlignment.center,
                                                    spacing: 10,
                                                    runSpacing: 8,
                                                    children: [_pill(context, _kg(wu.w), fontSize: 22), _pill(context, '${wu.r} reps', fontSize: 22)],
                                                  ),
                                                ] else if (lastReps > 0 || nextPlan != null) ...[
                                                  const SizedBox(height: 8),
                                                  Row(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      if (lastReps > 0) ...[
                                                        Icon(Icons.history_rounded, size: 13, color: muted),
                                                        const SizedBox(width: 4),
                                                      ],
                                                      Text(
                                                        lastReps > 0
                                                            ? AppL.lastTime.toUpperCase()
                                                            : AppL.targetUpper,
                                                        style: TextStyle(color: muted, fontSize: 11, letterSpacing: 2),
                                                      ),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 6),
                                                  // chips grandi: in palestra si leggono, il testo «kg × reps» no (Regole)
                                                  Wrap(
                                                    alignment: WrapAlignment.center,
                                                    spacing: 10,
                                                    runSpacing: 8,
                                                    children: [
                                                      if (lastReps > 0 && lastKg > 0)
                                                        _pill(context, '${formatWeightValue(lastKg, usePounds: _displayInPounds)} ${_displayInPounds ? 'lb' : 'kg'}', fontSize: 22),
                                                      _pill(context, '${lastReps > 0 ? lastReps : nextPlan?.target ?? 0} reps', fontSize: 22),
                                                    ],
                                                  ),
                                                ],
                                              ],
                                            ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                // SKIP + matita per correggere le serie già fatte
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    _TapHere(
                                      on: widget.demoMode,
                                      radius: 50,
                                      hint: AppL.demoGuideRest,
                                      coach: 'recupero',
                                      child: GestureDetector(
                                        onTap: _skipRest,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 60, vertical: 16),
                                          decoration: BoxDecoration(
                                            border: Border.all(color: dark ? Colors.white.withAlpha(40) : Colors.black26),
                                            borderRadius: BorderRadius.circular(100),
                                          ),
                                          child: Text(
                                            AppL.skip.toUpperCase(),
                                            style: TextStyle(letterSpacing: 3, fontWeight: FontWeight.w600, color: fg, fontSize: 16),
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (hasDoneSeries) ...[
                                      const SizedBox(width: 12),
                                      GestureDetector(
                                        onTap: _apriModificaUltimaSerie,
                                        child: Container(
                                          padding: const EdgeInsets.all(15),
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            border: Border.all(color: dark ? Colors.white.withAlpha(40) : Colors.black26),
                                          ),
                                          child: Icon(Icons.edit_rounded, size: 22, color: fg),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  _workoutAd('timer', const EdgeInsets.fromLTRB(24, 4, 24, 12)),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  // Suggerisce peso/reps dalla sessione PRECEDENTE (snapshot in _previousResults)
  Map<String, dynamic> _getSuggest(String ex, int s) {
    try {
      final prevSeries = _previousResults[ex];
      if (prevSeries == null || prevSeries.isEmpty) {
        final carry = widget.carryoverWeights[ex];
        if (carry != null) return carry;
        return {'w': 0.0, 'r': 0};
      }
      final setData = s <= prevSeries.length
          ? prevSeries[s - 1]
          : prevSeries.last;
      final double weight = (setData['w'] ?? setData['weight'] ?? 0.0)
          .toDouble();
      final int reps = (setData['r'] ?? setData['reps'] ?? 0).toInt();
      return {'w': weight, 'r': reps};
    } catch (e) {
      debugPrint("Errore suggerimenti: $e");
      return {'w': 0.0, 'r': 0};
    }
  }
}


// --- BADGE SBLOCCO MICROCICLO (riepilogo fine allenamento) ---
class _UnlockBadge extends StatefulWidget {
  final double size;
  final bool unlocked;
  const _UnlockBadge({super.key, required this.size, required this.unlocked});

  /// Aspetto del badge del microciclo condiviso tra badge fissi e badge animato.
  static Widget face({
    required double size,
    required double lit,
    double lockOpacity = 0,
    Widget? icon,
  }) {
    final radius = (size * 0.22).clamp(8.0, 16.0);
    final frame = (size * 0.055).clamp(2.0, 3.5);
    final outerRadius = BorderRadius.circular(radius);
    final innerRadius = BorderRadius.circular(scala.max(4.0, radius - frame));
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: outerRadius,
        color: const Color(0xFF2C2C2E),
        boxShadow: lit > 0.01
            ? [BoxShadow(color: Colors.orange.withAlpha((100 * lit).round()), blurRadius: 8)]
            : null,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (lit > 0.01)
            Opacity(
              opacity: lit.clamp(0.0, 1.0),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: outerRadius,
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFF6B00), Color(0xFFFFAB00)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.all(frame),
            child: ClipRRect(
              borderRadius: innerRadius,
              child: Opacity(
                opacity: (0.2 + 0.8 * lit).clamp(0.0, 1.0),
                child: icon ??
                    Image.asset(
                      'assets/icon_client.png',
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
              ),
            ),
          ),
          if (lockOpacity > 0.01)
            Center(
              child: Opacity(
                opacity: lockOpacity.clamp(0.0, 1.0),
                child: Transform.scale(
                  scale: 0.65 + 0.35 * lockOpacity,
                  child: Icon(
                    Icons.lock_rounded,
                    size: (size * 0.36).clamp(14.0, 24.0),
                    color: Colors.white70,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  State<_UnlockBadge> createState() => _UnlockBadgeState();
}

class _UnlockBadgeState extends State<_UnlockBadge> with SingleTickerProviderStateMixin {
  static final Animatable<double> _scaleTween = TweenSequence<double>([
    TweenSequenceItem<double>(tween: ConstantTween<double>(1.0), weight: 333),
    TweenSequenceItem<double>(
      tween: Tween<double>(begin: 1.0, end: 0.85).chain(CurveTween(curve: Curves.easeInCubic)),
      weight: 74,
    ),
    TweenSequenceItem<double>(
      tween: Tween<double>(begin: 0.85, end: 1.12).chain(CurveTween(curve: Curves.easeOutCubic)),
      weight: 208,
    ),
    TweenSequenceItem<double>(
      tween: Tween<double>(begin: 1.12, end: 1.0).chain(CurveTween(curve: Curves.easeOutBack)),
      weight: 237,
    ),
    TweenSequenceItem<double>(tween: ConstantTween<double>(1.0), weight: 148),
  ]);

  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1350),
  );
  bool _started = false;
  bool _disableAnimations = false;

  void _maybeStart() {
    if (!widget.unlocked) return;
    if (_disableAnimations) {
      _started = true;
      _ctrl.value = 1.0;
      return;
    }
    if (_started) return;
    _started = true;
    _ctrl.forward(from: 0.0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = MediaQuery.of(context).disableAnimations;
    _maybeStart();
  }

  @override
  void didUpdateWidget(covariant _UnlockBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    _maybeStart();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final radius = (widget.size * 0.22).clamp(8.0, 16.0);
    return AnimatedBuilder(
      animation: _ctrl,
      child: Image.asset(
        'assets/icon_client.png',
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
      builder: (_, icon) {
        final t = _ctrl.value;
        final lockFade = const Interval(0.333, 0.444, curve: Curves.easeIn).transform(t);
        final lit = const Interval(0.370, 0.630, curve: Curves.easeOutCubic).transform(t);
        final h = const Interval(0.407, 1.000, curve: Curves.easeOutCubic).transform(t);
        final scale = _scaleTween.transform(t);
        final haloOpacity = h <= 0.0 || h >= 1.0
            ? 0.0
            : (h < 0.15 ? h / 0.15 : (1.0 - h) / 0.85) * 0.85;
        return SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              if (haloOpacity > 0.01)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Transform.scale(
                      scale: 1.0 + 0.38 * h,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(radius),
                          border: Border.all(
                            color: const Color(0xFFFF8C00).withAlpha((255 * haloOpacity).round()),
                            width: 3.0 - 1.8 * h,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFFF6B00).withAlpha((110 * haloOpacity).round()),
                              blurRadius: 12,
                              spreadRadius: 1,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              Transform.scale(
                scale: scale,
                child: _UnlockBadge.face(
                  size: widget.size,
                  lit: lit,
                  lockOpacity: 1.0 - lockFade,
                  icon: icon,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// --- COACH: la mascotte. Clip in assets/coach: ciao, spiega, peso, reps, recupero, record, fine, condividi ---
/// Ogni [_Coach] è un posto dove il coach può stare: quello vero è uno solo e ci arriva saltando ([CoachSopra]).
class _Coach extends StatefulWidget {
  final String clip;
  final double height;
  final bool? donna; // null = quella scelta dall'utente
  const _Coach(this.clip, {required this.height, this.donna});
  // larghezza/altezza di ogni clip (ritagliate sulla figura): il posto è giusto anche prima che si carichi
  static const _lato = <String, double>{
    'ciao': 282 / 468, 'spiega': 258 / 468, 'peso': 384 / 455, 'reps': 329 / 468,
    'recupero': 248 / 468, 'record': 244 / 468, 'fine': 311 / 468, 'condividi': 242 / 468,
  };
  static const _latoDonna = <String, double>{
    'ciao': 228 / 469, 'spiega': 195 / 469, 'peso': 236 / 469, 'reps': 329 / 469,
    'recupero': 248 / 469, 'record': 244 / 469, 'fine': 251 / 469, 'condividi': 186 / 469,
  };
  static double lato(String clip, bool donna) => (donna ? _latoDonna : _lato)[clip]!;
  static String asset(String clip, bool donna) => 'assets/${donna ? 'coach_f' : 'coach'}/$clip.webp';

  @override
  State<_Coach> createState() => _CoachState();
}

class _CoachState extends State<_Coach> {
  bool nascosto = false;
  bool _segue = false;
  ModalRoute<Object?>? _pagina;
  bool get corrente => _pagina?.isCurrent ?? true;
  bool get inArrivo => _pagina?.animation?.status == AnimationStatus.forward; // la pagina sta ancora entrando
  Rect? _ultimo; // per ripartire da qui anche quando la pagina non c'è più

  Rect? get posto {
    if (!mounted) return _ultimo;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return _ultimo;
    return _ultimo = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
  }

  void nascondi(bool v) {
    if (mounted && nascosto != v) setState(() => nascosto = v);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // la coppia da scegliere e le pagine che si sfogliano col dito restano ferme al loro posto
    final segue = CoachSopra._host != null && widget.donna == null && Scrollable.maybeOf(context, axis: Axis.horizontal) == null;
    _pagina = ModalRoute.of(context);
    if (segue && !_segue) {
      _segue = nascosto = true;
      CoachSopra._posti.add(this);
    }
    if (_segue) CoachSopra._aggiorna();
  }

  @override
  void didUpdateWidget(_Coach old) {
    super.didUpdateWidget(old);
    if (_segue && old.clip != widget.clip) CoachSopra._host?._cambiaPosa(this, old.clip);
  }

  @override
  void dispose() {
    if (CoachSopra._posti.remove(this)) CoachSopra._aggiorna();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_segue) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? posto : null);
    return ValueListenableBuilder(
      valueListenable: coachDonna,
      builder: (_, scelta, __) {
        final d = widget.donna ?? scelta, w = widget.height * _Coach.lato(widget.clip, d);
        return Opacity(
          opacity: nascosto ? 0 : 1,
          child: Image.asset(
            _Coach.asset(widget.clip, d),
            height: widget.height,
            width: w,
            excludeFromSemantics: true,
            errorBuilder: (_, __, ___) => SizedBox(height: widget.height, width: w),
          ),
        );
      },
    );
  }
}

/// Il coach sta davanti all'app, non dentro (utente 2026-12-28): quando cambia pagina, popup o fase salta sopra a tutto
/// dal posto vecchio al nuovo e a mezz'aria cambia posa. Se i due posti coincidono resta fermo e cambia solo posa.
/// Da fermo lo disegna il posto stesso; nelle sezioni il posto è l'angolo in basso ([_CoachDavanti]).
class CoachSopra extends StatefulWidget {
  final Widget child;
  const CoachSopra({super.key, required this.child});
  static _CoachSopraState? _host;
  static final _posti = <_CoachState>[];
  static bool _inAttesa = false;

  static void _aggiorna() {
    if (_inAttesa || _host == null) return;
    _inAttesa = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _inAttesa = false;
      _host?._scegli();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  State<CoachSopra> createState() => _CoachSopraState();
}

class _CoachSopraState extends State<CoachSopra> with SingleTickerProviderStateMixin {
  late final AnimationController _volo;
  _CoachState? _qui; // dove sta, o dove sta andando
  Rect? _da, _ora;
  String _posaDa = 'ciao', _posaA = 'ciao';

  @override
  void initState() {
    super.initState();
    CoachSopra._host = this;
    _volo = AnimationController(vsync: this)
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed) _atterra();
      });
  }

  @override
  void dispose() {
    if (CoachSopra._host == this) CoachSopra._host = null;
    _volo.dispose();
    super.dispose();
  }

  void _scegli() {
    if (!mounted) return;
    final schermo = (Offset.zero & (context.findRenderObject()! as RenderBox).size).inflate(1);
    _CoachState? meta;
    for (final p in CoachSopra._posti) {
      final r = p.posto;
      if (!p.corrente || r == null || r.isEmpty) continue;
      if (p.inArrivo || schermo.contains(r.topLeft) && schermo.contains(r.bottomRight)) {
        meta = p;
      } else if (p != _qui) {
        p.nascondi(false); // fuori vista: quando ci si scorre sopra deve esserci
      }
    }
    if (meta == null || meta == _qui) {
      if (_volo.isAnimating && !(_qui?.mounted ?? false)) _atterra();
      return;
    }
    final prima = _qui, a = meta.posto!;
    // la prima volta arriva da fuori, di lato
    final da = _volo.isAnimating ? _ora! : prima?.posto ?? a.translate(-a.right - 20, 0);
    prima?.nascondi(true);
    _qui = meta;
    _parti(da, _volo.isAnimating && _volo.value < 0.5 ? _posaDa : _posaA, meta.widget.clip);
  }

  void _cambiaPosa(_CoachState p, String prima) {
    if (p != _qui) return;
    if (_volo.isAnimating) {
      _posaA = p.widget.clip; // niente setState: siamo nella build della pagina, e il volo la rilegge a ogni fotogramma
    } else if (p.corrente) {
      final da = p._ultimo;
      // siamo dentro la build della pagina: si parte a fotogramma finito
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && p.mounted && p == _qui && da != null) _parti(da, prima, p.widget.clip);
      });
    }
  }

  void _parti(Rect da, String posaDa, String posaA) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _posaA = posaA;
      return _atterra();
    }
    _qui!.nascondi(true);
    setState(() {
      _da = _ora = da;
      _posaDa = posaDa;
      _posaA = posaA;
    });
    _volo
      ..duration = Duration(milliseconds: _fermo(da, _qui!.posto ?? da) ? 240 : 520)
      ..forward(from: 0);
  }

  /// Stesso posto (home e sezioni): lui non si muove, cambia solo posa mentre la pagina cambia dietro.
  static bool _fermo(Rect a, Rect b) => (a.bottomCenter - b.bottomCenter).distance < 80 && (a.height - b.height).abs() < 40;

  void _atterra() {
    _volo.stop();
    _qui?.nascondi(false);
    if (mounted) setState(() => _da = null);
  }

  Widget _inVolo() {
    final v = _volo.value, a = _qui?.posto ?? _da!;
    final r0 = _da!, t = v;
    final fermo = _fermo(r0, a);
    final e = Curves.easeInOut.transform(t), arco = fermo ? 0.0 : scala.sin(scala.pi * t);
    final base = Rect.lerp(r0, a, e)!;
    final r = _ora = base.translate(0, -scala.min(64 * arco, scala.max(0.0, base.top)));
    // si allunga in salita e si schiaccia appena quando tocca terra, sempre coi piedi fermi
    final molla = 0.07 * arco - (!fermo && t > 0.86 ? 0.06 * scala.sin(scala.pi * (t - 0.86) / 0.14) : 0.0);
    final piega = ((a.center.dx - r0.center.dx) / 900).clamp(-0.16, 0.16) * arco;
    final cambio = _posaDa == _posaA ? 1.0 : ((v - 0.38) / 0.24).clamp(0.0, 1.0);
    Widget figura(String clip, double op) => op == 0
        ? const SizedBox.shrink()
        : Opacity(
            opacity: op,
            child: Image.asset(
              _Coach.asset(clip, coachDonna.value),
              height: r.height,
              fit: BoxFit.fitHeight,
              gaplessPlayback: true,
              excludeFromSemantics: true,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          );
    return Positioned(
      // riquadro largo e centrato: le pose hanno larghezze diverse
      left: r.center.dx - r.height,
      top: r.top,
      width: r.height * 2,
      height: r.height,
      child: Transform(
        alignment: Alignment.bottomCenter,
        transform: Matrix4.rotationZ(piega)..multiply(Matrix4.diagonal3Values(1 - molla, 1 + molla, 1)),
        child: Stack(alignment: Alignment.bottomCenter, children: [figura(_posaDa, scala.min(1, 2 - 2 * cambio)), figura(_posaA, scala.min(1, 2 * cambio))]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (_da != null)
            IgnorePointer(
              child: AnimatedBuilder(animation: _volo, builder: (_, __) => Stack(children: [if (_da != null) _inVolo()])),
            ),
        ],
      );
}

/// I due coach affiancati, si tocca quello che si vuole: nel benvenuto e nelle impostazioni.
class _CoachScelta extends StatelessWidget {
  final double height;
  const _CoachScelta({required this.height});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: coachDonna,
        builder: (_, scelta, __) {
          final accent = appAccentNotifier.value, fg = _isDarkCtx(context) ? Colors.white : Colors.black87;
          return Row(
            children: [
              for (final d in [false, true]) ...[
                if (d) const SizedBox(width: 10),
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: d == scelta,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        coachDonna.value = d;
                        SharedPreferences.getInstance().then((p) => p.setBool('coach_donna', d));
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
                        decoration: BoxDecoration(
                          color: d == scelta ? accent.withAlpha(28) : null,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: d == scelta ? accent : fg.withAlpha(40), width: 2),
                        ),
                        child: Column(children: [
                          SizedBox(
                            height: height,
                            child: FittedBox(child: _Coach('ciao', height: height, donna: d)),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            d ? AppL.coachWoman : AppL.coachMan,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: fg, fontSize: 15, fontWeight: FontWeight.w700),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      );
}

/// Fumetto con la punta verso il coach: di lato (verso l'inizio della riga) o in basso.
class _Fumetto extends StatelessWidget {
  final String testo;
  final double size;
  final bool sotto;
  final Widget? child;
  const _Fumetto(this.testo, {this.size = 16, this.sotto = false, this.child});
  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _FumettoPainter(
          sotto: sotto,
          rtl: Directionality.of(context) == TextDirection.rtl,
          bordo: appAccentNotifier.value,
        ),
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(sotto ? 16 : 24, 11, 14, sotto ? 23 : 11),
          child: child ?? frase(testo, size, sotto ? TextAlign.center : TextAlign.start),
        ),
      );

  /// Testo del coach: ▶ diventa l'icona del pulsante vero, così si riconosce.
  static Widget frase(String t, double size, [TextAlign align = TextAlign.start]) => Text.rich(
        TextSpan(children: [
          for (final (i, p) in t.split('▶').indexed) ...[
            if (i > 0)
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Container(
                  decoration: BoxDecoration(color: appAccentNotifier.value, shape: BoxShape.circle),
                  child: Icon(Icons.play_arrow_rounded, size: size * 1.25, color: Colors.black),
                ),
              ),
            TextSpan(text: p),
          ],
        ]),
        textAlign: align,
        style: TextStyle(color: Colors.black87, fontSize: size, fontWeight: FontWeight.w700, height: 1.25),
      );
}

class _FumettoPainter extends CustomPainter {
  final bool sotto, rtl;
  final Color bordo;
  const _FumettoPainter({required this.sotto, required this.rtl, required this.bordo});
  @override
  void paint(Canvas canvas, Size s) {
    const punta = 12.0;
    final box = sotto ? Rect.fromLTWH(0, 0, s.width, s.height - punta) : Rect.fromLTWH(punta, 0, s.width - punta, s.height);
    final coda = Path();
    if (sotto) {
      final x = s.width / 2;
      coda.addPolygon([Offset(x - 11, box.bottom - 2), Offset(x, s.height), Offset(x + 11, box.bottom - 2)], true);
    } else {
      final y = s.height / 2;
      coda.addPolygon([Offset(punta + 2, y - 10), Offset(0, y), Offset(punta + 2, y + 10)], true);
    }
    final forma = Path.combine(
      PathOperation.union,
      Path()..addRRect(RRect.fromRectAndRadius(box, const Radius.circular(18))),
      coda,
    );
    if (rtl && !sotto) {
      canvas.translate(s.width, 0);
      canvas.scale(-1, 1);
    }
    canvas.drawPath(forma, Paint()..color = Colors.white);
    canvas.drawPath(
      forma,
      Paint()
        ..color = bordo
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_FumettoPainter o) => o.sotto != sotto || o.rtl != rtl || o.bordo != bordo;
}

/// Il coach che parla: fumetto accanto, oppure sopra di lui con [_CoachDice.sotto].
class _CoachDice extends StatelessWidget {
  final String clip, testo;
  final double height;
  final double size;
  final bool sotto;
  const _CoachDice(this.clip, this.testo, {required this.height, this.size = 16}) : sotto = false;
  const _CoachDice.sotto(this.clip, this.testo, {required this.height, this.size = 18}) : sotto = true;
  @override
  Widget build(BuildContext context) {
    final coach = _Coach(clip, height: height);
    return sotto
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [_Fumetto(testo, size: size, sotto: true), const SizedBox(height: 4), coach],
          )
        : Row(children: [coach, const SizedBox(width: 6), Flexible(child: _Fumetto(testo, size: size))]);
  }
}

/// Il coach nella pagina, con accanto [sopra] e il fumetto (prima di ogni esercizio).
class _CoachTesta extends StatelessWidget {
  final String clip, testo;
  final Widget sopra;
  const _CoachTesta(this.clip, this.testo, {required this.sopra});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Coach(clip, height: (MediaQuery.sizeOf(context).height * 0.16).clamp(100.0, 136.0)),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [sopra, const SizedBox(height: 8), _Fumetto(testo)],
              ),
            ),
          ],
        ),
      );
}

/// Testata di una sezione: mostra [sopra] a tutta larghezza e passa posa e frase al coach in primo piano.
class _CoachFrase extends StatefulWidget {
  final String clip, testo;
  final Widget? sopra;
  final String? mira; // il [_CoachMira] da far lampeggiare mentre parla
  const _CoachFrase(this.clip, this.testo, {this.sopra, this.mira});
  static final ora = ValueNotifier<(String, String, String?)?>(null);
  static final mirato = ValueNotifier<String?>(null);
  static _CoachFraseState? _chi;
  @override
  State<_CoachFrase> createState() => _CoachFraseState();
}

class _CoachFraseState extends State<_CoachFrase> {
  void _passa() {
    _CoachFrase._chi = this;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _CoachFrase._chi == this) _CoachFrase.ora.value = (widget.clip, widget.testo, widget.mira);
    });
  }

  @override
  void initState() {
    super.initState();
    _passa();
  }

  @override
  void didUpdateWidget(_CoachFrase old) {
    super.didUpdateWidget(old);
    _passa();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_CoachFrase._chi != this) return; // un'altra sezione ha già preso la parola
      _CoachFrase._chi = null;
      _CoachFrase.ora.value = null;
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.sopra == null
      ? const SizedBox.shrink()
      : Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 0), child: widget.sopra);
}

/// Quello che il coach dice di toccare: mentre lo dice, qui lampeggia un anello con un dito.
class _CoachMira extends StatelessWidget {
  final String? id; // null = mai indicato
  final double radius;
  final Widget child;
  const _CoachMira(this.id, {this.radius = 16, required this.child});
  @override
  Widget build(BuildContext context) => id == null
      ? child
      : ValueListenableBuilder(
          valueListenable: _CoachFrase.mirato,
          builder: (_, m, __) => _TapHere(on: m == id, dito: true, radius: radius, child: child),
        );
}

/// Segna dov'è il nativo in fondo a una pagina: il coach in primo piano non deve mai coprirlo (regole AdMob).
class _SottoPiega extends StatefulWidget {
  final Widget child;
  const _SottoPiega(this.child);
  static final _vivi = <_SottoPiegaState>{};
  /// Bordo alto del primo nativo, in coordinate schermo.
  static double get inizio => _vivi.fold(double.infinity, (m, s) {
        final b = s.context.findRenderObject();
        return b is RenderBox && b.attached && b.hasSize && b.size.height > 0 ? scala.min(m, b.localToGlobal(Offset.zero).dy) : m;
      });
  @override
  State<_SottoPiega> createState() => _SottoPiegaState();
}

class _SottoPiegaState extends State<_SottoPiega> {
  @override
  void initState() {
    super.initState();
    _SottoPiega._vivi.add(this);
  }

  @override
  void dispose() {
    _SottoPiega._vivi.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Il coach in primo piano, nell'angolo in basso (utente 2026-12-28). I tocchi attraversano
/// lui e il fumetto, che sparisce da solo e dice ogni frase una volta per avvio; lui si abbassa quando arriva la pubblicità in fondo alla pagina.
class _CoachDavanti extends StatefulWidget {
  final Widget child;
  const _CoachDavanti({required this.child});
  @override
  State<_CoachDavanti> createState() => _CoachDavantiState();
}

class _CoachDavantiState extends State<_CoachDavanti> {
  static final _dette = <String>{};
  bool _parla = false, _via = false, _davanti = false;
  Timer? _zitto;

  @override
  void initState() {
    super.initState();
    _CoachFrase.ora.addListener(_nuova);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // sotto un popup aspetta: parla quando la pagina torna in vista
    final d = ModalRoute.isCurrentOf(context) ?? true;
    if (d && !_davanti) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _nuova() : null);
    _davanti = d;
  }

  @override
  void dispose() {
    _CoachFrase.ora.removeListener(_nuova);
    _zitto?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) => _CoachFrase.mirato.value = null);
    super.dispose();
  }

  void _nuova() {
    _zitto?.cancel();
    _via = false;
    final ora = _CoachFrase.ora.value;
    _parla = _davanti && ora != null && _dette.add(ora.$2);
    _CoachFrase.mirato.value = _parla ? ora!.$3 : null;
    if (_parla) _zitto = Timer(const Duration(seconds: 8), _taci);
    if (mounted) setState(() {});
  }

  void _taci() {
    _CoachFrase.mirato.value = null;
    if (mounted) setState(() => _parla = false);
  }

  bool _scorre(Notification n) {
    if (n is ScrollUpdateNotification || n is ScrollMetricsNotification) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final box = mounted ? context.findRenderObject() as RenderBox? : null;
        if (box == null || !box.hasSize) return;
        final via = _SottoPiega.inizio < box.localToGlobal(box.size.bottomLeft(Offset.zero)).dy - 1;
        if (via != _via) setState(() => _via = via);
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final ora = _CoachFrase.ora.value;
    final dir = Directionality.of(context);
    final h = (MediaQuery.sizeOf(context).height * 0.13).clamp(84.0, 116.0);
    return NotificationListener<Notification>(
      onNotification: _scorre,
      child: Stack(
        children: [
          Positioned.fill(child: widget.child),
          if (ora != null)
            PositionedDirectional(
              start: 16,
              end: 8,
              bottom: 68, // in piedi sopra le scritte dei riquadri e i pulsanti in fondo
              child: IgnorePointer(child: AnimatedSlide(
                offset: Offset(0, _via ? 2.1 : 0),
                duration: const Duration(milliseconds: 220),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Flexible(
                      child: AnimatedOpacity(
                        opacity: _parla ? 1 : 0,
                        duration: const Duration(milliseconds: 200),
                        // direzione rovesciata: la punta va verso il coach, che qui sta alla fine della riga
                        child: Directionality(
                          textDirection: dir == TextDirection.rtl ? TextDirection.ltr : TextDirection.rtl,
                          child: _Fumetto(
                            '',
                            child: Directionality(
                              textDirection: dir,
                              child: _Fumetto.frase(ora.$2, 16),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    _Coach(ora.$1, height: h),
                  ],
                ),
              )),
            ),
        ],
      ),
    );
  }
}

/// Dettaglio esercizio: il coach spiega esecuzione e consigli una frase alla volta (tocco = avanti).
class _CoachSpiega extends StatefulWidget {
  final ExerciseInfo info;
  const _CoachSpiega(this.info);
  @override
  State<_CoachSpiega> createState() => _CoachSpiegaState();
}

class _CoachSpiegaState extends State<_CoachSpiega> {
  int _i = 0;
  List<(bool, String)> _frasi = const [];

  @override
  void initState() {
    super.initState();
    spiegazione(widget.info).then((t) {
      if (!mounted) return;
      setState(() => _frasi = [
            for (final f in frasi(t.$1)) (false, f),
            for (final f in frasi(t.$2)) (true, f),
          ]);
    });
  }

  void _vai(int d) => setState(() => _i = (_i + d) % _frasi.length);

  @override
  Widget build(BuildContext context) {
    if (_frasi.isEmpty) return const SizedBox.shrink();
    final consiglio = _frasi[_i].$1;
    final n = _frasi.where((f) => f.$1 == consiglio).length;
    final k = _frasi.take(_i + 1).where((f) => f.$1 == consiglio).length;
    Widget freccia(IconData icona, int d) => IconButton(
          onPressed: () => _vai(d),
          visualDensity: VisualDensity.compact,
          icon: Icon(icona, color: Colors.black87),
        );
    return Row(
      children: [
        const _Coach('spiega', height: 136),
        const SizedBox(width: 6),
        Expanded(
          child: GestureDetector(
            onTap: () => _vai(1),
            child: _Fumetto(
              '',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${consiglio ? AppL.tips : AppL.execution}${n > 1 ? ' $k/$n' : ''}',
                    style: TextStyle(
                      color: consiglio ? const Color(0xFF9A6700) : const Color(0xFF00697A),
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  // alto quanto la frase più lunga: cambiando frase la pagina non salta
                  IndexedStack(
                    index: _i,
                    children: [
                      for (final f in _frasi)
                        SizedBox(
                          width: double.infinity,
                          child: Text(
                            f.$2,
                            // l'app resta da sinistra a destra anche in arabo: senza verso, il punto finale va dalla parte sbagliata
                            textDirection: AppL.lang == 'ar' ? TextDirection.rtl : null,
                            style: const TextStyle(color: Colors.black87, fontSize: 14, fontWeight: FontWeight.w600, height: 1.35),
                          ),
                        ),
                    ],
                  ),
                  if (_frasi.length > 1)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [freccia(Icons.arrow_back_rounded, -1), freccia(Icons.arrow_forward_rounded, 1)],
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Esecuzione e consigli nella lingua dell'app: l'italiano sta nel catalogo, le altre in assets/spiega/<lingua>.json
/// ({nome: [esecuzione, consigli]}), lette solo qui. Se cambi un testo italiano, ritraducilo anche lì.
Future<(String, String)> spiegazione(ExerciseInfo info) async {
  final e = canonicalExercise(info);
  if (AppL.lang != 'it') {
    try {
      final m = jsonDecode(await rootBundle.loadString('assets/spiega/${AppL.lang}.json')) as Map;
      final t = m[e.name] as List;
      return (t[0] as String, t[1] as String);
    } catch (_) {} // web senza rete: meglio l'italiano che niente
  }
  return (e.execution, e.tips);
}

/// Frasi di un testo del catalogo, da dire una alla volta.
List<String> frasi(String t) => [
      for (final f in t.split(RegExp(r'(?<=[.!?؟])\s+'))) if (f.trim().isNotEmpty) f.trim(),
    ];

/// Il coach dice una cosa: true = pulsante principale, false = [no], null = chiuso senza scegliere.
Future<bool?> coachDialog(BuildContext context, String clip, String testo, {String? ok, String? no, bool scelta = false}) => showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (scelta) ...[
                _Fumetto(testo, size: 18, sotto: true),
                const SizedBox(height: 6),
                _CoachScelta(height: scala.min(240, MediaQuery.sizeOf(c).height * 0.3)),
              ] else
                _CoachDice.sotto(clip, testo, height: scala.min(320, MediaQuery.sizeOf(c).height * 0.38)),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: appAccentNotifier.value,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                  onPressed: () => Navigator.pop(c, true),
                  child: Text(ok ?? AppL.gotIt, textAlign: TextAlign.center),
                ),
              ),
              if (no != null) TextButton(onPressed: () => Navigator.pop(c, false), child: Text(no)),
            ],
          ),
        ),
      ),
    );

/// Spiegazione della prima volta: [pref] ricorda che è già stata vista.
Future<void> coachUnaVolta(BuildContext context, String pref, String clip, String testo, {bool scelta = false}) async {
  final prefs = await SharedPreferences.getInstance();
  // se sopra c'è già un'altra schermata o un avviso, si ripresenta la volta dopo
  if ((prefs.getBool(pref) ?? false) || !context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
  await prefs.setBool(pref, true);
  if (context.mounted) await coachDialog(context, clip, testo, scelta: scelta);
}

// --- SUGGESTION OVERLAY MODAL ---
class _SuggestionOverlay extends StatefulWidget {
  final bool isWeight;
  final int targetReps;
  final VoidCallback onDismiss;
  const _SuggestionOverlay({required this.isWeight, required this.targetReps, required this.onDismiss});
  @override
  State<_SuggestionOverlay> createState() => _SuggestionOverlayState();
}

class _SuggestionOverlayState extends State<_SuggestionOverlay> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 220))..forward();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = _isDarkCtx(context);
    final accent = Theme.of(context).colorScheme.primary;
    final anim = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    final title = widget.isWeight ? AppL.increaseWeight : AppL.tryReps(widget.targetReps);
    return Material(
      color: Colors.transparent,
      child: FadeTransition(
        opacity: anim,
        child: GestureDetector(
          onTap: widget.onDismiss,
          child: Container(
            color: Colors.black.withAlpha(120),
            alignment: Alignment.center,
            child: ScaleTransition(
              scale: Tween(begin: 0.94, end: 1.0).animate(anim),
              child: GestureDetector(
                onTap: () {},
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 28),
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
                  decoration: BoxDecoration(
                    color: dark ? const Color(0xFF1C1C1E) : Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: dark ? Colors.white10 : Colors.black12),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _CoachDice.sotto(
                        widget.isWeight ? 'peso' : 'reps',
                        title,
                        size: 20,
                        height: scala.min(320, MediaQuery.sizeOf(context).height * 0.38),
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: widget.onDismiss,
                          style: FilledButton.styleFrom(
                            backgroundColor: accent,
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(vertical: 13),
                          ),
                          child: Text(AppL.tryWeightBtn),
                        ),
                      ),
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

// --- AVVISO RECORD: toast in alto, non blocca i tocchi ---
class _RecordOverlay extends StatefulWidget {
  final String lang;
  final VoidCallback onDone;
  const _RecordOverlay({required this.lang, required this.onDone});
  @override
  State<_RecordOverlay> createState() => _RecordOverlayState();
}

class _RecordOverlayState extends State<_RecordOverlay> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 260))..forward();

  @override
  void initState() {
    super.initState();
    // il chiamante rimuove l'entry a 4300 ms, quando il coach è diventato coppa: uscita animata poco prima
    Future.delayed(const Duration(milliseconds: 4000), () {
      if (mounted) _ctrl.reverse();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = _isDarkCtx(context);
    const gold = Color(0xFFFFC107);
    final anim = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    return IgnorePointer(
      child: Material(
        color: Colors.transparent,
        child: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: Tween(begin: const Offset(0, -0.6), end: Offset.zero).animate(anim),
                child: Container(
                  margin: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                  decoration: BoxDecoration(
                    color: dark ? const Color(0xFF1C1C1E) : Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: gold.withAlpha(110)),
                    boxShadow: [BoxShadow(color: Colors.black.withAlpha(60), blurRadius: 18, offset: const Offset(0, 6))],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _Coach('record', height: MediaQuery.textScalerOf(context).scale(1) > 1.15 ? 110 : 140),
                      const SizedBox(width: 6),
                      Flexible(child: _Fumetto('${AppL.newPersonalRecord}\n${AppL.keepPushing}', size: MediaQuery.textScalerOf(context).scale(1) > 1.15 ? 14 : 17)),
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

// --- RING PAINTER TIMER ---
class _RestRingPainter extends CustomPainter {
  final double progress;
  final Color color;
  const _RestRingPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 14;
    const strokeW = 12.0;
    const startAngle = -scala.pi / 2;

    // Traccia di sfondo
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = Colors.white.withAlpha(20)
        ..strokeWidth = strokeW
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );

    if (progress <= 0) return;

    // Glow (arco allargato e sfocato)
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      2 * scala.pi * progress,
      false,
      Paint()
        ..color = color.withAlpha(60)
        ..strokeWidth = strokeW + 10
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
    );

    // Arco principale
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      2 * scala.pi * progress,
      false,
      Paint()
        ..color = color
        ..strokeWidth = strokeW
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_RestRingPainter old) =>
      old.progress != progress || old.color != color;
}

// --- SHARE SHEETS (card compatte nello stile dell'app) ---
String _shareWeightLabel(double kg, bool usePounds) {
  final unit = usePounds ? 'lb' : 'kg';
  final val = formatWeightValue(
    kg,
    usePounds: usePounds,
    maxDecimals: usePounds ? 1 : 2,
  );
  return '$val $unit';
}

String _shareDurationLabel(int? minutes) {
  if (minutes == null || minutes <= 0 || minutes > 240) return '';
  if (minutes >= 60) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '${h}h' : '${h}h ${m.toString().padLeft(2, '0')}m';
  }
  return '$minutes min';
}

class _WorkoutExShareRow {
  final String name;
  final String displaySet;
  final String? deltaLabel;
  final bool improved;
  final bool isRecord;
  const _WorkoutExShareRow({
    required this.name,
    required this.displaySet,
    this.deltaLabel,
    this.improved = false,
    this.isRecord = false,
  });
}

class _WorkoutShareSheet extends StatefulWidget {
  final List<Map<String, dynamic>> exercises;
  final Map<String, List<Map<String, dynamic>>> previousResults;
  final int? durationMinutes;
  final List<({String exercise, double w, int r})> records;
  final bool usePounds;
  final int streak;
  final Color accent;
  final Set<String> streakDoneNames;
  final double? progressPercent;
  final List<String> allSessionNames;
  final Map<String, String?> gifs; // GIF scelte nella scheda; le altre si cercano per nome
  const _WorkoutShareSheet({
    required this.exercises,
    required this.streak,
    required this.accent,
    this.previousResults = const {},
    this.durationMinutes,
    this.records = const [],
    this.usePounds = false,
    this.streakDoneNames = const {},
    this.progressPercent,
    this.allSessionNames = const [],
    this.gifs = const {},
  });
  @override
  State<_WorkoutShareSheet> createState() => _WorkoutShareSheetState();
}

class _WorkoutShareSheetState extends State<_WorkoutShareSheet> with _ShareStudio {
  bool _showStreak = true;
  bool _showWeeklyBadges = true;
  bool _showSessionProgress = true;
  bool _showExercises = true;
  bool _showDuration = true;

  String? _formatSetDelta(double w, int r, double pw, int pr) {
    final dW = w - pw;
    final dR = r - pr;
    if (w > 0 && pw > 0 && dW > 0.05) {
      return '+${_shareWeightLabel(dW, widget.usePounds)}';
    }
    if (w > 0 && pw <= 0) {
      return '+${_shareWeightLabel(w, widget.usePounds)}';
    }
    if (dR > 0) {
      return '+$dR ${dR == 1 ? 'rep' : 'reps'}';
    }
    if (dW.abs() > 0.05) {
      return '${dW > 0 ? '+' : '-'}${_shareWeightLabel(dW.abs(), widget.usePounds)}';
    }
    return null;
  }

  List<_WorkoutExShareRow> _analyzeExercises() {
    final recNames = {for (final rec in widget.records) rec.exercise};
    final recRows = <_WorkoutExShareRow>[];
    final impRows = <_WorkoutExShareRow>[];
    final otherRows = <_WorkoutExShareRow>[];

    for (final ex in widget.exercises) {
      final rawName = (ex['exercise'] as String?) ?? '';
      if (rawName.isEmpty) continue;
      final series = (ex['series'] as List?) ?? const [];
      final currBest = bestSet(series);
      if (currBest == null) continue;

      final isRec = recNames.contains(rawName);
      final prevSeries = widget.previousResults[rawName];
      final gain = setGain(series, prevSeries ?? const [], record: isRec);
      final dispW = gain?.w ?? currBest.w;
      final dispR = gain?.r ?? currBest.r;
      final improved = gain != null;
      final deltaLabel = gain == null ? null : _formatSetDelta(gain.w, gain.r, gain.pw, gain.pr);

      final displaySet = dispW > 0
          ? '${_shareWeightLabel(dispW, widget.usePounds)} × $dispR'
          : '$dispR reps';

      final row = _WorkoutExShareRow(
        name: rawName,
        displaySet: displaySet,
        deltaLabel: deltaLabel,
        improved: improved,
        isRecord: isRec,
      );
      if (isRec) {
        recRows.add(row);
      } else if (improved) {
        impRows.add(row);
      } else {
        otherRows.add(row);
      }
    }
    return [...recRows, ...impRows, ...otherRows];
  }

  Widget _buildCard(Color accent, [bool overPhoto = false]) {
    final rows = _analyzeExercises();
    final dur = _showDuration ? _shareDurationLabel(widget.durationMinutes) : '';
    final pct = _showSessionProgress ? widget.progressPercent : null;
    final names = widget.allSessionNames.isNotEmpty ? widget.allSessionNames : widget.streakDoneNames.toList();
    return _shareExerciseCard(
      accent: accent,
      overPhoto: overPhoto,
      layout: _shareLayout,
      rings: [
        if (dur.isNotEmpty) _ShareRing(icon: Icons.timer_outlined, value: dur, color: accent),
        if (_showStreak || _showWeeklyBadges)
          _ShareRing(
            icon: Icons.local_fire_department_rounded,
            value: _showStreak ? '${widget.streak}' : '',
            color: Colors.orange,
            parts: [if (_showWeeklyBadges) for (final n in names) widget.streakDoneNames.contains(n)],
          ),
        if (pct != null) _shareTrendRing(pct, 1),
      ],
      tiles: [
        if (_showExercises)
          for (final r in rows)
            (name: r.name, gif: widget.gifs[r.name], set: r.displaySet, delta: r.improved || r.isRecord ? r.deltaLabel : null, record: r.isRecord),
      ],
    );
  }

  @override
  Widget shareCard(bool overPhoto) => _buildCard(widget.accent, overPhoto);

  @override
  bool get hasRecord => widget.records.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final accent = widget.accent;
    return Container(
      decoration: BoxDecoration(
        color: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        _bottomNavInset(context) + MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40, height: 4,
            decoration: BoxDecoration(color: _isDarkCtx(context) ? Colors.white24 : Colors.black26, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(height: 16),
          Text(
            AppL.shareWorkout,
            style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87, fontWeight: FontWeight.w700, fontSize: 16),
          ),
          const SizedBox(height: 14),
          shareStage(context),
          const SizedBox(height: 14),
          layoutPicker(context, widget.accent),
          const SizedBox(height: 12),
          // Badge toggles
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              _toggleChip(
                AppL.exercises,
                _showExercises,
                () => setState(() => _showExercises = !_showExercises),
                accent,
              ),
              if (_shareDurationLabel(widget.durationMinutes).isNotEmpty)
                _toggleChip(
                  AppL.workoutDuration,
                  _showDuration,
                  () => setState(() => _showDuration = !_showDuration),
                  accent,
                ),
              _toggleChip(
                'Streak',
                _showStreak,
                () => setState(() => _showStreak = !_showStreak),
                accent,
              ),
              _toggleChip(
                AppL.microcycleBadges,
                _showWeeklyBadges,
                () => setState(() => _showWeeklyBadges = !_showWeeklyBadges),
                accent,
              ),
              if (widget.progressPercent != null)
                _toggleChip(
                  AppL.vsPrevious,
                  _showSessionProgress,
                  () => setState(() => _showSessionProgress = !_showSessionProgress),
                  accent,
                ),
            ],
          ),
          const SizedBox(height: 16),
          shareActions(context, widget.accent, 'gymapp_workout'),
        ],
      ),
      ),
    );
  }

  Widget _toggleChip(String label, bool active, VoidCallback onTap, Color c) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? c.withAlpha(40) : (_isDarkCtx(context) ? Colors.white10 : Colors.black.withAlpha(10)),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: active ? c : (_isDarkCtx(context) ? Colors.white24 : Colors.black26)),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? c : (_isDarkCtx(context) ? Colors.white54 : Colors.black54),
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// PNG della card in [key] (pixelRatio 3: il palco 360x640 esce 1080x1920, formato storia).
/// [gallery] salva in Galleria, [instagram] apre Instagram (Feed, Storie, Direct li sceglie lui).
/// Se non riesce (Instagram assente, Android < 10 senza permesso) si apre il foglio di sistema. true = salvata.
/// Con [_shareVideo] e almeno una GIF esce un video; se la codifica non riesce si ripiega sull'immagine.
Future<bool> _shareCardFile(GlobalKey key, String name, {String text = '', bool instagram = false, bool gallery = false}) async {
  String? path;
  if (_shareVideo && _MovingGif.live.isNotEmpty) {
    try {
      path = await _shareCardVideo(key, name);
    } catch (e) {
      debugPrint('video sharecard: $e');
    }
  }
  final video = path != null;
  if (path == null) {
    final boundary = key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return false;
    final image = await boundary.toImage(pixelRatio: 3.0);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) return false;
    path = '${(await getTemporaryDirectory()).path}/$name.png';
    await File(path).writeAsBytes(bytes.buffer.asUint8List());
  }
  if (gallery && await _gymFileChannel.invokeMethod<bool>('saveImage', {'path': path}) == true) return true;
  if (instagram && await _gymFileChannel.invokeMethod<bool>('shareInstagram', {'path': path}) == true) return false;
  await Share.shareXFiles([XFile(path, mimeType: video ? 'video/mp4' : 'image/png')], text: text);
  return false;
}

int _shareLayout = 0; // 0 griglia, 1 colonna, 2 striscia
bool _shareCoach = true; // il coach in piedi sulla card
FiltroFoto _shareFiltro = FiltroFoto.originale;

/// Card da condividere come Strava: foto dalla fotocamera (card già sovrapposta) o dalla galleria,
/// palco 9:16 da storia con la card spostabile e ridimensionabile, poi salva, Instagram o condividi.
mixin _ShareStudio<T extends StatefulWidget> on State<T> {
  final cardKey = GlobalKey();
  Uint8List? photo;
  Offset cardShift = Offset.zero; // dalla posizione base: in basso al centro
  double cardScale = 0.8;
  bool sharing = false, saved = false;

  bool get hasLayouts => true;
  bool get canVideo => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      if (hasLayouts) _setLayout((p.getInt('share_layout') ?? 0).clamp(0, 2));
      _setVideo(canVideo && (p.getBool('share_video') ?? false));
      setState(() {
        _shareCoach = p.getBool('share_coach') ?? true;
        _shareFiltro = FiltroFoto.values[(p.getInt('share_filtro') ?? 0).clamp(0, FiltroFoto.values.length - 1)];
      });
    });
  }

  void _setVideo(bool on) {
    setState(() => _shareVideo = on);
    _ticker?.cancel();
    _ticker = on ? Timer.periodic(const Duration(milliseconds: 100), (_) => sharing ? null : _shareClock.value += 100) : null;
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _setLayout(int l) => setState(() {
        _shareLayout = l;
        // la colonna parte di lato: il centro della foto resta libero
        cardShift = Offset(l == 1 ? -88 : 0, 0);
      });

  /// Griglia, colonna o striscia (ogni foto ha lo spazio libero in un punto diverso) e immagine o video.
  Widget layoutPicker(BuildContext context, Color accent) {
    Widget pick<V>(V value, List<(V, IconData, String)> items, ValueChanged<V> onChanged) => SegmentedButton<V>(
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            selectedBackgroundColor: accent.withAlpha(40),
            selectedForegroundColor: accent,
            foregroundColor: _isDarkCtx(context) ? Colors.white54 : Colors.black54,
          ),
          segments: [for (final (v, icon, tip) in items) ButtonSegment(value: v, icon: Icon(icon), tooltip: tip)],
          selected: {value},
          onSelectionChanged: sharing ? null : (v) => onChanged(v.first),
        );
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      alignment: WrapAlignment.center,
      children: [
        if (hasLayouts)
          pick(_shareLayout, [
            (0, Icons.grid_view_rounded, AppL.layoutGrid),
            (1, Icons.view_agenda_outlined, AppL.layoutColumn),
            (2, Icons.view_column_outlined, AppL.layoutStrip),
          ], (v) {
            _setLayout(v);
            SharedPreferences.getInstance().then((p) => p.setInt('share_layout', v));
          }),
        if (canVideo)
          pick(_shareVideo, [
            (false, Icons.image_outlined, AppL.shareAsImage),
            (true, Icons.movie_outlined, 'Video'),
          ], (v) {
            _setVideo(v);
            SharedPreferences.getInstance().then((p) => p.setBool('share_video', v));
          }),
        pick(_shareCoach, [
          (false, Icons.person_off_outlined, 'Coach'),
          (true, Icons.sports_gymnastics_rounded, 'Coach'),
        ], (v) {
          setState(() => _shareCoach = v);
          SharedPreferences.getInstance().then((p) => p.setBool('share_coach', v));
        }),
      ],
    );
  }

  /// La card; [overPhoto] = velo semitrasparente sopra la foto.
  Widget shareCard(bool overPhoto);

  bool get hasRecord => false;

  /// La card col coach in piedi sul bordo: sulla foto sta accanto a te e si muove con la card, senza foto parla.
  /// Nel video si anima, e col record si trasforma in coppa.
  Widget _cardColCoach(bool overPhoto) {
    final card = shareCard(overPhoto);
    if (!_shareCoach) return card;
    final d = coachDonna.value, clip = hasRecord && _shareVideo ? 'record' : 'fine';
    final h = overPhoto ? 150.0 : 112.0;
    final coach = SizedBox(
      height: h,
      width: h * _Coach.lato(clip, d),
      child: _shareGif(_Coach.asset(clip, d), 400, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
    );
    // la card a colonna è stretta: niente fumetto
    final parla = !overPhoto && !(hasLayouts && _shareLayout == 1);
    final insieme = Stack(
      children: [
        Padding(padding: EdgeInsets.only(top: h - 1), child: card),
        PositionedDirectional(
          top: 0,
          start: parla ? 14 : null,
          end: 14,
          height: h,
          child: parla
              ? Row(children: [
                  coach,
                  const SizedBox(width: 6),
                  Flexible(child: _Fumetto(hasRecord ? AppL.coachRecord : AppL.coachKeepOn)),
                ])
              : coach,
        ),
      ],
    );
    return overPhoto
        ? insieme
        : DecoratedBox(
            decoration: BoxDecoration(color: const Color(0xFF0E0E10), borderRadius: BorderRadius.circular(20)),
            child: Padding(padding: const EdgeInsets.only(top: 10), child: insieme),
          );
  }

  void _setFiltro(FiltroFoto f) {
    setState(() => _shareFiltro = f);
    SharedPreferences.getInstance().then((p) => p.setInt('share_filtro', f.index));
  }

  void _moveCard(Offset shift, double scale) => setState(() {
        cardShift = shift;
        cardScale = scale;
      });

  Future<void> _openCamera() async {
    final r = await Navigator.of(context).push<(Uint8List, Offset, double)>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _ShareCameraPage(card: _cardColCoach(true), filtro: _shareFiltro, onFiltro: _setFiltro, shift: cardShift, scale: cardScale),
    ));
    if (r == null || !mounted) return;
    setState(() {
      photo = r.$1;
      cardShift = r.$2;
      cardScale = r.$3;
    });
  }

  Future<void> _pickGallery() async {
    final bytes = await (await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2160))?.readAsBytes();
    if (bytes != null && mounted) setState(() => photo = bytes);
  }

  Future<void> _send(String name, String text, {bool instagram = false, bool gallery = false}) async {
    if (sharing) return;
    setState(() => sharing = true);
    try {
      if (await _shareCardFile(cardKey, name, text: text, instagram: instagram, gallery: gallery) && mounted) {
        setState(() => saved = true);
        Future.delayed(const Duration(seconds: 2), () => mounted ? setState(() => saved = false) : null);
      }
    } finally {
      if (mounted) setState(() => sharing = false);
    }
  }

  /// Senza foto la card da sola; con la foto il palco 9:16, alto poco più di metà schermo.
  /// Ferma ai tocchi mentre si esporta: il video si costruisce da più scatti.
  Widget shareStage(BuildContext context) => IgnorePointer(ignoring: sharing, child: _stage(context));

  Widget _stage(BuildContext context) {
    final p = photo;
    if (p == null) return RepaintBoundary(key: cardKey, child: _cardColCoach(false));
    final h = MediaQuery.sizeOf(context).height * 0.56;
    return Column(
      children: [
        SizedBox(
          width: h * 9 / 16,
          height: h,
          child: Stack(
            children: [
              Positioned.fill(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: FittedBox(
                    child: _StoryCanvas(
                      boundaryKey: cardKey,
                      background: FotoFiltrata(p, _shareFiltro),
                      card: _cardColCoach(true),
                      shift: cardShift,
                      scale: cardScale,
                      onMove: _moveCard,
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 6,
                right: 6,
                child: IconButton.filledTonal(
                  tooltip: AppL.shareRemovePhoto,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () => setState(() => photo = null),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        _FiltriFoto(_shareFiltro, _setFiltro, dark: _isDarkCtx(context)),
        const SizedBox(height: 6),
        Text(AppL.shareDragHint, style: TextStyle(fontSize: 11.5, color: _isDarkCtx(context) ? Colors.white54 : Colors.black54)),
      ],
    );
  }

  /// Azioni uguali nei tre fogli: cerchi con l'etichetta sotto, Condividi pieno nel colore accent.
  Widget shareActions(BuildContext context, Color accent, String name, {String text = ''}) {
    final dark = _isDarkCtx(context);
    final fg = dark ? Colors.white : Colors.black87;
    final android = !kIsWeb && Platform.isAndroid;
    Widget action(String label, Widget icon, VoidCallback onTap, {Color? bg, Gradient? gradient}) => Expanded(
          child: InkWell(
            onTap: sharing ? null : onTap,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: gradient != null ? null : bg ?? (dark ? Colors.white10 : Colors.black.withAlpha(12)),
                      gradient: gradient,
                    ),
                    child: Center(child: icon),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: dark ? Colors.white70 : Colors.black87),
                  ),
                ],
              ),
            ),
          ),
        );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        action(AppL.shareCamera, Icon(Icons.photo_camera_rounded, color: fg), _openCamera),
        action(AppL.shareGallery, Icon(Icons.photo_library_rounded, color: fg), _pickGallery),
        if (android)
          action(
            saved ? AppL.shareSaved : AppL.shareSave,
            Icon(saved ? Icons.check_rounded : Icons.download_rounded, color: saved ? accent : fg),
            () => _send(name, text, gallery: true),
          ),
        if (android)
          action(
            'Instagram',
            const Icon(Icons.camera_alt_outlined, color: Colors.white),
            () => _send(name, text, instagram: true),
            gradient: const LinearGradient(
              begin: Alignment.bottomLeft,
              end: Alignment.topRight,
              colors: [Color(0xFFFEDA75), Color(0xFFFA7E1E), Color(0xFFD62976), Color(0xFF962FBF), Color(0xFF4F5BD5)],
            ),
          ),
        action(
          AppL.share,
          sharing
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
              : const Icon(Icons.share_rounded, color: Colors.black),
          () => _send(name, text),
          bg: accent,
        ),
      ],
    );
  }
}

/// Vince subito l'arena: se no il trascinamento verticale se lo prende il foglio (scroll o chiusura).
class _EagerScale extends ScaleGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

/// Palco da storia 360x640: [background] a tutto campo, [card] in basso al centro spostata di [shift]
/// e scalata di [scale]. Un dito sposta la card, due la ridimensionano.
class _StoryCanvas extends StatefulWidget {
  final Key? boundaryKey;
  final Widget background, card;
  final Offset shift;
  final double scale;
  final void Function(Offset shift, double scale) onMove;
  const _StoryCanvas({this.boundaryKey, required this.background, required this.card, required this.shift, required this.scale, required this.onMove});

  @override
  State<_StoryCanvas> createState() => _StoryCanvasState();
}

class _StoryCanvasState extends State<_StoryCanvas> {
  Offset _focus0 = Offset.zero, _shift0 = Offset.zero;
  double _scale0 = 1;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: {
          _EagerScale: GestureRecognizerFactoryWithHandlers<_EagerScale>(
            _EagerScale.new,
            (r) => r
              ..onStart = (d) {
                _focus0 = d.localFocalPoint;
                _shift0 = widget.shift;
                _scale0 = widget.scale;
              }
              ..onUpdate = (d) {
                final s = _shift0 + d.localFocalPoint - _focus0;
                // ponytail: limiti larghi, servono solo a non perdere la card fuori dal palco
                widget.onMove(Offset(s.dx.clamp(-220.0, 220.0), s.dy.clamp(-600.0, 120.0)), (_scale0 * d.scale).clamp(0.35, 1.3));
              },
          ),
        },
        child: RepaintBoundary(
          key: widget.boundaryKey,
          child: SizedBox(
            width: 360,
            height: 640,
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.hardEdge,
              children: [
                widget.background,
                OverflowBox(
                  minWidth: 0,
                  minHeight: 0,
                  maxHeight: double.infinity,
                  alignment: Alignment.bottomCenter,
                  child: Transform.translate(
                    offset: widget.shift,
                    child: Transform.scale(
                      scale: widget.scale,
                      alignment: Alignment.bottomCenter,
                      child: Padding(padding: const EdgeInsets.only(bottom: 28), child: widget.card),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

/// Fotocamera con la card già sovrapposta, nella stessa inquadratura 9:16 della storia.
/// Restituisce (foto, spostamento, scala) per riaprire il palco com'era.
class _ShareCameraPage extends StatefulWidget {
  final Widget card;
  final Offset shift;
  final double scale;
  final FiltroFoto filtro;
  final ValueChanged<FiltroFoto> onFiltro;
  const _ShareCameraPage({required this.filtro, required this.onFiltro, required this.card, required this.shift, required this.scale});

  @override
  State<_ShareCameraPage> createState() => _ShareCameraPageState();
}

class _ShareCameraPageState extends State<_ShareCameraPage> {
  List<CameraDescription> _cams = [];
  CameraController? _c;
  late Offset _shift = widget.shift;
  late double _scale = widget.scale;
  late FiltroFoto _filtro = widget.filtro;
  // il pizzico sul palco ridimensiona già la card: zoom ed esposizione hanno i loro cursori
  double _zoom = 1, _zoomMin = 1, _zoomMax = 1, _luce = 0, _luceMin = 0, _luceMax = 0;
  bool _busy = false, _failed = false;

  @override
  void initState() {
    super.initState();
    availableCameras().then((cams) {
      _cams = cams;
      return _open(cams.indexWhere((c) => c.lensDirection == CameraLensDirection.back).clamp(0, cams.length - 1));
    }).catchError(_fail);
  }

  void _fail(Object _) {
    if (mounted) setState(() => _failed = true);
  }

  Future<void> _open(int i) async {
    final old = _c;
    setState(() => _c = null);
    await old?.dispose();
    final c = CameraController(_cams[i], ResolutionPreset.veryHigh, enableAudio: false);
    await c.initialize();
    var limiti = const [1.0, 1.0, 0.0, 0.0];
    try {
      limiti = await Future.wait([c.getMinZoomLevel(), c.getMaxZoomLevel(), c.getMinExposureOffset(), c.getMaxExposureOffset()]);
    } catch (_) {} // web o fotocamera senza comandi: restano nascosti
    if (!mounted) return c.dispose();
    setState(() {
      _c = c;
      _zoomMin = limiti[0];
      _zoomMax = scala.max(limiti[0], scala.min(limiti[1], 8.0)); // oltre 8x è solo ingrandimento digitale
      _zoom = 1.0.clamp(_zoomMin, _zoomMax);
      _luceMin = limiti[2];
      _luceMax = limiti[3];
      _luce = 0;
    });
  }

  void _setZoom(double v) {
    v = (v - 1).abs() < 0.06 ? 1.0 : v; // l'1x si ritrova facilmente
    setState(() => _zoom = v.clamp(_zoomMin, _zoomMax));
    _c?.setZoomLevel(_zoom).catchError((_) {});
  }

  void _setLuce(double v) {
    setState(() => _luce = v);
    _c?.setExposureOffset(v).then<void>((_) {}, onError: (_) {});
  }

  Widget _cursore({required Widget capo, required String tip, required double v, required double min, required double max, required VoidCallback azzera, required ValueChanged<double> onChanged}) => Expanded(
        child: Row(children: [
          Tooltip(
            message: tip,
            child: InkWell(
              onTap: azzera,
              borderRadius: BorderRadius.circular(20),
              child: SizedBox(width: 44, height: 40, child: Center(child: capo)),
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                activeTrackColor: appAccentNotifier.value,
                inactiveTrackColor: Colors.white24,
                thumbColor: Colors.white,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
              ),
              child: Slider(value: v.clamp(min, max), min: min, max: max, onChanged: onChanged),
            ),
          ),
        ]),
      );

  Future<void> _shoot() async {
    final c = _c;
    if (c == null || _busy) return;
    setState(() => _busy = true);
    try {
      final bytes = await (await c.takePicture()).readAsBytes();
      if (mounted) Navigator.pop(context, (bytes, _shift, _scale));
    } catch (_) {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: AspectRatio(
                  aspectRatio: 9 / 16,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: FittedBox(
                      child: _StoryCanvas(
                        background: c != null
                            ? FittedBox(
                                fit: BoxFit.cover,
                                clipBehavior: Clip.hardEdge,
                                child: SizedBox(width: 360, height: 360 * c.value.aspectRatio, child: AnteprimaFiltrata(filtro: _filtro, child: CameraPreview(c))),
                              )
                            : Center(
                                child: _failed
                                    ? Padding(
                                        padding: const EdgeInsets.all(32),
                                        child: Text(AppL.cameraUnavailable, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 15)),
                                      )
                                    : const CircularProgressIndicator(color: Colors.white),
                              ),
                        card: widget.card,
                        shift: _shift,
                        scale: _scale,
                        onMove: (s, k) => setState(() {
                          _shift = s;
                          _scale = k;
                        }),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (c != null && (_zoomMax > _zoomMin || _luceMax > _luceMin))
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                child: Row(children: [
                  if (_zoomMax > _zoomMin)
                    // in scala logaritmica: da 1x a 2x c'è lo stesso spazio che da 4x a 8x
                    _cursore(
                      tip: 'Zoom',
                      capo: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('${_zoom.toStringAsFixed(1)}x', style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700)),
                      ),
                      v: scala.log(_zoom),
                      min: scala.log(_zoomMin),
                      max: scala.log(_zoomMax),
                      azzera: () => _setZoom(1),
                      onChanged: (v) => _setZoom(scala.exp(v)),
                    ),
                  if (_luceMax > _luceMin)
                    _cursore(
                      tip: AppL.exposure,
                      capo: Icon(Icons.wb_sunny_outlined, size: 20, color: _luce == 0 ? Colors.white : appAccentNotifier.value),
                      v: _luce,
                      min: _luceMin,
                      max: _luceMax,
                      azzera: () => _setLuce(0),
                      onChanged: _setLuce,
                    ),
                ]),
              ),
            _FiltriFoto(_filtro, (f) {
              setState(() => _filtro = f);
              widget.onFiltro(f);
            }, dark: true),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, color: Colors.white, size: 28),
                  ),
                  GestureDetector(
                    onTap: _shoot,
                    child: Container(
                      width: 74,
                      height: 74,
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 4)),
                      child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: _busy || c == null ? Colors.white38 : Colors.white)),
                    ),
                  ),
                  IconButton(
                    onPressed: _cams.length < 2 || c == null
                        ? null
                        : () => _open((_cams.indexOf(c.description) + 1) % _cams.length).catchError(_fail),
                    icon: const Icon(Icons.cameraswitch_rounded, color: Colors.white, size: 28),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// I filtri di luce per la foto, in fila: sotto l'anteprima della fotocamera e sotto il palco.
class _FiltriFoto extends StatelessWidget {
  final FiltroFoto scelto;
  final ValueChanged<FiltroFoto> onChanged;
  final bool dark;
  const _FiltriFoto(this.scelto, this.onChanged, {required this.dark});

  @override
  Widget build(BuildContext context) {
    final accent = appAccentNotifier.value, fg = dark ? Colors.white70 : Colors.black54;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (f, nome) in [
            (FiltroFoto.originale, AppL.filterNone),
            (FiltroFoto.definito, AppL.filterDefined),
            (FiltroFoto.palestra, AppL.filterGym),
            (FiltroFoto.biancoNero, AppL.filterBw),
          ])
            Semantics(
              button: true,
              selected: f == scelto,
              child: InkWell(
                onTap: () => onChanged(f),
                borderRadius: BorderRadius.circular(20),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                    decoration: BoxDecoration(
                      color: f == scelto ? accent.withAlpha(40) : null,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: f == scelto ? accent : fg.withAlpha(70)),
                    ),
                    child: Text(nome, style: TextStyle(color: f == scelto ? accent : fg, fontSize: 12.5, fontWeight: FontWeight.w600)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Cornice delle card da condividere; [overPhoto] = velo semitrasparente per lasciar vedere la foto.
Widget _shareCardFrame({required Color accent, bool overPhoto = false, double width = 360, required Widget child}) => Container(
      width: width,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: overPhoto ? const Color(0xCC0E0E10) : null, // si legge anche su foto chiare o piene di dettagli
        gradient: overPhoto
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                stops: const [0, 0.6],
                colors: [Color.alphaBlend(accent.withAlpha(48), const Color(0xFF0E0E10)), const Color(0xFF0E0E10)],
              ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accent.withAlpha(110)),
      ),
      child: child,
    );

/// Pulsante tonale dei punti che aprono le sharecard, uguale ovunque: forma e carattere dal tema.
Widget _tonalButton(IconData icon, String label, Color color, VoidCallback onTap, {double height = 46}) => FilledButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 18),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      style: FilledButton.styleFrom(
        backgroundColor: color.withAlpha(40),
        foregroundColor: color,
        minimumSize: Size(0, height),
        padding: const EdgeInsets.symmetric(horizontal: 14),
      ),
    );

/// Un numero delle card da condividere: anello con icona e valore, senza etichetta.
/// [parts] divide l'anello in spicchi, accesi o spenti (i giorni del microciclo).
class _ShareRing extends StatelessWidget {
  final IconData icon;
  final String value;
  final Color color;
  final List<bool> parts;
  const _ShareRing({required this.icon, required this.value, required this.color, this.parts = const []});

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: 52,
        child: CustomPaint(
          painter: _ShareRingPainter(color, parts),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: value.isEmpty
                  ? Icon(icon, color: color, size: 26)
                  : Column(
                      children: [
                        Icon(icon, color: color, size: 15),
                        Text(value,
                            maxLines: 1,
                            style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w900, height: 1.15)),
                      ],
                    ),
            ),
          ),
        ),
      );
}

class _ShareRingPainter extends CustomPainter {
  final Color color;
  final List<bool> parts;
  const _ShareRingPainter(this.color, this.parts);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(2.5);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4;
    if (parts.length < 2) {
      canvas.drawOval(rect, p..color = parts.contains(false) ? Colors.white24 : color);
      return;
    }
    final step = 2 * scala.pi / parts.length;
    final gap = scala.min(0.2, step * 0.3);
    for (int i = 0; i < parts.length; i++) {
      canvas.drawArc(rect, -scala.pi / 2 + step * i + gap / 2, step - gap, false, p..color = parts[i] ? color : Colors.white24);
    }
  }

  @override
  bool shouldRepaint(_ShareRingPainter old) => true;
}

_ShareRing _shareTrendRing(double pct, int decimals) => _ShareRing(
      icon: pct >= 0 ? Icons.trending_up_rounded : Icons.trending_down_rounded,
      value: '${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(decimals)}%',
      color: pct >= 0 ? _kUp : _kDown,
    );

/// La GIF ferma sul primo fotogramma: lo scatto della card cadrebbe su uno di passaggio, sdoppiato.
class _StillGif extends ImageProvider<_StillGif> {
  final String asset;
  final int height;
  const _StillGif(this.asset, this.height);

  @override
  Future<_StillGif> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_StillGif key, ImageDecoderCallback decode) => OneFrameImageStreamCompleter(() async {
        final codec = await decode(
          await rootBundle.loadBuffer(asset),
          getTargetSize: (_, __) => ui.TargetImageSize(height: height),
        );
        final frame = await codec.getNextFrame();
        codec.dispose();
        return ImageInfo(image: frame.image, debugLabel: asset);
      }());

  @override
  bool operator ==(Object other) => other is _StillGif && other.asset == asset && other.height == height;

  @override
  int get hashCode => Object.hash(asset, height);
}

bool _shareVideo = false; // sharecard con le GIF in movimento (video) o immagine
final _shareClock = ValueNotifier<int>(0); // ms: unico orologio delle GIF, così il video è identico all'anteprima

Widget _shareGif(String asset, int height, {AlignmentGeometry alignment = Alignment.center, required ImageErrorWidgetBuilder errorBuilder}) {
  final still = Image(image: _StillGif(asset, height), fit: BoxFit.contain, alignment: alignment, errorBuilder: errorBuilder);
  return _shareVideo ? _MovingGif(asset, height, alignment, still, key: ValueKey('$asset$height')) : still;
}

/// GIF mossa da [_shareClock]: per il video serve decidere quale fotogramma si vede a ogni scatto.
class _MovingGif extends StatefulWidget {
  final String asset;
  final int height;
  final AlignmentGeometry alignment;
  final Widget still; // finché carica o se non si apre
  const _MovingGif(this.asset, this.height, this.alignment, this.still, {super.key});

  static final live = <_MovingGifState>{};

  @override
  State<_MovingGif> createState() => _MovingGifState();
}

class _MovingGifState extends State<_MovingGif> {
  final frames = <ui.Image>[];
  final ends = <int>[]; // fine di ogni fotogramma, ms
  late final Future<void> ready = _load();

  int get total => ends.isEmpty ? 0 : ends.last;
  int frameAt(int ms) => total == 0 ? 0 : ends.indexWhere((e) => ms % total < e);

  @override
  void initState() {
    super.initState();
    _MovingGif.live.add(this);
    ready;
  }

  Future<void> _load() async {
    try {
      final codec = await ui.instantiateImageCodecWithSize(
        await rootBundle.loadBuffer(widget.asset),
        getTargetSize: (_, h) => ui.TargetImageSize(height: scala.min(h, widget.height)),
      );
      for (var i = 0; i < codec.frameCount && mounted; i++) {
        final f = await codec.getNextFrame();
        if (!mounted) {
          f.image.dispose();
          break;
        }
        frames.add(f.image);
        ends.add(total + scala.max(f.duration.inMilliseconds, 20));
      }
      codec.dispose();
      if (mounted) setState(() {});
    } catch (_) {} // resta la GIF ferma
  }

  @override
  void dispose() {
    _MovingGif.live.remove(this);
    for (final f in frames) {
      f.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: _shareClock,
        builder: (_, ms, __) => frames.isEmpty || frames.length != ends.length
            ? widget.still
            : RawImage(image: frames[frameAt(ms)], fit: BoxFit.contain, alignment: widget.alignment.resolve(Directionality.of(context))),
      );
}

/// Video MP4 1080x1920 della card in [key]: uno scatto per ogni cambio di fotogramma, codificato da Android.
Future<String> _shareCardVideo(GlobalKey key, String name) async {
  final gifs = _MovingGif.live.toList();
  await Future.wait(gifs.map((g) => g.ready));
  final longest = gifs.fold(0, (m, g) => scala.max(m, g.total));
  if (longest == 0) throw StateError('nessuna GIF');
  // due giri se la GIF è corta: sotto i 3 secondi Instagram può rifiutarlo
  final length = scala.min(longest < 5000 ? longest * 2 : longest, 10000);
  final path = '${(await getTemporaryDirectory()).path}/$name.mp4';
  await _gymFileChannel.invokeMethod('videoStart', {'path': path});
  try {
    const step = 100;
    for (var t = 0; t < length;) {
      String state(int ms) => gifs.map((g) => g.frameAt(ms)).join(',');
      var n = 1;
      while (t + n * step < length && state(t + n * step) == state(t)) {
        n++;
      }
      _shareClock.value = t;
      await WidgetsBinding.instance.endOfFrame;
      final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await b.toImage(pixelRatio: scala.min(3.0, scala.min(1080 / b.size.width, 1920 / b.size.height)));
      final data = await img.toByteData(); // rgba premoltiplicato
      await _gymFileChannel.invokeMethod('videoFrame', {
        'rgba': data!.buffer.asUint8List(),
        'w': img.width,
        'h': img.height,
        'ticks': n * 3, // 30 fotogrammi al secondo
      });
      img.dispose();
      t += n * step;
    }
  } finally {
    await _gymFileChannel.invokeMethod('videoEnd');
  }
  return path;
}

typedef _ShareTile = ({String name, String? gif, String set, String? delta, bool record});

/// L'esercizio nelle card: la GIF al posto del nome, serie sotto, record (oro) o miglioramento (verde) nell'angolo.
/// [cols] = riquadri sulla riga: da 4 in su sono stretti e il miglioramento scende accanto alla serie.
Widget _shareExTile(_ShareTile t, Color accent, double height, int cols) {
  final narrow = cols >= 4, badge = t.record || t.delta != null;
  final g = exerciseGifPath(t.name, t.gif);
  // senza GIF (esercizio personalizzato) resta il nome: se no non si capisce cos'è
  final name = Center(
    child: Padding(
      padding: const EdgeInsets.all(4),
      child: Text(
        localizedExerciseName(t.name),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: const TextStyle(color: Colors.black87, fontSize: 10, fontWeight: FontWeight.w700, height: 1.1),
      ),
    ),
  );
  return Container(
    height: height,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              g == null
                  ? name
                  : _shareGif(
                      g,
                      (height * 3).round(),
                      // si scosta dalla pillola nell'angolo
                      alignment: AlignmentDirectional(badge && cols == 3 ? -0.7 : 0, 0),
                      errorBuilder: (_, __, ___) => name,
                    ),
              if (badge && !narrow)
                PositionedDirectional(
                  top: 3,
                  end: 3,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(color: t.record ? Colors.amber : _kUp, borderRadius: BorderRadius.circular(8)),
                    child: Row(
                      children: [
                        if (t.record) const Icon(Icons.emoji_events_rounded, size: 10, color: Colors.black),
                        if (t.delta != null)
                          Text(t.delta!, style: const TextStyle(color: Colors.black, fontSize: 9, fontWeight: FontWeight.w800)),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        Container(
          height: narrow ? 30 : 18,
          color: const Color(0xFF1C1C1E),
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              children: [
                Text(t.set, style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w800)),
                if (narrow && badge)
                  Row(
                    children: [
                      if (t.record) const Icon(Icons.emoji_events_rounded, size: 11, color: Colors.amber),
                      if (t.delta != null)
                        Text(t.delta!,
                            style: TextStyle(color: t.record ? Colors.amber : _kUp, fontSize: 10.5, fontWeight: FontWeight.w800)),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

Widget _shareBrand(Color accent) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.asset(
          'assets/icon_client.png',
          width: 28,
          height: 28,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Icon(Icons.fitness_center_rounded, size: 22, color: accent),
        ),
      ),
      const SizedBox(width: 6),
      Text('GymApp', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 18, letterSpacing: 1.2)),
    ],
  );

/// Card di allenamento e progressi nelle tre composizioni ([layout] come [_shareLayout]).
Widget _shareExerciseCard({
  required Color accent,
  required bool overPhoto,
  required int layout,
  required List<Widget> rings,
  required List<_ShareTile> tiles,
  Widget? chart,
}) {
  final column = layout == 1, strip = layout == 2;
  // ponytail: record e migliorati sono già in cima, il resto finisce in un «+N»
  final max = strip ? (chart == null ? 5 : 3) : column ? 6 : 8;
  final shown = tiles.take(max).toList();
  final n = shown.length;
  final perRow = column ? 1 : strip || n <= 4 ? scala.max(1, n) : n <= 6 ? 3 : 4;
  final height = column ? 74.0 : strip ? 82.0 : n <= 3 && chart == null ? 110.0 : perRow == 4 ? 100.0 : 90.0;
  final brand = _shareBrand(accent);
  final ringRow = Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (int i = 0; i < rings.length; i++) ...[if (i > 0) const SizedBox(width: 6), rings[i]],
    ],
  );
  // ogni riga riempie la larghezza: con 5 o 7 esercizi non restano buchi
  final grid = [
    for (int i = 0; i < n; i += perRow)
      Padding(
        padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
        child: Row(
          children: [
            for (int j = i; j < scala.min(i + perRow, n); j++) ...[
              if (j > i) const SizedBox(width: 6),
              Expanded(child: _shareExTile(shown[j], accent, height, strip ? 5 : scala.min(perRow, n - i))),
            ],
          ],
        ),
      ),
    if (tiles.length > n)
      Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Text('+${tiles.length - n}',
            textAlign: TextAlign.end, style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w800)),
      ),
  ];
  const gap = SizedBox(height: 8);
  return _shareCardFrame(
    accent: accent,
    overPhoto: overPhoto,
    width: column ? 194 : 360,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (column) ...[
          Align(alignment: AlignmentDirectional.centerStart, child: brand),
          if (rings.isNotEmpty) ...[gap, Align(alignment: AlignmentDirectional.centerStart, child: ringRow)],
        ] else
          Row(
            children: [
              brand,
              const SizedBox(width: 8),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FittedBox(fit: BoxFit.scaleDown, child: ringRow),
                ),
              ),
            ],
          ),
        if (strip && chart != null) ...[
          gap,
          Row(
            children: [
              Expanded(child: SizedBox(height: height, child: chart)),
              for (final t in shown) ...[const SizedBox(width: 6), SizedBox(width: 62, child: _shareExTile(t, accent, height, 5))],
            ],
          ),
        ] else ...[
          if (chart != null) ...[gap, SizedBox(height: 74, child: chart)],
          if (n > 0) ...[gap, ...grid],
        ],
      ],
    ),
  );
}

/// Badge del contatore streak: stessi in alto nella home e nella card da condividere.
Widget _streakBadges(List<String> names, Set<String> doneNames) {
  return LayoutBuilder(
    builder: (_, box) {
      if (names.isEmpty) return const SizedBox.shrink();
      // con tanti giorni su schermo stretto: due file piccole, alte quanto una
      final lines = box.maxWidth / names.length < 26 ? 2 : 1;
      final slot = (box.maxWidth / (names.length / lines).ceil()).floorToDouble();
      final size = scala.min(lines == 1 ? 48.0 : 22.0, slot - scala.min(8.0, slot * 0.2));
      final radius = BorderRadius.circular(scala.min(8.0, size * 0.22));
      return Wrap(
        alignment: WrapAlignment.center,
        runSpacing: 3,
        children: [
          for (final name in names)
            SizedBox(
              width: slot,
              child: Center(
                heightFactor: 1,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    gradient: doneNames.contains(name)
                        ? const LinearGradient(
                            colors: [Color(0xFFFF6B00), Color(0xFFFFAB00)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          )
                        : null,
                    color: doneNames.contains(name) ? null : const Color(0xFF2C2C2E),
                    boxShadow: doneNames.contains(name)
                        ? [BoxShadow(color: Colors.orange.withAlpha(100), blurRadius: 6)]
                        : null,
                  ),
                  child: ClipRRect(
                    borderRadius: radius,
                    child: Opacity(
                      opacity: doneNames.contains(name) ? 1.0 : 0.2,
                      child: Image.asset('assets/icon_client.png', fit: BoxFit.cover),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

// --- STREAK SHARE SHEET (contatore della home in versione social) ---
class _StreakShareSheet extends StatefulWidget {
  final int streak;
  final Set<String> streakDoneNames;
  final List<String> allSessionNames;
  final Color accent;
  const _StreakShareSheet({
    required this.streak,
    required this.streakDoneNames,
    required this.allSessionNames,
    required this.accent,
  });
  @override
  State<_StreakShareSheet> createState() => _StreakShareSheetState();
}

class _StreakShareSheetState extends State<_StreakShareSheet> with _ShareStudio {
  @override
  bool get hasLayouts => false;

  Widget _buildStoryCard([bool overPhoto = false]) {
    final names = widget.allSessionNames;
    return _shareCardFrame(
      accent: widget.accent,
      overPhoto: overPhoto,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                'GymApp',
                style: TextStyle(color: widget.accent, fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: 1.2, height: 1.1),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      AppL.getItOnPlay,
                      style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF1C1C1E),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFFF6B00).withAlpha(140)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.local_fire_department_rounded, size: 30, color: Colors.orange),
                const SizedBox(width: 2),
                Column(
                  children: [
                    Text(
                      '${widget.streak}',
                      style: const TextStyle(color: Colors.orange, fontSize: 40, fontWeight: FontWeight.w900, height: 1.0),
                    ),
                    const Text(
                      'STREAK',
                      style: TextStyle(color: Colors.orange, fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 1.5, height: 1.1),
                    ),
                  ],
                ),
                if (names.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Flexible(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: names.length * 52.0),
                      child: _streakBadges(names, widget.streakDoneNames),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget shareCard(bool overPhoto) => _buildStoryCard(overPhoto);

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        _bottomNavInset(context) + MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40, height: 4,
            decoration: BoxDecoration(color: _isDarkCtx(context) ? Colors.white24 : Colors.black26, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(height: 16),
          Text(
            AppL.shareStreakFire,
            style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87, fontWeight: FontWeight.w700, fontSize: 16),
          ),
          const SizedBox(height: 14),
          shareStage(context),
          const SizedBox(height: 14),
          layoutPicker(context, widget.accent),
          const SizedBox(height: 16),
          shareActions(context, widget.accent, 'gymapp_streak', text: '${AppL.streakFireMsg.replaceAll('{n}', '${widget.streak}')}\n'
              'https://play.google.com/store/apps/details?id=com.gianmarco.gym_app'),
        ],
      ),
      ),
    );
  }
}

// --- PROGRESS SHARE SHEET ---
// Anteprima = immagine condivisa (RepaintBoundary), come le altre share.
class _ProgressShareSheet extends StatefulWidget {
  final int streak;
  final List<_SessionPoint> points;
  final List<_ExTrend> top;
  final Color accent;
  final bool usePounds;
  final Map<String, String?> gifs;
  const _ProgressShareSheet({
    required this.streak,
    required this.points,
    required this.top,
    required this.accent,
    this.usePounds = false,
    this.gifs = const {},
  });
  @override
  State<_ProgressShareSheet> createState() => _ProgressShareSheetState();
}

class _ProgressShareSheetState extends State<_ProgressShareSheet> with _ShareStudio {
  bool _includeStreak = true;
  bool _includeSessionCount = true;
  bool _includeTrend = true;
  bool _includeTop = true;

  @override
  Widget shareCard(bool overPhoto) => _buildCard(overPhoto);

  Widget _buildCard([bool overPhoto = false]) {
    final accent = widget.accent;
    final pts = widget.points;
    final values = pts.map((p) => p.score).toList();
    final trend = pts.length >= 2 && pts.first.score > 0
        ? (pts.last.score - pts.first.score) / pts.first.score * 100
        : 0.0;
    var lo = values.isEmpty ? 0.0 : values.reduce((a, b) => a < b ? a : b);
    var hi = values.isEmpty ? 1.0 : values.reduce((a, b) => a > b ? a : b);
    final span = (hi - lo).abs() < 1 ? 1.0 : hi - lo;
    lo = (lo - span * 0.15).clamp(0.0, double.infinity);
    hi += span * 0.15;
    return _shareExerciseCard(
      accent: accent,
      overPhoto: overPhoto,
      layout: _shareLayout,
      rings: [
        if (_includeSessionCount) _ShareRing(icon: Icons.fitness_center_rounded, value: '${pts.length}', color: accent),
        if (_includeStreak)
          _ShareRing(icon: Icons.local_fire_department_rounded, value: '${widget.streak}', color: Colors.orange),
        if (_includeTrend && pts.length >= 2) _shareTrendRing(trend, 0),
      ],
      // le date sotto il grafico dicono già il periodo
      chart: values.isEmpty
          ? null
          : CustomPaint(
              painter: PTChartPainter(
                values: values,
                dates: pts.map<DateTime?>((p) => p.date).toList(),
                lo: lo,
                hi: hi,
                sel: values.length - 1,
                accent: accent,
                dark: true,
              ),
            ),
      tiles: [
        if (_includeTop)
          for (final t in widget.top.take(3))
            (
              name: t.name,
              gif: widget.gifs[t.name],
              set: t.lastW > 0 ? '${_shareWeightLabel(t.lastW, widget.usePounds)} × ${t.lastR}' : '${t.lastR} reps',
              delta: '+${t.delta.toStringAsFixed(0)}%',
              record: false,
            ),
      ],
    );
  }

  Widget _toggleChip({required String label, required bool active, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? widget.accent.withAlpha(40) : (_isDarkCtx(context) ? Colors.white10 : Colors.black.withAlpha(10)),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: active ? widget.accent : (_isDarkCtx(context) ? Colors.white24 : Colors.black26)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: active ? widget.accent : (_isDarkCtx(context) ? Colors.white54 : Colors.black54),
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        _bottomNavInset(context) + MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: _isDarkCtx(context) ? Colors.white24 : Colors.black26,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              AppL.shareProgress,
              style: TextStyle(
                color: _isDarkCtx(context) ? Colors.white : Colors.black87,
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 14),
            shareStage(context),
            const SizedBox(height: 14),
            layoutPicker(context, widget.accent),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                _toggleChip(
                  label: AppL.sessions,
                  active: _includeSessionCount,
                  onTap: () => setState(() => _includeSessionCount = !_includeSessionCount),
                ),
                _toggleChip(
                  label: 'Streak',
                  active: _includeStreak,
                  onTap: () => setState(() => _includeStreak = !_includeStreak),
                ),
                _toggleChip(
                  label: 'Trend',
                  active: _includeTrend,
                  onTap: () => setState(() => _includeTrend = !_includeTrend),
                ),
                if (widget.top.isNotEmpty)
                  _toggleChip(
                    label: AppL.exercises,
                    active: _includeTop,
                    onTap: () => setState(() => _includeTop = !_includeTop),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            shareActions(context, widget.accent, 'gymapp_progress', text: AppL.myGymProgress),
          ],
        ),
      ),
    );
  }
}

/// Card di un solo esercizio: GIF grande, record e grafico di tutto lo storico.
class _ExerciseShareSheet extends StatefulWidget {
  final String name, record;
  final String? gif;
  final List<double> values;
  final List<DateTime?> dates;
  final double? delta;
  final Color accent;
  const _ExerciseShareSheet({
    required this.name,
    required this.gif,
    required this.values,
    required this.dates,
    required this.record,
    required this.delta,
    required this.accent,
  });
  @override
  State<_ExerciseShareSheet> createState() => _ExerciseShareSheetState();
}

class _ExerciseShareSheetState extends State<_ExerciseShareSheet> with _ShareStudio {
  @override
  bool get hasLayouts => false;

  @override
  Widget shareCard(bool overPhoto) {
    final accent = widget.accent, v = widget.values, delta = widget.delta;
    final lo = v.reduce(scala.min), hi = v.reduce(scala.max), pad = scala.max(1.0, hi - lo) * 0.15;
    final g = exerciseGifPath(widget.name, widget.gif);
    return _shareCardFrame(
      accent: accent,
      overPhoto: overPhoto,
      width: 300,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            _shareBrand(accent),
            const Spacer(),
            _ShareRing(icon: Icons.fitness_center_rounded, value: '${v.length}', color: accent),
            if (delta != null) ...[const SizedBox(width: 6), _shareTrendRing(delta, 0)],
          ]),
          if (g != null) ...[
            const SizedBox(height: 8),
            Container(
              height: 180,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
              child: _shareGif(g, 360, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
            ),
          ],
          const SizedBox(height: 10),
          Text(
            localizedExerciseName(widget.name),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800, height: 1.15),
          ),
          const SizedBox(height: 4),
          Row(children: [
            const Icon(Icons.emoji_events_rounded, size: 20, color: Colors.amber),
            const SizedBox(width: 6),
            Expanded(
              child: FittedBox(
                alignment: AlignmentDirectional.centerStart,
                fit: BoxFit.scaleDown,
                child: Text(widget.record, style: const TextStyle(color: Colors.amber, fontSize: 22, fontWeight: FontWeight.w900)),
              ),
            ),
          ]),
          if (v.length > 1) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 84,
              child: CustomPaint(
                painter: PTChartPainter(
                  values: v,
                  dates: widget.dates,
                  lo: scala.max(0, lo - pad),
                  hi: hi + pad,
                  sel: v.length - 1,
                  accent: accent,
                  dark: true,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = _isDarkCtx(context);
    return Container(
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF1C1C1E) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: EdgeInsets.fromLTRB(16, 16, 16, _bottomNavInset(context) + 24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: dark ? Colors.white24 : Colors.black26, borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(height: 20),
            shareStage(context),
            const SizedBox(height: 14),
            layoutPicker(context, widget.accent),
            const SizedBox(height: 16),
            shareActions(context, widget.accent, 'gymapp_exercise'),
          ],
        ),
      ),
    );
  }
}

@visibleForTesting
Widget testCoachDavanti(Widget ad) => _CoachDavanti(
      child: Column(children: [
        const _CoachFrase('ciao', 'Prova'),
        Expanded(child: _belowFold(ad: ad, children: const [])),
      ]),
    );

@visibleForTesting
Widget testProgressPage({required List<dynamic> history, List<WorkoutDay> routine = const []}) => _OverallProgressPage(
      history: history,
      routine: routine,
      streak: 8,
      accent: const Color(0xFF00F2FF),
      buildAd: () => const SizedBox.shrink(),
      embedded: true,
    );

@visibleForTesting
Widget testSuggestionOverlay({required bool isWeight}) =>
    _SuggestionOverlay(isWeight: isWeight, targetReps: 10, onDismiss: () {});

@visibleForTesting
Widget testRecordOverlay() => _RecordOverlay(lang: 'it', onDone: () {});

@visibleForTesting
Widget testWorkoutShareSheet({
  required List<Map<String, dynamic>> exercises,
  Map<String, List<Map<String, dynamic>>> previousResults = const {},
  int? durationMinutes,
  List<({String exercise, double w, int r})> records = const [],
  bool usePounds = false,
  required int streak,
  required Color accent,
  Set<String> streakDoneNames = const {},
  double? progressPercent,
  List<String> allSessionNames = const [],
}) =>
    _WorkoutShareSheet(
      exercises: exercises,
      previousResults: previousResults,
      durationMinutes: durationMinutes,
      records: records,
      usePounds: usePounds,
      streak: streak,
      accent: accent,
      streakDoneNames: streakDoneNames,
      progressPercent: progressPercent,
      allSessionNames: allSessionNames,
    );

@visibleForTesting
Widget testCoach(String clip, {double height = 120}) => _Coach(clip, height: height);

@visibleForTesting
Widget testWorkoutRecap({
  required WorkoutDay day,
  required List<dynamic> history,
  required List<Map<String, dynamic>> done,
  required List<String> allSessionNames,
  required Set<String> streakDoneNames,
  int streak = 0,
  int minutes = 50,
}) =>
    WorkoutEngine(
      day: day,
      history: history,
      onDone: (_) {},
      allSessionNames: allSessionNames,
      demoMode: true,
      recapSeed: (done: done, doneNames: streakDoneNames, streak: streak, minutes: minutes),
    );

@visibleForTesting
Widget testStreakShareSheet({
  required int streak,
  required Set<String> streakDoneNames,
  required List<String> allSessionNames,
  required Color accent,
}) =>
    _StreakShareSheet(
      streak: streak,
      streakDoneNames: streakDoneNames,
      allSessionNames: allSessionNames,
      accent: accent,
    );

@visibleForTesting
Widget testProgressShareSheet({
  required int streak,
  required List<({String id, DateTime date, double score, String dayName})>
      points,
  required List<
      ({
        String name,
        List<double> values,
        double delta,
        bool bodyweight,
        double lastW,
        int lastR,
      })>
      top,
  required Color accent,
}) =>
    _ProgressShareSheet(
      streak: streak,
      points: [
        for (final p in points)
          _SessionPoint(
            sessionId: p.id,
            date: p.date,
            score: p.score,
            dayName: p.dayName,
          ),
      ],
      top: [
        for (final t in top)
          _ExTrend(
            t.name,
            t.values,
            t.delta,
            t.bodyweight,
            t.lastW,
            t.lastR,
          ),
      ],
      accent: accent,
    );

@visibleForTesting
Widget testDrumPickers({
  required double initialKg,
  required int initialReps,
  bool useQuarterStep = false,
  bool useEvenStep = false,
  bool useSingleStep = false,
  bool displayInPounds = false,
  bool allowKeyboardInput = true,
  required Color accent,
  required ValueChanged<double> onKgChanged,
  required ValueChanged<int> onRepsChanged,
  void Function(bool, bool, bool)? onWeightModeChanged,
}) => _DrumPickers(
  initialKg: initialKg,
  initialReps: initialReps,
  suggerisciAumento: false,
  useQuarterStep: useQuarterStep,
  useEvenStep: useEvenStep,
  useSingleStep: useSingleStep,
  displayInPounds: displayInPounds,
  allowKeyboardInput: allowKeyboardInput,
  accent: accent,
  onKgChanged: onKgChanged,
  onRepsChanged: onRepsChanged,
  onWeightModeChanged: onWeightModeChanged,
  onRepsInteraction: () {},
);

// --- DRUM PICKERS ---
class _DrumPickers extends StatefulWidget {
  final double initialKg;
  final int initialReps;
  final bool suggerisciAumento;
  /// reps da proporre se l'utente alza il peso (doppia progressione: si riparte dal target)
  final int? repsOnWeightUp;
  final bool useQuarterStep;
  final bool useEvenStep;
  final bool useSingleStep;
  final bool displayInPounds;
  final bool allowKeyboardInput;
  final Color accent;
  final ValueChanged<double> onKgChanged;
  final ValueChanged<int> onRepsChanged;
  final void Function(
    bool useQuarterStep,
    bool useEvenStep,
    bool useSingleStep,
  )?
  onWeightModeChanged;
  /// rimbalza la ruota reps finché non supera [initialReps] (modalità Suggerita)
  final bool suggerisciReps;
  final VoidCallback onRepsInteraction; // a ogni cambio delle reps (fine serie); il peso no
  final VoidCallback? onKgInteraction; // prova guidata: il peso è stato impostato
  final int tapHint; // prova guidata: 1 fa pulsare la ruota kg, 2 la ruota reps
  final String? tapText; // prova guidata: testo vicino alla ruota

  const _DrumPickers({
    super.key,
    required this.initialKg,
    required this.initialReps,
    required this.suggerisciAumento,
    this.suggerisciReps = false,
    this.repsOnWeightUp,
    this.useQuarterStep = false,
    this.useEvenStep = false,
    this.useSingleStep = false,
    this.displayInPounds = false,
    this.allowKeyboardInput = true,
    required this.accent,
    required this.onKgChanged,
    required this.onRepsChanged,
    this.onWeightModeChanged,
    required this.onRepsInteraction,
    this.onKgInteraction,
    this.tapHint = 0,
    this.tapText,
  });

  @override
  State<_DrumPickers> createState() => _DrumPickersState();
}

class _DrumPickersState extends State<_DrumPickers>
    with SingleTickerProviderStateMixin {
  static final List<double> _kgValues = [
    ...List.generate(41, (i) => i * 2.5),
    ...List.generate(80, (i) => 105.0 + i * 5.0),
  ];
  static final List<double> _kgQuarterValues = [
    ...List.generate(81, (i) => i * 1.25),
    ...List.generate(80, (i) => 102.5 + i * 2.5),
  ];
  static final List<double> _kgEvenValues = List.generate(151, (i) => i * 2.0);
  static final List<double> _kgSingleValues = List.generate(
    301,
    (i) => i * 1.0,
  );
  static final List<double> _lbValues = [
    ...List.generate(61, (i) => i * 5.0),
    ...List.generate(70, (i) => 310.0 + i * 10.0),
  ];
  static final List<double> _lbQuarterValues = [
    ...List.generate(121, (i) => i * 2.5),
    ...List.generate(140, (i) => 302.5 + i * 5.0),
  ];
  static final List<double> _lbSingleValues = List.generate(
    661,
    (i) => i * 1.0,
  );
  static final List<double> _kgMergedValues = (() {
    final values = <double>{
      ..._kgValues,
      ..._kgQuarterValues,
      ..._kgEvenValues,
      ..._kgSingleValues,
    }.toList()..sort();
    return values;
  })();
  static final List<double> _lbMergedValues = (() {
    final values = <double>{
      ..._lbValues,
      ..._lbQuarterValues,
      ..._lbSingleValues,
    }.toList()..sort();
    return values;
  })();
  static final List<int> _repsValues = List.generate(50, (i) => i + 1);

  List<double> get _weightValues => widget.displayInPounds
      ? (!widget.allowKeyboardInput
            ? _lbMergedValues
            : _manualUseSingleStep
            ? _lbSingleValues
            : _manualUseQuarterStep
            ? _lbQuarterValues
            : _lbValues)
      : (!widget.allowKeyboardInput
            ? _kgMergedValues
            : _manualUseQuarterStep
            ? _kgQuarterValues
            : _manualUseEvenStep
            ? _kgEvenValues
            : _manualUseSingleStep
            ? _kgSingleValues
            : _kgValues);

  static int _nearestIndex(List<double> values, double target) {
    int best = 0;
    double bestDiff = double.infinity;
    for (int i = 0; i < values.length; i++) {
      final diff = (values[i] - target).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        best = i;
      }
    }
    return best;
  }

  late FixedExtentScrollController _kgCtrl;
  late FixedExtentScrollController _repsCtrl;
  late int _selKg;
  late int _selReps;
  double? _customKgValue;
  bool _manualUseQuarterStep = false;
  bool _manualUseEvenStep = false;
  bool _manualUseSingleStep = false;
  bool _interacted = false;
  bool _repsTouched = false;
  // true mentre la ruota si sposta da codice (input tastiera / cambio step):
  // onSelectedItemChanged non deve azzerare il valore digitato né i callback.
  bool _programmaticJump = false;

  void _jumpKgSilently(int idx) {
    _programmaticJump = true;
    try {
      if (_kgCtrl.hasClients) _kgCtrl.jumpToItem(idx);
    } finally {
      _programmaticJump = false;
    }
  }

  // Animazione freccia suggerimento aumento peso
  late AnimationController _arrowCtrl;
  late Animation<double> _arrowAnim;

  @override
  void initState() {
    super.initState();
    _manualUseQuarterStep = widget.useQuarterStep;
    _manualUseEvenStep = widget.useEvenStep;
    _manualUseSingleStep = widget.useSingleStep;
    _selKg = _displayIndexFromKg(widget.initialKg);
    if ((widget.initialKg - _displayValueToKg(_weightValues[_selKg])).abs() > 0.01) {
      _customKgValue = widget.initialKg;
    }
    _selReps = (widget.initialReps - 1).clamp(0, 49);
    _kgCtrl = FixedExtentScrollController(initialItem: _selKg);
    _repsCtrl = FixedExtentScrollController(initialItem: _selReps);

    _arrowCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    )..repeat(reverse: true);
    _arrowAnim = Tween<double>(
      begin: 0,
      end: -10,
    ).animate(CurvedAnimation(parent: _arrowCtrl, curve: Curves.easeInOut));

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _interacted) return;
      widget.onKgChanged(_selectedKgValue());
      widget.onRepsChanged(_repsValues[_selReps]);
    });
  }

  @override
  void didUpdateWidget(_DrumPickers oldWidget) {
    super.didUpdateWidget(oldWidget);
    // When the parent updates the wheel mode (e.g. after onWeightModeChanged),
    // re-sync _manual flags and jump the controller to the correct position.
    if (oldWidget.useQuarterStep != widget.useQuarterStep ||
        oldWidget.useEvenStep != widget.useEvenStep ||
        oldWidget.useSingleStep != widget.useSingleStep) {
      _manualUseQuarterStep = widget.useQuarterStep;
      _manualUseEvenStep = widget.useEvenStep;
      _manualUseSingleStep = widget.useSingleStep;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final kg = _customKgValue ?? _displayValueToKg(_weightValues[_selKg.clamp(0, _weightValues.length - 1)]);
        final newIdx = _nearestIndex(_weightValues, widget.displayInPounds ? kgToLb(kg) : kg);
        setState(() => _selKg = newIdx);
        _jumpKgSilently(newIdx);
      });
    }
  }

  @override
  void dispose() {
    _arrowCtrl.dispose();
    _kgCtrl.dispose();
    _repsCtrl.dispose();
    super.dispose();
  }

  // Peso alzato sopra la proposta -> reps al target; riportato giù -> reps proposte.
  // Solo finché l'utente non ha toccato le reps a mano.
  void _syncRepsToKg(double kg) {
    final up = widget.repsOnWeightUp;
    if (up == null || _repsTouched) return;
    final idx = ((kg > widget.initialKg + 0.01 ? up : widget.initialReps) - 1).clamp(0, 49);
    if (idx == _selReps) return;
    setState(() => _selReps = idx);
    _programmaticJump = true;
    try {
      if (_repsCtrl.hasClients) _repsCtrl.jumpToItem(idx);
    } finally {
      _programmaticJump = false;
    }
    widget.onRepsChanged(_repsValues[idx]);
  }

  void _triggerInteraction({required bool isKg}) {
    _interacted = true;
    isKg ? widget.onKgInteraction?.call() : widget.onRepsInteraction();
  }

  double _displayValueToKg(double value) =>
      widget.displayInPounds ? lbToKg(value) : value;

  int _displayIndexFromKg(double kg) {
    final target = widget.displayInPounds ? kgToLb(kg) : kg;
    return _nearestIndex(_weightValues, target);
  }

  double _selectedKgValue() =>
      _customKgValue ?? _displayValueToKg(_weightValues[_selKg]);

  double _selectedDisplayedWeight() =>
      widget.displayInPounds ? kgToLb(_selectedKgValue()) : _selectedKgValue();

  String _formatDisplayedWeight(double value) {
    final fixed = value.toStringAsFixed(value % 1 == 0 ? 0 : 2);
    return fixed.contains('.')
        ? fixed.replaceFirst(RegExp(r'\.?0+$'), '')
        : fixed;
  }

  void _editValue({required bool isKg}) {
    if (!isKg && !widget.allowKeyboardInput) return;
    final initialText = isKg
        ? _formatDisplayedWeight(_selectedDisplayedWeight())
        : _repsValues[_selReps].toString();
    // Testo già selezionato: si digita il nuovo valore senza cancellare.
    final textCtrl = TextEditingController(text: initialText)
      ..selection = TextSelection(baseOffset: 0, extentOffset: initialText.length);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _isDarkCtx(context) ? const Color(0xFF1A1A1E) : Colors.white,
        title: Text(
          isKg ? AppL.insertKg : AppL.insertReps,
          style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
        ),
        content: _FineWeight.wrap(isKg ? textCtrl : null, child: TextField(
          controller: textCtrl,
          autofocus: !isKg, // il peso parte dalle ruote: la tastiera si apre toccando il numero
          readOnly: !widget.allowKeyboardInput,
          canRequestFocus: widget.allowKeyboardInput,
          keyboardType: TextInputType.numberWithOptions(decimal: isKg),
          textInputAction: TextInputAction.done,
          style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87, fontSize: 28),
          textAlign: TextAlign.center,
          decoration: InputDecoration(
            enabledBorder: OutlineInputBorder(
              borderSide: BorderSide(color: _isDarkCtx(context) ? Colors.white24 : Colors.black26),
            ),
            focusedBorder: OutlineInputBorder(
              borderSide: BorderSide(color: widget.accent),
            ),
          ),
          onSubmitted: (_) {
            Navigator.pop(ctx);
            _applyTextInput(textCtrl.text, isKg: isKg);
          },
        )),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              AppL.cancel,
              style: TextStyle(color: _isDarkCtx(context) ? Colors.white60 : Colors.black54),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _applyTextInput(textCtrl.text, isKg: isKg);
            },
            child: Text(
              'OK',
              style: TextStyle(
                color: widget.accent,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _applyTextInput(String raw, {required bool isKg}) {
    if (isKg) {
      final v = double.tryParse(raw.replaceAll(',', '.'));
      if (v == null) return;
      final kg = widget.displayInPounds ? lbToKg(v) : v;
      final normalizedKg = kg.clamp(0.0, lbToKg(_lbValues.last));
      final useQuarterStep = widget.displayInPounds
          ? (((v.abs() * 100).round()) % 500 == 250)
          : usesQuarterStepIncrement(normalizedKg);
      final useEvenStep =
          !widget.displayInPounds &&
          !useQuarterStep &&
          usesEvenStepIncrement(normalizedKg);
      final useSingleStep = widget.displayInPounds
          ? (!useQuarterStep && ((v.abs() * 100).round()) % 250 != 0)
          : (!useQuarterStep &&
                !useEvenStep &&
                usesSingleStepIncrement(normalizedKg));
      setState(() {
        _manualUseQuarterStep = useQuarterStep;
        _manualUseEvenStep = useEvenStep;
        _manualUseSingleStep = useSingleStep;
        // dopo i flag: _weightValues è già la lista che la ruota mostrerà
        _selKg = _nearestIndex(_weightValues, widget.displayInPounds ? v : normalizedKg);
        _customKgValue = normalizedKg;
      });
      // ponytail: salto secco dopo il rebuild (la lista step può essere cambiata);
      // animateToItem passava per i valori intermedi e azzerava _customKgValue.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _jumpKgSilently(_selKg);
      });
      _triggerInteraction(isKg: true);
      widget.onKgChanged(_customKgValue!);
      _syncRepsToKg(_customKgValue!);
      widget.onWeightModeChanged?.call(
        useQuarterStep,
        useEvenStep,
        useSingleStep,
      );
    } else {
      final v = int.tryParse(raw);
      if (v == null) return;
      final idx = (v - 1).clamp(0, 49);
      _repsTouched = true;
      setState(() => _selReps = idx);
      _programmaticJump = true;
      try {
        _repsCtrl.jumpToItem(idx);
      } finally {
        _programmaticJump = false;
      }
      _triggerInteraction(isKg: false);
      widget.onRepsChanged(_repsValues[idx]);
    }
  }

  Widget _buildDrum({
    required FixedExtentScrollController ctrl,
    required List items,
    required int selectedIdx,
    required String label,
    required Function(int) onChanged,
    required String Function(dynamic) formatter,
    required bool highlightAbove,
    required double referenceKg,
    required bool isKg,
  }) {
    final accent = widget.accent;
    // Rimbalzo finché il valore NON supera quello di partenza (invita a salire): peso o reps
    final currentSelectedValue = isKg
        ? _selectedDisplayedWeight()
        : _repsValues[_selReps].toDouble();
    final referenceDisplayed = isKg && widget.displayInPounds
        ? kgToLb(referenceKg)
        : referenceKg;
    final bool showNudge =
        highlightAbove && currentSelectedValue <= referenceDisplayed;

    // Dimensioni e opacità basate sulla distanza dal centro
    double _itemSize(int dist) {
      switch (dist) {
        case 0:
          return 96;
        case 1:
          return 64;
        case 2:
          return 44;
        default:
          return 30;
      }
    }

    int _itemAlpha(int dist) {
      switch (dist) {
        case 0:
          return 255;
        case 1:
          return 160;
        case 2:
          return 100;
        default:
          return 55;
      }
    }

    FontWeight _itemWeight(int dist) {
      switch (dist) {
        case 0:
          return FontWeight.w700;
        case 1:
          return FontWeight.w500;
        default:
          return FontWeight.w300;
      }
    }

    return ClipRect(
      child: LayoutBuilder(builder: (_, box) {
      // ponytail: ruota alta 3 valori (prima, scelta, dopo) con l'etichetta subito sopra; spazio extra ai lati
      final wheelH = (box.maxHeight - 30).clamp(0.0, 336.0);
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            style: TextStyle(
              color: _isDarkCtx(context) ? Colors.white54 : Colors.black54,
              fontSize: 22,
              letterSpacing: 4,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          // Flexible: se l'etichetta è più alta dei 30 px stimati (testo grande) la ruota si accorcia invece di sforare
          Flexible(child: SizedBox(
            height: wheelH,
            child: AnimatedBuilder(
              animation: _arrowAnim,
              builder: (_, child) => Transform.translate(
                offset: Offset(0, showNudge ? _arrowAnim.value : 0),
                child: child,
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // Linee di selezione
                  IgnorePointer(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          height: 1.5,
                          margin: const EdgeInsets.symmetric(horizontal: 8),
                          color: accent.withAlpha(130),
                        ),
                        const SizedBox(height: 96),
                        Container(
                          height: 1.5,
                          margin: const EdgeInsets.symmetric(horizontal: 8),
                          color: accent.withAlpha(130),
                        ),
                      ],
                    ),
                  ),
                  // Scroller
                  _buildWheelScroller(
                    ctrl: ctrl,
                    items: items,
                    selectedIdx: selectedIdx,
                    formatter: formatter,
                    highlightAbove: highlightAbove,
                    referenceDisplayed: referenceDisplayed,
                    isKg: isKg,
                    accent: accent,
                    onChanged: onChanged,
                    itemAlpha: _itemAlpha,
                    itemSize: _itemSize,
                    itemWeight: _itemWeight,
                  ),
                ],
              ),
            ),
          )),
        ],
      );
      }),
    );
  }

  void _handleDrumSelection({
    required bool isKg,
    required int index,
    required List items,
    required Function(int) onChanged,
  }) {
    if (_programmaticJump) return;
    setState(() {
      if (isKg) {
        _selKg = index;
        _customKgValue = null;
      } else {
        _selReps = index;
      }
    });
    if (isKg) {
      final kg = _displayValueToKg(items[index] as double);
      widget.onKgChanged(kg);
      _syncRepsToKg(kg);
    } else {
      _repsTouched = true;
      onChanged(index);
    }
    _triggerInteraction(isKg: isKg);
  }

  Widget _buildWheelScroller({
    required FixedExtentScrollController ctrl,
    required List items,
    required int selectedIdx,
    required String Function(dynamic) formatter,
    required bool highlightAbove,
    required double referenceDisplayed,
    required bool isKg,
    required Color accent,
    required Function(int) onChanged,
    required int Function(int) itemAlpha,
    required double Function(int) itemSize,
    required FontWeight Function(int) itemWeight,
  }) {
    Widget buildItem(int i) {
      final dist = (i - selectedIdx).abs();
      final isSel = dist == 0;
      final double displayedWeight = isKg
          ? (isSel ? _selectedDisplayedWeight() : (items[i] as double))
          : 0;
      final displayText = isKg
          ? _formatDisplayedWeight(displayedWeight)
          : formatter(items[i]);
      final isAmber =
          isKg &&
          highlightAbove &&
          isSel &&
          displayedWeight > referenceDisplayed;
      final color = isSel
          ? (isKg ? (isAmber ? Colors.amber : accent) : accent)
          : (_isDarkCtx(context) ? Colors.white : Colors.black87).withAlpha(itemAlpha(dist));
      final fontSize = isKg && displayText.length >= 4
          ? (itemSize(dist) - (dist == 0 ? 16 : 8)).clamp(18.0, 96.0)
          : itemSize(dist);
      final textWidget = Text(
        displayText,
        style: TextStyle(
          fontSize: fontSize,
          height: 1.0,
          color: color,
          fontWeight: itemWeight(dist),
          letterSpacing: isSel ? 1 : 0,
          shadows: isSel
              ? const [Shadow(color: Colors.black87, blurRadius: 10)]
              : null,
        ),
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.visible,
      );
      // FittedBox: "102.5" a 80 px è più largo di mezzo telefono e il
      // ClipRect tagliava i decimali; così il numero si rimpicciolisce.
      final centeredText = SizedBox(
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Center(
            child: FittedBox(fit: BoxFit.scaleDown, child: textWidget),
          ),
        ),
      );
      return isSel
          ? GestureDetector(
              onTap: isKg || widget.allowKeyboardInput
                  ? () => _editValue(isKg: isKg)
                  : null,
              child: centeredText,
            )
          : centeredText;
    }

    if (Theme.of(context).platform == TargetPlatform.android) {
      return ListWheelScrollView.useDelegate(
        controller: ctrl,
        itemExtent: 112,
        diameterRatio: 1.2,
        perspective: 0.003,
        physics: const FixedExtentScrollPhysics(),
        overAndUnderCenterOpacity: 0.25,
        onSelectedItemChanged: (i) => _handleDrumSelection(
          isKg: isKg,
          index: i,
          items: items,
          onChanged: onChanged,
        ),
        childDelegate: ListWheelChildBuilderDelegate(
          childCount: items.length,
          builder: (ctx, i) {
            if (i == null || i < 0 || i >= items.length) return null;
            return buildItem(i);
          },
        ),
      );
    }

    return CupertinoPicker.builder(
      scrollController: ctrl,
      itemExtent: 112,
      diameterRatio: 1.2,
      squeeze: 0.85,
      selectionOverlay: const SizedBox.shrink(),
      backgroundColor: Colors.transparent,
      onSelectedItemChanged: (i) => _handleDrumSelection(
        isKg: isKg,
        index: i,
        items: items,
        onChanged: onChanged,
      ),
      childCount: items.length,
      itemBuilder: (ctx, i) => buildItem(i),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: _TapHere(
              on: widget.tapHint == 1,
              swipe: true,
              hint: widget.tapText,
              child: ClipRect(
              child: _buildDrum(
                ctrl: _kgCtrl,
                items: _weightValues,
                selectedIdx: _selKg,
                label: widget.displayInPounds ? 'LB' : 'KG',
                onChanged: (_) {},
                formatter: (v) {
                  final d = v as double;
                  return formatWeightValue(
                    d,
                    usePounds: widget.displayInPounds,
                  );
                },
                highlightAbove: widget.suggerisciAumento,
                referenceKg: widget.initialKg,
                isKg: true,
              ),
            ),
            ),
          ),
          Container(
            width: 1,
            color: _isDarkCtx(context) ? Colors.white10 : Colors.black12,
            margin: const EdgeInsets.symmetric(vertical: 40),
          ),
          Expanded(
            child: _TapHere(
              on: widget.tapHint == 2,
              swipe: true,
              hint: widget.tapText,
              child: ClipRect(
              child: _buildDrum(
                ctrl: _repsCtrl,
                items: _repsValues,
                selectedIdx: _selReps,
                label: 'REPS',
                onChanged: (i) => widget.onRepsChanged(_repsValues[i]),
                formatter: (v) => v.toString(),
                highlightAbove: widget.suggerisciReps,
                referenceKg: widget.initialReps.toDouble(),
                isKg: false,
              ),
            ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Peso fine nel popup: ruota dei chili interi e ruota dei decimali, che scrivono in [ctrl].
class _FineWeight extends StatefulWidget {
  final TextEditingController ctrl;
  const _FineWeight(this.ctrl);

  /// Le ruote sotto il campo; con la tastiera aperta spariscono e poi ripartono dal valore scritto.
  static Widget wrap(TextEditingController? ctrl, {required Widget child}) => ctrl == null
      ? child
      : Builder(
          builder: (c) => SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              child,
              if (MediaQuery.viewInsetsOf(c).bottom == 0) _FineWeight(ctrl),
            ]),
          ),
        );

  @override
  State<_FineWeight> createState() => _FineWeightState();
}

class _FineWeightState extends State<_FineWeight> {
  // decimi per le macchine, quarti per i dischi piccoli
  static const _cents = [0, 10, 20, 25, 30, 40, 50, 60, 70, 75, 80, 90];
  late int _int, _dec;
  late final FixedExtentScrollController _intCtrl, _decCtrl;

  @override
  void initState() {
    super.initState();
    final v = (double.tryParse(widget.ctrl.text.replaceAll(',', '.')) ?? 0).clamp(0.0, 1000.0);
    final cents = (v * 100).round();
    _int = cents ~/ 100;
    _dec = 0;
    for (var i = 1; i < _cents.length; i++) {
      if ((_cents[i] - cents % 100).abs() < (_cents[_dec] - cents % 100).abs()) _dec = i;
    }
    _intCtrl = FixedExtentScrollController(initialItem: _int);
    _decCtrl = FixedExtentScrollController(initialItem: _dec);
  }

  @override
  void dispose() {
    _intCtrl.dispose();
    _decCtrl.dispose();
    super.dispose();
  }

  void _write() {
    final c = _cents[_dec];
    widget.ctrl.text = c == 0 ? '$_int' : '$_int.${c % 10 == 0 ? c ~/ 10 : c}';
  }

  Widget _wheel(Key key, FixedExtentScrollController ctrl, int count, String Function(int) text, void Function(int) set) =>
      Expanded(
        child: CupertinoPicker.builder(
          key: key,
          scrollController: ctrl,
          itemExtent: 44,
          childCount: count,
          onSelectedItemChanged: (i) {
            set(i);
            _write();
          },
          itemBuilder: (c, i) => Center(
            child: Text(
              text(i),
              style: TextStyle(
                color: _isDarkCtx(c) ? Colors.white : Colors.black87,
                fontSize: 26,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 170,
    width: 240,
    child: Row(children: [
      _wheel(const ValueKey('fine_int'), _intCtrl, 1001, (i) => '$i', (i) => _int = i),
      _wheel(const ValueKey('fine_dec'), _decCtrl, _cents.length,
          (i) => '.${_cents[i] % 10 == 0 ? _cents[i] ~/ 10 : _cents[i]}', (i) => _dec = i),
    ]),
  );
}

// Prova guidata: anello pulsante attorno a ciò che va toccato, gesto (ruote) o freccia (tasti) e testo lì vicino.
// Il primo figlio dello Stack resta sempre lo stesso, così il figlio (le ruote) non perde lo stato.
class _TapHere extends StatefulWidget {
  final bool on;
  final double radius;
  final Widget child;
  final String? hint; // testo sopra il bersaglio
  final bool swipe; // ruota: mano che scorre su e giù; altrimenti freccia verso il tasto
  final String coach; // clip del coach sopra il testo
  final bool dito; // dito che tocca sopra il bersaglio, al posto della freccia
  const _TapHere({this.dito = false, required this.on, required this.child, this.radius = 16, this.hint, this.swipe = false, this.coach = 'spiega'});

  @override
  State<_TapHere> createState() => _TapHereState();
}

class _TapHereState extends State<_TapHere> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  void _sync() {
    if (!widget.on) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_TapHere old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final dark = _isDarkCtx(context);
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) {
        final v = Curves.easeInOut.transform(_c.value);
        return Stack(fit: StackFit.passthrough, clipBehavior: Clip.none, children: [
          DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: widget.on
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(widget.radius),
                    border: Border.all(color: accent.withAlpha((80 + 175 * _c.value).round()), width: 3),
                  )
                : const BoxDecoration(),
            child: child,
          ),
          if (widget.on && widget.swipe)
            Positioned.fill(
              child: IgnorePointer(
                child: Align(
                  alignment: const Alignment(0, 0.6),
                  child: Transform.translate(
                    offset: Offset(0, 14 - 28 * v),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(color: accent.withAlpha(210), shape: BoxShape.circle),
                      child: const Icon(Icons.swipe_vertical_rounded, color: Colors.white, size: 30),
                    ),
                  ),
                ),
              ),
            ),
          if (widget.on && widget.dito)
            PositionedDirectional(
              end: -6,
              bottom: -16,
              child: IgnorePointer(
                child: Transform.scale(
                  scale: 1.1 - 0.2 * v,
                  alignment: Alignment.topCenter,
                  child: const Icon(
                    Icons.touch_app_rounded,
                    size: 38,
                    color: Colors.white,
                    shadows: [Shadow(color: Colors.black, blurRadius: 3), Shadow(color: Colors.black, blurRadius: 8)],
                  ),
                ),
              ),
            )
          else if (widget.on && (widget.hint != null || !widget.swipe))
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: IgnorePointer(
                child: FractionalTranslation(
                  translation: const Offset(0, -1),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (widget.hint != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 4),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: dark ? const Color(0xF2202024) : Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: accent, width: 1.5),
                        ),
                        // il coach sta nel riquadro: sopra la GIF dell'esercizio si confonderebbe
                        child: LayoutBuilder(builder: (_, box) {
                          final largo = box.maxWidth > 230;
                          return largo
                              ? _CoachDice(widget.coach, widget.hint!, height: 130, size: 15)
                              : _CoachDice.sotto(widget.coach, widget.hint!, height: 100, size: 14);
                        }),
                      ),
                    if (!widget.swipe)
                      Transform.translate(
                        offset: Offset(0, 8 * v),
                        child: Icon(Icons.south_rounded, color: accent, size: 34),
                      ),
                  ]),
                ),
              ),
            ),
        ]);
      },
      child: widget.child,
    );
  }
}

// Prova guidata sul motore vero: un esercizio, due serie, nessun dato salvato.
Future<void> runWorkoutDemo(BuildContext context) => Navigator.push(
  context,
  PageRouteBuilder(
    pageBuilder: (c, a, _) => WorkoutEngine(
      demoMode: true,
      day: WorkoutDay(
        dayName: 'Demo',
        bodyParts: ['petto'],
        exercises: [
          ExerciseConfig(name: 'Panca Piana', targetSets: 2, repsList: [10, 10], recoveryTime: 10),
        ],
      ),
      history: const [],
      carryoverWeights: const {},
      allSessionNames: const [],
      onDone: (_) {},
    ),
    transitionsBuilder: (c, a, _, child) => SlideTransition(
      position: Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero)
          .animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
      child: child,
    ),
  ),
);

// Andamento della scheda: volume (peso × ripetizioni) di ogni sessione, a corpo libero le ripetizioni totali.
// Stesso stile di PTGraphWidget; il tocco su un punto mostra la serie migliore di ogni esercizio.
class _WorkoutProgressChart extends StatefulWidget {
  final WorkoutDay day;
  final List<dynamic> history;
  final Color accent;
  final bool usePounds;
  const _WorkoutProgressChart({
    required this.day,
    required this.history,
    required this.accent,
    this.usePounds = false,
  });

  @override
  State<_WorkoutProgressChart> createState() => _WorkoutProgressChartState();
}

class _WorkoutProgressChartState extends State<_WorkoutProgressChart> {
  int? _sel;

  static String _fmt(double v) {
    final s = v.toStringAsFixed(v >= 100 ? 0 : 1);
    return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
  }

  @override
  Widget build(BuildContext context) {
    final dark = _isDarkCtx(context);
    final accent = widget.accent;
    final fg = dark ? Colors.white : Colors.black87;
    final muted = dark ? Colors.white60 : Colors.black54;
    double conv(double kg) => widget.usePounds ? kgToLb(kg) : kg;
    final names = widget.day.exercises.map((e) => e.name).toSet();

    // una sessione = session_id (o la data, per i log vecchi senza id).
    // Punteggio come in Progressi generali: somma delle serie migliori (setScore) di ogni esercizio,
    // quindi 230×8 batte 220×10 (il volume dava ragione a 220×10).
    final scores = <String, Map<String, double>>{};
    final date = <String, DateTime?>{};
    final best = <String, Map<String, String>>{};
    for (final h in widget.history) {
      if (h is! Map || !inWorkout(h, widget.day.dayName, names)) continue;
      final raw = h['date']?.toString() ?? '';
      final b = bestSet(h['series'] as List?);
      if (raw.length < 10 || b == null) continue;
      final sid = h['session_id']?.toString() ?? '';
      final key = sid.isNotEmpty ? sid : raw.substring(0, 10);
      final ex = h['exercise'] as String;
      date.putIfAbsent(key, () => DateTime.tryParse(raw));
      final m = scores.putIfAbsent(key, () => {});
      if ((m[ex] ?? -1) < b.score) {
        m[ex] = b.score;
        best.putIfAbsent(key, () => {})[ex] = b.w > 0 ? '${_fmt(conv(b.w))}×${b.r}' : '${b.r} reps';
      }
    }
    final keys = date.keys.toList()
      ..sort((a, b) => (date[a] ?? DateTime(0)).compareTo(date[b] ?? DateTime(0)));
    if (keys.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(child: Text(AppL.noDataRegistered, style: TextStyle(color: muted))),
      );
    }

    final values = chainIndex([for (final k in keys) scores[k]!]); // solo esercizi in comune con la sessione prima
    final dates = [for (final k in keys) date[k]];
    final n = values.length;
    final sel = (_sel ?? n - 1).clamp(0, n - 1);
    double? vsPrev(int i) => i > 0 && values[i - 1] > 0 ? (values[i] - values[i - 1]) / values[i - 1] * 100 : null;
    String pct(double? v) => v == null ? '—' : '${v >= 0 ? '+' : ''}${v.toStringAsFixed(1)}%';
    Color pctColor(double? v) => v == null ? fg : (v >= 0 ? const Color(0xFF4CD97B) : const Color(0xFFFF6B6B));
    final delta = n >= 2 && values.first > 0 ? (values.last - values.first) / values.first * 100 : null;
    var lo = values.reduce((a, b) => a < b ? a : b);
    var hi = values.reduce((a, b) => a > b ? a : b);
    final span = (hi - lo).abs() < 1 ? 1.0 : hi - lo;
    lo = (lo - span * 0.15).clamp(0.0, double.infinity);
    hi = hi + span * 0.15;

    Widget stat(String label, String value, {Color? color}) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: dark ? Colors.white.withAlpha(10) : Colors.black.withAlpha(8),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value, style: TextStyle(color: color ?? fg, fontSize: 18, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(color: muted, fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
        ]),
      ),
    );

    final d = dates[sel];
    final detail = best[keys[sel]] ?? const {};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(children: [
          stat(AppL.vsPrevious, pct(vsPrev(n - 1)), color: pctColor(vsPrev(n - 1))),
          const SizedBox(width: 8),
          stat(AppL.chartSinceStart, pct(delta), color: pctColor(delta)),
        ]),
        const SizedBox(height: 16),
        SizedBox(
          height: 200,
          child: Row(children: [
            // niente asse Y: il punteggio non è in kg, contano le % (come in Progressi generali)
            Expanded(
              child: _tapChart(
                height: 200,
                n: n,
                onSel: (i) => setState(() => _sel = i),
                painter: PTChartPainter(
                  values: values,
                  dates: dates,
                  lo: lo,
                  hi: hi,
                  sel: sel,
                  accent: accent,
                  dark: dark,
                ),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 10),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Container(width: 14, height: 3, color: accent),
          const SizedBox(width: 6),
          Text(AppL.progressPerSession, style: TextStyle(color: muted, fontSize: 11)),
        ]),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            border: Border.all(color: dark ? Colors.white12 : Colors.black12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text(
                d == null ? '—' : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}',
                style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 13),
              ),
              const Spacer(),
              Text('${pct(vsPrev(sel))} ${AppL.vsPrevious}',
                  style: TextStyle(color: pctColor(vsPrev(sel)), fontWeight: FontWeight.w800, fontSize: 13)),
            ]),
            const SizedBox(height: 6),
            for (final e in detail.entries)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(children: [
                  Expanded(
                    child: Text(e.key,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: muted, fontSize: 13)),
                  ),
                  const SizedBox(width: 8),
                  Text(e.value, style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w600)),
                ]),
              ),
          ]),
        ),
      ],
    );
  }
}

// --- GRAFICI ---

class PTGraphWidget extends StatefulWidget {
  final String exerciseName;
  final List<dynamic> history;
  final bool usePounds;
  final String? gif;

  const PTGraphWidget({
    super.key,
    this.gif,
    required this.exerciseName,
    required this.history,
    this.usePounds = false,
  });

  @override
  State<PTGraphWidget> createState() => _PTGraphWidgetState();
}

class _PTGraphWidgetState extends State<PTGraphWidget> {
  int? _sel;

  static String _fmt(double v) {
    final s = v.toStringAsFixed(v >= 100 ? 0 : 1);
    return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
  }

  @override
  Widget build(BuildContext context) {
    final dark = _isDarkCtx(context);
    final accent = Theme.of(context).colorScheme.primary;
    final fg = dark ? Colors.white : Colors.black87;
    final muted = dark ? Colors.white60 : Colors.black54;
    final logs = widget.history
        .where((h) => h is Map && h['exercise'] == widget.exerciseName)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .where((l) => (l['series'] as List?)?.isNotEmpty ?? false)
        .toList();
    if (logs.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(child: Text(AppL.noData, style: TextStyle(color: muted))),
      );
    }

    double conv(double kg) => widget.usePounds ? kgToLb(kg) : kg;
    final allBodyweight = logs.every((l) => (l['series'] as List)
        .every((s) => ((s['w'] ?? 0) as num) <= 0));
    final unit = allBodyweight ? 'reps' : (widget.usePounds ? 'lb' : 'kg');
    final values = <double>[]; // punteggio della serie migliore (setScore: conta il peso, poi le reps)
    final bests = <List<String>>[]; // la serie migliore: ['230 kg', '8 reps']
    final dates = <DateTime?>[];
    for (final l in logs) {
      final b = bestSet(l['series'] as List)!;
      values.add(allBodyweight ? b.score : conv(b.score));
      bests.add([if (!allBodyweight) '${_fmt(conv(b.w))} $unit', '${b.r} reps']);
      dates.add(DateTime.tryParse(l['date']?.toString() ?? ''));
    }
    final n = values.length;
    final sel = (_sel ?? n - 1).clamp(0, n - 1);
    var recordI = 0;
    for (var i = 1; i < n; i++) {
      if (values[i] > values[recordI]) recordI = i;
    }
    final delta = values.first > 0 ? (values.last - values.first) / values.first * 100 : 0.0;
    var lo = values.reduce((a, b) => a < b ? a : b);
    var hi = values.reduce((a, b) => a > b ? a : b);
    final span = (hi - lo).abs() < 1 ? 1.0 : hi - lo;
    lo = (lo - span * 0.15).clamp(0.0, double.infinity);
    hi = hi + span * 0.15;

    Widget stat(String label, List<String> value, {Color? color}) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: dark ? Colors.white.withAlpha(10) : Colors.black.withAlpha(8),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(children: [
              for (final (i, v) in value.indexed)
                Text(v, style: TextStyle(color: color ?? fg, fontSize: i == 0 ? 18 : 13, fontWeight: FontWeight.w800)),
            ]),
          ),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(color: muted, fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
        ]),
      ),
    );

    final d = dates[sel];
    final est = [for (final l in logs) _bestEst(l['series'] as List)];
    final sig = exerciseSignals(values, est).firstOrNull;
    final weeks = dates.contains(null) ? 0 : _stallWeeks(values, est, dates.nonNulls.toList());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(children: [
          stat(AppL.chartLast, bests.last),
          const SizedBox(width: 8),
          stat(AppL.chartRecord, bests[recordI], color: accent),
          const SizedBox(width: 8),
          stat(
            AppL.chartSinceStart,
            ['${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(0)}%', if (!allBodyweight) ''],
            color: n < 2 ? fg : (delta >= 0 ? const Color(0xFF4CD97B) : const Color(0xFFFF6B6B)),
          ),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Container(width: 14, height: 3, color: accent),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              allBodyweight ? AppL.chartMaxReps : AppL.chartBestSet,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: muted, fontSize: 11),
            ),
          ),
          if (sig != null) _sigChip(sig, weeks),
        ]),
        const SizedBox(height: 10),
        SizedBox(
          height: 200,
          child: Row(children: [
            SizedBox(
              width: 34,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 20),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [hi, (hi + lo) / 2, lo]
                      .map((v) => Text(_fmt(v), style: TextStyle(color: muted, fontSize: 10)))
                      .toList(),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _tapChart(
                height: 200,
                n: n,
                onSel: (i) => setState(() => _sel = i),
                painter: PTChartPainter(
                  values: values,
                  record: n > 1 ? values[recordI] : null,
                  dates: dates,
                  lo: lo,
                  hi: hi,
                  sel: sel,
                  accent: accent,
                  dark: dark,
                ),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            border: Border.all(color: dark ? Colors.white12 : Colors.black12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text(
                d == null ? '—' : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}',
                style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 13),
              ),
              const Spacer(),
              for (final v in bests[sel])
                Padding(padding: const EdgeInsets.only(left: 6), child: _pill(context, v, color: accent, fontSize: 12)),
            ]),
            const SizedBox(height: 6),
            Wrap(spacing: 14, runSpacing: 6, children: [
              for (final s in logs[sel]['series'] as List)
                Row(mainAxisSize: MainAxisSize.min, children: [
                  if (!allBodyweight && ((s['w'] ?? 0) as num) > 0) ...[
                    _pill(context, '${_fmt(conv(((s['w'] ?? 0) as num).toDouble()))} $unit', fontSize: 11),
                    const SizedBox(width: 4),
                  ],
                  _pill(context, '${((s['r'] ?? 0) as num).toInt()} reps', fontSize: 11),
                ]),
            ]),
          ]),
        ),
        if (!kIsWeb) ...[
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: () => showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              backgroundColor: Colors.transparent,
              builder: (_) => _ExerciseShareSheet(
                name: widget.exerciseName,
                gif: widget.gif,
                values: values,
                dates: dates,
                record: bests[recordI].join(' × '),
                delta: n < 2 ? null : delta,
                accent: accent,
              ),
            ),
            icon: const Icon(Icons.share_rounded, size: 20),
            label: Text(AppL.share, maxLines: 1, overflow: TextOverflow.ellipsis),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          ),
        ],
      ],
    );
  }
}

// Grafico fisso: tutto lo storico in vista, si tocca o si trascina il dito per scegliere il punto
// (stessa geometria di PTChartPainter: margine 12 px ai lati).
Widget _tapChart({
  required double height,
  required int n,
  required ValueChanged<int> onSel,
  required CustomPainter painter,
}) =>
    LayoutBuilder(builder: (context, c) {
      void pick(Offset p) =>
          onSel(n < 2 ? 0 : ((p.dx - 12) / ((c.maxWidth - 24) / (n - 1))).round().clamp(0, n - 1));
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (e) => pick(e.localPosition),
        onHorizontalDragUpdate: (e) => pick(e.localPosition),
        child: CustomPaint(size: Size(c.maxWidth, height), painter: painter),
      );
    });

class _SparkPainter extends CustomPainter {
  final List<double> v;
  final Color color;
  final double width;
  final bool fill;
  _SparkPainter(this.v, this.color, {this.width = 2, this.fill = false});

  @override
  void paint(Canvas canvas, Size size) {
    if (v.length < 2) {
      canvas.drawCircle(size.center(Offset.zero), 2.5, Paint()..color = color);
      return;
    }
    final lo = v.reduce((a, b) => a < b ? a : b);
    final hi = v.reduce((a, b) => a > b ? a : b);
    final p = Path();
    for (int i = 0; i < v.length; i++) {
      final t = hi - lo < 1e-6 ? 0.5 : (v[i] - lo) / (hi - lo);
      final o = Offset(size.width * i / (v.length - 1), size.height * (0.95 - 0.9 * t));
      i == 0 ? p.moveTo(o.dx, o.dy) : p.lineTo(o.dx, o.dy);
    }
    if (fill) {
      canvas.drawPath(
        Path.from(p)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close(),
        Paint()..color = color.withAlpha(50),
      );
    }
    canvas.drawPath(
      p,
      Paint()
        ..color = color
        ..strokeWidth = width
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_SparkPainter o) => o.v != v || o.color != color || o.width != width || o.fill != fill;
}

class PTChartPainter extends CustomPainter {
  final List<double> values;
  /// Livello del record: linea dorata tratteggiata.
  final double? record;
  final List<DateTime?> dates;
  final double lo, hi;
  final int sel;
  final Color accent;
  final bool dark;
  final String? fontFamily;
  PTChartPainter({
    required this.values,
    this.record,
    required this.dates,
    required this.lo,
    required this.hi,
    required this.sel,
    required this.accent,
    required this.dark,
    this.fontFamily,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final n = values.length;
    if (n == 0) return;
    const padX = 12.0, labelH = 20.0;
    final h = size.height - labelH;
    final step = n == 1 ? 0.0 : (size.width - padX * 2) / (n - 1);
    double x(int i) => n == 1 ? size.width / 2 : padX + step * i;
    double y(double v) => h * (1 - ((v - lo) / (hi - lo)).clamp(0.0, 1.0));
    final muted = dark ? Colors.white60 : Colors.black54;

    final grid = Paint()..color = (dark ? Colors.white : Colors.black).withAlpha(18)..strokeWidth = 1;
    for (final f in [0.0, 0.5, 1.0]) {
      canvas.drawLine(Offset(0, h * f), Offset(size.width, h * f), grid);
    }

    // riga del punto selezionato
    canvas.drawLine(Offset(x(sel), 0), Offset(x(sel), h),
        Paint()..color = accent.withAlpha(60)..strokeWidth = 1);

    if (record case final r?) {
      final p = Paint()..color = Colors.amber.withAlpha(170)..strokeWidth = 1.2;
      for (var dx = 0.0; dx < size.width; dx += 8) {
        canvas.drawLine(Offset(dx, y(r)), Offset(scala.min(dx + 4, size.width), y(r)), p);
      }
    }

    final line = Path()..moveTo(x(0), y(values[0]));
    for (int i = 1; i < n; i++) {
      line.lineTo(x(i), y(values[i]));
    }
    final fill = Path.from(line)
      ..lineTo(x(n - 1), h)
      ..lineTo(x(0), h)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [accent.withAlpha(50), accent.withAlpha(0)],
        ).createShader(Rect.fromLTWH(0, 0, size.width, h)),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = accent
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );

    // niente pallini sulle sessioni (con tante sessioni si impastano, utente 2026-12-14): solo il punto selezionato
    final o = Offset(x(sel), y(values[sel]));
    canvas.drawCircle(o, 7, Paint()..color = accent.withAlpha(60));
    canvas.drawCircle(o, 4.5, Paint()..color = accent);

    // date sotto i punti, diradate per non sovrapporsi
    final every = step <= 0 ? 1 : (40 / step).ceil().clamp(1, n);
    for (int i = 0; i < n; i++) {
      if (i % every != 0 && i != n - 1) continue;
      if (i != n - 1 && n - 1 - i < every) continue;
      final d = dates[i];
      if (d == null) continue;
      final tp = TextPainter(
        text: TextSpan(
          text: '${d.day}/${d.month}',
          style: TextStyle(
            color: i == sel ? accent : muted,
            fontSize: 10,
            fontFamily: fontFamily,
            fontWeight: i == sel ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final lx = (x(i) - tp.width / 2).clamp(2.0, scala.max<double>(2.0, size.width - tp.width - 2));
      tp.paint(canvas, Offset(lx, h + 6));
    }
  }

  @override
  bool shouldRepaint(PTChartPainter old) =>
      old.sel != sel ||
      old.values != values ||
      old.accent != accent ||
      old.dark != dark ||
      old.fontFamily != fontFamily;
}

// --- SCHERMATA GESTIONE DATI ---
String _formatHistoryDateLabel(String rawDate, {bool includeTime = false}) {
  final d = DateTime.tryParse(rawDate);
  if (d == null) return rawDate.isEmpty ? '—' : rawDate;
  const monthsIt = ['gen', 'feb', 'mar', 'apr', 'mag', 'giu', 'lug', 'ago', 'set', 'ott', 'nov', 'dic'];
  const monthsEn = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final m = (AppL.lang == 'en' ? monthsEn : monthsIt)[d.month - 1];
  final base = '${d.day} $m ${d.year}';
  if (!includeTime || (d.hour == 0 && d.minute == 0)) return base;
  return '$base · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

class CancellazioneScreen extends StatefulWidget {
  final List<dynamic> history;
  final List<WorkoutDay> routine;
  final Future<void> Function(List<dynamic> newHistory) onSave;

  const CancellazioneScreen({
    super.key,
    required this.history,
    required this.onSave,
    this.routine = const [],
  });

  @override
  State<CancellazioneScreen> createState() => _CancellazioneScreenState();
}

class _CancellazioneScreenState extends State<CancellazioneScreen> {
  late List<dynamic> _history;
  final Set<String> _selected = {};

  @override
  void initState() {
    super.initState();
    _history = List<dynamic>.from(widget.history);
  }

  Map<String, List<dynamic>> get _grouped {
    final Map<String, List<dynamic>> map = {};
    for (final h in _history) {
      if (h is! Map) continue;
      final name = (h['exercise'] as String?) ?? '';
      if (name.isEmpty) continue;
      map.putIfAbsent(name, () => []).add(h);
    }
    return map;
  }

  /// Raggruppa lo storico per allenamento (dayName), rispettando l'ordine della scheda.
  List<MapEntry<String, Map<String, List<dynamic>>>> get _groupedByDay {
    // dayName → { exerciseName → [sessions] }
    final Map<String, Map<String, List<dynamic>>> byDay = {};

    // Inizializza i giorni nell'ordine della scheda
    for (final day in widget.routine) {
      byDay[day.dayName] = {};
    }

    for (final h in _history) {
      if (h is! Map) continue;
      final exName = (h['exercise'] as String?) ?? '';
      if (exName.isEmpty) continue;
      final dayName = (h['dayName'] as String?) ?? '';

      // Trova il dayName dalla scheda se non presente nell'entry
      String resolvedDay = dayName;
      if (resolvedDay.isEmpty) {
        for (final day in widget.routine) {
          if (day.exercises.any((e) => e.name == exName)) {
            resolvedDay = day.dayName;
            break;
          }
        }
        if (resolvedDay.isEmpty) resolvedDay = AppL.otherLabel;
      }

      byDay.putIfAbsent(resolvedDay, () => {});
      byDay[resolvedDay]!.putIfAbsent(exName, () => []).add(h);
    }

    // Rimuovi giorni vuoti e restituisci come lista ordinata
    return byDay.entries.where((e) => e.value.isNotEmpty).toList();
  }

  int get _uniqueWorkoutsCount {
    final sids = <String>{};
    for (final h in _history) {
      if (h is! Map) continue;
      final sid = (h['session_id'] as String?)?.isNotEmpty == true
          ? h['session_id'] as String
          : ((h['date'] as String?) ?? '');
      if (sid.isNotEmpty) {
        sids.add(sid.length >= 10 && (h['session_id'] == null || '${h['session_id']}'.isEmpty)
            ? sid.substring(0, 10)
            : sid);
      }
    }
    return sids.length;
  }

  int get _totalSetsCount {
    int total = 0;
    for (final h in _history) {
      if (h is Map && h['series'] is List) {
        total += (h['series'] as List).length;
      }
    }
    return total;
  }

  String _sessionUnit(int n) =>
      n == 1 ? (AppL.lang == 'it' ? 'sessione' : AppL.sessionCount) : AppL.sessionCountPlural;

  String _exerciseUnit(int n) => n == 1
      ? (AppL.lang == 'it' ? 'esercizio' : (AppL.lang == 'en' ? 'exercise' : AppL.exercises.toLowerCase()))
      : AppL.exercises.toLowerCase();

  String _exerciseSubtitle(List<dynamic> sessions) {
    final countLabel = '${sessions.length} ${_sessionUnit(sessions.length)}';
    Map? latest;
    DateTime? latestDt;
    for (final s in sessions) {
      if (s is! Map) continue;
      final dt = DateTime.tryParse((s['date'] as String?) ?? '');
      if (latest == null || (dt != null && (latestDt == null || dt.isAfter(latestDt)))) {
        latest = s;
        latestDt = dt;
      }
    }
    if (latest == null) return countLabel;
    final dateStr = _formatHistoryDateLabel((latest['date'] as String?) ?? '');
    final best = bestSet(latest['series'] as List?);
    if (best == null) return '$countLabel · $dateStr';
    final bestStr = best.w > 0
        ? '${formatWeightValue(best.w)} kg · ${best.r} reps'
        : '${best.r} reps';
    return '$countLabel · $dateStr · $bestStr';
  }

  Future<void> _eliminaSelezionati() async {
    if (_selected.isEmpty) return;
    final dark = _isDarkCtx(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: dark ? const Color(0xFF1C1C1E) : Colors.white,
        title: Text(
          '${AppL.deleteSelected} (${_selected.length})?',
          style: TextStyle(color: dark ? Colors.white : Colors.black87),
        ),
        content: Text(
          AppL.deleteSelectedExercisesMsg,
          style: TextStyle(color: dark ? Colors.white70 : Colors.black87),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppL.cancel.toUpperCase()),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              AppL.delete,
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final toDelete = Set<String>.from(_selected);
    final filtered = _history
        .where((h) => !toDelete.contains(h['exercise']))
        .toList();
    await widget.onSave(filtered);
    if (!mounted) return;
    setState(() {
      _history = filtered;
      _selected.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppL.dataDeleted),
        backgroundColor: Colors.redAccent,
      ),
    );
  }

  Future<void> _resetTotale() async {
    final ok1 = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
        title: Text(
          AppL.fullResetTitle,
          style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
        ),
        content: Text(
          AppL.fullResetMsg,
          style: TextStyle(color: _isDarkCtx(context) ? Colors.white70 : Colors.black87),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppL.cancel.toUpperCase()),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              AppL.continueLabel,
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (ok1 != true || !mounted) return;
    final ok2 = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
        title: Text(
          AppL.areYouSure,
          style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
        ),
        content: Text(
          AppL.irreversible,
          style: const TextStyle(color: Colors.red),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppL.cancel.toUpperCase()),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              AppL.deleteAll,
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (ok2 != true || !mounted) return;
    final prefs = await SharedPreferences.getInstance();
    try {
      await _gymFileChannel.invokeMethod('cancelStreakReminderNotification');
      await _gymFileChannel.invokeMethod('cancelCountdownNotification');
      await _gymFileChannel.invokeMethod('cancelTimerFinishedNotification');
    } catch (_) {}
    await prefs.clear();
    if (!mounted) return;
    setState(() {
      _history = [];
      _selected.clear();
    });
    Navigator.pop(context, true);
  }

  void _apriDettaglio(String exName, List<dynamic> sessions) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _DettaglioEsercizioScreen(
          exerciseName: exName,
          sessions: sessions,
          onSave: (updatedSessions) async {
            final newHistory =
                _history.where((h) => h['exercise'] != exName).toList()
                  ..addAll(updatedSessions);
            await widget.onSave(newHistory);
            if (mounted) setState(() => _history = newHistory);
          },
        ),
      ),
    );
  }

  Widget _summaryPill(IconData icon, String value, String label, bool dark) {
    final fg = dark ? Colors.white : Colors.black87;
    final muted = dark ? Colors.white54 : Colors.black54;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF1C1C1E) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: dark ? Colors.white10 : Colors.black12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 14, color: appAccentNotifier.value),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: fg, fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: muted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final days = _groupedByDay;
    final grouped = _grouped;
    final dark = _isDarkCtx(context);
    final fg = dark ? Colors.white : Colors.black87;
    final muted = dark ? Colors.white54 : Colors.black54;
    final accent = appAccentNotifier.value;

    return Scaffold(
      backgroundColor: dark ? const Color(0xFF111111) : Colors.grey.shade100,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(AppL.dataManagement, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (grouped.isNotEmpty)
            TextButton(
              onPressed: () => setState(() {
                if (_selected.length == grouped.length) {
                  _selected.clear();
                } else {
                  _selected
                    ..clear()
                    ..addAll(grouped.keys);
                }
              }),
              child: Text(
                _selected.length == grouped.length
                    ? AppL.cancel
                    : AppL.all,
                style: TextStyle(color: accent, fontWeight: FontWeight.w700, fontSize: 13),
              ),
            ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (days.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
              child: Row(
                children: [
                  _summaryPill(Icons.calendar_today_rounded, '$_uniqueWorkoutsCount', AppL.sessions, dark),
                  const SizedBox(width: 8),
                  _summaryPill(Icons.fitness_center_rounded, '${grouped.length}', AppL.exercises, dark),
                  const SizedBox(width: 8),
                  _summaryPill(Icons.repeat_rounded, '$_totalSetsCount', AppL.sets, dark),
                ],
              ),
            ),
          Expanded(
            child: days.isEmpty
                ? Center(
                    child: Text(
                      AppL.noHistory,
                      style: TextStyle(
                        color: dark ? Colors.white54 : Colors.black54,
                        fontSize: 15,
                      ),
                    ),
                  )
                : _listBelowFold(
                    // ponytail: unit id del vecchio nativo del popup di conferma, tolto il 2026-11-21
                    ad: const _SelfNativeAd(kConfirmPopupNativeAdUnitId),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    itemCount: days.length,
                    itemBuilder: (_, dayIdx) {
                      final dayName = days[dayIdx].key;
                      final exercises = days[dayIdx].value;
                      final exNames = exercises.keys.toList();
                      final daySids = <String>{};
                      for (final list in exercises.values) {
                        for (final h in list) {
                          if (h is Map) {
                            final sid = (h['session_id'] as String?)?.isNotEmpty == true
                                ? h['session_id'] as String
                                : ((h['date'] as String?) ?? '');
                            if (sid.isNotEmpty) daySids.add(sid);
                          }
                        }
                      }
                      final allDaySelected = exNames.every(_selected.contains);

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Header giorno con conteggio esercizi e sessioni
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => setState(() {
                                if (allDaySelected) {
                                  _selected.removeAll(exNames);
                                } else {
                                  _selected.addAll(exNames);
                                }
                              }),
                              child: Row(
                                children: [
                                  Container(
                                    width: 3,
                                    height: 16,
                                    margin: const EdgeInsets.only(right: 8),
                                    decoration: BoxDecoration(
                                      color: accent,
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      dayName.toUpperCase(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: fg.withAlpha(200),
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 1.5,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '${exNames.length} ${_exerciseUnit(exNames.length)} · ${daySids.length} ${_sessionUnit(daySids.length)}',
                                    style: TextStyle(
                                      color: muted,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          // Esercizi del giorno
                          ...exNames.map((exName) {
                            final sessions = exercises[exName]!;
                            final isSelected = _selected.contains(exName);
                            return GestureDetector(
                              onLongPress: () => setState(() {
                                if (isSelected) {
                                  _selected.remove(exName);
                                } else {
                                  _selected.add(exName);
                                }
                              }),
                              child: Container(
                                margin: const EdgeInsets.symmetric(vertical: 3),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? Colors.redAccent.withAlpha(dark ? 30 : 22)
                                      : (dark ? const Color(0xFF1C1C1E) : Colors.white),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isSelected
                                        ? Colors.redAccent.withAlpha(140)
                                        : (dark ? Colors.white10 : Colors.black12),
                                  ),
                                ),
                                child: ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  onTap: () => _apriDettaglio(
                                    exName,
                                    grouped[exName] ?? sessions,
                                  ),
                                  leading: Checkbox(
                                    value: isSelected,
                                    activeColor: Colors.redAccent,
                                    checkColor: Colors.white,
                                    onChanged: (v) => setState(() {
                                      if (v == true)
                                        _selected.add(exName);
                                      else
                                        _selected.remove(exName);
                                    }),
                                  ),
                                  title: Text(
                                    localizedExerciseName(exName),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: fg,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    _exerciseSubtitle(sessions),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                  trailing: Icon(
                                    Icons.chevron_right_rounded,
                                    color: dark ? Colors.white24 : Colors.black26,
                                  ),
                                ),
                              ),
                            );
                          }),
                        ],
                      );
                    },
                  ),
          ),
          Divider(color: dark ? Colors.white12 : Colors.black12, height: 1),
          if (_selected.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  icon: const Icon(
                    Icons.delete_sweep_outlined,
                    color: Colors.white,
                  ),
                  label: Text(
                    '${AppL.deleteSelected} (${_selected.length})',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.redAccent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _eliminaSelezionati,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: Text(
              AppL.totalReset.toUpperCase(),
              style: TextStyle(
                color: Colors.redAccent.withAlpha(200),
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.5,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(
                  Icons.delete_forever_outlined,
                  color: Colors.redAccent,
                ),
                label: Text(
                  AppL.fullReset,
                  style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w700),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Colors.redAccent),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: _resetTotale,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// --- DETTAGLIO ESERCIZIO — modifica e cancella serie ---
class _DettaglioEsercizioScreen extends StatefulWidget {
  final String exerciseName;
  final List<dynamic> sessions;
  final Future<void> Function(List<dynamic> updated) onSave;

  const _DettaglioEsercizioScreen({
    required this.exerciseName,
    required this.sessions,
    required this.onSave,
  });

  @override
  State<_DettaglioEsercizioScreen> createState() =>
      _DettaglioEsercizioScreenState();
}

class _DettaglioEsercizioScreenState extends State<_DettaglioEsercizioScreen> {
  late List<dynamic> _sessions;

  @override
  void initState() {
    super.initState();
    _sessions = List<dynamic>.from(
      widget.sessions.map((s) => Map<String, dynamic>.from(s as Map)),
    )..sort((a, b) {
        final da = DateTime.tryParse('${(a as Map)['date'] ?? ''}') ?? DateTime(1970);
        final db = DateTime.tryParse('${(b as Map)['date'] ?? ''}') ?? DateTime(1970);
        return db.compareTo(da);
      });
  }

  Future<void> _save() => widget.onSave(_sessions);

  void _eliminaSessione(int sIdx) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
        title: Text(
          AppL.deleteSession,
          style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
        ),
        content: Text(
          AppL.deleteSessionMsg,
          style: TextStyle(color: _isDarkCtx(context) ? Colors.white70 : Colors.black87),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppL.cancel.toUpperCase()),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              AppL.delete,
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _sessions.removeAt(sIdx));
    await _save();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppL.sessionDeleted),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  void _eliminaSerie(int sIdx, int serieIdx) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: _isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.white,
        title: Text(
          AppL.deleteSeries,
          style: TextStyle(color: _isDarkCtx(context) ? Colors.white : Colors.black87),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppL.cancel.toUpperCase()),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              AppL.delete,
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      final series = List<dynamic>.from(_sessions[sIdx]['series'] ?? []);
      series.removeAt(serieIdx);
      _sessions[sIdx] = Map<String, dynamic>.from(_sessions[sIdx])
        ..['series'] = series;
    });
    await _save();
  }

  void _modificaSerie(int sIdx, int serieIdx) {
    final serie = (_sessions[sIdx]['series'] as List)[serieIdx] as Map;
    final wCtrl = TextEditingController(
      text: '${serie['w'] ?? serie['weight'] ?? ''}',
    );
    final rCtrl = TextEditingController(
      text: '${serie['r'] ?? serie['reps'] ?? ''}',
    );
    final dark = _isDarkCtx(context);
    final accent = appAccentNotifier.value;
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: dark ? const Color(0xFF1C1C1E) : Colors.white,
        title: Text(
          '${AppL.setLabel} ${serieIdx + 1}',
          style: TextStyle(color: dark ? Colors.white : Colors.black87),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppL.weight,
              style: TextStyle(
                color: dark ? Colors.white54 : Colors.black54,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: wCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: TextStyle(color: dark ? Colors.white : Colors.black87),
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: dark ? Colors.white24 : Colors.black26),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: accent),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              AppL.reps,
              style: TextStyle(
                color: dark ? Colors.white54 : Colors.black54,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: rCtrl,
              keyboardType: TextInputType.number,
              style: TextStyle(color: dark ? Colors.white : Colors.black87),
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: dark ? Colors.white24 : Colors.black26),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: accent),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(AppL.cancel.toUpperCase()),
          ),
          TextButton(
            onPressed: () async {
              final newW =
                  double.tryParse(wCtrl.text.replaceAll(',', '.')) ?? 0.0;
              final newR = int.tryParse(rCtrl.text) ?? 0;
              setState(() {
                final series = List<dynamic>.from(
                  _sessions[sIdx]['series'] ?? [],
                );
                series[serieIdx] = {
                  ...(serie is Map<String, dynamic> ? serie : Map<String, dynamic>.from(serie)),
                  'w': newW,
                  'r': newR,
                };
                _sessions[sIdx] = Map<String, dynamic>.from(_sessions[sIdx])
                  ..['series'] = series;
              });
              await _save();
              if (mounted) Navigator.pop(context);
            },
            child: Text(
              AppL.save.toUpperCase(),
              style: TextStyle(color: accent, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = _isDarkCtx(context);
    final fg = dark ? Colors.white : Colors.black87;
    final muted = dark ? Colors.white54 : Colors.black54;
    final accent = appAccentNotifier.value;

    return Scaffold(
      backgroundColor: dark ? const Color(0xFF111111) : Colors.grey.shade100,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(localizedExerciseName(widget.exerciseName), maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: _sessions.isEmpty
          ? Center(
              child: _CoachDice.sotto('ciao', AppL.coachNoData, height: 220),
            )
          : _listBelowFold(
              ad: const _SelfNativeAd(kConfirmPopupNativeAdUnitId),
              padding: const EdgeInsets.all(12),
              itemCount: _sessions.length,
              itemBuilder: (_, sIdx) {
                final session = _sessions[sIdx];
                final rawDate = session['date'] as String? ?? '';
                final dayName = (session['dayName'] as String?) ?? '';
                final series = (session['series'] as List?) ?? [];
                final dateLabel = _formatHistoryDateLabel(rawDate, includeTime: true);
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: dark ? const Color(0xFF1C1C1E) : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: dark ? Colors.white10 : Colors.black12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Header sessione con data leggibile, giorno e conteggio serie
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
                        child: Row(
                          children: [
                            Icon(Icons.event_note_rounded, size: 16, color: accent),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    dateLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: fg,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    [
                                      if (dayName.isNotEmpty) dayName,
                                      '${series.length} ${AppL.sets.toLowerCase()}',
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: muted,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.delete_outline,
                                color: Colors.redAccent,
                                size: 20,
                              ),
                              tooltip: AppL.deleteSession,
                              onPressed: () => _eliminaSessione(sIdx),
                            ),
                          ],
                        ),
                      ),
                      Divider(color: dark ? Colors.white10 : Colors.black12, height: 1),
                      // Serie
                      ...series.asMap().entries.map((e) {
                        final idx = e.key;
                        final s = e.value as Map;
                        final w = ((s['w'] ?? s['weight'] ?? 0) as num).toDouble();
                        final r = ((s['r'] ?? s['reps'] ?? 0) as num).toInt();
                        return ListTile(
                          dense: true,
                          title: Row(
                            children: [
                              SizedBox(
                                width: 32,
                                child: Text(
                                  'S${idx + 1}',
                                  style: TextStyle(
                                    color: accent,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Wrap(spacing: 6, runSpacing: 6, children: [
                                  _pill(context, '${formatWeightValue(w)} kg', fontSize: 12),
                                  _pill(context, '$r reps', fontSize: 12),
                                ]),
                              ),
                            ],
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: Icon(
                                  Icons.edit_rounded,
                                  color: dark ? Colors.white60 : Colors.black54,
                                  size: 18,
                                ),
                                onPressed: () => _modificaSerie(sIdx, idx),
                              ),
                              IconButton(
                                icon: const Icon(
                                  Icons.remove_circle_outline,
                                  color: Colors.redAccent,
                                  size: 18,
                                ),
                                onPressed: () => _eliminaSerie(sIdx, idx),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class _OverallProgressPage extends StatefulWidget {
  final List<dynamic> history;
  final List<WorkoutDay> routine;
  final int streak;
  final Color accent;
  final bool usePounds;
  final Widget Function() buildAd;
  /// Dentro la tab Progressi della home: senza AppBar, condividi come pulsante flottante.
  final bool embedded;
  /// Tocco su un giorno del calendario: apre la card di quella sessione.
  final void Function(BuildContext context, String dayName, String sid)? onOpenSession;

  const _OverallProgressPage({
    required this.history,
    super.key,
    required this.routine,
    required this.streak,
    required this.accent,
    this.usePounds = false,
    required this.buildAd,
    this.embedded = false,
    this.onOpenSession,
  });

  @override
  State<_OverallProgressPage> createState() => _OverallProgressPageState();
}

class _ExTrend {
  final String name;
  final List<double> values; // punteggio della serie migliore per sessione (setScore)
  final double delta; // % dalla prima all'ultima sessione
  final bool bodyweight;
  final double lastW; // serie migliore dell'ultima sessione
  final int lastR;
  final List<double>? est; // 1RM stimato per sessione
  final List<DateTime> dates;
  const _ExTrend(this.name, this.values, this.delta, this.bodyweight, this.lastW, this.lastR, {this.est, this.dates = const []});
  List<ExSignal> get signals => exerciseSignals(values, est);
  int get stallWeeks => _stallWeeks(values, est, dates);
}

/// 1RM stimato (Epley) migliore della sessione; a corpo libero le ripetizioni.
double _bestEst(Iterable series) => series.whereType<Map>().fold(0.0, (m, s) {
      final w = ((s['w'] ?? 0) as num).toDouble(), r = ((s['r'] ?? 0) as num).toDouble();
      return scala.max(m, w > 0 ? w * (1 + r / 30) : r);
    });

/// Settimane tra l'ultimo record e l'ultima sessione.
int _stallWeeks(List<double> v, List<double>? est, List<DateTime> dates) {
  if (dates.length != v.length || dates.isEmpty) return 0;
  final days = dates.last.difference(dates[v.length - 1 - sessionsSinceBest(v, est)]).inDays;
  return (days / 7).round();
}

/// Stato dell'esercizio, uno solo e il più importante: lo stesso nelle liste e sopra il grafico.
Widget _sigChip(ExSignal s, int weeks) {
  final (c, icon) = switch (s) {
    ExSignal.record => (_kUp, Icons.emoji_events_rounded),
    ExSignal.drop || ExSignal.decline => (_kDown, Icons.trending_down_rounded),
    ExSignal.stall => (Colors.orange, Icons.pause_rounded),
    ExSignal.irregular => (Colors.orange, Icons.swap_vert_rounded),
    ExSignal.outlier => (Colors.orange, Icons.error_outline_rounded),
  };
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(color: c.withAlpha(30), borderRadius: BorderRadius.circular(20)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 12, color: c),
      const SizedBox(width: 3),
      Text(
        s == ExSignal.stall && weeks > 0 ? AppL.stallSince.replaceAll('{n}', '$weeks') : _sigLabel(s),
        style: TextStyle(color: c, fontSize: 10.5, fontWeight: FontWeight.w700),
      ),
    ]),
  );
}

String _sigLabel(ExSignal s) => switch (s) {
  ExSignal.record => AppL.sigRecord,
  ExSignal.drop => AppL.sigDrop,
  ExSignal.decline => AppL.sigDecline,
  ExSignal.stall => AppL.sigStall,
  ExSignal.irregular => AppL.sigIrregular,
  ExSignal.outlier => AppL.sigOutlier,
};

const _kUp = Color(0xFF4CD97B);
const _kDown = Color(0xFFFF6B6B);

class _OverallProgressPageState extends State<_OverallProgressPage> {
  int _tab = 0; // 0 andamento, 1 esercizi, 2 calendario, 3 peso corporeo
  List<PesoCorporeo> _pesi = [];
  int? _selPeso;
  String? _filterDay;
  int? _sel;
  DateTime _calMonth = DateTime(DateTime.now().year, DateTime.now().month);

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => _pesi = leggiPesi(p.getString('body_weight')));
    });
    if (widget.history.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => coachUnaVolta(context, 'coach_progressi', 'spiega', AppL.onboardingProgressText));
    }
  }

  void _setTab(int t) {
    setState(() => _tab = t);
  }

  double _conv(double kg) => widget.usePounds ? kgToLb(kg) : kg;
  String get _unit => widget.usePounds ? 'lb' : 'kg';
  String _peso1(double v) => v.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');

  Future<void> _salvaPesi(List<PesoCorporeo> l) async {
    setState(() {
      _pesi = l..sort((a, b) => a.d.compareTo(b.d));
      _selPeso = null;
    });
    await (await SharedPreferences.getInstance()).setString('body_weight', scriviPesi(l));
  }

  Future<void> _aggiungiPeso() async {
    final ctrl = TextEditingController(text: _pesi.isEmpty ? '' : _peso1(_conv(_pesi.last.kg)));
    ctrl.selection = TextSelection(baseOffset: 0, extentOffset: ctrl.text.length);
    var giorno = DateUtils.dateOnly(DateTime.now());
    final kg = await showDialog<double>(
      context: context,
      builder: (c) => StatefulBuilder(builder: (c, setD) {
        void salva() {
          final v = double.tryParse(ctrl.text.trim().replaceAll(',', '.'));
          final kg = v == null ? 0.0 : (widget.usePounds ? lbToKg(v) : v);
          if (kg >= 20 && kg <= 400) Navigator.pop(c, kg);
        }

        return AlertDialog(
          title: Text(AppL.bodyWeight),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              textAlign: TextAlign.center,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800),
              decoration: InputDecoration(suffixText: _unit),
              onSubmitted: (_) => salva(),
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              icon: const Icon(Icons.event_rounded, size: 18),
              label: Text('${giorno.day}/${giorno.month}/${giorno.year}'),
              onPressed: () async {
                final d = await showDatePicker(
                  context: c,
                  initialDate: giorno,
                  firstDate: DateTime(2000),
                  lastDate: DateTime.now(),
                );
                if (d != null && c.mounted) setD(() => giorno = d);
              },
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: Text(AppL.cancel)),
            ElevatedButton(onPressed: salva, child: Text(AppL.save)),
          ],
        );
      }),
    );
    if (kg == null || !mounted) return;
    // un peso al giorno: l'ultimo inserito vince
    await _salvaPesi([..._pesi.where((p) => !DateUtils.isSameDay(p.d, giorno)), (d: giorno, kg: kg)]);
  }

  void _togliPeso(PesoCorporeo p) {
    _salvaPesi([..._pesi.where((x) => x != p)]);
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text('${_peso1(_conv(p.kg))} $_unit ${AppL.removedLabel}'),
        action: SnackBarAction(label: AppL.undoAction, onPressed: () => mounted ? _salvaPesi([..._pesi, p]) : null),
      ));
  }

  /// Peso corporeo: ultimo valore, variazioni, grafico e ultime voci.
  Widget _pesoStats(Color accent, Color fg) {
    final v = [for (final p in _pesi) _conv(p.kg)];
    // riferimento dei 30 giorni: l'ultima pesata di almeno 30 giorni prima, altrimenti la prima
    final limite = _pesi.last.d.subtract(const Duration(days: 30));
    final ref = _pesi.lastWhere((p) => !p.d.isAfter(limite), orElse: () => _pesi.first);
    String diff(double x) => _pesi.length < 2 ? '—' : '${x > 0 ? '+' : ''}${_peso1(x)}';
    return Row(children: [
        _statTile(_unit, _peso1(v.last), accent),
        const SizedBox(width: 8),
        _statTile(AppL.days30, diff(v.last - _conv(ref.kg)), fg),
        const SizedBox(width: 8),
        _statTile(AppL.chartSinceStart, diff(v.last - v.first), fg),
      ]);
  }

  List<Widget> _pesoCorporeo(Color accent, Color muted, Color fg, Widget Function(String, Widget) section) {
    final add = _CoachMira('peso', child: ElevatedButton.icon(
      onPressed: _aggiungiPeso,
      style: ElevatedButton.styleFrom(
        backgroundColor: accent,
        foregroundColor: Colors.black,
        minimumSize: const Size.fromHeight(48),
      ),
      icon: const Icon(Icons.add_rounded),
      label: Text(AppL.bodyWeightAdd),
    ));
    if (_pesi.isEmpty) {
      return [
        const SizedBox(height: 40),
        Icon(Icons.monitor_weight_outlined, size: 64, color: muted),
        const SizedBox(height: 12),
        Text(AppL.bodyWeight, textAlign: TextAlign.center, style: TextStyle(color: fg, fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 20),
        add,
      ];
    }
    final v = [for (final p in _pesi) _conv(p.kg)];
    final sel = (_selPeso ?? v.length - 1).clamp(0, v.length - 1);
    var lo = v.reduce(scala.min), hi = v.reduce(scala.max);
    final span = scala.max(1.0, hi - lo);
    lo -= span * 0.15;
    hi += span * 0.15;
    return [
      add,
      const SizedBox(height: 14),
      section(
        AppL.bodyWeight,
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _tapChart(
            height: 190,
            n: v.length,
            onSel: (i) => setState(() => _selPeso = i),
            painter: PTChartPainter(
              values: v,
              dates: [for (final p in _pesi) p.d],
              lo: lo,
              hi: hi,
              sel: sel,
              accent: accent,
              dark: _isDarkCtx(context),
            ),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: Text(
                '${_pesi[sel].d.day}/${_pesi[sel].d.month}/${_pesi[sel].d.year}',
                style: TextStyle(color: muted, fontSize: 12),
              ),
            ),
            _pill(context, '${_peso1(v[sel])} $_unit', color: accent),
            IconButton(
              tooltip: AppL.delete,
              icon: Icon(Icons.delete_outline_rounded, color: muted, size: 20),
              onPressed: () => _togliPeso(_pesi[sel]),
            ),
          ]),
        ]),
      ),
    ];
  }

  void _setFilter(String? d) {
    setState(() {
      _filterDay = d;
      _sel = null;
    });
  }

  List<_SessionPoint> _computePoints() => progressPoints(widget.history, widget.routine, filterDay: _filterDay);

  List<_ExTrend> _exerciseTrends() {
    final byEx = <String, List<(DateTime, ({double w, int r, double score}), double)>>{};
    for (final h in widget.history) {
      if (h is! Map) continue;
      if (_filterDay != null && h['dayName'] != _filterDay) continue;
      final name = (h['exercise'] as String?) ?? '';
      final best = bestSet(h['series'] as List?);
      if (name.isEmpty || best == null) continue;
      byEx
          .putIfAbsent(name, () => [])
          .add((DateTime.tryParse('${h['date']}') ?? DateTime(2000), best, _bestEst(h['series'] as List)));
    }
    final out = <_ExTrend>[];
    byEx.forEach((name, l) {
      l.sort((a, b) => a.$1.compareTo(b.$1));
      final v = l.map((e) => e.$2.score).toList();
      final delta = v.length >= 2 && v.first > 0 ? (v.last - v.first) / v.first * 100 : 0.0;
      out.add(_ExTrend(name, v, delta, l.every((e) => e.$2.w <= 0), l.last.$2.w, l.last.$2.r,
          est: [for (final e in l) e.$3], dates: [for (final e in l) e.$1]));
    });
    // prima chi migliora di più; chi ha una sola sessione in fondo
    double key(_ExTrend t) => t.values.length < 2 ? -1e9 : t.delta;
    out.sort((a, b) => key(b).compareTo(key(a)));
    return out;
  }

  void _openExercise(String name) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _isDarkCtx(context) ? const Color(0xFF0E0E10) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                localizedExerciseName(name),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _isDarkCtx(c) ? Colors.white : Colors.black87,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                AppL.chartTapHint,
                style: TextStyle(color: _isDarkCtx(c) ? Colors.white60 : Colors.black54, fontSize: 11),
              ),
              const SizedBox(height: 16),
              PTGraphWidget(
                exerciseName: name,
                history: widget.history,
                usePounds: widget.usePounds,
                gif: [for (final d in widget.routine) for (final e in d.exercises) if (e.name == name) e.gifFilename].firstOrNull,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _shareProgress(BuildContext context, List<_SessionPoint> points, List<_ExTrend> trends) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ProgressShareSheet(
        streak: widget.streak,
        points: points,
        top: trends.where((t) => t.values.length >= 2 && t.delta > 0).toList(),
        accent: widget.accent,
        usePounds: widget.usePounds,
        gifs: {for (final d in widget.routine) for (final e in d.exercises) e.name: e.gifFilename},
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.accent;
    final dark = _isDarkCtx(context);
    final bg = dark ? const Color(0xFF0E0E10) : Colors.white;
    final card = dark ? const Color(0xFF1C1C1E) : const Color(0xFFF4F4F6);
    final fg = dark ? Colors.white : Colors.black87;
    final muted = dark ? Colors.white60 : Colors.black54;
    final unit = _unit;
    final allPoints = _computePoints();
    final trends = _exerciseTrends();
    bool inCalo(_ExTrend t) => t.signals.any(const {ExSignal.drop, ExSignal.decline, ExSignal.stall}.contains);
    final up = trends.where((t) => t.values.length >= 2 && t.delta > 0 && !inCalo(t)).toList();
    // da sbloccare: in testa chi non fa un record da più tempo
    final down = trends.where((t) => t.values.length >= 2 && (t.delta <= 0 || inCalo(t))).toList()
      ..sort((a, b) => b.stallWeeks.compareTo(a.stallWeeks));
    final once = trends.where((t) => t.values.length < 2).toList();
    // righe della scheda Esercizi: titolo del gruppo (String) o esercizio
    final righe = <Object>[
      if (down.isNotEmpty) ...[AppL.grpDown, ...down],
      if (up.isNotEmpty) ...[AppL.grpUp, ...up],
      if (once.isNotEmpty) ...[AppL.grpNew, ...once],
    ];
    final dayNames = widget.routine.map((d) => d.dayName).toList();
    final n = allPoints.length;
    final sel = n == 0 ? 0 : (_sel ?? n - 1).clamp(0, n - 1);

    final gifs = {for (final d in widget.routine) for (final e in d.exercises) e.name: e.gifFilename};
    Widget section(String title, Widget child) => Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );

    Widget chart() {
      final values = allPoints.map((p) => p.score).toList();
      var lo = values.reduce((a, b) => a < b ? a : b);
      var hi = values.reduce((a, b) => a > b ? a : b);
      final span = (hi - lo).abs() < 1 ? 1.0 : hi - lo;
      lo = (lo - span * 0.15).clamp(0.0, double.infinity);
      hi += span * 0.15;
      final p = allPoints[sel];
      final prev = sel > 0 ? allPoints[sel - 1].score : 0.0;
      final vsPrev = prev > 0 ? (p.score - prev) / prev * 100 : null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _tapChart(
            height: 190,
            n: n,
            onSel: (i) => setState(() => _sel = i),
            painter: PTChartPainter(
              values: values,
              dates: allPoints.map<DateTime?>((p) => p.date).toList(),
              lo: lo,
              hi: hi,
              sel: sel,
              accent: accent,
              dark: dark,
            ),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: Text(
                '${p.date.day}/${p.date.month}/${p.date.year} · ${p.dayName.startsWith('Microciclo ') ? p.dayName.replaceFirst('Microciclo', AppL.microcycleOne) : localizeMixedLabel(p.dayName)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: muted, fontSize: 12),
              ),
            ),
            if (vsPrev != null)
              Text(
                '${vsPrev >= 0 ? '+' : ''}${vsPrev.toStringAsFixed(1)}% ${AppL.vsPrevious}',
                style: TextStyle(color: vsPrev >= 0 ? _kUp : _kDown, fontSize: 12, fontWeight: FontWeight.w700),
              ),
          ]),
        ],
      );
    }

    final mirato = (_tab == 1 ? down.firstOrNull : null) ?? up.firstOrNull;
    Widget exercises(Iterable<_ExTrend> lista) => Column(
      children: [
        for (final t in lista)
          _CoachMira(identical(t, mirato) ? 'esercizio' : null, child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _openExercise(t.name),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(children: [
                _exThumb(t.name, gifs[t.name], size: 64),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                          child: Text(
                            localizedExerciseName(t.name),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: fg, fontSize: 14, fontWeight: FontWeight.w600, height: 1.15),
                          ),
                        ),
                        if (t.signals.firstOrNull case final x?) ...[
                          const SizedBox(width: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 112),
                            child: FittedBox(fit: BoxFit.scaleDown, child: _sigChip(x, t.stallWeeks)),
                          ),
                        ],
                      ]),
                      const SizedBox(height: 7),
                      Row(children: [
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(children: [
                                if (!t.bodyweight) ...[
                                  _pill(context, '${_PTGraphWidgetState._fmt(_conv(t.lastW))} $unit', fontSize: 11),
                                  const SizedBox(width: 6),
                                ],
                                _pill(context, '${t.lastR} reps', fontSize: 11),
                              ]),
                            ),
                          ),
                        ),
                        // sullo schermo esterno del Fold lo spazio serve alle pillole
                        if (MediaQuery.sizeOf(context).width >= 360 && t.values.length > 1) ...[
                          const SizedBox(width: 8),
                          SizedBox(width: 44, height: 22, child: CustomPaint(painter: _SparkPainter(t.values, accent))),
                        ],
                        const SizedBox(width: 8),
                        Text(
                          t.values.length < 2 ? '—' : '${t.delta >= 0 ? '+' : ''}${t.delta.toStringAsFixed(0)}%',
                          style: TextStyle(
                            color: t.values.length < 2 ? muted : (t.delta >= 0 ? _kUp : _kDown),
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ]),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: muted, size: 18),
              ]),
            ),
          )),
      ],
    );

    // Calendario: giorni con almeno una sessione (stessa chiave sessione di _shareSession).
    Widget calendar() {
      final sessions = <DateTime, List<(String, String)>>{};
      final seen = <String>{};
      for (final h in widget.history) {
        if (h is! Map) continue;
        if (_filterDay != null && h['dayName'] != _filterDay) continue;
        final raw = '${h['date'] ?? ''}';
        final d = DateTime.tryParse(raw);
        if (d == null) continue;
        final sidRaw = '${h['session_id'] ?? ''}';
        final sid = sidRaw.isNotEmpty ? sidRaw : raw.substring(0, scala.min(10, raw.length));
        final dayName = '${h['dayName'] ?? ''}';
        if (seen.add('$sid|$dayName')) (sessions[DateTime(d.year, d.month, d.day)] ??= []).add((sid, dayName));
      }
      final m = _calMonth;
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final isCurrent = m.year == now.year && m.month == now.month;
      const it = ['Gennaio', 'Febbraio', 'Marzo', 'Aprile', 'Maggio', 'Giugno', 'Luglio', 'Agosto', 'Settembre', 'Ottobre', 'Novembre', 'Dicembre'];
      const en = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
      final itLang = AppL.lang == 'it';
      void open(List<(String, String)> s) {
        final cb = widget.onOpenSession;
        if (cb == null) return;
        if (s.length == 1) return cb(context, s.first.$2, s.first.$1);
        showModalBottomSheet(
          context: context,
          useSafeArea: true,
          builder: (c) => SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final x in s)
                ListTile(
                  leading: Icon(Icons.fitness_center_rounded, color: accent),
                  title: Text(localizeMixedLabel(x.$2)),
                  onTap: () {
                    Navigator.pop(c);
                    cb(context, x.$2, x.$1);
                  },
                ),
            ]),
          ),
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            IconButton(
              icon: const Icon(Icons.chevron_left_rounded),
              onPressed: () => setState(() => _calMonth = DateTime(m.year, m.month - 1)),
            ),
            Expanded(
              child: Text(
                '${(itLang ? it : en)[m.month - 1]} ${m.year}',
                textAlign: TextAlign.center,
                style: TextStyle(color: fg, fontSize: 15, fontWeight: FontWeight.w800),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.chevron_right_rounded),
              onPressed: isCurrent ? null : () => setState(() => _calMonth = DateTime(m.year, m.month + 1)),
            ),
          ]),
          Row(children: [
            for (final c in (itLang ? 'LMMGVSD' : 'MTWTFSS').split(''))
              Expanded(child: Text(c, textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 11))),
          ]),
          const SizedBox(height: 6),
          GridView.count(
            crossAxisCount: 7,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
            children: [
              for (var i = 1; i < DateTime(m.year, m.month).weekday; i++) const SizedBox(),
              for (var d = 1; d <= DateTime(m.year, m.month + 1, 0).day; d++)
                Builder(builder: (_) {
                  final date = DateTime(m.year, m.month, d);
                  final s = sessions[date];
                  // il coach indica l'ultimo allenamento del mese che si vede
                  final ultimo = s != null && !sessions.keys.any((k) => k.isAfter(date) && k.year == m.year && k.month == m.month);
                  return _CoachMira(ultimo ? 'calendario' : null, radius: 12, child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: s == null ? null : () => open(s),
                    child: Container(
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: s != null ? accent : null,
                        borderRadius: BorderRadius.circular(12),
                        border: date == today ? Border.all(color: accent, width: 1.5) : null,
                      ),
                      child: Text(
                        s != null && s.length > 1 ? '$d·${s.length}' : '$d',
                        style: TextStyle(
                          color: s != null ? Colors.black : fg,
                          fontSize: 13,
                          fontWeight: s != null ? FontWeight.w800 : FontWeight.w500,
                        ),
                      ),
                    ),
                  ));
                }),
            ],
          ),
          if (widget.onOpenSession != null) ...[
            const SizedBox(height: 8),
          ],
        ],
      );
    }

    return Scaffold(
      backgroundColor: bg,
      appBar: widget.embedded ? null : AppBar(
        title: Text(AppL.overallProgress),
      ),
      body: Column(
        children: [
          // senza dati il coach sta già grande al centro della pagina
          if (n > 0 || _tab == 3)
            switch (_tab) {
              0 => _CoachFrase(
                  up.isEmpty ? 'spiega' : 'fine',
                  mira: 'esercizio',
                  up.isEmpty ? AppL.coachChart : AppL.coachUp.replaceAll('{n}', '${up.length}'),
                  sopra: _buildStatsRow(allPoints, accent),
                ),
              1 => _CoachFrase(
                  down.isEmpty ? 'fine' : 'reps',
                  mira: 'esercizio',
                  down.isEmpty ? (up.isEmpty ? AppL.coachChart : AppL.coachUp.replaceAll('{n}', '${up.length}')) : AppL.coachUnlock.replaceAll('{n}', '${down.length}'),
                  sopra: _buildStatsRow(allPoints, accent),
                ),
              2 => _CoachFrase('spiega', AppL.coachCalendar, mira: 'calendario', sopra: _buildStatsRow(allPoints, accent)),
              _ => _CoachFrase('peso', AppL.coachWeight.replaceAll('{b}', AppL.bodyWeightAdd), mira: 'peso', sopra: _pesi.isEmpty ? null : _pesoStats(accent, fg)),
            },
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: SizedBox(
              width: double.infinity,
              child: CupertinoSlidingSegmentedControl<int>(
                groupValue: _tab,
                backgroundColor: card,
                thumbColor: accent,
                onValueChanged: (v) => _setTab(v ?? 0),
                children: {
                  for (final (i, t) in [AppL.tabTrend, AppL.exercises, AppL.tabCalendar, AppL.tabWeight].indexed)
                    i: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 2),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          t,
                          style: TextStyle(
                            color: _tab == i ? Colors.black : fg,
                            fontSize: 13,
                            fontWeight: _tab == i ? FontWeight.w800 : FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                },
              ),
            ),
          ),
          if (_tab != 3 && dayNames.isNotEmpty)
            Row(children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(
                    children: [
                      _filterChip(
                        label: AppL.all,
                        selected: _filterDay == null,
                        accent: accent,
                        onTap: () => _setFilter(null),
                      ),
                      for (final d in dayNames)
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: _filterChip(
                            label: localizeMixedLabel(d),
                            selected: _filterDay == d,
                            accent: accent,
                            onTap: () => _setFilter(_filterDay == d ? null : d),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ]),
          Expanded(
            child: n == 0 && _tab != 3
                ? Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: _CoachDice.sotto('ciao', AppL.coachNoData, height: scala.min(300, MediaQuery.sizeOf(context).height * 0.36)),
                    ),
                  )
                : _tab == 1
                ? _listBelowFold(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    ad: widget.buildAd(),
                    itemCount: righe.length,
                    // ponytail: card a fette, così la lista resta pigra e si animano solo le GIF in vista
                    itemBuilder: (_, i) {
                      final r = righe[i];
                      final last = i == righe.length - 1 || righe[i + 1] is String;
                      return Container(
                        margin: EdgeInsets.only(bottom: last ? 14 : 0),
                        padding: EdgeInsets.fromLTRB(16, r is String ? 16 : 0, 16, last ? 8 : 0),
                        decoration: BoxDecoration(
                          color: card,
                          borderRadius: BorderRadius.vertical(
                            top: Radius.circular(r is String ? 16 : 0),
                            bottom: Radius.circular(last ? 16 : 0),
                          ),
                        ),
                        child: r is _ExTrend
                            ? exercises([r])
                            : Text('$r', style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w700)),
                      );
                    },
                  )
                : _belowFold(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    ad: widget.buildAd(),
                    children: switch (_tab) {
                      0 => [
                        section(
                          _filterDay == null && widget.routine.length > 1
                              ? AppL.progressPerMicrocycle
                              : AppL.progressPerSession,
                          chart(),
                        ),
                        if (up.isNotEmpty)
                          section(
                            AppL.topImproved,
                            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              exercises(up.take(3)),
                              if (trends.length > 3 && down.isEmpty) TextButton(onPressed: () => _setTab(1), child: Text(AppL.seeAll)),
                            ]),
                          ),
                        if (down.isNotEmpty)
                          section(
                            AppL.grpDown,
                            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              exercises(down.take(3)),
                              if (trends.length > 3) TextButton(onPressed: () => _setTab(1), child: Text(AppL.seeAll)),
                            ]),
                          ),
                      ],
                      2 => [section(AppL.trainingCalendar, calendar())],
                      _ => _pesoCorporeo(accent, muted, fg, section),
                    },
                  ),
          ),
          // sopra il banner e staccato: attaccato all'annuncio porterebbe tocchi per sbaglio (regole AdMob)
          if (!kIsWeb && n > 0 && _tab <= 1)
            Padding(
              padding: EdgeInsets.fromLTRB(16, 10, 16, 14 + _bottomNavInset(context)),
              child: FilledButton.icon(
                onPressed: () => _shareProgress(context, allPoints, trends),
                icon: const Icon(Icons.share_rounded, size: 20),
                label: Text(AppL.shareProgress, maxLines: 1, overflow: TextOverflow.ellipsis),
                // forma, colore e carattere dal tema, come gli altri pulsanti
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _filterChip({
    required String label,
    required bool selected,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? accent.withAlpha(40) : (_isDarkCtx(context) ? const Color(0xFF1C1C1E) : Colors.grey.shade200),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? accent : (_isDarkCtx(context) ? Colors.white12 : Colors.grey.shade400),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? accent : (_isDarkCtx(context) ? Colors.white60 : Colors.black54),
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Widget _buildStatsRow(List<_SessionPoint> points, Color accent) {
    final dark = _isDarkCtx(context);
    final muted = dark ? Colors.white60 : Colors.black54;
    final pct = points.length >= 2 && points.first.score > 0
        ? (points.last.score - points.first.score) / points.first.score * 100
        : 0.0;
    return Row(children: [
      _statTile(
        _filterDay == null && widget.routine.length > 1 ? AppL.microcycles : AppL.sessions,
        '${points.length}',
        dark ? Colors.white : Colors.black87,
      ),
      const SizedBox(width: 8),
      _statTile('Streak', '${widget.streak}', accent),
      const SizedBox(width: 8),
      _statTile(
        'Trend',
        points.length >= 2 ? '${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(0)}%' : '—',
        points.length < 2 ? muted : (pct >= 0 ? _kUp : _kDown),
      ),
    ]);
  }

  Widget _statTile(String label, String value, Color color) {
    final dark = _isDarkCtx(context);
    final muted = dark ? Colors.white60 : Colors.black54;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF1C1C1E) : const Color(0xFFF4F4F6),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value, style: TextStyle(color: color, fontSize: 22, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 2),
          FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1, style: TextStyle(color: muted, fontSize: 11))),
        ]),
      ),
    );
  }
}

/// Andamento per sessione (microcicli se la scheda ha più giorni): grafico di Progressi e anteprima in home.
List<_SessionPoint> progressPoints(List<dynamic> history, List<WorkoutDay> routine, {String? filterDay}) {
  // Group history by session, then by exercise
  final Map<String, Map<String, double>> bySessionEx = {};
  final Map<String, String> sessionDate = {};
  final Map<String, String> sessionDayName = {};

  for (final h in history) {
    final sid = (h['session_id'] as String?)?.isNotEmpty == true
        ? h['session_id'] as String
        : ((h['date'] as String?) ?? '').substring(0, 10);
    if (filterDay != null && h['dayName'] != filterDay) continue;
    final exName = (h['exercise'] as String?) ?? '';
    if (exName.isEmpty) continue;
    sessionDate.putIfAbsent(sid, () => (h['date'] as String?) ?? '');
    sessionDayName.putIfAbsent(sid, () => (h['dayName'] as String?) ?? '');

    // serie migliore di questo esercizio nella sessione (setScore: conta il peso, poi le reps)
    final best = bestSet(h['series'] as List?)?.score ?? 0;
    final exMap = bySessionEx.putIfAbsent(sid, () => {});
    if ((exMap[exName] ?? 0) < best) exMap[exName] = best;
  }

  final idx = sessionIndex(bySessionEx, sessionDate, sessionDayName);
  final List<_SessionPoint> points = [];
  for (final sid in bySessionEx.keys) {
    final date = sessionDate[sid] ?? '';
    if (date.isEmpty) continue;
    // andamento concatenato per giorno sugli esercizi in comune (sessionIndex)
    final score = idx[sid]!;
    points.add(_SessionPoint(
      sessionId: sid,
      date: DateTime.tryParse(date) ?? DateTime(2000),
      score: score,
      dayName: sessionDayName[sid] ?? '',
    ));
  }
  points.sort((a, b) => a.date.compareTo(b.date));

  // When showing all sessions, group by microcycle (one complete pass through all workout days)
  if (filterDay == null && routine.length > 1) {
    return _groupByMicrocycle(points, routine);
  }
  return points;
}

List<_SessionPoint> _groupByMicrocycle(List<_SessionPoint> sessions, List<WorkoutDay> routine) {
  final dayNames = routine.map((d) => d.dayName).toSet();
  if (dayNames.length <= 1) return sessions;

  final List<_SessionPoint> result = [];
  List<_SessionPoint> currentCycle = [];
  Set<String> seenDays = {};
  int cycleIndex = 1;
  Map<String, _SessionPoint> lastCompleteCycleSessions = {};

  for (final s in sessions) {
    final day = s.dayName;
    if (!dayNames.contains(day)) continue;

    if (seenDays.contains(day)) {
      // This day was already done in current cycle → close it
      if (currentCycle.isNotEmpty) {
        lastCompleteCycleSessions = {for (final p in currentCycle) p.dayName: p};
        result.add(_aggregateCycle(currentCycle, cycleIndex++));
      }
      currentCycle = [s];
      seenDays = {day};
    } else {
      currentCycle.add(s);
      seenDays.add(day);
      if (seenDays.length == dayNames.length) {
        // All days completed: microcycle done
        lastCompleteCycleSessions = {for (final p in currentCycle) p.dayName: p};
        result.add(_aggregateCycle(currentCycle, cycleIndex++));
        currentCycle = [];
        seenDays = {};
      }
    }
  }

  // Partial last cycle: supplement missing sessions with prev cycle values
  if (currentCycle.isNotEmpty) {
    if (lastCompleteCycleSessions.isNotEmpty) {
      final supplemented = List<_SessionPoint>.from(currentCycle);
      for (final day in dayNames) {
        if (!seenDays.contains(day) && lastCompleteCycleSessions.containsKey(day)) {
          supplemented.add(lastCompleteCycleSessions[day]!);
        }
      }
      result.add(_aggregateCycle(supplemented, cycleIndex));
    } else {
      result.add(_aggregateCycle(currentCycle, cycleIndex));
    }
  }

  return result;
}

_SessionPoint _aggregateCycle(List<_SessionPoint> sessions, int index) {
  final avgScore = sessions.fold(0.0, (sum, s) => sum + s.score) / sessions.length;
  return _SessionPoint(
    sessionId: 'cycle_$index',
    date: sessions.last.date,
    score: avgScore,
    dayName: 'Microciclo $index',
  );
}

class _SessionPoint {
  final String sessionId;
  final DateTime date;
  final double score; // somma delle serie migliori (setScore) per esercizio
  final String dayName;
  const _SessionPoint({
    required this.sessionId,
    required this.date,
    required this.score,
    required this.dayName,
  });
}

/// Tab «Esercizi» della home: catalogo per muscolo con GIF; il tocco apre il dettaglio (esecuzione, consigli,
/// muscoli). Nativo in fondo, sotto la piega come in ogni schermata scorrevole (Regole).
class _CatalogoEsercizi extends StatefulWidget {
  const _CatalogoEsercizi();
  @override
  State<_CatalogoEsercizi> createState() => _CatalogoEserciziState();
}

class _CatalogoEserciziState extends State<_CatalogoEsercizi> {
  String? _cat;
  String _q = '';
  late final List<String> _cats = <String>{for (final e in kAllExercises) e.category}.toList();

  Widget _chip(String label, bool selected, VoidCallback onTap, Color accent, bool dark) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      showCheckmark: false,
      selectedColor: accent.withAlpha(40),
      side: BorderSide(color: selected ? accent : (dark ? Colors.white24 : Colors.black26)),
      labelStyle: TextStyle(
        color: selected ? accent : (dark ? Colors.white70 : Colors.black87),
        fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final dark = _isDarkCtx(context);
    final accent = appAccentNotifier.value;
    final Iterable<ExerciseInfo> pool =
        _cat == null ? kAllExercises : kAllExercises.where((e) => exerciseAllCategories(e).contains(_cat));
    final list = _q.trim().length >= 2 ? searchExercises(_q, pool: pool) : pool.toList();
    return Column(
      children: [
        _CoachFrase(
          'spiega',
          list.isEmpty
              ? AppL.coachNone
              : _cat == null && _q.trim().length < 2
                  ? AppL.coachCatalog
                  : AppL.coachCount.replaceAll('{n}', '${list.length}'),
          mira: 'catalogo',
          sopra: TextField(
            onChanged: (v) => setState(() => _q = v),
            decoration: InputDecoration(
              hintText: AppL.searchExerciseHint,
              prefixIcon: const Icon(Icons.search_rounded),
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              _chip(AppL.all, _cat == null, () => setState(() => _cat = null), accent, dark),
              for (final c in _cats) _chip(bodyPartName(c), _cat == c, () => setState(() => _cat = c), accent, dark),
            ],
          ),
        ),
        Expanded(
          child: CustomScrollView(
            slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 190,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 0.8,
            ),
            delegate: SliverChildBuilderDelegate(
              childCount: list.length,
              (_, i) {
                final e = list[i];
                return _CoachMira(i == 0 ? 'catalogo' : null, radius: 12, child: GestureDetector(
                  onTap: () => showExerciseDetail(context, name: e.name, gifFilename: e.gifSlug),
                  child: Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: dark ? const Color(0xFF1C1C1E) : Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: dark ? Colors.white10 : Colors.black12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: Container(
                            color: Colors.white,
                            child: Image.asset(
                              exerciseAnimationAssetPath(e.gifSlug),
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) =>
                                  const Icon(Icons.fitness_center, size: 40, color: Colors.black26),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                          child: Text(
                            localizedExerciseName(e.name),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: dark ? Colors.white : Colors.black87,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              height: 1.2,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ));
              },
            ),
          ),
        ),
        const SliverToBoxAdapter(child: _SelfNativeAd(kChooseExerciseNativeAdUnitId)),
            ],
          ),
        ),
      ],
    );
  }
}
