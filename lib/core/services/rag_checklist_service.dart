import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import '../../config/app_constants.dart';
import '../../utils/gemini_retry.dart';
import '../../utils/rag_logic.dart';
import '../config/rag_config.dart';

/// The Gemini API answered with an error status.
class RagHttpException implements Exception {
  const RagHttpException(this.status);

  final int status;

  @override
  String toString() => 'Gemini answered with HTTP $status';
}

/// Makes a checklist from the TM documents: embed the ticket, find the closest
/// TM pages on the phone, let Gemini write steps from those pages, then check
/// every step against its page. Two Gemini requests per checklist.
///
/// Throws when Gemini cannot be reached; the caller then uses the two system
/// steps. It calls the REST API because the google_generative_ai package
/// has no setting for the thinking level.
class RagChecklistService {
  RagChecklistService({
    http.Client? client,
    RagIndex? index,
    String? apiKey,
    Duration? retryPause,
  }) : _client = client ?? http.Client(),
       _index = index,
       _retryPause = retryPause ?? ragGenerateRetryPause,
       _apiKey = apiKey ?? AppConstants.geminiApiKey;

  final http.Client _client;
  final RagIndex? _index;
  final String _apiKey;
  final Duration _retryPause;

  static RagIndex? _cached;

  static Future<RagIndex> _loadIndex() async => _cached ??= RagIndex.fromJson(
    jsonDecode(await rootBundle.loadString(ragAssetPath))
        as Map<String, dynamic>,
  );

  /// The text of the TM page whose `source` is [source], from the data file
  /// (loaded once and cached, no network), or null when there is no such page
  /// or the file cannot be read.
  static Future<String?> pageTextForSource(String source) async {
    try {
      final index = await _loadIndex();
      for (final chunk in index.chunks) {
        if (chunk.source == source) return chunk.text;
      }
    } catch (_) {}
    return null;
  }

  /// The title of the TM page whose `source` is [source], from the data file
  /// (loaded once and cached, no network), or null when there is no such page
  /// or the file cannot be read.
  static Future<String?> pageTitleForSource(String source) async {
    try {
      final index = await _loadIndex();
      for (final chunk in index.chunks) {
        if (chunk.source == source) return chunk.title;
      }
    } catch (_) {}
    return null;
  }

  /// Only the title and description are sent, never the customer's details.
  Future<RagChecklist> generate({
    required String title,
    required String description,
  }) async {
    try {
      final index = _index ?? await _loadIndex();
      final ticket = '${title.trim()}. ${description.trim()}';

      final query = await withGeminiRetry(
        () => _embed(index, ticket),
        label: 'rag-embed',
        isRetryable: _isRetryable,
      ).timeout(ragEmbedTimeout);

      final hits = topHits(index, query);
      final hitIds = [for (final h in hits) h.chunk.id];
      _log(
        'pages: ${[for (final h in hits) '${h.chunk.id} ${h.score.toStringAsFixed(3)} ${h.found.name}']}',
      );
      if (hits.first.score < index.minScore) return noMatchChecklist(hitIds);

      final pages = withNeighbours(index, hits);
      final answer = await withGeminiRetry(
        () => _ask(index, buildRagPrompt(index, pages, ticket)),
        label: 'rag-checklist',
        isRetryable: _isRetryable,
        maxAttempts: ragGenerateTries,
        pause: _retryPause,
        backoff: 2,
      ).timeout(ragGenerateTimeout);

      final result = buildRagChecklist(answer, pages, hitIds: hitIds);
      _log(
        'covered=${result.covered} steps=${result.items.length} '
        'removed=${result.removedSteps}',
      );
      return result;
    } finally {
      _client.close();
    }
  }

  Future<List<double>> _embed(RagIndex index, String ticket) async {
    final json = await _post(index.embedModel, 'batchEmbedContents', {
      'requests': [
        {
          'model': 'models/${index.embedModel}',
          'content': {
            'parts': [
              {'text': 'task: search result | query: $ticket'},
            ],
          },
          'outputDimensionality': index.dim,
        },
      ],
    });
    final values = (json['embeddings'] as List).first['values'] as List;
    return [for (final v in values) (v as num).toDouble()];
  }

  Future<Map<String, dynamic>> _ask(RagIndex index, String prompt) async {
    final json = await _post(index.genModel, 'generateContent', {
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': prompt},
          ],
        },
      ],
      'generationConfig': index.generationConfig,
    });
    final parts =
        (json['candidates'] as List).first['content']['parts'] as List;
    final text = [
      for (final p in parts)
        if (p['thought'] != true) p['text'] ?? '',
    ].join();
    return jsonDecode(text) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> _post(
    String model,
    String method,
    Map<String, Object?> body,
  ) async {
    final response = await _client.post(
      Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$model:$method',
      ),
      headers: {'Content-Type': 'application/json', 'x-goog-api-key': _apiKey},
      body: jsonEncode(body),
    );
    if (response.statusCode != 200) {
      throw RagHttpException(response.statusCode);
    }
    return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  }

  static bool _isRetryable(Object error) => error is RagHttpException
      ? const {429, 500, 503}.contains(error.status)
      : isRetryableGeminiError(error);

  static void _log(String message) {
    if (kDebugMode) debugPrint('[RAG] $message');
  }
}
