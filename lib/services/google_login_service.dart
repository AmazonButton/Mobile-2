import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:url_launcher/url_launcher.dart';
import 'auth_api_service.dart';
import 'api_client.dart';

class GoogleLoginService {
  GoogleLoginService({
    Future<String?> Function()? acquireIdToken,
    AuthApiService? auth,
  }) : _acquire = acquireIdToken ?? _acquireWithFallback,
       _auth = auth ?? AuthApiService();

  static const MethodChannel _deepLinkChannel = MethodChannel('smartorder/deep_link');
  static const String _webOAuthBridgeUrl =
      'https://smart-order-button.vercel.app/login?mobile_redirect=smartorder://auth/google';

  static Completer<String?>? _activeWebCompleter;

  static void cancelPending() {
    final c = _activeWebCompleter;
    if (c != null && !c.isCompleted) {
      c.complete(null);
    }
    _activeWebCompleter = null;
  }

  final Future<String?> Function() _acquire;
  final AuthApiService _auth;
  static Future<void>? _initialization;
  bool _busy = false;

  static Future<String?> _acquireWithFallback() async {
    try {
      return await _nativeToken();
    } on ApiException catch (e) {
      if (e.errorCode == 'GOOGLE_OAUTH_FALLBACK_REQUIRED' &&
          !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android) {
        return await _webOAuthFallbackToken();
      }
      rethrow;
    }
  }

  static Future<String?> _nativeToken() async {
    if (kIsWeb ||
        !{
          TargetPlatform.android,
          TargetPlatform.iOS,
          TargetPlatform.macOS,
        }.contains(defaultTargetPlatform)) {
      throw ApiException(
        message: 'Vui lòng dùng ứng dụng Android hoặc iOS để đăng nhập Google.',
        statusCode: 0,
      );
    }
    const serverId = String.fromEnvironment(
      'GOOGLE_SERVER_CLIENT_ID',
      defaultValue:
          '67392214821-q1pkquskn9qk4muoinbfe10pckhsqnp0.apps.googleusercontent.com',
    );
    const clientId = String.fromEnvironment('GOOGLE_CLIENT_ID');
    final signIn = GoogleSignIn.instance;
    try {
      _initialization ??= signIn.initialize(
        serverClientId: serverId.isEmpty ? null : serverId,
        clientId: clientId.isEmpty ? null : clientId,
      );
      await _initialization;
      if (!signIn.supportsAuthenticate()) {
        throw ApiException(
          message: 'Thiết bị chưa hỗ trợ đăng nhập Google.',
          statusCode: 0,
          errorCode: 'GOOGLE_OAUTH_FALLBACK_REQUIRED',
        );
      }
      final account = await signIn.authenticate();
      return account.authentication.idToken;
    } on GoogleSignInException catch (error) {
      if (error.code == GoogleSignInExceptionCode.canceled) return null;
      if (error.code == GoogleSignInExceptionCode.clientConfigurationError ||
          error.code == GoogleSignInExceptionCode.providerConfigurationError ||
          error.code == GoogleSignInExceptionCode.uiUnavailable) {
        throw ApiException(
          message:
              'Đăng nhập Google chưa được cấu hình OAuth (thiếu Web Client ID / SHA-1 trên Firebase).',
          statusCode: 0,
          errorCode: 'GOOGLE_OAUTH_FALLBACK_REQUIRED',
        );
      }
      throw ApiException(
        message:
            'Không thể đăng nhập Google (${error.code.name}). Vui lòng thử lại hoặc dùng email.',
        statusCode: 0,
      );
    } on PlatformException {
      throw ApiException(
        message: 'Đăng nhập Google chưa sẵn sàng trên thiết bị này.',
        statusCode: 0,
        errorCode: 'GOOGLE_OAUTH_FALLBACK_REQUIRED',
      );
    }
  }

  static Future<String?> _webOAuthFallbackToken() async {
    final completer = Completer<String?>();
    _activeWebCompleter = completer;

    void handleUri(String rawLink) {
      if (completer.isCompleted) return;
      final uri = Uri.tryParse(rawLink);
      if (uri == null || uri.scheme != 'smartorder' || uri.host != 'auth') return;
      final err = uri.queryParameters['error'];
      if (err != null && err.isNotEmpty) {
        completer.completeError(ApiException(message: err, statusCode: 0));
        return;
      }
      final token = uri.queryParameters['token']?.trim();
      completer.complete((token != null && token.isNotEmpty) ? token : null);
    }

    final lifecycleObserver = _ResumeCancelObserver(() {
      Future<void>.delayed(const Duration(milliseconds: 1500), () {
        if (!completer.isCompleted) {
          completer.complete(null);
        }
      });
    });

    WidgetsBinding.instance.addObserver(lifecycleObserver);
    _deepLinkChannel.setMethodCallHandler((call) async {
      if (call.method == 'onDeepLink' && call.arguments is String) {
        handleUri(call.arguments as String);
      }
    });

    try {
      final launched = await launchUrl(
        Uri.parse(_webOAuthBridgeUrl),
        mode: LaunchMode.inAppBrowserView,
      );
      if (!launched) {
        throw ApiException(
          message: 'Không mở được giao diện đăng nhập Google.',
          statusCode: 0,
        );
      }
      return await completer.future.timeout(
        const Duration(seconds: 120),
        onTimeout: () => null,
      );
    } finally {
      WidgetsBinding.instance.removeObserver(lifecycleObserver);
      _deepLinkChannel.setMethodCallHandler(null);
      if (_activeWebCompleter == completer) {
        _activeWebCompleter = null;
      }
    }
  }

  Future<Map<String, dynamic>?> signIn({String? role}) async {
    if (_busy) return null;
    _busy = true;
    try {
      final token = await _acquire();
      if (token == null) return null;
      if (token.trim().isEmpty) {
        throw ApiException(
          message: 'Không nhận được xác thực từ Google.',
          statusCode: 0,
        );
      }
      return await _auth.googleLogin(token, role: role);
    } finally {
      _busy = false;
    }
  }
}

class _ResumeCancelObserver with WidgetsBindingObserver {
  _ResumeCancelObserver(this.onResumed);
  final VoidCallback onResumed;
  bool _sawPause = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _sawPause = true;
    } else if (state == AppLifecycleState.resumed && _sawPause) {
      onResumed();
    }
  }
}
