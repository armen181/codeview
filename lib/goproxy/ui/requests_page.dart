import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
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

class _RequestLogPageState extends State<RequestLogPage> {
  List<GpRequest>? _rows;
  String _filter = '';

  GoProxyClient get _api => widget.controller.api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await gpCall(context, () => _api.requests());
    if (rows != null && mounted) setState(() => _rows = rows);
  }

  Future<void> _inspect(GpRequest r) async {
    String body;
    try {
      body = await _api.requestBody(r.id);
    } on GoProxyException catch (e) {
      body = e.message;
    }
    String response;
    try {
      final resp = await _api.requestResponse(r.id);
      response =
          'HTTP ${resp.status} · ${resp.contentType}'
          '${resp.truncated ? ' · truncated' : ''}\n\n${resp.body}';
    } on GoProxyException catch (e) {
      response = e.message;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _InspectPage(
          title: '${r.model} · ${r.status}',
          request: body,
          response: response,
        ),
      ),
    );
  }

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
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(8),
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Filter by model, error or status',
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => _filter = v.trim()),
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

class _InspectPage extends StatelessWidget {
  const _InspectPage({
    required this.title,
    required this.request,
    required this.response,
  });

  final String title;
  final String request;
  final String response;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        bottom: const TabBar(
          tabs: [
            Tab(text: 'Request'),
            Tab(text: 'Response'),
          ],
        ),
      ),
      body: TabBarView(
        children: [
          for (final text in [request, response])
            Stack(
              children: [
                SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: SelectableText(
                    text,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11.5,
                    ),
                  ),
                ),
                Positioned(
                  right: 12,
                  bottom: 12,
                  child: FloatingActionButton.small(
                    heroTag: null,
                    tooltip: 'Copy',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: text));
                      gpSnack(context, 'Copied');
                    },
                    child: const Icon(Icons.copy_rounded),
                  ),
                ),
              ],
            ),
        ],
      ),
    ),
  );
}
