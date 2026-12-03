import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:provider/provider.dart';
import '../providers/address_provider.dart';
import '../providers/device_provider.dart';
import '../providers/notification_provider.dart';
import '../providers/order_provider.dart';
import '../providers/user_provider.dart';
import '../services/api_client.dart';
import '../services/auth_api_service.dart';
import '../services/notification_service.dart';
import '../services/phone_auth_service.dart';
import 'dashboard_screen.dart';
import 'login_screen.dart';
import 'signup/widgets/widgets.dart';

/// Màn hình Đăng ký bằng Email & Onboarding thiết bị Smart Order Button (đồng bộ theo Web).
class SignUpScreen extends StatefulWidget {
  final int initialStep;
  final PhoneAuthService? phoneAuthService;
  final AuthApiService? authApiService;
  final String initialPhone;
  final String initialRole;
  final bool pairAfterRegister;
  final bool fromLogin;

  const SignUpScreen({
    super.key,
    this.initialStep = 0,
    this.phoneAuthService,
    this.authApiService,
    this.initialPhone = '',
    this.initialRole = 'CUSTOMER',
    this.pairAfterRegister = false,
    this.fromLogin = false,
  });

  @override
  State<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends State<SignUpScreen> {
  late final PageController _pageController;
  late int _currentStep;

  final GlobalKey<StepBlePairingViewState> _bleStepKey =
      GlobalKey<StepBlePairingViewState>();
  final GlobalKey<StepWifiSetupViewState> _wifiStepKey =
      GlobalKey<StepWifiSetupViewState>();

  String _confirmedFullName = '';
  String _confirmedEmail = '';
  String _pairedDeviceId = '';
  String _pairedDeviceName = 'Nút bấm SmartOrder';
  BluetoothDevice? _pairedBleDevice;
  String? _provisioningSessionId;
  String _configuredWifiSsid = 'Wi-Fi 2.4GHz';
  bool _registering = false;
  bool _registered = false;

  @override
  void initState() {
    super.initState();
    _currentStep = widget.initialStep;
    _pageController = PageController(initialPage: _currentStep);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goToStep(int step) {
    FocusScope.of(context).unfocus();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (!reduceMotion) HapticFeedback.lightImpact();
    setState(() => _currentStep = step);
    if (reduceMotion) {
      _pageController.jumpToPage(step);
      return;
    }
    _pageController.animateToPage(
      step,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _handleBack() {
    if (_registering) return;
    HapticFeedback.lightImpact();
    if (_currentStep == 1 && widget.initialStep == 1) {
      Navigator.of(context).pop();
      return;
    }
    if (_currentStep == 0) {
      Navigator.of(context).pop();
      return;
    }

    if (_currentStep == 3 &&
        (_bleStepKey.currentState?.handleBack() ?? false)) {
      return;
    }

    if (_currentStep == 4 &&
        (_wifiStepKey.currentState?.handleBack() ?? false)) {
      return;
    }

    if (_currentStep == 3 && _registered) {
      _goToStep(0);
    } else {
      _goToStep(_currentStep - 1);
    }
  }

  Future<void> _handleEmailRegister({
    required String fullName,
    required String username,
    required String email,
    required String password,
    String? phone,
    String role = 'CUSTOMER',
    String? storeName,
    String? address,
  }) async {
    if (_registering || _registered) return;
    setState(() => _registering = true);
    final auth = widget.authApiService ?? AuthApiService();
    try {
      final regRes = await auth.register(
        fullName: fullName,
        username: username,
        email: email,
        password: password,
        phone: phone,
        role: role,
        storeName: storeName,
        address: address,
      );
      Map<String, dynamic> activeRes = regRes;
      if (!ApiClient().isAuthenticated) {
        activeRes = await auth.login(
          email: email,
          password: password,
          rememberMe: true,
        );
      }

      if (!mounted) return;
      final data = activeRes['data'] ?? activeRes;
      final user = data is Map ? (data['user'] ?? activeRes['user']) : null;

      final deviceProv = context.read<DeviceProvider?>();
      final orderProv = context.read<OrderProvider?>();
      final addrProv = context.read<AddressProvider?>();
      final userProv = context.read<UserProvider?>();
      deviceProv?.reset();
      orderProv?.reset();
      addrProv?.reset();
      unawaited(context.read<NotificationProvider?>()?.clearAll() ?? Future.value());
      if (user is Map<String, dynamic>) {
        userProv?.applyLoginUser(user);
      } else if (user is Map) {
        userProv?.applyLoginUser(
          Map<String, dynamic>.from(user),
        );
      } else {
        unawaited(userProv?.loadProfile() ?? Future.value());
      }
      unawaited(NotificationService().syncTokenWithBackend());
      // Nạp trước dữ liệu song song ngay khi đăng ký xong để vào thẳng Trang chủ mượt tức thì
      unawaited(deviceProv?.loadDevices() ?? Future.value());
      unawaited(orderProv?.loadOrders() ?? Future.value());
      unawaited(addrProv?.loadAddresses() ?? Future.value());

      setState(() {
        _confirmedFullName = fullName;
        _confirmedEmail = email;
        _registered = true;
      });
      if (widget.pairAfterRegister) {
        _goToStep(3);
      } else {
        _finishAndGoToApp();
      }
    } catch (error) {
      if (!mounted) return;
      final msg = error is ApiException
          ? error.message
          : error.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: SignupTheme.figmaDanger,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _registering = false);
      }
    }
  }

  void _finishAndGoToApp() {
    HapticFeedback.heavyImpact();
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const DashboardScreen()),
      (route) => false,
    );
  }

  void _goBackToLogin() {
    if (_registering) return;
    if (widget.fromLogin && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isSplitSignupForm = _currentStep == 1;
    final topPadding = MediaQuery.paddingOf(context).top;

    final pageView = PageView(
      controller: _pageController,
      physics: const NeverScrollableScrollPhysics(),
      children: [
        // Step 0: Welcome
        StepWelcomeView(
          onStart: () => _goToStep(_registered ? 3 : 1),
          onLogin: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const LoginScreen()),
          ),
        ),

        // Step 1: Email Registration (split blue-header card form)
        StepEmailRegisterForm(
          initialFullName: _confirmedFullName,
          initialEmail: _confirmedEmail,
          initialPhone: widget.initialPhone,
          initialRole: widget.initialRole,
          isLoading: _registering,
          onBackToLogin: _goBackToLogin,
          onSubmit: _handleEmailRegister,
        ),

        // Step 2: Reserved (skipped — email registration logs in directly)
        const SizedBox.shrink(),

        // Step 3: BLE Discovery & Pairing
        StepBlePairingView(
          key: _bleStepKey,
          onDevicePaired: ({
            required String deviceId,
            required String deviceName,
            BluetoothDevice? bleDevice,
            String? sessionId,
          }) {
            setState(() {
              _pairedDeviceId = deviceId;
              _pairedDeviceName = deviceName;
              _pairedBleDevice = bleDevice;
              _provisioningSessionId = sessionId;
            });
          },
          onPairingComplete: () => _goToStep(4),
          onSkip: _finishAndGoToApp,
        ),

        // Step 4: WiFi Setup
        StepWifiSetupView(
          key: _wifiStepKey,
          deviceId: _pairedDeviceId,
          selectedDeviceName: _pairedDeviceName,
          bleDevice: _pairedBleDevice,
          sessionId: _provisioningSessionId,
          onWifiProvisioned: (ssid) {
            setState(() => _configuredWifiSsid = ssid);
          },
          onWifiConnected: () => _goToStep(5),
          onSkip: _finishAndGoToApp,
        ),

        // Step 5: Success & Completion
        StepSuccessView(
          fullName: _confirmedFullName,
          deviceName: _pairedDeviceName,
          wifiSsid: _configuredWifiSsid,
          onFinish: _finishAndGoToApp,
          onAddAnotherDevice: () => _goToStep(3),
        ),
      ],
    );

    return PopScope(
      canPop:
          !_registering &&
          (_currentStep == 0 || (_currentStep == 1 && widget.initialStep == 1)),
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _handleBack();
      },
      child: isSplitSignupForm
          ? AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle.light,
              child: Scaffold(
                backgroundColor: const Color(0xFFF2F6FA),
                body: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF1D7EC2), Color(0xFF0A4F7D)],
                    ),
                  ),
                  child: Column(
                    children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(8, topPadding + 6, 8, 12),
                        child: Row(
                          children: [
                            IconButton(
                              onPressed: _handleBack,
                              icon: const Icon(
                                Icons.arrow_back,
                                color: Colors.white,
                              ),
                              tooltip: 'Quay lại',
                            ),
                            const Expanded(
                              child: Text(
                                'Đăng ký',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 48),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Container(
                          width: double.infinity,
                          decoration: const BoxDecoration(
                            color: Color(0xFFF2F6FA),
                            borderRadius: BorderRadius.vertical(
                              top: Radius.circular(32),
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(32),
                            ),
                            child: pageView,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          : Scaffold(
              backgroundColor: SignupTheme.figmaBg,
              body: SafeArea(
                child: Column(
                  children: [
                    SignupTopStepper(
                      currentStep: _currentStep,
                      onBack: _handleBack,
                      onHelp: () => showSignupHelpBottomSheet(context),
                    ),
                    Expanded(child: pageView),
                  ],
                ),
              ),
            ),
    );
  }
}
