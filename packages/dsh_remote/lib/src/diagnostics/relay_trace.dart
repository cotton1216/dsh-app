/// Opt-in stage timing for the remote connect / reconnect path.
///
/// Off unless the build passes `--dart-define=DSH_RELAY_TRACE=true`, so a
/// default build prints nothing. On, every phase prints one line:
///
///     [RELAYTRACE] #2 +12450ms (Δ7980ms) p2p.fail | timeout
///
/// Two clocks, because they answer different questions:
/// * `+` runs from the start of the current cycle — one user-visible wait, i.e.
///   "the app learned it had to reconnect" → "data plane is up". This is the
///   number the user feels.
/// * `Δ` is the gap since the previous mark — the number that says which single
///   stage ate the wait.
///
/// [print] is deliberate: it is the only sink that survives a release APK, and
/// the phone runs a release APK. `adb logcat -s flutter` on Android; iOS release
/// puts stdout nowhere, so this instrument is Android-only.
///
/// Caveats, so the numbers are not over-read:
/// * One clock per process. Cycles are meant to be read one at a time; if two
///   links reconnect at once their marks interleave under different `#id`s.
///   The `#id` and the `BEGIN` label are there to tell them apart.
/// * The clock is a [Stopwatch]: monotonic, and it keeps counting while the
///   process is frozen, so a resume-after-suspend `+` includes the suspend.
library;

/// Whether this build asked for [RelayTrace] output.
const bool relayTraceEnabled = bool.fromEnvironment('DSH_RELAY_TRACE');

/// Stage timing for the relay connect path; see the library docs.
abstract final class RelayTrace {
  static final Stopwatch _clock = Stopwatch();
  static int _cycle = 0;
  static int _previousMs = 0;

  /// True when marks go anywhere. Hot paths check it before building a detail
  /// string; [mark] would drop the line anyway, but the string is built first.
  static bool get enabled => relayTraceEnabled;

  /// Re-anchors the clock at [label] and starts a new cycle.
  ///
  /// Calling it mid-flight is intended: a kick or a resume is exactly the
  /// moment the user starts waiting, so `+` must read from there rather than
  /// from a connect that was already doomed.
  static void begin(String label) {
    if (!relayTraceEnabled) return;
    _cycle++;
    _previousMs = 0;
    _clock
      ..reset()
      ..start();
    _write('BEGIN $label');
  }

  /// Records [phase] now, optionally with [detail] (kind, path, error code).
  static void mark(String phase, [Object? detail]) {
    if (!relayTraceEnabled) return;
    if (!_clock.isRunning) {
      begin('implicit');
    }
    final now = _clock.elapsedMilliseconds;
    final delta = now - _previousMs;
    _previousMs = now;
    _write('+${now}ms (Δ${delta}ms) $phase${detail == null ? '' : ' | $detail'}');
  }

  /// An event outside any wait: printed with no offsets, so it cannot be
  /// mistaken for a stage of the cycle that happens to be open.
  static void note(String event, [Object? detail]) {
    if (!relayTraceEnabled) return;
    _write('$event${detail == null ? '' : ' | $detail'}');
  }

  static void _write(String line) {
    // ignore: avoid_print
    print('[RELAYTRACE] #$_cycle $line');
  }
}
