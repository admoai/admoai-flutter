/// SDK-internal: a monotonic clock that keeps counting while the device sleeps.
/// Internal: not exported.
///
/// Dart's [Stopwatch] stops while the device is suspended on Android and iOS,
/// and the wall clock can be moved by the user. The Lead Generation deadline
/// needs neither: it reads `clock_gettime` directly, with the clock each
/// platform keeps through sleep (Android and Linux `CLOCK_BOOTTIME`; Darwin's
/// `CLOCK_MONOTONIC`, which counts sleep there). The same clocks the iOS and
/// Android SDKs use (`clock_gettime_nsec_np(CLOCK_MONOTONIC)`,
/// `SystemClock.elapsedRealtime`). Where it cannot be read, callers fall back to
/// the server-corrected wall clock instead of a clock that stops during sleep.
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
/// changes, from an arbitrary origin; null when this platform's clock cannot be
/// read. Once a read fails it stays null for the life of the process, so two
/// readings are never taken on different time bases.
Duration? bootClockNow() => _reader();

final Duration? Function() _reader = _resolve();

Duration? Function() _resolve() {
  Duration? unavailable() => null;
  try {
    final int clockId;
    if (Platform.isAndroid || Platform.isLinux) {
      clockId = _clockBoottime;
    } else if (Platform.isIOS || Platform.isMacOS) {
      clockId = _clockMonotonicDarwin;
    } else {
      return unavailable;
    }
    final libc = DynamicLibrary.process();
    final clockGettime =
        libc.lookupFunction<_ClockGettimeC, _ClockGettimeDart>('clock_gettime');
    final malloc = libc.lookupFunction<_MallocC, _MallocDart>('malloc');
    // One buffer for the life of the process: read synchronously, never freed.
    final out = malloc(sizeOf<_Timespec>()).cast<_Timespec>();
    if (out.address == 0 || clockGettime(clockId, out) != 0) return unavailable;
    var failed = false;
    return () {
      if (failed) return null;
      if (clockGettime(clockId, out) != 0) {
        failed = true;
        return null;
      }
      final t = out.ref;
      return Duration(
          microseconds: t.seconds * Duration.microsecondsPerSecond +
              t.nanoseconds ~/ 1000);
    };
  } catch (_) {
    return unavailable;
  }
}
