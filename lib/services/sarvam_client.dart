// ============================================================================
// SARVAM CLIENT
//
// The single place every Sarvam chat-completions request goes through.
// SarvamService (quiz/mock generators) and DailyArticleService both call
// [SarvamClient.instance.postChat] instead of talking to `http` directly, so
// pacing and retry rules are applied the same way app-wide, and two features
// running back to back share one view of how much traffic has been sent.
//
// DOCUMENTED LIMITS (docs.sarvam.ai "Pricing, Credits & Rate Limits", checked
// Nov 2026). Limits are per account, shared by all of that account's keys,
// and counted in requests per minute (no token or concurrency limit listed):
//
//   model                                    Pay-as-you-go   Pro    Growth
//   sarvam-105b / sarvam-105b-conversations      60/min    200/min  300/min
//
//   429 body: {"error":{"message":"Rate limit exceeded",
//                       "code":"rate_limit_exceeded_error"}}
//   503: overloaded; Sarvam says to retry it like a 429 (exponential backoff).
//   402 insufficient_quota_error: credits are used up. Retrying never helps.
//
// The live numbers for an account are on Sarvam's dashboard
// (indus.sarvam.ai/rate-limits); the docs say that page is authoritative.
//
// HOW THIS CLIENT STAYS UNDER THEM
//   1. A shared limiter caps request starts at [kSarvamTargetRequestsPerMinute]
//      in any rolling 60 s window (a third of the lowest documented cap, so
//      the PowerShell test scripts or another device on the same account
//      still have room) and spaces starts at least [kSarvamMinRequestSpacing]
//      apart. Every attempt, retries included, counts.
//   2. On 429 or 503 the request backs off exponentially with jitter (or
//      waits for Retry-After when the server sends one), and the limiter
//      holds back EVERY caller for that long, not only the one that failed.
//   3. 401/403 (bad key), 402 (no credits) and 400 (bad request) fail fast
//      with a message the user can act on.
// ============================================================================

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

const String kSarvamChatUrl = 'https://api.sarvam.ai/v1/chat/completions';

/// Lowest documented cap for the sarvam-105b models (Pay-as-you-go plan).
const int kSarvamDocumentedRequestsPerMinute = 60;

/// What this app actually allows itself. In practice generation requests run
/// one at a time and each takes 10-40 s, so normal use sits around 2-6
/// requests a minute and never reaches this; it exists to stop retry storms
/// and to leave headroom for other users of the same Sarvam account.
const int kSarvamTargetRequestsPerMinute = 20;

/// Minimum gap between two request starts, so a fast failure (e.g. an
/// immediate 503) can't turn into a burst of back-to-back calls.
const Duration kSarvamMinRequestSpacing = Duration(seconds: 3);

/// A 6-question batch from the 105B model can take well over 30 s. A timed-
/// out request may still be processed (and billed) by Sarvam, so the timeout
/// is set generously rather than retrying work that was about to arrive.
const Duration kSarvamRequestTimeout = Duration(seconds: 90);

const int kSarvamMaxAttempts = 5;

/// Longest the client will sit and wait inside one call. If Sarvam asks for
/// a longer pause (via Retry-After), the call fails straight away with a
/// "try again in N minutes" message instead of retrying early, and the
/// shared limiter still holds every caller for the full requested time.
const Duration kSarvamMaxRetryWait = Duration(minutes: 2);
const Duration _kBackoffBase = Duration(seconds: 4);
const Duration _kBackoffCap = Duration(seconds: 60);

typedef SarvamSleep = Future<void> Function(Duration duration);
typedef SarvamClock = DateTime Function();

/// Called before each retry so a loading screen can say what is happening.
/// [attempt] is the attempt that just failed (1-based), [wait] how long the
/// client will pause before trying again.
typedef SarvamRetryCallback = void Function(
  int attempt,
  String reason,
  Duration wait,
);

enum SarvamErrorKind {
  /// 401/403: the key was rejected.
  auth,

  /// 402: the account has no credits left.
  noCredits,

  /// 429 that kept happening after every retry.
  rateLimited,

  /// 503/5xx that kept happening after every retry.
  unavailable,

  /// Network failure or timeout after every retry.
  network,

  /// Any other non-200 status (e.g. 400).
  badRequest,
}

class SarvamRequestException implements Exception {
  final SarvamErrorKind kind;
  final String message;
  final int? statusCode;

  SarvamRequestException(this.kind, this.message, {this.statusCode});

  @override
  String toString() => message;
}

/// Rolling-window request limiter shared by every Sarvam call in the app.
/// Callers are served strictly in arrival order.
class SarvamRateLimiter {
  final int maxRequests;
  final Duration window;
  final Duration minSpacing;
  final SarvamClock _now;
  final SarvamSleep _sleep;

  final Queue<DateTime> _starts = Queue<DateTime>();
  DateTime? _holdUntil;
  Future<void> _tail = Future<void>.value();

  SarvamRateLimiter({
    this.maxRequests = kSarvamTargetRequestsPerMinute,
    this.window = const Duration(minutes: 1),
    this.minSpacing = kSarvamMinRequestSpacing,
    SarvamClock? clock,
    SarvamSleep? sleep,
  }) : _now = clock ?? DateTime.now,
       _sleep = sleep ?? Future<void>.delayed;

  /// Waits until a request may start, then records it as started.
  Future<void> acquire() {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return previous.then((_) async {
      try {
        while (true) {
          final wait = _waitNeeded();
          if (wait <= Duration.zero) break;
          await _sleep(wait);
        }
        _starts.addLast(_now());
      } finally {
        done.complete();
      }
    });
  }

  /// Holds back every caller until at least `now + duration` — used after a
  /// 429/503 so the rest of the app doesn't immediately hit the same wall.
  void holdFor(Duration duration) {
    final until = _now().add(duration);
    if (_holdUntil == null || until.isAfter(_holdUntil!)) {
      _holdUntil = until;
    }
  }

  Duration _waitNeeded() {
    final now = _now();
    while (_starts.isNotEmpty && !now.isBefore(_starts.first.add(window))) {
      _starts.removeFirst();
    }

    var wait = Duration.zero;
    void atLeast(Duration d) {
      if (d > wait) wait = d;
    }

    if (_holdUntil != null) atLeast(_holdUntil!.difference(now));
    if (_starts.isNotEmpty) {
      atLeast(_starts.last.add(minSpacing).difference(now));
    }
    if (_starts.length >= maxRequests) {
      atLeast(_starts.first.add(window).difference(now));
    }
    return wait;
  }
}

class SarvamClient {
  /// The app-wide instance. Tests build their own with fakes instead.
  static SarvamClient instance = SarvamClient();

  final http.Client? _httpClient;
  final SarvamRateLimiter limiter;
  final SarvamSleep _sleep;
  final Random _random;
  final SarvamClock _now;
  final int maxAttempts;
  final Duration timeout;

  SarvamClient({
    http.Client? httpClient,
    SarvamRateLimiter? limiter,
    SarvamSleep? sleep,
    Random? random,
    SarvamClock? clock,
    this.maxAttempts = kSarvamMaxAttempts,
    this.timeout = kSarvamRequestTimeout,
  }) : _httpClient = httpClient,
       _sleep = sleep ?? Future<void>.delayed,
       _random = random ?? Random(),
       _now = clock ?? DateTime.now,
       limiter = limiter ?? SarvamRateLimiter(sleep: sleep, clock: clock);

  /// POSTs [body] to the chat-completions endpoint and returns the raw
  /// response body of the first 200. Throws [SarvamRequestException]
  /// otherwise.
  Future<String> postChat({
    required String apiKey,
    required Map<String, dynamic> body,
    SarvamRetryCallback? onRetry,
  }) async {
    final encoded = jsonEncode(body);

    for (var attempt = 1; ; attempt++) {
      final isLast = attempt >= maxAttempts;
      await limiter.acquire();

      http.Response response;
      try {
        response = await _post(apiKey, encoded).timeout(timeout);
      } catch (e) {
        final reason = e is TimeoutException
            ? 'Sarvam took too long to answer'
            : 'network error';
        if (isLast) {
          throw SarvamRequestException(
            SarvamErrorKind.network,
            e is TimeoutException
                ? 'Sarvam took too long to answer. Check your connection and try again.'
                : 'Network error — $e',
          );
        }
        final wait = backoffFor(attempt);
        onRetry?.call(attempt, reason, wait);
        await _sleep(wait);
        continue;
      }

      final status = response.statusCode;
      if (status == 200) return response.body;

      if (status == 401 || status == 403) {
        throw SarvamRequestException(
          SarvamErrorKind.auth,
          'API key was rejected. Check it in Settings.',
          statusCode: status,
        );
      }

      if (status == 402) {
        throw SarvamRequestException(
          SarvamErrorKind.noCredits,
          'Your Sarvam account is out of credits. Add credits on the Sarvam '
          'dashboard, then try again.',
          statusCode: status,
        );
      }

      final retryable = status == 429 || status >= 500;
      if (!retryable) {
        final detail = _errorMessage(response.body);
        throw SarvamRequestException(
          SarvamErrorKind.badRequest,
          'Sarvam returned HTTP $status${detail == null ? '' : ' ($detail)'}.',
          statusCode: status,
        );
      }

      final retryAfter = parseRetryAfter(
        response.headers['retry-after'],
        _now(),
      );
      var wait = backoffFor(attempt);
      if (retryAfter != null && retryAfter > wait) wait = retryAfter;
      if (status == 429 || status == 503) {
        // Everyone waits, not just this request — including when this call
        // is about to give up, so a user's immediate retry (or another
        // screen) doesn't walk straight into the same limit.
        limiter.holdFor(wait);
      }

      if (isLast || wait > kSarvamMaxRetryWait) {
        final when = wait > const Duration(seconds: 90)
            ? 'in about ${(wait.inSeconds / 60).ceil()} minutes'
            : 'in a minute';
        throw status == 429
            ? SarvamRequestException(
                SarvamErrorKind.rateLimited,
                'Sarvam is rate-limiting requests right now. Try again $when.',
                statusCode: status,
              )
            : SarvamRequestException(
                SarvamErrorKind.unavailable,
                'Sarvam is busy right now (HTTP $status). Try again $when.',
                statusCode: status,
              );
      }

      onRetry?.call(
        attempt,
        status == 429 ? 'Sarvam is rate-limiting requests' : 'Sarvam is busy',
        wait,
      );
      await _sleep(wait);
    }
  }

  /// Exponential backoff with jitter: 4 s, 8 s, 16 s, 32 s (capped at 60 s),
  /// each scaled by a random 75-125% so retries from different screens or
  /// devices don't line up.
  Duration backoffFor(int attempt) {
    final exp = _kBackoffBase.inMilliseconds * pow(2, attempt - 1);
    final capped = min(exp.toDouble(), _kBackoffCap.inMilliseconds.toDouble());
    final jitter = 0.75 + _random.nextDouble() * 0.5;
    return Duration(milliseconds: (capped * jitter).round());
  }

  Future<http.Response> _post(String apiKey, String encodedBody) {
    final headers = {
      'Authorization': 'Bearer $apiKey',
      'api-subscription-key': apiKey,
      'Content-Type': 'application/json',
    };
    final uri = Uri.parse(kSarvamChatUrl);
    final client = _httpClient;
    return client != null
        ? client.post(uri, headers: headers, body: encodedBody)
        : http.post(uri, headers: headers, body: encodedBody);
  }

  static const _months = {
    'Jan': 1, 'Feb': 2, 'Mar': 3, 'Apr': 4, 'May': 5, 'Jun': 6, //
    'Jul': 7, 'Aug': 8, 'Sep': 9, 'Oct': 10, 'Nov': 11, 'Dec': 12,
  };

  static final _httpDate = RegExp(
    r'^[A-Za-z]{3}, (\d{1,2}) ([A-Za-z]{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$',
  );

  /// Parses a Retry-After header in either form HTTP allows — delay seconds
  /// ("30") or an HTTP-date ("Wed, 21 Oct 2026 07:28:00 GMT") — into how
  /// long to wait from [now]. Returns null if absent or unparseable. Done by
  /// hand rather than with dart:io's HttpDate so the web build still works.
  static Duration? parseRetryAfter(String? header, DateTime now) {
    if (header == null) return null;
    final value = header.trim();

    final seconds = int.tryParse(value);
    if (seconds != null) return seconds < 0 ? null : Duration(seconds: seconds);

    final m = _httpDate.firstMatch(value);
    final month = m == null ? null : _months[m.group(2)];
    if (m == null || month == null) return null;
    final at = DateTime.utc(
      int.parse(m.group(3)!),
      month,
      int.parse(m.group(1)!),
      int.parse(m.group(4)!),
      int.parse(m.group(5)!),
      int.parse(m.group(6)!),
    );
    final wait = at.difference(now.toUtc());
    return wait.isNegative ? Duration.zero : wait;
  }

  static String? _errorMessage(String body) {
    try {
      final decoded = jsonDecode(body);
      final message = decoded['error']?['message'];
      if (message is String && message.trim().isNotEmpty) {
        final m = message.trim();
        return m.length > 160 ? '${m.substring(0, 160)}…' : m;
      }
    } catch (_) {}
    return null;
  }
}
