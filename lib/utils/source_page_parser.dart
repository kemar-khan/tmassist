// Reads the text of one TM page for the source sheet: splits off the picture
// description, finds table rows and flowchart branches, and finds where the
// quote of a checklist step is on the page. Pure Dart (no Flutter), and it
// never changes the text: every block keeps its original line, so the blocks
// always rebuild the page exactly.

import 'rag_logic.dart' show normalizeForMatch;

/// Marks the start of the AI-written picture description in a page's text.
const pictureMarker = '\nPictures on the page: ';

/// A page's text split in two.
typedef SplitPage = ({String pageText, String? picture});

/// The page text and the picture description (null when the page has none).
/// Split on the first [pictureMarker].
SplitPage splitPageText(String raw) {
  final i = raw.indexOf(pictureMarker);
  if (i < 0) return (pageText: raw, picture: null);
  return (
    pageText: raw.substring(0, i),
    picture: raw.substring(i + pictureMarker.length),
  );
}

/// The reverse of [splitPageText].
String joinPageText(String pageText, String? picture) =>
    picture == null ? pageText : '$pageText$pictureMarker$picture';

/// One line of a page. [start] is its offset in the page text.
sealed class PageBlock {
  const PageBlock(this.line, this.start);

  final String line;
  final int start;

  int get end => start + line.length;

  /// The line exactly as it was on the page.
  String toOriginalText() => line;
}

/// Normal text, a blank line, or anything that is not clearly a table row or
/// a flowchart branch.
class PlainBlock extends PageBlock {
  const PlainBlock(super.line, super.start);
}

/// A piece of a table value: a numbered item ("2-Turn ON power switch") or
/// the whole value. [start] and [end] are offsets in the page text.
class ItemSpan {
  const ItemSpan(this.start, this.end, {required this.numbered});

  final int start;
  final int end;
  final bool numbered;
}

/// One "Label: value" of a table row.
class TableField {
  const TableField({
    required this.label,
    required this.value,
    required this.labelStart,
    required this.valueStart,
    required this.items,
  });

  final String label;
  final String value;
  final int labelStart;
  final int valueStart;

  /// The numbered items of the value, or the whole value as one item.
  final List<ItemSpan> items;

  int get valueEnd => valueStart + value.length;
}

/// A table row: one line of "Label: value | Label: value | ...".
class TableBlock extends PageBlock {
  const TableBlock(super.line, super.start, this.fields);

  final List<TableField> fields;
}

/// A flowchart branch: a question ending in "?", an answer, "->" and a
/// result (for example `ONU LED Power can 'ON' ? No -> Change power adapter`).
class FlowBranchBlock extends PageBlock {
  const FlowBranchBlock(
    super.line,
    super.start, {
    required this.question,
    required this.answer,
    required this.result,
  });

  final String question;
  final String answer;
  final String result;
}

/// The blocks of [pageText], one per line, in order. Joining their lines with
/// a line break gives [pageText] again.
List<PageBlock> parsePageText(String pageText) {
  final blocks = <PageBlock>[];
  var position = 0;
  for (final line in pageText.split('\n')) {
    blocks.add(_classify(line, position));
    position += line.length + 1;
  }
  return blocks;
}

/// The text the [blocks] were made from.
String pageTextFromBlocks(List<PageBlock> blocks) =>
    blocks.map((b) => b.toOriginalText()).join('\n');

PageBlock _classify(String line, int start) {
  final fields = _tableFields(line, start);
  if (fields != null) return TableBlock(line, start, fields);
  final branch = _flowBranch(line, start);
  if (branch != null) return branch;
  return PlainBlock(line, start);
}

final _fieldPattern = RegExp(r'^([^:|]{1,40}):(?:\s(.*))?$');

/// The fields of a table row, or null when the line is not clearly one: at
/// least 2 segments split on " | ", and every segment is "Label: value" with a
/// short label.
List<TableField>? _tableFields(String line, int start) {
  final segments = line.split(' | ');
  if (segments.length < 2) return null;

  final fields = <TableField>[];
  var position = start;
  for (final segment in segments) {
    final match = _fieldPattern.firstMatch(segment);
    if (match == null || match.group(1)!.trim().isEmpty) return null;
    final value = match.group(2) ?? '';
    final valueStart = position + segment.length - value.length;
    fields.add(
      TableField(
        label: match.group(1)!,
        value: value,
        labelStart: position,
        valueStart: valueStart,
        items: _items(value, valueStart),
      ),
    );
    position += segment.length + 3; // " | "
  }
  return fields;
}

final _firstItem = RegExp(r'^1-');
final _nextItem = RegExp(r' (\d{1,2})-(?=\S)');

/// A value that starts with "1-" and has later items "2-", "3-" ... in order
/// is split into those items; anything else is one item. The only thing left
/// out of the items is the space between them.
List<ItemSpan> _items(String value, int base) {
  ItemSpan whole() => ItemSpan(base, base + value.length, numbered: false);
  if (!_firstItem.hasMatch(value)) return [whole()];

  final starts = <int>[0];
  var expected = 2;
  var from = 0;
  while (true) {
    RegExpMatch? next;
    for (final m in _nextItem.allMatches(value, from)) {
      if (int.parse(m.group(1)!) == expected) {
        next = m;
        break;
      }
    }
    if (next == null) break;
    starts.add(next.start + 1);
    from = next.end;
    expected++;
  }
  if (starts.length < 2) {
    return [ItemSpan(base, base + value.length, numbered: true)];
  }

  return [
    for (var i = 0; i < starts.length; i++)
      ItemSpan(
        base + starts[i],
        base + (i + 1 < starts.length ? starts[i + 1] - 1 : value.length),
        numbered: true,
      ),
  ];
}

final _branchPattern = RegExp(r'^\s*(.+?\?)\s+(.+?)\s*->\s*(\S.*)$');
final _answerPattern = RegExp(r'^[A-Za-z/]+(?: [A-Za-z/]+){0,2}$');

FlowBranchBlock? _flowBranch(String line, int start) {
  final match = _branchPattern.firstMatch(line);
  if (match == null) return null;
  final answer = match.group(2)!.trim();
  if (!_answerPattern.hasMatch(answer)) return null;
  return FlowBranchBlock(
    line,
    start,
    question: match.group(1)!.trim(),
    answer: answer,
    result: match.group(3)!.trim(),
  );
}

/// A piece of the page text, as offsets (end is not included).
class QuoteRange {
  const QuoteRange(this.start, this.end);

  final int start;
  final int end;

  @override
  bool operator ==(Object other) =>
      other is QuoteRange && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'QuoteRange($start, $end)';
}

class _Token {
  const _Token(this.norm, this.start, this.end);

  final String norm;
  final int start;
  final int end;
}

final _wordPattern = RegExp(r'[\p{L}\p{N}_]+', unicode: true);

/// The words of [text] with their offsets. The words are normalised with
/// [normalizeForMatch], so case and punctuation do not matter and "router"
/// and "RG" are the same word.
List<_Token> _tokens(String text) => [
  for (final m in _wordPattern.allMatches(text))
    _Token(normalizeForMatch(m[0]!), m.start, m.end),
];

final _marker = RegExp(r'^\d{1,2}[-.)](?!\d)');

/// Offsets in [text] of the numbers that are real list markers: at the start
/// of a line, at the start of a table value, or at the start of a numbered
/// item of a table value, directly followed by "-", "." or ")". Every other
/// number is part of the text ("LAN 1", "command 2", "45sec", an IP address).
Set<int> _markerOffsets(String text) {
  final offsets = <int>{};
  for (final block in parsePageText(text)) {
    final line = block.line;
    final lead = line.length - line.trimLeft().length;
    if (_marker.hasMatch(line.substring(lead))) offsets.add(block.start + lead);
    if (block is TableBlock) {
      for (final field in block.fields) {
        if (_marker.hasMatch(field.value)) offsets.add(field.valueStart);
        for (final item in field.items) {
          if (item.numbered) offsets.add(item.start);
        }
      }
    }
  }
  return offsets;
}

/// Whether the quote word [token] may be a list marker ("2-Turn ON", "1. Cable",
/// "3) Wait"): one or two digits, right after the start or a space, directly
/// followed by "-", "." or ")" and not by another digit.
bool _quoteMarker(String quote, _Token token) {
  if (token.norm.length > 2 || int.tryParse(token.norm) == null) return false;
  if (token.start > 0 && quote[token.start - 1].trim().isNotEmpty) {
    return false;
  }
  if (token.end >= quote.length) return false;
  if (!'-.)'.contains(quote[token.end])) return false;
  final after = token.end + 1;
  return after >= quote.length || !RegExp(r'\d').hasMatch(quote[after]);
}

/// Where [quote] is in [text], as ranges of [text], or null when it cannot be
/// marked safely: it is not there, it is there more than once, or it has
/// fewer than 3 words.
///
/// Every word of the quote must be on the page, in order and next to each
/// other. Case, punctuation and line breaks do not matter, and "router" and
/// "RG" are the same word. Only real list markers may be left out, on either
/// side (see [_markerOffsets]); every other number has to match. The ranges
/// are the pieces of the match: a new piece starts after a line break or a
/// list marker that was left out.
List<QuoteRange>? locateQuote(String quote, String text) {
  if (normalizeForMatch(quote).split(' ').length < 3) return null;

  final q = _tokens(quote);
  final p = _tokens(text);
  if (q.isEmpty || p.isEmpty) return null;

  final offsets = _markerOffsets(text);
  final pageMarkers = {
    for (var i = 0; i < p.length; i++)
      if (offsets.contains(p[i].start)) i,
  };
  final quoteMarkers = {
    for (var i = 0; i < q.length; i++)
      if (_quoteMarker(quote, q[i])) i,
  };

  final failed = <int>{};
  List<int>? align(int qi, int pi) {
    if (qi == q.length) return const [];
    if (pi >= p.length) return null;
    final key = qi * (p.length + 1) + pi;
    if (failed.contains(key)) return null;

    if (q[qi].norm == p[pi].norm) {
      final rest = align(qi + 1, pi + 1);
      if (rest != null) return [pi, ...rest];
    }
    if (pageMarkers.contains(pi)) {
      final rest = align(qi, pi + 1);
      if (rest != null) return rest;
    }
    if (quoteMarkers.contains(qi)) {
      final rest = align(qi + 1, pi);
      if (rest != null) return rest;
    }
    failed.add(key);
    return null;
  }

  // One match for each place the quote starts; more than one place is not
  // safe to mark. List markers are not part of the quote, so a place is the
  // same place whether or not the quote wrote its marker, and the marker is
  // never inside a marked range.
  final matches = <int, List<int>>{};
  for (var start = 0; start < p.length; start++) {
    final found = align(0, start);
    if (found == null) continue;
    final words = [
      for (final i in found)
        if (!pageMarkers.contains(i)) i,
    ];
    if (words.isNotEmpty) matches.putIfAbsent(words.first, () => words);
  }
  if (matches.length != 1) return null;

  final matched = matches.values.single;
  final ranges = <QuoteRange>[];
  var runStart = p[matched.first].start;
  var runEnd = p[matched.first].end;
  for (var i = 1; i < matched.length; i++) {
    final previous = p[matched[i - 1]];
    final token = p[matched[i]];
    final joined =
        matched[i] == matched[i - 1] + 1 &&
        !text.substring(previous.end, token.start).contains('\n');
    if (joined) {
      runEnd = token.end;
    } else {
      ranges.add(QuoteRange(runStart, runEnd));
      runStart = token.start;
      runEnd = token.end;
    }
  }
  ranges.add(QuoteRange(runStart, runEnd));
  return ranges;
}

/// What the source sheet shows.
enum SourceState {
  /// The page text is missing or empty.
  unavailable,

  /// The step has no quote: the full text, with no marks.
  noQuote,

  /// The quote is in the page text.
  markedInPage,

  /// The quote is only in the picture description.
  markedInPicture,

  /// The quote could not be marked safely.
  notMarked,
}

/// A page ready for the sheet.
class SourceAnalysis {
  const SourceAnalysis({
    required this.state,
    required this.blocks,
    required this.picture,
    this.pageRanges = const [],
    this.pictureRanges = const [],
  });

  final SourceState state;

  /// The blocks of the page text, in order (empty when unavailable).
  final List<PageBlock> blocks;

  /// The picture description, or null.
  final String? picture;

  /// Where the quote is in the page text (when [state] is markedInPage).
  final List<QuoteRange> pageRanges;

  /// Where the quote is in the picture description (markedInPicture).
  final List<QuoteRange> pictureRanges;
}

/// Decides what the sheet shows for the page text [raw] and the [evidence]
/// (the quote). The page text wins when the quote is in both places.
SourceAnalysis analyseSource({required String? raw, required String evidence}) {
  if (raw == null || raw.trim().isEmpty) {
    return const SourceAnalysis(
      state: SourceState.unavailable,
      blocks: [],
      picture: null,
    );
  }

  final split = splitPageText(raw);
  final blocks = parsePageText(split.pageText);
  final picture = split.picture;
  final quote = evidence.trim();

  if (quote.isEmpty) {
    return SourceAnalysis(
      state: SourceState.noQuote,
      blocks: blocks,
      picture: picture,
    );
  }

  final inPage = locateQuote(quote, split.pageText);
  if (inPage != null) {
    return SourceAnalysis(
      state: SourceState.markedInPage,
      blocks: blocks,
      picture: picture,
      pageRanges: inPage,
    );
  }

  final inPicture = picture == null ? null : locateQuote(quote, picture);
  if (inPicture != null) {
    return SourceAnalysis(
      state: SourceState.markedInPicture,
      blocks: blocks,
      picture: picture,
      pictureRanges: inPicture,
    );
  }

  return SourceAnalysis(
    state: SourceState.notMarked,
    blocks: blocks,
    picture: picture,
  );
}

bool _overlaps(QuoteRange range, int start, int end) =>
    range.start < end && range.end > start;

/// Whether any of [ranges] touches [block].
bool blockIsMarked(PageBlock block, List<QuoteRange> ranges) =>
    block.line.trim().isNotEmpty &&
    ranges.any((r) => _overlaps(r, block.start, block.end));

/// The items of [block] to mark: each numbered item (or whole value) that a
/// range touches. A range that touches only a label marks that field's whole
/// value.
Set<ItemSpan> markedItems(TableBlock block, List<QuoteRange> ranges) {
  final marked = <ItemSpan>{};
  for (final field in block.fields) {
    final hit = [
      for (final item in field.items)
        if (ranges.any((r) => _overlaps(r, item.start, item.end))) item,
    ];
    if (hit.isNotEmpty) {
      marked.addAll(hit);
    } else if (ranges.any(
      (r) => _overlaps(r, field.labelStart, field.valueStart),
    )) {
      marked.addAll(field.items);
    }
  }
  return marked;
}
