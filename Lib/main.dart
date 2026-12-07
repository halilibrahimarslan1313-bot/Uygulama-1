import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:app_settings/app_settings.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:wifi_scan/wifi_scan.dart';

// ───────────────────────── TEMALAR ─────────────────────────
class Pal {
  final String name;
  final Brightness brightness;
  final Color bg, card, card2, accent, ok, bad, text;
  const Pal(this.name, this.brightness, this.bg, this.card, this.card2, this.accent, this.ok, this.bad, this.text);
}

const palettes = <Pal>[
  Pal('Aslan Altın', Brightness.dark, Color(0xFF070A12), Color(0xFF111827), Color(0xFF1E293B), Color(0xFFFBBF24), Color(0xFF22C55E), Color(0xFFEF4444), Color(0xFFFFFFFF)),
  Pal('Gece Mavisi', Brightness.dark, Color(0xFF050B18), Color(0xFF0B1730), Color(0xFF14264A), Color(0xFF38BDF8), Color(0xFF22C55E), Color(0xFFEF4444), Color(0xFFFFFFFF)),
  Pal('AMOLED Kırmızı', Brightness.dark, Color(0xFF000000), Color(0xFF0E0E0E), Color(0xFF1C1C1C), Color(0xFFEF4444), Color(0xFF22C55E), Color(0xFFF97316), Color(0xFFFFFFFF)),
  Pal('Açık Tema', Brightness.light, Color(0xFFF3F4F6), Color(0xFFFFFFFF), Color(0xFFE5E7EB), Color(0xFFB45309), Color(0xFF16A34A), Color(0xFFDC2626), Color(0xFF111827)),
];

class C {
  static Pal p = palettes[0];
  static Color get bg => p.bg;
  static Color get card => p.card;
  static Color get card2 => p.card2;
  static Color get accent => p.accent;
  static Color get ok => p.ok;
  static Color get bad => p.bad;
  static Color get text => p.text;
  static Color get sub => p.text.withValues(alpha: 0.70);
  static Color get dim => p.text.withValues(alpha: 0.40);
  static Color get line => p.text.withValues(alpha: 0.12);
  static Color get okBorder => Color.lerp(p.ok, Colors.white, 0.4)!;
}

final themeNotifier = ValueNotifier<int>(0);

Future<void> setTheme(int i) async {
  C.p = palettes[i];
  themeNotifier.value = i;
  final sp = await SharedPreferences.getInstance();
  await sp.setInt('theme', i);
}

TextStyle ts(double size, {FontWeight w = FontWeight.w900, Color? c}) =>
    TextStyle(fontSize: size, fontWeight: w, color: c);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  final sp = await SharedPreferences.getInstance();
  final raw = sp.getInt('theme') ?? 0;
  final t = (raw >= 0 && raw < palettes.length) ? raw : 0;
  C.p = palettes[t];
  themeNotifier.value = t;
  runApp(const CimEnerjiApp());
}

class CimEnerjiApp extends StatelessWidget {
  const CimEnerjiApp({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: themeNotifier,
        builder: (_, __, ___) {
          final dark = C.p.brightness == Brightness.dark;
          SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
            systemNavigationBarColor: C.card,
            systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
          ));
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            title: 'CİM ENERJİ - Aslan',
            theme: ThemeData(
              useMaterial3: true,
              brightness: C.p.brightness,
              scaffoldBackgroundColor: C.bg,
              colorScheme: ColorScheme.fromSeed(seedColor: C.accent, brightness: C.p.brightness)
                  .copyWith(primary: C.accent, surface: C.card),
            ),
            home: const HomeScreen(),
          );
        },
      );
}

// ───────────────────── ROBOT BAĞLANTISI ─────────────────────
class RobotLink extends ChangeNotifier {
  WebSocketChannel? _ch;
  StreamSubscription? _sub;
  Timer? _tick;
  DateTime? _lastData;
  String _lastSent = '';
  DateTime _lastSentAt = DateTime.fromMillisecondsSinceEpoch(0);
  String _lastRaw = '';

  String address = '192.168.4.1:81';
  bool connected = false;
  bool connecting = false;
  String status = 'Bağlı değil — robotun Wi-Fi ağına bağlanın';
  int uptime = 0;
  final List<String> log = [];

  int? battery;
  bool esp = false, btsLeft = false, btsRight = false, brush = false;
  bool frontAlarm = false, rearAlarm = false;
  String mode = 'DUR';
  String speed = '';

  bool get alarm => frontAlarm || rearAlarm;

  String _two(int n) => n.toString().padLeft(2, '0');

  void _log(String s) {
    final t = DateTime.now();
    log.add('${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}  $s');
    if (log.length > 200) log.removeAt(0);
  }

  void clearLog() {
    log.clear();
    notifyListeners();
  }

  Future<void> connect(String addr) async {
    if (connecting) return;
    address = addr.trim();
    await _close();
    connecting = true;
    status = 'ws://$address bağlanılıyor...';
    _log('• ws://$address bağlanılıyor');
    notifyListeners();

    try {
      final ch = WebSocketChannel.connect(Uri.parse('ws://$address'));
      await ch.ready.timeout(const Duration(seconds: 4));
      _ch = ch;
      connected = true;
      esp = true;
      uptime = 0;
      _lastData = DateTime.now();
      status = 'Bağlandı — canlı veri bekleniyor';
      _log('• Bağlandı');
      _sub = ch.stream.listen(
        _onData,
        onDone: () => _reset('Bağlantı kesildi'),
        onError: (_) => _reset('İletişim hatası'),
      );
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
      ch.sink.add('DURUM_SOR');
      _log('➔ DURUM_SOR');
    } catch (_) {
      await _close();
      _reset('Robot yanıt vermedi. Telefonun Wi-Fi ayarından robot ağına bağlanın.');
    }
    connecting = false;
    notifyListeners();
  }

  void _onTick() {
    if (!connected) return;
    if (_lastData != null && DateTime.now().difference(_lastData!).inSeconds > 5) {
      _reset('Veri akışı kesildi (zaman aşımı)');
      return;
    }
    uptime++;
    if (uptime % 2 == 0) _ch?.sink.add('PING');
    notifyListeners();
  }

  void _onData(dynamic data) {
    _lastData = DateTime.now();
    final raw = data.toString();
    if (raw != _lastRaw) {
      _lastRaw = raw;
      _log('⬅ ${raw.length > 140 ? raw.substring(0, 140) : raw}');
    }
    try {
      final d = jsonDecode(raw) as Map<String, dynamic>;
      if (d['pil'] is num) battery = (d['pil'] as num).toInt();
      if (d.containsKey('esp')) esp = d['esp'] == true;
      if (d.containsKey('bts_sol')) btsLeft = d['bts_sol'] == true;
      if (d.containsKey('bts_sag')) btsRight = d['bts_sag'] == true;
      if (d.containsKey('firca_su')) brush = d['firca_su'] == true;
      if (d.containsKey('on_lazer')) frontAlarm = d['on_lazer'] == true;
      if (d.containsKey('arka_lazer')) rearAlarm = d['arka_lazer'] == true;
      if (d.containsKey('mod')) mode = d['mod'].toString();
      if (d.containsKey('hiz')) speed = d['hiz'].toString();
      status = 'Canlı veri akışı aktif';
    } catch (_) {
      status = 'ESP32: $raw';
    }
    notifyListeners();
  }

  bool send(String cmd, {String? logAs}) {
    if (!connected || _ch == null) return false;
    try {
      _ch!.sink.add(cmd);
      final now = DateTime.now();
      final repeat = cmd == _lastSent && now.difference(_lastSentAt).inMilliseconds < 1000;
      _lastSent = cmd;
      _lastSentAt = now;
      if (cmd != 'PING' && !repeat) {
        _log('➔ ${logAs ?? cmd}');
        status = 'Emir gönderildi ➔ ${logAs ?? cmd}';
        notifyListeners();
      }
      return true;
    } catch (_) {
      _reset('Komut gönderilirken bağlantı koptu');
      return false;
    }
  }

  bool sendWifiConfig(String ssid, String pass) =>
      send(jsonEncode({'cmd': 'WIFI', 'ssid': ssid, 'pass': pass}), logAs: 'WIFI_AYAR ($ssid)');

  Future<void> _close() async {
    _tick?.cancel();
    await _sub?.cancel();
    _sub = null;
    try {
      await _ch?.sink.close();
    } catch (_) {}
    _ch = null;
  }

  void _reset(String reason) {
    _close();
    if (connected) _log('• $reason');
    connected = false;
    battery = null;
    esp = btsLeft = btsRight = brush = false;
    frontAlarm = rearAlarm = false;
    mode
