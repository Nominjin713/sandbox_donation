import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import 'admin_requests_page.dart';
import 'event_detail_page.dart' show AccountBadge;

/// ШИНЭ: Админы самбар.
///
/// Гурван хэсэгтэй:
///   • Хүсэлт — байгууллагаар бүртгүүлэх хүсэлтийг зөвшөөрөх / татгалзах
///   • Хэрэглэгч — бүртгэлтэй хувь хүн, байгууллагуудын жагсаалт
///   • Үйл ажиллагаа — үргэлжилж буй болон дууссан жагсаалт
class AdminPage extends StatelessWidget {
  const AdminPage({super.key, required this.authService});

  final AuthService authService;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: brandSurface,
        appBar: AppBar(
          title: const Text('Админы самбар'),
          backgroundColor: Colors.white,
          foregroundColor: brandInk,
          elevation: 0,
          bottom: const TabBar(
            labelColor: brandAquaDeep,
            unselectedLabelColor: brandInkSoft,
            indicatorColor: brandAquaDeep,
            labelStyle: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
            tabs: [
              Tab(text: 'Хүсэлт'),
              Tab(text: 'Хэрэглэгч'),
              Tab(text: 'Үйл ажиллагаа'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            AdminRequestsView(authService: authService),
            AdminUsersView(authService: authService),
            AdminEventsView(authService: authService),
          ],
        ),
      ),
    );
  }
}

// ─── Хэрэглэгчид ────────────────────────────────────────────────────────────

class AdminUsersView extends StatefulWidget {
  const AdminUsersView({super.key, required this.authService});

  final AuthService authService;

  @override
  State<AdminUsersView> createState() => _AdminUsersViewState();
}

class _AdminUsersViewState extends State<AdminUsersView> {
  static const _filters = <(String, String)>[
    ('all', 'Бүгд'),
    (accountIndividual, 'Хувь хүн'),
    (accountOrganization, 'Байгууллага'),
  ];

  String _type = 'all';
  List<AdminUser> _users = const [];
  bool _loading = true;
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
      final items = await widget.authService.adminUsers(type: _type);
      if (mounted) setState(() => _users = items);
    } on AuthException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Жагсаалтыг татаж чадсангүй.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _FilterBar(
          filters: _filters,
          selected: _type,
          enabled: !_loading,
          onSelect: (value) {
            setState(() => _type = value);
            _load();
          },
        ),
        Expanded(child: _buildBody()),
      ],
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());

    if (_error != null) {
      return AdminMessage(
        icon: Icons.error_outline_rounded,
        text: _error!,
        action: TextButton(onPressed: _load, child: const Text('Дахин оролдох')),
      );
    }

    if (_users.isEmpty) {
      return const AdminMessage(
        icon: Icons.people_outline_rounded,
        text: 'Энэ төрлийн хэрэглэгч алга байна.',
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: _users.length + 1,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, index) {
          if (index == 0) {
            return _CountLine(text: 'Нийт ${_users.length} хэрэглэгч');
          }
          return _UserCard(user: _users[index - 1]);
        },
      ),
    );
  }
}

class _UserCard extends StatelessWidget {
  const _UserCard({required this.user});

  final AdminUser user;

  @override
  Widget build(BuildContext context) {
    final subtitle = user.isOrganization && user.organizationName.isNotEmpty
        ? user.organizationName
        : user.email;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: brandBorder),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: user.isOrganization ? brandYellowSoft : brandAquaSoft,
              shape: BoxShape.circle,
            ),
            child: Icon(
              user.isOrganization
                  ? Icons.business_rounded
                  : Icons.person_rounded,
              size: 21,
              color: user.isOrganization ? brandYellowDeep : brandAquaDeep,
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        user.name.isEmpty ? user.email : user.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: brandInk,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    AccountBadge(accountType: user.accountType, size: 15),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, color: brandInkSoft),
                ),
                const SizedBox(height: 7),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (user.isAdmin)
                      const _MiniChip(label: 'Админ', color: brandAquaDeep),
                    if (!user.emailVerified)
                      const _MiniChip(
                        label: 'Баталгаажаагүй',
                        color: brandDanger,
                      ),
                    if (user.organizationStatus == orgStatusPending)
                      const _MiniChip(
                        label: 'Хүсэлт хүлээгдэж буй',
                        color: brandYellowDeep,
                      ),
                    if (user.organizationStatus == orgStatusRejected)
                      const _MiniChip(
                        label: 'Татгалзсан',
                        color: brandInkSoft,
                      ),
                    if (user.joinedAt != null)
                      _MiniChip(
                        label: _dateLabel(user.joinedAt!),
                        color: brandInkSoft,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Үйл ажиллагаа ──────────────────────────────────────────────────────────

class AdminEventsView extends StatefulWidget {
  const AdminEventsView({super.key, required this.authService});

  final AuthService authService;

  @override
  State<AdminEventsView> createState() => _AdminEventsViewState();
}

class _AdminEventsViewState extends State<AdminEventsView> {
  static const _filters = <(String, String)>[
    ('all', 'Бүгд'),
    ('active', 'Үргэлжилж буй'),
    ('finished', 'Дууссан'),
  ];

  String _state = 'all';
  List<AdminEvent> _events = const [];
  bool _loading = true;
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
      final items = await widget.authService.adminEvents(state: _state);
      if (mounted) setState(() => _events = items);
    } on AuthException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Жагсаалтыг татаж чадсангүй.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _FilterBar(
          filters: _filters,
          selected: _state,
          enabled: !_loading,
          onSelect: (value) {
            setState(() => _state = value);
            _load();
          },
        ),
        Expanded(child: _buildBody()),
      ],
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());

    if (_error != null) {
      return AdminMessage(
        icon: Icons.error_outline_rounded,
        text: _error!,
        action: TextButton(onPressed: _load, child: const Text('Дахин оролдох')),
      );
    }

    if (_events.isEmpty) {
      return const AdminMessage(
        icon: Icons.event_busy_rounded,
        text: 'Энэ төлөвт үйл ажиллагаа алга байна.',
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: _events.length + 1,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, index) {
          if (index == 0) {
            return _CountLine(text: 'Нийт ${_events.length} үйл ажиллагаа');
          }
          return _EventCard(event: _events[index - 1]);
        },
      ),
    );
  }
}

class _EventCard extends StatelessWidget {
  const _EventCard({required this.event});

  final AdminEvent event;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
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
                  event.title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: brandInk,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _MiniChip(
                label: event.isFinished ? 'Дууссан' : 'Үргэлжилж буй',
                color: event.isFinished ? brandInkSoft : brandAquaDeep,
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              const Icon(
                Icons.business_rounded,
                size: 15,
                color: brandInkSoft,
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  event.organizationName.isEmpty
                      ? 'Зохион байгуулагч тодорхойгүй'
                      : event.organizationName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, color: brandInkSoft),
                ),
              ),
              if (event.organizerType.isNotEmpty) ...[
                const SizedBox(width: 5),
                AccountBadge(accountType: event.organizerType, size: 14),
              ],
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              const Icon(Icons.schedule_rounded, size: 15, color: brandInkSoft),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '${_dateLabel(event.startsAt)} – ${_dateLabel(event.endsAt)}',
                  style: const TextStyle(fontSize: 12.5, color: brandInkSoft),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              const Icon(Icons.groups_rounded, size: 15, color: brandInkSoft),
              const SizedBox(width: 7),
              Text(
                '${event.participantCount} / ${event.capacity} оролцогч',
                style: const TextStyle(fontSize: 12.5, color: brandInkSoft),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─── Хуваалцсан жижиг хэсгүүд ───────────────────────────────────────────────

String _dateLabel(DateTime value) =>
    '${value.year}.${value.month.toString().padLeft(2, '0')}.'
    '${value.day.toString().padLeft(2, '0')}';

class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.filters,
    required this.selected,
    required this.enabled,
    required this.onSelect,
  });

  final List<(String, String)> filters;
  final String selected;
  final bool enabled;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      child: Row(
        children: [
          for (final (value, label) in filters) ...[
            Expanded(
              child: AdminFilterButton(
                label: label,
                selected: selected == value,
                onTap: enabled ? () => onSelect(value) : null,
              ),
            ),
            if (value != filters.last.$1) const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }
}

class _CountLine extends StatelessWidget {
  const _CountLine({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4, left: 4),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: brandInkSoft,
        ),
      ),
    );
  }
}

class _MiniChip extends StatelessWidget {
  const _MiniChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }
}
