import 'package:flutter/material.dart';

import 'package:codeview/ai/ai_connection_check.dart';
import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/ui/goproxy_settings_tab.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/speech/speech_service.dart';
import 'package:codeview/vpn/vpn_controller.dart';

/// Fallback recognition languages when the device's recognizer doesn't
/// answer the language-details query (some services only reply while
/// running). The recognizer silently ignores codes it doesn't support.
///
/// v1 ships the five languages the user actually dictates in; extend as
/// needed.
const Map<String, String> kFallbackRecognitionLanguages = {
  'en-US': 'English',
  'hy-AM': 'Armenian',
  'ru-RU': 'Russian',
  'fr-FR': 'French',
  'de-DE': 'German',
};

/// App settings screen.
///
/// Sections: Voice Input (push-to-talk), Debug. New settings are added as
/// their own section/tiles here.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.store,
    this.vpnController,
    this.onVpnConnect,
    this.aiConnectionCheck = checkAiConnection,
    this.goProxy,
    this.onGoProxyImport,
    this.onOpenGoProxyWebUi,
    this.goProxyConfigureAi,
  });

  /// Test seam: replaces "Use GoProxy for AI editing" (default: the real
  /// API user + model lookup).
  final Future<String> Function(GoProxyConnection connection)?
  goProxyConfigureAi;

  /// Settings > GoProxy (null: the tab explains it needs the main screen).
  final GoProxyController? goProxy;

  /// Imports GoProxy's Remote PCs into the server list (HomeScreen).
  final GoProxyImportFn? onGoProxyImport;

  /// Opens GoProxy's own web UI as a tab.
  final ValueChanged<String>? onOpenGoProxyWebUi;

  final SettingsStore store;

  /// Settings > AI Editing > Test connection (injectable for tests).
  final Future<AiConnectionResult> Function(AiSettings settings)
  aiConnectionCheck;

  /// The shared VPN controller (from the home screen). When null, the
  /// VPN status/controls row is hidden and only the reload setting shows.
  final VpnController? vpnController;

  /// The home screen's unified connect path (reads profile + credentials
  /// from the store, with the connect timeout and retry bookkeeping).
  /// Every connect action in the VPN tab must go through this.
  final Future<void> Function()? onVpnConnect;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _debugOverlay = false;
  bool _voiceEnabled = false;
  String _pttFeedback = 'none';
  bool _pttPreview = false;
  int _pttSoundVolume = 50;
  String _vpnReloadMode = 'failed-stale';
  int _vpnReloadDelay = 2;
  bool _voiceAutoFocus = false;
  bool _voiceAutoSend = false;
  List<String> _voiceLanguages = const [];
  Map<String, String> _languageNames = const {};
  int _drawerZoneTop = 0;
  int _drawerZoneHeight = 30;
  int _drawerSwipe = 10;
  int _switchZoneBottom = 0;
  int _switchZoneHeight = 15;
  int _switchSwipe = 30;
  bool _aiEnabled = false;
  String _aiProvider = kDefaultAiProviderId;
  String _aiModel = '';
  String _aiEndpoint = '';
  String _aiApiKey = '';
  double _aiTemperature = 0.2;
  AiApplyMode _aiApplyMode = AiApplyMode.smart;
  bool _keepScreenOn = false;
  bool _aiThinking = true;
  bool _aiSecondButton = true;
  late final TextEditingController _aiModelController;
  late final TextEditingController _aiEndpointController;
  late final TextEditingController _aiApiKeyController;
  bool _aiKeyVisible = false;

  /// Test connection: running, and the last result (null = not run).
  bool _aiTesting = false;
  AiConnectionResult? _aiTestResult;

  @override
  void initState() {
    super.initState();
    _aiModelController = TextEditingController();
    _aiEndpointController = TextEditingController();
    _aiApiKeyController = TextEditingController();
    _load();
    _loadLanguageNames();
  }

  @override
  void dispose() {
    _aiModelController.dispose();
    _aiEndpointController.dispose();
    _aiApiKeyController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final store = widget.store;
    final values = await Future.wait([
      store.loadDebugOverlay(),
      store.loadVoiceEnabled(),
      store.loadPttFeedback(),
      store.loadPttPreview(),
      store.loadPttSoundVolume(),
      store.loadVpnReloadMode(),
      store.loadVpnReloadDelay(),
      store.loadVoiceAutoFocus(),
      store.loadVoiceAutoSend(),
      store.loadVoiceLanguages(),
      store.loadDrawerZoneTop(),
      store.loadDrawerZoneHeight(),
      store.loadDrawerSwipe(),
      store.loadSwitchZoneBottom(),
      store.loadSwitchZoneHeight(),
      store.loadSwitchSwipe(),
      store.loadAiEnabled(),
      store.loadAiProvider(),
      store.loadAiModel(),
      store.loadAiEndpoint(),
      store.loadAiApiKey(),
      store.loadAiTemperature(),
      store.loadAiApplyMode(),
      store.loadAiThinking(),
      store.loadAiSecondButton(),
      store.loadKeepScreenOn(),
    ]);
    if (!mounted) return;
    setState(() {
      _debugOverlay = values[0] as bool;
      _voiceEnabled = values[1] as bool;
      _pttFeedback = values[2] as String;
      _pttPreview = values[3] as bool;
      _pttSoundVolume = values[4] as int;
      _vpnReloadMode = values[5] as String;
      _vpnReloadDelay = values[6] as int;
      _voiceAutoFocus = values[7] as bool;
      _voiceAutoSend = values[8] as bool;
      _voiceLanguages = values[9] as List<String>;
      _drawerZoneTop = values[10] as int;
      _drawerZoneHeight = values[11] as int;
      _drawerSwipe = values[12] as int;
      _switchZoneBottom = values[13] as int;
      _switchZoneHeight = values[14] as int;
      _switchSwipe = values[15] as int;
      _aiEnabled = values[16] as bool;
      _aiProvider = values[17] as String;
      _aiModel = values[18] as String;
      _aiEndpoint = values[19] as String;
      _aiApiKey = values[20] as String;
      _aiTemperature = values[21] as double;
      _aiApplyMode = values[22] as AiApplyMode;
      _aiThinking = values[23] as bool;
      _aiSecondButton = values[24] as bool;
      _keepScreenOn = values[25] as bool;
      _aiModelController.text = _aiModel;
      _aiEndpointController.text = _aiEndpoint;
      _aiApiKeyController.text = _aiApiKey;
    });
  }

  /// Re-reads the AI Editing fields from the store — after Settings >
  /// GoProxy switched AI editing to GoProxy, so this screen never shows,
  /// tests or writes back the previous provider's key.
  Future<void> _reloadAiFields() async {
    final store = widget.store;
    final values = await Future.wait<Object>([
      store.loadAiEnabled(),
      store.loadAiProvider(),
      store.loadAiModel(),
      store.loadAiEndpoint(),
      store.loadAiApiKey(),
    ]);
    if (!mounted) return;
    setState(() {
      _aiEnabled = values[0] as bool;
      _aiProvider = values[1] as String;
      _aiModel = values[2] as String;
      _aiEndpoint = values[3] as String;
      _aiApiKey = values[4] as String;
      _aiModelController.text = _aiModel;
      _aiEndpointController.text = _aiEndpoint;
      _aiApiKeyController.text = _aiApiKey;
    });
  }

  /// Fetches the recognizer's language list (for the summary subtitle);
  /// falls back to the curated list when the device doesn't answer.
  Future<void> _loadLanguageNames() async {
    final names = await NativeSpeechService().supportedLanguages();
    if (mounted && names.isNotEmpty) {
      setState(() => _languageNames = names);
    } else if (mounted) {
      setState(() => _languageNames = kFallbackRecognitionLanguages);
    }
  }

  String get _voiceLanguagesSummary {
    if (_voiceLanguages.isEmpty) return 'System default';
    return _voiceLanguages
        .map((code) => _languageNames[code] ?? code)
        .join(', ');
  }

  Future<void> _pickVoiceLanguages() async {
    final service = NativeSpeechService();
    final queried = await service.supportedLanguages();
    if (!mounted) return;
    // Devices whose recognizer doesn't answer the query fall back to the
    // curated list — recognition still works, unsupported codes are
    // silently ignored by the service.
    final available = queried.isEmpty ? kFallbackRecognitionLanguages : queried;
    final picked = await showDialog<List<String>>(
      context: context,
      builder: (context) => _LanguagePickerDialog(
        available: available,
        selected: _voiceLanguages,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _voiceLanguages = picked;
      _languageNames = available;
    });
    await widget.store.setVoiceLanguages(picked);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DefaultTabController(
      length: 6,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Settings'),
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: const [
              Tab(text: 'Voice Input'),
              Tab(text: 'Gestures'),
              Tab(text: 'VPN'),
              Tab(text: 'Display'),
              Tab(text: 'AI Editing'),
              Tab(text: 'GoProxy'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _sectionList(<Widget>[
              SwitchListTile(
                key: const Key('voice-enabled-toggle'),
                title: const Text('Enable Voice Input'),
                subtitle: const Text(
                  'Show the microphone button to dictate into the OpenCode '
                  'chat input.',
                ),
                value: _voiceEnabled,
                onChanged: (v) {
                  setState(() => _voiceEnabled = v);
                  widget.store.setVoiceEnabled(v);
                },
              ),
              SwitchListTile(
                key: const Key('voice-autofocus-toggle'),
                title: const Text('Auto Focus Input After Recognition'),
                subtitle: const Text(
                  'Keep the chat input focused after '
                  'inserting text.',
                ),
                value: _voiceAutoFocus,
                onChanged: (v) {
                  setState(() => _voiceAutoFocus = v);
                  widget.store.setVoiceAutoFocus(v);
                },
              ),
              SwitchListTile(
                key: const Key('voice-autosend-toggle'),
                title: const Text('Auto Send After Recognition'),
                subtitle: const Text(
                  'Send the message right after inserting '
                  'the recognized text.',
                ),
                value: _voiceAutoSend,
                onChanged: (v) {
                  setState(() => _voiceAutoSend = v);
                  widget.store.setVoiceAutoSend(v);
                },
              ),
              ListTile(
                key: const Key('voice-languages-tile'),
                title: const Text('Recognition languages'),
                subtitle: Text(_voiceLanguagesSummary),
                trailing: const Icon(Icons.chevron_right),
                onTap: _pickVoiceLanguages,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  'PTT button feedback',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SegmentedButton<String>(
                  key: const Key('ptt-feedback-selector'),
                  segments: const [
                    ButtonSegment(
                      value: 'none',
                      label: Text('None'),
                      icon: Icon(Icons.notifications_off_outlined),
                    ),
                    ButtonSegment(
                      value: 'vibrate',
                      label: Text('Vibrate'),
                      icon: Icon(Icons.vibration),
                    ),
                    ButtonSegment(
                      value: 'sound',
                      label: Text('Sound'),
                      icon: Icon(Icons.volume_up_outlined),
                    ),
                  ],
                  selected: {_pttFeedback},
                  onSelectionChanged: (selection) {
                    setState(() => _pttFeedback = selection.first);
                    widget.store.setPttFeedback(selection.first);
                  },
                ),
              ),
              if (_pttFeedback == 'sound')
                _PercentSliderTile(
                  key: const Key('ptt-sound-volume-slider'),
                  title: 'Sound volume',
                  value: _pttSoundVolume,
                  min: 10,
                  max: 100,
                  suffix: '%',
                  onChanged: (v) {
                    setState(() => _pttSoundVolume = v);
                    widget.store.setPttSoundVolume(v);
                  },
                ),
              SwitchListTile(
                key: const Key('ptt-preview-toggle'),
                title: const Text('Live text preview'),
                subtitle: const Text(
                  'Show recognized text live in a small window next to the '
                  'microphone; it reaches the chat input only after release.',
                ),
                value: _pttPreview,
                onChanged: (v) {
                  setState(() => _pttPreview = v);
                  widget.store.setPttPreview(v);
                },
              ),
            ]),
            _sectionList(<Widget>[
              _PercentSliderTile(
                key: const Key('drawer-zone-top-slider'),
                title: 'Menu swipe zone — position from top',
                value: _drawerZoneTop,
                min: 0,
                max: 60,
                suffix: '% of screen height',
                onChanged: (v) {
                  setState(() => _drawerZoneTop = v);
                  widget.store.setDrawerZoneTop(v);
                },
              ),
              _PercentSliderTile(
                key: const Key('drawer-zone-height-slider'),
                title: 'Menu swipe zone — height',
                value: _drawerZoneHeight,
                min: 10,
                max: 50,
                suffix: '% of screen height',
                onChanged: (v) {
                  setState(() => _drawerZoneHeight = v);
                  widget.store.setDrawerZoneHeight(v);
                },
              ),
              _PercentSliderTile(
                key: const Key('drawer-swipe-slider'),
                title: 'Menu swipe distance to open',
                value: _drawerSwipe,
                min: 5,
                max: 25,
                suffix: '% of screen width',
                onChanged: (v) {
                  setState(() => _drawerSwipe = v);
                  widget.store.setDrawerSwipe(v);
                },
              ),
              _PercentSliderTile(
                key: const Key('switch-zone-bottom-slider'),
                title: 'Server-switch zone — position from bottom',
                value: _switchZoneBottom,
                min: 0,
                max: 60,
                suffix: '% of screen height',
                onChanged: (v) {
                  setState(() => _switchZoneBottom = v);
                  widget.store.setSwitchZoneBottom(v);
                },
              ),
              _PercentSliderTile(
                key: const Key('switch-zone-height-slider'),
                title: 'Server-switch zone — height',
                value: _switchZoneHeight,
                min: 5,
                max: 30,
                suffix: '% of screen height',
                onChanged: (v) {
                  setState(() => _switchZoneHeight = v);
                  widget.store.setSwitchZoneHeight(v);
                },
              ),
              _PercentSliderTile(
                key: const Key('switch-swipe-slider'),
                title: 'Server-switch swipe distance to switch',
                value: _switchSwipe,
                min: 10,
                max: 60,
                suffix: '% of screen width',
                onChanged: (v) {
                  setState(() => _switchSwipe = v);
                  widget.store.setSwitchSwipe(v);
                },
              ),
            ]),
            _sectionList(<Widget>[
              if (widget.vpnController != null)
                _VpnSettingsRow(
                  vpn: widget.vpnController!,
                  store: widget.store,
                  onConnect: widget.onVpnConnect,
                ),
              ListTile(
                title: const Text('Reload pages after VPN reconnect'),
                subtitle: const Text(
                  'Pages that failed to load are always reloaded; stale '
                  'pages (not loaded since the connect) only with the '
                  'broader mode.',
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SegmentedButton<String>(
                  key: const Key('vpn-reload-selector'),
                  segments: const [
                    ButtonSegment(value: 'failed', label: Text('Failed pages')),
                    ButtonSegment(
                      value: 'failed-stale',
                      label: Text('Failed + stale'),
                    ),
                  ],
                  selected: {_vpnReloadMode},
                  onSelectionChanged: (selection) {
                    setState(() => _vpnReloadMode = selection.first);
                    widget.store.setVpnReloadMode(selection.first);
                  },
                ),
              ),
              _PercentSliderTile(
                key: const Key('vpn-reload-delay-slider'),
                title: 'Reload delay after VPN connects',
                value: _vpnReloadDelay,
                min: 0,
                max: 10,
                suffix: 's',
                onChanged: (v) {
                  setState(() => _vpnReloadDelay = v);
                  widget.store.setVpnReloadDelay(v);
                },
              ),
            ]),
            _sectionList(<Widget>[
              SwitchListTile(
                key: const Key('keep-screen-on-toggle'),
                title: const Text('Keep screen awake'),
                subtitle: const Text(
                  'The screen never turns off by itself while codeview is '
                  'open. It sleeps normally again once you close the app or '
                  'switch to another one.',
                ),
                value: _keepScreenOn,
                onChanged: (v) {
                  setState(() => _keepScreenOn = v);
                  widget.store.setKeepScreenOn(v);
                },
              ),
              SwitchListTile(
                key: const Key('debug-overlay-toggle'),
                title: const Text('Show CPU / RAM usage'),
                subtitle: const Text(
                  'Live CPU, system RAM and app RAM usage in the top-right '
                  'corner of the screen.',
                ),
                value: _debugOverlay,
                onChanged: (v) {
                  setState(() => _debugOverlay = v);
                  widget.store.setDebugOverlay(v);
                },
              ),
            ]),
            _buildAiSection(theme),
            widget.goProxy == null
                ? const Center(
                    child: Text('Open Settings from the main screen.'),
                  )
                : GoProxySettingsTab(
                    controller: widget.goProxy!,
                    onImportPcs: widget.onGoProxyImport,
                    onOpenWebUi: widget.onOpenGoProxyWebUi,
                    configureAi: widget.goProxyConfigureAi,
                    onAiConfigured: _reloadAiFields,
                  ),
          ],
        ),
      ),
    );
  }

  /// The Settings > AI Editing tab: provider configuration for the
  /// LLM-backed voice editing flow.
  /// "Calls: `url`" under the Endpoint field when the typed address is
  /// completed (see [normalizeLlmEndpoint]); null when used as typed.
  String? get _calledEndpoint {
    final typed = _aiEndpoint.trim();
    if (typed.isEmpty) return null;
    final called = normalizeLlmEndpoint(
      typed,
      aiProviderById(_aiProvider).wireFormat,
    );
    return called == typed ? null : 'Calls: $called';
  }

  /// "Test connection": one real mini edit with the CURRENT settings
  /// (unsaved typing included), result shown inline.
  Future<void> _runAiTest() async {
    setState(() {
      _aiTesting = true;
      _aiTestResult = null;
    });
    final result = await widget.aiConnectionCheck(
      AiSettings(
        enabled: true,
        providerId: _aiProvider,
        model: _aiModel,
        endpoint: _aiEndpoint,
        apiKey: _aiApiKey,
        temperature: _aiTemperature,
        thinking: _aiThinking,
        applyMode: _aiApplyMode,
      ),
    );
    if (!mounted) return;
    setState(() {
      _aiTesting = false;
      _aiTestResult = result;
    });
  }

  Widget _aiTestRow(ThemeData theme) {
    final result = _aiTestResult;
    final color = result == null
        ? theme.colorScheme.onSurfaceVariant
        : result.ok
        ? Colors.green.shade600
        : theme.colorScheme.error;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          OutlinedButton.icon(
            key: const Key('ai-test-button'),
            onPressed: _aiTesting ? null : _runAiTest,
            icon: _aiTesting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.network_check_rounded),
            label: Text(_aiTesting ? 'Testing…' : 'Test connection'),
          ),
          if (result != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                key: const Key('ai-test-result'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    result.ok
                        ? Icons.check_circle_rounded
                        : Icons.error_outline_rounded,
                    size: 18,
                    color: color,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      result.message,
                      style: theme.textTheme.bodySmall?.copyWith(color: color),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAiSection(ThemeData theme) {
    return _sectionList(<Widget>[
      SwitchListTile(
        key: const Key('ai-enabled-toggle'),
        title: const Text('Enable AI Editing Assistant'),
        subtitle: const Text(
          'When the chat input already contains text, dictated speech is '
          'sent to an LLM as an editing instruction instead of being '
          'inserted directly.',
        ),
        value: _aiEnabled,
        onChanged: (v) {
          setState(() => _aiEnabled = v);
          widget.store.setAiEnabled(v);
        },
      ),
      if (_aiEnabled) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: DropdownButtonFormField<String>(
            key: const Key('ai-provider-dropdown'),
            initialValue: _aiProvider,
            decoration: const InputDecoration(
              labelText: 'LLM provider',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final provider in kAiProviders)
                DropdownMenuItem(
                  value: provider.id,
                  child: Text(provider.label),
                ),
            ],
            onChanged: (id) {
              if (id == null) return;
              _onAiProviderChanged(id);
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            key: const Key('ai-model-field'),
            controller: _aiModelController,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Model',
              hintText: aiProviderById(_aiProvider).defaultModel.isEmpty
                  ? 'e.g. deepseek-v4-flash'
                  : 'e.g. ${aiProviderById(_aiProvider).defaultModel}',
              border: const OutlineInputBorder(),
            ),
            onChanged: (v) {
              setState(() => _aiModel = v);
              widget.store.setAiModel(v);
            },
          ),
        ),
        if (aiProviderById(_aiProvider).endpointEditable)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              key: const Key('ai-endpoint-field'),
              controller: _aiEndpointController,
              autocorrect: false,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: 'Endpoint',
                hintText: 'https://…/v1 or the full …/v1/chat/completions',
                border: const OutlineInputBorder(),
                // A base address is completed automatically — show the URL
                // that is actually called.
                helperText: _calledEndpoint,
                helperMaxLines: 2,
              ),
              onChanged: (v) {
                setState(() => _aiEndpoint = v);
                widget.store.setAiEndpoint(v);
              },
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            key: const Key('ai-api-key-field'),
            controller: _aiApiKeyController,
            obscureText: !_aiKeyVisible,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'API key',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: Icon(
                  _aiKeyVisible ? Icons.visibility_off : Icons.visibility,
                ),
                tooltip: _aiKeyVisible ? 'Hide key' : 'Show key',
                onPressed: () => setState(() => _aiKeyVisible = !_aiKeyVisible),
              ),
            ),
            onChanged: (v) {
              setState(() => _aiApiKey = v);
              widget.store.setAiApiKey(v);
            },
          ),
        ),
        _aiTestRow(theme),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Temperature', style: theme.textTheme.bodyMedium),
                  Text(
                    _aiTemperature.toStringAsFixed(2),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.primary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              Slider(
                key: const Key('ai-temperature-slider'),
                value: _aiTemperature,
                min: 0,
                max: 1,
                divisions: 20,
                label: _aiTemperature.toStringAsFixed(2),
                onChanged: (v) {
                  setState(() => _aiTemperature = v);
                  widget.store.setAiTemperature(v);
                },
              ),
            ],
          ),
        ),
        ListTile(
          title: const Text('When AI changes your text'),
          subtitle: Text(switch (_aiApplyMode) {
            AiApplyMode.ask => 'Always show the change for a quick OK.',
            AiApplyMode.smart =>
              'Small fixes (spelling, grammar, punctuation) apply right away '
                  'with Undo; anything bigger asks first.',
            AiApplyMode.always =>
              'Every change applies right away — Undo stays available.',
          }),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: SegmentedButton<AiApplyMode>(
            key: const Key('ai-apply-mode'),
            segments: const [
              ButtonSegment(
                value: AiApplyMode.ask,
                label: Text('Ask', key: Key('ai-apply-mode-ask')),
              ),
              ButtonSegment(
                value: AiApplyMode.smart,
                label: Text('Smart', key: Key('ai-apply-mode-smart')),
              ),
              ButtonSegment(
                value: AiApplyMode.always,
                label: Text('Always', key: Key('ai-apply-mode-always')),
              ),
            ],
            selected: {_aiApplyMode},
            showSelectedIcon: false,
            onSelectionChanged: (selection) {
              setState(() => _aiApplyMode = selection.first);
              widget.store.setAiApplyMode(selection.first);
            },
          ),
        ),
        if (aiProviderById(_aiProvider).thinkingStyle != AiThinkingStyle.none)
          SwitchListTile(
            key: const Key('ai-thinking-toggle'),
            title: const Text('Thinking mode'),
            subtitle: const Text(
              'Let the model reason before answering. Makes open-ended '
              'edits (improve, fix grammar) actually produce changes; off '
              'is faster but may return the text unchanged.',
            ),
            value: _aiThinking,
            onChanged: (v) {
              setState(() => _aiThinking = v);
              widget.store.setAiThinking(v);
            },
          ),
        SwitchListTile(
          key: const Key('ai-second-button-toggle'),
          title: const Text('Separate button for AI edits'),
          subtitle: const Text(
            'Show a second push-to-talk button (above the mic) that sends '
            'dictation to the AI editor; the mic itself then always just '
            'inserts text. Off: one button with the smart behavior.',
          ),
          value: _aiSecondButton,
          onChanged: (v) {
            setState(() => _aiSecondButton = v);
            widget.store.setAiSecondButton(v);
          },
        ),
      ],
    ]);
  }

  /// Applies a provider selection: prefills the endpoint (empty for
  /// providers without one, e.g. Custom Endpoint) and the model default.
  void _onAiProviderChanged(String id) {
    final provider = aiProviderById(id);
    setState(() {
      _aiProvider = id;
      if (provider.defaultModel.isNotEmpty) _aiModel = provider.defaultModel;
      _aiEndpoint = provider.defaultEndpoint;
      // GoProxy has no fixed address: use the connected one.
      final goProxy = widget.goProxy;
      if (id == 'goproxy' && goProxy != null && goProxy.isConfigured) {
        _aiEndpoint = goProxy.connection.proxyUrl;
      }
      _aiModelController.text = _aiModel;
      _aiEndpointController.text = _aiEndpoint;
    });
    widget.store.setAiProvider(id);
    widget.store.setAiModel(_aiModel);
    widget.store.setAiEndpoint(_aiEndpoint);
  }

  /// A scrollable group of settings items inside one card (used as the
  /// body of each tab).
  Widget _sectionList(List<Widget> children) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        Card(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          elevation: 0,
          color: theme.colorScheme.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(children: children),
        ),
      ],
    );
  }
}

/// A labeled slider for a percent-based setting: title + "value suffix"
/// on top, slider below.
class _PercentSliderTile extends StatelessWidget {
  const _PercentSliderTile({
    super.key,
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.suffix,
    required this.onChanged,
  });

  final String title;
  final int value;
  final int min;
  final int max;
  final String suffix;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(child: Text(title, style: theme.textTheme.bodyMedium)),
              Text(
                '$value $suffix',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.primary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          Slider(
            value: value.toDouble(),
            min: min.toDouble(),
            max: max.toDouble(),
            divisions: max - min,
            label: '$value%',
            onChanged: (v) => onChanged(v.round()),
          ),
        ],
      ),
    );
  }
}

/// Multi-select dialog for the push-to-talk recognition languages.
///
/// "System default" (empty selection) is the first row; checking any
/// language turns it off. Languages are sorted by display name.
class _LanguagePickerDialog extends StatefulWidget {
  const _LanguagePickerDialog({
    required this.available,
    required this.selected,
  });

  final Map<String, String> available;
  final List<String> selected;

  @override
  State<_LanguagePickerDialog> createState() => _LanguagePickerDialogState();
}

class _LanguagePickerDialogState extends State<_LanguagePickerDialog> {
  late final Set<String> _selected = widget.selected.toSet();

  @override
  Widget build(BuildContext context) {
    final entries = widget.available.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    return AlertDialog(
      title: const Text('Recognition languages'),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(
          shrinkWrap: true,
          children: [
            CheckboxListTile(
              key: const Key('lang-system-default'),
              title: const Text('System default'),
              subtitle: const Text('Let the device pick the language'),
              value: _selected.isEmpty,
              onChanged: (_) => setState(_selected.clear),
            ),
            const Divider(height: 1),
            for (final entry in entries)
              CheckboxListTile(
                key: Key('lang-${entry.key}'),
                title: Text(entry.value),
                value: _selected.contains(entry.key),
                onChanged: (checked) => setState(() {
                  if (checked == true) {
                    _selected.add(entry.key);
                  } else {
                    _selected.remove(entry.key);
                  }
                }),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_selected.toList()),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// VPN controls inside the Settings VPN tab: status, import, connect/
/// disconnect, credentials and profile removal. The flow lives here — the
/// home screen only shares the controller (for the top indicator), the
/// unified connect path, and the auto-connect.
class _VpnSettingsRow extends StatefulWidget {
  const _VpnSettingsRow({
    required this.vpn,
    required this.store,
    this.onConnect,
  });

  final VpnController vpn;
  final SettingsStore store;

  /// The home screen's unified connect path; falls back to a direct
  /// credential-less connect when absent (never the case in the app).
  final Future<void> Function()? onConnect;

  @override
  State<_VpnSettingsRow> createState() => _VpnSettingsRowState();
}

class _VpnSettingsRowState extends State<_VpnSettingsRow> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _passwordVisible = false;
  bool _loaded = false;
  String _profileName = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  /// The profile's display name — also the title of the VPN's own
  /// notification (passed to the engine on connect).
  final TextEditingController _name = TextEditingController();

  Future<void> _load() async {
    _username.text = await widget.store.loadVpnUsername();
    _password.text = await widget.store.loadVpnPassword();
    _profileName = await widget.store.loadVpnName();
    _name.text = _profileName;
    if (mounted) setState(() => _loaded = true);
  }

  Future<void> _connect() async {
    final config = await widget.store.loadVpnConfig();
    if (!mounted) return;
    if (config.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Import an .ovpn profile first')),
      );
      return;
    }
    if (widget.onConnect != null) {
      await widget.onConnect!();
      return;
    }
    widget.vpn.connect(
      config,
      await widget.store.loadVpnName(),
      username: _username.text.isEmpty ? null : _username.text,
      password: _password.text.isEmpty ? null : _password.text,
    );
  }

  Future<void> _import() async {
    final pick = await pickVpnProfile();
    if (!mounted || !pick.ok || pick.config.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Profile import cancelled')),
        );
      }
      return;
    }
    await widget.store.setVpnConfig(pick.config);
    await widget.store.setVpnName(pick.name);
    if (!mounted) return;
    _name.text = pick.name;
    setState(() => _profileName = pick.name);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('Profile ${pick.name} imported')));
    await _connect();
  }

  Future<void> _removeProfile() async {
    await widget.store.setVpnConfig('');
    await widget.store.setVpnName('');
    await widget.store.setVpnUsername('');
    await widget.store.setVpnPassword('');
    widget.vpn.disconnect();
    if (!mounted) return;
    _name.clear();
    _username.clear();
    _password.clear();
    setState(() => _profileName = '');
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('VPN profile removed')));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: widget.vpn,
      builder: (context, _) {
        final connected = widget.vpn.state == VpnConnectionState.connected;
        final busy =
            widget.vpn.state == VpnConnectionState.connecting ||
            widget.vpn.state == VpnConnectionState.disconnecting;
        final (label, color) = switch (widget.vpn.state) {
          VpnConnectionState.connected => ('Connected', Colors.green),
          VpnConnectionState.connecting ||
          VpnConnectionState.disconnecting => ('Connecting…', Colors.amber),
          VpnConnectionState.error => ('Error', scheme.error),
          VpnConnectionState.disconnected => ('Disconnected', scheme.outline),
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              key: const Key('vpn-settings-row'),
              leading: Icon(Icons.vpn_lock, color: color),
              title: Text(_profileName.isEmpty ? 'VPN' : 'VPN — $_profileName'),
              subtitle: Text(
                widget.vpn.state == VpnConnectionState.error &&
                        widget.vpn.error != null
                    ? 'Error — ${widget.vpn.error}'
                    : label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: const Key('vpn-import'),
                    tooltip: 'Import .ovpn',
                    onPressed: _import,
                    icon: const Icon(Icons.file_open_outlined),
                  ),
                  IconButton(
                    key: const Key('vpn-toggle'),
                    tooltip: connected ? 'Disconnect' : 'Connect',
                    onPressed: busy
                        ? null
                        : (connected ? widget.vpn.disconnect : _connect),
                    icon: Icon(
                      connected ? Icons.power_settings_new : Icons.power,
                      color: connected ? Colors.green : null,
                    ),
                  ),
                ],
              ),
            ),
            // Credentials for profiles with an `auth-user-pass`:
            // sent through the unified connect path with the profile.
            if (_loaded) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  key: const Key('vpn-name-field'),
                  controller: _name,
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    helperText:
                        'Shown in the VPN notification (from the next connect)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (v) {
                    setState(() => _profileName = v.trim());
                    widget.store.setVpnName(v.trim());
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  key: const Key('vpn-username-field'),
                  controller: _username,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'VPN username',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (v) => widget.store.setVpnUsername(v),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: TextField(
                  key: const Key('vpn-password-field'),
                  controller: _password,
                  obscureText: !_passwordVisible,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'VPN password',
                    border: const OutlineInputBorder(),
                    isDense: true,
                    suffixIcon: IconButton(
                      icon: Icon(
                        _passwordVisible
                            ? Icons.visibility_off
                            : Icons.visibility,
                      ),
                      tooltip: _passwordVisible ? 'Hide' : 'Show',
                      onPressed: () =>
                          setState(() => _passwordVisible = !_passwordVisible),
                    ),
                  ),
                  onChanged: (v) => widget.store.setVpnPassword(v),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: TextButton.icon(
                  key: const Key('vpn-remove-profile'),
                  onPressed: _removeProfile,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Remove profile'),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
