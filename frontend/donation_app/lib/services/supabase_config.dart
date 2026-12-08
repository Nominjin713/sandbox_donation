import 'package:supabase_flutter/supabase_flutter.dart';

/// ШИНЭ: Supabase Auth-ийн тохиргоо.
///
/// Утгыг build хийхэд `--dart-define`-ээр өгнө:
///
/// ```
/// flutter run -d chrome \
///   --dart-define=SUPABASE_URL=https://xxxxx.supabase.co \
///   --dart-define=SUPABASE_ANON_KEY=sb_publishable_...
/// ```
///
/// Хоёулаа өгөгдөөгүй бол апп нь урьдын адил Django-гийн өөрийн нэвтрэлтээр
/// ажиллана — тиймээс шилжилтийн үед юу ч эвдрэхгүй.
class SupabaseConfig {
  const SupabaseConfig._();

  static const String url = String.fromEnvironment('SUPABASE_URL');
  static const String anonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  /// Supabase ашиглах боломжтой эсэх.
  static bool get isConfigured => url.isNotEmpty && anonKey.isNotEmpty;

  static bool _started = false;

  /// Аппын эхэнд нэг удаа дуудна. Тохируулаагүй бол юу ч хийхгүй.
  static Future<void> initialize() async {
    if (!isConfigured || _started) return;

    await Supabase.initialize(
      url: url,
      // Шинэ хэлбэрийн sb_publishable_… түлхүүр
      publishableKey: anonKey,
      authOptions: const FlutterAuthClientOptions(
        authFlowType: AuthFlowType.pkce,
      ),
    );
    _started = true;
  }

  /// Эхлүүлсэн бол Supabase-ийн auth клиентийг буцаана.
  static GoTrueClient? get auth {
    if (!_started) return null;
    return Supabase.instance.client.auth;
  }

  /// Гар утасны OAuth буцах deep link.
  static const String redirectScheme = 'io.supabase.donation://login-callback/';
}
