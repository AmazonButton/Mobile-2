import 'order_updates.dart';
import 'dart:async';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../main.dart' show navigatorKey;
import '../models/notification_item.dart';
import '../screens/orders_screen.dart';
import 'api_client.dart';
import 'notifications_api_service.dart';

class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  /// Optional listener hook for in-app notification provider
  static void Function(NotificationItem item)? onNotificationReceived;

  /// Optional callback hook triggered when an order payment is confirmed in real time
  static void Function(String orderId, String? orderCode)? onPaymentConfirmed;

  static const String _prefFcmTokenKey = 'cached_fcm_token';
  static const String channelId = 'smart_order_alerts';
  static const String channelName = 'Thông báo Đơn hàng Thông minh';
  static const String channelDescription =
      'Thông báo cập nhật đơn hàng tức thì từ nút bấm IoT SmartOrder';

  final NotificationsApiService _apiService = NotificationsApiService();
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  bool _isInitialized = false;
  bool _localReady = false;
  String? _cachedToken;
  DateTime? _lastNavTime;
  final Map<String, DateTime> _recentAlertKeys = {};

  String? get cachedToken => _cachedToken;

  /// Khởi tạo hệ thống thông báo cục bộ Android (Channel + Quyền Android 13+) độc lập với Firebase
  Future<void> initializeLocal() async {
    if (_localReady) return;
    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const initSettings = InitializationSettings(android: androidInit);

      await _localNotifications.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          if (response.payload != null && response.payload!.isNotEmpty) {
            _navigateToOrderFromPayload(response.payload);
          }
        },
      );

      final androidPlatform = _localNotifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();

      if (androidPlatform != null) {
        await androidPlatform.createNotificationChannel(
          const AndroidNotificationChannel(
            channelId,
            channelName,
            description: channelDescription,
            importance: Importance.max,
            playSound: true,
            enableVibration: true,
          ),
        );
        await androidPlatform.requestNotificationsPermission();
      }
      _localReady = true;
    } catch (e) {
      debugPrint('[NotificationService] Local notification init error: $e');
    }
  }

  /// Khởi tạo toàn bộ thiết lập FCM, Notification Channel và Local Notifications
  Future<void> initialize() async {
    await initializeLocal();
    if (_isInitialized) return;

    try {
      // 1. Yêu cầu cấp quyền hiển thị thông báo (bắt buộc cho Android 13+)
      final settings = await FirebaseMessaging.instance.requestPermission(
        alert: true,
        announcement: false,
        badge: true,
        carPlay: false,
        criticalAlert: false,
        provisional: false,
        sound: true,
      );

      debugPrint(
        '[NotificationService] Notification permission status: ${settings.authorizationStatus}',
      );

      // 2. Lắng nghe thông báo khi ứng dụng đang mở (Foreground)
      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        debugPrint(
          '[NotificationService] Foreground message received: ${message.messageId}',
        );
        showLocalNotification(message);
      });

      // 5. Lắng nghe người dùng bấm vào thông báo khi app đang chạy nền (Background)
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        debugPrint(
          '[NotificationService] Notification tapped in background: ${message.data}',
        );
        handleNotificationNavigation(message.data);
      });

      // 6. Kiểm tra nếu app được mở từ trạng thái bị tắt hoàn toàn (Terminated)
      final initialMessage = await FirebaseMessaging.instance
          .getInitialMessage();
      if (initialMessage != null) {
        debugPrint(
          '[NotificationService] App launched from terminated state via notification: ${initialMessage.data}',
        );
        // Trì hoãn nhẹ để widget tree và navigatorKey hoàn tất build
        WidgetsBinding.instance.addPostFrameCallback((_) {
          handleNotificationNavigation(initialMessage.data);
        });
      }

      // 7. Lắng nghe sự kiện xoay vòng / cấp mới FCM Token từ Firebase
      FirebaseMessaging.instance.onTokenRefresh.listen((String newToken) {
        debugPrint('[NotificationService] FCM token refreshed: $newToken');
        _cachedToken = newToken;
        _saveCachedToken(newToken);
        if (ApiClient().isAuthenticated) {
          syncTokenWithBackend();
        }
      });

      // Lấy token ban đầu
      _cachedToken = await getDeviceToken();
      if (_cachedToken != null) {
        await _saveCachedToken(_cachedToken!);
        if (ApiClient().isAuthenticated) {
          unawaited(syncTokenWithBackend(overrideToken: _cachedToken));
        }
      }

      _isInitialized = true;
    } catch (e) {
      debugPrint(
        '[NotificationService] Initialization error / Mock fallback: $e',
      );
    }
  }

  /// Lấy FCM Token của thiết bị hiện tại
  Future<String?> getDeviceToken() async {
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null) {
        _cachedToken = token;
      }
      return token;
    } catch (e) {
      debugPrint('[NotificationService] Error getting FCM device token: $e');
      return _cachedToken;
    }
  }

  /// Đồng bộ FCM Token lên Backend khi người dùng đã đăng nhập
  Future<bool> syncTokenWithBackend({String? overrideToken}) async {
    try {
      final token = overrideToken ?? _cachedToken ?? await getDeviceToken();
      if (token == null || token.trim().isEmpty) {
        debugPrint('[NotificationService] No FCM token available to sync.');
        return false;
      }

      final success = await _apiService.registerFcmToken(
        token,
        deviceType: 'ANDROID',
      );

      if (success) {
        await _saveCachedToken(token);
        debugPrint(
          '[NotificationService] FCM token synced with Backend successfully.',
        );
      }
      return success;
    } catch (e) {
      debugPrint(
        '[NotificationService] Exception syncing FCM token with Backend: $e',
      );
      return false;
    }
  }

  /// Hủy đăng ký FCM Token trên Backend khi người dùng đăng xuất
  Future<bool> unregisterTokenOnLogout() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = _cachedToken ?? prefs.getString(_prefFcmTokenKey);

      if (token == null || token.trim().isEmpty) {
        return true;
      }

      final success = await _apiService.unregisterFcmToken(token);
      await prefs.remove(_prefFcmTokenKey);
      _cachedToken = null;
      debugPrint('[NotificationService] FCM token unregistered on logout.');
      return success;
    } catch (e) {
      debugPrint(
        '[NotificationService] Exception unregistering FCM token on logout: $e',
      );
      return false;
    }
  }

  /// Hiển thị thông báo cục bộ dạng Heads-Up Banner khi app đang mở
  void _invalidateOrder(Map<String, dynamic> data) {
    final type = data['type']?.toString() ?? '';
    final id = data['orderId']?.toString();
    if (type.startsWith('ORDER_') ||
        (id != null && id.isNotEmpty && id != 'null')) {
      OrderUpdates.notify(id);
    }
  }

  static AndroidNotificationDetails _buildAndroidDetails(String body) {
    return AndroidNotificationDetails(
      channelId,
      channelName,
      channelDescription: channelDescription,
      importance: Importance.max,
      priority: Priority.high,
      color: const Color(0xFF0E6BA8),
      largeIcon: const DrawableResourceAndroidBitmap('@mipmap/ic_launcher'),
      visibility: NotificationVisibility.public,
      styleInformation: BigTextStyleInformation(body),
      showWhen: true,
      playSound: true,
      enableVibration: true,
      icon: '@mipmap/ic_launcher',
    );
  }

  bool _shouldSkipDuplicate({
    String? dedupeKey,
    String? orderId,
    String? orderCode,
    String? type,
  }) {
    final now = DateTime.now();
    final scope = (type != null && type.isNotEmpty) ? type : 'EVT';
    final keys = <String>[
      if (dedupeKey != null && dedupeKey.isNotEmpty) dedupeKey,
      if (orderId != null && orderId.isNotEmpty) '$scope:oid:$orderId',
      if (orderCode != null && orderCode.isNotEmpty) '$scope:ocode:$orderCode',
    ];
    for (final k in keys) {
      final last = _recentAlertKeys[k];
      if (last != null && now.difference(last).inSeconds < 15) {
        return true;
      }
    }
    for (final k in keys) {
      _recentAlertKeys[k] = now;
    }
    while (_recentAlertKeys.length > 60) {
      _recentAlertKeys.remove(_recentAlertKeys.keys.first);
    }
    return false;
  }

  Future<void> showLocalNotification(RemoteMessage message) async {
    _invalidateOrder(message.data);
    try {
      final notification = message.notification;
      final data = message.data;

      final orderId = data['orderId']?.toString();
      final orderCode = data['orderCode']?.toString();
      final type = data['type']?.toString();
      final status = data['status']?.toString();

      final isCancelled = type == 'ORDER_CANCELLED' || status == 'CANCELLED';
      final title =
          notification?.title ??
          (isCancelled
              ? 'Đơn hàng đã hủy'
              : (type == 'ORDER_PAYMENT_CONFIRMED' || status == 'PAID'
                    ? 'Thanh toán thành công'
                    : (type == 'ORDER_CREATED'
                          ? 'Đơn hàng mới'
                          : 'Cập nhật đơn hàng')));
      final body =
          notification?.body ??
          (orderCode != null
              ? (isCancelled
                    ? 'Đơn #$orderCode đã được hủy.'
                    : (type == 'ORDER_PAYMENT_CONFIRMED' || status == 'PAID'
                          ? 'Đơn #$orderCode đã thanh toán thành công.'
                          : 'Đơn #$orderCode đã được tiếp nhận.'))
              : (isCancelled
                    ? 'Một đơn hàng của bạn vừa được hủy.'
                    : 'Bạn có thông báo mới'));

      // Kích hoạt callback xác nhận thanh toán real-time
      if (type == 'ORDER_PAYMENT_CONFIRMED' || status == 'PAID') {
        if (orderId != null && orderId.isNotEmpty) {
          onPaymentConfirmed?.call(orderId, orderCode);
        }
      }

      if (_shouldSkipDuplicate(
        dedupeKey: type != null ? '$type:${orderId ?? orderCode ?? ''}' : null,
        orderId: orderId,
        orderCode: orderCode,
        type: type ?? (isCancelled ? 'ORDER_CANCELLED' : null),
      )) {
        return;
      }

      // Lưu vào danh sách thông báo in-app
      _recordInAppNotification(
        title: title,
        body: body,
        orderId: orderId,
        orderCode: orderCode,
        type: type,
      );

      final details = NotificationDetails(android: _buildAndroidDetails(body));
      final id = (orderId ?? orderCode ?? DateTime.now().millisecondsSinceEpoch.toString())
              .hashCode
              .abs() %
          2147483647;

      await initializeLocal();
      await _localNotifications.show(
        id,
        title,
        body,
        details,
        payload: data['orderId']?.toString(),
      );
    } catch (e) {
      debugPrint('[NotificationService] Error showing local notification: $e');
    }
  }

  /// Hiển thị thông báo hệ thống Android (trạng thái + màn hình khóa) có chống trùng lặp
  Future<void> showSystemAlert({
    required String dedupeKey,
    required String title,
    required String body,
    String? orderId,
    String? orderCode,
    String? type,
  }) async {
    if (_shouldSkipDuplicate(
      dedupeKey: dedupeKey,
      orderId: orderId,
      orderCode: orderCode,
      type: type,
    )) {
      return;
    }

    await initializeLocal();
    await _recordInAppNotification(
      title: title,
      body: body,
      orderId: orderId,
      orderCode: orderCode,
      type: type,
    );

    try {
      final details = NotificationDetails(android: _buildAndroidDetails(body));
      final notifIntId = (orderId ?? orderCode ?? dedupeKey).hashCode.abs() % 2147483647;
      await _localNotifications.show(
        notifIntId,
        title,
        body,
        details,
        payload: orderId,
      );
    } catch (e) {
      debugPrint('[NotificationService] Error showing system alert: $e');
    }
  }

  /// Hiển thị thông báo cục bộ Android (Heads-Up) khi phát hiện nút bấm mất kết nối,
  /// không hoạt động kéo dài, pin yếu hoặc báo sự cố phần cứng.
  Future<void> showDeviceHealthNotification({
    required String id,
    required String title,
    required String body,
    String? deviceId,
    String type = 'DEVICE_INACTIVE',
  }) async {
    if (!_isInitialized) return;
    try {
      const androidDetails = AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: channelDescription,
        importance: Importance.max,
        priority: Priority.high,
        showWhen: true,
        playSound: true,
        enableVibration: true,
        icon: '@mipmap/ic_launcher',
      );
      const details = NotificationDetails(android: androidDetails);
      final notifIntId = id.hashCode.abs() % 2147483647;
      await _localNotifications.show(
        notifIntId,
        title,
        body,
        details,
        payload: deviceId != null ? 'device:$deviceId' : null,
      );
    } catch (e) {
      debugPrint('[NotificationService] Device health local alert skipped: $e');
    }
  }

  /// Ghi nhận thông báo in-app vào provider và SharedPreferences
  Future<void> _recordInAppNotification({
    required String title,
    required String body,
    String? orderId,
    String? orderCode,
    String? type,
  }) async {
    try {
      final item = NotificationItem(
        id: 'notif_${DateTime.now().millisecondsSinceEpoch}',
        title: title,
        body: body,
        createdAt: DateTime.now(),
        isRead: false,
        type: type ?? 'ORDER_CREATED',
        orderId: orderId,
        orderCode: orderCode,
      );

      // Nếu có NotificationProvider đang lắng nghe, để provider cập nhật & lưu 1 lần duy nhất
      if (onNotificationReceived != null) {
        onNotificationReceived!.call(item);
        return;
      }

      // Fallback lưu trực tiếp vào local storage khi app đang ở background/chưa gắn provider
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('cached_user_notifications');
      List<NotificationItem> list = raw != null && raw.isNotEmpty
          ? NotificationItem.decodeList(raw)
          : [];

      final isDup = list.any(
        (n) =>
            (item.orderCode != null &&
                n.orderCode == item.orderCode &&
                n.type == item.type) ||
            n.id == item.id,
      );
      if (!isDup) {
        list.insert(0, item);
        if (list.length > 50) list = list.sublist(0, 50);
        await prefs.setString(
          'cached_user_notifications',
          NotificationItem.encodeList(list),
        );
      }
    } catch (e) {
      debugPrint(
        '[NotificationService] Error recording in-app notification: $e',
      );
    }
  }

  /// Điều hướng người dùng đến màn hình danh sách đơn hàng khi bấm vào thông báo
  void handleNotificationNavigation(Map<String, dynamic> data) {
    _invalidateOrder(data);
    try {
      final now = DateTime.now();
      if (_lastNavTime != null &&
          now.difference(_lastNavTime!) < const Duration(milliseconds: 700)) {
        debugPrint(
          '[NotificationService] Duplicate navigation ignored by debounce.',
        );
        return;
      }
      _lastNavTime = now;

      final type = data['type']?.toString();
      final orderId = data['orderId']?.toString();

      debugPrint(
        '[NotificationService] Routing notification: type=$type, orderId=$orderId',
      );

      final isOrderEvent =
          type == 'ORDER_CREATED' ||
          type == 'ORDER_STATUS_CHANGED' ||
          (orderId != null && orderId.trim().isNotEmpty && orderId != 'null');

      if (isOrderEvent) {
        navigatorKey.currentState?.push(
          MaterialPageRoute(
            builder: (_) => OrdersScreen(initialOrderId: orderId),
          ),
        );
      }
    } catch (e) {
      debugPrint(
        '[NotificationService] Error navigating from notification: $e',
      );
    }
  }

  @visibleForTesting
  void resetDebounceForTesting() {
    _lastNavTime = null;
  }

  void _navigateToOrderFromPayload(String? payload) {
    if (payload == null || payload.trim().isEmpty || payload == 'null') return;
    if (payload.startsWith('device:')) return;
    handleNotificationNavigation({'orderId': payload});
  }

  Future<void> _saveCachedToken(String token) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefFcmTokenKey, token);
    } catch (_) {}
  }
}
