import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:convert';
import 'dart:async';

import '../services/event_service.dart';
import '../services/bank3_service.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';

/// ШИНЭ: Хандивын төлбөрийн нэхэмжлэл бэлтгэх доод хуудас.
///
/// Хэрэглэгч "Хандив өргөх" дарахад нээгдэнэ:
///   1-р алхам — гүйлгээний дүн, гүйлгээний утгыг бөглөнө
///   2-р алхам — бэлэн болсон нэхэмжлэлийг харуулж, хуулах боломжтой
Future<void> showDonationInvoiceSheet(
  BuildContext context, {
  required EventRecord event,
  required AuthService authService,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => DonationInvoiceSheet(
      event: event,
      authService: authService,
    ),
  );
}

class DonationInvoiceSheet extends StatefulWidget {
  const DonationInvoiceSheet({
    super.key,
    required this.event,
    required this.authService,
  });

  final EventRecord event;
  final AuthService authService;

  @override
  State<DonationInvoiceSheet> createState() => _DonationInvoiceSheetState();
}

class _DonationInvoiceSheetState extends State<DonationInvoiceSheet> {
  static const _quickAmounts = <int>[5000, 10000, 20000, 50000, 100000];

  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _purposeController = TextEditingController();
  final _bankEmailController = TextEditingController();
  final _bankPasswordController = TextEditingController();

  // Нэхэмжлэл бэлэн болсон эсэх (2-р алхам)
  DonationInvoice? _invoice;
  Bank3Qr? _qr;
  bool _creatingQr = false;
  bool _paymentConfirmed = false;

  @override
  void initState() {
    super.initState();
    // Гүйлгээний утгыг үйл ажиллагааны нэрээр урьдчилж бөглөнө
    _purposeController.text = _defaultPurpose(widget.event);
  }

  @override
  void dispose() {
    _amountController.dispose();
    _purposeController.dispose();
    _bankEmailController.dispose();
    _bankPasswordController.dispose();
    super.dispose();
  }

  static String _defaultPurpose(EventRecord event) {
    final title = event.title.trim();
    final text = title.isEmpty ? 'Хандив' : 'Хандив - $title';
    // Банкны гүйлгээний утга ихэвчлэн 50 тэмдэгтээр хязгаарлагддаг
    return text.length <= 50 ? text : text.substring(0, 50).trim();
  }

  int get _amount => parseAmount(_amountController.text);

  Future<void> _prepare() async {
    FocusScope.of(context).unfocus();

    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() => _creatingQr = true);
    try {
      final qrRequest = Bank3Service(widget.authService).createQr(
        email: _bankEmailController.text,
        password: _bankPasswordController.text,
        amount: _amount,
        description: _purposeController.text.trim(),
      );
      _bankPasswordController.clear();
      final qr = await qrRequest;
      if (!mounted) return;
      setState(() {
        _qr = qr;
        _creatingQr = false;
      });
      unawaited(_watchPayment(qr.invoiceId));
    } on Bank3Exception catch (error) {
      _bankPasswordController.clear();
      if (!mounted) return;
      setState(() => _creatingQr = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message)),
      );
    } on AuthException catch (error) {
      _bankPasswordController.clear();
      if (!mounted) return;
      setState(() => _creatingQr = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message)),
      );
    } catch (_) {
      _bankPasswordController.clear();
      if (!mounted) return;
      setState(() => _creatingQr = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bank3 сервертэй холбогдож чадсангүй.')),
      );
    }
  }

  Future<void> _watchPayment(String invoiceId) async {
    final bank3 = Bank3Service(widget.authService);
    final deadline = DateTime.now().add(const Duration(minutes: 30));
    while (mounted && !_paymentConfirmed && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(seconds: 3));
      if (!mounted || _paymentConfirmed) return;
      try {
        if (await bank3.isPaid(invoiceId)) {
          if (!mounted) return;
          setState(() => _paymentConfirmed = true);
          await _showPaymentSuccess();
          return;
        }
      } on AuthException catch (error) {
        if (error.statusCode == 401 || error.statusCode == 410) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(error.message)),
          );
          return;
        }
      } catch (_) {
        // Түр зуурын сүлжээний алдаанд дараагийн poll дээр дахин оролдоно.
      }
    }
    if (mounted && !_paymentConfirmed) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Нэхэмжлэлийн хугацаа дууслаа. Шинэ QR үүсгэнэ үү.')),
      );
    }
  }

  Future<void> _showPaymentSuccess() async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.check_circle_rounded, color: brandAquaDeep, size: 52),
        title: const Text('Төлбөр амжилттай орлоо'),
        content: const Text('Таны хандив амжилттай бүртгэгдлээ.'),
        actions: [
          FilledButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              Navigator.of(context).pop();
            },
            child: const Text('Хандивын хуудас руу буцах'),
          ),
        ],
      ),
    );
  }

  void _backToForm() => setState(() => _invoice = null);

  Future<void> _copy(String text, String message) async {
    await Clipboard.setData(ClipboardData(text: text));

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(behavior: SnackBarBehavior.floating, content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final maxHeight = MediaQuery.of(context).size.height * 0.9;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 44,
                      height: 4,
                      decoration: BoxDecoration(
                        color: const Color(0xFFDDF4F8),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: brandAquaSoft,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(
                          Icons.receipt_long_rounded,
                          color: brandAquaDeep,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Төлбөрийн нэхэмжлэл',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: brandInk,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _qr == null
                                  ? 'Гүйлгээний мэдээллээ бөглөнө үү'
                                  : 'Нэхэмжлэл бэлэн боллоо',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: brandInkSoft,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Хаах',
                        icon: const Icon(Icons.close_rounded),
                        color: brandInkSoft,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  if (_qr != null) _buildQr() else _buildForm(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ─── 1-р алхам: гүйлгээний дүн / утга ────────────────────────────────────
  Widget _buildForm() {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _FieldLabel(
            icon: Icons.payments_outlined,
            text: 'Гүйлгээний дүн',
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _amountController,
            keyboardType: TextInputType.number,
            inputFormatters: [ThousandsInputFormatter()],
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: brandInk,
            ),
            decoration: _inputDecoration(
              hint: '0',
              suffix: const Padding(
                padding: EdgeInsets.only(right: 16),
                child: Text(
                  '₮',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: brandAquaDeep,
                  ),
                ),
              ),
            ),
            validator: (_) {
              final value = _amount;
              if (value <= 0) return 'Гүйлгээний дүнгээ оруулна уу.';
              if (value < 100) return 'Хамгийн багадаа 100₮ байна.';
              return null;
            },
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final amount in _quickAmounts)
                _AmountChip(
                  label: '${formatAmount(amount)}₮',
                  selected: _amount == amount,
                  onTap: () {
                    setState(() {
                      _amountController.text = formatAmount(amount);
                      _amountController.selection =
                          TextSelection.collapsed(
                            offset: _amountController.text.length,
                          );
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: 22),
          const _FieldLabel(
            icon: Icons.notes_rounded,
            text: 'Гүйлгээний утга',
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _purposeController,
            maxLength: 50,
            textCapitalization: TextCapitalization.sentences,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: brandInk,
            ),
            decoration: _inputDecoration(
              hint: 'Жишээ: Хандив - Мод тарих аян',
            ),
            validator: (value) {
              if ((value ?? '').trim().isEmpty) {
                return 'Гүйлгээний утгаа оруулна уу.';
              }
              return null;
            },
          ),
          const SizedBox(height: 6),
          const Text(
            'Гүйлгээний утгыг яг хэвээр нь бичиж шилжүүлснээр хандив тань '
            'зөв бүртгэгдэнэ.',
            style: TextStyle(fontSize: 12.5, color: brandInkSoft, height: 1.5),
          ),
          const SizedBox(height: 18),
          const _FieldLabel(
            icon: Icons.account_balance_rounded,
            text: 'Bank3 нэвтрэх мэдээлэл',
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _bankEmailController,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.username],
            decoration: _inputDecoration(hint: 'Bank3 имэйл'),
            validator: (value) => (value ?? '').trim().contains('@')
                ? null
                : 'Bank3 имэйлээ зөв оруулна уу.',
          ),
          const SizedBox(height: 10),
          TextFormField(
            controller: _bankPasswordController,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            decoration: _inputDecoration(hint: 'Bank3 нууц үг'),
            validator: (value) => (value ?? '').isNotEmpty
                ? null
                : 'Bank3 нууц үгээ оруулна уу.',
          ),
          const SizedBox(height: 8),
          const Text(
            'Нууц үгийг Bank3 руу SHA-256 хэлбэрээр илгээнэ. Аппд хадгалахгүй.',
            style: TextStyle(fontSize: 12, color: brandInkSoft, height: 1.4),
          ),
          const SizedBox(height: 20),
          BrandGradientButton(
            onPressed: _creatingQr ? null : _prepare,
            icon: _creatingQr
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.qr_code_rounded),
            label: 'Нэхэмжлэл бэлтгэх',
          ),
        ],
      ),
    );
  }

  Widget _buildQr() {
    final qr = _qr!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const Text(
          'QR нэхэмжлэл бэлэн боллоо',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: brandInk),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: brandBorder),
          ),
          child: Image.memory(
            base64Decode(qr.imageBase64),
            width: 240,
            height: 240,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const SizedBox(
              width: 240,
              height: 240,
              child: Center(child: Text('QR зургийг уншиж чадсангүй.')),
            ),
          ),
        ),
        const SizedBox(height: 12),
        SelectableText(qr.text, textAlign: TextAlign.center),
        const SizedBox(height: 12),
        const Text(
          'Төлбөрийг 3 секунд тутам шалгана. Төлсний дараа автоматаар мэдэгдэнэ.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: brandInkSoft, height: 1.4),
        ),
        const SizedBox(height: 16),
        BrandGradientButton(
          onPressed: () => _copy(qr.text, 'QR утгыг хууллаа.'),
          icon: const Icon(Icons.copy_rounded),
          label: 'QR утгыг хуулах',
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: () => setState(() {
            _qr = null;
            _bankPasswordController.clear();
          }),
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Шинэ QR үүсгэх'),
        ),
      ],
    );
  }

  InputDecoration _inputDecoration({required String hint, Widget? suffix}) {
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: color),
    );

    return InputDecoration(
      hintText: hint,
      counterText: '',
      filled: true,
      fillColor: brandSurface,
      suffixIcon: suffix,
      suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      hintStyle: const TextStyle(
        color: Color(0xFFA9C7CF),
        fontWeight: FontWeight.w600,
      ),
      border: border(brandBorder),
      enabledBorder: border(brandBorder),
      focusedBorder: border(brandAquaDeep),
      errorBorder: border(brandDanger),
      focusedErrorBorder: border(brandDanger),
    );
  }

  // ─── 2-р алхам: бэлэн болсон нэхэмжлэл ───────────────────────────────────
  Widget _buildInvoice() {
    final invoice = _invoice!;
    final event = widget.event;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: brandSurface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: brandBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Нэхэмжлэл №${invoice.number}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: brandInkSoft,
                      ),
                    ),
                  ),
                  Text(
                    invoice.dateLabel,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: brandInkSoft,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Text(
                'Нийт төлөх дүн',
                style: TextStyle(fontSize: 12.5, color: brandInkSoft),
              ),
              const SizedBox(height: 4),
              Text(
                '${formatAmount(invoice.amount)}₮',
                style: const TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  color: brandAquaDeep,
                ),
              ),
              const SizedBox(height: 16),
              const Divider(color: brandBorder, height: 1),
              const SizedBox(height: 6),
              _InvoiceRow(
                label: 'Хүлээн авагч',
                value: event.bankHolder.isNotEmpty
                    ? event.bankHolder
                    : event.organization,
              ),
              if (event.bankName.isNotEmpty)
                _InvoiceRow(label: 'Банк', value: event.bankName),
              _InvoiceRow(
                label: 'Дансны дугаар',
                value: event.bankAccount,
                emphasize: true,
                onCopy: () => _copy(
                  event.bankAccount,
                  'Дансны дугаарыг хууллаа.',
                ),
              ),
              _InvoiceRow(
                label: 'Гүйлгээний дүн',
                value: '${formatAmount(invoice.amount)}₮',
                onCopy: () => _copy(
                  '${invoice.amount}',
                  'Гүйлгээний дүнг хууллаа.',
                ),
              ),
              _InvoiceRow(
                label: 'Гүйлгээний утга',
                value: invoice.purpose,
                emphasize: true,
                onCopy: () => _copy(
                  invoice.purpose,
                  'Гүйлгээний утгыг хууллаа.',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        BrandGradientButton(
          onPressed: () => _copy(
            invoice.asText(),
            'Нэхэмжлэлийг бүтэн хууллаа.',
          ),
          icon: const Icon(Icons.copy_all_rounded),
          label: 'Нэхэмжлэлийг хуулах',
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 50,
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _backToForm,
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Дүн, утгыг засах'),
            style: OutlinedButton.styleFrom(
              foregroundColor: brandAquaDeep,
              side: const BorderSide(color: brandAquaDeep),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            Icon(Icons.info_outline_rounded, size: 17, color: brandInkSoft),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Банкны аппликейшн дээрээ дээрх данс руу заасан дүнгээр, '
                'гүйлгээний утгыг хэвээр нь бичиж шилжүүлнэ үү.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: brandInkSoft,
                  height: 1.5,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Бэлтгэсэн нэхэмжлэлийн өгөгдөл.
class DonationInvoice {
  DonationInvoice({
    required this.event,
    required this.amount,
    required this.purpose,
    required this.createdAt,
  });

  final EventRecord event;
  final int amount;
  final String purpose;
  final DateTime createdAt;

  /// Нэхэмжлэлийн дугаар: үйл ажиллагааны дугаар + огноо, цагаас үүснэ.
  String get number {
    final digits = event.id.replaceAll(RegExp(r'\D'), '');
    final tail = digits.isEmpty
        ? event.id.toUpperCase().padLeft(4, '0')
        : digits;
    final suffix = tail.length <= 4
        ? tail.padLeft(4, '0')
        : tail.substring(tail.length - 4);

    final stamp =
        '${_two(createdAt.month)}${_two(createdAt.day)}'
        '${_two(createdAt.hour)}${_two(createdAt.minute)}';

    return '$suffix-$stamp';
  }

  String get dateLabel =>
      '${createdAt.year}.${_two(createdAt.month)}.${_two(createdAt.day)} '
      '${_two(createdAt.hour)}:${_two(createdAt.minute)}';

  /// Хуулахад зориулсан бүтэн текст.
  String asText() {
    final holder = event.bankHolder.isNotEmpty
        ? event.bankHolder
        : event.organization;

    final lines = <String>[
      'ТӨЛБӨРИЙН НЭХЭМЖЛЭЛ №$number',
      'Огноо: $dateLabel',
      'Үйл ажиллагаа: ${event.title}',
      'Хүлээн авагч: $holder',
      if (event.bankName.isNotEmpty) 'Банк: ${event.bankName}',
      'Дансны дугаар: ${event.bankAccount}',
      'Гүйлгээний дүн: ${formatAmount(amount)}₮',
      'Гүйлгээний утга: $purpose',
    ];

    return lines.join('\n');
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
}

/// 1000000 → "1,000,000"
String formatAmount(int value) {
  final digits = value.toString();
  final buffer = StringBuffer();

  for (var i = 0; i < digits.length; i++) {
    final remaining = digits.length - i;
    buffer.write(digits[i]);
    if (remaining > 1 && remaining % 3 == 1) buffer.write(',');
  }

  return buffer.toString();
}

/// "1,000,000₮" → 1000000
int parseAmount(String text) =>
    int.tryParse(text.replaceAll(RegExp(r'\D'), '')) ?? 0;

/// Бичиж байх үед мянгатын таслалыг автоматаар тавина.
class ThousandsInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');

    if (digits.isEmpty) return const TextEditingValue();

    // Хэт том дүн оруулахаас сэргийлнэ (999,999,999₮)
    final capped = digits.length > 9 ? digits.substring(0, 9) : digits;
    final formatted = formatAmount(int.parse(capped));

    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: brandAquaDeep),
        const SizedBox(width: 8),
        Text(
          text,
          style: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w800,
            color: brandInk,
          ),
        ),
      ],
    );
  }
}

class _AmountChip extends StatelessWidget {
  const _AmountChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? brandAquaDeep : brandAquaSoft,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: selected ? Colors.white : brandInk,
            ),
          ),
        ),
      ),
    );
  }
}

class _InvoiceRow extends StatelessWidget {
  const _InvoiceRow({
    required this.label,
    required this.value,
    this.emphasize = false,
    this.onCopy,
  });

  final String label;
  final String value;
  final bool emphasize;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12.5, color: brandInkSoft),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontSize: emphasize ? 15.5 : 14,
                fontWeight: emphasize ? FontWeight.w800 : FontWeight.w600,
                color: brandInk,
                letterSpacing: emphasize ? 0.4 : 0,
                height: 1.4,
              ),
            ),
          ),
          if (onCopy != null)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onCopy,
              child: const Padding(
                padding: EdgeInsets.all(5),
                child: Icon(
                  Icons.copy_rounded,
                  size: 17,
                  color: brandAquaDeep,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
