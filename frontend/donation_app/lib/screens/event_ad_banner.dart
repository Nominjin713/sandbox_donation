// ШИНЭ: нүүр хуудасны баруун доод буланд хөвөх реклам.
// Арга хэмжээнүүдийг өөрөө ээлжлэн солиод, дарахад дэлгэрэнгүй рүү орно.
import 'dart:async';

import 'package:flutter/material.dart';

import '../services/event_service.dart';

// Апп цэнхэр өнгөтэй тул реклам нь улбар шар / ягаан өнгөөр тод ялгарна.
const Color _hotOrange = Color(0xFFFF7A18);
const Color _hotAmber = Color(0xFFFFC107);
const Color _hotPink = Color(0xFFFF3D77);
const Color _scrimDark = Color(0xFF1A1033);

/// Нэг арга хэмжээг тодорхой хугацаанд солиж харуулдаг реклам самбар.
class EventAdBanner extends StatefulWidget {
  const EventAdBanner({
    super.key,
    required this.events,
    required this.onTap,
    this.interval = const Duration(seconds: 5),
  });

  final List<EventRecord> events;
  final ValueChanged<EventRecord> onTap;
  final Duration interval;

  @override
  State<EventAdBanner> createState() => _EventAdBannerState();
}

class _EventAdBannerState extends State<EventAdBanner>
    with SingleTickerProviderStateMixin {
  Timer? _timer;
  late final AnimationController _pulse;
  int _index = 0;
  bool _hovering = false;

  @override
  void initState() {
    super.initState();
    // Анхаарал татах зөөлөн цохилт.
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
    _restartTimer();
  }

  @override
  void didUpdateWidget(covariant EventAdBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Жагсаалт богиносвол индекс хүрээнээсээ гарахгүй байх ёстой.
    if (widget.events.isNotEmpty && _index >= widget.events.length) {
      _index = 0;
    }
    if (oldWidget.interval != widget.interval ||
        oldWidget.events.length != widget.events.length) {
      _restartTimer();
    }
  }

  void _restartTimer() {
    _timer?.cancel();
    if (widget.events.length < 2) return;
    _timer = Timer.periodic(widget.interval, (_) {
      if (!mounted) return;
      setState(() => _index = (_index + 1) % widget.events.length);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.events.isEmpty) return const SizedBox.shrink();

    final event = widget.events[_index % widget.events.length];
    // Нарийхан дэлгэц дээр хэт өргөн болохоос сэргийлнэ.
    final available = MediaQuery.sizeOf(context).width - 32;
    final width = available < 300 ? available : 300.0;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: AnimatedScale(
        scale: _hovering ? 1.03 : 1.0,
        duration: const Duration(milliseconds: 180),
        child: SizedBox(
          width: width,
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => widget.onTap(event),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _hotAmber, width: 2),
                  boxShadow: [
                    BoxShadow(
                      color: _hotOrange.withValues(alpha: 0.42),
                      blurRadius: 22,
                      spreadRadius: 1,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 500),
                    child: _slide(event),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _slide(EventRecord event) {
    return Stack(
      // Солигдох бүрт AnimatedSwitcher шинэ widget гэж таниулах түлхүүр.
      key: ValueKey(event.id),
      children: [
        Positioned.fill(child: _background(event)),
        // Текст уншигдахуйц болгох бараан уусгалт
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  _scrimDark.withValues(alpha: 0.25),
                  _scrimDark.withValues(alpha: 0.86),
                  _scrimDark.withValues(alpha: 0.96),
                ],
                stops: const [0.0, 0.55, 1.0],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _pulsingTag(),
                  const Spacer(),
                  if (widget.events.length > 1) _dots(),
                ],
              ),
              const SizedBox(height: 44),
              Text(
                event.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  height: 1.2,
                  fontWeight: FontWeight.w900,
                  shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(
                    Icons.schedule_rounded,
                    size: 12,
                    color: _hotAmber,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      EventRecord.dateLabel(event.startsAt),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _callToAction(),
            ],
          ),
        ),
      ],
    );
  }

  /// "ОНЦЛОХ" шошго — анхаарал татахаар бага зэрэг цохилно.
  Widget _pulsingTag() {
    return ScaleTransition(
      scale: Tween<double>(
        begin: 1.0,
        end: 1.1,
      ).animate(CurvedAnimation(parent: _pulse, curve: Curves.easeInOut)),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: const LinearGradient(colors: [_hotAmber, _hotOrange]),
          boxShadow: [
            BoxShadow(color: _hotOrange.withValues(alpha: 0.6), blurRadius: 10),
          ],
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.bolt_rounded, size: 13, color: Colors.white),
            SizedBox(width: 3),
            Text(
              'ОНЦЛОХ',
              style: TextStyle(
                color: Colors.white,
                fontSize: 10,
                letterSpacing: 0.8,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dots() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(widget.events.length, (i) {
        final active = i == _index;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          margin: const EdgeInsets.only(left: 4),
          width: active ? 14 : 5,
          height: 5,
          decoration: BoxDecoration(
            color: active ? _hotAmber : Colors.white54,
            borderRadius: BorderRadius.circular(3),
          ),
        );
      }),
    );
  }

  Widget _callToAction() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: const LinearGradient(colors: [_hotPink, _hotOrange]),
        boxShadow: [
          BoxShadow(
            color: _hotPink.withValues(alpha: 0.45),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: const Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            'ОДОО НЭГДЭХ',
            style: TextStyle(
              color: Colors.white,
              fontSize: 12,
              letterSpacing: 0.6,
              fontWeight: FontWeight.w900,
            ),
          ),
          SizedBox(width: 5),
          Icon(Icons.arrow_forward_rounded, size: 14, color: Colors.white),
        ],
      ),
    );
  }

  Widget _background(EventRecord event) {
    final url = event.imageUrl;
    if (url == null) return _fallback();
    return Image.network(
      url,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stackTrace) => _fallback(),
    );
  }

  Widget _fallback() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_hotPink, _hotOrange, _hotAmber],
        ),
      ),
    );
  }
}
