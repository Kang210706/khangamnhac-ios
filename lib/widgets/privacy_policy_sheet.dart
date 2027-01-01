import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/privacy_legal_texts.dart';
import 'glass_components.dart';

enum LegalDocType { privacy, terms }

Future<void> showPrivacyPolicySheet(
  BuildContext context, {
  LegalDocType initialDoc = LegalDocType.privacy,
}) {
  HapticFeedback.lightImpact();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (_) => PrivacyPolicySheet(initialDoc: initialDoc),
  );
}

class PrivacyPolicySheet extends StatefulWidget {
  final LegalDocType initialDoc;

  const PrivacyPolicySheet({
    super.key,
    this.initialDoc = LegalDocType.privacy,
  });

  @override
  State<PrivacyPolicySheet> createState() => _PrivacyPolicySheetState();
}

class _PrivacyPolicySheetState extends State<PrivacyPolicySheet> {
  late LegalDocType _activeDoc;

  @override
  void initState() {
    super.initState();
    _activeDoc = widget.initialDoc;
  }

  Future<void> _openSupportEmail() async {
    HapticFeedback.selectionClick();
    final uri = Uri(
      scheme: 'mailto',
      path: kPrivacySupportEmail,
      queryParameters: const {
        'subject': '[Khang Music] Yêu cầu quyền dữ liệu cá nhân',
      },
    );
    try {
      final launched =
          await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (launched) return;
    } catch (_) {}
    await Clipboard.setData(const ClipboardData(text: kPrivacySupportEmail));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tr(
            'Đã sao chép email hỗ trợ: $kPrivacySupportEmail',
            'Copied support email: $kPrivacySupportEmail',
          ),
        ),
      ),
    );
  }

  Future<void> _openWebDoc() async {
    HapticFeedback.selectionClick();
    final url =
        _activeDoc == LegalDocType.privacy ? kPrivacyWebUrl : kTermsWebUrl;
    final uri = Uri.parse(url);
    try {
      final launched =
          await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (launched) return;
    } catch (_) {}
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tr('Đã sao chép liên kết: $url', 'Copied link: $url'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final sections = _activeDoc == LegalDocType.privacy
        ? privacyPolicySections()
        : termsOfUseSections();

    return ResponsiveCenter(
      maxWidth: 560,
      alignment: Alignment.bottomCenter,
      heightFactor: 1.0,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.88,
        ),
        decoration: BoxDecoration(
          color: p.panel,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(top: BorderSide(color: p.border)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 12),
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: p.textSecondary.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 14, 8),
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.shield_lefthalf_fill,
                      size: 20,
                      color: p.accent,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _activeDoc == LegalDocType.privacy
                            ? tr('Chính sách bảo mật', 'Privacy Policy')
                            : tr('Điều khoản sử dụng', 'Terms of Use'),
                        style: AppleTypography.sectionTitle(p.textPrimary),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(
                        CupertinoIcons.xmark_circle_fill,
                        color: p.textSecondary,
                        size: 22,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: CupertinoSlidingSegmentedControl<LegalDocType>(
                  groupValue: _activeDoc,
                  backgroundColor: p.card,
                  thumbColor: p.cardHover,
                  onValueChanged: (val) {
                    if (val == null) return;
                    HapticFeedback.selectionClick();
                    setState(() => _activeDoc = val);
                  },
                  children: {
                    LegalDocType.privacy: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        tr('Chính sách bảo mật', 'Privacy Policy'),
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    LegalDocType.terms: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        tr('Điều khoản sử dụng', 'Terms of Use'),
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                  },
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final sec in sections) ...[
                        GlassContainer(
                          borderRadius: 16,
                          color: p.card,
                          borderWidth: 0.8,
                          padding: const EdgeInsets.all(14),
                          margin: const EdgeInsets.only(bottom: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                sec.title,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: p.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                sec.body,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.5,
                                  color: p.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: p.accent,
                                side: BorderSide(
                                  color: p.accent.withValues(alpha: 0.4),
                                ),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 11),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: _openSupportEmail,
                              icon: const Icon(CupertinoIcons.mail, size: 15),
                              label: const Text(
                                kPrivacySupportEmail,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: p.textPrimary,
                              side: BorderSide(color: p.border),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 11,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: _openWebDoc,
                            icon: const Icon(CupertinoIcons.globe, size: 15),
                            label: Text(
                              tr('Bản Web', 'Web'),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
