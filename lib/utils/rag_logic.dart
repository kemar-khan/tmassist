// The parts of the RAG checklist that need no network: searching the TM pages,
// building the prompt and checking every step against its source. It mirrors
// rag.py, which was used to test the pipeline.

import 'dart:math' as math;

/// One page of a TM document.
class RagChunk {
  const RagChunk({
    required this.id,
    required this.title,
    required this.source,
    required this.text,
    required this.vector,
    this.rows = const [],
  });

  factory RagChunk.fromJson(Map<String, dynamic> json) => RagChunk(
    id: json['id'] as String,
    title: json['title'] as String,
    source: json['source'] as String,
    text: json['text'] as String,
    vector: [for (final v in json['vector'] as List) (v as num).toDouble()],
    // An older data file has no rows.
    rows: [
      for (final row in (json['rows'] as List?) ?? const [])
        [for (final v in row as List) (v as num).toDouble()],
    ],
  );

  /// Document letter and PDF page number, for example `D63`.
  final String id;
  final String title;

  /// Shown to the technician, for example "TM Training Deck, p. 63".
  final String source;
  final String text;
  final List<double> vector;

  /// One embedding for each row of a table on the page (empty for most
  /// pages), so one row of a long table can be found on its own.
  final List<List<double>> rows;
}

/// The content of `rag_index.json`.
class RagIndex {
  const RagIndex({
    required this.embedModel,
    required this.genModel,
    required this.dim,
    required this.topK,
    required this.maxGap,
    required this.minScore,
    required this.prompt,
    required this.generationConfig,
    required this.chunks,
  });

  factory RagIndex.fromJson(Map<String, dynamic> json) => RagIndex(
    embedModel: json['embedModel'] as String,
    genModel: json['genModel'] as String,
    dim: json['dim'] as int,
    topK: json['topK'] as int,
    maxGap: json['maxGap'] as int,
    minScore: (json['minScore'] as num).toDouble(),
    prompt: json['prompt'] as String,
    generationConfig: json['generationConfig'] as Map<String, dynamic>,
    chunks: [
      for (final c in json['chunks'] as List)
        RagChunk.fromJson(c as Map<String, dynamic>),
    ],
  );

  final String embedModel;
  final String genModel;
  final int dim;

  /// How many pages EACH of the two searches (whole page, best of page and
  /// rows) takes.
  final int topK;

  /// Pages between two found pages at most this far apart are also used.
  final int maxGap;
  final double minScore;
  final String prompt;
  final Map<String, dynamic> generationConfig;
  final List<RagChunk> chunks;
}

/// How [topHits] found a page: by its whole text, by a row of a table on it
/// (its whole text was not close enough), or by both searches.
enum RagFound { page, row, both }

/// A found page. [score] is the best of the whole page and its rows.
typedef RagHit = ({RagChunk chunk, double score, RagFound found});

/// The result for one ticket.
class RagChecklist {
  const RagChecklist({
    required this.covered,
    required this.problem,
    required this.items,
    this.pages = const [],
    this.removedSteps = 0,
  });

  /// False when the TM documents do not cover the problem.
  final bool covered;
  final String problem;

  /// Ready to save in `checklistItems`. Never empty.
  final List<Map<String, Object>> items;

  /// Ids of the pages the search found, best first.
  final List<String> pages;

  /// Steps dropped because their source could not be confirmed.
  final int removedSteps;
}

/// Hybrid search, the same as rag.py. Each page has a page score (cosine
/// similarity of [query] with the whole page) and a best score (the highest of
/// the page score and the scores of its table rows). The hits are the union of
/// the [RagIndex.topK] pages by page score and the [RagIndex.topK] pages by best
/// score. Each hit's score is its best score, and the list is sorted by it,
/// highest first. A page without rows is scored as a whole page only, so with no
/// rows at all the result is the plain page search.
List<RagHit> topHits(RagIndex index, List<double> query) {
  final length = math.sqrt(query.fold<double>(0, (sum, v) => sum + v * v));
  if (query.length != index.dim || length == 0) {
    throw const FormatException('Unexpected embedding');
  }

  double cosine(List<double> vector) {
    var dot = 0.0;
    for (var i = 0; i < query.length; i++) {
      dot += query[i] * vector[i];
    }
    return dot / length;
  }

  final count = index.chunks.length;
  final page = List<double>.filled(count, 0);
  final best = List<double>.filled(count, 0);
  for (var i = 0; i < count; i++) {
    final chunk = index.chunks[i];
    page[i] = cosine(chunk.vector);
    var top = page[i];
    for (final row in chunk.rows) {
      top = math.max(top, cosine(row));
    }
    best[i] = top;
  }

  // Highest score first; equal scores keep the order of the pages.
  int byScore(List<double> scores, int a, int b) {
    final order = scores[b].compareTo(scores[a]);
    return order != 0 ? order : a.compareTo(b);
  }

  List<int> topPages(List<double> scores) => ([
    for (var i = 0; i < count; i++) i,
  ]..sort((a, b) => byScore(scores, a, b))).take(index.topK).toList();

  final byPage = topPages(page).toSet();
  final byBest = topPages(best).toSet();
  final found = {...byPage, ...byBest}.toList()
    ..sort((a, b) => byScore(best, a, b));

  return [
    for (final i in found)
      (
        chunk: index.chunks[i],
        score: best[i],
        found: !byPage.contains(i)
            ? RagFound.row
            : (byBest.contains(i) ? RagFound.both : RagFound.page),
      ),
  ];
}

/// The hits, the page before and after each one, and the pages between two
/// nearby hits, because a procedure can continue over several pages. In
/// document order.
List<RagChunk> withNeighbours(RagIndex index, List<RagHit> hits) {
  final found = <String, List<int>>{};
  for (final hit in hits) {
    final id = hit.chunk.id;
    found.putIfAbsent(id[0], () => []).add(int.parse(id.substring(1)));
  }

  final ids = <String>{};
  found.forEach((doc, numbers) {
    numbers.sort();
    for (var i = 0; i < numbers.length; i++) {
      final page = numbers[i];
      ids.addAll(['$doc${page - 1}', '$doc$page', '$doc${page + 1}']);
      if (i + 1 < numbers.length && numbers[i + 1] - page <= index.maxGap) {
        for (var p = page; p < numbers[i + 1]; p++) {
          ids.add('$doc$p');
        }
      }
    }
  });
  return [
    for (final chunk in index.chunks)
      if (ids.contains(chunk.id)) chunk,
  ];
}

String buildRagPrompt(RagIndex index, List<RagChunk> pages, String ticket) {
  final sources = [
    for (final p in pages) '[${p.id}] ${p.title}\n${p.text}',
  ].join('\n\n');
  return index.prompt
      .replaceAll('{{SOURCES}}', sources)
      .replaceAll('{{TICKET}}', ticket);
}

final _notWord = RegExp(r'[^\p{L}\p{N}_]+', unicode: true);

final _router = RegExp(r'\brouter\b');

/// Lower case, with punctuation and line breaks turned into single spaces. TM
/// calls the router the RG, so both words count as the same.
String normalizeForMatch(String text) => text
    .toLowerCase()
    .replaceAll(_notWord, ' ')
    .trim()
    .replaceAll(_router, 'rg');

/// True if at least 80% of [evidence] is in [text] in runs of 3 or more words.
/// A copied phrase can skip a list number ("2-Reset RG"); invented text still
/// fails.
bool isOnPage(String evidence, String text) {
  final words = normalizeForMatch(evidence).split(' ');
  if (words.length < 3) return false;
  final page = ' ${normalizeForMatch(text)} ';
  var found = 0;
  var i = 0;
  while (i < words.length) {
    var j = i;
    while (j < words.length &&
        page.contains(' ${words.sublist(i, j + 1).join(' ')} ')) {
      j++;
    }
    if (j - i >= 3) {
      found += j - i;
      i = j;
    } else {
      i++;
    }
  }
  return found >= 0.8 * words.length;
}

const _systemSource = 'TMAssist system rule';

/// Turns Gemini's answer into a checklist. A step is kept only when its
/// evidence is really on a page that was given to Gemini.
RagChecklist buildRagChecklist(
  Map<String, dynamic> answer,
  List<RagChunk> pages, {
  List<String> hitIds = const [],
}) {
  final steps = answer['covered'] == true && answer['steps'] is List
      ? answer['steps'] as List
      : const [];

  final items = <Map<String, Object>>[];
  var removed = 0;
  for (final step in steps) {
    String field(String key) =>
        step is Map ? (step[key] ?? '').toString().trim() : '';

    RagChunk? page;
    if (field('action').isNotEmpty) {
      // If Gemini names the wrong page, use the page that has the evidence.
      final id = field('chunk_id').replaceAll(RegExp(r'[\[\]\s]'), '');
      final ordered = [
        ...pages.where((p) => p.id == id),
        ...pages.where((p) => p.id != id),
      ];
      for (final p in ordered) {
        if (isOnPage(field('evidence'), p.text)) {
          page = p;
          break;
        }
      }
    }
    if (page == null) {
      removed++;
      continue;
    }
    items.add({
      'title': field('title').isEmpty ? field('action') : field('title'),
      'detail': field('action'),
      if (field('expected_result').isNotEmpty)
        'expected': field('expected_result'),
      if (field('if_failed').isNotEmpty) 'ifFailed': field('if_failed'),
      'source': page.source,
      'evidence': field('evidence'),
    });
  }

  if (items.isEmpty) return noMatchChecklist(hitIds, removedSteps: removed);

  items.add(_escalate);
  final problem = (answer['problem'] ?? '').toString().trim();
  return RagChecklist(
    covered: true,
    problem: problem.isEmpty ? 'Reported problem' : problem,
    items: items,
    pages: hitIds,
    removedSteps: removed,
  );
}

const _escalate = <String, Object>{
  'title': 'If not solved, inform your supervisor',
  'detail':
      'Write what you checked and found in the report notes, then inform your '
      'supervisor.',
  'source': _systemSource,
};

/// Used when the TM documents do not cover the problem. It still has steps,
/// because the service report opens only after a checklist is completed.
RagChecklist noMatchChecklist(List<String> hitIds, {int removedSteps = 0}) =>
    RagChecklist(
      covered: false,
      problem: 'No matching TM procedure found',
      items: const [
        {
          'title': 'Diagnose on site',
          'detail':
              'The TM documents do not cover this problem. Diagnose it on '
              'site and write what you find in the report notes.',
          'source': _systemSource,
        },
        _escalate,
      ],
      pages: hitIds,
      removedSteps: removedSteps,
    );
