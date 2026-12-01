// ШИНЭ: нүүр хуудасны баруун доод буланд хөвөх жижиг реклам.
// Арга хэмжээнүүдийг өөрөө ээлжлэн солиод, дарахад дэлгэрэнгүй рүү орно.
import 'dart:async';

import 'package:flutter/material.dart';

import '../services/event_service.dart';

const Color _primaryBlue = Color(0xFF0C92AC);
const Color _darkBlue = Color(0xFF0B4A57);
const Color _mutedText = Color(0xFF4F7F8B);
const Color _softBorder = Color(0xFFC3EBF3);

/// Нэг арга хэмжээг 5 секунд тутамд солиж харуулдаг жижиг реклам.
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

class _EventAdBannerState extends State<EventAdBanner> {
  Timer? _timer;
  int _index = 0;

  @override
  void initState() {
    super.initState();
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.events.isEmpty) return const SizedBox.shrink();

    final event = widget.events[_index % widget.events.length];
    // Нарийхан дэлгэц дээр хэт өргөн болохоос сэргийлнэ.
    final width = MediaQuery.sizeOf(context).width - 32;

    return SizedBox(
      width: width < 270 ? width : 270,
      child: Material(
        color: Colors.white,
        elevation: 10,
        shadowColor: _darkBlue.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => widget.onTap(event),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: _softBorder),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _label(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 450),
                    child: _content(event),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _label() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      color: const Color(0xFFF3FCFE),
      child: Row(
        children: [
          const Icon(Icons.campaign_rounded, size: 14, color: _primaryBlue),
          const SizedBox(width: 6),
          const Expanded(
            child: Text(
              'Санал болгож буй',
              style: TextStyle(
                color: _primaryBlue,
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          if (widget.events.length > 1)
            Text(
              '${_index + 1}/${widget.events.length}',
              style: const TextStyle(color: _mutedText, fontSize: 10),
            ),
        ],
      ),
    );
  }

  Widget _content(EventRecord event) {
    return Row(
      // Солигдох бүрт AnimatedSwitcher шинэ widget гэж таниулах түлхүүр.
      key: ValueKey(event.id),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(width: 58, height: 58, child: _thumbnail(event)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                event.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: _darkBlue,
                  fontSize: 13,
                  height: 1.25,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 5),
              Row(
                children: [
                  const Icon(
                    Icons.calendar_today_rounded,
                    size: 11,
                    color: _mutedText,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      EventRecord.dateLabel(event.startsAt),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _mutedText, fontSize: 10),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              const Row(
                children: [
                  Text(
                    'Дэлгэрэнгүй үзэх',
                    style: TextStyle(
                      color: _primaryBlue,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  SizedBox(width: 2),
                  Icon(
                    Icons.arrow_forward_rounded,
                    size: 12,
                    color: _primaryBlue,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _thumbnail(EventRecord event) {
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
      color: const Color(0xFFD6F6FC),
      alignment: Alignment.center,
      child: const Icon(
        Icons.volunteer_activism_rounded,
        color: _primaryBlue,
        size: 24,
      ),
    );
  }
}
