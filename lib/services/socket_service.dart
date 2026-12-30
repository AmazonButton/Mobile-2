import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import 'api_client.dart';
import 'api_config.dart';
import 'notification_service.dart';
import 'order_updates.dart';

class SocketEvent {
  final String name;
  final Map<String, dynamic> payload;

  const SocketEvent(this.name, this.payload);
}

/// Quản lý kết nối Socket.IO tới Backend (`EventsGateway`), đồng bộ room & phát sự kiện realtime.
class SocketService with WidgetsBindingObserver {
  SocketService._();
  static final SocketService instance = SocketService._();

  io.Socket? _socket;
  bool _initialized = false;
  bool _paused = false;
  bool _refreshingToken = false;
  int _reconnectAttempts = 0;
  DateTime? _lastTokenRefreshAt;
  Timer? _reconnectTimer;
  StreamSubscription<String?>? _tokenSub;

  String? _subscribedStoreId;
  String? _subscribedCustomerId;

  final _orderEventsController = StreamController<SocketEvent>.broadcast();
  final _paymentConfirmedController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _deviceEventsController = StreamController<SocketEvent>.broadcast();
  final _catalogEventsController = StreamController<SocketEvent>.broadcast();
  final _warrantyEventsController = StreamController<SocketEvent>.broadcast();
  final _adminEventsController = StreamController<SocketEvent>.broadcast();
  final _notificationTriggerController =
      StreamController<SocketEvent>.broadcast();

  Stream<SocketEvent> get orderEvents => _orderEventsController.stream;
  Stream<Map<String, dynamic>> get paymentConfirmedEvents =>
      _paymentConfirmedController.stream;
  Stream<SocketEvent> get deviceEvents => _deviceEventsController.stream;
  Stream<SocketEvent> get catalogEvents => _catalogEventsController.stream;
  Stream<SocketEvent> get warrantyEvents => _warrantyEventsController.stream;
  Stream<SocketEvent> get adminEvents => _adminEventsController.stream;
  Stream<SocketEvent> get notificationTriggerEvents =>
      _notificationTriggerController.stream;

  bool get isConnected => _socket?.connected ?? false;

  static const _orderEventNames = <String>[
    'ORDER_CREATED',
    'order:created',
    'ORDER_STATUS_CHANGED',
    'order:status_changed',
    'order:updated',
    'ORDER_CONFIRMED',
    'ORDER_CLAIMED',
    'ORDER_READY_FOR_DELIVERY',
    'ORDER_DELIVERED',
    'ORDER_DELIVERY_FAILED',
    'ORDER_CANCELLED',
    'order:cancelled',
    'ORDER_REFUNDED',
    'order:refunded',
    'ORDER_PAYMENT_CONFIRMED',
    'ORDER_PAYMENT_METHOD_CHANGED',
    'ORDER_PAYMENT_CHANGED',
    'ORDER_DUPLICATE_THROTTLED',
    'ORDER_CREATION_FAILED',
    'ORDER_REFUND_REQUIRED',
    'KEYPAD_ORDER',
    'RENTAL_CREATED',
    'RENTAL_PAID',
    'RENTAL_ACTIVATED',
    'RENTAL_CASH_VISIT_CREATED',
    'RENTAL_PAYMENT_CONFIRMED',
    'RENTAL_CASH_COLLECTED',
    'RENTAL_HANDOVER_COMPLETED',
    'RENTAL_CANCELLED',
    'RENTAL_REFUNDED',
    'RENTAL_EXPIRING_SOON',
    'RENTAL_EXPIRED',
    'RENTAL_OVERDUE',
  ];

  static const _deviceEventNames = <String>[
    'DEVICE_HEARTBEAT',
    'DEVICE_PROVISIONED',
    'DEVICE_FACTORY_RESET',
    'DEVICE_FAULT_ALERT',
    'BUTTON_PRESSING',
    'BUTTON_RELEASED',
    'device:online',
    'device:offline',
    'device:claimed',
    'device:wifi_changed',
    'device:product_changed',
    'device:configured',
    'device:deleted',
    'devices:allocated',
    'DEVICES_ALLOCATED',
  ];

  static const _catalogEventNames = <String>[
    'PRODUCT_CREATED',
    'PRODUCT_UPDATED',
    'PRODUCT_DELETED',
    'PRODUCT_STOCK_CHANGED',
    'CATALOG_UPDATED',
    'STORE_UPDATED',
  ];

  static const _warrantyEventNames = <String>[
    'WARRANTY_TICKET_CREATED',
    'WARRANTY_TICKET_UPDATED',
  ];

  static const _adminEventNames = <String>[
    'STORE_REGISTERED',
    'WITHDRAWAL_REQUESTED',
  ];

  String resolveSocketUrl() {
    var base = ApiConfig.baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.endsWith('/api/v1')) {
      base = base.substring(0, base.length - '/api/v1'.length);
    } else if (base.endsWith('/api')) {
      base = base.substring(0, base.length - '/api'.length);
    }
    return base;
  }

  void init() {
    if (_initialized) return;
    _initialized = true;
    WidgetsBinding.instance.addObserver(this);
    _tokenSub = ApiClient().tokenChanges.listen((token) {
      if (token == null || token.isEmpty) {
        _disconnectAndReset();
      } else {
        connectIfAuthenticated(forceReconnect: true);
      }
    });
    connectIfAuthenticated();
  }

  void dispose() {
    _initialized = false;
    _reconnectTimer?.cancel();
    _tokenSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _disconnectAndReset();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _paused = false;
      connectIfAuthenticated();
    } else if (state == AppLifecycleState.detached) {
      _paused = true;
      _reconnectTimer?.cancel();
      _socket?.disconnect();
    }
  }

  void subscribeStore(String? storeId) {
    final clean = storeId?.trim();
    _subscribedStoreId = (clean != null && clean.isNotEmpty) ? clean : null;
    if (_subscribedStoreId != null && (_socket?.connected ?? false)) {
      _socket!.emit('subscribe:store', _subscribedStoreId);
    }
  }

  void subscribeCustomer(String? customerId) {
    final clean = customerId?.trim();
    _subscribedCustomerId = (clean != null && clean.isNotEmpty) ? clean : null;
    if (_subscribedCustomerId != null && (_socket?.connected ?? false)) {
      _socket!.emit('subscribe:customer', _subscribedCustomerId);
    }
  }

  void clearSubscriptions() {
    _subscribedStoreId = null;
    _subscribedCustomerId = null;
  }

  void connectIfAuthenticated({bool forceReconnect = false}) {
    if (_paused) return;
    final token = ApiClient().accessToken;
    if (token == null || token.isEmpty) return;

    if (_socket != null) {
      if (forceReconnect) {
        _disposeSocketOnly();
      } else {
        if (!_socket!.connected) {
          _socket!.connect();
        }
        return;
      }
    }

    final url = resolveSocketUrl();
    final socket = io.io(
      url,
      io.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .disableAutoConnect()
          .disableReconnection()
          .setAuth({'token': 'Bearer $token'})
          .setExtraHeaders({'Authorization': 'Bearer $token'})
          .setTimeout(8000)
          .build(),
    );

    _bindCoreEvents(socket);
    _bindDomainEvents(socket);
    _socket = socket;
    socket.connect();
  }

  void _bindCoreEvents(io.Socket socket) {
    socket.onConnect((_) {
      _reconnectAttempts = 0;
      _reconnectTimer?.cancel();
      _resubscribe();
    });

    socket.on('authenticated', (_) => _resubscribe());

    socket.onDisconnect((reason) {
      if (_paused || !ApiClient().isAuthenticated) return;
      if (reason != 'io client disconnect') {
        _scheduleReconnect();
      }
    });

    socket.onConnectError((err) {
      final msg = err?.toString().toLowerCase() ?? '';
      if (msg.contains('401') ||
          msg.contains('403') ||
          msg.contains('unauthorized') ||
          msg.contains('jwt') ||
          msg.contains('expired')) {
        unawaited(_refreshAndReconnect());
      } else {
        _scheduleReconnect();
      }
    });

    socket.on('unauthorized', (_) => unawaited(_refreshAndReconnect()));
    socket.on('auth:expired', (_) => unawaited(_refreshAndReconnect()));

    socket.on('error', (err) {
      final map = _asMap(err);
      final code = map['code']?.toString().toUpperCase();
      final msg = map['message']?.toString().toLowerCase() ?? '';
      if (code == 'UNAUTHORIZED' ||
          msg.contains('unauthorized') ||
          msg.contains('hết hạn')) {
        unawaited(_refreshAndReconnect());
      }
    });

    socket.on('auth:revoked', (_) async {
      _disconnectAndReset();
      await ApiClient().clearTokens();
    });
  }

  void _bindDomainEvents(io.Socket socket) {
    for (final eventName in _orderEventNames) {
      socket.on(eventName, (data) {
        final map = _asMap(data);
        final evt = SocketEvent(eventName, map);
        _orderEventsController.add(evt);
        _notificationTriggerController.add(evt);

        final orderId = _extractOrderId(map);
        OrderUpdates.notify(orderId);

        if (eventName == 'ORDER_PAYMENT_CONFIRMED') {
          _paymentConfirmedController.add(map);
        }
        _notifySystemFromOrderEvent(eventName, map, orderId);
      });
    }

    for (final eventName in _deviceEventNames) {
      socket.on(eventName, (data) {
        final map = _asMap(data);
        final evt = SocketEvent(eventName, map);
        _deviceEventsController.add(evt);
        if (eventName == 'DEVICE_FAULT_ALERT' ||
            eventName == 'DEVICES_ALLOCATED' ||
            eventName == 'devices:allocated' ||
            eventName == 'DEVICE_PROVISIONED') {
          _notificationTriggerController.add(evt);
        }
        if (eventName == 'DEVICE_FAULT_ALERT') {
          final devId = map['deviceId']?.toString() ?? 'Thiết bị';
          final fault = map['faultType']?.toString() ?? 'Cảnh báo thiết bị';
          String bodyText;
          if (fault == 'LOW_BATTERY') {
            bodyText = 'Pin nút bấm $devId sắp hết (${map['batteryLevel'] ?? '?'}%). Vui lòng sạc pin.';
          } else if (fault == 'BLE_HARDWARE_FAULT') {
            bodyText = 'Nút $devId báo lỗi chip/stack Bluetooth (BLE).';
          } else if (fault.startsWith('KEY_STUCK_')) {
            bodyText = 'Nút $devId phát hiện kẹt/chập phím ${fault.replaceFirst('KEY_STUCK_', '')}.';
          } else if (fault == 'KEYPAD_FAULT') {
            bodyText = 'Nút $devId phát hiện phím hỏng khi test bàn phím 4×4.';
          } else {
            bodyText = 'Phát hiện sự cố trên nút bấm $devId: $fault';
          }
          NotificationService().showSystemAlert(
            dedupeKey: 'fault:$devId:$fault',
            title: 'Cảnh báo nút bấm $devId',
            body: bodyText,
            type: eventName,
          );
        }
      });
    }

    for (final eventName in _catalogEventNames) {
      socket.on(eventName, (data) {
        _catalogEventsController.add(SocketEvent(eventName, _asMap(data)));
      });
    }

    for (final eventName in _warrantyEventNames) {
      socket.on(eventName, (data) {
        final evt = SocketEvent(eventName, _asMap(data));
        _warrantyEventsController.add(evt);
        _notificationTriggerController.add(evt);
      });
    }

    for (final eventName in _adminEventNames) {
      socket.on(eventName, (data) {
        final evt = SocketEvent(eventName, _asMap(data));
        _adminEventsController.add(evt);
        _notificationTriggerController.add(evt);
      });
    }
  }

  void _resubscribe() {
    final s = _socket;
    if (s == null || !s.connected) return;
    if (_subscribedStoreId != null) {
      s.emit('subscribe:store', _subscribedStoreId);
    }
    if (_subscribedCustomerId != null) {
      s.emit('subscribe:customer', _subscribedCustomerId);
    }
  }

  Future<void> _refreshAndReconnect() async {
    if (_refreshingToken || _paused || !ApiClient().isAuthenticated) return;
    if (_lastTokenRefreshAt != null &&
        DateTime.now().difference(_lastTokenRefreshAt!).inSeconds < 15) {
      _scheduleReconnect();
      return;
    }
    _refreshingToken = true;
    _lastTokenRefreshAt = DateTime.now();
    try {
      final ok = await ApiClient().refreshSession();
      if (ok && !_paused) {
        connectIfAuthenticated(forceReconnect: true);
      } else {
        _disconnectAndReset();
      }
    } finally {
      _refreshingToken = false;
    }
  }

  void _scheduleReconnect() {
    if (_paused || !ApiClient().isAuthenticated) return;
    if (_reconnectTimer?.isActive ?? false) return;
    _reconnectAttempts += 1;
    final exp = _reconnectAttempts > 5 ? 5 : _reconnectAttempts - 1;
    final delayMs = (600 * (1 << exp)).clamp(600, 20000);
    _reconnectTimer = Timer(Duration(milliseconds: delayMs), () {
      connectIfAuthenticated();
    });
  }

  void _disposeSocketOnly() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    try {
      _socket?.clearListeners();
      _socket?.disconnect();
      _socket?.dispose();
    } catch (_) {}
    _socket = null;
  }

  void _disconnectAndReset() {
    _reconnectAttempts = 0;
    clearSubscriptions();
    _disposeSocketOnly();
  }

  static Map<String, dynamic> _asMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) {
      return data.map((k, v) => MapEntry(k.toString(), v));
    }
    return const <String, dynamic>{};
  }

  static String? _extractOrderId(Map<String, dynamic> map) {
    final nested = map['order'];
    if (nested is Map) {
      final id = nested['orderId'] ?? nested['id'] ?? nested['orderCode'];
      if (id != null) return id.toString();
    }
    final direct = map['orderId'] ?? map['id'] ?? map['orderCode'];
    return direct?.toString();
  }

  static String _shortCodeLabel(String? orderCode, String? orderId) {
    final raw = (orderCode != null && orderCode.trim().isNotEmpty)
        ? orderCode.trim()
        : (orderId ?? '').trim();
    if (raw.isEmpty) return '';
    final clean = raw.replaceFirst(RegExp(r'^#'), '');
    if (clean.contains('-')) {
      final last = clean.split('-').last;
      if (last.isNotEmpty) return '#$last';
    }
    return '#$clean';
  }

  static String? _extractItemSummary(Map? nested) {
    final items = nested?['items'];
    if (items is List && items.isNotEmpty) {
      final first = items.first;
      if (first is Map) {
        final name = (first['productName'] ?? first['name'])?.toString().trim();
        final qty = first['quantity'] ?? 1;
        if (name != null && name.isNotEmpty) {
          final extra = items.length > 1 ? ' +${items.length - 1} món' : '';
          return '$qty× $name$extra';
        }
      }
    }
    return null;
  }

  static void _notifySystemFromOrderEvent(
    String eventName,
    Map<String, dynamic> map,
    String? orderId,
  ) {
    final nested = map['order'] is Map ? map['order'] as Map : null;
    final orderCode = (map['orderCode'] ?? nested?['orderCode'] ?? orderId)?.toString();
    final codeLabel = _shortCodeLabel(orderCode, orderId);
    final codeSuffix = codeLabel.isNotEmpty ? ' $codeLabel' : '';
    final status = (map['orderStatus'] ?? map['status'] ?? nested?['orderStatus'] ?? '').toString().toUpperCase();
    final itemSummary = _extractItemSummary(nested);

    String? title;
    String? body;
    String resolvedType = eventName;
    switch (eventName) {
      case 'ORDER_CREATED':
      case 'order:created':
      case 'KEYPAD_ORDER':
        resolvedType = 'ORDER_CREATED';
        title = 'Đặt hàng thành công$codeSuffix';
        body = itemSummary != null
            ? '$itemSummary · Đã tiếp nhận.'
            : 'Đơn$codeSuffix đã được tiếp nhận.';
        break;
      case 'ORDER_CONFIRMED':
        title = 'Đã xác nhận đơn$codeSuffix';
        body = 'Cửa hàng đang chuẩn bị đơn$codeSuffix.';
        break;
      case 'ORDER_READY_FOR_DELIVERY':
        title = 'Đang giao đơn$codeSuffix';
        body = 'Đơn$codeSuffix đang trên đường giao đến bạn.';
        break;
      case 'ORDER_DELIVERED':
        title = 'Giao thành công$codeSuffix';
        body = 'Đơn$codeSuffix đã giao hoàn tất.';
        break;
      case 'ORDER_CANCELLED':
      case 'order:cancelled':
        resolvedType = 'ORDER_CANCELLED';
        title = 'Đã hủy đơn$codeSuffix';
        body = itemSummary != null
            ? '$itemSummary đã được hủy.'
            : ((map['reason']?.toString().isNotEmpty ?? false)
                  ? 'Lý do: ${map['reason']}'
                  : 'Đơn$codeSuffix đã được hủy.');
        break;
      case 'ORDER_PAYMENT_CONFIRMED':
        title = 'Thanh toán thành công$codeSuffix';
        body = 'Đơn$codeSuffix đã xác nhận thanh toán.';
        break;
      case 'ORDER_CREATION_FAILED':
        title = 'Đặt đơn thất bại';
        body = (map['message']?.toString().isNotEmpty ?? false)
            ? map['message'].toString()
            : 'Không thể tạo đơn từ nút bấm. Vui lòng kiểm tra lại.';
        break;
      case 'ORDER_STATUS_CHANGED':
      case 'order:status_changed':
        if (status == 'CANCELLED' || status == 'REJECTED') {
          resolvedType = 'ORDER_CANCELLED';
          title = 'Đã hủy đơn$codeSuffix';
          body = itemSummary != null
              ? '$itemSummary đã được hủy.'
              : 'Đơn$codeSuffix đã được hủy.';
        } else if (status == 'DELIVERED' || status == 'COMPLETED') {
          title = 'Giao thành công$codeSuffix';
          body = 'Đơn$codeSuffix đã giao hoàn tất.';
        } else if (status == 'SHIPPING' || status == 'OUT_FOR_DELIVERY') {
          title = 'Đang giao đơn$codeSuffix';
          body = 'Đơn$codeSuffix đang trên đường giao đến bạn.';
        } else if (status.isNotEmpty) {
          title = 'Cập nhật đơn$codeSuffix';
          body = 'Trạng thái mới: $status';
        }
        break;
    }

    if (title != null && body != null) {
      NotificationService().showSystemAlert(
        dedupeKey: '$resolvedType:${orderId ?? orderCode ?? status}',
        title: title,
        body: body,
        orderId: orderId,
        orderCode: orderCode,
        type: resolvedType,
      );
    }
  }
}
