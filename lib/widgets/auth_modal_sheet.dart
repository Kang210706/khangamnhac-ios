import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import 'glass_components.dart';
import 'khang_logo.dart';
import 'privacy_policy_sheet.dart';

class AuthModalSheet extends ConsumerStatefulWidget {
  const AuthModalSheet({super.key});

  @override
  ConsumerState<AuthModalSheet> createState() => _AuthModalSheetState();
}

class _AuthModalSheetState extends ConsumerState<AuthModalSheet> {
  bool _isSignUp = false;
  bool _submitting = false;
  bool _obscurePass = true;
  bool _acceptedLegalConsent = false;
  String? _errorMsg;
  String? _infoMsg;

  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  bool _requiresConsent(AppState state) =>
      _isSignUp || !state.hasAcceptedLegalConsent;

  Future<void> _submit() async {
    final state = ref.read(appStateProvider);
    final needsConsent = _requiresConsent(state);

    if (needsConsent && !_acceptedLegalConsent) {
      HapticFeedback.lightImpact();
      setState(() {
        _errorMsg = tr(
          'Vui lòng đọc và đánh dấu đồng ý Chính sách bảo mật & Điều khoản sử dụng trước khi tiếp tục.',
          'Please read and check the Privacy Policy & Terms of Use consent box before continuing.',
        );
        _infoMsg = null;
      });
      return;
    }

    HapticFeedback.mediumImpact();
    setState(() {
      _errorMsg = null;
      _infoMsg = null;
      _submitting = true;
    });

    if (_isSignUp) {
      final res = await state.signUp(
        _emailCtrl.text,
        _passCtrl.text,
        _nameCtrl.text,
      );
      if (res.error == null) {
        await state.acceptLegalConsent();
      }
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorMsg = res.error;
        _infoMsg = res.info;
      });
      if (res.error == null && res.info == null) {
        Navigator.pop(context);
      }
    } else {
      final err = await state.signIn(_emailCtrl.text, _passCtrl.text);
      if (err == null && needsConsent) {
        await state.acceptLegalConsent();
      }
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorMsg = err;
      });
      if (err == null) {
        Navigator.pop(context);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final needsConsent = _requiresConsent(state);

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ResponsiveCenter(
        maxWidth: 500,
        alignment: Alignment.bottomCenter,
        heightFactor: 1.0,
        child: Container(
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border(top: BorderSide(color: p.border)),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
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
                  const SizedBox(height: 18),
                  const KhangBrandWordmark(logoSize: 38, fontSize: 20),
                  const SizedBox(height: 18),
                  CupertinoSlidingSegmentedControl<bool>(
                    groupValue: _isSignUp,
                    backgroundColor: p.card,
                    thumbColor: p.cardHover,
                    onValueChanged: (val) {
                      if (val == null) return;
                      HapticFeedback.selectionClick();
                      setState(() {
                        _isSignUp = val;
                        _errorMsg = null;
                        _infoMsg = null;
                      });
                    },
                    children: {
                      false: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(tr('Đăng nhập', 'Sign in')),
                      ),
                      true: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(tr('Tạo tài khoản', 'Create account')),
                      ),
                    },
                  ),
                  const SizedBox(height: 16),
                  if (_isSignUp) ...[
                    _inputField(
                      context,
                      controller: _nameCtrl,
                      hint: tr('Tên hiển thị', 'Display name'),
                      icon: CupertinoIcons.person,
                    ),
                    const SizedBox(height: 10),
                  ],
                  _inputField(
                    context,
                    controller: _emailCtrl,
                    hint: tr('Địa chỉ Email', 'Email address'),
                    icon: CupertinoIcons.mail,
                    keyboardType: TextInputType.emailAddress,
                  ),
                  const SizedBox(height: 10),
                  _inputField(
                    context,
                    controller: _passCtrl,
                    hint: tr(
                      'Mật khẩu (tối thiểu 6 ký tự)',
                      'Password (min 6 characters)',
                    ),
                    icon: CupertinoIcons.lock,
                    obscure: _obscurePass,
                    suffix: IconButton(
                      icon: Icon(
                        _obscurePass
                            ? CupertinoIcons.eye
                            : CupertinoIcons.eye_slash,
                        size: 18,
                        color: p.textSecondary,
                      ),
                      onPressed: () =>
                          setState(() => _obscurePass = !_obscurePass),
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (needsConsent)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 24,
                          height: 24,
                          child: Checkbox(
                            key: const Key('legal_consent_checkbox'),
                            value: _acceptedLegalConsent,
                            activeColor: p.accent,
                            checkColor: p.accentContrast,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            side: BorderSide(
                              color: p.textSecondary,
                              width: 1.4,
                            ),
                            onChanged: (v) {
                              HapticFeedback.selectionClick();
                              setState(() {
                                _acceptedLegalConsent = v ?? false;
                                if (_acceptedLegalConsent) _errorMsg = null;
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 4,
                            runSpacing: 2,
                            children: [
                              GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() {
                                    _acceptedLegalConsent =
                                        !_acceptedLegalConsent;
                                    if (_acceptedLegalConsent) {
                                      _errorMsg = null;
                                    }
                                  });
                                },
                                child: Text(
                                  tr('Tôi đồng ý với', 'I agree to the'),
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.4,
                                    color: p.textSecondary,
                                  ),
                                ),
                              ),
                              InkWell(
                                key: const Key('auth_privacy_link'),
                                borderRadius: BorderRadius.circular(4),
                                onTap: () => showPrivacyPolicySheet(
                                  context,
                                  initialDoc: LegalDocType.privacy,
                                ),
                                child: Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 1),
                                  child: Text(
                                    tr('Chính sách bảo mật', 'Privacy Policy'),
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: p.accent,
                                      decoration: TextDecoration.underline,
                                      decorationColor: p.accent,
                                    ),
                                  ),
                                ),
                              ),
                              Text(
                                tr('và', 'and'),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.4,
                                  color: p.textSecondary,
                                ),
                              ),
                              InkWell(
                                key: const Key('auth_terms_link'),
                                borderRadius: BorderRadius.circular(4),
                                onTap: () => showPrivacyPolicySheet(
                                  context,
                                  initialDoc: LegalDocType.terms,
                                ),
                                child: Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 1),
                                  child: Text(
                                    tr('Điều khoản sử dụng', 'Terms of Use'),
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: p.accent,
                                      decoration: TextDecoration.underline,
                                      decorationColor: p.accent,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    )
                  else
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 5,
                      runSpacing: 2,
                      children: [
                        InkWell(
                          key: const Key('auth_privacy_link'),
                          borderRadius: BorderRadius.circular(4),
                          onTap: () => showPrivacyPolicySheet(
                            context,
                            initialDoc: LegalDocType.privacy,
                          ),
                          child: Text(
                            tr('Chính sách bảo mật', 'Privacy Policy'),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: p.accent,
                              decoration: TextDecoration.underline,
                              decorationColor: p.accent,
                            ),
                          ),
                        ),
                        Text(
                          '•',
                          style: TextStyle(
                            fontSize: 12,
                            color: p.textSecondary,
                          ),
                        ),
                        InkWell(
                          key: const Key('auth_terms_link'),
                          borderRadius: BorderRadius.circular(4),
                          onTap: () => showPrivacyPolicySheet(
                            context,
                            initialDoc: LegalDocType.terms,
                          ),
                          child: Text(
                            tr('Điều khoản sử dụng', 'Terms of Use'),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: p.accent,
                              decoration: TextDecoration.underline,
                              decorationColor: p.accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (_errorMsg != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _errorMsg!,
                      key: const Key('auth_error_text'),
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFFFF453A),
                      ),
                    ),
                  ],
                  if (_infoMsg != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _infoMsg!,
                      style: TextStyle(fontSize: 12.5, color: p.accent),
                    ),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 50,
                    child: ElevatedButton(
                      key: const Key('auth_submit_button'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: p.chipActiveBg,
                        foregroundColor: p.chipActiveFg,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: _submitting ? null : _submit,
                      child: _submitting
                          ? CupertinoActivityIndicator(color: p.chipActiveFg)
                          : Text(
                              _isSignUp
                                  ? tr('Đăng ký', 'Sign up')
                                  : tr('Đăng nhập', 'Sign in'),
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _inputField(
    BuildContext context, {
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    bool obscure = false,
    TextInputType? keyboardType,
    Widget? suffix,
  }) {
    final p = context.palette;
    return TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboardType,
      style: TextStyle(color: p.textPrimary, fontSize: 14.5),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: p.textSecondary, fontSize: 14),
        prefixIcon: Icon(icon, size: 18, color: p.textSecondary),
        suffixIcon: suffix,
        filled: true,
        fillColor: p.card,
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.accent),
        ),
      ),
    );
  }
}
