/// SDK-internal: a monotonic clock that keeps counting while the device sleeps.
/// Internal: not exported.
///
/// Dart's [Stopwatch] stops while the device is suspended on Android and iOS,
/// and the wall clock can be moved by the user. The Lead Generation deadline
/// needs neither: it reads `clock_gettime` directly, with the clock each
/// platform keeps through sleep (Android and Linux `CLOCK_BOOTTIME`; Darwin's
/// `CLOCK_MONOTONIC`, which counts sleep there). The same clocks the iOS and
/// Android SDKs use (`clock_gettime_nsec_np(CLOCK_MONOTONIC)`,
/// `SystemClock.elapsedRealtime`).
library;

import 'dart:ffi';
import 'dart:io' show Platform;

final class _Timespec extends Struct {
  @Long()
  external int seconds;

  @Long()
  external int nanoseconds;
}

typedef _ClockGettimeC = Int Function(Int clockId, Pointer<_Timespec> out);
typedef _ClockGettimeDart = int Function(int clockId, Pointer<_Timespec> out);
typedef _MallocC = Pointer<Void> Function(IntPtr size);
typedef _MallocDart = Pointer<Void> Function(int size);

const int _clockBoottime = 7; // Linux and Android
const int _clockMonotonicDarwin = 6; // counts sleep on Darwin

/// Elapsed time on a clock that counts device sleep and ignores wall-clock
/// changes, from an arbitrary origin. Falls back to a [Stopwatch] (which may
/// stop during sleep) where the platform clock cannot be read.
Duration bootClockNow() => _reader();

final Duration Function() _reader = _resolve();

Duration Function() _resolve() {
  final fallback = Stopwatch()..start();
  Duration stopwatch() => fallback.elapsed;
  try {
    final int clockId;
    if (Platform.isAndroid || Platform.isLinux) {
      clockId = _clockBoottime;
    } else if (Platform.isIOS || Platform.isMacOS) {
      clockId = _clockMonotonicDarwin;
    } else {
      return stopwatch;
    }
    final libc = DynamicLibrary.process();
    final clockGettime =
        libc.lookupFunction<_ClockGettimeC, _ClockGettimeDart>('clock_gettime');
    final malloc = libc.lookupFunction<_MallocC, _MallocDart>('malloc');
    // One buffer for the life of the process: read synchronously, never freed.
    final out = malloc(sizeOf<_Timespec>()).cast<_Timespec>();
    if (out.address == 0 || clockGettime(clockId, out) != 0) return stopwatch;
    return () {
      if (clockGettime(clockId, out) != 0) return stopwatch();
      final t = out.ref;
      return Duration(
          microseconds: t.seconds * Duration.microsecondsPerSecond +
              t.nanoseconds ~/ 1000);
    };
  } catch (_) {
    return stopwatch;
  }
}
