import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/goproxy_long_text.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';
import 'package:codeview/goproxy/ui/goproxy_widgets.dart';

String _seconds(int ms) => '${(ms / 1000).toStringAsFixed(1)} s';

/// "2026-12-18 14:03:22", local.
String _at(DateTime t) => t.toLocal().toString().substring(0, 19);

/// Everything GoProxy says about [r]; [state] names its account.
Future<void> gpShowRequest(
  BuildContext context, {
  required GoProxyClient api,
  required GpRequest r,
  GpState? state,
}) => _show(
  context,
  title: r.model,
  status: r.cancelled ? 'cancelled' : '${r.status}',
  ok: r.ok,
  error: r.error,
  facts: [
    if (r.time != null) ('Time', _at(r.time!)),
    if (r.accountId.isNotEmpty)
      ('Account', state?.accountName(r.accountId) ?? r.accountId),
    if (r.provider.isNotEmpty) ('Provider', gpProviderLabel(r.provider)),
    if (r.userName.isNotEmpty) ('User', r.userName),
    if (r.sessionId.isNotEmpty) ('Session', r.sessionId),
    ('Took', _seconds(r.latencyMs)),
    if (r.firstTokenMs > 0) ('First token', '${r.firstTokenMs} ms'),
    if (r.speedTps != null) ('Speed', '${r.speedTps!.round()} tok/s'),
    (
      'Tokens',
      'in ${fmtCount(r.tokensIn)}'
          '${r.cached > 0 ? ' (cached ${fmtCount(r.cached)})' : ''}'
          ' · out ${fmtCount(r.tokensOut)}',
    ),
    if (r.costUsd > 0) ('Est. cost', fmtUsd(r.costUsd)),
    if (r.imagesShrunk > 0) ('Screenshots', '${r.imagesShrunk} shrunk'),
    if (r.replayId.isNotEmpty) ('Replay of', r.replayId),
  ],
  onInspect: r.id.isEmpty ? null : (context) => gpInspect(context, api, r),
);

/// The stored request and response of [r].
Future<void> gpInspect(BuildContext context, GoProxyClient api, GpRequest r) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GpInspectPage(
          api: api,
          id: r.id,
          title: '${r.model} · ${r.status}',
        ),
      ),
    );

/// Everything GoProxy says about a failed request.
Future<void> gpShowFailed(BuildContext context, GpFailedItem f) => _show(
  context,
  title: f.model,
  status: f.status == 0 ? 'no answer' : '${f.status}',
  ok: false,
  error: f.error,
  facts: [
    if (f.time != null) ('Time', _at(f.time!)),
    if (f.account.isNotEmpty) ('Account', f.account),
    if (f.provider.isNotEmpty) ('Provider', gpProviderLabel(f.provider)),
    if (f.sessionId.isNotEmpty) ('Session', f.sessionId),
    if (f.latencyMs > 0) ('Took', _seconds(f.latencyMs)),
  ],
);

Future<void> _show(
  BuildContext context, {
  required String title,
  required String status,
  required bool ok,
  required String error,
  required List<(String, String)> facts,
  void Function(BuildContext context)? onInspect,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (sheet) {
    final theme = Theme.of(sheet);
    final scheme = theme.colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              gpChip(status, ok ? Colors.green.shade600 : scheme.error),
            ],
          ),
          if (error.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: SelectableText(
                error,
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
          ],
          const SizedBox(height: 12),
          for (final (label, value) in facts)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 100,
                    child: Text(
                      label,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Expanded(child: SelectableText(value)),
                ],
              ),
            ),
          Wrap(
            spacing: 8,
            children: [
              if (error.isNotEmpty)
                OutlinedButton.icon(
                  key: const Key('goproxy-copy-error'),
                  onPressed: () {
                    Navigator.of(sheet).pop();
                    gpCopy(context, error, done: 'Error copied');
                  },
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('Copy the error'),
                ),
              if (onInspect != null)
                OutlinedButton(
                  key: const Key('goproxy-details-inspect'),
                  onPressed: () {
                    Navigator.of(sheet).pop();
                    onInspect(context);
                  },
                  child: const Text('Inspect'),
                ),
            ],
          ),
        ],
      ),
    );
  },
);
