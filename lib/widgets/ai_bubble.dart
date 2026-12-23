import 'dart:async';

import 'package:flutter/material.dart';

import 'package:codeview/ai/ai_bubble_controller.dart';
import 'package:codeview/ai/text_diff.dart';
import 'package:codeview/ai/voice_edit_flow.dart';
import 'package:codeview/widgets/ai_sparkles.dart';
import 'package:codeview/widgets/motion.dart';

const Duration _morph = Duration(milliseconds: 240);

/// A card's text scrolls beyond this, so that the page stays visible.
const double _maxCardText = 240;

final ButtonStyle _compact = TextButton.styleFrom(
  visualDensity: VisualDensity.compact,
  padding: const EdgeInsets.symmetric(horizontal: 10),
);

/// The AI assistant bubble that lives left of the PTT dock.
///
/// One surface for the whole AI conversation, born from the dock and
/// collapsing back into it: it scales up from its bottom-right corner (the
/// dock side) with a slight overshoot, then MORPHS between states — a
/// "Thinking" pill, the confirm card (summary + word diff), the question
/// card (answer chips) and the toast (Undo + a shrinking countdown bar) —
/// by animating its size from the same corner while the content
/// cross-fades. A small tail points at the dock.
///
/// It is never taller than the room it gets (landscape, keyboard, large
/// text): the text of a card scrolls, its buttons stay. In a [Stack], give
/// it both `top` and `bottom`; without a height it goes by the screen.
class AiBubble extends StatelessWidget {
  const AiBubble({
    super.key,
    required this.controller,
    required this.maxWidth,
    this.onEditManually,
  });

  final AiBubbleController controller;

  /// Widest the bubble may grow (screen width minus the dock column).
  final double maxWidth;

  /// "Edit manually" / "Type" on a card: the caller opens the full editor
  /// and resolves the card with its result via [AiBubbleController.decide].
  final void Function(AiEditPreview preview)? onEditManually;

  @override
  Widget build(BuildContext context) {
    controller.slowReader = MediaQuery.accessibleNavigationOf(context);
    return LayoutBuilder(
      builder: (context, constraints) => Align(
        alignment: Alignment.bottomRight,
        child: _bubble(
          context,
          constraints.hasBoundedHeight
              ? constraints.maxHeight
              : _roomOnScreen(context),
        ),
      ),
    );
  }

  /// The free height above the dock's place (a fifth of the screen from the
  /// bottom), for a caller that sets no limit.
  static double _roomOnScreen(BuildContext context) =>
      MediaQuery.sizeOf(context).height * 0.8 -
      MediaQuery.paddingOf(context).top -
      8;

  Widget _bubble(BuildContext context, double maxHeight) {
    final morph = motion(context, _morph);
    final fade = motion(context, const Duration(milliseconds: 220));
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final kind = controller.kind;
        final visible = kind != AiBubbleKind.hidden;
        final Widget content = switch (kind) {
          AiBubbleKind.hidden => const SizedBox(
            key: ValueKey('hidden'),
            width: 0,
            height: 0,
          ),
          AiBubbleKind.thinking => _ThinkingPill(
            key: const ValueKey('thinking'),
            since: controller.thinkingSince ?? DateTime.now(),
            onCancel: controller.cancel,
          ),
          AiBubbleKind.proposal => _ProposalCard(
            key: ValueKey(controller.preview),
            preview: controller.preview!,
            onDecide: controller.decide,
            onEditManually: onEditManually,
          ),
          AiBubbleKind.question => _QuestionCard(
            key: ValueKey(controller.preview),
            preview: controller.preview!,
            onDecide: controller.decide,
            onEditManually: onEditManually,
          ),
          AiBubbleKind.toast => _ToastBody(
            key: ValueKey(controller.toast),
            toast: controller.toast!,
            duration: controller.toastTime,
          ),
        };
        return IgnorePointer(
          ignoring: !visible,
          child: AnimatedOpacity(
            key: const Key('ai-bubble'),
            opacity: visible ? 1 : 0,
            duration: fade,
            child: AnimatedScale(
              scale: visible ? 1 : 0.6,
              alignment: Alignment.bottomRight,
              duration: morph,
              curve: visible ? Curves.easeOutBack : Curves.easeInCubic,
              child: _Shell(
                maxWidth: maxWidth,
                maxHeight: maxHeight,
                // AnimatedSize cannot take "no time at all".
                child: morph == Duration.zero
                    ? _content(fade, content)
                    : AnimatedSize(
                        duration: morph,
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.bottomRight,
                        child: _content(fade, content),
                      ),
              ),
            ),
          ),
        );
      },
    );
  }

  static Widget _content(Duration fade, Widget content) => AnimatedSwitcher(
    duration: fade,
    switchInCurve: Curves.easeOutCubic,
    switchOutCurve: Curves.easeInCubic,
    transitionBuilder: (child, animation) => FadeTransition(
      opacity: animation,
      child: ScaleTransition(
        alignment: Alignment.bottomRight,
        scale: Tween(begin: 0.92, end: 1.0).animate(animation),
        child: child,
      ),
    ),
    layoutBuilder: (current, previous) => Stack(
      alignment: Alignment.bottomRight,
      children: [...previous, ?current],
    ),
    child: content,
  );
}

/// Rounded translucent surface (dock-like) with a tail pointing right.
class _Shell extends StatelessWidget {
  const _Shell({
    required this.maxWidth,
    required this.maxHeight,
    required this.child,
  });

  final double maxWidth;
  final double maxHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fill = scheme.surfaceContainerHigh.withValues(alpha: 0.97);
    final border = scheme.outlineVariant.withValues(alpha: 0.6);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: maxWidth - 8,
            maxHeight: maxHeight,
          ),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: border),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: child,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 22),
          child: CustomPaint(
            size: const Size(8, 14),
            painter: _TailPainter(fill: fill, border: border),
          ),
        ),
      ],
    );
  }
}

class _TailPainter extends CustomPainter {
  const _TailPainter({required this.fill, required this.border});

  final Color fill;
  final Color border;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(-1, 0)
      ..lineTo(size.width, size.height / 2)
      ..lineTo(-1, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = fill);
    canvas.drawPath(
      Path()
        ..moveTo(0, 0)
        ..lineTo(size.width, size.height / 2)
        ..lineTo(0, size.height),
      Paint()
        ..color = border
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _TailPainter old) =>
      old.fill != fill || old.border != border;
}

/// "✦ Thinking · 3s ✕" — animated sparkles, a shimmer sweeping over the
/// word, elapsed seconds; tap anywhere to cancel.
class _ThinkingPill extends StatefulWidget {
  const _ThinkingPill({super.key, required this.since, required this.onCancel});

  final DateTime since;
  final VoidCallback onCancel;

  @override
  State<_ThinkingPill> createState() => _ThinkingPillState();
}

class _ThinkingPillState extends State<_ThinkingPill> {
  late final Timer _tick = Timer.periodic(
    const Duration(seconds: 1),
    (_) => setState(() {}),
  );

  @override
  void initState() {
    super.initState();
    _tick; // start the once-a-second refresh
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final seconds = DateTime.now().difference(widget.since).inSeconds;
    return GestureDetector(
      key: const Key('ai-thinking'),
      behavior: HitTestBehavior.opaque,
      onTap: widget.onCancel,
      child: Semantics(
        button: true,
        liveRegion: true,
        label: 'The AI is thinking. Cancel',
        // The seconds would be read out one by one.
        excludeSemantics: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AiSparkles(size: 18, animate: true),
            const SizedBox(width: 6),
            _Shimmer(
              child: Text(
                'Thinking',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              ' · ${seconds}s',
              style: theme.textTheme.labelLarge?.copyWith(color: muted),
            ),
            const SizedBox(width: 8),
            Icon(Icons.close_rounded, size: 16, color: muted),
          ],
        ),
      ),
    );
  }
}

/// A light band sweeping across [child] (text) on a loop.
class _Shimmer extends StatefulWidget {
  const _Shimmer({required this.child});

  final Widget child;

  @override
  State<_Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<_Shimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _t.stop();
    } else if (!_t.isAnimating) {
      _t.repeat();
    }
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    final scheme = Theme.of(context).colorScheme;
    return RepaintBoundary(child: _sweep(scheme));
  }

  Widget _sweep(ColorScheme scheme) {
    return AnimatedBuilder(
      animation: _t,
      builder: (context, child) => ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (rect) => LinearGradient(
          colors: [
            scheme.onSurfaceVariant,
            Colors.white,
            scheme.onSurfaceVariant,
          ],
          stops: const [0.3, 0.5, 0.7],
          transform: _SlideGradient(_t.value),
        ).createShader(rect),
        child: child,
      ),
      child: widget.child,
    );
  }
}

class _SlideGradient extends GradientTransform {
  const _SlideGradient(this.t);

  final double t;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * (t * 2 - 1), 0, 0);
}

/// Confirm card: what changed, why it asks, the word diff, and the
/// choices. Holding the mic refines (handled by the caller).
class _ProposalCard extends StatelessWidget {
  const _ProposalCard({
    super.key,
    required this.preview,
    required this.onDecide,
    this.onEditManually,
  });

  final AiEditPreview preview;
  final void Function(AiEditPopupResult) onDecide;
  final void Function(AiEditPreview)? onEditManually;

  @override
  Widget build(BuildContext context) {
    final outcome = preview.outcome;
    final risk = preview.risk;
    final summary = outcome.summary.isNotEmpty
        ? outcome.summary
        : 'Proposed change';
    return _Card(
      title: summary,
      hint: 'Hold the mic to refine',
      content: [
        if (risk != null && !risk.light)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: _ReasonChip(risk.reason),
          ),
        const SizedBox(height: 10),
        _DiffText(
          key: const Key('ai-card-diff'),
          before: preview.existingText,
          after: outcome.result,
        ),
      ],
      actions: Row(
        children: [
          Flexible(
            child: TextButton(
              key: const Key('ai-card-keep'),
              style: _compact,
              onPressed: () => onDecide(const AiEditCancel()),
              child: const Text(
                'Keep mine',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          const Spacer(),
          PopupMenuButton<String>(
            key: const Key('ai-card-more'),
            icon: const Icon(Icons.more_horiz_rounded),
            iconSize: 20,
            padding: EdgeInsets.zero,
            tooltip: 'More',
            onSelected: (value) {
              if (value == 'retry') onDecide(const AiEditRetry());
              if (value == 'edit') onEditManually?.call(preview);
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'retry', child: Text('Retry')),
              PopupMenuItem(value: 'edit', child: Text('Edit manually')),
            ],
          ),
          const SizedBox(width: 2),
          FilledButton(
            key: const Key('ai-card-apply'),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 16),
            ),
            onPressed: () => onDecide(AiEditApply(outcome.result)),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
  }
}

/// Question card: the model's question and tap-to-answer chips that
/// stagger in; holding the mic answers by voice.
class _QuestionCard extends StatelessWidget {
  const _QuestionCard({
    super.key,
    required this.preview,
    required this.onDecide,
    this.onEditManually,
  });

  final AiEditPreview preview;
  final void Function(AiEditPopupResult) onDecide;
  final void Function(AiEditPreview)? onEditManually;

  @override
  Widget build(BuildContext context) {
    final outcome = preview.outcome;
    return _Card(
      title: outcome.question ?? '',
      content: [
        if (outcome.options.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var i = 0; i < outcome.options.length; i++)
                _StaggerIn(
                  index: i,
                  child: ActionChip(
                    key: Key('ai-card-option-${outcome.options[i]}'),
                    // A chip shows one line unless told otherwise.
                    label: Text(
                      outcome.options[i],
                      softWrap: true,
                      maxLines: 6,
                    ),
                    onPressed: () =>
                        onDecide(AiEditClarifyAnswer(outcome.options[i])),
                  ),
                ),
            ],
          ),
        ],
      ],
      actions: Row(
        children: [
          const Expanded(child: _VoiceHint('or hold the mic to answer')),
          IconButton(
            key: const Key('ai-card-type'),
            tooltip: 'Type an answer',
            icon: const Icon(Icons.keyboard_alt_outlined, size: 20),
            onPressed: () => onEditManually?.call(preview),
          ),
          TextButton(
            key: const Key('ai-card-cancel'),
            style: _compact,
            onPressed: () => onDecide(const AiEditCancel()),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }
}

/// What both cards share: a title and [content] that scroll together when
/// there is little room, above [actions] that always stay visible.
class _Card extends StatelessWidget {
  const _Card({
    required this.title,
    required this.content,
    required this.actions,
    this.hint,
  });

  final String title;
  final List<Widget> content;
  final Widget actions;

  /// Left out when there is little room.
  final String? hint;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: _maxCardText),
            child: SingleChildScrollView(
              key: const Key('ai-card-scroll'),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AiSparkles(size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            title,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                  ...content,
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        actions,
        if (hint != null && constraints.maxHeight > 200) _VoiceHint(hint!),
      ],
    ),
  );
}

/// "✓ Fixed 2 typos  Undo" with a thin bar shrinking to zero over the
/// toast's lifetime, after which the bubble collapses into the dock.
class _ToastBody extends StatelessWidget {
  const _ToastBody({super.key, required this.toast, required this.duration});

  final AiBubbleToast toast;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final success = toast.icon == Icons.check_circle_rounded;
    return IntrinsicWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                toast.icon,
                size: 18,
                color: success
                    ? Colors.green.shade400
                    : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    toast.message,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge,
                  ),
                ),
              ),
              if (toast.onUndo != null) ...[
                const SizedBox(width: 6),
                TextButton(
                  key: const Key('ai-toast-undo'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: toast.onUndo,
                  child: const Text('Undo'),
                ),
              ],
              if (toast.onInsert != null) ...[
                const SizedBox(width: 6),
                TextButton(
                  key: const Key('ai-toast-insert'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: toast.onInsert,
                  child: const Text('Insert as text'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 1, end: 0),
            duration: duration,
            builder: (context, value, _) => SizedBox(
              height: 2,
              // Painted (no intrinsic width): a FractionallySizedBox would
              // report an infinite intrinsic width as the factor nears 0.
              child: CustomPaint(
                painter: _CountdownPainter(
                  value: value,
                  color: scheme.primary.withValues(alpha: 0.6),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CountdownPainter extends CustomPainter {
  const _CountdownPainter({required this.value, required this.color});

  final double value;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (value <= 0) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, size.width * value, size.height),
        const Radius.circular(1),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _CountdownPainter old) =>
      old.value != value || old.color != color;
}

class _ReasonChip extends StatelessWidget {
  const _ReasonChip(this.reason);

  final String reason;

  @override
  Widget build(BuildContext context) {
    final color = Colors.amber.shade400;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        reason,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }
}

class _VoiceHint extends StatelessWidget {
  const _VoiceHint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.mic_none_rounded, size: 14, color: muted),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: muted),
          ),
        ),
      ],
    );
  }
}

/// Word diff: removed words struck through in red, added words in green,
/// long unchanged stretches collapsed to "…".
class _DiffText extends StatelessWidget {
  const _DiffText({super.key, required this.before, required this.after});

  final String before;
  final String after;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final base = theme.textTheme.bodyMedium!;
    final green = Colors.green.shade400;
    final ops = compactDiff(diffWords(before, after), context: 6);
    return Text.rich(
      TextSpan(
        style: base,
        children: [
          for (final op in ops)
            switch (op.kind) {
              DiffKind.equal => TextSpan(text: op.text),
              DiffKind.ellipsis => TextSpan(
                text: '…',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              DiffKind.removed => TextSpan(
                text: op.text,
                style: TextStyle(
                  color: scheme.error,
                  decoration: TextDecoration.lineThrough,
                  backgroundColor: scheme.error.withValues(alpha: 0.12),
                ),
              ),
              DiffKind.added => TextSpan(
                text: op.text,
                style: TextStyle(
                  color: green,
                  backgroundColor: green.withValues(alpha: 0.16),
                ),
              ),
            },
        ],
      ),
    );
  }
}

/// Fades + slides a child in, later for higher [index] (staggered chips).
class _StaggerIn extends StatelessWidget {
  const _StaggerIn({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: motion(
      context,
      Duration(milliseconds: 180 + 40 * index.clamp(0, 5)),
    ),
    curve: Curves.easeOutCubic,
    builder: (context, value, child) => Opacity(
      opacity: value,
      child: Transform.translate(
        offset: Offset(0, 8 * (1 - value)),
        child: child,
      ),
    ),
    child: child,
  );
}
