import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/goproxy_long_text.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';
import 'package:codeview/goproxy/ui/goproxy_widgets.dart';

/// The web UI's request log: the newest 200 requests, Inspect (captured
/// request/response) and Replay.
class RequestLogPage extends StatefulWidget {
  const RequestLogPage({super.key, required this.controller});

  final GoProxyController controller;

  @override
  State<RequestLogPage> createState() => _RequestLogPageState();
}

class _RequestLogPageState extends State<RequestLogPage>
    with GpPageLoad<RequestLogPage> {
  List<GpRequest>? _rows;
  String _filter = '';

  GoProxyClient get _api => widget.controller.api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() =>
      loadPage(_api.requests, (rows) => _rows = rows, empty: _rows == null);

  Future<void> _inspect(GpRequest r) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          GpInspectPage(api: _api, id: r.id, title: '${r.model} · ${r.status}'),
    ),
  );

  Future<void> _replay(GpRequest r) async {
    final ok = await gpConfirm(
      context,
      title: 'Replay request',
      body:
          'Sends the captured request again through GoProxy (it is '
          'counted and billed like a new one).',
      ok: 'Replay',
    );
    if (!ok || !mounted) return;
    final result = await gpCall(context, () => _api.replay(r.id));
    if (result == null || !mounted) return;
    gpSnack(
      context,
      'Replayed: ${result['status']} in ${result['latencyMs']} ms',
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.controller.state;
    final f = _filter.toLowerCase();
    final rows = [
      for (final r in _rows ?? const <GpRequest>[])
        if (f.isEmpty ||
            r.model.toLowerCase().contains(f) ||
            r.error.toLowerCase().contains(f) ||
            '${r.status}' == f)
          r,
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Request log'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _load,
          ),
        ],
      ),
      body: _rows == null
          ? GpWaiting(problem: loadProblem, onRetry: _load)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(8),
                children: [
                  GpKeepAlive(
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Filter by model, error or status',
                        isDense: true,
                      ),
                      onChanged: (v) => setState(() => _filter = v.trim()),
                    ),
                  ),
                  if (rows.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('No requests.'),
                    ),
                  for (final r in rows)
                    GpRequestRow(
                      request: r,
                      accountName:
                          state?.accountName(r.accountId) ?? r.accountId,
                      trailing: r.id.isEmpty
                          ? null
                          : PopupMenuButton<String>(
                              key: Key('goproxy-request-menu-${r.id}'),
                              onSelected: (v) =>
                                  v == 'inspect' ? _inspect(r) : _replay(r),
                              itemBuilder: (_) => [
                                const PopupMenuItem(
                                  value: 'inspect',
                                  child: Text('Inspect'),
                                ),
                                if (r.captured)
                                  const PopupMenuItem(
                                    value: 'replay',
                                    child: Text('Replay'),
                                  ),
                              ],
                            ),
                    ),
                ],
              ),
            ),
    );
  }
}
