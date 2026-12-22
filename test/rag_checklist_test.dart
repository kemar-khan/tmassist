import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tmassist/core/config/rag_config.dart';
import 'package:tmassist/core/services/rag_checklist_service.dart';
import 'package:tmassist/utils/rag_logic.dart';

RagChunk chunk(
  String id,
  String text,
  List<double> vector, {
  List<List<double>> rows = const [],
}) => RagChunk(
  id: id,
  title: 'Title $id',
  source: 'TM Training Deck, p. ${id.substring(1)}',
  text: text,
  vector: vector,
  rows: rows,
);

/// An index with only the pages given, for the search tests.
RagIndex indexOf(List<RagChunk> chunks, {int topK = 1}) => RagIndex(
  embedModel: 'embed',
  genModel: 'gen',
  dim: 2,
  topK: topK,
  maxGap: 7,
  minScore: 0,
  prompt: 'S:{{SOURCES}} T:{{TICKET}}',
  generationConfig: const {},
  chunks: chunks,
);

final index = RagIndex(
  embedModel: 'embed',
  genModel: 'gen',
  dim: 2,
  topK: 1,
  maxGap: 7,
  minScore: 0,
  prompt: 'S:{{SOURCES}} T:{{TICKET}}',
  generationConfig: const {'responseMimeType': 'application/json'},
  chunks: [
    chunk('D61', 'Normal working condition', [0, 1]),
    chunk('D62', 'Optical Cable connected to ONU faulty , try replace', [1, 0]),
    chunk('D63', 'Link Light ON ? No -> Repair internal wiring', [0.6, 0.8]),
    chunk('G62', 'Network congestion', [0, 1]),
  ],
);

Map<String, dynamic> step(String chunkId, String evidence) => {
  'title': 'Replace the cable',
  'action': 'Replace the optical cable.',
  'expected_result': '',
  'if_failed': 'Repair the wiring',
  'chunk_id': chunkId,
  'evidence': evidence,
};

void main() {
  test('finds the closest page and adds its neighbours', () {
    final hits = topHits(index, [2, 0.1]);
    expect(hits.single.chunk.id, 'D62');
    expect(
      [for (final p in withNeighbours(index, hits)) p.id],
      ['D61', 'D62', 'D63'],
    );
  });

  test('keeps verified steps and removes the others', () {
    final result = buildRagChecklist({
      'covered': true,
      'problem': 'No signal',
      'steps': [
        step('D62', 'optical cable connected to ONU faulty, try replace'),
        step('D62', 'replace the splitter now'), // not on the page
        step('D99', 'cut the main power line'), // on no page
        step('D62', 'cable'), // too short
      ],
    }, index.chunks);
    expect(result.covered, isTrue);
    expect(result.removedSteps, 3);
    expect(result.items, hasLength(2));
    expect(result.items.first['source'], 'TM Training Deck, p. 62');
    expect(result.items.first['ifFailed'], 'Repair the wiring');
    expect(result.items.first.containsKey('expected'), isFalse);
    expect(result.items.last['source'], 'TMAssist system rule');
  });

  test('uses the page that really has the evidence', () {
    final result = buildRagChecklist({
      'covered': true,
      'problem': 'No signal',
      'steps': [step('[D61]', 'Repair internal wiring')],
    }, index.chunks);
    expect(result.items.first['source'], 'TM Training Deck, p. 63');
  });

  test('evidence may skip list numbers but may not be invented', () {
    const text =
        '1-Check power supply at RG 2-Reset the RG now 3-Wait 45sec for Solid Green';
    expect(isOnPage('Check power supply at RG Reset the RG now', text), isTrue);
    expect(isOnPage('Check power supply at the splitter box', text), isFalse);
    expect(isOnPage('Reset RG', text), isFalse);
    expect(isOnPage('check power supply at router', text), isTrue);
  });

  test('adds the pages between two nearby hits', () {
    final pages = [
      for (final n in [54, 55, 56, 57, 58, 59, 60, 61, 70])
        chunk('D$n', 'text', [1, 0]),
    ];
    final data = RagIndex(
      embedModel: 'embed',
      genModel: 'gen',
      dim: 2,
      topK: 2,
      maxGap: 7,
      minScore: 0,
      prompt: '',
      generationConfig: const {},
      chunks: pages,
    );
    List<String> around(int a, int b) => [
      for (final p in withNeighbours(data, [
        for (final c in pages)
          if (c.id == 'D$a' || c.id == 'D$b')
            (chunk: c, score: 1.0, found: RagFound.both),
      ]))
        p.id,
    ];
    expect(around(54, 61), hasLength(8));
    expect(around(61, 70), ['D60', 'D61', 'D70']);
  });

  test('no verified step gives the no-match checklist, never an empty one', () {
    for (final answer in [
      {'covered': false, 'problem': '', 'steps': <Object>[]},
      {
        'covered': true,
        'problem': 'x',
        'steps': [step('D62', 'not in the source')],
      },
      <String, dynamic>{},
    ]) {
      final result = buildRagChecklist(answer, index.chunks);
      expect(result.covered, isFalse);
      expect(result.items, isNotEmpty);
    }
  });

  test('two requests make a checklist', () async {
    final paths = <String>[];
    final client = MockClient((request) async {
      paths.add(request.url.path);
      expect(request.headers['x-goog-api-key'], 'test');
      if (request.url.path.endsWith(':batchEmbedContents')) {
        return http.Response(
          jsonEncode({
            'embeddings': [
              {
                'values': [1, 0],
              },
            ],
          }),
          200,
        );
      }
      expect(request.body, contains('LINK light off. No internet'));
      return http.Response(
        jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': 'thinking', 'thought': true},
                  {
                    'text': jsonEncode({
                      'covered': true,
                      'problem': 'No signal',
                      'steps': [step('D62', 'Optical Cable connected')],
                    }),
                  },
                ],
              },
            },
          ],
        }),
        200,
      );
    });
    final result = await RagChecklistService(
      client: client,
      index: index,
      apiKey: 'test',
    ).generate(title: 'LINK light off', description: 'No internet');
    expect(paths, hasLength(2));
    expect(result.problem, 'No signal');
    expect(result.pages, ['D62']);
  });

  group('retry of the checklist request', () {
    final okAnswer = jsonEncode({
      'candidates': [
        {
          'content': {
            'parts': [
              {
                'text': jsonEncode({
                  'covered': true,
                  'problem': 'No signal',
                  'steps': [step('D62', 'Optical Cable connected')],
                }),
              },
            ],
          },
        },
      ],
    });

    /// A client that answers the embed request with [embedStatuses] and the
    /// checklist request with [generateStatuses] (200 when they run out), and
    /// counts both.
    ({MockClient client, List<int> calls}) clientWith({
      List<int> embedStatuses = const [],
      List<int> generateStatuses = const [],
    }) {
      final calls = [0, 0]; // embed, generate
      final client = MockClient((request) async {
        final embed = request.url.path.endsWith(':batchEmbedContents');
        final n = calls[embed ? 0 : 1]++;
        final statuses = embed ? embedStatuses : generateStatuses;
        final status = n < statuses.length ? statuses[n] : 200;
        if (status != 200) return http.Response('{}', status);
        return http.Response(
          embed
              ? jsonEncode({
                  'embeddings': [
                    {
                      'values': [1, 0],
                    },
                  ],
                })
              : okAnswer,
          200,
        );
      });
      return (client: client, calls: calls);
    }

    RagChecklistService serviceWith(MockClient client) => RagChecklistService(
      client: client,
      index: index,
      apiKey: 'test',
      retryPause: Duration.zero,
    );

    test('success on the 4th try', () async {
      final c = clientWith(generateStatuses: [503, 503, 503]);
      final result = await serviceWith(
        c.client,
      ).generate(title: 'LINK light off', description: 'No internet');
      expect(result.problem, 'No signal');
      expect(c.calls, [1, 4]);
    });

    test('4 failures throw, so the caller uses the backup checklist', () async {
      final c = clientWith(generateStatuses: [503, 429, 500, 503]);
      await expectLater(
        serviceWith(
          c.client,
        ).generate(title: 'LINK light off', description: 'No internet'),
        throwsA(isA<RagHttpException>().having((e) => e.status, 'status', 503)),
      );
      expect(c.calls, [1, 4]);
    });

    test('a 400 or 403 is not retried', () async {
      for (final status in [400, 403]) {
        final c = clientWith(generateStatuses: [status]);
        await expectLater(
          serviceWith(
            c.client,
          ).generate(title: 'LINK light off', description: 'No internet'),
          throwsA(
            isA<RagHttpException>().having((e) => e.status, 'status', status),
          ),
        );
        expect(c.calls, [1, 1], reason: 'HTTP $status');
      }
    });

    test('the embed request still has only 2 tries', () async {
      final c = clientWith(embedStatuses: [503, 503, 503]);
      await expectLater(
        serviceWith(
          c.client,
        ).generate(title: 'LINK light off', description: 'No internet'),
        throwsA(isA<RagHttpException>()),
      );
      expect(c.calls, [2, 0]);
    });
  });

  test('a rejected request throws, so the caller can use the fallback', () {
    final service = RagChecklistService(
      client: MockClient((_) async => http.Response('{}', 400)),
      index: index,
      apiKey: 'test',
    );
    expect(
      service.generate(title: 'a', description: 'b'),
      throwsA(isA<RagHttpException>()),
    );
  });

  test('the data file in assets is complete', () {
    final data = RagIndex.fromJson(
      jsonDecode(File(ragAssetPath).readAsStringSync()) as Map<String, dynamic>,
    );
    expect(data.chunks.length, greaterThan(100));
    expect(data.chunks.every((c) => c.vector.length == data.dim), isTrue);
    expect(data.prompt, contains('{{SOURCES}}'));
    expect(data.prompt, contains('{{TICKET}}'));
  });

  group('hybrid search', () {
    test('a page found only because one of its rows matches', () {
      final hybrid = indexOf([
        // The whole page points the other way; one of its rows matches.
        chunk(
          'G56',
          'Table of light problems',
          [0, 1],
          rows: [
            [0, 1],
            [1, 0],
          ],
        ),
        chunk('D63', 'Link Light ON ?', [0.8, 0.6]),
        chunk('D64', 'Something else', [0, 1]),
      ]);
      final hits = topHits(hybrid, [1, 0]);

      expect([for (final h in hits) h.chunk.id], ['G56', 'D63']);
      // The score is the best row, not the whole page (which scores 0).
      expect(hits.first.score, closeTo(1, 1e-9));
      expect(hits.first.found, RagFound.row);
      expect(hits.last.score, closeTo(0.8, 1e-9));
      expect(hits.last.found, RagFound.page);
    });

    test('a page found by both searches appears once', () {
      final hybrid = indexOf([
        chunk(
          'G56',
          'Table',
          [1, 0],
          rows: [
            [1, 0],
          ],
        ),
        chunk('D63', 'Other', [0, 1]),
      ]);
      final hits = topHits(hybrid, [1, 0]);
      expect(hits, hasLength(1));
      expect(hits.single.chunk.id, 'G56');
      expect(hits.single.found, RagFound.both);
    });

    test('without rows it is the plain page search', () {
      final plain = indexOf([
        chunk('D61', 'a', [0, 1]),
        chunk('D62', 'b', [1, 0]),
        chunk('D63', 'c', [0.6, 0.8]),
      ], topK: 2);
      final hits = topHits(plain, [2, 0.1]);
      expect([for (final h in hits) h.chunk.id], ['D62', 'D63']);
      expect(hits.every((h) => h.found == RagFound.both), isTrue);
      expect(hits.first.score, closeTo(2 / math.sqrt(4.01), 1e-9));
    });

    test('an unexpected embedding is still rejected', () {
      expect(() => topHits(index, [1]), throwsFormatException);
      expect(() => topHits(index, [0, 0]), throwsFormatException);
    });

    test('a chunk without "rows" still loads, with an empty list', () {
      final old = RagChunk.fromJson({
        'id': 'D1',
        'title': 't',
        'source': 's',
        'text': 'x',
        'vector': [1, 0],
      });
      expect(old.rows, isEmpty);

      final withRows = RagChunk.fromJson({
        'id': 'D2',
        'title': 't',
        'source': 's',
        'text': 'x',
        'vector': [1, 0],
        'rows': [
          [0, 1],
          [0.5, 0.5],
        ],
      });
      expect(withRows.rows, [
        [0.0, 1.0],
        [0.5, 0.5],
      ]);
    });

    test('the data file has 117 pages, topK 5 and 106 rows', () {
      final data = RagIndex.fromJson(
        jsonDecode(File(ragAssetPath).readAsStringSync())
            as Map<String, dynamic>,
      );
      expect(data.chunks, hasLength(117));
      expect(data.topK, 5);
      expect(data.chunks.fold<int>(0, (sum, c) => sum + c.rows.length), 106);
      expect(
        data.chunks.every((c) => c.rows.every((r) => r.length == data.dim)),
        isTrue,
      );
    });
  });
}
