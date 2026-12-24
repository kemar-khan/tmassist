import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../utils/source_page_parser.dart';

/// The tint behind the matched words of the quote (they are also bold, so the
/// mark never depends on colour alone).
const _markTint = Color(0xFFFFE3C7);

const _noTitle = '(no title)';

/// TM wrote the service guide for customers, so it says "call TMUC". The
/// technician is already the team TM sends: the sheet says so, and leaves the
/// "Next Action" of a table row out of the first view when it only says that.
const _customerNote =
    'This TM guide was written for customers. '
    'Where it says to call TMUC, inform your supervisor instead.';

bool _hasTmuc(String text) => text.toLowerCase().contains('tmuc');

/// The fields of [block] to leave out of the first view: "Next Action" when
/// its value says TMUC, unless the quote is in that field. TM's text is not
/// changed; the full row is shown under "Show the rest of this page".
Set<TableField> _leftOutFields(TableBlock block, List<QuoteRange> ranges) {
  final marked = markedItems(block, ranges);
  return {
    for (final field in block.fields)
      if (field.label.trim().toLowerCase() == 'next action' &&
          _hasTmuc(field.value) &&
          !field.items.any(marked.contains))
        field,
  };
}

/// Opens the sheet that shows a TM page and the quote a step was made from.
/// Nothing is saved or sent: the text comes from [pageText] and [pageTitle];
/// the step fields are only read.
Future<void> showSourceSheet(
  BuildContext context, {
  required String source,
  required String evidence,
  required Future<String?> pageText,
  required Future<String?> pageTitle,
  String stepTitle = '',
  String stepDetail = '',
  String expected = '',
  String ifFailed = '',
}) {
  final data = Future.wait<String?>([pageText, pageTitle]);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // The app theme draws a drag handle on every sheet; this sheet has its own.
    showDragHandle: false,
    backgroundColor: AppColors.surfaceCard,
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.94,
    ),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _SourceSheetLoader(
      source: source,
      evidence: evidence,
      stepTitle: stepTitle,
      stepDetail: stepDetail,
      expected: expected,
      ifFailed: ifFailed,
      data: data,
    ),
  );
}

class _SourceSheetLoader extends StatelessWidget {
  final String source;
  final String evidence;
  final String stepTitle;
  final String stepDetail;
  final String expected;
  final String ifFailed;
  final Future<List<String?>> data;

  const _SourceSheetLoader({
    required this.source,
    required this.evidence,
    required this.stepTitle,
    required this.stepDetail,
    required this.expected,
    required this.ifFailed,
    required this.data,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<String?>>(
      future: data,
      builder: (context, snapshot) {
        final done = snapshot.connectionState == ConnectionState.done;
        final values = snapshot.data;
        return SourceSheet(
          key: ValueKey(done),
          source: source,
          evidence: evidence,
          stepTitle: stepTitle,
          stepDetail: stepDetail,
          expected: expected,
          ifFailed: ifFailed,
          loading: !done,
          pageText: values?[0],
          title: values != null && values.length > 1 ? values[1] : null,
        );
      },
    );
  }
}

/// The source sheet: the step, what the TM page says (with the quote marked),
/// the picture description, and where the step came from.
class SourceSheet extends StatefulWidget {
  /// For example "TM Training Deck, p. 63".
  final String source;

  /// The quote of the step (`evidence`); empty when there is none.
  final String evidence;

  /// The step's own fields, read from the checklist item. Empty (or only
  /// spaces) ones are left out.
  final String stepTitle;
  final String stepDetail;
  final String expected;
  final String ifFailed;

  /// The text of the page, or null when it could not be loaded.
  final String? pageText;

  /// The stored page title; "(no title)" and empty count as no title.
  final String? title;

  /// True while the text is still loading.
  final bool loading;

  const SourceSheet({
    super.key,
    required this.source,
    required this.evidence,
    this.stepTitle = '',
    this.stepDetail = '',
    this.expected = '',
    this.ifFailed = '',
    this.pageText,
    this.title,
    this.loading = false,
  });

  @override
  State<SourceSheet> createState() => _SourceSheetState();
}

class _SourceSheetState extends State<SourceSheet> {
  late SourceAnalysis _analysis;
  late bool _whereOpen;
  bool _showRest = false;

  @override
  void initState() {
    super.initState();
    _analyse();
  }

  @override
  void didUpdateWidget(SourceSheet old) {
    super.didUpdateWidget(old);
    if (old.pageText != widget.pageText ||
        old.evidence != widget.evidence ||
        old.loading != widget.loading) {
      _analyse();
    }
  }

  /// Works out what the sheet shows for the page text and the quote.
  void _analyse() {
    _analysis = widget.loading
        ? const SourceAnalysis(
            state: SourceState.unavailable,
            blocks: [],
            picture: null,
          )
        : analyseSource(raw: widget.pageText, evidence: widget.evidence);
    // "Where This Came From" is closed, except when there is no page text.
    _whereOpen = !widget.loading && _analysis.state == SourceState.unavailable;
    _showRest = false;

    if (kDebugMode && _analysis.state == SourceState.notMarked) {
      debugPrint(
        '[SOURCE] quote could not be marked: source="${widget.source}" '
        'quote="${widget.evidence.trim()}"',
      );
    }
  }

  bool get _hasQuote => widget.evidence.trim().isNotEmpty;

  String? get _pageTitle {
    final t = (widget.title ?? '').trim();
    return t.isEmpty || t.toLowerCase() == _noTitle ? null : t;
  }

  @override
  Widget build(BuildContext context) {
    final sections = <Widget>[];
    if (widget.loading) {
      sections.add(
        const Center(
          child: Padding(
            padding: EdgeInsets.all(AppSpacing.s4),
            child: CircularProgressIndicator(),
          ),
        ),
      );
    } else {
      final step = _ThisStep(
        title: widget.stepTitle.trim(),
        detail: widget.stepDetail.trim(),
        expected: widget.expected.trim(),
        ifFailed: widget.ifFailed.trim(),
      );
      if (!step.isEmpty) sections.add(step);

      sections.add(
        _PageSection(
          analysis: _analysis,
          title: _pageTitle,
          showRest: _showRest,
          onToggleRest: () => setState(() => _showRest = !_showRest),
        ),
      );

      final picture = _analysis.picture;
      if (picture != null && picture.trim().isNotEmpty) {
        sections.add(
          _PictureSection(
            text: picture,
            ranges: _analysis.state == SourceState.markedInPicture
                ? _analysis.pictureRanges
                : const [],
          ),
        );
      }

      if (_hasQuote) {
        sections.add(
          _WhereFrom(
            state: _analysis.state,
            quote: widget.evidence.trim(),
            open: _whereOpen,
            onToggle: () => setState(() => _whereOpen = !_whereOpen),
          ),
        );
      }
    }

    return Material(
      color: AppColors.surfaceCard,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _Handle(),
            _Header(source: widget.source),
            const Divider(height: 1, thickness: 1, color: AppColors.border),
            Flexible(
              child: SingleChildScrollView(
                key: const ValueKey('source-sheet-body'),
                padding: const EdgeInsets.all(AppSpacing.s4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < sections.length; i++) ...[
                      if (i > 0) const SizedBox(height: AppSpacing.s6),
                      sections[i],
                    ],
                  ],
                ),
              ),
            ),
            const Divider(height: 1, thickness: 1, color: AppColors.border),
            const _Footer(),
          ],
        ),
      ),
    );
  }
}

TextStyle get _bodyStyle => AppText.body.copyWith(color: AppColors.ink);

TextStyle get _markedStyle => _bodyStyle.copyWith(
  backgroundColor: _markTint,
  fontWeight: FontWeight.w700,
);

TextStyle get _headingStyle =>
    AppText.heading.copyWith(color: AppColors.ink, fontWeight: FontWeight.w700);

TextStyle get _mutedNote => AppText.caption.copyWith(color: AppColors.inkMuted);

TextStyle get _mutedLabel => AppText.caption.copyWith(
  color: AppColors.inkMuted,
  fontWeight: FontWeight.w700,
);

class _Handle extends StatelessWidget {
  const _Handle();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.s2),
      child: Center(
        child: Container(
          key: const ValueKey('source-sheet-handle'),
          width: 32,
          height: 4,
          decoration: BoxDecoration(
            color: AppColors.closedBg,
            borderRadius: AppRadius.brPill,
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String source;

  const _Header({required this.source});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.s4,
        AppSpacing.s3,
        AppSpacing.s2,
        AppSpacing.s3,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Source', style: _mutedNote),
                Text(
                  source,
                  key: const ValueKey('source-sheet-title'),
                  style: _headingStyle,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Close',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
            icon: const Icon(Icons.close, color: AppColors.inkMuted),
            onPressed: () => Navigator.maybePop(context),
          ),
        ],
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.s4),
      child: OutlinedButton(
        onPressed: () => Navigator.maybePop(context),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          foregroundColor: AppColors.primary,
          backgroundColor: AppColors.surfaceCard,
          side: const BorderSide(color: AppColors.primary, width: 2),
          shape: RoundedRectangleBorder(borderRadius: AppRadius.brMd),
          textStyle: AppText.bodyStrong.copyWith(fontWeight: FontWeight.w700),
        ),
        child: const Text('Close'),
      ),
    );
  }
}

/// A. The step: its title, detail, what to expect and what to do if it fails.
/// These are written by the AI, which the sheet says in plain text.
class _ThisStep extends StatelessWidget {
  final String title;
  final String detail;
  final String expected;
  final String ifFailed;

  const _ThisStep({
    required this.title,
    required this.detail,
    required this.expected,
    required this.ifFailed,
  });

  /// Nothing to show: the section is left out altogether.
  bool get isEmpty =>
      title.isEmpty && detail.isEmpty && expected.isEmpty && ifFailed.isEmpty;

  @override
  Widget build(BuildContext context) {
    Widget labelled(String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: _mutedLabel),
        const SizedBox(height: AppSpacing.s1),
        Text(value, style: _bodyStyle),
      ],
    );

    final parts = <Widget>[
      if (title.isNotEmpty) Text(title, style: _headingStyle),
      if (detail.isNotEmpty) Text(detail, style: _bodyStyle),
      if (expected.isNotEmpty) labelled('What you should see', expected),
      if (ifFailed.isNotEmpty) labelled('If it fails', ifFailed),
    ];

    return Column(
      key: const ValueKey('this-step'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('This Step', style: _headingStyle),
        const SizedBox(height: AppSpacing.s1),
        Text('Written by AI from the TM page', style: _mutedNote),
        for (final part in parts) ...[
          const SizedBox(height: AppSpacing.s3),
          part,
        ],
      ],
    );
  }
}

/// Which kind of block the quote is in, and so how the page is laid out.
enum _Layout { plain, table, flow }

/// B. What the TM page says: the page text, with the quote marked.
class _PageSection extends StatelessWidget {
  final SourceAnalysis analysis;
  final String? title;
  final bool showRest;
  final VoidCallback onToggleRest;

  const _PageSection({
    required this.analysis,
    required this.title,
    required this.showRest,
    required this.onToggleRest,
  });

  @override
  Widget build(BuildContext context) {
    final state = analysis.state;
    final Widget inside;
    final plan = state == SourceState.unavailable ? null : _plan();

    if (plan == null) {
      inside = Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.s2),
        child: Column(
          children: [
            Text(
              'Page Text Not Available',
              textAlign: TextAlign.center,
              style: AppText.bodyStrong.copyWith(
                color: AppColors.ink,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: AppSpacing.s1),
            Text(
              'The text of this TM page could not be loaded.',
              textAlign: TextAlign.center,
              style: AppText.body.copyWith(color: AppColors.inkMuted),
            ),
          ],
        ),
      );
    } else {
      inside = _pageContent(plan);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('What the TM Page Says', style: _headingStyle),
        if (plan != null && plan.tmucVisible) ...[
          const SizedBox(height: AppSpacing.s1),
          Text(
            _customerNote,
            key: const ValueKey('customer-note'),
            style: _mutedNote,
          ),
        ],
        const SizedBox(height: AppSpacing.s3),
        Container(
          key: const ValueKey('page-block'),
          padding: const EdgeInsets.all(AppSpacing.s4),
          decoration: BoxDecoration(
            color: AppColors.surfaceBg,
            borderRadius: AppRadius.brMd,
          ),
          child: inside,
        ),
      ],
    );
  }

  /// What to show of the page text, and whether it says TMUC.
  _PagePlan _plan() {
    final state = analysis.state;
    final ranges = state == SourceState.markedInPage
        ? analysis.pageRanges
        : const <QuoteRange>[];
    final blocks = analysis.blocks;
    final matched = [
      for (final b in blocks)
        if (blockIsMarked(b, ranges)) b,
    ];
    final inTable = matched.any((b) => b is TableBlock);
    final layout = inTable
        ? _Layout.table
        : (matched.any((b) => b is FlowBranchBlock)
              ? _Layout.flow
              : _Layout.plain);

    // The other text on the page, besides the matched table row or rows, and
    // the fields that are left out of the first view.
    final hasOtherText =
        layout == _Layout.table &&
        blocks.any((b) => !matched.contains(b) && b.line.trim().isNotEmpty);
    final leftOut = <TableBlock, Set<TableField>>{
      if (layout == _Layout.table)
        for (final b in matched)
          if (b is TableBlock) b: _leftOutFields(b, ranges),
    }..removeWhere((_, fields) => fields.isEmpty);

    final collapsed = layout == _Layout.table && !showRest;
    final shown = collapsed ? matched : blocks;
    final hidden = collapsed ? leftOut : const <TableBlock, Set<TableField>>{};

    // The page text that is on screen now (a left-out field is not).
    String visibleText(PageBlock b) {
      if (b is! TableBlock) return b.line;
      return [
        for (final f in b.fields)
          if (!(hidden[b]?.contains(f) ?? false)) '${f.label} ${f.value}',
      ].join(' ');
    }

    final visible = shown.map(visibleText).join('\n');

    return _PagePlan(
      ranges: ranges,
      shown: shown,
      leftOut: hidden,
      hasRest: hasOtherText || leftOut.isNotEmpty,
      tmucVisible: _hasTmuc(visible),
    );
  }

  Widget _pageContent(_PagePlan plan) {
    final state = analysis.state;
    final ranges = plan.ranges;

    final note = switch (state) {
      SourceState.notMarked =>
        'The quote could not be marked in this text. '
            'You can read it under Where This Came From.',
      SourceState.markedInPicture =>
        'The quote was not found in the page text.',
      _ => null,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null) ...[
          Text(
            title!,
            style: AppText.bodyStrong.copyWith(
              color: AppColors.ink,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: AppSpacing.s2),
        ],
        if (note != null) ...[
          Text(note, style: _mutedNote),
          const SizedBox(height: AppSpacing.s2),
        ],
        _BlockList(blocks: plan.shown, ranges: ranges, leftOut: plan.leftOut),
        if (plan.hasRest) ...[
          const SizedBox(height: AppSpacing.s2),
          const Divider(height: 1, thickness: 1, color: AppColors.border),
          _ToggleRow(
            label: showRest ? 'Show less' : 'Show the rest of this page',
            open: showRest,
            onTap: onToggleRest,
            color: AppColors.primary,
          ),
        ],
      ],
    );
  }
}

/// What [_PageSection] shows of the page text.
class _PagePlan {
  final List<QuoteRange> ranges;

  /// The blocks on screen, in order.
  final List<PageBlock> shown;

  /// The fields left out of the table rows on screen.
  final Map<TableBlock, Set<TableField>> leftOut;

  /// Whether "Show the rest of this page" is needed: other text, or a field
  /// that was left out.
  final bool hasRest;

  /// Whether the page text on screen says TMUC.
  final bool tmucVisible;

  const _PagePlan({
    required this.ranges,
    required this.shown,
    required this.leftOut,
    required this.hasRest,
    required this.tmucVisible,
  });
}

/// A row of at least 44 px with a label and a chevron that turns when open.
class _ToggleRow extends StatelessWidget {
  final String label;
  final bool open;
  final VoidCallback onTap;
  final Color color;

  const _ToggleRow({
    super.key,
    required this.label,
    required this.open,
    required this.onTap,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      expanded: open,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: AppText.bodyStrong.copyWith(
                    color: color,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              AnimatedRotation(
                turns: open ? 0.5 : 0,
                duration: const Duration(milliseconds: 150),
                child: Icon(Icons.expand_more, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// C. The AI-written description of the pictures on the page.
class _PictureSection extends StatelessWidget {
  final String text;
  final List<QuoteRange> ranges;

  const _PictureSection({required this.text, required this.ranges});

  @override
  Widget build(BuildContext context) {
    final base = AppText.body.copyWith(color: AppColors.inkMuted);
    return Column(
      key: const ValueKey('picture-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Picture Description', style: _headingStyle),
        const SizedBox(height: AppSpacing.s1),
        Text('Written by AI, not by TM', style: _mutedNote),
        const SizedBox(height: AppSpacing.s3),
        _RunningText(
          text: text,
          start: 0,
          ranges: ranges,
          base: base,
          marked: base.copyWith(
            color: AppColors.ink,
            backgroundColor: _markTint,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

/// D. Where the step came from: whether the quote was found, and the quote.
class _WhereFrom extends StatelessWidget {
  final SourceState state;
  final String quote;
  final bool open;
  final VoidCallback onToggle;

  const _WhereFrom({
    required this.state,
    required this.quote,
    required this.open,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final line = switch (state) {
      SourceState.markedInPage => Row(
        key: const ValueKey('found-line-page'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ExcludeSemantics(
            child: Icon(
              Icons.check_circle_outline,
              size: 16,
              color: AppColors.resolvedFg,
            ),
          ),
          const SizedBox(width: AppSpacing.s2),
          Expanded(
            child: Text(
              'Quote found on this TM page',
              style: AppText.body.copyWith(
                color: AppColors.resolvedFg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      SourceState.markedInPicture => Row(
        key: const ValueKey('found-line-picture'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ExcludeSemantics(
            child: Icon(
              Icons.auto_awesome,
              size: 16,
              color: AppColors.inkMuted,
            ),
          ),
          const SizedBox(width: AppSpacing.s2),
          Expanded(
            child: Text(
              'From the picture description (written by AI)',
              style: AppText.body.copyWith(color: AppColors.inkMuted),
            ),
          ),
        ],
      ),
      _ => null,
    };

    return Column(
      key: const ValueKey('where-from'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 1, thickness: 1, color: AppColors.border),
        _ToggleRow(
          key: const ValueKey('where-from-toggle'),
          label: 'Where This Came From',
          open: open,
          onTap: onToggle,
          color: AppColors.ink,
        ),
        if (open) ...[
          if (line != null) ...[line, const SizedBox(height: AppSpacing.s3)],
          Container(
            key: const ValueKey('quote-block'),
            padding: const EdgeInsets.all(AppSpacing.s4),
            decoration: BoxDecoration(
              color: AppColors.surfaceBg,
              borderRadius: AppRadius.brMd,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Quote Used for This Step', style: _mutedLabel),
                const SizedBox(height: AppSpacing.s1),
                Text(
                  quote,
                  key: const ValueKey('quote-text'),
                  style: _bodyStyle.copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Lines of the page in their original order, with tables and flowcharts laid
/// out. [ranges] are offsets in the page text; what they touch is marked.
class _BlockList extends StatelessWidget {
  final List<PageBlock> blocks;
  final List<QuoteRange> ranges;

  /// Fields to leave out of a table row.
  final Map<TableBlock, Set<TableField>> leftOut;

  const _BlockList({
    required this.blocks,
    required this.ranges,
    this.leftOut = const {},
  });

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    var i = 0;
    while (i < blocks.length) {
      final block = blocks[i];
      switch (block) {
        case PlainBlock():
          if (block.line.trim().isEmpty) {
            children.add(const SizedBox(height: AppSpacing.s2));
          } else {
            children.add(
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: _RunningText(
                  text: block.line,
                  start: block.start,
                  ranges: ranges,
                  base: _bodyStyle,
                  marked: _markedStyle,
                ),
              ),
            );
          }
          i++;
        case TableBlock():
          children.add(
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.s2),
              child: _TableRowView(
                block: block,
                marked: markedItems(block, ranges),
                hidden: leftOut[block] ?? const {},
              ),
            ),
          );
          i++;
        case FlowBranchBlock():
          // Branches of the same question, one after another, go together.
          final group = <FlowBranchBlock>[block];
          while (i + group.length < blocks.length) {
            final next = blocks[i + group.length];
            if (next is FlowBranchBlock && next.question == block.question) {
              group.add(next);
            } else {
              break;
            }
          }
          children.add(
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.s2),
              child: _FlowGroup(
                branches: group,
                marked: {
                  for (final b in group)
                    if (blockIsMarked(b, ranges)) b,
                },
              ),
            ),
          );
          i += group.length;
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

/// A line of text where the characters inside [ranges] (offsets in the page
/// text, [start] is where this line starts) are tinted and bold.
class _RunningText extends StatelessWidget {
  final String text;
  final int start;
  final List<QuoteRange> ranges;
  final TextStyle base;
  final TextStyle marked;

  const _RunningText({
    required this.text,
    required this.start,
    required this.ranges,
    required this.base,
    required this.marked,
  });

  @override
  Widget build(BuildContext context) {
    final pieces = <(int, int)>[
      for (final r in ranges)
        if (r.start < start + text.length && r.end > start)
          (math.max(r.start - start, 0), math.min(r.end - start, text.length)),
    ]..sort((a, b) => a.$1.compareTo(b.$1));

    final spans = <InlineSpan>[];
    var at = 0;
    for (final (from, to) in pieces) {
      if (from > at) spans.add(TextSpan(text: text.substring(at, from)));
      final begin = math.max(from, at);
      if (to > begin) {
        spans.add(TextSpan(text: text.substring(begin, to), style: marked));
      }
      at = math.max(at, to);
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return Text.rich(TextSpan(style: base, children: spans));
  }
}

/// The matched item or branch: a white box with a 2 px accent border and a
/// small "This step" label above it.
class _ThisStepBox extends StatelessWidget {
  final Widget child;

  const _ThisStepBox({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.s3,
        vertical: AppSpacing.s2,
      ),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        border: Border.all(color: AppColors.accentStrong, width: 2),
        borderRadius: AppRadius.brSm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ExcludeSemantics(
                child: Icon(
                  Icons.location_on_outlined,
                  size: 14,
                  color: AppColors.accentStrong,
                ),
              ),
              const SizedBox(width: AppSpacing.s1),
              Text(
                'This step',
                style: AppText.caption.copyWith(
                  color: AppColors.accentStrong,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s1),
          child,
        ],
      ),
    );
  }
}

class _TableRowView extends StatelessWidget {
  final TableBlock block;
  final Set<ItemSpan> marked;

  /// Fields that are not shown (see [_leftOutFields]).
  final Set<TableField> hidden;

  const _TableRowView({
    required this.block,
    required this.marked,
    this.hidden = const {},
  });

  @override
  Widget build(BuildContext context) {
    final fields = [
      for (final field in block.fields)
        if (!hidden.contains(field)) field,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var f = 0; f < fields.length; f++) ...[
          if (f > 0)
            const Divider(height: 1, thickness: 1, color: AppColors.border),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.s2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(fields[f].label, style: _mutedLabel),
                const SizedBox(height: AppSpacing.s1),
                for (final item in fields[f].items) ...[
                  if (item != fields[f].items.first)
                    const SizedBox(height: AppSpacing.s1),
                  _item(item),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _item(ItemSpan item) {
    final value = block.line.substring(
      item.start - block.start,
      item.end - block.start,
    );
    final child = Text(value, style: _bodyStyle);
    return marked.contains(item) ? _ThisStepBox(child: child) : child;
  }
}

class _FlowGroup extends StatelessWidget {
  final List<FlowBranchBlock> branches;
  final Set<FlowBranchBlock> marked;

  const _FlowGroup({required this.branches, required this.marked});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          branches.first.question,
          style: _bodyStyle.copyWith(fontWeight: FontWeight.w700),
        ),
        for (final branch in branches) ...[
          const SizedBox(height: AppSpacing.s2),
          marked.contains(branch)
              ? _ThisStepBox(child: _branchRow(branch))
              : _branchRow(branch),
        ],
      ],
    );
  }

  Widget _branchRow(FlowBranchBlock branch) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          branch.answer,
          style: _bodyStyle.copyWith(fontWeight: FontWeight.w700),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: AppSpacing.s2, vertical: 2),
          child: ExcludeSemantics(
            child: Icon(
              Icons.arrow_forward,
              size: 16,
              color: AppColors.inkMuted,
            ),
          ),
        ),
        Expanded(child: Text(branch.result, style: _bodyStyle)),
      ],
    );
  }
}
