import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import '../providers/address_provider.dart';
import '../providers/device_provider.dart';
import '../providers/notification_provider.dart';
import '../providers/order_provider.dart';
import '../providers/user_provider.dart';
import '../services/google_login_service.dart';
import '../services/services.dart';
import '../utils/validators.dart';
import '../widgets/app_motion.dart';
import '../widgets/sample_a.dart';
import 'dashboard_screen.dart';
import 'forgot_info_screen.dart';
import 'signup_screen.dart';

class LoginScreen extends StatefulWidget {
  final GoogleLoginService? googleService;
  final bool autoTriggerGoogle;
  const LoginScreen({
    super.key,
    this.googleService,
    this.autoTriggerGoogle = false,
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  static const Color _headerStart = Color(0xFF1D7EC2);
  static const Color _headerEnd = Color(0xFF0A4F7D);
  static const Color _brandBlue = Color(0xFF0E6BA8);
  static const Color _sheetBg = Color(0xFFF2F6FA);
  static const Color _inkDark = Color(0xFF0F172A);
  static const Color _inkMuted = Color(0xFF64748B);
  static const Color _borderSoft = Color(0xFFDCE5EC);

  late final _google = widget.googleService ?? GoogleLoginService();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  final FocusNode _emailFocusNode = FocusNode();
  final FocusNode _passwordFocusNode = FocusNode();

  String _selectedRole = 'CUSTOMER'; // 'CUSTOMER' | 'STORE_OWNER'
  bool _rememberMe = true;
  bool _isLoading = false;
  bool _loginSuccess = false;
  bool _obscurePassword = true;

  // Validation States cho Email
  String? _emailError;
  String? _suggestedEmail;
  bool _hasEmailBlurred = false;

  // Validation States cho Mật khẩu
  String? _passwordError;
  bool _hasPasswordBlurred = false;

  void _applySuggestion(String suggested) {
    setState(() {
      _emailController.text = suggested;
      _emailController.selection = TextSelection.fromPosition(
        TextPosition(offset: suggested.length),
      );
      _suggestedEmail = null;
      _emailError = null;
      _validateEmail();
    });
  }

  @override
  void initState() {
    super.initState();
    _emailFocusNode.addListener(_onEmailFocusChange);
    _passwordFocusNode.addListener(_onPasswordFocusChange);

    _emailController.addListener(_onEmailChanged);
    _passwordController.addListener(_onPasswordChanged);

    if (widget.autoTriggerGoogle) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleGoogleLogin();
      });
    }
  }

  @override
  void dispose() {
    _emailFocusNode.removeListener(_onEmailFocusChange);
    _passwordFocusNode.removeListener(_onPasswordFocusChange);

    _emailFocusNode.dispose();
    _passwordFocusNode.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _onEmailFocusChange() {
    setState(() {
      if (!_emailFocusNode.hasFocus) {
        final rawText = _emailController.text.trim();
        _hasEmailBlurred = true;
        if (rawText.contains('@')) {
          _suggestedEmail = EmailValidator.checkTypo(rawText);
        }
        _validateEmail();
      }
    });
  }

  void _onEmailChanged() {
    final rawText = _emailController.text.trim();
    setState(() {
      if (rawText.contains('@')) {
        _suggestedEmail = EmailValidator.checkTypo(rawText);
      } else {
        _suggestedEmail = null;
      }

      if (_hasEmailBlurred) {
        _validateEmail();
      }
    });
  }

  void _validateEmail() {
    _emailError = EmailValidator.validate(
      _emailController.text,
      allowUsername: true,
    );
  }

  void _onPasswordFocusChange() {
    setState(() {
      if (!_passwordFocusNode.hasFocus) {
        _hasPasswordBlurred = true;
        _validatePassword();
      }
    });
  }

  void _onPasswordChanged() {
    setState(() {
      if (_hasPasswordBlurred) {
        _validatePassword();
      }
    });
  }

  void _validatePassword() {
    if (!_hasPasswordBlurred) {
      _passwordError = null;
      return;
    }
    _passwordError = PasswordValidator.validate(
      _passwordController.text,
      minLength: 6,
    );
  }

  bool get _isEmailValid {
    final text = _emailController.text.trim();
    if (text.isEmpty) return false;
    if (text.contains('@')) {
      return EmailValidator.isValid(text);
    }
    return text.length >= 3;
  }

  bool get _isPasswordValid => _passwordController.text.isNotEmpty;

  bool get _isFormValid => _isEmailValid && _isPasswordValid;

  void _resetSessionProviders() {
    if (!mounted) return;
    context.read<DeviceProvider?>()?.reset();
    context.read<OrderProvider?>()?.reset();
    context.read<AddressProvider?>()?.reset();
    unawaited(
      context.read<NotificationProvider?>()?.clearAll() ?? Future.value(),
    );
  }

  void _applyUserSession(dynamic user) {
    final profile = UserProfileService()..reset();
    UserProvider? userProv;
    if (mounted) {
      userProv = context.read<UserProvider?>();
    }
    if (user is Map) {
      if (user['fullName'] != null) {
        profile.updateName(user['fullName'].toString());
      }
      if (user['email'] != null) {
        profile.updateEmail(user['email'].toString());
      }
      if (user['phone'] != null) {
        profile.updatePhone(user['phone'].toString());
      }
      profile.updateAvatarUrl(user['avatarUrl']?.toString());
      userProv?.applyLoginUser(Map<String, dynamic>.from(user));
    }
    if (mounted) {
      unawaited(userProv?.loadProfile() ?? Future.value());
      final isStaff = userProv?.isSystemStaff ?? false;
      final isAdmin = userProv?.isAdmin ?? false;
      final isCustomer = userProv?.isCustomer ?? true;
      if (!isStaff && !isAdmin) {
        unawaited(
          context.read<DeviceProvider?>()?.loadDevices(
                includeCustomerUsage: isCustomer,
              ) ??
              Future.value(),
        );
      }
      if (!isStaff) {
        unawaited(
          context.read<OrderProvider?>()?.loadOrders() ?? Future.value(),
        );
      }
      if (isCustomer) {
        unawaited(
          context.read<AddressProvider?>()?.loadAddresses() ?? Future.value(),
        );
      }
    }
  }

  Future<void> _navigateToDashboard() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _loginSuccess = true;
    });
    FocusManager.instance.primaryFocus?.unfocus();
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const DashboardScreen()),
      (route) => false,
    );
  }

  void _navigateToSignUp({String phone = ''}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SignUpScreen(
          initialStep: 1,
          initialPhone: phone,
          initialRole: _selectedRole,
          fromLogin: true,
        ),
      ),
    );
  }

  void _handleBack() {
    if (_isLoading) {
      GoogleLoginService.cancelPending();
      setState(() => _isLoading = false);
      return;
    }
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _handleGoogleLogin() async {
    if (_isLoading) return;
    setState(() => _isLoading = true);
    try {
      final response = await _google.signIn(role: _selectedRole);
      if (!mounted || response == null) return;
      final data = response['data'] ?? response;
      final user = data['user'] ?? response['user'];
      _resetSessionProviders();
      if (!mounted) return;
      _applyUserSession(user);
      unawaited(NotificationService().syncTokenWithBackend());
      await _navigateToDashboard();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is ApiException
                  ? error.message
                  : 'Không thể đăng nhập Google. Vui lòng thử lại.',
            ),
          ),
        );
      }
    } finally {
      if (mounted && !_loginSuccess) setState(() => _isLoading = false);
    }
  }

  Future<void> _handleLogin() async {
    if (_isLoading) return;
    setState(() {
      _hasEmailBlurred = true;
      _hasPasswordBlurred = true;
      _validateEmail();
      _validatePassword();
    });
    if (!_isFormValid) return;

    FocusScope.of(context).unfocus();
    setState(() => _isLoading = true);
    try {
      final email = _emailController.text.trim();
      final password = _passwordController.text;
      final res = await AuthApiService().login(
        email: email,
        password: password,
        rememberMe: _rememberMe,
      );
      final data = res['data'] ?? res;
      final user = data['user'] ?? data;
      _resetSessionProviders();
      if (!mounted) return;
      _applyUserSession(user);
      if (mounted) {
        setState(() => _isLoading = false);
        unawaited(NotificationService().syncTokenWithBackend());
        await _navigateToDashboard();
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message),
            backgroundColor: const Color(0xFFEF4444),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Không thể kết nối đến máy chủ. Vui lòng kiểm tra kết nối mạng.',
            ),
            backgroundColor: Color(0xFFEF4444),
          ),
        );
      }
    }
  }

  Widget _fieldLabel(String label) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 7),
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
    String? errorText,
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
    errorText: errorText,
    errorMaxLines: 2,
    suffixIcon: suffixIcon,
    contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(26),
      borderSide: const BorderSide(color: _borderSoft, width: 1.1),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(26),
      borderSide: BorderSide(
        color: errorText != null ? const Color(0xFFEF4444) : _borderSoft,
        width: 1.1,
      ),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(26),
      borderSide: const BorderSide(color: _brandBlue, width: 1.6),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(26),
      borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1.2),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(26),
      borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1.6),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.paddingOf(context).top;
    final canPopRoute = Navigator.of(context).canPop();

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: PopScope(
        canPop: !_isLoading,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop && _isLoading) {
            GoogleLoginService.cancelPending();
            setState(() => _isLoading = false);
          }
        },
        child: Scaffold(
          backgroundColor: _sheetBg,
          body: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [_headerStart, _headerEnd],
              ),
            ),
            child: Column(
              children: [
                // Header Ocean Blue with enlarged cart icon & pure white wordmark
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    12,
                    topPadding + (canPopRoute ? 6 : 18),
                    12,
                    24,
                  ),
                  child: Column(
                    children: [
                      if (canPopRoute)
                        Row(
                          children: [
                            IconButton(
                              onPressed: _handleBack,
                              icon: const Icon(
                                Icons.arrow_back,
                                color: Colors.white,
                              ),
                              tooltip: 'Quay lại',
                            ),
                            const Spacer(),
                          ],
                        ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 64,
                            height: 64,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(18),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.14),
                                  blurRadius: 14,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Center(
                              child: Transform.scale(
                                scale: 1.65,
                                alignment: const Alignment(0, 0.28),
                                child: ClipRect(
                                  child: Align(
                                    alignment: Alignment.topCenter,
                                    heightFactor: 0.63,
                                    child: Image.asset(
                                      'assets/smart_order_button_logo.png',
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'SMARTORDER',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 23,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 0.8,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Đặt hàng 1 chạm · Giao siêu tốc',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.92),
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                    ],
                  ),
                ),

                // Rounded-top white/ice form sheet
                Expanded(
                  child: Container(
                    width: double.infinity,
                    decoration: const BoxDecoration(
                      color: _sheetBg,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(32),
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(32),
                      ),
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(
                          24,
                          28,
                          24,
                          MediaQuery.paddingOf(context).bottom + 24,
                        ),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              maxWidth: SampleA.formWidth,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Text(
                                  'Đăng nhập tài khoản',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w800,
                                    color: _inkDark,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                                const SizedBox(height: 16),

                                // Role selector matching Web (Khách hàng / Cửa hàng)
                                Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFE6EEF6),
                                    borderRadius: BorderRadius.circular(26),
                                    border: Border.all(
                                      color: const Color(0xFFD2E0EE),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: GestureDetector(
                                          onTap: _isLoading
                                              ? null
                                              : () {
                                                  HapticFeedback.selectionClick();
                                                  setState(() => _selectedRole = 'CUSTOMER');
                                                },
                                          child: AnimatedContainer(
                                            duration: AppMotion.fastDuration,
                                            padding: const EdgeInsets.symmetric(vertical: 10),
                                            decoration: BoxDecoration(
                                              color: _selectedRole == 'CUSTOMER'
                                                  ? _brandBlue
                                                  : Colors.transparent,
                                              borderRadius: BorderRadius.circular(22),
                                            ),
                                            child: Row(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                Icon(
                                                  LucideIcons.user,
                                                  size: 15,
                                                  color: _selectedRole == 'CUSTOMER'
                                                      ? Colors.white
                                                      : _inkMuted,
                                                ),
                                                const SizedBox(width: 6),
                                                Flexible(
                                                  child: Text(
                                                    'Khách hàng',
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 13.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: _selectedRole == 'CUSTOMER'
                                                          ? Colors.white
                                                          : _inkDark,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: GestureDetector(
                                          onTap: _isLoading
                                              ? null
                                              : () {
                                                  HapticFeedback.selectionClick();
                                                  setState(() => _selectedRole = 'STORE_OWNER');
                                                },
                                          child: AnimatedContainer(
                                            duration: AppMotion.fastDuration,
                                            padding: const EdgeInsets.symmetric(vertical: 10),
                                            decoration: BoxDecoration(
                                              color: _selectedRole == 'STORE_OWNER'
                                                  ? _brandBlue
                                                  : Colors.transparent,
                                              borderRadius: BorderRadius.circular(22),
                                            ),
                                            child: Row(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                Icon(
                                                  LucideIcons.store,
                                                  size: 15,
                                                  color: _selectedRole == 'STORE_OWNER'
                                                      ? Colors.white
                                                      : _inkMuted,
                                                ),
                                                const SizedBox(width: 6),
                                                Flexible(
                                                  child: Text(
                                                    'Cửa hàng',
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 13.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: _selectedRole == 'STORE_OWNER'
                                                          ? Colors.white
                                                          : _inkDark,
                                                    ),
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

                                // Email / Username field
                                _fieldLabel('Email hoặc tên đăng nhập'),
                                TextField(
                                  key: const ValueKey('loginIdentifier'),
                                  controller: _emailController,
                                  focusNode: _emailFocusNode,
                                  enabled: !_isLoading,
                                  keyboardType: TextInputType.emailAddress,
                                  autocorrect: false,
                                  autofillHints: const [AutofillHints.username],
                                  textInputAction: TextInputAction.next,
                                  onSubmitted: (_) =>
                                      _passwordFocusNode.requestFocus(),
                                  decoration: _pillDecoration(
                                    'Nhập email hoặc tên đăng nhập',
                                    errorText: _emailError,
                                  ),
                                ),
                                if (_suggestedEmail != null)
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: TextButton(
                                      onPressed: () =>
                                          _applySuggestion(_suggestedEmail!),
                                      child: Text(
                                        'Bạn có muốn dùng $_suggestedEmail?',
                                        style: const TextStyle(
                                          color: _brandBlue,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                const SizedBox(height: 16),

                                // Password field
                                _fieldLabel('Mật khẩu'),
                                TextField(
                                  key: const ValueKey('loginPassword'),
                                  controller: _passwordController,
                                  focusNode: _passwordFocusNode,
                                  enabled: !_isLoading,
                                  obscureText: _obscurePassword,
                                  autofillHints: const [AutofillHints.password],
                                  textInputAction: TextInputAction.done,
                                  onSubmitted: (_) => _handleLogin(),
                                  decoration: _pillDecoration(
                                    'Nhập mật khẩu',
                                    errorText: _passwordError,
                                    suffixIcon: IconButton(
                                      tooltip: _obscurePassword
                                          ? 'Hiện mật khẩu'
                                          : 'Ẩn mật khẩu',
                                      onPressed: () => setState(
                                        () => _obscurePassword =
                                            !_obscurePassword,
                                      ),
                                      icon: Icon(
                                        _obscurePassword
                                            ? Icons.visibility_off_outlined
                                            : Icons.visibility_outlined,
                                        size: 20,
                                        color: _inkMuted,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),

                                // Remember Me & Forgot Password row
                                Row(
                                  children: [
                                    SizedBox(
                                      width: 24,
                                      height: 24,
                                      child: Checkbox(
                                        value: _rememberMe,
                                        activeColor: _brandBlue,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                        ),
                                        side: const BorderSide(
                                          color: Color(0xFF94A3B8),
                                          width: 1.4,
                                        ),
                                        onChanged: _isLoading
                                            ? null
                                            : (v) => setState(
                                                () => _rememberMe = v ?? false,
                                              ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: GestureDetector(
                                        onTap: _isLoading
                                            ? null
                                            : () => setState(
                                                () => _rememberMe = !_rememberMe,
                                              ),
                                        child: const Text(
                                          'Ghi nhớ đăng nhập',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w500,
                                            color: Color(0xFF334155),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                        ),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: _isLoading
                                          ? null
                                          : () => Navigator.of(context).push(
                                              MaterialPageRoute(
                                                builder: (_) =>
                                                    const ForgotInfoScreen(),
                                              ),
                                            ),
                                      child: const Text(
                                        'Quên mật khẩu?',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: _brandBlue,
                                          decoration: TextDecoration.underline,
                                          decorationColor: _brandBlue,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 20),

                                // Primary Login Pill Button
                                TactilePress(
                                  scaleDown: _isLoading ? 1.0 : 0.97,
                                  borderRadius: BorderRadius.circular(28),
                                  child: SizedBox(
                                    height: 52,
                                    child: FilledButton(
                                      onPressed: _isLoading
                                          ? null
                                          : _handleLogin,
                                      style: FilledButton.styleFrom(
                                        backgroundColor: _brandBlue,
                                        disabledBackgroundColor: _brandBlue
                                            .withValues(alpha: 0.55),
                                        foregroundColor: Colors.white,
                                        elevation: 0,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            28,
                                          ),
                                        ),
                                      ),
                                      child: _isLoading
                                          ? const SizedBox(
                                              width: 22,
                                              height: 22,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2.4,
                                                color: Colors.white,
                                              ),
                                            )
                                          : const Text(
                                              'Đăng nhập',
                                              style: TextStyle(
                                                fontSize: 15.5,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),

                                // Divider + Google Native Login Pill
                                Row(
                                  children: [
                                    const Expanded(
                                      child: Divider(
                                        color: Color(0xFFD5DFE7),
                                        thickness: 1,
                                      ),
                                    ),
                                    const Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 12,
                                      ),
                                      child: Text(
                                        'hoặc',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: _inkMuted,
                                        ),
                                      ),
                                    ),
                                    const Expanded(
                                      child: Divider(
                                        color: Color(0xFFD5DFE7),
                                        thickness: 1,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),

                                TactilePress(
                                  scaleDown: _isLoading ? 1.0 : 0.97,
                                  borderRadius: BorderRadius.circular(28),
                                  child: SizedBox(
                                    height: 48,
                                    child: OutlinedButton(
                                      key: const ValueKey('googleLogin'),
                                      onPressed: _isLoading
                                          ? null
                                          : _handleGoogleLogin,
                                      style: OutlinedButton.styleFrom(
                                        backgroundColor: Colors.white,
                                        foregroundColor: _inkDark,
                                        side: const BorderSide(
                                          color: Color(0xFFCBD5E1),
                                          width: 1.2,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            28,
                                          ),
                                        ),
                                      ),
                                      child: const Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            Icons.account_circle_outlined,
                                            size: 20,
                                            color: _brandBlue,
                                          ),
                                          SizedBox(width: 8),
                                          Flexible(
                                            child: Text(
                                              'Tiếp tục với Google',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 14.5,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 18),

                                // Don't have an account? + Outlined Create Account Pill
                                const Text(
                                  'Chưa có tài khoản?',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: _inkMuted,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TactilePress(
                                  scaleDown: _isLoading ? 1.0 : 0.97,
                                  borderRadius: BorderRadius.circular(28),
                                  child: SizedBox(
                                    height: 48,
                                    child: OutlinedButton(
                                      onPressed: _isLoading
                                          ? null
                                          : () => _navigateToSignUp(),
                                      style: OutlinedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        foregroundColor: _brandBlue,
                                        side: const BorderSide(
                                          color: _brandBlue,
                                          width: 1.5,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            28,
                                          ),
                                        ),
                                      ),
                                      child: const Text(
                                        'Tạo tài khoản mới',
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
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
