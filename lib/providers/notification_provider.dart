import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/device_model.dart';
import '../models/notification_item.dart';
import '../models/order_model.dart';
import '../services/api_client.dart';
import '../services/notification_service.dart';
import '../services/notifications_api_service.dart';
import '../services/order_updates.dart';
import '../services/socket_service.dart';
import 'device_provider.dart';
import 'order_provider.dart';

/// Provider for managing in-app notifications, badge count, and persistence.
class NotificationProvider extends ChangeNotifier {
  static const String _storageKey = 'cached_user_notifications';
  static final RegExp _serverIdPattern = RegExp(r'^\d+$');
  static const Set<String> _localManagedTypes = {
    'OUT_OF_STOCK',
    'LOW_STOCK',
    'DEVICE_OFFLINE',
    'DEVICE_INACTIVE',
    'LOW_BATTERY',
    'DEVICE_FAULT_ALERT',
  };

  final NotificationsApiService _apiService;
  List<NotificationItem> _notifications = [];
  final Set<String> _pushedDeviceHeadsUpIds = {};
  final Set<String> _shownPopupIds = {};
  NotificationItem? _pendingPopup;
  bool _isLoading = false;

  NotificationItem? get pendingPopup => _pendingPopup;

  void clearPendingPopup() {
    if (_pendingPopup == null) return;
    _pendingPopup = null;
    if (!_disposed) notifyListeners();
  }

  static const Set<String> _urgentPopupTypes = {
    'LOW_BATTERY',
    'DEVICE_FAULT_ALERT',
    'RETURN_REQUEST_APPROVED',
    'RETURN_DROPOFF_REQUIRED',
    'RETURN_RECEIPT_CONFIRMED',
    'DEPOSIT_REFUNDED',
    'WARRANTY_TICKET_CREATED',
    'WARRANTY_TICKET_UPDATED',
    'ORDER_CREATION_FAILED',
  };

  void _queuePopupIfUrgent(NotificationItem item) {
    if (_shownPopupIds.contains(item.id)) return;
    if (!_urgentPopupTypes.contains(item.type)) return;
    _shownPopupIds.add(item.id);
    _pendingPopup = item;
  }
  Future<void>? _inFlightRefresh;
  StreamSubscription<SocketEvent>? _socketSub;
  StreamSubscription<void>? _sessionEndSub;
  Timer? _socketDebounce;
  bool _disposed = false;

  NotificationProvider({NotificationsApiService? apiService})
      : _apiService = apiService ?? NotificationsApiService() {
    _initHooks();
    loadNotifications();
  }

  void _initHooks() {
    NotificationService.onNotificationReceived = (item) {
      addNotification(item);
    };

    OrderProvider.onOrderCreated = (order) {
      addNotification(NotificationItem(
        id: 'order_${order.id}_${DateTime.now().millisecondsSinceEpoch}',
        title: 'Đơn hàng đặt thành công',
        body: 'Đơn hàng ${order.orderCode} (${order.product}) của bạn đã được hệ thống tiếp nhận.',
        createdAt: order.createdAt ?? DateTime.now(),
        type: 'ORDER_CREATED',
        orderId: order.id,
        orderCode: order.orderCode,
      ));
    };

    OrderProvider.onOrderCancelled = (order, reason) {
      addNotification(NotificationItem(
        id: 'cancel_${order.id}_${DateTime.now().millisecondsSinceEpoch}',
        title: 'Đã hủy đơn hàng',
        body: 'Đơn hàng ${order.orderCode} (${order.product}) đã được hủy${reason != null ? ': $reason' : '.'}',
        createdAt: DateTime.now(),
        type: 'ORDER_STATUS_CHANGED',
        orderId: order.id,
        orderCode: order.orderCode,
      ));
    };

    OrderProvider.onOrderPaid = (orderId, order) {
      addNotification(NotificationItem(
        id: 'paid_${order.id}_${DateTime.now().millisecondsSinceEpoch}',
        title: 'Thanh toán thành công (PayOS)',
        body: 'Đơn hàng ${order.orderCode} (${order.product}) đã được thanh toán thành công qua PayOS.',
        createdAt: DateTime.now(),
        type: 'ORDER_PAYMENT_CONFIRMED',
        orderId: order.id,
        orderCode: order.orderCode,
      ));
    };

    OrderProvider.onOrdersLoaded = (orders) {
      syncOrders(orders);
    };

    DeviceProvider.onDevicesHealthChanged = (devices) {
      if (!_disposed) {
        unawaited(syncDeviceHealthAlerts(devices));
      }
    };

    DeviceProvider.onDeviceFaultAlert = (payload) {
      if (!_disposed) {
        unawaited(handleRealtimeDeviceFault(payload));
      }
    };

    _socketSub = SocketService.instance.notificationTriggerEvents.listen((evt) {
      if (evt.name == 'ORDER_CREATION_FAILED') {
        final data = evt.payload;
        final errorCode = (data['errorCode'] ?? data['code'] ?? 'ORDER_CREATION_FAILED')
            .toString()
            .toUpperCase();
        final deviceId = (data['deviceId'] ?? data['id'] ?? '').toString().trim();
        final label = (data['buttonName'] ?? data['customName'] ?? deviceId).toString().trim();
        final title = errorCode == 'DELIVERY_ADDRESS_REQUIRED'
            ? 'Thiếu địa chỉ giao hàng${label.isNotEmpty ? ': $label' : ''}'
            : errorCode == 'ADDRESS_OUTSIDE_DELIVERY_AREA'
                ? 'Ngoài phạm vi giao hàng 5 km${label.isNotEmpty ? ': $label' : ''}'
                : 'Đặt hàng qua nút thất bại${label.isNotEmpty ? ': $label' : ''}';
        final msg = (data['message'] ?? '').toString().trim().isNotEmpty
            ? data['message'].toString().trim()
            : 'Khách hàng chưa thiết lập địa chỉ giao hàng mặc định cho nút bấm.';
        unawaited(addNotification(NotificationItem(
          id: 'order_fail_${deviceId.isEmpty ? 'btn' : deviceId}_${errorCode}_${DateTime.now().millisecondsSinceEpoch}',
          type: 'ORDER_CREATION_FAILED',
          title: title,
          body: msg,
          createdAt: DateTime.now(),
          deviceId: deviceId.isEmpty ? null : deviceId,
        )));
      }
      _socketDebounce?.cancel();
      _socketDebounce = Timer(const Duration(milliseconds: 500), () {
        if (!_disposed && ApiClient().isAuthenticated) {
          refreshFromServer();
        }
      });
    });

    _sessionEndSub = OrderUpdates.sessionEnds.listen((_) {
      _socketDebounce?.cancel();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _socketDebounce?.cancel();
    _socketSub?.cancel();
    _sessionEndSub?.cancel();
    super.dispose();
  }

  List<NotificationItem> get notifications => List.unmodifiable(_notifications);
  bool get isLoading => _isLoading;
  int get unreadCount => _notifications.where((n) => !n.isRead).length;
  bool get hasUnread => unreadCount > 0;

  /// Loads persisted notifications from local SharedPreferences.
  Future<void> loadNotifications() async {
    _isLoading = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        _notifications = NotificationItem.decodeList(raw);
      }
    } catch (e) {
      debugPrint('[NotificationProvider] Error loading notifications: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Đồng bộ trực tiếp danh sách thông báo thực từ Backend (GET /notifications).
  Future<void> refreshFromServer({int pageSize = 30}) {
    if (_inFlightRefresh != null) return _inFlightRefresh!;
    final future = _refreshFromServerImpl(pageSize: pageSize);
    _inFlightRefresh = future;
    future.whenComplete(() {
      if (identical(_inFlightRefresh, future)) {
        _inFlightRefresh = null;
      }
    });
    return future;
  }

  Future<void> _refreshFromServerImpl({int pageSize = 30}) async {
    if (!ApiClient().isAuthenticated) {
      await loadNotifications();
      return;
    }
    _isLoading = true;
    notifyListeners();
    try {
      final res = await _apiService.getNotifications(
        page: 1,
        pageSize: pageSize,
      );
      final serverItems = res.items;
      for (final item in serverItems) {
        if (!item.isRead) {
          _queuePopupIfUrgent(item);
        }
      }
      // Giữ lại các cảnh báo kho & sức khỏe nút bấm cục bộ chưa hết hiệu lực, ưu tiên nguồn server cho lịch sử đơn
      final localOnly = _notifications
          .where((n) => _localManagedTypes.contains(n.type))
          .toList();
      final merged = <NotificationItem>[...serverItems];
      for (final local in localOnly) {
        if (!merged.any((m) => m.id == local.id)) {
          merged.add(local);
        }
      }
      merged.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      _notifications = merged.length > 50 ? merged.sublist(0, 50) : merged;
      await _saveToStorage();
    } catch (e) {
      debugPrint('[NotificationProvider] refreshFromServer fallback to cache: $e');
      if (_notifications.isEmpty) {
        await loadNotifications();
        return;
      }
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Saves current notification list to local SharedPreferences.
  Future<void> _saveToStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = NotificationItem.encodeList(_notifications);
      await prefs.setString(_storageKey, raw);
    } catch (e) {
      debugPrint('[NotificationProvider] Error saving notifications: $e');
    }
  }

  /// Adds a new notification with deduplication (by id or orderCode+type within 15s).
  Future<void> addNotification(NotificationItem item) async {
    final now = DateTime.now();

    // Check for duplicate by ID
    final duplicateIndex = _notifications.indexWhere((n) => n.id == item.id);
    if (duplicateIndex != -1) return;

    // Check for duplicate by orderCode + type within 15s
    if (item.orderCode != null && item.orderCode!.isNotEmpty) {
      final isRecentDuplicate = _notifications.any((n) =>
          n.orderCode == item.orderCode &&
          n.type == item.type &&
          now.difference(n.createdAt).inSeconds.abs() < 15);
      if (isRecentDuplicate) return;
    }

    _notifications.insert(0, item);

    // Keep max 50 items to avoid bloating local storage
    if (_notifications.length > 50) {
      _notifications = _notifications.sublist(0, 50);
    }

    notifyListeners();
    await _saveToStorage();
  }

  /// Marks a specific notification as read (optimistic + BE sync for server IDs).
  Future<void> markAsRead(String id) async {
    final index = _notifications.indexWhere((n) => n.id == id);
    if (index != -1 && !_notifications[index].isRead) {
      _notifications[index] = _notifications[index].copyWith(isRead: true);
      notifyListeners();
      await _saveToStorage();
    }
    if (_serverIdPattern.hasMatch(id) && ApiClient().isAuthenticated) {
      await _apiService.markAsRead(id);
    }
  }

  /// Marks all notifications as read (optimistic + BE sync).
  Future<void> markAllAsRead() async {
    bool hasChanges = false;
    for (int i = 0; i < _notifications.length; i++) {
      if (!_notifications[i].isRead) {
        _notifications[i] = _notifications[i].copyWith(isRead: true);
        hasChanges = true;
      }
    }
    if (hasChanges) {
      notifyListeners();
      await _saveToStorage();
    }
    if (ApiClient().isAuthenticated) {
      await _apiService.markAllAsRead();
    }
  }

  /// Deletes a specific notification.
  Future<void> deleteNotification(String id) async {
    final beforeCount = _notifications.length;
    _notifications.removeWhere((n) => n.id == id);
    if (_notifications.length != beforeCount) {
      notifyListeners();
      await _saveToStorage();
    }
  }

  /// Clears all notifications (in memory and persisted storage).
  Future<void> clearAll() async {
    _notifications.clear();
    notifyListeners();
    await _saveToStorage();
  }

  /// Đồng bộ cảnh báo Hết hàng (OUT_OF_STOCK) & Sắp hết hàng (LOW_STOCK) cho Chủ cửa hàng
  Future<void> syncInventoryAlerts(List<Map<String, dynamic>> products) async {
    if (products.isEmpty) return;

    bool changed = false;
    final activeStockAlertIds = <String>{};

    for (final p in products) {
      final inv = p['inventory'];
      final onHand = int.tryParse(
            ((inv is Map ? inv['quantityOnHand'] : null) ??
                    p['stockQuantity'] ??
                    p['stock'] ??
                    0)
                .toString(),
          ) ??
          0;
      final reserved = int.tryParse(
            ((inv is Map
                        ? (inv['reservedQuantity'] ?? inv['quantityReserved'])
                        : null) ??
                    p['reservedQuantity'] ??
                    p['reservedStock'] ??
                    0)
                .toString(),
          ) ??
          0;
      final available = (onHand - reserved) < 0 ? 0 : (onHand - reserved);
      final minAlert = int.tryParse(
            ((inv is Map ? inv['minStockAlert'] : null) ??
                    p['minStockAlert'] ??
                    p['lowStockThreshold'] ??
                    5)
                .toString(),
          ) ??
          5;
      final pId = (p['productId'] ?? p['id'] ?? p['sku'] ?? '').toString();
      final pName = (p['name'] ?? p['productName'] ?? 'Sản phẩm').toString();
      if (pId.isEmpty) continue;

      if (available <= 0) {
        final id = 'stock_out_$pId';
        activeStockAlertIds.add(id);
        if (!_notifications.any((n) => n.id == id)) {
          _notifications.insert(
            0,
            NotificationItem(
              id: id,
              title: 'Hết hàng: $pName',
              body:
                  'Sản phẩm "$pName" đã hết hàng (0) trong kho. Vui lòng nhập thêm để khách có thể đặt hàng.',
              createdAt: DateTime.now(),
              type: 'OUT_OF_STOCK',
              isRead: false,
            ),
          );
          changed = true;
        }
      } else if (available <= minAlert) {
        final id = 'stock_low_${pId}_$available';
        activeStockAlertIds.add(id);
        if (!_notifications.any((n) => n.id == id)) {
          _notifications.insert(
            0,
            NotificationItem(
              id: id,
              title: 'Sắp hết hàng: $pName',
              body:
                  'Tồn kho "$pName" chỉ còn $available (ngưỡng cảnh báo $minAlert). Nên nhập thêm sớm.',
              createdAt: DateTime.now(),
              type: 'LOW_STOCK',
              isRead: false,
            ),
          );
          changed = true;
        }
      }
    }

    // Remove resolved stock alerts once restocked
    final beforeLen = _notifications.length;
    _notifications.removeWhere(
      (n) =>
          (n.type == 'OUT_OF_STOCK' || n.type == 'LOW_STOCK') &&
          !activeStockAlertIds.contains(n.id),
    );
    if (_notifications.length != beforeLen) changed = true;

    if (changed) {
      if (_notifications.length > 50) {
        _notifications = _notifications.sublist(0, 50);
      }
      notifyListeners();
      await _saveToStorage();
    }
  }

  /// Giám sát tình trạng hoạt động của nút bấm IoT đã ghép nối:
  /// - Mất tín hiệu trực tuyến quá 2 phút hoặc trạng thái OFFLINE -> DEVICE_OFFLINE
  /// - Không phát sinh hoạt động quá 24 giờ -> DEVICE_INACTIVE
  /// - Pin yếu <= 20% -> LOW_BATTERY
  /// Tự động gỡ cảnh báo khi nút hoạt động trở lại hoặc pin đã được sạc/thay.
  Future<void> syncDeviceHealthAlerts(
    List<DeviceModel> devices, {
    DateTime? now,
  }) async {
    final checkTime = now ?? DateTime.now();
    bool changed = false;
    final activeDeviceAlertIds = <String>{};

    bool upsertLocalAlert({
      required String id,
      required String title,
      required String body,
      required String type,
      required String deviceId,
    }) {
      activeDeviceAlertIds.add(id);
      final existingIdx = _notifications.indexWhere((n) => n.id == id);
      if (existingIdx == -1) {
        final localItem = NotificationItem(
          id: id,
          title: title,
          body: body,
          createdAt: checkTime,
          type: type,
          deviceId: deviceId,
          isRead: false,
        );
        _notifications.insert(0, localItem);
        if (_pushedDeviceHeadsUpIds.add(id)) {
          _queuePopupIfUrgent(localItem);
          unawaited(
            NotificationService().showDeviceHealthNotification(
              id: id,
              title: title,
              body: body,
              deviceId: deviceId,
              type: type,
            ),
          );
        }
        return true;
      } else {
        final existing = _notifications[existingIdx];
        if (existing.body != body || existing.title != title) {
          _notifications[existingIdx] = existing.copyWith(
            title: title,
            body: body,
          );
          return true;
        }
        return false;
      }
    }

    for (final d in devices) {
      if (!d.isHardwarePaired || d.orderRestriction != null) continue;

      if (d.isHeartbeatStale(checkTime) || d.isOffline) {
        final summary = d.inactivitySummary(checkTime) ?? 'Mất kết nối Wi-Fi';
        if (upsertLocalAlert(
          id: 'dev_offline_${d.id}',
          title: 'Mất tín hiệu nút: ${d.name}',
          body:
              'Nút "${d.name}" (${d.id}) ${summary.toLowerCase()} (quá ngưỡng 2 phút). Vui lòng kiểm tra nguồn pin hoặc Wi-Fi 2.4GHz.',
          type: 'DEVICE_OFFLINE',
          deviceId: d.id,
        )) {
          changed = true;
        }
      } else if (d.isProlongedInactive(checkTime)) {
        final summary =
            d.inactivitySummary(checkTime) ?? 'Không hoạt động quá 24 giờ';
        if (upsertLocalAlert(
          id: 'dev_inactive_${d.id}',
          title: 'Nút không hoạt động: ${d.name}',
          body:
              'Nút "${d.name}" (${d.id}) ${summary.toLowerCase()} (quá ngưỡng 24 giờ). Hãy bấm thử kiểm tra hoặc cấu hình lại Wi-Fi.',
          type: 'DEVICE_INACTIVE',
          deviceId: d.id,
        )) {
          changed = true;
        }
      }

      final effectiveBat = d.reportedBattery ?? d.battery;
      if (effectiveBat <= 20) {
        if (upsertLocalAlert(
          id: 'dev_lowbat_${d.id}',
          title: 'Pin yếu ($effectiveBat%): ${d.name}',
          body:
              'Pin của nút "${d.name}" (${d.id}) chỉ còn $effectiveBat% (ngưỡng cảnh báo ≤ 20%). Vui lòng sạc pin cho nút để đảm bảo đặt hàng ổn định.',
          type: 'LOW_BATTERY',
          deviceId: d.id,
        )) {
          changed = true;
        }
      }
    }

    _pushedDeviceHeadsUpIds.removeWhere(
      (id) => !activeDeviceAlertIds.contains(id),
    );

    final beforeLen = _notifications.length;
    _notifications.removeWhere(
      (n) =>
          (n.type == 'DEVICE_OFFLINE' ||
              n.type == 'DEVICE_INACTIVE' ||
              n.type == 'LOW_BATTERY') &&
          !activeDeviceAlertIds.contains(n.id),
    );
    if (_notifications.length != beforeLen) changed = true;

    if (changed) {
      if (_notifications.length > 50) {
        _notifications = _notifications.sublist(0, 50);
      }
      notifyListeners();
      await _saveToStorage();
    }
  }

  /// Xử lý cảnh báo sự cố phần cứng tức thời từ Socket.IO (DEVICE_FAULT_ALERT)
  Future<void> handleRealtimeDeviceFault(Map<String, dynamic> payload) async {
    final deviceId = (payload['deviceId'] ?? payload['id'] ?? '').toString().trim();
    if (deviceId.isEmpty) return;
    final alertType =
        (payload['faultType'] ?? payload['alertType'] ?? payload['type'] ?? 'HARDWARE_FAULT')
            .toString()
            .toUpperCase();
    final buttonName =
        (payload['buttonName'] ?? payload['name'] ?? deviceId).toString();
    final now = DateTime.now();

    final isDup = _notifications.any(
      (n) =>
          n.type == 'DEVICE_FAULT_ALERT' &&
          n.deviceId == deviceId &&
          n.id.startsWith('fault_${deviceId}_$alertType') &&
          now.difference(n.createdAt).inSeconds.abs() < 60,
    );
    if (isDup) return;

    final (String title, String body) = switch (alertType) {
      'BUTTON_STUCK' => (
        'Cảnh báo kẹt nút bấm: $buttonName',
        'Hệ thống phát hiện nút "$buttonName" ($deviceId) bị kẹt cơ học quá lâu. Vui lòng kiểm tra mặt nút bấm.',
      ),
      'CHILD_SPAM_DETECTED' => (
        'Phát hiện bấm liên tục: $buttonName',
        'Nút "$buttonName" ($deviceId) vừa bị bấm liên tiếp bất thường và đã kích hoạt chống bấm nhầm.',
      ),
      'LOW_BATTERY' => (
        'Cảnh báo pin yếu: $buttonName',
        'Nút "$buttonName" ($deviceId) vừa gửi cảnh báo dung lượng pin thấp dưới 20%.',
      ),
      _ => (
        'Cảnh báo thiết bị: $buttonName',
        (payload['message']?.toString().trim().isNotEmpty == true)
            ? payload['message'].toString()
            : 'Nút "$buttonName" ($deviceId) gặp sự cố kết nối hoặc phần cứng. Vui lòng kiểm tra nguồn pin và Wi-Fi của nút.',
      ),
    };

    final id = 'fault_${deviceId}_${alertType}_${now.millisecondsSinceEpoch}';
    final item = NotificationItem(
      id: id,
      title: title,
      body: body,
      createdAt: now,
      type: 'DEVICE_FAULT_ALERT',
      deviceId: deviceId,
      isRead: false,
    );
    _queuePopupIfUrgent(item);
    await addNotification(item);
    unawaited(
      NotificationService().showDeviceHealthNotification(
        id: id,
        title: title,
        body: body,
        deviceId: deviceId,
        type: 'DEVICE_FAULT_ALERT',
      ),
    );
  }

  /// Synchronizes notifications with user's orders, generating notifications for existing orders if missing.
  Future<void> syncOrders(List<OrderModel> orders) async {
    if (orders.isEmpty) return;

    bool added = false;
    for (final order in orders) {
      final code = order.orderCode;
      final exists = _notifications.any((n) => n.orderCode == code || n.orderId == order.id);
      if (!exists) {
        final title = order.isCancelled
            ? 'Đơn hàng đã hủy'
            : order.isCompleted
                ? 'Đơn hàng hoàn tất'
                : 'Đơn hàng đặt thành công';
        final body = 'Đơn hàng $code (${order.product}) có trạng thái: ${order.statusText}.';

        _notifications.add(NotificationItem(
          id: 'sync_${order.id}',
          title: title,
          body: body,
          createdAt: order.createdAt ?? DateTime.now(),
          isRead: false,
          type: order.isCancelled ? 'ORDER_STATUS_CHANGED' : 'ORDER_CREATED',
          orderId: order.id,
          orderCode: code,
        ));
        added = true;
      }
    }

    if (added) {
      // Sort newest first
      _notifications.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      if (_notifications.length > 50) {
        _notifications = _notifications.sublist(0, 50);
      }
      notifyListeners();
      await _saveToStorage();
    }
  }
}
