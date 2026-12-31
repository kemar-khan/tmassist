import 'package:flutter/material.dart';

import '../core/services/notification_read_store.dart';
import '../core/theme/app_tokens.dart';
import '../features/notifications/notifications_screen.dart';
import '../utils/notifications.dart';

/// The bell of a Home header, with a red badge of unread notifications. It is
/// built from the tickets the screen has already loaded.
class NotificationBell extends StatefulWidget {
  const NotificationBell({
    super.key,
    required this.role,
    required this.uid,
    required this.tickets,
    required this.settled,
  });

  final NotificationRole role;
  final String uid;
  final List<NotificationTicket> tickets;

  /// False while [tickets] may still be an incomplete local copy.
  final bool settled;

  @override
  State<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends State<NotificationBell> {
  late NotificationReadStore _store = NotificationReadStore(widget.uid);
  List<AppNotification> _items = const [];
  Set<String>? _read;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void didUpdateWidget(NotificationBell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uid != widget.uid) {
      _store = NotificationReadStore(widget.uid);
      _read = null;
    }
    _refresh();
  }

  Future<void> _refresh() async {
    _items = buildNotifications(widget.role, widget.uid, widget.tickets);
    try {
      final read = await _store.load(_items, settled: widget.settled);
      if (mounted) setState(() => _read = read);
    } catch (_) {
      // Without the saved marks the bell shows no badge.
    }
  }

  Future<void> _open() async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => NotificationsScreen(
          role: widget.role,
          items: _items,
          store: _store,
        ),
      ),
    );
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final read = _read;
    final unread = read == null ? 0 : unreadCount(_items, read);

    return Semantics(
      button: true,
      label: unread == 0 ? 'Notifications' : 'Notifications, $unread unread',
      excludeSemantics: true,
      onTap: _open,
      child: InkWell(
        key: const ValueKey('notification-bell'),
        onTap: _open,
        customBorder: const CircleBorder(),
        // A 48 dp tap area; the 44 dp circle sits against its right side, in
        // line with the cards below.
        child: SizedBox.square(
          dimension: 48,
          child: Stack(
            alignment: Alignment.centerRight,
            // The badge sits on the circle's edge, a little outside the box.
            clipBehavior: Clip.none,
            children: [
              Container(
                key: const ValueKey('notification-circle'),
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.onPrimary.withValues(alpha: 0.18),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.notifications_outlined,
                  size: 24,
                  color: AppColors.onPrimary,
                ),
              ),
              if (unread > 0)
                // Centred on the circle's top right edge; a wider "9+" grows
                // to the left.
                Positioned(
                  top: -2,
                  right: -4,
                  child: Container(
                    key: const ValueKey('notification-badge'),
                    height: 20,
                    constraints: const BoxConstraints(minWidth: 20),
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppColors.cancelledFg,
                      borderRadius: AppRadius.brPill,
                      border: Border.all(color: AppColors.primary, width: 1.5),
                    ),
                    child: Text(
                      badgeText(unread),
                      // The badge has a fixed size; the count is also in the
                      // bell's screen-reader label.
                      textScaler: TextScaler.noScaling,
                      style: AppText.caption.copyWith(
                        color: AppColors.onPrimary,
                        fontWeight: FontWeight.w700,
                        height: 1,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The top right of a Home header. It keeps its height without a bell (while
/// tickets load), so the header never changes size.
class HeaderBellSlot extends StatelessWidget {
  const HeaderBellSlot({super.key, this.bell});

  static const double height = 56;

  final Widget? bell;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Center(widthFactor: 1, child: bell),
  );
}
