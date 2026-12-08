import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

class Bank3Qr {
  const Bank3Qr({required this.imageBase64, required this.text});

  final String imageBase64;
  final String text;
}

class Bank3Service {
  static final _baseUri = Uri.parse('https://tusul-bank.onrender.com');

  Future<Bank3Qr> createQr({
    required String email,
    required String password,
    required int amount,
    required String description,
  }) async {
    final login = await _post('/api/login/', {
      'action': 'login',
      'email': email.trim(),
      'passwordhash': sha256.convert(utf8.encode(password)).toString(),
    });
    final account = _firstData(login, 'Bank3 нэвтрэх мэдээлэл буруу байна.');
    final accountId = account['account_id'];
    final sessionToken = account['session_token']?.toString();
    if (accountId == null || sessionToken == null || sessionToken.isEmpty) {
      throw const Bank3Exception('Bank3 нэвтрэх мэдээлэл дутуу байна.');
    }

    final accountResult = await _post(
      '/api/account/',
      {'action': 'getAccountNumber', 'account_id': accountId},
      sessionToken: sessionToken,
    );
    final accountData = _firstData(
      accountResult,
      'Bank3 дансны мэдээлэл авахад алдаа гарлаа.',
    );
    final accountToken = accountData['account_token']?.toString();
    if (accountToken == null || accountToken.isEmpty) {
      throw const Bank3Exception('Bank3 дансны токен олдсонгүй.');
    }

    final qrResult = await _post(
      '/api/qr/',
      {
        'action': 'createQR',
        'account_id': accountId,
        'account_token': accountToken,
        'amount': '${amount.toStringAsFixed(2)}',
        'description': description,
      },
      sessionToken: sessionToken,
    );
    final qr = _firstData(qrResult, 'QR нэхэмжлэл үүсгэж чадсангүй.');
    final image = qr['qr_image']?.toString();
    final text = qr['qrtext']?.toString();
    if (image == null || image.isEmpty || text == null) {
      throw const Bank3Exception('Bank3 QR мэдээлэл буруу байна.');
    }
    return Bank3Qr(imageBase64: image, text: text);
  }

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body, {
    String? sessionToken,
  }) async {
    final response = await http.post(
      _baseUri.resolve(path),
      headers: {
        'Content-Type': 'application/json',
        if (sessionToken != null) 'Authorization': 'Bearer $sessionToken',
      },
      body: jsonEncode(body),
    );
    final decoded = jsonDecode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300 ||
        decoded is! Map<String, dynamic> ||
        (decoded['resultCode'] != null && decoded['resultCode'] != 200)) {
      throw Bank3Exception(_apiError(decoded));
    }
    return decoded;
  }

  Map<String, dynamic> _firstData(Map<String, dynamic> response, String fallback) {
    final data = response['data'];
    if (data is List && data.isNotEmpty && data.first is Map<String, dynamic>) {
      return data.first as Map<String, dynamic>;
    }
    throw Bank3Exception(_apiError(response, fallback));
  }

  String _apiError(Object? value, [String fallback = 'Bank3 хүсэлт амжилтгүй боллоо.']) {
    if (value is Map) {
      final message = value['message'] ?? value['error'] ?? value['resultMessage'];
      if (message is String && message.isNotEmpty) return message;
    }
    return fallback;
  }
}

class Bank3Exception implements Exception {
  const Bank3Exception(this.message);
  final String message;

  @override
  String toString() => message;
}
