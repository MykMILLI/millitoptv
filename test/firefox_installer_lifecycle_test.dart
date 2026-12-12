import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('installer provisions under original user before app launch', () async {
    final build = await File('tools/release-helpers/build.ps1').readAsString();
    final match = RegExp("FromBase64String\\('([^']+)'\\)").firstMatch(build)!;
    final template = utf8.decode(base64Decode(match.group(1)!));
    expect(template, contains('ExecAsOriginalUser'));
    expect(template, contains('ssPostInstall'));
    // Firefox preparation is optional: it runs once and never blocks the
    // update (no Retry/Cancel loop, no abort, no launch gate).
    expect(template, isNot(contains('until BrowserPreparationPassed')));
    expect(template, isNot(contains('Check: BrowserPrepared')));
    expect(template, isNot(contains('RaiseException')));
    expect(template, contains('Optional Firefox preparation'));
    expect(template, contains('InfoBeforeFile={#BrowserNotice}'));
    expect(build, contains('firefox_install_prepare.ps1'));
  });
  test('runtime cannot request first-click browser installation', () async {
    final dart = await File(
      'lib/services/managed_firefox_setup.dart',
    ).readAsString();
    expect(dart, contains("'consent': false"));
    expect(dart, contains("'activate-profile'"));
    expect(dart, isNot(contains('Install and open')));
    expect(dart, isNot(contains('showDialog')));
    final native = await File(
      'assets/native/firefox_provision.ps1',
    ).readAsString();
    expect(native, contains(r'$r.installApproved -ne $true'));
    expect(native, contains("'activate-profile'"));
    expect(native, contains('Get-FileHash'));
    expect(native, contains('existing browsing data will not be overwritten'));
  });
  test(
    'installer templates copy only addon metadata and extension binaries',
    () async {
      final bootstrap = await File(
        'assets/native/firefox_install_prepare.ps1',
      ).readAsString();
      expect(bootstrap, contains(r"$names=@('extensions.json')"));
      expect(bootstrap, contains("'.xpi'"));
      expect(bootstrap, contains(r'userSid=$identity.User.Value'));
      expect(bootstrap, contains('IsInRole'));
      expect(bootstrap, contains('BROWSER_INSTALL_PREPARATION_PASSED'));
      expect(bootstrap, isNot(contains('Copy-Item -Path')));
    },
  );
}
