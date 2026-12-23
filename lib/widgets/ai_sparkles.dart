import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The AI mark (sparkles). At rest a plain icon; with [animate] it
/// "thinks": the sparkles sway and breathe, a colour sweep runs through
/// them (tertiary → primary → white) and a soft glow pulses behind —
/// readable at a glance as "the AI is working". With Android's "Remove
/// animations" it stays a plain icon.
class AiSparkles extends StatefulWidget {
  const AiSparkles({
    super.key,
    this.size = 24,
    this.animate = false,
    this.color,
  });

  final double size;

  /// Thinking animation on/off.
  final bool animate;

  /// Resting colour (defaults to the theme's tertiary).
  final Color? color;

  @override
  State<AiSparkles> createState() => _AiSparklesState();
}

class _AiSparklesState extends State<AiSparkles>
    with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    _sync();
  }

  @override
  void didUpdateWidget(covariant AiSparkles oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (widget.animate && !_still) {
      if (!_t.isAnimating) _t.repeat();
    } else {
      _t
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rest = widget.color ?? scheme.tertiary;
    if (!widget.animate || _still) {
      return Icon(Icons.auto_awesome, size: widget.size, color: rest);
    }
    // Drawn once, then only faded and scaled.
    final glow = RepaintBoundary(
      child: Container(
        width: widget.size * 0.9,
        height: widget.size * 0.9,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: scheme.tertiary.withValues(alpha: 0.5),
              blurRadius: widget.size * 0.7,
            ),
          ],
        ),
      ),
    );
    return RepaintBoundary(child: _thinking(scheme, glow));
  }

  Widget _thinking(ColorScheme scheme, Widget glow) {
    return AnimatedBuilder(
      animation: _t,
      child: glow,
      builder: (context, glow) {
        final phase = _t.value * 2 * math.pi;
        final pulse = 0.5 - 0.5 * math.cos(phase); // 0..1..0
        return SizedBox(
          width: widget.size * 1.5,
          height: widget.size * 1.5,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Soft breathing glow.
              Opacity(
                opacity: 0.4 + 0.6 * pulse,
                child: Transform.scale(scale: 0.85 + 0.25 * pulse, child: glow),
              ),
              Transform.rotate(
                angle: math.sin(phase) * 0.18,
                child: Transform.scale(
                  scale: 0.9 + 0.14 * pulse,
                  child: ShaderMask(
                    blendMode: BlendMode.srcIn,
                    shaderCallback: (rect) => LinearGradient(
                      colors: [
                        scheme.tertiary,
                        scheme.primary,
                        Colors.white,
                        scheme.tertiary,
                      ],
                      stops: const [0.0, 0.45, 0.6, 1.0],
                      transform: GradientRotation(phase),
                    ).createShader(rect),
                    child: Icon(
                      Icons.auto_awesome,
                      size: widget.size,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
