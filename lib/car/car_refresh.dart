import 'package:flutter/foundation.dart';

/// Bumped when something the Android Auto lists depend on changes (profile,
/// Music sign-in), so the car reloads them instead of showing stale notices.
final ValueNotifier<int> carBrowseVersion = ValueNotifier<int>(0);

/// Tells Android Auto to reload its lists.
void notifyCarBrowseChanged() => carBrowseVersion.value++;
