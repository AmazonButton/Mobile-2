import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../utils/utils.dart';
import '../../../widgets/app_motion.dart';
import '../../../widgets/sample_a.dart';
import 'signup_theme.dart';

/// Step 1: Single-page Email Registration form matching the split blue-header card design & Web role toggle.
class StepEmailRegisterForm extends StatefulWidget {
  final String initialFullName;
  final String initialEmail;
  final String initialPhone;
  final String initialRole;
  final bool isLoading;
  final VoidCallback? onBackToLogin;
  final void Function({
    required String fullName,
    required String username,
    required String email,
    required String password,
    String? phone,
    String role,
    String? storeName,
    String? address,
  })
  onSubmit;

  const StepEmailRegisterForm({
    super.key,
    this.initialFullName = '',
    this.initialEmail = '',
    this.initialPhone = '',
    this.initialRole = 'CUSTOMER',
    required this.onSubmit,
    this.isLoading = false,
    this.onBackToLogin,
  });

  @override
  State<StepEmailRegisterForm> createState() => _StepEmailRegisterFormState();
}

class _StepEmailRegisterFormState extends State<StepEmailRegisterForm> {
  static const Color _brandBlue = Color(0xFF0E6BA8);
  static const Color _inkDark = Color(0xFF0F172A);
  static const Color _inkMuted = Color(0xFF64748B);
  static const Color _borderSoft = Color(0xFFDCE5EC);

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
  late final TextEditingController _storeNameCtrl;
  late final TextEditingController _storeAddressCtrl;

  late String _selectedRole;
  bool _usernameManuallyEdited = false;
  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  bool _agreedToTerms = true;
  bool _submittedOnce = false;

  String? _nameError;
  String? _emailError;
  String? _usernameError;
  String? _phoneError;
  String? _storeNameError;
  String? _passwordError;
  String? _confirmError;

  @override
  void initState() {
    super.initState();
    _selectedRole = widget.initialRole == 'STORE_OWNER' ? 'STORE_OWNER' : 'CUSTOMER';
    _fullNameCtrl = TextEditingController(text: widget.initialFullName);
    _emailCtrl = TextEditingController(text: widget.initialEmail);
    _usernameCtrl = TextEditingController();
    _phoneCtrl = TextEditingController(text: widget.initialPhone);
    _passwordCtrl = TextEditingController();
    _confirmPasswordCtrl = TextEditingController();
    _storeNameCtrl = TextEditingController();
    _storeAddressCtrl = TextEditingController();

    _fullNameCtrl.addListener(_validate);
    _emailCtrl.addListener(_onEmailChanged);
    _usernameCtrl.addListener(_validate);
    _phoneCtrl.addListener(_validate);
    _passwordCtrl.addListener(_validate);
    _confirmPasswordCtrl.addListener(_validate);
    _storeNameCtrl.addListener(_validate);
  }

  @override
  void dispose() {
    _fullNameCtrl.dispose();
    _emailCtrl.dispose();
    _usernameCtrl.dispose();
    _phoneCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmPasswordCtrl.dispose();
    _storeNameCtrl.dispose();
    _storeAddressCtrl.dispose();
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
    final storeName = _storeNameCtrl.text.trim();
    final password = _passwordCtrl.text;
    final confirm = _confirmPasswordCtrl.text;
    final isStore = _selectedRole == 'STORE_OWNER';

    setState(() {
      _nameError = (_submittedOnce && name.isEmpty)
          ? 'Vui lòng nhập họ và tên'
          : (name.isNotEmpty && name.length < 2)
          ? 'Họ và tên tối thiểu 2 ký tự'
          : null;
      _emailError = (_submittedOnce && email.isEmpty)
          ? 'Vui lòng nhập địa chỉ email'
          : (email.isNotEmpty && !_emailRegex.hasMatch(email))
          ? 'Định dạng email không hợp lệ'
          : null;
      _usernameError = (_submittedOnce && username.isEmpty)
          ? 'Vui lòng nhập tên đăng nhập'
          : (username.isNotEmpty && !_usernameRegex.hasMatch(username))
          ? '3–30 ký tự (chữ cái, số, _ hoặc .)'
          : null;
      _phoneError = phone.isNotEmpty
          ? PhoneValidator.validateContact(phone, required: false)
          : null;
      _storeNameError = isStore && _submittedOnce && storeName.length < 2
          ? 'Vui lòng nhập tên cửa hàng / đại lý (tối thiểu 2 ký tự)'
          : null;
      _passwordError = (_submittedOnce && password.isEmpty)
          ? 'Vui lòng nhập mật khẩu'
          : (password.isNotEmpty && !_passwordRegex.hasMatch(password))
          ? 'Tối thiểu 8 ký tự gồm chữ hoa, chữ thường, số và ký tự đặc biệt'
          : null;
      _confirmError = (_submittedOnce && confirm.isEmpty)
          ? 'Vui lòng xác nhận mật khẩu'
          : (confirm.isNotEmpty && confirm != password)
          ? 'Mật khẩu xác nhận không trùng khớp'
          : null;
    });
  }

  bool get _isFormValid {
    final name = _fullNameCtrl.text.trim();
    final email = _emailCtrl.text.trim().toLowerCase();
    final username = _usernameCtrl.text.trim();
    final phone = _phoneCtrl.text.trim();
    final storeName = _storeNameCtrl.text.trim();
    final password = _passwordCtrl.text;
    final confirm = _confirmPasswordCtrl.text;
    final storeValid = _selectedRole != 'STORE_OWNER' || storeName.length >= 2;
    return _agreedToTerms &&
        storeValid &&
        name.length >= 2 &&
        _emailRegex.hasMatch(email) &&
        _usernameRegex.hasMatch(username) &&
        PhoneValidator.validateContact(phone, required: false) == null &&
        _passwordRegex.hasMatch(password) &&
        confirm == password;
  }

  void _handleSubmit() {
    if (widget.isLoading) return;
    _submittedOnce = true;
    _validate();
    if (!_agreedToTerms) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vui lòng đồng ý với Điều khoản & Chính sách.'),
        ),
      );
      return;
    }
    if (!_isFormValid) return;

    HapticFeedback.mediumImpact();
    FocusScope.of(context).unfocus();
    final phone = _phoneCtrl.text.trim();
    final storeName = _storeNameCtrl.text.trim();
    final address = _storeAddressCtrl.text.trim();
    widget.onSubmit(
      fullName: _fullNameCtrl.text.trim(),
      username: _usernameCtrl.text.trim().toLowerCase(),
      email: _emailCtrl.text.trim().toLowerCase(),
      password: _passwordCtrl.text,
      phone: phone.isNotEmpty ? PhoneValidator.normalize(phone) : null,
      role: _selectedRole,
      storeName: _selectedRole == 'STORE_OWNER' && storeName.isNotEmpty
          ? storeName
          : null,
      address: address.isNotEmpty ? address : null,
    );
  }

  Widget _fieldLabel(String label) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 6),
    child: Text(
      label,
      style: const TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w700,
        color: _inkDark,
      ),
    ),
  );

  InputDecoration _pillDecoration(
    String hint, {
    String? error,
    Widget? suffixIcon,
  }) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(
      color: Color(0xFF94A3B8),
      fontSize: 14.5,
      fontWeight: FontWeight.w400,
    ),
    filled: true,
    fillColor: Colors.white,
    suffixIcon: suffixIcon,
    contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(26),
      borderSide: const BorderSide(color: _borderSoft, width: 1.1),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(26),
      borderSide: BorderSide(
        color: error != null ? SignupTheme.figmaDanger : _borderSoft,
        width: 1.1,
      ),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(26),
      borderSide: const BorderSide(color: _brandBlue, width: 1.6),
    ),
  );

  Widget _errorText(String? err) {
    if (err == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 8, top: 4),
      child: Text(
        err,
        style: const TextStyle(color: SignupTheme.figmaDanger, fontSize: 12),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isStore = _selectedRole == 'STORE_OWNER';
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        24,
        24,
        24,
        MediaQuery.paddingOf(context).bottom + 24,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: SampleA.formWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Tạo tài khoản mới',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: _inkDark,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 16),

              // Role Selector matching Web (Khách hàng / Cửa hàng)
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: const Color(0xFFE6EEF6),
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(color: const Color(0xFFD2E0EE)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: widget.isLoading
                            ? null
                            : () {
                                HapticFeedback.selectionClick();
                                setState(() => _selectedRole = 'CUSTOMER');
                                _validate();
                              },
                        child: AnimatedContainer(
                          duration: AppMotion.fastDuration,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            color: !isStore ? _brandBlue : Colors.transparent,
                            borderRadius: BorderRadius.circular(22),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                LucideIcons.user,
                                size: 15,
                                color: !isStore ? Colors.white : _inkMuted,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Khách hàng',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: !isStore ? Colors.white : _inkDark,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: GestureDetector(
                        onTap: widget.isLoading
                            ? null
                            : () {
                                HapticFeedback.selectionClick();
                                setState(() => _selectedRole = 'STORE_OWNER');
                                _validate();
                              },
                        child: AnimatedContainer(
                          duration: AppMotion.fastDuration,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            color: isStore ? _brandBlue : Colors.transparent,
                            borderRadius: BorderRadius.circular(22),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                LucideIcons.store,
                                size: 15,
                                color: isStore ? Colors.white : _inkMuted,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Cửa hàng',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: isStore ? Colors.white : _inkDark,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              _fieldLabel('Họ và tên'),
              TextField(
                controller: _fullNameCtrl,
                enabled: !widget.isLoading,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                decoration: _pillDecoration(
                  'Nhập họ và tên của bạn',
                  error: _nameError,
                ),
              ),
              _errorText(_nameError),
              const SizedBox(height: 13),

              _fieldLabel('Địa chỉ Email'),
              TextField(
                controller: _emailCtrl,
                enabled: !widget.isLoading,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                decoration: _pillDecoration(
                  'Nhập email của bạn',
                  error: _emailError,
                ),
              ),
              _errorText(_emailError),
              const SizedBox(height: 13),

              _fieldLabel('Tên đăng nhập'),
              TextField(
                controller: _usernameCtrl,
                enabled: !widget.isLoading,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                onChanged: (_) => _usernameManuallyEdited = true,
                decoration: _pillDecoration(
                  'vd: nguyenvana',
                  error: _usernameError,
                ),
              ),
              _errorText(_usernameError),
              const SizedBox(height: 13),

              _fieldLabel('Số điện thoại (tùy chọn)'),
              TextField(
                controller: _phoneCtrl,
                enabled: !widget.isLoading,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(10),
                ],
                decoration: _pillDecoration(
                  '0912345678',
                  error: _phoneError,
                ),
              ),
              _errorText(_phoneError),
              const SizedBox(height: 13),

              _fieldLabel('Mật khẩu'),
              TextField(
                controller: _passwordCtrl,
                enabled: !widget.isLoading,
                obscureText: _obscurePassword,
                textInputAction: TextInputAction.next,
                decoration: _pillDecoration(
                  'Ít nhất 8 ký tự (Hoa, thường, số, ký tự đặc biệt)',
                  error: _passwordError,
                  suffixIcon: IconButton(
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                    icon: Icon(
                      _obscurePassword ? LucideIcons.eye : LucideIcons.eyeOff,
                      size: 18,
                      color: _inkMuted,
                    ),
                  ),
                ),
              ),
              _errorText(_passwordError),
              const SizedBox(height: 13),

              _fieldLabel('Xác nhận mật khẩu'),
              TextField(
                controller: _confirmPasswordCtrl,
                enabled: !widget.isLoading,
                obscureText: _obscureConfirm,
                textInputAction:
                    isStore ? TextInputAction.next : TextInputAction.done,
                onSubmitted: isStore ? null : (_) => _handleSubmit(),
                decoration: _pillDecoration(
                  'Nhập lại mật khẩu',
                  error: _confirmError,
                  suffixIcon: IconButton(
                    onPressed: () =>
                        setState(() => _obscureConfirm = !_obscureConfirm),
                    icon: Icon(
                      _obscureConfirm ? LucideIcons.eye : LucideIcons.eyeOff,
                      size: 18,
                      color: _inkMuted,
                    ),
                  ),
                ),
              ),
              _errorText(_confirmError),

              if (isStore) ...[
                const SizedBox(height: 13),
                _fieldLabel('Tên cửa hàng / Đại lý *'),
                TextField(
                  controller: _storeNameCtrl,
                  enabled: !widget.isLoading,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  decoration: _pillDecoration(
                    'VD: Đại lý Nước & Gas An Phú',
                    error: _storeNameError,
                  ),
                ),
                _errorText(_storeNameError),
                const SizedBox(height: 13),
                _fieldLabel('Địa chỉ cửa hàng (tùy chọn)'),
                TextField(
                  controller: _storeAddressCtrl,
                  enabled: !widget.isLoading,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _handleSubmit(),
                  decoration: _pillDecoration('Số nhà, tên đường, phường/xã'),
                ),
              ],
              const SizedBox(height: 12),

              // Agree Terms & Conditions checkbox
              Row(
                children: [
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: Checkbox(
                      value: _agreedToTerms,
                      activeColor: _brandBlue,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(5),
                      ),
                      side: const BorderSide(
                        color: Color(0xFF94A3B8),
                        width: 1.4,
                      ),
                      onChanged: widget.isLoading
                          ? null
                          : (v) => setState(() => _agreedToTerms = v ?? false),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: GestureDetector(
                      onTap: widget.isLoading
                          ? null
                          : () => setState(
                              () => _agreedToTerms = !_agreedToTerms,
                            ),
                      child: const Text.rich(
                        TextSpan(
                          style: TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF334155),
                          ),
                          children: [
                            TextSpan(text: 'Tôi đồng ý với '),
                            TextSpan(
                              text: 'Điều khoản & Chính sách',
                              style: TextStyle(
                                color: _brandBlue,
                                fontWeight: FontWeight.w700,
                                decoration: TextDecoration.underline,
                                decorationColor: _brandBlue,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Primary Ocean Blue Pill Button: Tạo tài khoản
              TactilePress(
                scaleDown: widget.isLoading ? 1.0 : 0.97,
                borderRadius: BorderRadius.circular(28),
                child: SizedBox(
                  height: 52,
                  child: FilledButton(
                    onPressed: widget.isLoading ? null : _handleSubmit,
                    style: FilledButton.styleFrom(
                      backgroundColor: _brandBlue,
                      disabledBackgroundColor: _brandBlue.withValues(
                        alpha: 0.55,
                      ),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(28),
                      ),
                    ),
                    child: widget.isLoading
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.4,
                              color: Colors.white,
                            ),
                          )
                        : const Text(
                            'Tạo tài khoản',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Already have an account? + Back to Login Outlined Pill
              const Text(
                'Đã có tài khoản?',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: _inkMuted,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 10),
              TactilePress(
                scaleDown: widget.isLoading ? 1.0 : 0.97,
                borderRadius: BorderRadius.circular(28),
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton(
                    onPressed: widget.isLoading ? null : widget.onBackToLogin,
                    style: OutlinedButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      foregroundColor: _brandBlue,
                      side: const BorderSide(color: _brandBlue, width: 1.5),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(28),
                      ),
                    ),
                    child: const Text(
                      'Quay lại đăng nhập',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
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
