import 'dart:async';

import 'diagnostics.dart';
import 'models.dart';

/// Gathers errors and sends them in batches to the Errors page (`POST /api/v1/sdk/errors`).
///
/// Nothing is sent until [enabled] says so: while it returns null (the environment is not known
/// yet) events wait. Failed batches are retried a few times with growing pauses, then dropped.
final class ErrorReporter {
  /// Creates a reporter that sends with [send].
  ErrorReporter({required this.send, required this.enabled, this.delay = const Duration(seconds: 1)});

  /// Sends one batch; throws when it did not arrive.
  final Future<void> Function(List<Map<String, Object?>> events) send;

  /// True to send, false never, null while the environment is not known.
  final bool? Function() enabled;

  /// How long to gather events before sending them together.
  final Duration delay;

  /// The API takes at most this many events in one request.
  static const int maxBatch = 20;

  /// Events waiting to be sent; the oldest give way.
  static const int maxPending = 50;

  /// Per app session, so a loop of errors cannot use up the plan's quota.
  static const int maxPerSession = 100;

  /// The same problem is sent at most this often per app session.
  static const int maxPerProblem = 10;

  static const int _maxAttempts = 4;

  final List<Map<String, Object?>> _pending = [];
  final Map<String, int> _perProblem = {};
  int _total = 0;
  int _attempts = 0;
  bool _sending = false;
  Timer? _timer;

  /// Events waiting.
  int get size => _pending.length;

  /// Queues [event], unless errors are off or the session's caps are reached.
  void add(Map<String, Object?> event) {
    if (enabled() == false) {
      return;
    }

    final key = event['fingerprint'] as String? ?? '${event['type']}|${event['message']}|${_firstFrame(event['stack'] as String?)}';
    final seen = _perProblem[key] ?? 0;
    if (_total >= maxPerSession || seen >= maxPerProblem) {
      return;
    }

    _perProblem[key] = seen + 1;
    _total++;
    _pending.add(event);
    if (_pending.length > maxPending) {
      _pending.removeRange(0, _pending.length - maxPending);
    }

    _schedule(delay);
  }

  /// Call when the environment becomes known: sends what waited, or forgets it.
  void decided() {
    if (enabled() == false) {
      _pending.clear();
    } else {
      _schedule(Duration.zero);
    }
  }

  /// Sends what is waiting now.
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    if (_sending || enabled() != true || _pending.isEmpty) {
      return;
    }

    final batch = _pending.take(maxBatch).toList();
    _pending.removeRange(0, batch.length);
    _sending = true;
    try {
      await send(batch);
      _attempts = 0;
    } on Object catch (e) {
      // A request the API refused (other than too many) will not get better by sending it again.
      final status = e is SeaproofException ? e.statusCode : null;
      final retry = status == null || status == 429 || status >= 500;
      if (retry && ++_attempts < _maxAttempts) {
        _pending.insertAll(0, batch);
        _sending = false;
        _schedule(Duration(seconds: 2 << _attempts));
        return;
      }

      _attempts = 0;
    } finally {
      _sending = false;
    }

    if (_pending.isNotEmpty) {
      _schedule(Duration.zero);
    }
  }

  /// Stops and forgets what is waiting.
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _pending.clear();
  }

  void _schedule(Duration after) {
    if (enabled() != true || _timer != null) {
      return;
    }

    _timer = Timer(after, () {
      _timer = null;
      unawaited(flush());
    });
  }

  static String _firstFrame(String? stack) =>
      stack?.split('\n').firstWhere((line) => line.trimLeft().startsWith('#'), orElse: () => '').trim() ?? '';
}

/// The last diagnostics before an error, as breadcrumbs; the error's own entry is left out.
List<Map<String, Object?>> breadcrumbsFrom(List<DiagnosticEntry> entries, String message, {int max = 30}) {
  final list = [...entries];
  if (list.isNotEmpty && list.last.kind == DiagnosticKind.error && list.last.message == message) {
    list.removeLast();
  }

  final start = list.length > max ? list.length - max : 0;
  return [
    for (final e in list.sublist(start))
      {
        'at': e.time.toIso8601String(),
        'kind': e.kind.name,
        'message': e.message,
        'level': ?_level(e),
      },
  ];
}

String? _level(DiagnosticEntry e) {
  if (e.kind != DiagnosticKind.network) {
    return null;
  }

  final status = e.data['status'];
  return e.data['error'] != null || (status is int && status >= 500) ? 'error' : null;
}
