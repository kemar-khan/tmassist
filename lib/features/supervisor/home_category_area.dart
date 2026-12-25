import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../utils/ticket_period.dart';

/// The period filter of the supervisor Home: one white box
/// with a thin border and a segment for each period, the selected one filled
/// with the primary colour.
///
/// Each segment is as wide as its label (plus padding), the labels never wrap,
/// and the spare width is shared equally. When the labels do not fit, for
/// example with very large text, the box scrolls sideways instead of wrapping
/// or cutting a label.
class PeriodSegments extends StatelessWidget {
  final TicketPeriod period;
  final ValueChanged<TicketPeriod> onChanged;

  const PeriodSegments({
    super.key,
    required this.period,
    required this.onChanged,
  });

  static const double _inset = 4;
  static const double _border = 1;
  static const double _labelPadding = AppSpacing.s4;

  static double _textWidth(String text, TextStyle style, TextScaler scaler) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width.ceilToDouble() + 1;
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    // The same weight for every state, so a segment never changes width when
    // it is selected.
    final style = AppText.bodyStrong;

    return LayoutBuilder(
      builder: (context, constraints) {
        final periods = TicketPeriod.values;
        final natural = [
          for (final p in periods)
            _textWidth(p.label, style, scaler) + 2 * _labelPadding,
        ];
        final inner = constraints.maxWidth - 2 * (_inset + _border);
        final extra = math.max(
          0.0,
          (inner - natural.fold<double>(0, (a, b) => a + b)) / periods.length,
        );
        final fits = natural.fold<double>(0, (a, b) => a + b) <= inner;

        final row = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < periods.length; i++)
              SizedBox(
                width: natural[i] + extra,
                child: _Segment(
                  label: periods[i].label,
                  selected: periods[i] == period,
                  style: style,
                  onTap: () => onChanged(periods[i]),
                ),
              ),
          ],
        );

        return Container(
          key: const ValueKey('period-segments'),
          padding: const EdgeInsets.all(_inset),
          decoration: BoxDecoration(
            color: AppColors.surfaceCard,
            border: Border.all(color: AppColors.border, width: _border),
            borderRadius: AppRadius.brLg,
          ),
          child: fits
              ? row
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: row,
                ),
        );
      },
    );
  }
}

class _Segment extends StatelessWidget {
  final String label;
  final bool selected;
  final TextStyle style;
  final VoidCallback onTap;

  const _Segment({
    required this.label,
    required this.selected,
    required this.style,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: selected ? AppColors.primary : Colors.transparent,
        borderRadius: AppRadius.brMd,
        child: InkWell(
          borderRadius: AppRadius.brMd,
          onTap: onTap,
          child: ConstrainedBox(
            // At least 44 dp high; taller with larger text.
            constraints: const BoxConstraints(minHeight: 44),
            child: Center(
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.visible,
                style: style.copyWith(
                  color: selected ? AppColors.onPrimary : AppColors.inkMuted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Tickets by Area": one card with a row for each area that has tickets (area
/// name, a bar against the highest count, and the count). It lists the top 5,
/// with "Show all areas" / "Show fewer areas" inside the card when there are
/// more. Tapping a row calls [onTapArea]. With no tickets in the period the
/// card says so.
class TicketsByAreaCard extends StatefulWidget {
  /// Highest count first, equal counts in alphabetical order, no zeros (see
  /// `countByArea`).
  final List<MapEntry<String, int>> entries;
  final TicketPeriod period;
  final ValueChanged<String> onTapArea;

  const TicketsByAreaCard({
    super.key,
    required this.entries,
    required this.period,
    required this.onTapArea,
  });

  /// How many areas show before "Show all areas".
  static const int collapsedCount = 5;

  @override
  State<TicketsByAreaCard> createState() => _TicketsByAreaCardState();
}

class _TicketsByAreaCardState extends State<TicketsByAreaCard> {
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final entries = widget.entries;
    final canExpand = entries.length > TicketsByAreaCard.collapsedCount;
    final shown = _showAll || !canExpand
        ? entries
        : entries.take(TicketsByAreaCard.collapsedCount).toList();
    final largest = entries.isEmpty ? 0 : entries.first.value;

    final Widget content;
    if (entries.isEmpty) {
      content = Padding(
        padding: const EdgeInsets.all(AppSpacing.s6),
        child: Center(
          child: Text(
            widget.period.emptyText,
            textAlign: TextAlign.center,
            style: AppText.body.copyWith(color: AppColors.inkMuted),
          ),
        ),
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: AppSpacing.s4),
                child: Divider(height: 1, color: AppColors.border),
              ),
            _AreaRow(
              name: shown[i].key,
              count: shown[i].value,
              largest: largest,
              onTap: () => widget.onTapArea(shown[i].key),
            ),
          ],
          if (canExpand) ...[
            const Divider(height: 1, color: AppColors.border),
            InkWell(
              key: const ValueKey('areas-toggle'),
              onTap: () => setState(() => _showAll = !_showAll),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.s4,
                    vertical: AppSpacing.s2,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _showAll ? 'Show fewer areas' : 'Show all areas',
                      style: AppText.bodyStrong.copyWith(
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      );
    }

    return Container(
      key: const ValueKey('areas-card'),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.brLg,
        boxShadow: AppShadows.card,
      ),
      child: ClipRRect(
        borderRadius: AppRadius.brLg,
        child: Material(color: Colors.transparent, child: content),
      ),
    );
  }
}

/// Area name, a bar sized against the largest count, and the count.
class _AreaRow extends StatelessWidget {
  final String name;
  final int count;
  final int largest;
  final VoidCallback onTap;

  const _AreaRow({
    required this.name,
    required this.count,
    required this.largest,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fraction = largest == 0 ? 0.0 : count / largest;

    return Semantics(
      button: true,
      label: '$name, $count',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.s4,
              vertical: AppSpacing.s2,
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 112,
                  child: Text(
                    name,
                    style: AppText.body.copyWith(color: AppColors.ink),
                  ),
                ),
                const SizedBox(width: AppSpacing.s3),
                Expanded(
                  child: ClipRRect(
                    borderRadius: AppRadius.brPill,
                    child: Container(
                      height: 8,
                      color: AppColors.border,
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        key: ValueKey('area-bar-$name'),
                        widthFactor: fraction,
                        child: Container(color: AppColors.primary),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.s3),
                SizedBox(
                  width: 32,
                  child: Text(
                    '$count',
                    textAlign: TextAlign.right,
                    style: AppText.bodyStrong.copyWith(color: AppColors.ink),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
