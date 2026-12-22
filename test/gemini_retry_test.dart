import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_generative_ai/google_generative_ai.dart';
import 'package:tmassist/utils/gemini_retry.dart';
import 'package:tmassist/utils/slow_hint.dart';

void main() {
  const pause = Duration(milliseconds: 5);

  // How many times the call ran for a list of failures (then success).
  Future<int> run(List<Object> failures) async {
    var calls = 0;
    try {
      await withGeminiRetry<int>(
        () async {
          final i = calls++;
          if (i < failures.length) throw failures[i];
          return 1;
        },
        label: 'test',
        pause: pause,
      );
    } catch (_) {}
    return calls;
  }

  test('retries once on 503', () async {
    expect(
      await run([GenerativeAIException('Server Error [503]: overloaded')]),
      2,
    );
  });

  test('retries once on 429 (resource exhausted)', () async {
    expect(
      await run([
        ServerException('Resource has been exhausted (e.g. check quota).'),
      ]),
      2,
    );
  });

  test('retries once on a network error', () async {
    expect(await run([const SocketException('down')]), 2);
  });

  test('does not retry on a timeout', () async {
    expect(await run([TimeoutException('slow')]), 1);
  });

  test('does not retry on 400, a bad key or other errors', () async {
    expect(
      await run([ServerException('Request contains an invalid argument.')]),
      1,
    );
    expect(await run([InvalidApiKey('API key not valid')]), 1);
    expect(await run([GenerativeAIException('Server Error [500]: boom')]), 1);
    expect(await run([StateError('x')]), 1);
  });

  test('at most one retry; the second failure is thrown', () async {
    var calls = 0;
    await expectLater(
      withGeminiRetry<int>(
        () async {
          calls++;
          throw GenerativeAIException('Server Error [503]: busy');
        },
        label: 'test',
        pause: pause,
      ),
      throwsA(isA<GenerativeAIException>()),
    );
    expect(calls, 2);
  });

  test('a retry that works returns its value', () async {
    var calls = 0;
    final v = await withGeminiRetry<int>(
      () async {
        if (calls++ == 0) throw GenerativeAIException('Server Error [503]: x');
        return 42;
      },
      label: 'test',
      pause: pause,
    );
    expect(v, 42);
  });

  test('waits the pause before retrying', () async {
    final watch = Stopwatch()..start();
    var calls = 0;
    await withGeminiRetry<int>(
      () async {
        if (calls++ == 0) throw const SocketException('x');
        return 1;
      },
      label: 'test',
      pause: const Duration(milliseconds: 80),
    );
    expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(70));
  });

  group('longer retry (maxAttempts and backoff)', () {
    final busy = GenerativeAIException('Server Error [503]: busy');

    test('success on the 4th try, waiting 2, 4 and 8 seconds', () async {
      final waits = <Duration>[];
      var calls = 0;
      final v = await withGeminiRetry<int>(
        () async {
          if (calls++ < 3) throw busy;
          return 7;
        },
        label: 'test',
        maxAttempts: 4,
        backoff: 2,
        sleep: (d) async => waits.add(d),
      );
      expect(v, 7);
      expect(calls, 4);
      expect(waits, [
        const Duration(seconds: 2),
        const Duration(seconds: 4),
        const Duration(seconds: 8),
      ]);
    });

    test('4 failures: the last error is thrown after 4 calls', () async {
      final waits = <Duration>[];
      var calls = 0;
      await expectLater(
        withGeminiRetry<int>(
          () async {
            calls++;
            throw busy;
          },
          label: 'test',
          maxAttempts: 4,
          backoff: 2,
          sleep: (d) async => waits.add(d),
        ),
        throwsA(same(busy)),
      );
      expect(calls, 4);
      // No wait after the last try.
      expect(waits, hasLength(3));
    });

    test('a 400 is not retried even when 4 tries are allowed', () async {
      var calls = 0;
      await expectLater(
        withGeminiRetry<int>(
          () async {
            calls++;
            throw GenerativeAIException('Invalid argument [400]: bad');
          },
          label: 'test',
          maxAttempts: 4,
          backoff: 2,
          sleep: (_) async {},
        ),
        throwsA(isA<GenerativeAIException>()),
      );
      expect(calls, 1);
    });

    test('a timeout is not retried either', () async {
      var calls = 0;
      await expectLater(
        withGeminiRetry<int>(
          () async {
            calls++;
            throw TimeoutException('slow');
          },
          label: 'test',
          maxAttempts: 4,
          sleep: (_) async {},
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(calls, 1);
    });

    test('without the options: 2 tries and the same 2 second wait', () async {
      final waits = <Duration>[];
      var calls = 0;
      await expectLater(
        withGeminiRetry<int>(
          () async {
            calls++;
            throw busy;
          },
          label: 'test',
          sleep: (d) async => waits.add(d),
        ),
        throwsA(same(busy)),
      );
      expect(calls, 2);
      expect(waits, [const Duration(seconds: 2)]);
    });
  });

  group('SlowHint', () {
    test('fires when not stopped in time', () async {
      var fired = 0;
      SlowHint(after: const Duration(milliseconds: 20)).start(() => fired++);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(fired, 1);
    });

    test('does not fire when stopped first', () async {
      var fired = 0;
      final h = SlowHint(after: const Duration(milliseconds: 40));
      h.start(() => fired++);
      h.stop();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(fired, 0);
    });
  });
}
