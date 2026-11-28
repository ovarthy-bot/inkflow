import 'dart:async';
import 'dart:collection';
import 'package:material_ui/material_ui.dart';
import 'package:record/record.dart';

/// Kayıt sırasında canlı genlik (amplitude) çubukları gösterir. [amplitudeStream]
/// dBFS değerleri yayınlar (sessizlik ~ -50/-60, tepe 0); son N örnek
/// tutularak soldan sağa kayan bir çubuk grafiği çizilir.
class LiveWaveform extends StatefulWidget {
  final Stream<Amplitude> amplitudeStream;
  final Color color;
  final int maxBars;

  const LiveWaveform({
    super.key,
    required this.amplitudeStream,
    required this.color,
    this.maxBars = 48,
  });

  @override
  State<LiveWaveform> createState() => _LiveWaveformState();
}

class _LiveWaveformState extends State<LiveWaveform> {
  final ListQueue<double> _levels = ListQueue<double>();
  StreamSubscription<Amplitude>? _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = widget.amplitudeStream.listen(_onAmplitude);
  }

  void _onAmplitude(Amplitude amp) {
    // -50 dBFS ve altını sessizlik kabul ederek 0..1 aralığına normalize et.
    final normalized = ((amp.current + 50) / 50).clamp(0.0, 1.0);
    if (!mounted) return;
    setState(() {
      _levels.addLast(normalized);
      while (_levels.length > widget.maxBars) {
        _levels.removeFirst();
      }
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(double.infinity, 56),
      painter: _WaveformPainter(_levels.toList(), widget.color),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  final List<double> levels;
  final Color color;

  _WaveformPainter(this.levels, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    if (levels.isEmpty) return;
    final paint = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final barSpace = size.width / levels.length;
    final barWidth = (barSpace * 0.6).clamp(1.5, 6.0);
    paint.strokeWidth = barWidth;

    for (var i = 0; i < levels.length; i++) {
      final x = size.width - (levels.length - i) * barSpace + barSpace / 2;
      final level = levels[i];
      final barHeight = (size.height * level).clamp(2.0, size.height);
      final centerY = size.height / 2;
      canvas.drawLine(
        Offset(x, centerY - barHeight / 2),
        Offset(x, centerY + barHeight / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) =>
      oldDelegate.levels != levels || oldDelegate.color != color;
}
