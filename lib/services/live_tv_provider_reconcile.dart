import 'live_tv_source.dart';

String resolveManagedProviderHost(
  LiveTvSource source,
  LiveTvProviderDefinition provider,
) {
  final original =
      source.providerHost?.trim() ?? source.serverUrl?.trim() ?? '';
  if (original.isEmpty) return original;

  final rawMigrations = provider.defaults['hostMigrations'];
  if (rawMigrations == null) return original;
  if (rawMigrations is! Map || rawMigrations.length > 50) {
    throw const FormatException('Invalid managed host migrations.');
  }

  String canonical(String value, {bool requireScheme = true}) {
    final text = value.trim();
    if (requireScheme && !text.contains('://')) {
      throw const FormatException('Host migrations require full base URLs.');
    }
    final normalized = validateLiveTvSourceUrl(text);
    final uri = Uri.parse(normalized);
    if (uri.hasQuery || uri.hasFragment) {
      throw const FormatException(
        'Host migration base URLs cannot contain a query or fragment.',
      );
    }
    return uri
        .replace(host: uri.host.toLowerCase())
        .toString()
        .replaceFirst(RegExp(r'/+$'), '');
  }

  final migrations = <String, String>{};
  for (final entry in rawMigrations.entries) {
    if (entry.key is! String || entry.value is! String) {
      throw const FormatException('Invalid managed host migration entry.');
    }
    final before = canonical(entry.key as String);
    final after = canonical(entry.value as String);
    if (migrations.containsKey(before)) {
      throw const FormatException('Duplicate managed migration origin.');
    }
    migrations[before] = after;
  }

  // Validate every chain before accepting the configuration.
  for (final origin in migrations.keys) {
    final visited = <String>{};
    var current = origin;
    while (migrations.containsKey(current)) {
      if (!visited.add(current)) {
        throw const FormatException('Managed host migration cycle.');
      }
      current = migrations[current]!;
    }
  }

  var selected = original;
  if (!selected.contains('://')) {
    final sourceUri = Uri.tryParse(source.serverUrl ?? source.m3uUrl ?? '');
    final scheme = sourceUri?.scheme == 'http' ? 'http' : 'https';
    selected = '$scheme://$selected';
  }

  var current = canonical(selected);
  var changed = false;
  while (migrations.containsKey(current)) {
    current = migrations[current]!;
    changed = true;
  }
  return changed ? current : original;
}

LiveTvSource reconcileManagedProviderSource({
  required LiveTvSource source,
  required LiveTvProviderDefinition provider,
  required int providerRevision,
  LiveTvProviderDefinition? previousProvider,
}) {
  if (!source.managed) return source;

  final host = source.providerHost?.trim() ?? source.serverUrl?.trim() ?? '';
  final username = source.username?.trim() ?? '';
  final password = source.password?.trim() ?? '';
  if (host.isEmpty || username.isEmpty || password.isEmpty) return source;

  LiveTvSource build(
    LiveTvProviderDefinition definition, {
    String? selectedHost,
    int? start,
    int? end,
  }) => buildManagedProviderSource(
    provider: definition,
    providerRevision: providerRevision,
    sourceId: source.id,
    sourceName: source.name,
    host: selectedHost ?? host,
    username: username,
    password: password,
    seriesStartPage: start,
    seriesEndPage: end,
  );

  LiveTvSource? previous;
  if (previousProvider != null) {
    previous = build(previousProvider);
  }

  String? previousManagedEpg;
  var epgOriginKnown = false;
  if (source.managedEpgTemplate != null) {
    final baselineProvider = LiveTvProviderDefinition(
      id: provider.id,
      name: provider.name,
      type: provider.type,
      enabled: provider.enabled,
      order: provider.order,
      hosts: provider.hosts,
      templates: provider.templates,
      defaults: {
        ...provider.defaults,
        'epgTemplate': source.managedEpgTemplate,
      },
    );
    previousManagedEpg = build(baselineProvider).epgUrl;
    epgOriginKnown = true;
  } else if (previous != null) {
    previousManagedEpg = previous.epgUrl;
    epgOriginKnown = true;
  }

  final nextHost = resolveManagedProviderHost(source, provider);
  final rebuilt = build(provider, selectedHost: nextHost);
  final data = rebuilt.toJson();

  if (!epgOriginKnown || source.epgUrl != previousManagedEpg) {
    data['epgUrl'] = source.epgUrl;
  }

  bool sameUrls(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  var previousSeries = previous;
  if (previousSeries == null &&
      source.isM3u &&
      source.m3uSeriesUrls.isNotEmpty) {
    // Exact reconstruction can identify a generated list even if an older
    // catalog is unavailable. Nonmatching/custom URLs remain untouched.
    previousSeries = build(
      provider,
      start: 1,
      end: source.m3uSeriesUrls.length,
    );
  }

  if (source.isM3u &&
      (previousSeries == null ||
          !sameUrls(source.m3uSeriesUrls, previousSeries.m3uSeriesUrls))) {
    data['m3uSeriesUrls'] = source.m3uSeriesUrls;
  }

  return LiveTvSource.fromJson(data);
}
