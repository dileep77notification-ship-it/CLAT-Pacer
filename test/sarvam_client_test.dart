import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:clat_pacer/services/sarvam_client.dart';
import 'package:clat_pacer/services/sarvam_service.dart';

/// A fake clock that only moves when the code under test "sleeps", so the
/// pacing rules can be checked exactly and the tests run instantly.
class _FakeTime {
  DateTime now = DateTime(2030, 1, 1, 9);
  final sleeps = <Duration>[];

  DateTime clock() => now;

  Future<void> sleep(Duration d) async {
    sleeps.add(d);
    now = now.add(d);
  }
}

http.Response _ok() => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {'content': 'ok'},
      },
    ],
  }),
  200,
);

/// A chat-completions response carrying a submit_mcqs tool call with [n]
/// valid questions, shaped like what Sarvam actually returns.
http.Response _mcqs(int n) => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {
          'tool_calls': [
            {
              'function': {
                'name': 'submit_mcqs',
                'arguments': jsonEncode({
                  'questions': [
                    for (var i = 0; i < n; i++)
                      {
                        'question': 'Q$i',
                        'options': ['a', 'b', 'c', 'd'],
                        'correct_index': 0,
                        'explanation': 'because',
                        'topic': 'contract',
                      },
                  ],
                }),
              },
            },
          ],
        },
      },
    ],
  }),
  200,
);

http.Response _rateLimited({Map<String, String> headers = const {}}) =>
    http.Response(
      jsonEncode({
        'error': {
          'message': 'Rate limit exceeded',
          'code': 'rate_limit_exceeded_error',
        },
      }),
      429,
      headers: headers,
    );

void main() {
  group('SarvamRateLimiter', () {
    test('spaces request starts by the minimum gap', () async {
      final t = _FakeTime();
      final limiter = SarvamRateLimiter(
        maxRequests: 100,
        minSpacing: const Duration(seconds: 3),
        clock: t.clock,
        sleep: t.sleep,
      );

      await limiter.acquire();
      await limiter.acquire();
      await limiter.acquire();

      expect(t.sleeps, [
        const Duration(seconds: 3),
        const Duration(seconds: 3),
      ]);
    });

    test('never lets more than maxRequests start in one window', () async {
      final t = _FakeTime();
      final limiter = SarvamRateLimiter(
        maxRequests: 3,
        minSpacing: Duration.zero,
        clock: t.clock,
        sleep: t.sleep,
      );
      final starts = <DateTime>[];

      for (var i = 0; i < 7; i++) {
        await limiter.acquire();
        starts.add(t.now);
      }

      for (var i = 0; i + 3 < starts.length; i++) {
        expect(
          starts[i + 3].difference(starts[i]),
          greaterThanOrEqualTo(const Duration(minutes: 1)),
        );
      }
    });

    test('holdFor makes the next caller wait', () async {
      final t = _FakeTime();
      final limiter = SarvamRateLimiter(
        minSpacing: Duration.zero,
        clock: t.clock,
        sleep: t.sleep,
      );

      limiter.holdFor(const Duration(seconds: 20));
      await limiter.acquire();

      expect(t.sleeps, [const Duration(seconds: 20)]);
    });

    test('serves concurrent callers one at a time, in order', () async {
      final t = _FakeTime();
      final limiter = SarvamRateLimiter(
        minSpacing: const Duration(seconds: 3),
        clock: t.clock,
        sleep: t.sleep,
      );
      final order = <int>[];

      await Future.wait([
        for (var i = 0; i < 4; i++) limiter.acquire().then((_) => order.add(i)),
      ]);

      expect(order, [0, 1, 2, 3]);
      expect(t.sleeps.length, 3);
    });
  });

  group('SarvamClient', () {
    late _FakeTime t;

    SarvamClient clientFor(
      Future<http.Response> Function(http.Request) handler, {
      Duration timeout = const Duration(seconds: 90),
    }) {
      return SarvamClient(
        httpClient: MockClient(handler),
        limiter: SarvamRateLimiter(
          minSpacing: Duration.zero,
          clock: t.clock,
          sleep: t.sleep,
        ),
        sleep: t.sleep,
        random: Random(1),
        timeout: timeout,
      );
    }

    setUp(() => t = _FakeTime());

    test('sends the key in both auth headers and returns the body', () async {
      late http.Request seen;
      final client = clientFor((r) async {
        seen = r;
        return _ok();
      });

      final body = await client.postChat(apiKey: 'k', body: {'model': 'm'});

      expect(jsonDecode(body)['choices'], isNotEmpty);
      expect(seen.url.toString(), kSarvamChatUrl);
      expect(seen.headers['Authorization'], 'Bearer k');
      expect(seen.headers['api-subscription-key'], 'k');
      expect(jsonDecode(seen.body), {'model': 'm'});
    });

    test('retries a 429 with exponential backoff', () async {
      var calls = 0;
      final retries = <String>[];
      final client = clientFor((_) async {
        calls++;
        return calls == 1 ? _rateLimited() : _ok();
      });

      await client.postChat(
        apiKey: 'k',
        body: const {},
        onRetry: (attempt, reason, wait) => retries.add('$attempt $reason'),
      );

      expect(calls, 2);
      expect(retries, ['1 Sarvam is rate-limiting requests']);
      // First backoff is 4 s +/- 25% jitter.
      final backoff = t.sleeps.first;
      expect(backoff, greaterThanOrEqualTo(const Duration(seconds: 3)));
      expect(backoff, lessThanOrEqualTo(const Duration(seconds: 5)));
    });

    test('waits for Retry-After when it is longer than the backoff', () async {
      var calls = 0;
      final client = clientFor((_) async {
        calls++;
        return calls == 1
            ? _rateLimited(headers: {'retry-after': '30'})
            : _ok();
      });

      await client.postChat(apiKey: 'k', body: const {});

      expect(t.sleeps.first, const Duration(seconds: 30));
    });

    test('a Retry-After longer than the max wait fails fast and holds '
        'every caller for the full time', () async {
      var calls = 0;
      final limiter = SarvamRateLimiter(
        minSpacing: Duration.zero,
        clock: t.clock,
        sleep: t.sleep,
      );
      final client = SarvamClient(
        httpClient: MockClient((_) async {
          calls++;
          return _rateLimited(headers: {'retry-after': '600'});
        }),
        limiter: limiter,
        sleep: t.sleep,
        clock: t.clock,
        random: Random(1),
      );

      await expectLater(
        client.postChat(apiKey: 'k', body: const {}),
        throwsA(
          isA<SarvamRequestException>()
              .having((e) => e.kind, 'kind', SarvamErrorKind.rateLimited)
              .having((e) => e.message, 'message', contains('10 minutes')),
        ),
      );
      expect(calls, 1);

      t.sleeps.clear();
      await limiter.acquire();
      expect(t.sleeps, [const Duration(minutes: 10)]);
    });

    test('the final throttled attempt still holds the limiter', () async {
      final limiter = SarvamRateLimiter(
        minSpacing: Duration.zero,
        clock: t.clock,
        sleep: t.sleep,
      );
      final client = SarvamClient(
        httpClient: MockClient((_) async => http.Response('busy', 503)),
        limiter: limiter,
        sleep: t.sleep,
        clock: t.clock,
        random: Random(1),
        maxAttempts: 1,
      );

      await expectLater(
        client.postChat(apiKey: 'k', body: const {}),
        throwsA(isA<SarvamRequestException>()),
      );

      await limiter.acquire();
      expect(t.sleeps.single, greaterThanOrEqualTo(const Duration(seconds: 3)));
    });

    test('parses both Retry-After forms', () {
      final now = DateTime.utc(2026, 10, 21, 7, 27, 30);
      expect(
        SarvamClient.parseRetryAfter('45', now),
        const Duration(seconds: 45),
      );
      expect(
        SarvamClient.parseRetryAfter('Wed, 21 Oct 2026 07:28:00 GMT', now),
        const Duration(seconds: 30),
      );
      expect(
        SarvamClient.parseRetryAfter('Wed, 21 Oct 2026 07:00:00 GMT', now),
        Duration.zero,
      );
      expect(SarvamClient.parseRetryAfter('soon', now), isNull);
      expect(SarvamClient.parseRetryAfter(null, now), isNull);
    });

    test('gives up after maxAttempts on repeated 503', () async {
      var calls = 0;
      final client = clientFor((_) async {
        calls++;
        return http.Response('busy', 503);
      });

      await expectLater(
        client.postChat(apiKey: 'k', body: const {}),
        throwsA(
          isA<SarvamRequestException>().having(
            (e) => e.kind,
            'kind',
            SarvamErrorKind.unavailable,
          ),
        ),
      );
      expect(calls, kSarvamMaxAttempts);
    });

    test('a 429 that never clears is reported as rate limiting', () async {
      final client = clientFor((_) async => _rateLimited());

      await expectLater(
        client.postChat(apiKey: 'k', body: const {}),
        throwsA(
          isA<SarvamRequestException>().having(
            (e) => e.kind,
            'kind',
            SarvamErrorKind.rateLimited,
          ),
        ),
      );
    });

    test(
      '402 (out of credits) fails immediately with a clear message',
      () async {
        var calls = 0;
        final client = clientFor((_) async {
          calls++;
          return http.Response(
            '{"error":{"code":"insufficient_quota_error"}}',
            402,
          );
        });

        await expectLater(
          client.postChat(apiKey: 'k', body: const {}),
          throwsA(
            isA<SarvamRequestException>()
                .having((e) => e.kind, 'kind', SarvamErrorKind.noCredits)
                .having(
                  (e) => e.message,
                  'message',
                  contains('out of credits'),
                ),
          ),
        );
        expect(calls, 1);
      },
    );

    test('401 fails immediately', () async {
      var calls = 0;
      final client = clientFor((_) async {
        calls++;
        return http.Response('', 401);
      });

      await expectLater(
        client.postChat(apiKey: 'k', body: const {}),
        throwsA(
          isA<SarvamRequestException>().having(
            (e) => e.kind,
            'kind',
            SarvamErrorKind.auth,
          ),
        ),
      );
      expect(calls, 1);
    });

    test('400 surfaces Sarvam\'s own error message', () async {
      final client = clientFor(
        (_) async =>
            http.Response('{"error":{"message":"max_tokens too large"}}', 400),
      );

      await expectLater(
        client.postChat(apiKey: 'k', body: const {}),
        throwsA(
          isA<SarvamRequestException>().having(
            (e) => e.message,
            'message',
            'Sarvam returned HTTP 400 (max_tokens too large).',
          ),
        ),
      );
    });

    test('retries after a timeout', () async {
      var calls = 0;
      final client = clientFor((_) {
        calls++;
        return calls == 1
            ? Completer<http.Response>().future
            : Future.value(_ok());
      }, timeout: const Duration(milliseconds: 20));

      await client.postChat(apiKey: 'k', body: const {});

      expect(calls, 2);
    });

    test('backoff grows exponentially and is capped', () {
      final client = SarvamClient(random: Random(7));
      for (var attempt = 1; attempt <= 6; attempt++) {
        final base = min(4 * pow(2, attempt - 1), 60);
        final wait = client.backoffFor(attempt).inMilliseconds / 1000;
        expect(wait, inInclusiveRange(base * 0.75, base * 1.25));
      }
    });
  });

  group('SarvamService through the shared client', () {
    late SarvamClient previous;
    setUp(() => previous = SarvamClient.instance);
    tearDown(() => SarvamClient.instance = previous);

    test('a 10-question set is two paced batches, surviving a 429', () async {
      final t = _FakeTime();
      final requested = <int>[];
      var calls = 0;
      SarvamClient.instance = SarvamClient(
        httpClient: MockClient((r) async {
          calls++;
          if (calls == 2) return _rateLimited();
          final desc =
              jsonDecode(r.body)['tools'][0]['function']['description']
                  as String;
          final n = int.parse(RegExp(r'\d+').firstMatch(desc)!.group(0)!);
          requested.add(n);
          return _mcqs(n);
        }),
        limiter: SarvamRateLimiter(clock: t.clock, sleep: t.sleep),
        sleep: t.sleep,
        random: Random(3),
      );
      final progress = <int>[];

      final qs = await SarvamService.generateQuestions(
        apiKey: 'k',
        count: 10,
        onProgress: (generated, _) => progress.add(generated),
      );

      expect(qs.length, 10);
      expect(requested, [6, 4]);
      expect(progress, [6, 10]);
      expect(calls, 3);
    });

    test('out-of-credits reaches the screen as a SarvamApiException', () async {
      SarvamClient.instance = SarvamClient(
        httpClient: MockClient((_) async => http.Response('{}', 402)),
      );

      await expectLater(
        SarvamService.generateQuestions(apiKey: 'k', count: 3),
        throwsA(
          isA<SarvamApiException>().having(
            (e) => e.message,
            'message',
            contains('out of credits'),
          ),
        ),
      );
    });
  });
}
