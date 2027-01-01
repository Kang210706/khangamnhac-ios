import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../providers/app_state.dart';
import '../../services/app_update_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/app_strings.dart';
import '../../utils/privacy_legal_texts.dart';
import '../../widgets/glass_components.dart';
import '../../widgets/privacy_policy_sheet.dart';

class PrivacyAboutSettingsPage extends ConsumerStatefulWidget {
  const PrivacyAboutSettingsPage({super.key});

  @override
  ConsumerState<PrivacyAboutSettingsPage> createState() =>
      _PrivacyAboutSettingsPageState();
}

class _PrivacyAboutSettingsPageState
    extends ConsumerState<PrivacyAboutSettingsPage> {
  bool _withdrawing = false;
  bool _checkingUpdate = false;
  String? _updateMessage;

  Future<void> _openSupportEmail() async {
    HapticFeedback.selectionClick();
    final uri = Uri(
      scheme: 'mailto',
      path: kPrivacySupportEmail,
      queryParameters: const {
        'subject': '[Khang Music] Hỗ trợ & Quyền dữ liệu cá nhân',
      },
    );
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (ok) return;
    } catch (_) {}
    await Clipboard.setData(const ClipboardData(text: kPrivacySupportEmail));
    if (!mounted) return;
    ref.read(appStateProvider).showNotice(
          tr(
            'Đã sao chép email hỗ trợ: $kPrivacySupportEmail',
            'Copied support email: $kPrivacySupportEmail',
          ),
        );
  }

  Future<void> _checkForUpdates() async {
    if (_checkingUpdate) return;
    HapticFeedback.selectionClick();
    setState(() {
      _checkingUpdate = true;
      _updateMessage = null;
    });
    final info = await AppUpdateService.instance.checkForUpdate(
      respectSkipped: false,
    );
    if (!mounted) return;
    setState(() {
      _checkingUpdate = false;
      _updateMessage = info == null
          ? tr('Bạn đang dùng phiên bản mới nhất.', 'You are on the latest version.')
          : tr('Có bản mới: v${info.version}', 'New version: v${info.version}');
    });
    if (info != null) {
      await AppUpdateService.showUpdateDialog(context, info);
    }
  }

  Future<void> _confirmWithdrawAndDelete(AppState state) async {
    if (_withdrawing) return;
    HapticFeedback.mediumImpact();
    final p = context.palette;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: p.border),
        ),
        title: Text(
          tr(
            'Rút lại đồng ý & Xóa dữ liệu đám mây?',
            'Withdraw Consent & Delete Cloud Data?',
          ),
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
            color: p.textPrimary,
          ),
        ),
        content: Text(
          tr(
            'Thao tác này sẽ xóa toàn bộ dữ liệu của bạn trong bảng user_library và play_history trên Supabase, hủy trạng thái đồng ý cục bộ và đăng xuất khỏi Khang Cloud.\n\nLưu ý theo Điều 5 Nghị định 356/2025/NĐ-CP: việc rút lại sự đồng ý không có hiệu lực hồi tố đối với dữ liệu đã xử lý hợp pháp trước đó.',
            'This will delete your records from both user_library and play_history on Supabase, clear local consent state, and sign you out of Khang Cloud.\n\nNote under Art. 5 Decree 356/2025/NĐ-CP: withdrawal is not retroactive for prior lawful processing.',
          ),
          style: TextStyle(
            fontSize: 13,
            height: 1.45,
            color: p.textSecondary,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              tr('Hủy', 'Cancel'),
              style: TextStyle(color: p.textSecondary),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              tr('Xóa & Rút đồng ý', 'Delete & Withdraw'),
              style: const TextStyle(
                color: Color(0xFFFF453A),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _withdrawing = true);
    try {
      await state.withdrawConsentAndDeleteCloudData();
    } finally {
      if (mounted) setState(() => _withdrawing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final accepted = state.hasAcceptedLegalConsent;
    final consentDate = state.legalConsentTimestampMs != null
        ? DateTime.fromMillisecondsSinceEpoch(state.legalConsentTimestampMs!)
        : null;
    final consentLabel = consentDate != null
        ? '${consentDate.day.toString().padLeft(2, '0')}/${consentDate.month.toString().padLeft(2, '0')}/${consentDate.year}'
        : '';

    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        backgroundColor: p.canvas,
        foregroundColor: p.textPrimary,
        title: Text(
          tr('Quyền riêng tư & Giới thiệu', 'Privacy & About'),
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
        ),
        centerTitle: true,
      ),
      body: ResponsiveCenter(
        maxWidth: 720,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
          children: [
            AppleGroupedSection(
              header: tr('DỮ LIỆU & PHÁP LÝ (PDPL)', 'DATA & PRIVACY (PDPL)'),
              children: [
                AppleSettingsTile(
                  icon: CupertinoIcons.shield_lefthalf_fill,
                  iconBgColor: accepted
                      ? const Color(0xFF34C759)
                      : const Color(0xFFFF9500),
                  title: tr('Trạng thái đồng ý', 'Consent Status'),
                  valueText: accepted
                      ? (consentLabel.isNotEmpty
                          ? '${tr('Đã đồng ý', 'Accepted')} • $consentLabel'
                          : tr('Đã đồng ý', 'Accepted'))
                      : tr('Chưa đồng ý', 'Not accepted'),
                ),
                AppleSettingsTile(
                  icon: CupertinoIcons.doc_text_fill,
                  iconBgColor: const Color(0xFF0A84FF),
                  title: tr('Chính sách quyền riêng tư', 'Privacy Policy'),
                  showChevron: true,
                  onTap: () => showPrivacyPolicySheet(
                    context,
                    initialDoc: LegalDocType.privacy,
                  ),
                ),
                AppleSettingsTile(
                  icon: CupertinoIcons.doc_plaintext,
                  iconBgColor: const Color(0xFF5E5CE6),
                  title: tr('Điều khoản sử dụng', 'Terms of Service'),
                  showChevron: true,
                  onTap: () => showPrivacyPolicySheet(
                    context,
                    initialDoc: LegalDocType.terms,
                  ),
                ),
                AppleSettingsTile(
                  icon: CupertinoIcons.trash_fill,
                  iconBgColor: const Color(0xFFFF453A),
                  title: _withdrawing
                      ? tr('Đang xóa dữ liệu...', 'Deleting data...')
                      : tr('Rút đồng ý & Xóa dữ liệu Cloud', 'Withdraw & Delete Cloud Data'),
                  titleColor: const Color(0xFFFF453A),
                  trailing: _withdrawing
                      ? const CupertinoActivityIndicator(radius: 9)
                      : null,
                  onTap: _withdrawing
                      ? null
                      : () => _confirmWithdrawAndDelete(state),
                ),
              ],
            ),
            AppleGroupedSection(
              header: tr('ỨNG DỤNG', 'APPLICATION'),
              footer: tr(
                'Phát triển bởi Nguyễn Trọng Khang. Lõi âm thanh Rust thuần chạy nội bộ trên thiết bị qua giao thức loopback được bảo vệ bằng token.',
                'Built by Nguyen Trong Khang. Embedded pure-Rust audio engine runs locally over a token-gated loopback server.',
              ),
              children: [
                AppleSettingsTile(
                  icon: CupertinoIcons.info_circle_fill,
                  iconBgColor: const Color(0xFF8E8E93),
                  title: tr('Phiên bản', 'Version'),
                  valueText:
                      'v${AppUpdateService.currentVersion} (${AppUpdateService.currentBuildNumber})',
                ),
                AppleSettingsTile(
                  icon: CupertinoIcons.bolt_fill,
                  iconBgColor: p.accent,
                  title: tr('Kiến trúc lõi', 'Core Engine'),
                  valueText: 'Rust Core • 120Hz',
                ),
                AppleSettingsTile(
                  icon: CupertinoIcons.arrow_down_doc_fill,
                  iconBgColor: const Color(0xFF34C759),
                  title: tr('Kiểm tra cập nhật', 'Check for Updates'),
                  subtitle: _updateMessage,
                  trailing: _checkingUpdate
                      ? const CupertinoActivityIndicator(radius: 9)
                      : null,
                  showChevron: !_checkingUpdate,
                  onTap: _checkingUpdate ? null : _checkForUpdates,
                ),
                AppleSettingsTile(
                  icon: CupertinoIcons.mail_solid,
                  iconBgColor: const Color(0xFF0A84FF),
                  title: tr('Email hỗ trợ', 'Support Email'),
                  subtitle: kPrivacySupportEmail,
                  showChevron: true,
                  onTap: _openSupportEmail,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
