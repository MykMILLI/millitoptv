import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:millitop_tv/services/home_preferences.dart';
import 'package:millitop_tv/theme/millitop_visual_theme.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('visual themes persist independently per profile', () async {
    final prefs = HomePreferences();
    await prefs.setVisualTheme(
      1,
      MillitopThemeController.toStorage(MillitopThemeId.velocityRedline),
    );
    await prefs.setVisualTheme(
      2,
      MillitopThemeController.toStorage(MillitopThemeId.emberCanvas),
    );
    final one = MillitopThemeController.fromStorage(await prefs.visualTheme(1));
    final two = MillitopThemeController.fromStorage(await prefs.visualTheme(2));
    expect(one, MillitopThemeId.velocityRedline);
    expect(two, MillitopThemeId.emberCanvas);
  });
}

