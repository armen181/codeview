# AI Voice Editing Assistant — Design

Date: 2026-08-16

## Goal

Extend the push-to-talk (PTT) flow so that, when the OpenCode composer
already contains text, the newly dictated speech is treated as an EDITING
INSTRUCTION rather than an insert: it is sent together with the existing
text to an LLM, the LLM returns a structured JSON edit decision, and the
user confirms the proposed result in an interactive popup before it
replaces the composer content.

## Architecture

```
SpeechController (optional processResult hook added)
        │ STT result "instruction"
        ▼
HomeScreen._processVoiceResult
  1. read composer text (read_script.dart JS) -> existing
  2. existing empty -> old direct-insert path (unchanged)
  3. AI enabled -> AiEditController -> LlmClient -> AiEditOutcome
  4. popup / auto-apply decision
  5. apply -> buildInsertScript(text: result, replace: true)
```

New files:

- `lib/ai/ai_providers.dart` — provider catalog (id, label, default
  endpoint/model, needs key, needs endpoint) + `AiSettings` model + defaults
- `lib/ai/llm_client.dart` — `OpenAiCompatibleClient` (OpenAI, DeepSeek,
  OpenRouter, Gemini, Ollama, LM Studio, vLLM, local/custom) and
  `AnthropicClient` (native `/v1/messages`), both on `dart:io HttpClient`.
  NO new dependencies (AGENTS.md allows nothing beyond the current set).
- `lib/ai/ai_edit_controller.dart` — prompt building, strict JSON
  validation/clamping, typed errors; pure & unit-testable.
- `lib/speech/read_script.dart` — JS reading the composer's text content
  (read-only; no modification).
- `lib/widgets/ai_edit_popup.dart` — modal bottom sheet (matches the
  app's existing sheet pattern).

Modified files:

- `lib/data/settings_store.dart` — 8 new AI settings keys.
- `lib/screens/settings_screen.dart` — new "AI Editing" tab.
- `lib/speech/speech_controller.dart` — optional `processResult` hook;
  when null, behavior is byte-for-byte the old insert path.
- `lib/screens/home_screen.dart` — wire the hook, the LLM call, the
  popup and the replace.

## Settings (AI Editing tab)

- Enable AI Editing Assistant (switch)
- LLM Provider (dropdown, 10 entries: OpenAI, Anthropic, Gemini, DeepSeek,
  OpenRouter, Local OpenAI Compatible API, Ollama, LM Studio, vLLM,
  Custom Endpoint)
- Model (text field; hint = provider default)
- Endpoint (visible only for local/custom providers)
- API Key (obscured with visibility toggle)
- Temperature (slider 0.0–1.0, default 0.2)
- Ask Before Applying Changes (checkbox, default on)
- Auto Apply Simple Changes (checkbox, default on)
- Thinking mode (checkbox, default off = fast path; shown only for
  providers with a thinking knob: DeepSeek -> `enable_thinking`, Custom
  Endpoint -> `chat_template_kwargs.enable_thinking`)

Note: the opencode.ai zen gateway used for development ignores the
thinking knobs (measured 6-42s response time, not controllable via
params); the toggle is effective on the official DeepSeek API and on
vLLM servers. The request timeout is 90s for that reason.

Defaults per provider:

| Provider | Endpoint | Model | Key |
|---|---|---|---|
| OpenAI | https://api.openai.com/v1/chat/completions | gpt-5 | yes |
| Anthropic | https://api.anthropic.com/v1/messages | claude-opus | yes |
| Gemini | https://generativelanguage.googleapis.com/v1beta/openai/chat/completions | gemini-3 | yes |
| DeepSeek | https://api.deepseek.com/v1/chat/completions | deepseek-chat | yes |
| OpenRouter | https://openrouter.ai/api/v1/chat/completions | qwen3 | yes |
| Local OpenAI Compatible | (user) | (user) | no |
| Ollama | http://localhost:11434/v1/chat/completions | (user) | no |
| LM Studio | http://localhost:1234/v1/chat/completions | (user) | no |
| vLLM | http://localhost:8000/v1/chat/completions | (user) | no |
| Custom Endpoint | (user) | (user) | optional |

The API key is stored in SharedPreferences in plaintext, consistent with
the existing VPN username/password storage. It is never logged.

## Auto-apply semantics

Apply WITHOUT the popup iff:

- `askBeforeApply == false`, OR
- `autoApplySimple == true` AND confidence >= 0.9 AND action in
  {append, modify}.

Rewrite/replace/delete and any low-confidence result always show the
popup. `clarify` always shows the popup with the question + an answer
field; the answer is sent back to the LLM for one follow-up round, then
the popup switches to the apply view.

Popup buttons:

- Apply — uses the (editable) result field content; also the manual-edit
  path
- Retry — re-call the LLM with the same inputs
- Edit Manually — focuses the result field (keyboard)
- Cancel — composer untouched

## Prompt & schema

The system prompt is the one supplied by the product spec (verbatim).
User input format:

```
Existing Text:
{{existingText}}

Voice Instruction:
{{newSpeechText}}
```

Response parsed strictly into `AiEditOutcome`:

```json
{ "action": "append|modify|replace|rewrite|delete|insert|clarify",
  "confidence": 0.0-1.0,
  "reasoning": "...",
  "question": "optional",
  "result": "updated text" }
```

Malformed JSON, missing/unknown action, empty result (for non-clarify)
or empty question (for clarify) are typed errors. `response_format` is
NOT sent, keeping Ollama/LM Studio/vLLM compatible. Timeout ~30s.

## Error handling

- Provider requires a key but none set -> error, composer untouched.
- Network failure / timeout / HTTP error / malformed response -> typed
  error surfaced via SnackBar, composer untouched (no partial edits).
- Composer read fails -> existing error path (insert-failed), never a
  partial edit.

## Integration with PTT

- The mic stays opencode-only (unchanged).
- "Existing text" = the OpenCode composer content.
- After an AI apply, auto-send is NOT honored (an edit should not fire
  the message) and the composer is not focused.
- No content-modification rules are violated: read/replace scripts only
  touch the app's own PTT composer, exactly like the existing insert
  script.

## Testing

- Unit: read script, prompt builder, JSON validation, OpenAI + Anthropic
  request/response mapping (pure functions + injected HTTP seam).
- Widget: settings tab renders & persists; popup apply/retry/edit/cancel/
  clarify; home-screen flow with fake webview + fake LLM.
- On-device (device 20d3e710): `ai_editing_live_test.dart` calling the
  real DeepSeek endpoint (https://opencode.ai/zen/go/v1/chat/completions,
  model deepseek-v4-flash), key injected via `--dart-define` (never in
  the repo). Plus `tool/setup_ai.sh` writing AI settings into device
  prefs for manual testing.

## Future enhancements (not in scope)

Multi-turn editing conversation, undo/redo, diff highlighting, streaming,
voice clarification answers, context memory, agent mode, smart command
detection.
