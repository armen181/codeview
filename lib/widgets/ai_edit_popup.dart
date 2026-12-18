import 'package:flutter/material.dart';

import 'package:codeview/ai/ai_edit_controller.dart';
import 'package:codeview/ai/voice_edit_flow.dart';

/// Human phrasing of each detected action for the "AI understanding" row.
String aiActionVerb(AiEditAction action) => switch (action) {
  AiEditAction.append => 'append new content',
  AiEditAction.modify => 'modify the existing text',
  AiEditAction.replace => 'replace part of the text',
  AiEditAction.rewrite => 'rewrite the entire text',
  AiEditAction.delete => 'delete content',
  AiEditAction.insert => 'insert content at a specific place',
  AiEditAction.clarify => 'ask a question',
};

/// Interactive confirmation popup for one AI edit proposal.
///
/// Shows the original text, the voice instruction, the detected action,
/// confidence, and the proposed result (editable). In clarification mode
/// the popup shows the model's question and an answer field instead of a
/// result. The popup pops with an [AiEditPopupResult] the flow acts on.
class AiEditPopup extends StatefulWidget {
  const AiEditPopup({super.key, required this.preview});

  final AiEditPreview preview;

  @override
  State<AiEditPopup> createState() => _AiEditPopupState();
}

class _AiEditPopupState extends State<AiEditPopup> {
  late final TextEditingController _resultController;
  late final TextEditingController _answerController;
  final FocusNode _resultFocus = FocusNode();

  bool get _clarify => widget.preview.outcome.needsClarification;

  /// The model proposed no actual change (result identical to the current
  /// text) — the popup flags it instead of pretending an edit happened.
  bool get _noChangesProposed {
    final outcome = widget.preview.outcome;
    if (_clarify || outcome.result.trim().isEmpty) return false;
    return outcome.result.trim() == widget.preview.existingText.trim();
  }

  @override
  void initState() {
    super.initState();
    _resultController = TextEditingController(
      text: widget.preview.outcome.result,
    );
    _answerController = TextEditingController();
    // Rebuild on text changes so Apply / Submit answer reflect the
    // enabled state of the current field content.
    _resultController.addListener(_onTextChanged);
    _answerController.addListener(_onTextChanged);
  }

  void _onTextChanged() => setState(() {});

  @override
  void dispose() {
    _resultController
      ..removeListener(_onTextChanged)
      ..dispose();
    _answerController
      ..removeListener(_onTextChanged)
      ..dispose();
    _resultFocus.dispose();
    super.dispose();
  }

  void _apply() =>
      Navigator.of(context).pop(AiEditApply(_resultController.text));

  void _retry() => Navigator.of(context).pop(const AiEditRetry());

  void _cancel() => Navigator.of(context).pop(const AiEditCancel());

  void _submitAnswer() =>
      Navigator.of(context).pop(AiEditClarifyAnswer(_answerController.text));

  void _editManually() => _resultFocus.requestFocus();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outcome = widget.preview.outcome;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'AI Editing',
                      key: const Key('ai-popup-title'),
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  _ConfidenceBadge(confidence: outcome.confidence),
                ],
              ),
              const SizedBox(height: 10),
              _SectionLabel('Current text'),
              _TextBox(
                key: const Key('ai-popup-current-text'),
                text: widget.preview.existingText,
              ),
              const SizedBox(height: 6),
              _SectionLabel('Voice instruction'),
              _TextBox(
                key: const Key('ai-popup-instruction'),
                text: widget.preview.instruction,
              ),
              const SizedBox(height: 6),
              _SectionLabel('AI understanding'),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _clarify
                      ? 'AI could not determine the intent and asks a question.'
                      : 'AI believes you want to ${aiActionVerb(outcome.action)}.',
                  key: const Key('ai-popup-understanding'),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              if (outcome.reasoning.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  outcome.reasoning,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              if (_clarify) ...[
                _SectionLabel('Clarification question'),
                _TextBox(
                  key: const Key('ai-popup-question'),
                  text: outcome.question ?? '',
                  emphasized: true,
                ),
                if (outcome.options.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _SectionLabel('Choose an answer'),
                  for (final option in outcome.options)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: FilledButton.tonal(
                        key: Key('ai-popup-option-$option'),
                        onPressed: () => Navigator.of(
                          context,
                        ).pop(AiEditClarifyAnswer(option)),
                        style: FilledButton.styleFrom(
                          alignment: Alignment.centerLeft,
                        ),
                        child: Text(option),
                      ),
                    ),
                  Text(
                    '…or type your own:',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                ],
                TextField(
                  key: const Key('ai-popup-answer-field'),
                  controller: _answerController,
                  minLines: 2,
                  maxLines: 3,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: 'Your answer',
                    hintText: 'e.g. a more luxurious hotel',
                    border: const OutlineInputBorder(),
                  ),
                ),
              ] else ...[
                _SectionLabel('Proposed result'),
                if (_noChangesProposed) ...[
                  Container(
                    key: const Key('ai-popup-no-changes'),
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.tertiaryContainer.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'The AI made no changes to your text. Try a more '
                      'specific instruction, or edit the result manually.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
                TextField(
                  key: const Key('ai-popup-result-field'),
                  controller: _resultController,
                  focusNode: _resultFocus,
                  minLines: 3,
                  maxLines: 6,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 4,
                runSpacing: 4,
                children: _clarify
                    ? [
                        FilledButton(
                          key: const Key('ai-popup-submit-answer'),
                          onPressed: _answerController.text.trim().isEmpty
                              ? null
                              : _submitAnswer,
                          child: const Text('Submit answer'),
                        ),
                        TextButton(
                          key: const Key('ai-popup-retry'),
                          onPressed: _retry,
                          child: const Text('Retry'),
                        ),
                        TextButton(
                          key: const Key('ai-popup-cancel'),
                          onPressed: _cancel,
                          child: const Text('Cancel'),
                        ),
                      ]
                    : [
                        FilledButton(
                          key: const Key('ai-popup-apply'),
                          onPressed: _resultController.text.trim().isEmpty
                              ? null
                              : _apply,
                          child: const Text('Apply'),
                        ),
                        TextButton(
                          key: const Key('ai-popup-retry'),
                          onPressed: _retry,
                          child: const Text('Retry'),
                        ),
                        TextButton(
                          key: const Key('ai-popup-edit-manual'),
                          onPressed: _editManually,
                          child: const Text('Edit manually'),
                        ),
                        TextButton(
                          key: const Key('ai-popup-cancel'),
                          onPressed: _cancel,
                          child: const Text('Cancel'),
                        ),
                      ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "92%" pill; color hints at trustworthiness.
class _ConfidenceBadge extends StatelessWidget {
  const _ConfidenceBadge({required this.confidence});

  final double confidence;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = confidence >= 0.9
        ? Colors.green
        : confidence >= 0.7
        ? Colors.amber
        : scheme.error;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Text(
        '${(confidence * 100).round()}%',
        key: const Key('ai-popup-confidence'),
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// Scrollable read-only text box for the original text / instruction.
class _TextBox extends StatelessWidget {
  const _TextBox({super.key, required this.text, this.emphasized = false});

  final String text;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 64),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(10),
        border: emphasized
            ? Border.all(color: scheme.primary.withValues(alpha: 0.6))
            : null,
      ),
      child: SingleChildScrollView(
        child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
      ),
    );
  }
}
