import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../theme/app_theme.dart';

/// ШИНЭ: Админ — байгууллагаар бүртгүүлэх хүсэлтүүдийг хянах хэсэг.
///
/// Зөвшөөрвөл тухайн хэрэглэгч байгууллага болж, баталгаат шар тэмдэгтэй
/// болно. Татгалзвал хувь хүн хэвээр үлдэнэ.
class AdminRequestsView extends StatefulWidget {
  const AdminRequestsView({super.key, required this.authService});

  final AuthService authService;

  @override
  State<AdminRequestsView> createState() => _AdminRequestsViewState();
}

class _AdminRequestsViewState extends State<AdminRequestsView> {
  static const _tabs = <_StatusTab>[
    _StatusTab(status: orgStatusPending, label: 'Хүлээгдэж буй'),
    _StatusTab(status: orgStatusApproved, label: 'Зөвшөөрсөн'),
    _StatusTab(status: orgStatusRejected, label: 'Татгалзсан'),
  ];

  String _status = orgStatusPending;
  List<OrganizationRequest> _requests = const [];
  bool _loading = true;
  int? _busyId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final items = await widget.authService.organizationRequests(
        status: _status,
      );
      if (mounted) setState(() => _requests = items);
    } on AuthException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Хүсэлтүүдийг татаж чадсангүй.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _review(OrganizationRequest item, bool approve) async {
    final note = await _askNote(item, approve);
    if (note == null || !mounted) return;

    setState(() => _busyId = item.id);

    try {
      await widget.authService.reviewOrganizationRequest(
        requestId: item.id,
        approve: approve,
        note: note,
      );

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            approve
                ? '${item.orgName} байгууллага болж зөвшөөрөгдлөө.'
                : '${item.orgName}-н хүсэлтээс татгалзлаа.',
          ),
        ),
      );

      await _load();
    } on AuthException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  /// Шийдвэрийг баталгаажуулж, нэмэлт тайлбар авна.
  Future<String?> _askNote(OrganizationRequest item, bool approve) {
    final controller = TextEditingController();

    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(approve ? 'Зөвшөөрөх үү?' : 'Татгалзах уу?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              approve
                  ? '“${item.orgName}” байгууллага болж, баталгаат тэмдэгтэй '
                        'болно.'
                  : '“${item.orgName}”-н хүсэлтээс татгалзана. Хэрэглэгч хувь '
                        'хүн хэвээр үлдэнэ.',
              style: const TextStyle(fontSize: 14, height: 1.5),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              maxLines: 2,
              maxLength: 2000,
              decoration: InputDecoration(
                hintText: 'Тайлбар (заавал биш)',
                counterText: '',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Болих'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: approve ? brandAquaDeep : brandDanger,
            ),
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text(approve ? 'Зөвшөөрөх' : 'Татгалзах'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          child: Row(
            children: [
              for (final tab in _tabs) ...[
                Expanded(
                  child: AdminFilterButton(
                    label: tab.label,
                    selected: _status == tab.status,
                    onTap: _loading
                        ? null
                        : () {
                            setState(() => _status = tab.status);
                            _load();
                          },
                  ),
                ),
                if (tab != _tabs.last) const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        Expanded(child: _buildBody()),
      ],
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return AdminMessage(
        icon: Icons.error_outline_rounded,
        text: _error!,
        action: TextButton(onPressed: _load, child: const Text('Дахин оролдох')),
      );
    }

    if (_requests.isEmpty) {
      return const AdminMessage(
        icon: Icons.inbox_rounded,
        text: 'Энэ төлөвт хүсэлт алга байна.',
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: _requests.length,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (_, index) {
          final item = _requests[index];
          return _RequestCard(
            request: item,
            busy: _busyId == item.id,
            onApprove: item.status == orgStatusPending
                ? () => _review(item, true)
                : null,
            onReject: item.status == orgStatusPending
                ? () => _review(item, false)
                : null,
          );
        },
      ),
    );
  }
}

class _StatusTab {
  const _StatusTab({required this.status, required this.label});

  final String status;
  final String label;
}

class AdminFilterButton extends StatelessWidget {
  const AdminFilterButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? brandAquaDeep : brandAquaSoft,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: selected ? Colors.white : brandInk,
            ),
          ),
        ),
      ),
    );
  }
}

class _RequestCard extends StatelessWidget {
  const _RequestCard({
    required this.request,
    required this.busy,
    required this.onApprove,
    required this.onReject,
  });

  final OrganizationRequest request;
  final bool busy;
  final VoidCallback? onApprove;
  final VoidCallback? onReject;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: brandBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  request.orgName,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: brandInk,
                  ),
                ),
              ),
              _StatusChip(status: request.status),
            ],
          ),
          const SizedBox(height: 12),
          _Row(
            icon: Icons.badge_outlined,
            label: 'Бүртгэлийн дугаар',
            value: request.registryNumber,
          ),
          _Row(
            icon: Icons.person_outline_rounded,
            label: 'Хүсэлт гаргасан',
            value: '${request.userName} · ${request.userEmail}',
          ),
          _Row(
            icon: Icons.schedule_rounded,
            label: 'Огноо',
            value:
                '${request.createdAt.year}.'
                '${request.createdAt.month.toString().padLeft(2, '0')}.'
                '${request.createdAt.day.toString().padLeft(2, '0')}',
          ),
          if (request.description.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: brandSurface,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                request.description,
                style: const TextStyle(
                  fontSize: 13.5,
                  height: 1.6,
                  color: Color(0xFF3E6A75),
                ),
              ),
            ),
          ],
          if (onApprove != null || onReject != null) ...[
            const SizedBox(height: 16),
            if (busy)
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  ),
                ),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onReject,
                      icon: const Icon(Icons.close_rounded, size: 19),
                      label: const Text('Татгалзах'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        foregroundColor: brandDanger,
                        side: const BorderSide(color: brandDanger),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(13),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: onApprove,
                      icon: const Icon(Icons.check_rounded, size: 19),
                      label: const Text('Зөвшөөрөх'),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        backgroundColor: brandAquaDeep,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(13),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      orgStatusApproved => ('Зөвшөөрсөн', brandAquaDeep),
      orgStatusRejected => ('Татгалзсан', brandDanger),
      _ => ('Хүлээгдэж буй', brandYellowDeep),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.label, required this.value});

  final IconData icon;
  final String label, value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 17, color: brandInkSoft),
          const SizedBox(width: 10),
          SizedBox(
            width: 118,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: brandInkSoft),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: brandInk,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AdminMessage extends StatelessWidget {
  const AdminMessage({
    super.key,
    required this.icon,
    required this.text,
    this.action,
  });

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 46, color: brandInkSoft),
            const SizedBox(height: 14),
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                height: 1.5,
                color: brandInkSoft,
              ),
            ),
            if (action != null) ...[const SizedBox(height: 8), action!],
          ],
        ),
      ),
    );
  }
}
