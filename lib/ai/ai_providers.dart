/// AI Editing Assistant configuration: provider catalog, defaults and
/// the [AiSettings] value object the voice flow reads.
library;

/// Wire format spoken by a provider.
enum AiWireFormat { openAiCompatible, anthropic }

/// How (and whether) a provider lets the client control the model's
/// reasoning ("thinking mode") on the OpenAI-compatible wire.
enum AiThinkingStyle {
  /// No supported knob — the setting is hidden for this provider.
  none,

  /// DeepSeek's `thinking: {type: enabled|disabled}`. It thinks when this
  /// is left out.
  deepSeek,

  /// vLLM-style `chat_template_kwargs: {enable_thinking: ...}` (vLLM
  /// servers and OpenAI-compatible proxies in front of vLLM, e.g. the
  /// opencode zen gateway).
  chatTemplateKwargs,
}

/// One entry of the LLM provider dropdown.
class AiProviderDef {
  const AiProviderDef({
    required this.id,
    required this.label,
    required this.wireFormat,
    required this.defaultEndpoint,
    required this.defaultModel,
    required this.needsKey,
    this.endpointEditable = false,
    this.thinkingStyle = AiThinkingStyle.none,
  });

  final String id;
  final String label;

  /// Request/response wire format. Anthropic uses its native API; every
  /// other provider speaks OpenAI chat-completions (Gemini via its
  /// official OpenAI-compatible endpoint).
  final AiWireFormat wireFormat;

  /// Endpoint used when the user hasn't overridden it (only meaningful
  /// when [endpointEditable] is false).
  final String defaultEndpoint;

  /// Model prefilled when the provider is selected ('' = let the user
  /// type one).
  final String defaultModel;

  /// A key is required for this provider to work.
  final bool needsKey;

  /// The user must/can supply the endpoint themselves (local & custom
  /// providers); the Settings screen shows the endpoint field then.
  final bool endpointEditable;

  /// How thinking mode is controlled on this provider (see
  /// [AiThinkingStyle]).
  final AiThinkingStyle thinkingStyle;

  bool get isAnthropic => wireFormat == AiWireFormat.anthropic;
}

/// The provider dropdown in Settings > AI Editing, in display order. The
/// default models are ids from the providers' own model lists (December
/// 2026); a family name such as "gemini-3" is refused.
const List<AiProviderDef> kAiProviders = [
  // GoProxy (see lib/goproxy/): the user's own multi-account proxy. Its
  // endpoint and token are filled in by Settings > GoProxy > "Use for AI
  // editing" (an API user named codeview), or typed by hand.
  AiProviderDef(
    id: 'goproxy',
    label: 'GoProxy',
    wireFormat: AiWireFormat.openAiCompatible,
    defaultEndpoint: '',
    defaultModel: '',
    needsKey: true,
    endpointEditable: true,
  ),
  AiProviderDef(
    id: 'openai',
    label: 'OpenAI',
    wireFormat: AiWireFormat.openAiCompatible,
    defaultEndpoint: 'https://api.openai.com/v1/chat/completions',
    defaultModel: 'gpt-6.2-sol',
    needsKey: true,
  ),
  AiProviderDef(
    id: 'anthropic',
    label: 'Anthropic',
    wireFormat: AiWireFormat.anthropic,
    defaultEndpoint: 'https://api.anthropic.com/v1/messages',
    defaultModel: 'claude-sonnet-5-6',
    needsKey: true,
  ),
  AiProviderDef(
    id: 'gemini',
    label: 'Gemini',
    wireFormat: AiWireFormat.openAiCompatible,
    defaultEndpoint:
        'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
    defaultModel: 'gemini-3.8-flash',
    needsKey: true,
  ),
  AiProviderDef(
    id: 'deepseek',
    label: 'DeepSeek',
    wireFormat: AiWireFormat.openAiCompatible,
    defaultEndpoint: 'https://api.deepseek.com/v1/chat/completions',
    defaultModel: 'deepseek-flash',
    needsKey: true,
    thinkingStyle: AiThinkingStyle.deepSeek,
  ),
  AiProviderDef(
    id: 'openrouter',
    label: 'OpenRouter',
    wireFormat: AiWireFormat.openAiCompatible,
    defaultEndpoint: 'https://openrouter.ai/api/v1/chat/completions',
    defaultModel: 'qwen/qwen3-32b',
    needsKey: true,
  ),
  AiProviderDef(
    id: 'local-openai',
    label: 'Local OpenAI Compatible API',
    wireFormat: AiWireFormat.openAiCompatible,
    defaultEndpoint: '',
    defaultModel: '',
    needsKey: false,
    endpointEditable: true,
  ),
  AiProviderDef(
    id: 'ollama',
    label: 'Ollama',
    wireFormat: AiWireFormat.openAiCompatible,
    defaultEndpoint: 'http://localhost:11434/v1/chat/completions',
    defaultModel: '',
    needsKey: false,
    endpointEditable: true,
  ),
  AiProviderDef(
    id: 'lmstudio',
    label: 'LM Studio',
    wireFormat: AiWireFormat.openAiCompatible,
    defaultEndpoint: 'http://localhost:1234/v1/chat/completions',
    defaultModel: '',
    needsKey: false,
    endpointEditable: true,
  ),
  AiProviderDef(
    id: 'vllm',
    label: 'vLLM',
    wireFormat: AiWireFormat.openAiCompatible,
    defaultEndpoint: 'http://localhost:8000/v1/chat/completions',
    defaultModel: '',
    needsKey: false,
    endpointEditable: true,
  ),
  AiProviderDef(
    id: 'custom',
    label: 'Custom Endpoint',
    wireFormat: AiWireFormat.openAiCompatible,
    defaultEndpoint: '',
    defaultModel: '',
    needsKey: false,
    endpointEditable: true,
    thinkingStyle: AiThinkingStyle.chatTemplateKwargs,
  ),
];

/// The default provider. DeepSeek is the provider the app is tested with
/// (OpenAI-compatible wire format, no key for local runs is not an
/// option, so Settings must be filled in before first use).
const String kDefaultAiProviderId = 'deepseek';

/// Looks a provider up by id; falls back to the default when unknown.
AiProviderDef aiProviderById(String id) {
  for (final provider in kAiProviders) {
    if (provider.id == id) return provider;
  }
  return aiProviderById(kDefaultAiProviderId);
}

/// When an AI edit is applied without asking ("When AI changes your
/// text"):
/// - [ask]: always show the confirm card,
/// - [smart]: light fixes apply silently (with Undo), anything that needs
///   attention shows the card (see `edit_risk.dart`),
/// - [always]: every edit applies silently (with Undo).
/// Clarification questions are asked in every mode — never auto-answered.
enum AiApplyMode { ask, smart, always }

/// The mode implied by the two legacy switches (before [AiApplyMode]):
/// asking off → [AiApplyMode.always]; asking on + auto-apply off →
/// [AiApplyMode.ask]; otherwise (the defaults) → [AiApplyMode.smart].
AiApplyMode legacyApplyMode({
  required bool askBeforeApply,
  required bool autoApplySimple,
}) {
  if (!askBeforeApply) return AiApplyMode.always;
  return autoApplySimple ? AiApplyMode.smart : AiApplyMode.ask;
}

/// Completes a user-typed endpoint to the request URL the wire format
/// needs, so a base address works as well as the full URL:
///
/// - OpenAI-compatible: `…/chat/completions` is kept; a bare host gets
///   `/v1/chat/completions`; `…/completions` / `…/models` are corrected
///   to `…/chat/completions`; any other path (`/v1`, `/api/v1`,
///   `/v1beta/openai`, `/zen/go/v1`) gets `/chat/completions` appended.
/// - Anthropic: `…/messages` is kept; a bare host gets `/v1/messages`;
///   any other path gets `/messages` appended.
///
/// Scheme, host, port and query are preserved; an empty or unparseable
/// value is returned trimmed.
String normalizeLlmEndpoint(String raw, AiWireFormat format) {
  final value = raw.trim();
  if (value.isEmpty) return '';
  final uri = Uri.tryParse(value);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) return value;
  var path = uri.path.replaceAll(RegExp(r'/+$'), '');
  if (format == AiWireFormat.anthropic) {
    if (!path.endsWith('/messages')) {
      path = path.isEmpty ? '/v1/messages' : '$path/messages';
    }
  } else if (!path.endsWith('/chat/completions')) {
    if (path.isEmpty) {
      path = '/v1/chat/completions';
    } else if (path.endsWith('/completions') || path.endsWith('/models')) {
      path = '${path.substring(0, path.lastIndexOf('/'))}/chat/completions';
    } else {
      path = '$path/chat/completions';
    }
  }
  return uri.replace(path: path).toString();
}

/// Snapshot of the AI editing settings the voice flow acts on.
class AiSettings {
  const AiSettings({
    required this.enabled,
    required this.providerId,
    required this.model,
    required this.endpoint,
    required this.apiKey,
    required this.temperature,
    this.askBeforeApply = true,
    this.autoApplySimple = true,
    this.applyMode,
    this.thinking = false,
  });

  final bool enabled;
  final String providerId;
  final String model;
  final String endpoint;
  final String apiKey;
  final double temperature;

  /// Legacy switches — only consulted when [applyMode] is null.
  final bool askBeforeApply;
  final bool autoApplySimple;

  /// The user's apply mode; null = derive from the legacy switches.
  final AiApplyMode? applyMode;

  AiApplyMode get effectiveApplyMode =>
      applyMode ??
      legacyApplyMode(
        askBeforeApply: askBeforeApply,
        autoApplySimple: autoApplySimple,
      );

  /// Whether the model should reason before answering ("thinking mode").
  /// Only meaningful on providers with a [AiThinkingStyle] knob.
  final bool thinking;

  AiProviderDef get provider => aiProviderById(providerId);

  /// The endpoint actually used: the user's override, else the provider
  /// default — completed by [normalizeLlmEndpoint] (a base address like
  /// `http://host:8000/v1` becomes `…/v1/chat/completions`).
  String get effectiveEndpoint {
    final trimmed = endpoint.trim();
    return normalizeLlmEndpoint(
      trimmed.isNotEmpty ? trimmed : provider.defaultEndpoint,
      provider.wireFormat,
    );
  }
}

/// [model], or what replaced it: DeepSeek announced the end of these names
/// for July 2026. Only for DeepSeek itself: another server at the user's own
/// [endpoint] may still call its models so.
String currentAiModel({
  required String providerId,
  required String endpoint,
  required String model,
}) {
  const ended = {'deepseek-chat', 'deepseek-reasoner'};
  if (providerId != 'deepseek' || !ended.contains(model.trim())) return model;
  final own = aiProviderById(providerId);
  final at = Uri.tryParse(endpoint.trim())?.host ?? '';
  return at.isEmpty || at == Uri.parse(own.defaultEndpoint).host
      ? own.defaultModel
      : model;
}
