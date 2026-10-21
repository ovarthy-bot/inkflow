import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';

/// Renders a raw TeX string with [Math.tex]. Invalid syntax never crashes
/// the canvas — it falls back to an inline red warning instead.
class LatexWidget extends StatelessWidget {
  final String tex;
  final double fontSize;
  final Color color;

  const LatexWidget({
    super.key,
    required this.tex,
    this.fontSize = 24.0,
    this.color = Colors.black,
  });

  @override
  Widget build(BuildContext context) {
    if (tex.trim().isEmpty) {
      return const SizedBox.shrink();
    }
    try {
      return Math.tex(
        tex,
        mathStyle: MathStyle.display,
        textStyle: TextStyle(fontSize: fontSize, color: color),
        onErrorFallback: (error) => _ErrorLabel(message: error.message),
      );
    } catch (_) {
      return const _ErrorLabel(message: 'Geçersiz LaTeX ifadesi');
    }
  }
}

class _ErrorLabel extends StatelessWidget {
  final String message;

  const _ErrorLabel({required this.message});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: message,
      child: Text(
        '⚠ Geçersiz LaTeX',
        style: const TextStyle(
          color: Colors.red,
          fontSize: 14,
          fontStyle: FontStyle.italic,
        ),
      ),
    );
  }
}
