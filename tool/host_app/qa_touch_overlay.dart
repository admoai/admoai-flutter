import 'package:flutter/material.dart';

/// QA only: marks every touch on screen, so a recording of a scripted run (an
/// XCUITest or `adb shell input tap`, which draw no touch dot of their own)
/// shows where each tap landed, including taps on the secure form view.
///
/// Each touch draws a filled dot with a ring where the finger went down. The
/// mark follows the finger while it moves, and fades out over [fade] after the
/// finger lifts. The overlay never takes a touch: it only watches them
/// (`HitTestBehavior.translucent`), and its painting ignores pointers.
class QaTouchOverlay extends StatefulWidget {
  const QaTouchOverlay({
    super.key,
    required this.child,
    this.fade = const Duration(milliseconds: 900),
  });

  final Widget child;

  /// How long a mark stays visible after the finger lifts.
  final Duration fade;

  @override
  State<QaTouchOverlay> createState() => QaTouchOverlayState();
}

/// One touch: where it is, and when it ended (null while the finger is down).
class QaTouchMark {
  QaTouchMark(this.position);

  Offset position;
  DateTime? endedAt;
}

class QaTouchOverlayState extends State<QaTouchOverlay>
    with SingleTickerProviderStateMixin {
  final Map<int, QaTouchMark> _down = {};
  final List<QaTouchMark> _marks = [];
  late final AnimationController _ticker =
      AnimationController(vsync: this, duration: const Duration(days: 1));

  /// The marks on screen now, for tests.
  List<QaTouchMark> get marks => List.unmodifiable(_marks);

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _onDown(PointerDownEvent e) {
    final mark = QaTouchMark(e.position);
    _down[e.pointer] = mark;
    setState(() => _marks.add(mark));
    if (!_ticker.isAnimating) _ticker.repeat();
  }

  void _onMove(PointerMoveEvent e) {
    final mark = _down[e.pointer];
    if (mark == null) return;
    setState(() => mark.position = e.position);
  }

  void _onEnd(PointerEvent e) {
    final mark = _down.remove(e.pointer);
    if (mark == null) return;
    setState(() => mark.endedAt = DateTime.now());
  }

  /// The opacity of [mark] at [now]: full while down, then fading to zero.
  double _opacity(QaTouchMark mark, DateTime now) {
    final ended = mark.endedAt;
    if (ended == null) return 1;
    final left =
        1 - now.difference(ended).inMilliseconds / widget.fade.inMilliseconds;
    return left.clamp(0, 1).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onEnd,
      onPointerCancel: _onEnd,
      child: Stack(
        textDirection: TextDirection.ltr,
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _ticker,
                builder: (context, _) {
                  final now = DateTime.now();
                  _marks.removeWhere((m) => _opacity(m, now) == 0);
                  if (_marks.isEmpty && _down.isEmpty) _ticker.stop();
                  return CustomPaint(
                    key: const Key('qa-touch-overlay'),
                    painter: _MarksPainter([
                      for (final m in _marks) (m.position, _opacity(m, now)),
                    ]),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MarksPainter extends CustomPainter {
  _MarksPainter(this.marks);

  final List<(Offset, double)> marks;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (position, opacity) in marks) {
      canvas.drawCircle(
        position,
        14,
        Paint()..color = Colors.redAccent.withValues(alpha: 0.55 * opacity),
      );
      canvas.drawCircle(
        position,
        22,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = Colors.white.withValues(alpha: 0.9 * opacity),
      );
    }
  }

  @override
  bool shouldRepaint(_MarksPainter old) => true;
}
