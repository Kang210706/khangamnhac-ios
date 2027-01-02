import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/providers/app_state.dart';
import 'package:khangamnhac_mobile/screens/settings_screen.dart';
import 'package:khangamnhac_mobile/services/audio_handler.dart';
import 'package:khangamnhac_mobile/services/supabase_sync_service.dart';
import 'package:khangamnhac_mobile/theme/app_theme.dart';
import 'package:khangamnhac_mobile/utils/app_strings.dart';
import 'package:khangamnhac_mobile/utils/privacy_legal_texts.dart';
import 'package:khangamnhac_mobile/widgets/privacy_policy_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAudioHandler implements KhangAudioHandler {
  @override
  Stream<bool> get playingStream => const Stream<bool>.empty();

  @override
  Stream<bool> get bufferingStream => const Stream<bool>.empty();

  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();

  @override
  Stream<Duration> get durationStream => const Stream<Duration>.empty();

  @override
  bool get isPlaying => false;

  @override
  Duration get currentDuration => Duration.zero;

  @override
  Future<void> setNormalizedVolume(bool enabled) async {}

  @override
  Future<void> setNativeLoopMode(RepeatMode mode) async {}

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _TestableAppState extends AppState {
  int signInCalls = 0;
  int signUpCalls = 0;
  String? nextSignInError;
  ({String? error, String? info}) nextSignUpResult = (error: null, info: null);

  _TestableAppState() : super(audioHandler: _FakeAudioHandler());

  @override
  Future<String?> signIn(String email, String password) async {
    signInCalls++;
    return nextSignInError;
  }

  @override
  Future<({String? error, String? info})> signUp(
    String email,
    String password,
    String displayName,
  ) async {
    signUpCalls++;
    return nextSignUpResult;
  }
}

Widget _wrapWithApp(AppState state, Widget child) {
  return ProviderScope(
    overrides: [
      appStateProvider.overrideWith((ref) => state),
    ],
    child: MaterialApp(
      theme: AppTheme.buildTheme(false),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppStrings.lang = 'vi';
    SharedPreferences.setMockInitialValues({});
  });

  test('Vietnam PDPL legal texts cite Law 91/2025/QH15, Decree 356/2025/ND-CP, and timelines', () {
    final fullPrivacyText =
        privacyPolicySections().map((s) => '${s.title}\n${s.body}').join('\n');
    final fullTermsText =
        termsOfUseSections().map((s) => '${s.title}\n${s.body}').join('\n');

    expect(fullPrivacyText, contains('91/2025/QH15'));
    expect(fullPrivacyText, contains('356/2025/NĐ-CP'));
    expect(fullPrivacyText, contains('01/01/2026'));
    expect(fullPrivacyText, contains('Nguyễn Trọng Khang (Khang Music)'));
    expect(fullPrivacyText, contains('khang.nguyen.eng@gmail.com'));

    // Both Supabase tables disclosed
    expect(fullPrivacyText, contains('user_library'));
    expect(fullPrivacyText, contains('liked_songs'));
    expect(fullPrivacyText, contains('play_history'));
    expect(fullPrivacyText, contains('video_id'));
    expect(fullPrivacyText, contains('played_at'));

    // Exact Art. 5 Decree 356/2025/ND-CP timelines & non-retroactivity
    expect(fullPrivacyText, contains('02 ngày làm việc'));
    expect(fullPrivacyText, contains('10 ngày'));
    expect(fullPrivacyText, contains('15 ngày'));
    expect(fullPrivacyText, contains('20 ngày'));
    expect(fullPrivacyText, contains('30 ngày'));
    expect(fullPrivacyText, contains('không có hiệu lực hồi tố'));

    expect(fullTermsText, contains('91/2025/QH15'));
    expect(fullTermsText, contains('356/2025/NĐ-CP'));
    expect(fullTermsText, contains('khang.nguyen.eng@gmail.com'));
  });

  testWidgets('PrivacyPolicySheet displays citations and switches between Privacy and Terms', (tester) async {
    final state = _TestableAppState();
    addTearDown(state.dispose);
    await tester.pumpWidget(_wrapWithApp(state, const PrivacyPolicySheet()));
    await tester.pumpAndSettle();

    expect(find.textContaining('91/2025/QH15'), findsWidgets);
    expect(find.textContaining('356/2025/NĐ-CP'), findsWidgets);
    expect(find.text('khang.nguyen.eng@gmail.com'), findsOneWidget);

    await tester.tap(find.text('Điều khoản sử dụng').first);
    await tester.pumpAndSettle();

    expect(find.textContaining('Phạm vi dịch vụ Khang Music'), findsOneWidget);
  });

  testWidgets('AuthModalSheet enforces unchecked-by-default consent for Sign-In and Sign-Up and persists acceptance', (tester) async {
    final state = _TestableAppState();
    await state.loadLegalConsentState();

    await tester.pumpWidget(_wrapWithApp(state, const AuthModalSheet()));
    await tester.pumpAndSettle();

    // Checkbox must exist and start unchecked on first-time Sign-In
    final checkboxFinder = find.byKey(const Key('legal_consent_checkbox'));
    final submitFinder = find.byKey(const Key('auth_submit_button'));
    expect(checkboxFinder, findsOneWidget);
    expect(tester.widget<Checkbox>(checkboxFinder).value, isFalse);
    // Minimal login consent UI must NOT render verbose authPurposeSummary()
    expect(find.textContaining('Khi đăng nhập hoặc tạo tài khoản Khang Cloud'), findsNothing);

    // Tapping Sign-In without ticking consent blocks submission
    await tester.ensureVisible(submitFinder);
    await tester.pumpAndSettle();
    await tester.tap(submitFinder);
    await tester.pumpAndSettle();
    expect(state.signInCalls, 0);
    expect(find.byKey(const Key('auth_error_text')), findsOneWidget);

    // Switching to Sign-Up also requires unchecked consent
    final signUpTabFinder = find.text('Tạo tài khoản');
    await tester.ensureVisible(signUpTabFinder);
    await tester.pumpAndSettle();
    await tester.tap(signUpTabFinder);
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(checkboxFinder).value, isFalse);

    await tester.ensureVisible(submitFinder);
    await tester.pumpAndSettle();
    await tester.tap(submitFinder);
    await tester.pumpAndSettle();
    expect(state.signUpCalls, 0);

    // Clicking Privacy Policy link opens PrivacyPolicySheet
    final privacyLinkFinder = find.byKey(const Key('auth_privacy_link'));
    await tester.ensureVisible(privacyLinkFinder);
    await tester.pumpAndSettle();
    await tester.tap(privacyLinkFinder);
    await tester.pumpAndSettle();
    expect(find.byType(PrivacyPolicySheet), findsOneWidget);
    Navigator.of(tester.element(find.byType(PrivacyPolicySheet))).pop();
    await tester.pumpAndSettle();

    // Clicking Terms of Use link opens PrivacyPolicySheet on Terms tab
    final termsLinkFinder = find.byKey(const Key('auth_terms_link'));
    await tester.ensureVisible(termsLinkFinder);
    await tester.pumpAndSettle();
    await tester.tap(termsLinkFinder);
    await tester.pumpAndSettle();
    expect(find.byType(PrivacyPolicySheet), findsOneWidget);
    expect(find.textContaining('Phạm vi dịch vụ Khang Music'), findsOneWidget);
    Navigator.of(tester.element(find.byType(PrivacyPolicySheet))).pop();
    await tester.pumpAndSettle();

    // Tick consent and submit Sign-Up -> succeeds and persists consent version & timestamp
    await tester.ensureVisible(checkboxFinder);
    await tester.pumpAndSettle();
    await tester.tap(checkboxFinder);
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(checkboxFinder).value, isTrue);

    await tester.ensureVisible(submitFinder);
    await tester.pumpAndSettle();
    await tester.tap(submitFinder);
    await tester.pumpAndSettle();

    expect(state.signUpCalls, 1);
    expect(state.hasAcceptedLegalConsent, isTrue);
    expect(state.legalConsentVersion, kLegalConsentVersion);
    expect(state.legalConsentTimestampMs, isNotNull);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('khang_legal_consent_accepted'), isTrue);
    expect(prefs.getString('khang_legal_consent_version'), kLegalConsentVersion);
    expect(prefs.getInt('khang_legal_consent_timestamp'), isNotNull);
  });

  test('SupabaseSyncService.deleteUserCloudData and AppState withdrawal delete both user_library and play_history and clear consent', () async {
    final deletedTables = <String>[];

    final res = await SupabaseSyncService.deleteUserCloudData(
      'user-123',
      deleteTableOverride: (table, userId) async {
        expect(userId, 'user-123');
        deletedTables.add(table);
      },
    );
    expect(res.ok, isTrue);
    expect(deletedTables, containsAll(['user_library', 'play_history']));

    // Partial error resilience: if user_library throws, play_history is still attempted
    final partialTables = <String>[];
    final partialRes = await SupabaseSyncService.deleteUserCloudData(
      'user-123',
      deleteTableOverride: (table, userId) async {
        partialTables.add(table);
        if (table == 'user_library') {
          throw Exception('network error');
        }
      },
    );
    expect(partialRes.ok, isFalse);
    expect(partialRes.userLibraryDeleted, isFalse);
    expect(partialRes.playHistoryDeleted, isTrue);
    expect(partialTables, ['user_library', 'play_history']);

    // Full AppState withdrawal clears consent and deletes both tables
    final state = _TestableAppState();
    await state.acceptLegalConsent();
    state.setAuthUserForTest(
      const AuthUserProfile(
        id: 'user-999',
        email: 'test@khangmusic.app',
        displayName: 'Test User',
      ),
    );
    expect(state.hasAcceptedLegalConsent, isTrue);

    final stateDeletedTables = <String>[];
    final withdrawRes = await state.withdrawConsentAndDeleteCloudData(
      deleteTableOverride: (table, userId) async {
        expect(userId, 'user-999');
        stateDeletedTables.add(table);
      },
    );

    expect(withdrawRes.cloudDeleted, isTrue);
    expect(stateDeletedTables, containsAll(['user_library', 'play_history']));
    expect(state.hasAcceptedLegalConsent, isFalse);
    expect(state.legalConsentVersion, isNull);
    expect(state.legalConsentTimestampMs, isNull);
    expect(state.authUser, isNull);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('khang_legal_consent_accepted'), isNull);
  });
}
