import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/services/dsp_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('khang_music/dsp');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return {'ok': true};
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    DspService.instance.setPlatformForTest(isAndroid: null, isIos: null);
  });

  test('DspConfig round-trips JSON and clamps band/gain bounds', () {
    final cfg = DspConfig.fromJson({
      'eqEnabled': true,
      'eqPreset': 'Pop',
      'eqBands': [20, -20, 0, 1, 2, 3, 4, 5, 6, 7],
      'reverbEnabled': true,
      'reverbMode': 'hall',
      'bassBoost': 1500,
      'audio8DEnabled': true,
      'loudnessGainMb': 999,
    });
    expect(cfg.eqEnabled, isTrue);
    expect(cfg.eqBands[0], 12.0);
    expect(cfg.eqBands[1], -12.0);
    expect(cfg.reverbMode, 'hall');
    expect(cfg.bassBoost, 1000);
    expect(cfg.loudnessGainMb, 600);
    expect(DspConfig.fromJson(cfg.toJson()), cfg);
  });

  test('DspService forwards config updates on iOS', () async {
    DspService.instance.setPlatformForTest(isAndroid: false, isIos: true);
    await DspService.instance.updateConfig(
      const DspConfig(eqEnabled: true, eqPreset: 'Bass booster', bassBoost: 450),
    );
    expect(calls, isNotEmpty);
    expect(calls.last.method, 'applyDsp');
    final args = Map<String, dynamic>.from(calls.last.arguments as Map);
    expect(args['eqEnabled'], isTrue);
    expect(args['bassBoost'], 450);

    await DspService.instance.releaseAll();
    expect(calls.last.method, 'releaseAll');
  });
}
