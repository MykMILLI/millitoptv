import 'dart:convert';
import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../services/device_connection.dart';
import '../services/startup_guards.dart';
import '../services/home_preferences.dart';
import '../services/live_tv_control.dart';
import '../services/live_tv_source.dart';
import '../theme/millitop_visual_theme.dart';
import 'avatar_image.dart';
import 'household_store.dart';
import '../kids/kids_logic.dart';
import '../kids/kids_screens.dart';
import '../kids/kids_store.dart';
import 'sign_in_view.dart';

class ProfileGate extends StatefulWidget {
  final Widget Function(HouseholdProfile profile) builder;

  /// Screens a parent can switch on inside the Kids profile.
  final Map<String, KidsExtraBuilder> kidsExtras;

  const ProfileGate({
    super.key,
    required this.builder,
    this.kidsExtras = const {},
  });

  @override
  State<ProfileGate> createState() => _ProfileGateState();
}

class _ProfileGateState extends State<ProfileGate> with WidgetsBindingObserver {
  static const int _maxPulledAvatarBytes = 32 * 1024 * 1024;
  static const Duration _householdRefreshInterval = Duration(seconds: 20);
  final liveTvControl = LiveTvControlService();
  final address = TextEditingController(text: 'https://tvadmin.millitop.net');

  late Future<void> initialization;
  Timer? _householdSyncTimer;
  bool _householdSyncRunning = false;
  HouseholdProfile? selected;
  List<HouseholdProfile> profiles = [];
  String? error;
  String? syncError;
  int _themeSelectionGeneration = 0;
  final KidsStore _kidsStore = KidsStore();
  int? _kidsId;
  KidsConfig _kidsConfig = const KidsConfig();

  DeviceConnection get connection => DeviceConnection.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    initialization = load();
  }

  @override
  void dispose() {
    _householdSyncTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    address.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshHouseholdProfiles());
    }
  }

  Future<void> load() async {
    try {
      await HouseholdStore.instance.initialize();
      // Enrollment state is read from local storage; never let a slow server
      // keep the profile picker off the screen.
      await waitAtMost(() async {
        await connection.start();
      }(), const Duration(seconds: 4));
      final prefs = HomePreferences();
      final lastProfileId = await prefs.lastActiveProfileId();
      if (lastProfileId != null) {
        final themeId = MillitopThemeController.fromStorage(
          await prefs.visualTheme(lastProfileId),
        );
        MillitopThemeController.instance.setTheme(themeId);
      }
      final values = await HouseholdStore.instance.profiles();
      var kidsId = await _kidsStore.kidsProfileId();
      if (kidsId != null && !values.any((p) => p.id == kidsId)) {
        // Not in this device's list (yet): hide it here, but never write that
        // back, or a device that has not synced would erase the household's
        // Kids profile. Removing it is done by the Remove button.
        kidsId = null;
      }
      final kidsConfig = await _kidsStore.config();
      if (mounted) {
        setState(() {
          profiles = values;
          _kidsId = kidsId;
          _kidsConfig = kidsConfig;
          error = null;
        });
      }
      _restartHouseholdSyncLoop();
      unawaited(_syncHouseholdInBackground(lastProfileId));
    } catch (exception) {
      if (mounted) setState(() => error = exception.toString());
    }
  }

  /// Dashboard work that used to block the profile picker. Failures here are
  /// reported through [syncError]; local profiles stay usable.
  Future<void> _syncHouseholdInBackground(int? lastProfileId) async {
    if (_householdSyncRunning) {
      return;
    }
    _householdSyncRunning = true;
    try {
      await connection.start();
      if (connection.isEnrolled && !connection.isSuspended) {
        await waitAtMost(connection.checkNow(), const Duration(seconds: 15));
      }
      if (!mounted) {
        return;
      }
      final remoteAvatarState = await _pullHouseholdProfiles();
      final values = await HouseholdStore.instance.profiles();
      if (mounted) {
        setState(() => profiles = values);
      }
      if (connection.isConnected) {
        // A failed pull reports no avatar state; do not push every profile
        // back to a server that just failed to answer.
        if (syncError == null) {
          await _backfillMissingRemoteAvatars(values, remoteAvatarState);
        }
        await _pullProfileConfig(values);
        if (lastProfileId != null) {
          final prefs = HomePreferences();
          final themeId = MillitopThemeController.fromStorage(
            await prefs.visualTheme(lastProfileId),
          );
          MillitopThemeController.instance.setTheme(themeId);
        }
        final refreshed = await HouseholdStore.instance.profiles();
        if (mounted) {
          setState(() => profiles = refreshed);
        }
      }
    } catch (exception) {
      if (mounted) {
        setState(() => syncError = 'Household sync is unavailable: $exception');
      }
    } finally {
      _householdSyncRunning = false;
    }
  }

  void _restartHouseholdSyncLoop() {
    _householdSyncTimer?.cancel();
    _householdSyncTimer = Timer.periodic(_householdRefreshInterval, (_) {
      unawaited(_refreshHouseholdProfiles());
    });
  }

  Future<void> _refreshHouseholdProfiles() async {
    if (_householdSyncRunning || !connection.isConnected || !mounted) {
      return;
    }
    _householdSyncRunning = true;
    try {
      final remoteAvatarState = await _pullHouseholdProfiles();
      final refreshed = await HouseholdStore.instance.profiles();
      if (syncError == null) {
        await _backfillMissingRemoteAvatars(refreshed, remoteAvatarState);
      }
      if (mounted) {
        setState(() => profiles = refreshed);
      }
    } finally {
      _householdSyncRunning = false;
    }
  }

  Future<Map<int, bool>> _pullHouseholdProfiles() async {
    final remoteAvatarState = <int, bool>{};
    if (!connection.isConnected || connection.connectionKey.isEmpty) {
      return remoteAvatarState;
    }
    try {
      final payload = await liveTvControl.pullHouseholdProfiles(
        expectedConnection: connection.connectionKey,
      );
      final rawProfiles = payload['profiles'];
      if (rawProfiles is! List) {
        return remoteAvatarState;
      }

      for (final entry in rawProfiles) {
        if (entry is! Map) {
          continue;
        }
        final value = Map<String, dynamic>.from(entry);
        final idRaw = value['id'];
        final profileId = idRaw is int ? idRaw : int.tryParse('$idRaw');
        if (profileId == null || profileId < 1) {
          continue;
        }
        final deleted = value['deleted'] == true;
        remoteAvatarState[profileId] = false;
        if (deleted) {
          final existing = await HouseholdStore.instance.profileById(profileId);
          if (existing != null) {
            await HouseholdStore.instance.deleteProfile(profileId);
            await HomePreferences().clearProfileData(profileId);
          }
          continue;
        }
        final name = value['name']?.toString().trim() ?? '';
        if (name.isEmpty) {
          continue;
        }
        await HouseholdStore.instance.upsertProfile(profileId, name);
        final avatarBase64 = value['avatarBase64']?.toString().trim() ?? '';
        if (avatarBase64.isNotEmpty) {
          final bytes = base64Decode(avatarBase64);
          if (bytes.length <= _maxPulledAvatarBytes) {
            remoteAvatarState[profileId] = true;
            final avatarExtension =
                value['avatarExtension']?.toString().trim() ?? '.png';
            await HouseholdStore.instance.setAvatarBytes(
              profileId,
              bytes,
              extension: avatarExtension,
            );
          }
        }
      }
      // The Kids profile is the household's, not this device's.
      if (await KidsSync.apply(_kidsStore, payload['kids']) && mounted) {
        final kidsId = await _kidsStore.kidsProfileId();
        final kidsConfig = await _kidsStore.config();
        setState(() {
          _kidsId = kidsId;
          _kidsConfig = kidsConfig;
        });
      }
      if (mounted) {
        setState(() => syncError = null);
      }
      return remoteAvatarState;
    } catch (exception) {
      if (mounted) {
        setState(() => syncError = 'Household sync failed: $exception');
      }
      return remoteAvatarState;
    }
  }

  Future<void> _backfillMissingRemoteAvatars(
    List<HouseholdProfile> localProfiles,
    Map<int, bool> remoteAvatarState,
  ) async {
    if (!connection.isConnected || connection.connectionKey.isEmpty) {
      return;
    }
    for (final profile in localProfiles) {
      final avatarPath = profile.avatarPath?.trim() ?? '';
      if (avatarPath.isEmpty || remoteAvatarState[profile.id] == true) {
        continue;
      }
      try {
        await _syncRemoteProfile(profile.id);
      } catch (exception) {
        if (mounted) {
          setState(
            () => syncError =
                'Household sync failed while backfilling avatar: $exception',
          );
        }
      }
    }
  }

  Future<void> _pullProfileConfig(List<HouseholdProfile> values) async {
    final connectionKey = connection.connectionKey;
    if (connectionKey.isEmpty || !connection.isConnected) {
      return;
    }
    for (final profile in values) {
      final remote = await liveTvControl.pullConfig(
        expectedConnection: connectionKey,
        profileId: profile.id,
      );
      final sourcesRaw = remote['sources'];
      if (sourcesRaw is List) {
        final parsed = <Map<String, dynamic>>[];
        for (final entry in sourcesRaw) {
          if (entry is Map) {
            parsed.add(Map<String, dynamic>.from(entry));
          }
        }
        if (parsed.isNotEmpty) {
          await HomePreferences().saveLiveTvSources(
            profile.id,
            parsed.map((entry) => LiveTvSource.fromJson(entry)).toList(),
          );
        }
      }
      final tmdbApiKey = remote['tmdbApiKey']?.toString().trim() ?? '';
      if (tmdbApiKey.isNotEmpty) {
        await HomePreferences().setTmdbApiKey(profile.id, tmdbApiKey);
      }
      final profileState = remote['profileState'];
      if (profileState is Map) {
        await HomePreferences().applyLiveTvProfileSyncState(
          profile.id,
          Map<String, dynamic>.from(profileState),
        );
      }
    }
  }

  /// A new profile's number. On a device that belongs to a household the
  /// server assigns it, so the person is the same profile on every device and
  /// login of the household. Only a device with no household numbers locally.
  Future<int> _createProfileId(String name) async {
    final key = connection.connectionKey;
    if (key.isNotEmpty && connection.isConnected) {
      final id = await liveTvControl.createHouseholdProfile(
        expectedConnection: key,
        name: name,
      );
      await HouseholdStore.instance.upsertProfile(id, name);
      return id;
    }
    if (connection.isEnrolled) {
      throw StateError(
        'Connect to your household first: profile numbers are assigned by '
        'the household server so they match on every device.',
      );
    }
    return HouseholdStore.instance.createProfile(name);
  }

  Future<void> _syncRemoteProfile(int profileId) async {
    final connectionKey = connection.connectionKey;
    if (connectionKey.isEmpty || !connection.isConnected) {
      return;
    }
    final profileState = await HomePreferences().liveTvProfileSyncState(
      profileId,
    );
    await liveTvControl.pushConfig(
      expectedConnection: connectionKey,
      profileId: profileId,
      sources: await HomePreferences().liveTvSources(profileId),
      tmdbApiKey: await HomePreferences().tmdbApiKey(profileId),
      profileState: profileState,
    );
    final identityRaw = profileState['profileIdentity'];
    if (identityRaw is Map) {
      final identity = Map<String, dynamic>.from(identityRaw);
      await liveTvControl.upsertHouseholdProfile(
        expectedConnection: connectionKey,
        profileId: profileId,
        name: identity['name']?.toString().trim() ?? '',
        avatarBase64: identity['avatarBase64']?.toString(),
        avatarExtension: identity['avatarExtension']?.toString(),
      );
    }
  }

  Future<void> editName([HouseholdProfile? profile]) async {
    final controller = TextEditingController(text: profile?.name ?? '');

    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(profile == null ? 'Add a profile' : 'Rename profile'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 40,
          decoration: const InputDecoration(labelText: 'Name'),
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) {
              Navigator.pop(dialogContext, value.trim());
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final value = controller.text.trim();
              if (value.isNotEmpty) {
                Navigator.pop(dialogContext, value);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    await Future<void>.delayed(const Duration(milliseconds: 300));
    controller.dispose();

    if (name == null || !mounted) return;

    try {
      if (profile == null) {
        final id = await _createProfileId(name);
        await _syncRemoteProfile(id);
      } else {
        await HouseholdStore.instance.rename(profile.id, name);
        await _syncRemoteProfile(profile.id);
      }
      await load();
    } catch (exception) {
      showError(exception);
    }
  }

  Future<void> chooseAvatar(HouseholdProfile profile) async {
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(
            label: 'Profile picture',
            extensions: ['jpg', 'jpeg', 'png', 'webp'],
          ),
        ],
      );

      if (file == null) return;

      // Read the bytes so this works in the browser too (no file paths there).
      final bytes = await file.readAsBytes();
      final dot = file.name.lastIndexOf('.');
      await HouseholdStore.instance.setAvatarBytes(
        profile.id,
        bytes,
        extension: dot >= 0 ? file.name.substring(dot) : '.png',
      );
      await _syncRemoteProfile(profile.id);
      await load();
    } catch (exception) {
      showError(exception);
    }
  }

  Future<void> removeProfile(HouseholdProfile profile) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Remove ${profile.name}?'),
        content: const Text(
          'This removes the profile, picture, and its local settings/history on this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted) {
      return;
    }
    try {
      if (connection.isConnected && connection.connectionKey.isNotEmpty) {
        await liveTvControl.removeHouseholdProfile(
          expectedConnection: connection.connectionKey,
          profileId: profile.id,
        );
      }
      await HouseholdStore.instance.deleteProfile(profile.id);
      await HomePreferences().clearProfileData(profile.id);
      if (profile.id == _kidsId) await _kidsStore.clear();
      await load();
    } catch (exception) {
      showError(exception);
    }
  }

  Future<void> _selectProfile(HouseholdProfile profile) async {
    final generation = ++_themeSelectionGeneration;
    final prefs = HomePreferences();
    final themeId = MillitopThemeController.fromStorage(
      await prefs.visualTheme(profile.id),
    );
    if (!mounted || generation != _themeSelectionGeneration) {
      return;
    }
    MillitopThemeController.instance.setTheme(themeId);
    if (mounted) {
      setState(() => selected = profile);
    }
    unawaited(prefs.setLastActiveProfileId(profile.id));
  }

  Future<void> addKidsProfile() async {
    try {
      final config = await _kidsStore.config();
      final id = await _createProfileId(config.title);
      await _kidsStore.setKidsProfileId(id);
      await _syncRemoteProfile(id);
      await load();
    } catch (exception) {
      showError(exception);
    }
  }

  /// Profiles shown in "Who is watching?": the Kids profile steps aside after
  /// bedtime when a parent asked for that.
  List<HouseholdProfile> get _pickerProfiles {
    final hideKids =
        _kidsConfig.hideAfterBedtime && KidsConfig.isBedtime(DateTime.now());
    return [
      for (final p in profiles)
        if (!(hideKids && p.id == _kidsId)) p,
    ];
  }

  Widget _kidsHome(HouseholdProfile kids) {
    final grownUps = [
      for (final p in profiles)
        if (p.id != kids.id) p,
    ];
    return KidsHome(
      key: ValueKey('kids-${kids.id}'),
      profileId: kids.id,
      sourceProfileId: grownUps.isEmpty ? kids.id : grownUps.first.id,
      donorProfileIds: [for (final p in grownUps) p.id],
      extras: widget.kidsExtras,
      onLeave: () => setState(() => selected = null),
    );
  }

  void showError(Object exception) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(exception.toString())));
  }

  Widget avatar(HouseholdProfile profile) {
    final image = householdAvatarImage(profile.avatarPath);
    final tokens = context.millitopTheme;

    return ClipOval(
      child: SizedBox(
        width: 110,
        height: 110,
        child: image == null
            ? ColoredBox(
                color: tokens.panelColor,
                child: Icon(Icons.person, size: 70),
              )
            : Image(
                image: image,
                fit: BoxFit.cover,
                errorBuilder: (_, error, stack) => ColoredBox(
                  color: tokens.panelColor,
                  child: Icon(Icons.person, size: 70),
                ),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 900;
    final tileWidth = compact ? ((width - 44) / 2).clamp(120.0, 210.0) : 210.0;
    final tokens = context.millitopTheme;
    final current = selected;

    if (current != null) {
      return SelectedProfileScope(
        profile: current,
        switchProfile: () => setState(() => selected = null),
        child: current.id == _kidsId
            ? _kidsHome(current)
            : widget.builder(current),
      );
    }

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: FutureBuilder<void>(
        future: initialization,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }

          if (error != null) {
            return Center(
              child: Padding(
                padding: EdgeInsets.all(compact ? 16 : 36),
                child: SelectableText(
                  'Could not load household profiles.\n\n$error',
                ),
              ),
            );
          }

          if (!connection.isEnrolled || connection.isSuspended) {
            return SignInView(
              address: address,
              onSignedIn: () async {
                if (connection.isSuspended) return;
                initialization = load();
                await initialization;
                if (mounted) setState(() {});
              },
            );
          }

          return Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(compact ? 16 : 40),
              child: Column(
                children: [
                  Text(
                    'MILLITOP TV',
                    style: TextStyle(
                      fontSize: 20,
                      letterSpacing: 3,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  ValueListenableBuilder<String>(
                    valueListenable: connection.status,
                    builder: (context, status, _) => Text(
                      status,
                      style: TextStyle(color: tokens.mutedColor),
                    ),
                  ),
                  if (syncError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      syncError!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.secondary,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: 28),
                  Text(
                    "Who's watching?",
                    style: TextStyle(
                      fontSize: compact ? 34 : 46,
                      fontWeight: FontWeight.w300,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Choose your space',
                    style: TextStyle(
                      fontSize: compact ? 18 : 22,
                      color: tokens.mutedColor,
                    ),
                  ),
                  SizedBox(height: compact ? 24 : 42),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: compact ? 12 : 28,
                    runSpacing: compact ? 12 : 28,
                    children: [
                      for (final profile in _pickerProfiles)
                        SizedBox(
                          width: tileWidth,
                          child: Column(
                            children: [
                              OutlinedButton(
                                autofocus: profile == profiles.first,
                                style: OutlinedButton.styleFrom(
                                  padding: EdgeInsets.all(compact ? 14 : 22),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(22),
                                  ),
                                  backgroundColor: profile.id == _kidsId
                                      ? const Color(0xFFFFF4E3)
                                      : null,
                                  foregroundColor: profile.id == _kidsId
                                      ? const Color(0xFF1B2A49)
                                      : null,
                                  side: profile.id == _kidsId
                                      ? const BorderSide(
                                          color: Color(0xFFFFC83D),
                                          width: 4,
                                        )
                                      : null,
                                ),
                                onPressed: () {
                                  unawaited(_selectProfile(profile));
                                },
                                child: Column(
                                  children: [
                                    if (profile.id == _kidsId)
                                      SizedBox(
                                        height: 110,
                                        child: Center(
                                          child: KidsAvatars(
                                            names: _kidsConfig.names,
                                            size: 72,
                                          ),
                                        ),
                                      )
                                    else
                                      avatar(profile),
                                    const SizedBox(height: 18),
                                    Text(
                                      profile.name,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: compact ? 18 : 24,
                                      ),
                                    ),
                                    if (profile.id == _kidsId) ...[
                                      const SizedBox(height: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 4,
                                        ),
                                        decoration: const BoxDecoration(
                                          color: Color(0xFFFFC83D),
                                          borderRadius: BorderRadius.all(
                                            Radius.circular(20),
                                          ),
                                        ),
                                        child: const Text(
                                          'Kids',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 15,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextButton.icon(
                                onPressed: () => chooseAvatar(profile),
                                icon: const Icon(Icons.add_a_photo_outlined),
                                label: const Text('Change picture'),
                              ),
                              TextButton(
                                onPressed: () => editName(profile),
                                child: const Text('Rename'),
                              ),
                              TextButton(
                                onPressed: () => removeProfile(profile),
                                child: const Text('Remove'),
                              ),
                            ],
                          ),
                        ),
                      SizedBox(
                        width: tileWidth,
                        height: compact ? 170 : 220,
                        child: OutlinedButton(
                          autofocus: profiles.isEmpty,
                          onPressed: () => editName(),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.add_circle_outline,
                                size: compact ? 46 : 65,
                              ),
                              SizedBox(height: compact ? 12 : 20),
                              Text(
                                'Add profile',
                                style: TextStyle(fontSize: compact ? 18 : 23),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_kidsId == null)
                        SizedBox(
                          width: tileWidth,
                          height: compact ? 170 : 220,
                          child: OutlinedButton(
                            onPressed: addKidsProfile,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.child_care_outlined,
                                  size: compact ? 46 : 65,
                                ),
                                SizedBox(height: compact ? 12 : 20),
                                Text(
                                  'Add Kids profile',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: compact ? 18 : 23),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class SelectedProfileScope extends InheritedWidget {
  final HouseholdProfile profile;
  final VoidCallback switchProfile;
  const SelectedProfileScope({
    super.key,
    required this.profile,
    required this.switchProfile,
    required super.child,
  });
  static SelectedProfileScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SelectedProfileScope>();
  @override
  bool updateShouldNotify(SelectedProfileScope oldWidget) =>
      oldWidget.profile.id != profile.id ||
      oldWidget.profile.name != profile.name ||
      oldWidget.profile.avatarPath != profile.avatarPath ||
      oldWidget.switchProfile != switchProfile;
}
