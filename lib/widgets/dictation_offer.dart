import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:codeview/speech/recent_dictations.dart';

/// Shows a dictation that did not reach the chat input: why, the text, and
/// what to do with it ([onInsert] as plain text, or copy it).
void showDictationOffer(
  BuildContext context,
  DictationOffer offer, {
  required void Function(String text) onInsert,
}) {
  final messenger = ScaffoldMessenger.of(context);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        key: const Key('dictation-offer'),
        // Two choices to read; with a screen reader it takes longer. The
        // way back to a recording is only here.
        duration:
            offer.onRetry != null || MediaQuery.accessibleNavigationOf(context)
            ? const Duration(minutes: 1)
            : const Duration(seconds: 12),
        showCloseIcon: true,
        content: _OfferContent(
          offer: offer,
          onRetry: () {
            messenger.hideCurrentSnackBar();
            offer.onRetry!();
          },
          onInsert: () {
            messenger.hideCurrentSnackBar();
            onInsert(offer.text);
          },
          onCopy: () {
            messenger.hideCurrentSnackBar();
            Clipboard.setData(ClipboardData(text: offer.text));
          },
        ),
      ),
    );
}

class _OfferContent extends StatelessWidget {
  const _OfferContent({
    required this.offer,
    required this.onRetry,
    required this.onInsert,
    required this.onCopy,
  });

  final DictationOffer offer;
  final VoidCallback onRetry;
  final VoidCallback onInsert;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onInverseSurface;
    final button = TextButton.styleFrom(
      foregroundColor: theme.colorScheme.inversePrimary,
    );
    final hasText = offer.text.trim().isNotEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(offer.message),
        if (hasText) ...[
          const SizedBox(height: 4),
          Text(
            offer.text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: color.withValues(alpha: 0.75),
            ),
          ),
        ],
        Wrap(
          children: [
            if (offer.onRetry != null)
              TextButton(
                key: const Key('dictation-offer-retry'),
                style: button,
                onPressed: onRetry,
                child: const Text('Try again'),
              ),
            if (hasText) ...[
              TextButton(
                key: const Key('dictation-offer-insert'),
                style: button,
                onPressed: onInsert,
                child: const Text('Insert as text'),
              ),
              TextButton(
                key: const Key('dictation-offer-copy'),
                style: button,
                onPressed: onCopy,
                child: const Text('Copy'),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
