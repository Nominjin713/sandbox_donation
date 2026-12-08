import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'auth_service.dart';

class Bank3Qr {
  const Bank3Qr({
    required this.imageBase64,
    required this.text,
    required this.invoiceId,
  });

  final String imageBase64;
  final String text;
  final String invoiceId;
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
    final invoiceId = result['invoice_id']?.toString();
    if (image == null || image.isEmpty || text == null || invoiceId == null) {
      throw const Bank3Exception('Bank3 QR мэдээлэл буруу байна.');
    }
    return Bank3Qr(imageBase64: image, text: text, invoiceId: invoiceId);
  }

  Future<bool> isPaid(String invoiceId) async {
    final result = await authService.request(
      '/payments/bank3/qr/status',
      post: true,
      body: {'invoice_id': invoiceId},
    );
    final paid = result['is_paid'];
    if (paid is! bool) {
      throw const Bank3Exception('Төлбөрийн төлөвийг уншиж чадсангүй.');
    }
    return paid;
  }
}

class Bank3Exception implements Exception {
  const Bank3Exception(this.message);
  final String message;

  @override
  String toString() => message;
}
