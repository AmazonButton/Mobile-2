import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../utils/utils.dart';
import '../../../widgets/auth_guide.dart';
import 'signup_theme.dart';
import 'signup_ui_components.dart';

/// Step 1: Email Registration form matching Web FE (`/auth/register`).
class StepEmailRegisterForm extends StatefulWidget {
  final String initialFullName;
  final String initialEmail;
  final String initialPhone;
  final bool isLoading;
  final void Function({
    required String fullName,
    required String username,
    required String email,
    required String password,
    String? phone,
  }) onSubmit;

  const StepEmailRegisterForm({
    super.key,
    this.initialFullName = '',
    this.initialEmail = '',
    this.initialPhone = '',
    required this.onSubmit,
    this.isLoading = false,
  });

  @override
  State<StepEmailRegisterForm> createState() => _StepEmailRegisterFormState();
}

class _StepEmailRegisterFormState extends State<StepEmailRegisterForm> {
  static final _emailRegex = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
  static final _usernameRegex = RegExp(r'^[a-zA-Z0-9_.]{3,30}$');
  static final _passwordRegex = RegExp(
    r'^(?=.*[a-z])(?=.*[A-Z])(?=.*\d)(?=.*[@$!%*?&#^()_+\-=\[\]{}|;:,.<>~`]).{8,}$',
  );

  late final TextEditingController _fullNameCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _usernameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _passwordCtrl;
  late final TextEditingController _confirmPasswordCtrl;

  bool _usernameManuallyEdited = false;
  bool _obscurePassword = true;
  bool _obscureConfirm = true;

  String? _nameError;
  String? _emailError;
  String? _usernameError;
  String? _phoneError;
  String? _passwordError;
  String? _confirmError;

  @override
  void initState() {
    super.initState();
    _fullNameCtrl = TextEditingController(text: widget.initialFullName);
    _emailCtrl = TextEditingController(text: widget.initialEmail);
    _usernameCtrl = TextEditingController();
    _phoneCtrl = TextEditingController(text: widget.initialPhone);
    _passwordCtrl = TextEditingController();
    _confirmPasswordCtrl = TextEditingController();

    _fullNameCtrl.addListener(_validate);
    _emailCtrl.addListener(_onEmailChanged);
    _usernameCtrl.addListener(_validate);
    _phoneCtrl.addListener(_validate);
    _passwordCtrl.addListener(_validate);
    _confirmPasswordCtrl.addListener(_validate);
  }

  @override
  void dispose() {
    _fullNameCtrl.dispose();
    _emailCtrl.dispose();
    _usernameCtrl.dispose();
    _phoneCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmPasswordCtrl.dispose();
    super.dispose();
  }

  void _onEmailChanged() {
    if (!_usernameManuallyEdited) {
      final raw = _emailCtrl.text.trim().toLowerCase();
      final prefix = raw.contains('@') ? raw.split('@').first : raw;
      final sanitized = prefix.replaceAll(RegExp(r'[^a-zA-Z0-9_.]'), '');
      if (_usernameCtrl.text != sanitized) {
        _usernameCtrl.value = TextEditingValue(
          text: sanitized,
          selection: TextSelection.collapsed(offset: sanitized.length),
        );
      }
    }
    _validate();
  }

  void _validate() {
    final name = _fullNameCtrl.text.trim();
    final email = _emailCtrl.text.trim().toLowerCase();
    final username = _usernameCtrl.text.trim();
    final phone = _phoneCtrl.text.trim();
    final password = _passwordCtrl.text;
    final confirm = _confirmPasswordCtrl.text;

    setState(() {
      _nameError = (name.isNotEmpty && name.length < 2)
          ? 'Họ và tên tối thiểu 2 ký tự'
          : null;
      _emailError = (email.isNotEmpty && !_emailRegex.hasMatch(email))
          ? 'Định dạng email không hợp lệ'
          : null;
      _usernameError = (username.isNotEmpty && !_usernameRegex.hasMatch(username))
          ? '3–30 ký tự (chữ cái, số, _ hoặc .)'
          : null;
      _phoneError = phone.isNotEmpty
          ? PhoneValidator.validateContact(phone, required: false)
          : null;
      _passwordError = (password.isNotEmpty && !_passwordRegex.hasMatch(password))
          ? 'Tối thiểu 8 ký tự gồm chữ hoa, chữ thường, số và ký tự đặc biệt'
          : null;
      _confirmError = (confirm.isNotEmpty && confirm != password)
          ? 'Mật khẩu xác nhận không trùng khớp'
          : null;
    });
  }

  bool get _isFormValid {
    final name = _fullNameCtrl.text.trim();
    final email = _emailCtrl.text.trim().toLowerCase();
    final username = _usernameCtrl.text.trim();
    final phone = _phoneCtrl.text.trim();
    final password = _passwordCtrl.text;
    final confirm = _confirmPasswordCtrl.text;
    return name.length >= 2 &&
        _emailRegex.hasMatch(email) &&
        _usernameRegex.hasMatch(username) &&
        PhoneValidator.validateContact(phone, required: false) == null &&
        _passwordRegex.hasMatch(password) &&
        confirm == password;
  }

  void _handleSubmit() {
    if (!_isFormValid || widget.isLoading) return;
    HapticFeedback.mediumImpact();
    FocusScope.of(context).unfocus();
    final phone = _phoneCtrl.text.trim();
    widget.onSubmit(
      fullName: _fullNameCtrl.text.trim(),
      username: _usernameCtrl.text.trim().toLowerCase(),
      email: _emailCtrl.text.trim().toLowerCase(),
      password: _passwordCtrl.text,
      phone: phone.isNotEmpty ? PhoneValidator.normalize(phone) : null,
    );
  }

  Widget _fieldLabel(String label) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      label,
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: Color(0xFF334155),
        fontFamily: SignupTheme.fontFamily,
      ),
    ),
  );

  InputDecoration _decoration(
    String hint, {
    String? error,
    Widget? suffixIcon,
  }) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(
      color: SignupTheme.figmaMuted,
      fontSize: 14.5,
      fontWeight: FontWeight.normal,
    ),
    filled: true,
    fillColor: SignupTheme.figmaInputBg,
    suffixIcon: suffixIcon,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: SignupTheme.figmaBorder, width: 1.2),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(
        color: error != null ? SignupTheme.figmaDanger : SignupTheme.figmaBorder,
        width: 1.2,
      ),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: SignupTheme.figmaBlue, width: 1.6),
    ),
  );

  Widget _errorText(String? err) {
    if (err == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Text(
        err,
        style: const TextStyle(color: SignupTheme.figmaDanger, fontSize: 12),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 6),
          AuthGuide(
            message: 'Đăng ký tài khoản bằng Email giống trên Web để đồng bộ ngay.',
            mood: widget.isLoading ? GuideMood.waiting : GuideMood.guiding,
          ),
          const SizedBox(height: 16),
          const Text(
            'Tạo tài khoản mới',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: SignupTheme.figmaDark,
              fontFamily: SignupTheme.fontFamily,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Nhập thông tin email và mật khẩu để bắt đầu sử dụng.',
            style: TextStyle(
              fontSize: 14,
              color: SignupTheme.figmaMuted,
              fontFamily: SignupTheme.fontFamily,
            ),
          ),
          const SizedBox(height: 18),

          _fieldLabel('Họ và tên *'),
          TextField(
            controller: _fullNameCtrl,
            textCapitalization: TextCapitalization.words,
            decoration: _decoration('Nguyễn Văn A', error: _nameError),
          ),
          _errorText(_nameError),
          const SizedBox(height: 12),

          _fieldLabel('Email *'),
          TextField(
            controller: _emailCtrl,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            decoration: _decoration('name@example.com', error: _emailError),
          ),
          _errorText(_emailError),
          const SizedBox(height: 12),

          _fieldLabel('Tên đăng nhập *'),
          TextField(
            controller: _usernameCtrl,
            autocorrect: false,
            onChanged: (_) => _usernameManuallyEdited = true,
            decoration: _decoration('vd: nguyenvana', error: _usernameError),
          ),
          _errorText(_usernameError),
          const SizedBox(height: 12),

          _fieldLabel('Số điện thoại (tùy chọn)'),
          TextField(
            controller: _phoneCtrl,
            keyboardType: TextInputType.phone,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(10),
            ],
            decoration: _decoration('0912345678', error: _phoneError),
          ),
          _errorText(_phoneError),
          const SizedBox(height: 12),

          _fieldLabel('Mật khẩu *'),
          TextField(
            controller: _passwordCtrl,
            obscureText: _obscurePassword,
            decoration: _decoration(
              'Ít nhất 8 ký tự (Hoa, thường, số, ký tự đặc biệt)',
              error: _passwordError,
              suffixIcon: IconButton(
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
                icon: Icon(
                  _obscurePassword ? LucideIcons.eye : LucideIcons.eyeOff,
                  size: 18,
                  color: SignupTheme.figmaMuted,
                ),
              ),
            ),
          ),
          _errorText(_passwordError),
          const SizedBox(height: 12),

          _fieldLabel('Xác nhận mật khẩu *'),
          TextField(
            controller: _confirmPasswordCtrl,
            obscureText: _obscureConfirm,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _handleSubmit(),
            decoration: _decoration(
              'Nhập lại mật khẩu',
              error: _confirmError,
              suffixIcon: IconButton(
                onPressed: () =>
                    setState(() => _obscureConfirm = !_obscureConfirm),
                icon: Icon(
                  _obscureConfirm ? LucideIcons.eye : LucideIcons.eyeOff,
                  size: 18,
                  color: SignupTheme.figmaMuted,
                ),
              ),
            ),
          ),
          _errorText(_confirmError),

          const SizedBox(height: 24),
          SignupPrimaryButton(
            label: widget.isLoading ? 'Đang tạo tài khoản...' : 'Đăng ký bằng Email',
            isEnabled: _isFormValid && !widget.isLoading,
            isLoading: widget.isLoading,
            onTap: _handleSubmit,
          ),
          const SizedBox(height: 12),
          const Center(
            child: Text(
              'Bằng việc tiếp tục, bạn đồng ý với Điều khoản và Chính sách bảo mật.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: SignupTheme.figmaMuted,
                fontFamily: SignupTheme.fontFamily,
              ),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
