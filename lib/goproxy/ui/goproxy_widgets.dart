import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';

/// Section heading used across the GoProxy pages.
class GpSection extends StatelessWidget {
  const GpSection(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// Nothing to show: why, and a way to try again.
class GpEmpty extends StatelessWidget {
  const GpEmpty(this.text, {super.key, required this.onRetry});

  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(text, textAlign: TextAlign.center),
        const SizedBox(height: 12),
        OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
      ],
    ),
  );
}

/// In place of a page or a section that has nothing to show yet: a spinner,
/// or the [problem] and "Try again".
class GpWaiting extends StatelessWidget {
  const GpWaiting({super.key, required this.problem, required this.onRetry});

  final String? problem;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    heightFactor: 1,
    child: problem == null
        ? const Padding(
            padding: EdgeInsets.all(24),
            child: CircularProgressIndicator(),
          )
        : GpEmpty(problem!, onRetry: onRetry),
  );
}

/// What a button shows while its work runs.
class GpBusy extends StatelessWidget {
  const GpBusy({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox(
    width: 18,
    height: 18,
    child: CircularProgressIndicator(strokeWidth: 2),
  );
}

/// Keeps [child] and what the user typed or opened in it while a list
/// scrolls it off the screen.
class GpKeepAlive extends StatefulWidget {
  const GpKeepAlive({super.key, required this.child});

  final Widget child;

  @override
  State<GpKeepAlive> createState() => _GpKeepAliveState();
}

class _GpKeepAliveState extends State<GpKeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// Makes room for [child] smoothly when its size changes.
class GpSmoothSize extends StatelessWidget {
  const GpSmoothSize({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery.disableAnimationsOf(context)
      ? child
      : AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: child,
        );
}

/// A dropdown that shows what GoProxy has. A pick shows at once and is saved
/// with [onPicked]; when that ends, GoProxy's [value] counts again, so a pick
/// that was not saved goes back. No second pick while one is saved.
class GpChoice<T extends Object> extends StatefulWidget {
  const GpChoice({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onPicked,
    this.border,
  });

  final String label;
  final T value;
  final Map<T, String> options;
  final Future<void> Function(T value) onPicked;
  final InputBorder? border;

  @override
  State<GpChoice<T>> createState() => _GpChoiceState<T>();
}

class _GpChoiceState<T extends Object> extends State<GpChoice<T>> {
  /// Picked, not saved yet.
  T? _picked;

  Future<void> _pick(T? value) async {
    if (value == null || value == widget.value) return;
    setState(() => _picked = value);
    try {
      await widget.onPicked(value);
    } finally {
      if (mounted) setState(() => _picked = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = widget.value;
    return InputDecorator(
      decoration: InputDecoration(
        labelText: widget.label,
        border: widget.border,
        isDense: true,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: _picked ?? value,
          isDense: true,
          isExpanded: true,
          items: [
            for (final MapEntry(key: v, value: text) in {
              ...widget.options,
              // One codeview has no word for.
              if (!widget.options.containsKey(value)) value: '$value',
            }.entries)
              DropdownMenuItem(
                value: v,
                child: Text(text, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: _picked == null ? _pick : null,
        ),
      ),
    );
  }
}

/// A tinted notice (warnings, paused routing, all limited …).
class GpBanner extends StatelessWidget {
  const GpBanner(
    this.text, {
    super.key,
    required this.color,
    required this.icon,
    this.action,
  });

  final String text;
  final Color color;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: color.withValues(alpha: 0.5)),
    ),
    child: Row(
      children: [
        Icon(icon, color: gpTextColor(context, color), size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(text)),
        ?action,
      ],
    ),
  );
}

/// A KPI tile: big value, small label, optional extra line; tappable.
class GpMetric extends StatelessWidget {
  const GpMetric(this.label, this.value, {super.key, this.onTap, this.extra});

  final String label;
  final String value;
  final VoidCallback? onTap;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                value,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              ?extra,
            ],
          ),
        ),
      ),
    );
  }
}

/// Tiles in a 2-column (phone) / 4-column (wide) grid.
Widget gpGrid(List<Widget> tiles, {int wideColumns = 4}) => LayoutBuilder(
  builder: (context, box) {
    final columns = box.maxWidth > 560 ? wideColumns : 2;
    final width = (box.maxWidth - 8 * (columns - 1)) / columns;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [for (final t in tiles) SizedBox(width: width, child: t)],
    );
  },
);

/// A labelled quota bar ("5h ███░░ 82%").
class GpQuotaBar extends StatelessWidget {
  const GpQuotaBar({
    super.key,
    required this.label,
    required this.percent,
    this.limited = false,
    this.known = true,
    this.trailing = '',
    this.detail = '',
  });

  final String label;
  final double percent;
  final bool limited;

  /// False: no reading yet, shown as a dash.
  final bool known;
  final String trailing;

  /// A small line under the bar.
  final String detail;

  @override
  Widget build(BuildContext context) {
    final bar = _bar(context);
    if (detail.isEmpty) return bar;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        bar,
        Padding(
          padding: const EdgeInsets.only(left: 52, top: 2),
          child: Text(detail, style: Theme.of(context).textTheme.labelSmall),
        ),
      ],
    );
  }

  Widget _bar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = known ? percent.clamp(0, 100).toDouble() : 0.0;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          SizedBox(
            width: 52,
            child: Text(label, style: Theme.of(context).textTheme.labelMedium),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: p / 100,
                minHeight: 8,
                color: limited ? scheme.error : quotaColor(p, scheme),
                backgroundColor: scheme.surfaceContainerHighest,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            known ? '${p.round()}%$trailing' : '—',
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ],
      ),
    );
  }
}

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// [color], darker or lighter as far as small text needs it to be read on
/// [ground] (4.5:1).
Color gpReadable(Color color, Color ground) {
  if (_contrast(color, ground) >= 4.5) return color;
  final step = ground.computeLuminance() > 0.18 ? -0.02 : 0.02;
  final hsl = HSLColor.fromColor(color);
  var lightness = hsl.lightness;
  var result = color;
  while (_contrast(result, ground) < 4.5 && lightness > 0 && lightness < 1) {
    lightness = (lightness + step).clamp(0, 1);
    result = hsl.withLightness(lightness).toColor();
  }
  return result;
}

/// [color] for a text on the page or on a card.
Color gpTextColor(BuildContext context, Color color) =>
    gpReadable(color, Theme.of(context).colorScheme.surfaceContainerHigh);

/// A small rounded label.
Widget gpChip(String text, Color color) => Builder(
  builder: (context) {
    final tint = color.withValues(alpha: 0.14);
    final ground = Theme.of(context).colorScheme.surfaceContainerHigh;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          color: gpReadable(color, Color.alphaBlend(tint, ground)),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  },
);

Color gpLevelColor(GpHealthLevel level, ColorScheme scheme) => switch (level) {
  GpHealthLevel.green => Colors.green.shade500,
  GpHealthLevel.amber => Colors.amber.shade600,
  GpHealthLevel.red => scheme.error,
  GpHealthLevel.none => scheme.outline,
};

/// An account's status as the web UI words it (accountStatus).
(String, Color) gpAccountStatus(GpAccount a, ColorScheme scheme) {
  if (!a.enabled) return ('paused', scheme.outline);
  if (a.invalid) return ('invalid key', scheme.error);
  if (a.noApiAccess) return ('no api access', scheme.error);
  if (a.benched) return ('benched', scheme.error);
  if (a.state == 'rate-limited') return ('rate-limited', scheme.error);
  if (a.state == 'near-limit') return ('near limit', Colors.amber.shade700);
  return ('active', Colors.green.shade600);
}

/// A live request row (dashboard / request log).
class GpRequestRow extends StatelessWidget {
  const GpRequestRow({
    super.key,
    required this.request,
    required this.accountName,
    this.trailing,
    this.onTap,
  });

  final GpRequest request;
  final String accountName;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final r = request;
    final color = r.cancelled
        ? scheme.outline
        : r.ok
        ? Colors.green.shade600
        : scheme.error;
    final speed = r.speedTps;
    return ListTile(
      onTap: onTap,
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: gpChip(r.cancelled ? 'cancelled' : '${r.status}', color),
      title: Text(
        '${r.model.split('/').last} → $accountName'
        '${r.replayId.isNotEmpty ? ' · replay' : ''}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          '${(r.latencyMs / 1000).toStringAsFixed(1)} s',
          'in ${fmtCount(r.tokensIn)}',
          if (r.cached > 0) 'cached ${fmtCount(r.cached)}',
          'out ${fmtCount(r.tokensOut)}',
          if (r.costUsd > 0) fmtUsd(r.costUsd),
          if (speed != null) '${speed.round()} tok/s',
          if (r.firstTokenMs > 0) 'first ${r.firstTokenMs} ms',
          if (r.imagesShrunk > 0) '${r.imagesShrunk} screenshots shrunk',
          if (r.error.isNotEmpty) r.error,
        ].join(' · '),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      trailing:
          trailing ??
          (r.time == null
              ? null
              : Text(fmtAgo(r.time!), style: theme.textTheme.labelSmall)),
    );
  }
}
