String validateLiveTvSourceUrl(String value) {
  final text = value.trim();
  final normalized = text.contains('://') ? text : 'https://$text';
  final uri = Uri.tryParse(normalized);
  if (uri == null ||
      !uri.isAbsolute ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      !const {'http', 'https'}.contains(uri.scheme.toLowerCase())) {
    throw const FormatException(
      'Use an HTTP or HTTPS URL without embedded credentials.',
    );
  }
  return uri.toString();
}

class LiveTvProviderImportMatch {
  final String providerId;
  final String host;
  final String username;
  final String password;
  final String baseUrl;

  const LiveTvProviderImportMatch({
    required this.providerId,
    required this.host,
    required this.username,
    required this.password,
    required this.baseUrl,
  });
}

/// Percent-decodes a path segment; one with a stray percent sign is kept as typed.
String _decodeSegment(String segment) {
  try {
    return Uri.decodeComponent(segment);
  } on ArgumentError {
    return segment;
  }
}

LiveTvProviderImportMatch? parseLiveTvProviderImportUrl(String value) {
  final raw = value.trim();
  if (raw.isEmpty) {
    return null;
  }
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      !uri.isAbsolute ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') {
    return null;
  }
  final segments = uri.pathSegments;
  if (uri.host.toLowerCase() == 'infolink.me' &&
      segments.length == 6 &&
      segments[0] == 'api' &&
      segments[1] == 'list' &&
      segments[4] == 'm3u8' &&
      segments[5] == 'livetv') {
    final username = _decodeSegment(segments[2]).trim();
    final password = _decodeSegment(segments[3]).trim();
    if (username.isEmpty || password.isEmpty) {
      return null;
    }
    return LiveTvProviderImportMatch(
      providerId: 'infolink',
      host: uri.host.toLowerCase(),
      username: username,
      password: password,
      baseUrl:
          '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}',
    );
  }
  final username = uri.queryParameters['username']?.trim() ?? '';
  final password = uri.queryParameters['password']?.trim() ?? '';
  if (username.isEmpty || password.isEmpty) {
    return null;
  }
  final lowerPath = uri.path.toLowerCase();
  if (lowerPath.endsWith('/get.php') || lowerPath.endsWith('/player_api.php')) {
    final basePath = lowerPath.endsWith('/get.php')
        ? uri.path.substring(0, uri.path.length - '/get.php'.length)
        : uri.path.substring(0, uri.path.length - '/player_api.php'.length);
    final normalizedBasePath = basePath.replaceAll(RegExp(r'/+$'), '');
    return LiveTvProviderImportMatch(
      providerId: 'xtream',
      host: uri.host.toLowerCase(),
      username: username,
      password: password,
      baseUrl:
          '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}$normalizedBasePath',
    );
  }
  return null;
}

class LiveTvSource {
  final String id;
  final String name;
  final String type;
  final String? m3uUrl;
  final String? m3uMoviesUrl;
  final List<String> m3uSeriesUrls;
  final String? serverUrl;
  final String? username;
  final String? password;
  final String? epgUrl;
  final String? providerId;
  final int? providerRevision;
  final String? providerHost;
  final bool managed;
  final String? managedEpgTemplate;

  const LiveTvSource({
    required this.id,
    required this.name,
    required this.type,
    this.m3uUrl,
    this.m3uMoviesUrl,
    this.m3uSeriesUrls = const [],
    this.serverUrl,
    this.username,
    this.password,
    this.epgUrl,
    this.providerId,
    this.providerRevision,
    this.providerHost,
    this.managed = false,
    this.managedEpgTemplate,
  });

  bool get isM3u => type == 'm3u';
  bool get isXtream => type == 'xtream';

  LiveTvSource copyWith({
    String? id,
    String? name,
    String? type,
    String? m3uUrl,
    String? m3uMoviesUrl,
    List<String>? m3uSeriesUrls,
    String? serverUrl,
    String? username,
    String? password,
    String? epgUrl,
    String? providerId,
    int? providerRevision,
    String? providerHost,
    bool? managed,
    String? managedEpgTemplate,
  }) => LiveTvSource(
    id: id ?? this.id,
    name: name ?? this.name,
    type: type ?? this.type,
    m3uUrl: m3uUrl ?? this.m3uUrl,
    m3uMoviesUrl: m3uMoviesUrl ?? this.m3uMoviesUrl,
    m3uSeriesUrls: m3uSeriesUrls ?? this.m3uSeriesUrls,
    serverUrl: serverUrl ?? this.serverUrl,
    username: username ?? this.username,
    password: password ?? this.password,
    epgUrl: epgUrl ?? this.epgUrl,
    providerId: providerId ?? this.providerId,
    providerRevision: providerRevision ?? this.providerRevision,
    providerHost: providerHost ?? this.providerHost,
    managed: managed ?? this.managed,
    managedEpgTemplate: managedEpgTemplate ?? this.managedEpgTemplate,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'type': type,
    if (m3uUrl != null) 'm3uUrl': m3uUrl,
    if (m3uMoviesUrl != null) 'm3uMoviesUrl': m3uMoviesUrl,
    if (m3uSeriesUrls.isNotEmpty) 'm3uSeriesUrls': m3uSeriesUrls,
    if (serverUrl != null) 'serverUrl': serverUrl,
    if (username != null) 'username': username,
    if (password != null) 'password': password,
    if (epgUrl != null) 'epgUrl': epgUrl,
    if (providerId != null) 'providerId': providerId,
    if (providerRevision != null) 'providerRevision': providerRevision,
    if (providerHost != null) 'providerHost': providerHost,
    if (managed) 'managed': true,
    if (managedEpgTemplate != null) 'managedEpgTemplate': managedEpgTemplate,
  };

  factory LiveTvSource.fromJson(Map<String, dynamic> data) {
    final id = (data['id'] as String?)?.trim() ?? '';
    final name = (data['name'] as String?)?.trim() ?? '';
    final type = (data['type'] as String?)?.trim().toLowerCase() ?? '';
    if (id.isEmpty || name.isEmpty || !const {'m3u', 'xtream'}.contains(type)) {
      throw const FormatException('Invalid Live TV source definition.');
    }

    final m3uUrl = (data['m3uUrl'] as String?)?.trim();
    final m3uMoviesUrl = (data['m3uMoviesUrl'] as String?)?.trim();
    final rawSeries = data['m3uSeriesUrls'];
    final m3uSeriesUrls = <String>[
      if (rawSeries is List)
        ...rawSeries
            .map((item) => item.toString().trim())
            .where((item) => item.isNotEmpty),
    ];
    final serverUrl = (data['serverUrl'] as String?)?.trim();
    final username = (data['username'] as String?)?.trim();
    final password = (data['password'] as String?)?.trim();
    final epgUrl = (data['epgUrl'] as String?)?.trim();
    final providerId = (data['providerId'] as String?)?.trim().toLowerCase();
    final providerHost = (data['providerHost'] as String?)?.trim();
    final providerRevisionRaw = data['providerRevision'];
    final providerRevision = providerRevisionRaw is int
        ? providerRevisionRaw
        : int.tryParse(providerRevisionRaw?.toString() ?? '');
    final managed = data['managed'] == true;
    if (epgUrl != null && epgUrl.isNotEmpty) {
      validateLiveTvSourceUrl(epgUrl);
    }
    if (type == 'm3u') {
      if (m3uUrl == null || m3uUrl.isEmpty) {
        throw const FormatException('M3U source requires a playlist URL.');
      }
      validateLiveTvSourceUrl(m3uUrl);
      if (m3uMoviesUrl != null && m3uMoviesUrl.isNotEmpty) {
        validateLiveTvSourceUrl(m3uMoviesUrl);
      }
      for (final seriesUrl in m3uSeriesUrls) {
        validateLiveTvSourceUrl(seriesUrl);
      }
    } else {
      if (serverUrl == null ||
          serverUrl.isEmpty ||
          username == null ||
          username.isEmpty ||
          password == null ||
          password.isEmpty) {
        throw const FormatException(
          'Xtream source requires server URL, username, and password.',
        );
      }
      validateLiveTvSourceUrl(serverUrl);
    }
    return LiveTvSource(
      id: id,
      name: name,
      type: type,
      m3uUrl: m3uUrl,
      m3uMoviesUrl: m3uMoviesUrl?.isNotEmpty == true ? m3uMoviesUrl : null,
      m3uSeriesUrls: m3uSeriesUrls,
      serverUrl: serverUrl,
      username: username,
      password: password,
      epgUrl: epgUrl?.isNotEmpty == true ? epgUrl : null,
      providerId: providerId?.isNotEmpty == true ? providerId : null,
      providerRevision: providerRevision != null && providerRevision > 0
          ? providerRevision
          : null,
      providerHost: providerHost?.isNotEmpty == true ? providerHost : null,
      managed: managed,
      managedEpgTemplate: data['managedEpgTemplate'] as String?,
    );
  }
}

class LiveTvProviderDefinition {
  final String id;
  final String name;
  final String type;
  final bool enabled;
  final int order;
  final List<String> hosts;
  final Map<String, dynamic> templates;
  final Map<String, dynamic> defaults;

  const LiveTvProviderDefinition({
    required this.id,
    required this.name,
    required this.type,
    required this.enabled,
    required this.order,
    required this.hosts,
    required this.templates,
    required this.defaults,
  });

  bool get isTemplatedM3u => type == 'templated_m3u';
  bool get isXtream => type == 'xtream_api';

  factory LiveTvProviderDefinition.fromJson(Map<String, dynamic> data) {
    final id = (data['id'] as String?)?.trim().toLowerCase() ?? '';
    final name = (data['name'] as String?)?.trim() ?? '';
    final type = (data['type'] as String?)?.trim().toLowerCase() ?? '';
    if (id.isEmpty || name.isEmpty || type.isEmpty) {
      throw const FormatException('Invalid provider definition.');
    }
    final orderRaw = data['order'];
    final order = orderRaw is int ? orderRaw : int.tryParse('$orderRaw') ?? 0;
    return LiveTvProviderDefinition(
      id: id,
      name: name,
      type: type,
      enabled: data['enabled'] != false,
      order: order,
      hosts: (data['hosts'] is List)
          ? List<String>.from(
              (data['hosts'] as List)
                  .map((entry) => entry.toString().trim())
                  .where((entry) => entry.isNotEmpty),
            )
          : const [],
      templates: data['templates'] is Map
          ? Map<String, dynamic>.from(data['templates'] as Map)
          : const {},
      defaults: data['defaults'] is Map
          ? Map<String, dynamic>.from(data['defaults'] as Map)
          : const {},
    );
  }
}

class LiveTvProviderCatalog {
  final List<LiveTvProviderDefinition> providers;
  final int revision;
  const LiveTvProviderCatalog({
    required this.providers,
    required this.revision,
  });

  factory LiveTvProviderCatalog.fromJson(Map<String, dynamic> data) {
    final providersRaw = data['providers'];
    final providers = <LiveTvProviderDefinition>[
      if (providersRaw is List)
        ...providersRaw.map(
          (entry) => LiveTvProviderDefinition.fromJson(
            Map<String, dynamic>.from(entry),
          ),
        ),
    ]..sort((a, b) => a.order.compareTo(b.order));
    final revisionRaw = data['revision'];
    final revision = revisionRaw is int
        ? revisionRaw
        : int.tryParse('$revisionRaw') ?? 1;
    return LiveTvProviderCatalog(
      providers: providers.where((entry) => entry.enabled).toList(),
      revision: revision > 0 ? revision : 1,
    );
  }
}

String _renderProviderTemplate(
  String raw, {
  required String host,
  required String username,
  required String password,
  int? page,
}) {
  var template = raw;
  var hostValue = host.trim();

  // A full URL is an explicitly selected base, including scheme and prefix.
  // Bare legacy host values continue using the configured template scheme.
  if (hostValue.contains('://')) {
    final base = Uri.tryParse(hostValue);
    if (base == null ||
        !base.isAbsolute ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        !const {'http', 'https'}.contains(base.scheme.toLowerCase())) {
      throw const FormatException(
        'Provider base URL must be HTTP or HTTPS without credentials, query, or fragment.',
      );
    }

    final baseUrl = base.toString().replaceFirst(RegExp(r'/+$'), '');
    final legacyPrefix = RegExp(r'^https?://\{host\}', caseSensitive: false);

    if (template.contains('{baseUrl}')) {
      template = template.replaceAll('{baseUrl}', baseUrl);
    } else if (legacyPrefix.hasMatch(template)) {
      template = template.replaceFirst(legacyPrefix, baseUrl);
    } else if (template.contains('{host}')) {
      throw const FormatException(
        'Provider template must begin with an HTTP(S) {host} base.',
      );
    }

    hostValue = base.authority;
  } else {
    if (hostValue.isEmpty ||
        hostValue.contains('?') ||
        hostValue.contains('#') ||
        hostValue.contains('@')) {
      throw const FormatException('Provider host is invalid.');
    }

    if (template.contains('{baseUrl}')) {
      final base = Uri.tryParse('https://$hostValue');
      if (base == null || base.host.isEmpty || base.userInfo.isNotEmpty) {
        throw const FormatException('Provider host is invalid.');
      }
      template = template.replaceAll(
        '{baseUrl}',
        base.toString().replaceFirst(RegExp(r'/+$'), ''),
      );
    }
  }

  return template
      .replaceAll('{host}', hostValue)
      .replaceAll('{username}', Uri.encodeComponent(username))
      .replaceAll('{password}', Uri.encodeComponent(password))
      .replaceAll('{page}', page?.toString() ?? '');
}

LiveTvSource buildManagedProviderSource({
  required LiveTvProviderDefinition provider,
  required int providerRevision,
  required String sourceId,
  required String sourceName,
  required String host,
  required String username,
  required String password,
  int? seriesStartPage,
  int? seriesEndPage,
}) {
  final normalizedHost = host.trim();
  final user = username.trim();
  final pass = password.trim();
  if (normalizedHost.isEmpty || user.isEmpty || pass.isEmpty) {
    throw const FormatException('Enter host, username, and password.');
  }
  final epgTemplate = provider.defaults['epgTemplate']?.toString() ?? '';
  final epgUrl = epgTemplate.trim().isEmpty
      ? null
      : validateLiveTvSourceUrl(
          _renderProviderTemplate(
            epgTemplate,
            host: normalizedHost,
            username: user,
            password: pass,
          ),
        );
  if (provider.isXtream) {
    final hostTemplate =
        provider.templates['host']?.toString() ?? 'https://{host}';
    return LiveTvSource(
      id: sourceId,
      name: sourceName,
      type: 'xtream',
      serverUrl: validateLiveTvSourceUrl(
        _renderProviderTemplate(
          hostTemplate,
          host: normalizedHost,
          username: user,
          password: pass,
        ),
      ),
      username: user,
      password: pass,
      epgUrl: epgUrl,
      providerId: provider.id,
      providerRevision: providerRevision,
      providerHost: normalizedHost,
      managed: true,
      managedEpgTemplate: epgTemplate,
    );
  }
  final liveTemplate = provider.templates['live']?.toString() ?? '';
  if (liveTemplate.trim().isEmpty) {
    throw const FormatException('Provider live template is missing.');
  }
  final moviesTemplate = provider.templates['movies']?.toString() ?? '';
  final seriesTemplate = provider.templates['series']?.toString() ?? '';
  final defaultStart =
      int.tryParse('${provider.defaults['seriesStartPage'] ?? 1}') ?? 1;
  final defaultEnd =
      int.tryParse('${provider.defaults['seriesEndPage'] ?? 10}') ?? 10;
  final start = seriesStartPage ?? defaultStart;
  final end = seriesEndPage ?? defaultEnd;
  if (start < 1 || end < start || end > 100) {
    throw const FormatException('Series page range is invalid.');
  }
  return LiveTvSource(
    id: sourceId,
    name: sourceName,
    type: 'm3u',
    m3uUrl: validateLiveTvSourceUrl(
      _renderProviderTemplate(
        liveTemplate,
        host: normalizedHost,
        username: user,
        password: pass,
      ),
    ),
    m3uMoviesUrl: moviesTemplate.trim().isEmpty
        ? null
        : validateLiveTvSourceUrl(
            _renderProviderTemplate(
              moviesTemplate,
              host: normalizedHost,
              username: user,
              password: pass,
            ),
          ),
    m3uSeriesUrls: seriesTemplate.trim().isEmpty
        ? const []
        : [
            for (var page = start; page <= end; page += 1)
              validateLiveTvSourceUrl(
                _renderProviderTemplate(
                  seriesTemplate,
                  host: normalizedHost,
                  username: user,
                  password: pass,
                  page: page,
                ),
              ),
          ],
    username: user,
    password: pass,
    epgUrl: epgUrl,
    providerId: provider.id,
    providerRevision: providerRevision,
    providerHost: normalizedHost,
    managed: true,
    managedEpgTemplate: epgTemplate,
  );
}
