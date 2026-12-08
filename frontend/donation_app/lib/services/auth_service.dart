import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'supabase_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AuthException implements Exception {
  const AuthException(
    this.message, {
    this.verificationRequired = false,
    this.statusCode,
  });
  final String message;
  final bool verificationRequired;
  final int? statusCode;
}

/// ШИНЭ: бүртгэлийн төрөл. Байгууллага нь admin зөвшөөрснөөр л болно.
const String accountIndividual = 'individual';
const String accountOrganization = 'organization';

/// ШИНЭ: байгууллагын хүсэлтийн төлөв ('' = хүсэлт илгээгээгүй)
const String orgStatusPending = 'pending';
const String orgStatusApproved = 'approved';
const String orgStatusRejected = 'rejected';

class AuthSession {
  const AuthSession({
    required this.token,
    required this.name,
    required this.email,
    this.accountType = accountIndividual,
    this.organizationStatus = '',
    this.isAdmin = false,
  });

  final String token;
  final String name;
  final String email;

  // ШИНЭ
  final String accountType;
  final String organizationStatus;
  final bool isAdmin;

  bool get isOrganization => accountType == accountOrganization;
  bool get organizationPending => organizationStatus == orgStatusPending;

  AuthSession copyWith({String? name}) => AuthSession(
    token: token,
    name: name ?? this.name,
    email: email,
    accountType: accountType,
    organizationStatus: organizationStatus,
    isAdmin: isAdmin,
  );
}

/// ШИНЭ: admin-д харагдах байгууллагын хүсэлт
class OrganizationRequest {
  const OrganizationRequest({
    required this.id,
    required this.userName,
    required this.userEmail,
    required this.orgName,
    required this.registryNumber,
    required this.description,
    required this.status,
    required this.createdAt,
  });

  factory OrganizationRequest.fromJson(Map<String, dynamic> data) =>
      OrganizationRequest(
        id: data['id'] as int,
        userName: (data['user_name'] as String?)?.trim() ?? '',
        userEmail: (data['user_email'] as String?)?.trim() ?? '',
        orgName: (data['org_name'] as String?)?.trim() ?? '',
        registryNumber: (data['registry_number'] as String?)?.trim() ?? '',
        description: (data['description'] as String?)?.trim() ?? '',
        status: (data['status'] as String?)?.trim() ?? orgStatusPending,
        createdAt:
            DateTime.tryParse(data['created_at'] as String? ?? '')?.toLocal() ??
            DateTime.now(),
      );

  final int id;
  final String userName, userEmail, orgName, registryNumber, description;
  final String status;
  final DateTime createdAt;
}

/// ШИНЭ: админд харагдах хэрэглэгч
class AdminUser {
  const AdminUser({
    required this.id,
    required this.name,
    required this.email,
    required this.accountType,
    required this.organizationStatus,
    required this.organizationName,
    required this.isAdmin,
    required this.emailVerified,
    required this.joinedAt,
  });

  factory AdminUser.fromJson(Map<String, dynamic> data) => AdminUser(
    id: data['id'] as int,
    name: (data['name'] as String?)?.trim() ?? '',
    email: (data['email'] as String?)?.trim() ?? '',
    accountType: (data['account_type'] as String?) ?? accountIndividual,
    organizationStatus: (data['organization_status'] as String?) ?? '',
    organizationName: (data['organization_name'] as String?)?.trim() ?? '',
    isAdmin: data['is_admin'] as bool? ?? false,
    emailVerified: data['email_verified'] as bool? ?? false,
    joinedAt: DateTime.tryParse(data['joined_at'] as String? ?? '')?.toLocal(),
  );

  final int id;
  final String name, email, accountType, organizationStatus, organizationName;
  final bool isAdmin, emailVerified;
  final DateTime? joinedAt;

  bool get isOrganization => accountType == accountOrganization;
}

/// ШИНЭ: админд харагдах үйл ажиллагаа
class AdminEvent {
  const AdminEvent({
    required this.id,
    required this.title,
    required this.organizationName,
    required this.organizerType,
    required this.location,
    required this.startsAt,
    required this.endsAt,
    required this.capacity,
    required this.participantCount,
    required this.isFinished,
  });

  factory AdminEvent.fromJson(Map<String, dynamic> data) => AdminEvent(
    id: (data['id'] as String?) ?? '',
    title: (data['title'] as String?)?.trim() ?? '',
    organizationName: (data['organization_name'] as String?)?.trim() ?? '',
    organizerType: (data['organizer_type'] as String?) ?? '',
    location: (data['location'] as String?)?.trim() ?? '',
    startsAt:
        DateTime.tryParse(data['starts_at'] as String? ?? '')?.toLocal() ??
        DateTime.now(),
    endsAt:
        DateTime.tryParse(data['ends_at'] as String? ?? '')?.toLocal() ??
        DateTime.now(),
    capacity: data['capacity'] as int? ?? 0,
    participantCount: data['participant_count'] as int? ?? 0,
    isFinished: data['is_finished'] as bool? ?? false,
  );

  final String id, title, organizationName, organizerType, location;
  final DateTime startsAt, endsAt;
  final int capacity, participantCount;
  final bool isFinished;
}

class AuthService {
  AuthService({http.Client? client, String? baseUrl})
    : _client = client ?? http.Client(),
      baseUrl = baseUrl ?? _defaultBaseUrl;

  static String get _defaultBaseUrl {
    const configured = String.fromEnvironment('API_URL');
    if (configured.isNotEmpty) return configured;
    return 'https://donation-backend-bkms.onrender.com';
  }

  final http.Client _client;
  final String baseUrl;
  static const _tokenKey = 'auth_session_token';
  static const _nameKey = 'auth_session_name';
  static const _emailKey = 'auth_session_email';
  // ШИНЭ
  static const _typeKey = 'auth_session_account_type';
  static const _orgStatusKey = 'auth_session_org_status';
  static const _adminKey = 'auth_session_is_admin';
  final SharedPreferencesAsync _preferences = SharedPreferencesAsync();
  AuthSession? currentSession;

  // ─── ШИНЭ: Supabase Auth ────────────────────────────────────────────────
  //
  // SUPABASE_URL / SUPABASE_ANON_KEY өгөгдсөн бол бүртгэл, нэвтрэлт, OTP,
  // нууц үг сэргээх, Google OAuth-ийг Supabase хариуцна. Django нь зөвхөн
  // өгөгдлийн API хэвээр үлдэж, Supabase-ийн access token-оор танина.
  // Тохируулаагүй бол бүх зүйл урьдын адил Django-гийн нэвтрэлтээр явна.

  bool get usesSupabase =>
      SupabaseConfig.isConfigured && SupabaseConfig.auth != null;

  sb.GoTrueClient get _sb => SupabaseConfig.auth!;

  /// Django руу явуулах токен. Supabase үед түүний access token (автоматаар
  /// шинэчлэгддэг), эс бөгөөс Django-гийн өөрийн токен.
  String? get _bearerToken {
    if (usesSupabase) return _sb.currentSession?.accessToken;
    return currentSession?.token;
  }

  /// Баталгаажуулалт дуусмагц илгээх байгууллагын хүсэлт.
  Map<String, dynamic>? _pendingOrganization;

  Future<void> _submitPendingOrganization() async {
    final organization = _pendingOrganization;
    if (organization == null) return;
    _pendingOrganization = null;
    try {
      await request(
        '/auth/organization-request',
        post: true,
        body: organization,
      );
    } catch (_) {
      // Хүсэлт илгээгдээгүй нь нэвтрэлтийг таслахгүй; дараа дахин илгээж болно.
    }
  }

  /// Supabase-д нэвтэрсний дараа Django-гоос профайлаа авч session үүсгэнэ.
  Future<AuthSession> _sessionFromSupabase() async {
    final token = _sb.currentSession?.accessToken;
    if (token == null) {
      throw const AuthException('Нэвтрэх хугацаа дууссан байна.');
    }

    final data = await request('/auth/me');
    final user = data['user'] as Map<String, dynamic>? ?? const {};

    final session = AuthSession(
      token: token,
      name: (user['name'] as String?)?.trim().isNotEmpty == true
          ? (user['name'] as String).trim()
          : (_sb.currentUser?.email ?? ''),
      email: (user['email'] as String?)?.trim() ??
          (_sb.currentUser?.email ?? ''),
      accountType: (user['account_type'] as String?) ?? accountIndividual,
      organizationStatus: (user['organization_status'] as String?) ?? '',
      isAdmin: user['is_admin'] as bool? ?? false,
    );

    currentSession = session;
    await _saveSession(session);
    return session;
  }

  /// Supabase-ийн алдааг аппын нэгдсэн алдаа болгоно.
  AuthException _supabaseError(Object error) {
    if (error is sb.AuthException) {
      final message = error.message.toLowerCase();
      if (message.contains('not confirmed') ||
          message.contains('not verified')) {
        return const AuthException(
          'Имэйлд ирсэн 6 оронтой кодыг оруулна уу.',
          verificationRequired: true,
        );
      }
      if (message.contains('invalid login')) {
        return const AuthException('Имэйл эсвэл нууц үг буруу байна.');
      }
      if (message.contains('already registered')) {
        return const AuthException('Энэ имэйл бүртгэлтэй байна.');
      }
      if (message.contains('expired') || message.contains('invalid')) {
        return const AuthException('Код буруу эсвэл хугацаа нь дууссан байна.');
      }
      return AuthException(error.message);
    }
    return const AuthException('Алдаа гарлаа. Дахин оролдоно уу.');
  }

  /// ШИНЭ: Google-ээр нэвтрэх (Supabase тохируулсан үед).
  Future<void> signInWithGoogle() async {
    if (!usesSupabase) {
      throw const AuthException('Google нэвтрэлт тохируулаагүй байна.');
    }
    try {
      await _sb.signInWithOAuth(
        sb.OAuthProvider.google,
        redirectTo: kIsWeb ? null : SupabaseConfig.redirectScheme,
      );
    } catch (error) {
      throw _supabaseError(error);
    }
  }

  /// ШИНЭ: нууц үг сэргээх захиа (Supabase).
  Future<void> sendPasswordReset(String email) async {
    if (!usesSupabase) {
      throw const AuthException('Энэ үйлдэл тохируулаагүй байна.');
    }
    try {
      await _sb.resetPasswordForEmail(email.trim());
    } catch (error) {
      throw _supabaseError(error);
    }
  }

  Future<void> restoreSession() async {
    // ШИНЭ: Supabase өөрөө сешнээ хадгалдаг тул түүнийг эхэлж сэргээнэ.
    if (usesSupabase && _sb.currentSession != null) {
      try {
        await _sessionFromSupabase();
        return;
      } catch (_) {
        currentSession = null;
      }
    }

    try {
      final token = await _preferences.getString(_tokenKey);
      final name = await _preferences.getString(_nameKey);
      final email = await _preferences.getString(_emailKey);
      if (token == null || token.isEmpty || name == null || email == null) {
        await _clearSavedSession();
        return;
      }
      currentSession = AuthSession(
        token: token,
        name: name,
        email: email,
        // ШИНЭ: хадгалсан төрөл байхгүй бол хувь хүн гэж үзнэ
        accountType:
            await _preferences.getString(_typeKey) ?? accountIndividual,
        organizationStatus: await _preferences.getString(_orgStatusKey) ?? '',
        isAdmin: await _preferences.getBool(_adminKey) ?? false,
      );
    } catch (_) {
      // Storage may be unavailable on a platform; leave the app usable as guest.
      currentSession = null;
    }
  }

  Future<void> _saveSession(AuthSession session) async {
    await _preferences.setString(_tokenKey, session.token);
    await _preferences.setString(_nameKey, session.name);
    await _preferences.setString(_emailKey, session.email);
    // ШИНЭ
    await _preferences.setString(_typeKey, session.accountType);
    await _preferences.setString(_orgStatusKey, session.organizationStatus);
    await _preferences.setBool(_adminKey, session.isAdmin);
  }

  Future<void> _clearSavedSession() async {
    await _preferences.remove(_tokenKey);
    await _preferences.remove(_nameKey);
    await _preferences.remove(_emailKey);
    // ШИНЭ
    await _preferences.remove(_typeKey);
    await _preferences.remove(_orgStatusKey);
    await _preferences.remove(_adminKey);
  }

  Future<void> _clearSession() async {
    currentSession = null;
    await _clearSavedSession();
  }

  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    if (!usesSupabase) {
      return _authenticate('login', {
        'email': email.trim(),
        'password': password,
      });
    }

    try {
      await _sb.signInWithPassword(email: email.trim(), password: password);
    } catch (error) {
      throw _supabaseError(error);
    }
    return _sessionFromSupabase();
  }

  /// ШИНЭ: хувь хүн эсвэл байгууллагаар бүртгүүлнэ.
  /// Байгууллагаар бүртгүүлбэл хүсэлт admin руу очиж, зөвшөөрөгдөх хүртэл
  /// хэрэглэгч хувь хүн хэвээр аппыг бүрэн ашиглана.
  Future<AuthSession> register({
    required String name,
    required String email,
    required String password,
    String accountType = accountIndividual,
    String orgName = '',
    String registryNumber = '',
    String orgDescription = '',
  }) async {
    if (!usesSupabase) {
      return _authenticate('register', {
        'name': name.trim(),
        'email': email.trim(),
        'password': password,
        'account_type': accountType,
        if (accountType == accountOrganization) ...{
          'org_name': orgName.trim(),
          'registry_number': registryNumber.trim(),
          'org_description': orgDescription.trim(),
        },
      });
    }

    // Байгууллагын мэдээллийг баталгаажсаны дараа Django руу илгээнэ.
    _pendingOrganization = accountType == accountOrganization
        ? {
            'org_name': orgName.trim(),
            'registry_number': registryNumber.trim(),
            'org_description': orgDescription.trim(),
          }
        : null;

    final sb.AuthResponse result;
    try {
      result = await _sb.signUp(
        email: email.trim(),
        password: password,
        data: {'name': name.trim()},
      );
    } catch (error) {
      _pendingOrganization = null;
      throw _supabaseError(error);
    }

    // Имэйл баталгаажуулалт асаалттай бол session хоосон ирнэ.
    if (result.session == null) {
      throw const AuthException(
        'Имэйлд ирсэн 6 оронтой кодыг оруулна уу.',
        verificationRequired: true,
      );
    }

    await _submitPendingOrganization();
    return _sessionFromSupabase();
  }

  Future<AuthSession> verifyEmail({
    required String email,
    required String code,
  }) async {
    if (!usesSupabase) {
      return _authenticate('verify-email', {
        'email': email.trim(),
        'code': code.trim(),
      });
    }

    try {
      await _sb.verifyOTP(
        email: email.trim(),
        token: code.trim(),
        type: sb.OtpType.email,
      );
    } catch (error) {
      throw _supabaseError(error);
    }

    await _submitPendingOrganization();
    return _sessionFromSupabase();
  }

  Future<void> resendVerification({
    required String email,
    required String password,
  }) async {
    // ШИНЭ: Supabase дээр кодыг дахин илгээнэ (нууц үг шаардахгүй).
    if (usesSupabase) {
      try {
        await _sb.resend(type: sb.OtpType.signup, email: email.trim());
      } catch (error) {
        throw _supabaseError(error);
      }
      return;
    }

    final response = await _post(
      '/auth/resend-verification',
      body: {'email': email.trim(), 'password': password},
    );
    try {
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (response.statusCode != 200) {
        throw AuthException(
          data['message'] as String? ?? 'Код илгээж чадсангүй.',
        );
      }
    } on AuthException {
      rethrow;
    } catch (_) {
      throw const AuthException('Серверийн хариуг уншиж чадсангүй.');
    }
  }

  Future<AuthSession> _authenticate(
    String action,
    Map<String, String> body,
  ) async {
    final response = await _post('/auth/$action', body: body);
    try {
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (data['verification_required'] == true) {
        throw AuthException(
          data['message'] as String? ?? 'Имэйлээ баталгаажуулна уу.',
          verificationRequired: true,
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw AuthException(
          data['message'] as String? ?? 'Алдаа гарлаа. Дахин оролдоно уу.',
        );
      }
      final user = data['user'] as Map<String, dynamic>;
      final session = AuthSession(
        token: data['token'] as String,
        name: user['name'] as String,
        email: user['email'] as String,
        // ШИНЭ: хуучин сервер эдгээрийг буцаахгүй бол хувь хүн гэж үзнэ
        accountType: (user['account_type'] as String?) ?? accountIndividual,
        organizationStatus: (user['organization_status'] as String?) ?? '',
        isAdmin: user['is_admin'] as bool? ?? false,
      );
      currentSession = session;
      await _saveSession(session);
      return session;
    } on AuthException {
      rethrow;
    } catch (_) {
      throw const AuthException(
        'Серверийн хариуг уншиж чадсангүй. Дахин оролдоно уу.',
      );
    }
  }

  /// ШИНЭ: /auth/me-ээс ирсэн мэдээллээр session-аа шинэчилнэ.
  ///
  /// Админ байгууллагын хүсэлтийг зөвшөөрсний дараа хэрэглэгч дахин
  /// нэвтрэхгүйгээр шинэ төрлөө авахад ашиглана.
  Future<AuthSession?> applyUserData(Map<String, dynamic> user) async {
    final session = currentSession;
    if (session == null) return null;

    final updated = AuthSession(
      token: session.token,
      name: (user['name'] as String?)?.trim().isNotEmpty == true
          ? (user['name'] as String).trim()
          : session.name,
      email: (user['email'] as String?)?.trim().isNotEmpty == true
          ? (user['email'] as String).trim()
          : session.email,
      accountType: (user['account_type'] as String?) ?? session.accountType,
      organizationStatus:
          (user['organization_status'] as String?) ??
          session.organizationStatus,
      isAdmin: user['is_admin'] as bool? ?? session.isAdmin,
    );

    currentSession = updated;
    await _saveSession(updated);
    return updated;
  }

  Future<void> logout(String token) async {
    // ШИНЭ: Supabase дээрх сешнийг хаана.
    if (usesSupabase) {
      try {
        await _sb.signOut();
      } catch (_) {
        // Сүлжээгүй байсан ч локал сешнээ цэвэрлэнэ.
      }
      await _clearSession();
      return;
    }

    final response = await _post('/auth/logout', token: token);
    if (response.statusCode != 200) {
      throw const AuthException('Гарч чадсангүй. Дахин оролдоно уу.');
    }
    await _clearSession();
  }

  /// ШИНЭ: нэвтэрсэн хэрэглэгч өөрийн профайлаа засна.
  /// Зөвхөн өгсөн талбарууд шинэчлэгдэнэ.
  Future<Map<String, dynamic>> updateProfile({
    String? name,
    String? phone,
    String? birthDate,
  }) async {
    final body = <String, dynamic>{
      if (name != null) 'name': name.trim(),
      if (phone != null) 'phone': phone.trim(),
      if (birthDate != null) 'birth_date': birthDate.trim(),
    };
    if (body.isEmpty) {
      throw const AuthException('Өөрчлөх мэдээлэл алга байна.');
    }
    final data = await request('/auth/profile', body: body, post: true);
    final user = data['user'];
    if (user is Map<String, dynamic>) {
      final updatedName = (user['name'] as String?)?.trim();
      final session = currentSession;
      if (session != null && updatedName != null && updatedName.isNotEmpty) {
        // ШИНЭ: copyWith ашиглаж бүртгэлийн төрөл, admin эрхийг хэвээр үлдээнэ
        currentSession = session.copyWith(name: updatedName);
        await _saveSession(currentSession!);
      }
      return user;
    }
    return <String, dynamic>{};
  }

  /// ШИНЭ: admin — байгууллагын хүсэлтүүдийг татна.
  /// [status] нь 'pending', 'approved', 'rejected' эсвэл 'all'.
  Future<List<OrganizationRequest>> organizationRequests({
    String status = orgStatusPending,
  }) async {
    final data = await request(
      '/admin-api/organization-requests?status=$status',
    );
    final items = data['requests'];
    if (items is! List) return const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(OrganizationRequest.fromJson)
        .toList();
  }

  /// ШИНЭ: admin — хүсэлтийг зөвшөөрөх эсвэл татгалзах.
  Future<void> reviewOrganizationRequest({
    required int requestId,
    required bool approve,
    String note = '',
  }) async {
    await request(
      '/admin-api/organization-requests/review',
      post: true,
      body: {'request_id': requestId, 'approve': approve, 'note': note.trim()},
    );
  }

  /// ШИНЭ: admin — хэрэглэгчдийн жагсаалт.
  /// [type] нь 'all', 'individual' эсвэл 'organization'.
  Future<List<AdminUser>> adminUsers({String type = 'all'}) async {
    final data = await request('/admin-api/users?type=$type');
    final items = data['users'];
    if (items is! List) return const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(AdminUser.fromJson)
        .toList();
  }

  /// ШИНЭ: admin — үйл ажиллагааны жагсаалт.
  /// [state] нь 'all', 'active' (дуусаагүй) эсвэл 'finished' (дууссан).
  Future<List<AdminEvent>> adminEvents({String state = 'all'}) async {
    final data = await request('/admin-api/events?state=$state');
    final items = data['events'];
    if (items is! List) return const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(AdminEvent.fromJson)
        .toList();
  }

  Future<Map<String, dynamic>> request(
    String path, {
    Map<String, dynamic>? body,
    bool post = false,
  }) async {
    final response = await _send(
      path,
      body: body,
      token: _bearerToken,
      post: post,
    );
    try {
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401) await _clearSession();
        final errors = data['errors'];
        final details = errors is Map
            ? errors.values
                  .expand((value) => value is List ? value : [value])
                  .join('\n')
            : '';
        throw AuthException(
          details.isNotEmpty
              ? details
              : data['message'] as String? ?? 'Алдаа гарлаа.',
          statusCode: response.statusCode,
        );
      }
      return data;
    } on AuthException {
      rethrow;
    } catch (_) {
      throw const AuthException(
        'Серверийн хариуг уншиж чадсангүй. Дахин оролдоно уу.',
      );
    }
  }

  Future<http.Response> _post(
    String path, {
    Map<String, String>? body,
    String? token,
  }) => _send(path, body: body, token: token, post: true);

  Future<http.Response> _send(
    String path, {
    Map<String, dynamic>? body,
    String? token,
    bool post = false,
  }) async {
    try {
      final uri = Uri.parse('${baseUrl.replaceAll(RegExp(r'/$'), '')}$path');
      final headers = {
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };
      return await (post
              ? _client.post(
                  uri,
                  headers: headers,
                  body: jsonEncode(body ?? {}),
                )
              : _client.get(uri, headers: headers))
          .timeout(const Duration(seconds: 90));
    } on TimeoutException {
      throw const AuthException(
        'Холболтын хугацаа дууслаа. Дахин оролдоно уу.',
      );
    } catch (_) {
      throw const AuthException(
        'Сервертэй холбогдож чадсангүй. Дахин оролдоно уу.',
      );
    }
  }

  void close() => _client.close();
}
