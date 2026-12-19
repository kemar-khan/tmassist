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
  });

  factory RagChunk.fromJson(Map<String, dynamic> json) => RagChunk(
    id: json['id'] as String,
    title: json['title'] as String,
    source: json['source'] as String,
    text: json['text'] as String,
    vector: [for (final v in json['vector'] as List) (v as num).toDouble()],
  );

  /// Document letter and PDF page number, for example `D63`.
  final String id;
  final String title;

  /// Shown to the technician, for example "TM Training Deck, p. 63".
  final String source;
  final String text;
  final List<double> vector;
}

/// The content of `rag_index.json`.
class RagIndex {
  const RagIndex({
    required this.embedModel,
    required this.genModel,
    required this.dim,
    required this.topK,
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
  final int topK;
  final double minScore;
  final String prompt;
  final Map<String, dynamic> generationConfig;
  final List<RagChunk> chunks;
}

typedef RagHit = ({RagChunk chunk, double score});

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

/// The [RagIndex.topK] pages closest in meaning to [query] (cosine similarity).
List<RagHit> topHits(RagIndex index, List<double> query) {
  final length = math.sqrt(query.fold<double>(0, (sum, v) => sum + v * v));
  if (query.length != index.dim || length == 0) {
    throw const FormatException('Unexpected embedding');
  }

  final hits = <RagHit>[];
  for (final chunk in index.chunks) {
    var dot = 0.0;
    for (var i = 0; i < query.length; i++) {
      dot += query[i] * chunk.vector[i];
    }
    hits.add((chunk: chunk, score: dot / length));
  }
  hits.sort((a, b) => b.score.compareTo(a.score));
  return hits.take(index.topK).toList();
}

/// The hits plus the page before and after each one, because a procedure can
/// continue on the next page. In document order.
List<RagChunk> withNeighbours(RagIndex index, List<RagHit> hits) {
  final ids = <String>{};
  for (final hit in hits) {
    final id = hit.chunk.id;
    final page = int.parse(id.substring(1));
    for (final p in [page - 1, page, page + 1]) {
      ids.add('${id[0]}$p');
    }
  }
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

/// Lower case, with punctuation and line breaks turned into single spaces.
String normalizeForMatch(String text) =>
    text.toLowerCase().replaceAll(_notWord, ' ').trim();

const _systemSource = 'TMAssist system rule';

/// Turns Gemini's answer into a checklist. A step is kept only when its page
/// was given to Gemini and its evidence (at least 3 words) is really on that
/// page.
RagChecklist buildRagChecklist(
  Map<String, dynamic> answer,
  List<RagChunk> pages, {
  List<String> hitIds = const [],
}) {
  final steps = answer['covered'] == true && answer['steps'] is List
      ? answer['steps'] as List
      : const [];
  final byId = {for (final p in pages) p.id: p};

  final items = <Map<String, Object>>[];
  var removed = 0;
  for (final step in steps) {
    String field(String key) =>
        step is Map ? (step[key] ?? '').toString().trim() : '';

    final page = byId[field('chunk_id')];
    final evidence = normalizeForMatch(field('evidence'));
    final verified =
        page != null &&
        field('action').isNotEmpty &&
        evidence.split(' ').length >= 3 &&
        normalizeForMatch(page.text).contains(evidence);
    if (!verified) {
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
  'title': 'Escalate if not solved',
  'detail':
      'If the problem is still not solved, escalate to the TM technical team.',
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
