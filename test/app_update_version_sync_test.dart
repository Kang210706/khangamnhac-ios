import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/services/app_update_service.dart';

void main() {
  test('AppUpdateService version/build matches pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(
      r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)',
      multiLine: true,
    ).firstMatch(pubspec);
    expect(match, isNotNull, reason: 'pubspec.yaml must declare version: x.y.z+build');
    expect(AppUpdateService.currentVersion, match!.group(1));
    expect(AppUpdateService.currentBuildNumber, int.parse(match.group(2)!));
    expect(
      AppUpdateService.isNewerVersion(
        AppUpdateService.currentVersion,
        AppUpdateService.currentBuildNumber,
      ),
      isFalse,
    );
  });
}
