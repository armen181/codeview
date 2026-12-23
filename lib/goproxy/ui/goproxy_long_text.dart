import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/ui/goproxy_web.dart';
import 'package:codeview/goproxy/ui/goproxy_widgets.dart';

/// A long text ready to show: the whole of it, and its rows for the screen.
@immutable
class GpText {
  const GpText(this.all, this.rows, {required this.cut});

  final String all;
  final List<String> rows;

  /// The [rows] are only the beginning.
  final bool cut;
}

/// Splits [text] into rows of a size the screen can lay out one by one; JSON
/// is indented first. [head] comes before it.
GpText gpSplitText(({String head, String text}) from, {int maxRows = 20000}) {
  const rowMax = 1000;
  var text = from.text;
  try {
    text = const JsonEncoder.withIndent('  ').convert(jsonDecode(text));
  } on FormatException {
    // Not JSON: as it came.
  }
  final all = from.head.isEmpty ? text : '${from.head}\n\n$text';
  final rows = <String>[];
  var start = 0;
  while (start <= all.length && rows.length < maxRows) {
    var end = all.indexOf('\n', start);
    if (end < 0) end = all.length;
    var next = end + 1;
    if (end - start > rowMax) {
      end = start + rowMax;
      // Not through the middle of a character.
      if (all.codeUnitAt(end - 1) & 0xFC00 == 0xD800) end--;
      next = end;
    }
    rows.add(all.substring(start, end));
    start = next;
  }
  return GpText(all, rows, cut: start <= all.length);
}

/// A text that may be many MB (a captured request): it is made ready beside
/// the screen's work, and only the rows in sight are laid out.
class GpLongText extends StatefulWidget {
  const GpLongText({super.key, required this.read});

  final Future<({String head, String text})> Function() read;

  @override
  State<GpLongText> createState() => _GpLongTextState();
}

class _GpLongTextState extends State<GpLongText>
    with AutomaticKeepAliveClientMixin, GpPageLoad<GpLongText> {
  GpText? _text;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => loadPage(
    () async {
      final from = await widget.read();
      return from.text.length < 100000
          ? gpSplitText(from)
          : await compute(gpSplitText, from);
    },
    (text) => _text = text,
    empty: _text == null,
    routeKnown: true, // 404: nothing was captured
  );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final text = _text;
    if (text == null) {
      return GpWaiting(problem: loadProblem, onRetry: _load);
    }
    return Stack(
      children: [
        SelectionArea(
          child: Scrollbar(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 80),
              itemCount: text.rows.length + (text.cut ? 1 : 0),
              itemBuilder: (context, i) => i == text.rows.length
                  ? const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: Text(
                        'Only the beginning is shown. "Copy all" takes '
                        'everything.',
                      ),
                    )
                  : Text(
                      text.rows[i],
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11.5,
                      ),
                    ),
            ),
          ),
        ),
        Positioned(
          right: 12,
          bottom: 12,
          child: FloatingActionButton.small(
            heroTag: null,
            tooltip: 'Copy all',
            onPressed: () => gpCopy(context, text.all),
            child: const Icon(Icons.copy_rounded),
          ),
        ),
      ],
    );
  }
}

/// A captured request as GoProxy sent it, and what came back.
class GpInspectPage extends StatelessWidget {
  const GpInspectPage({
    super.key,
    required this.api,
    required this.id,
    required this.title,
  });

  final GoProxyClient api;
  final String id;
  final String title;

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
          GpLongText(
            read: () async => (head: '', text: await api.requestBody(id)),
          ),
          GpLongText(
            read: () async {
              final r = await api.requestResponse(id);
              return (
                head:
                    'HTTP ${r.status} · ${r.contentType}'
                    '${r.truncated ? ' · truncated' : ''}',
                text: r.body,
              );
            },
          ),
        ],
      ),
    ),
  );
}
