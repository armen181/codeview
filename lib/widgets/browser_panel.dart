import 'package:flutter/material.dart';

import 'package:codeview/data/bookmarks_store.dart';
import 'package:codeview/models/bookmark.dart';
import 'package:codeview/utils/urls.dart';

/// Browser controls in the drawer: back/forward, bookmarks and a URL field
/// that opens temporary tabs.
class BrowserBar extends StatefulWidget {
  const BrowserBar({
    super.key,
    required this.hasPage,
    this.autofocus = false,
    required this.onBack,
    required this.onForward,
    required this.onBookmarks,
    required this.onOpenUrl,
  });

  /// There is a page to go back and forward in.
  final bool hasPage;
  final bool autofocus;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final VoidCallback onBookmarks;

  /// Called with a complete address (`http://…`).
  final ValueChanged<String> onOpenUrl;

  @override
  State<BrowserBar> createState() => _BrowserBarState();
}

class _BrowserBarState extends State<BrowserBar> {
  final _url = TextEditingController();
  final _focus = FocusNode();
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    if (_url.text.trim().isEmpty) return;
    final url = normalizeUrl(_url.text);
    if (url == null) {
      // The text stays, to be corrected.
      setState(
        () => _error = 'That is not an address. Example: 192.168.1.10:8080',
      );
      _focus.requestFocus();
      return;
    }
    widget.onOpenUrl(url);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              children: [
                IconButton(
                  key: const Key('browser-back'),
                  tooltip: 'Back',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.hasPage ? widget.onBack : null,
                  icon: const Icon(Icons.arrow_back),
                ),
                IconButton(
                  key: const Key('browser-forward'),
                  tooltip: 'Forward',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.hasPage ? widget.onForward : null,
                  icon: const Icon(Icons.arrow_forward),
                ),
                IconButton(
                  key: const Key('browser-bookmarks'),
                  tooltip: 'Bookmarks',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onBookmarks,
                  icon: const Icon(Icons.bookmarks_outlined),
                ),
                Expanded(
                  child: TextField(
                    key: const Key('browser-url-field'),
                    controller: _url,
                    focusNode: _focus,
                    autofocus: widget.autofocus,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      hintText: 'Enter URL',
                      isDense: true,
                      border: InputBorder.none,
                    ),
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.go,
                    onChanged: (_) {
                      if (_error != null) setState(() => _error = null);
                    },
                    // Not onSubmitted alone: that would drop the focus (and
                    // the keyboard) of an address that has to be corrected.
                    onEditingComplete: _submit,
                  ),
                ),
                IconButton(
                  key: const Key('browser-go'),
                  tooltip: 'Open',
                  visualDensity: VisualDensity.compact,
                  onPressed: _submit,
                  icon: const Icon(Icons.open_in_new),
                ),
              ],
            ),
          ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: Text(
                error,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
              ),
            ),
        ],
      ),
    );
  }
}

/// Bottom sheet listing the bookmarks: tap to open as a temporary tab,
/// trash to delete, plus "Bookmark current page". It owns the list while it
/// is open, so that one change never brings back what another one removed.
class BookmarksSheet extends StatefulWidget {
  const BookmarksSheet({
    super.key,
    required this.bookmarks,
    required this.current,
    required this.store,
    required this.onOpen,
    required this.onBookmarked,
  });

  final List<Bookmark> bookmarks;

  /// The page on the screen now; null: there is none.
  final Bookmark? current;
  final BookmarksStore store;
  final ValueChanged<String> onOpen;

  /// [current] was added; the sheet can close.
  final ValueChanged<Bookmark> onBookmarked;

  @override
  State<BookmarksSheet> createState() => _BookmarksSheetState();
}

class _BookmarksSheetState extends State<BookmarksSheet> {
  late final List<Bookmark> _bookmarks = List.of(widget.bookmarks);

  Future<void> _delete(Bookmark bookmark) async {
    setState(() => _bookmarks.removeWhere((b) => b.url == bookmark.url));
    await widget.store.save(_bookmarks);
  }

  Future<void> _addCurrent(Bookmark current) async {
    setState(() {
      _bookmarks
        ..removeWhere((b) => b.url == current.url)
        ..add(current);
    });
    await widget.store.save(_bookmarks);
    if (mounted) widget.onBookmarked(current);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SizedBox(
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text('Bookmarks', style: theme.textTheme.titleMedium),
            ),
            if (widget.current case final current?)
              ListTile(
                key: const Key('bookmark-current'),
                leading: const Icon(Icons.star_outline),
                title: const Text('Bookmark current page'),
                subtitle: _oneLine(current.url),
                onTap: () => _addCurrent(current),
              ),
            const Divider(height: 1),
            Expanded(
              child: _bookmarks.isEmpty
                  ? Center(
                      child: Text(
                        'No bookmarks yet',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _bookmarks.length,
                      itemBuilder: (context, index) {
                        final bookmark = _bookmarks[index];
                        return ListTile(
                          key: Key('bookmark-${bookmark.url}'),
                          leading: const Icon(Icons.bookmark_outline),
                          title: _oneLine(bookmark.name),
                          subtitle: _oneLine(bookmark.url),
                          onTap: () => widget.onOpen(bookmark.url),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline),
                            tooltip: 'Delete bookmark',
                            onPressed: () => _delete(bookmark),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _oneLine(String text) =>
      Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);
}
