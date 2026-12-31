import 'package:flutter/material.dart';

import '../../core/services/notification_read_store.dart';
import '../../core/theme/app_tokens.dart';
import '../../utils/notifications.dart';
import '../../widgets/empty_state.dart';

/// The ticket screen each role opens from a notification.
const notificationRoutes = {
  NotificationRole.technician: '/tech/ticket',
  NotificationRole.customer: '/customer/ticket_details',
  NotificationRole.supervisor: '/supervisor/ticket',
};

/// The list of notifications, as they were when the bell was tapped.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({
    super.key,
    required this.role,
    required this.items,
    required this.store,
    this.now,
  });

  /// The current time; tests pass their own.
  final DateTime Function()? now;

  final NotificationRole role;
  final List<AppNotification> items;
  final NotificationReadStore store;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  Set<String>? _read;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final read = await widget.store.load(widget.items, settled: true);
      if (mounted) setState(() => _read = read);
    } catch (_) {
      if (mounted) setState(() => _read = {});
    }
  }

  Future<void> _markRead(Iterable<AppNotification> opened) async {
    try {
      final read = await widget.store.markRead(widget.items, opened);
      if (mounted) setState(() => _read = read);
    } catch (_) {
      // The ticket still opens; the item stays unread.
    }
  }

  Future<void> _open(AppNotification item) async {
    await _markRead([item]);
    if (!mounted) return;
    Navigator.pushNamed(
      context,
      notificationRoutes[widget.role]!,
      arguments: item.ticketId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final read = _read;
    final Widget body;
    if (read == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (widget.items.isEmpty) {
      body = const EmptyState(
        icon: Icons.notifications_none_rounded,
        title: "You're all caught up",
      );
    } else {
      body = _list(read);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: SafeArea(child: body),
    );
  }

  Widget _list(Set<String> read) {
    final now = widget.now?.call() ?? DateTime.now();
    final shown = listedNotifications(widget.items, read);
    final sections = [
      (
        heading: 'Today',
        items: [
          for (final n in shown)
            if (isToday(n.time, now)) n,
        ],
      ),
      (
        heading: 'Earlier',
        items: [
          for (final n in shown)
            if (!isToday(n.time, now)) n,
        ],
      ),
    ].where((section) => section.items.isNotEmpty).toList();
    final anyUnread = unreadCount(widget.items, read) > 0;

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.s3),
      children: [
        for (var i = 0; i < sections.length; i++) ...[
          if (i > 0) const SizedBox(height: AppSpacing.s2),
          _SectionHeading(
            title: sections[i].heading,
            // "Mark all as read" sits on the first heading only.
            onMarkAll: i == 0 && anyUnread
                ? () => _markRead(widget.items)
                : null,
          ),
          for (final item in sections[i].items) ...[
            const SizedBox(height: AppSpacing.s2),
            _NotificationCard(
              key: ValueKey('notification-${item.ticketId}'),
              item: item,
              unread: !read.contains(item.readKey),
              date: sections[i].heading == 'Today'
                  ? null
                  : earlierDateText(item.time, now),
              onTap: () => _open(item),
            ),
          ],
        ],
      ],
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, this.onMarkAll});

  final String title;
  final VoidCallback? onMarkAll;

  @override
  Widget build(BuildContext context) {
    final onMarkAll = this.onMarkAll;
    // The same height with or without the button, so nothing jumps when it
    // goes away.
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: AppSpacing.s1),
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: AppText.bodyStrong.copyWith(color: AppColors.inkMuted),
              ),
            ),
          ),
          Expanded(
            child: onMarkAll == null
                ? const SizedBox.shrink()
                : Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: onMarkAll,
                      child: const Text(
                        'Mark all as read',
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// The icon and status colours of each kind.
({IconData icon, Color fg, Color bg}) _style(NotificationKind kind) =>
    switch (kind) {
      NotificationKind.assigned => (
        icon: Icons.person_outline_rounded,
        fg: AppColors.assignedFg,
        bg: AppColors.assignedBg,
      ),
      NotificationKind.inProgress => (
        icon: Icons.build_outlined,
        fg: AppColors.progressFg,
        bg: AppColors.progressBg,
      ),
      NotificationKind.resolved => (
        icon: Icons.check_rounded,
        fg: AppColors.resolvedFg,
        bg: AppColors.resolvedBg,
      ),
      NotificationKind.closed => (
        icon: Icons.lock_outline_rounded,
        fg: AppColors.closedFg,
        bg: AppColors.closedBg,
      ),
      NotificationKind.signOff => (
        icon: Icons.description_outlined,
        fg: AppColors.resolvedFg,
        bg: AppColors.resolvedBg,
      ),
    };

class _NotificationCard extends StatelessWidget {
  const _NotificationCard({
    super.key,
    required this.item,
    required this.unread,
    required this.date,
    required this.onTap,
  });

  final AppNotification item;
  final bool unread;

  /// Shown under the ticket title, when given.
  final String? date;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final style = _style(item.kind);
    final date = this.date;
    // These circles are nearly the colour of an unread card.
    final blends =
        unread &&
        (style.bg == AppColors.assignedBg || style.bg == AppColors.closedBg);

    return Semantics(
      button: true,
      label: [if (unread) 'Unread', item.message, item.title, ?date].join('. '),
      excludeSemantics: true,
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: AppRadius.brLg,
          boxShadow: AppShadows.card,
        ),
        child: Material(
          color: unread ? AppColors.primaryTint : AppColors.surfaceCard,
          borderRadius: AppRadius.brLg,
          child: InkWell(
            onTap: onTap,
            borderRadius: AppRadius.brLg,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.s4),
              child: Row(
                children: [
                  Container(
                    key: const ValueKey('notification-icon'),
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: blends ? AppColors.surfaceCard : style.bg,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(style.icon, size: 22, color: style.fg),
                  ),
                  const SizedBox(width: AppSpacing.s3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.message,
                          style: (unread ? AppText.bodyStrong : AppText.body)
                              .copyWith(color: AppColors.ink),
                        ),
                        Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.body.copyWith(
                            color: AppColors.inkMuted,
                          ),
                        ),
                        if (date != null) ...[
                          const SizedBox(height: AppSpacing.s1),
                          Text(
                            date,
                            style: AppText.caption.copyWith(
                              color: AppColors.inkFaint,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (unread) ...[
                    const SizedBox(width: AppSpacing.s2),
                    const Icon(
                      Icons.circle,
                      key: ValueKey('notification-unread-dot'),
                      size: 10,
                      color: AppColors.primary,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
