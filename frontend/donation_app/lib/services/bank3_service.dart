import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'auth_service.dart';

class Bank3Qr {
  const Bank3Qr({required this.imageBase64, required this.text});

  final String imageBase64;
  final String text;
}

class Bank3Service {
  Bank3Service(this.authService);

  final AuthService authService;

  Future<Bank3Qr> createQr({
    required String email,
    required String password,
    required int amount,
    required String description,
  }) async {
    final result = await authService.request(
      '/payments/bank3/qr',
      post: true,
      body: {
        'email': email.trim(),
        'passwordhash': sha256.convert(utf8.encode(password)).toString(),
        'amount': amount.toStringAsFixed(2),
        'description': description,
      },
    );
    final image = result['qr_image']?.toString();
    final text = result['qrtext']?.toString();
    if (image == null || image.isEmpty || text == null) {
      throw const Bank3Exception('Bank3 QR мэдээлэл буруу байна.');
    }
    return Bank3Qr(imageBase64: image, text: text);
  }
}

class Bank3Exception implements Exception {
  const Bank3Exception(this.message);
  final String message;

  @override
  String toString() => message;
}
