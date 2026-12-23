part of 'goproxy_models.dart';

/// The account GoProxy would use for the next request.
class GpNext {
  const GpNext({
    this.accountId = '',
    this.accountName = '',
    this.provider = '',
    this.dependsOnModel = false,
    this.note = '',
  });

  /// Null when GoProxy sent none (an older one, or no account can serve).
  static GpNext? fromJson(Object? json) {
    if (json is! Map) return null;
    final m = _map(json);
    return GpNext(
      accountId: _str(m['accountId']),
      accountName: _str(m['accountName']),
      provider: _str(m['provider']),
      dependsOnModel: _bool(m['dependsOnModel']),
      note: _str(m['note']),
    );
  }

  final String accountId;
  final String accountName;
  final String provider;
  final bool dependsOnModel;
  final String note;
}

/// `GET /api/routing/preview?model=`: who serves a model now and why, from
/// the router itself. Its sentences are shown as they are.
class GpPreview {
  const GpPreview({
    required this.paused,
    required this.accounts,
    this.next,
    this.because = '',
    this.error = '',
  });

  factory GpPreview.fromJson(Object? json) {
    final m = _map(json);
    return GpPreview(
      paused: _bool(m['paused']),
      next: GpNext.fromJson(m['next']),
      because: _str(m['because']),
      error: _str(_map(m['error'])['message']),
      accounts: [
        for (final a in _list(m['accounts']))
          GpPlace(
            id: _str(_map(a)['id']),
            name: _str(_map(a)['name']),
            provider: _str(_map(a)['provider']),
            place: _int(_map(a)['place']),
            state: _str(_map(a)['state']),
            because: _str(_map(a)['because']),
            until: _time(_map(a)['until']),
          ),
      ],
    );
  }

  final bool paused;
  final GpNext? next;
  final String because;

  /// What a client would be told when nobody can serve.
  final String error;
  final List<GpPlace> accounts;
}

/// Where one account stands for a model.
class GpPlace {
  const GpPlace({
    required this.id,
    required this.name,
    required this.provider,
    required this.place,
    required this.state,
    required this.because,
    this.until,
  });

  final String id;
  final String name;
  final String provider;

  /// From 1; 0 = not asked for this model.
  final int place;

  /// next | ready | over | unread | waiting | off | bad_key | no_model |
  /// not_used.
  final String state;
  final String because;
  final DateTime? until;
}

/// A request that is still open (`GET /api/requests/active`).
class GpActive {
  const GpActive({
    required this.id,
    required this.model,
    required this.phase,
    this.time,
    this.until,
    this.detail = '',
    this.accountId = '',
    this.sessionId = '',
    this.userName = '',
    this.inputTokens = 0,
    this.expectedFirstTokenMs = 0,
    this.firstTokenMs = 0,
    this.speedTps = 0,
    this.canResume = false,
    this.canCancel = false,
  });

  factory GpActive.fromJson(Object? json) {
    final m = _map(json);
    return GpActive(
      id: _str(m['id']),
      model: _str(m['model']),
      phase: _str(m['phase']),
      time: _time(m['time']),
      until: _time(m['until']),
      detail: _str(m['detail']),
      accountId: _str(m['accountId']),
      sessionId: _str(m['sessionId']),
      userName: _str(m['userName']),
      inputTokens: _int(m['inputTokens']),
      expectedFirstTokenMs: _int(m['expectedFirstTokenMs']),
      firstTokenMs: _int(m['firstTokenMs']),
      speedTps: _num(m['speedTps']),
      canResume: _bool(m['canResume']),
      canCancel: _bool(m['canCancel']),
    );
  }

  final String id;
  final String model;

  /// preparing | paused_peak | quota_wait | uploading |
  /// waiting_first_token | streaming.
  final String phase;
  final DateTime? time;
  final DateTime? until;
  final String detail;
  final String accountId;
  final String sessionId;
  final String userName;
  final int inputTokens;
  final int expectedFirstTokenMs;
  final int firstTokenMs;
  final double speedTps;

  /// Held for peak hours: may go on now.
  final bool canResume;
  final bool canCancel;

  /// What it does now, in the web UI's words.
  String get doing {
    final t = until?.toLocal();
    final end = t == null
        ? ''
        : ' until ${t.hour.toString().padLeft(2, '0')}:'
              '${t.minute.toString().padLeft(2, '0')}';
    return switch (phase) {
      'paused_peak' => 'paused for peak hours$end',
      'quota_wait' => detail.isEmpty ? 'waiting for quota$end' : detail,
      'uploading' => 'uploading ${fmtCount(inputTokens)} tokens',
      'waiting_first_token' =>
        'waiting for first token${expectedFirstTokenMs > 0 ? ' (≈${(expectedFirstTokenMs / 1000).round()} s expected)' : ''}',
      'streaming' =>
        'streaming${speedTps > 0 ? ' ${speedTps.round()} tok/s' : ''}'
            '${firstTokenMs > 0 ? ' · first token ${(firstTokenMs / 1000).toStringAsFixed(1)} s' : ''}',
      _ => phase.isEmpty ? 'preparing' : phase,
    };
  }
}
