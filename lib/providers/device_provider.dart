import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/api_client.dart';
import '../services/order_updates.dart';
import '../services/socket_service.dart';
import '../services/stock_service.dart';
import '../models/button_product_model.dart';
import '../models/device_model.dart';
import '../services/devices_api_service.dart';

class _DeviceLiveTelemetry {
  final int? battery;
  final int? wifiRssi;
  final DateTime? lastSeenAt;
  final bool? online;
  final bool paired;

  const _DeviceLiveTelemetry({
    this.battery,
    this.wifiRssi,
    this.lastSeenAt,
    this.online,
    this.paired = true,
  });
}

class DeviceProvider extends ChangeNotifier {
  static const String _pairedIdsPrefKey = 'sob_paired_device_ids';

  /// Hook thông báo cho NotificationProvider mỗi khi danh sách nút hoặc trạng thái hoạt động thay đổi
  static void Function(List<DeviceModel> devices)? onDevicesHealthChanged;

  /// Hook đẩy cảnh báo sự cố phần cứng tức thời từ Socket.IO (DEVICE_FAULT_ALERT)
  static void Function(Map<String, dynamic> alert)? onDeviceFaultAlert;

  final DevicesApiService _apiService;

  List<DeviceModel> _devices;
  bool _isLoading = false;
  String? _errorMessage;
  Future<void>? _inFlightLoad;
  StreamSubscription<SocketEvent>? _deviceEventsSub;
  StreamSubscription<void>? _sessionEndSub;
  Timer? _refreshDebounce;
  Timer? _watchdogTimer;
  bool _disposed = false;
  final Set<String> _pairedDeviceIds = {};
  final Map<String, _DeviceLiveTelemetry> _liveTelemetry = {};

  DeviceProvider({
    DevicesApiService? apiService,
    List<DeviceModel>? initialDevices,
  }) : _apiService = apiService ?? DevicesApiService(),
       _devices = initialDevices ?? [];

  List<DeviceModel> get devices => List.unmodifiable(_devices);
  List<DeviceModel> get pairedDevices =>
      List.unmodifiable(_devices.where((d) => d.isHardwarePaired));
  List<DeviceModel> get unpairedDevices =>
      List.unmodifiable(_devices.where((d) => !d.isHardwarePaired));
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  static String _normId(String id) => id.trim().toUpperCase();

  /// Lưu ID thiết bị vừa pair BLE/Wi-Fi thật để UI duy trì trạng thái ghép nối
  static Future<void> persistPairedDeviceId(String deviceId) async {
    final normalized = _normId(deviceId);
    if (normalized.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = (prefs.getStringList(_pairedIdsPrefKey) ?? const <String>[])
          .map(_normId)
          .where((e) => e.isNotEmpty)
          .toSet();
      existing.add(normalized);
      await prefs.setStringList(_pairedIdsPrefKey, existing.toList());
    } catch (_) {}
  }

  static Future<void> forgetPairedDeviceId(String deviceId) async {
    final normalized = _normId(deviceId);
    if (normalized.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = (prefs.getStringList(_pairedIdsPrefKey) ?? const <String>[])
          .map(_normId)
          .where((e) => e.isNotEmpty && e != normalized)
          .toList();
      await prefs.setStringList(_pairedIdsPrefKey, existing);
    } catch (_) {}
  }

  Future<void> _loadPairedIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(_pairedIdsPrefKey) ?? const <String>[];
      _pairedDeviceIds
        ..clear()
        ..addAll(list.map(_normId).where((e) => e.isNotEmpty));
    } catch (_) {}
  }

  DeviceModel _applyLocalTelemetry(DeviceModel device, {DateTime? now}) {
    final currentTime = now ?? DateTime.now();
    final key = _normId(device.id);
    final isLocalPaired = _pairedDeviceIds.contains(key);
    final live = _liveTelemetry[key];
    final effectiveLastSeen = live?.lastSeenAt ?? device.lastSeenAt;
    final staleHeartbeat =
        effectiveLastSeen != null &&
        currentTime.difference(effectiveLastSeen) >= DeviceModel.heartbeatTtl;

    if (!isLocalPaired && live == null && !staleHeartbeat) return device;

    final nextBattery = live?.battery ?? device.battery;
    final nextReportedBattery = live?.battery ?? device.reportedBattery;
    final DeviceStatus nextStatus;
    if (staleHeartbeat || live?.online == false) {
      nextStatus = DeviceStatus.offline;
    } else if (live?.online == true) {
      nextStatus = nextBattery <= 20
          ? DeviceStatus.warning
          : DeviceStatus.online;
    } else {
      nextStatus = device.status;
    }
    return device.copyWith(
      battery: nextBattery,
      reportedBattery: nextReportedBattery,
      status: nextStatus,
      signal: nextStatus == DeviceStatus.offline ? 'Mất tín hiệu' : device.signal,
      wifiRssi: live?.wifiRssi ?? device.wifiRssi,
      lastSeenAt: effectiveLastSeen,
      paired: (device.paired ?? false) || isLocalPaired || (live?.paired ?? false),
    );
  }

  /// Kiểm tra định kỳ trạng thái sống (TTL 2 phút) & hoạt động (24 giờ) của các nút bấm,
  /// cập nhật sang offline nếu quá hạn nhịp tim và đồng bộ cảnh báo sang NotificationProvider.
  bool evaluateDevicesLiveness({DateTime? now}) {
    final checkTime = now ?? DateTime.now();
    bool changed = false;
    final nextList = <DeviceModel>[];
    for (final current in _devices) {
      final evaluated = _applyLocalTelemetry(current, now: checkTime);
      if (evaluated.status != current.status ||
          evaluated.signal != current.signal ||
          evaluated.battery != current.battery ||
          evaluated.lastSeenAt != current.lastSeenAt) {
        changed = true;
      }
      nextList.add(evaluated);
    }
    if (changed) {
      _devices = nextList;
      if (!_disposed) notifyListeners();
    }
    onDevicesHealthChanged?.call(List.unmodifiable(_devices));
    return changed;
  }

  /// Đánh dấu một nút vừa hoàn tất ghép nối BLE / Wi-Fi hoặc gửi telemetry sống.
  Future<void> markDevicePaired(
    String deviceId, {
    int? battery,
    int? wifiRssi,
    DateTime? lastSeenAt,
    bool online = true,
    DeviceModel? device,
  }) async {
    final key = _normId(deviceId);
    if (key.isEmpty) return;
    _pairedDeviceIds.add(key);
    final prev = _liveTelemetry[key];
    _liveTelemetry[key] = _DeviceLiveTelemetry(
      battery: battery ?? device?.reportedBattery ?? prev?.battery,
      wifiRssi: wifiRssi ?? device?.wifiRssi ?? prev?.wifiRssi,
      lastSeenAt: lastSeenAt ?? device?.lastSeenAt ?? prev?.lastSeenAt ?? DateTime.now(),
      online: online,
      paired: true,
    );
    await persistPairedDeviceId(deviceId);

    final index = _devices.indexWhere((d) => _normId(d.id) == key);
    if (index != -1) {
      final base = device ?? _devices[index];
      _devices[index] = _applyLocalTelemetry(base);
      if (!_disposed) notifyListeners();
      onDevicesHealthChanged?.call(List.unmodifiable(_devices));
    } else if (device != null) {
      _devices = [_applyLocalTelemetry(device), ..._devices];
      if (!_disposed) notifyListeners();
      onDevicesHealthChanged?.call(List.unmodifiable(_devices));
    }
  }

  DeviceModel? getDeviceById(String id) {
    try {
      return _devices.firstWhere((d) => d.id == id);
    } catch (_) {
      return null;
    }
  }

  /// Tải toàn bộ danh sách thiết bị từ backend (coalesce lời gọi trùng, không ẩn nút chưa gán, không chặn UI chờ N+1 StockService)
  Future<void> loadDevices({bool includeCustomerUsage = true}) {
    if (_inFlightLoad != null) return _inFlightLoad!;
    final future = _doLoadDevices(
      includeCustomerUsage: includeCustomerUsage,
    ).whenComplete(() => _inFlightLoad = null);
    _inFlightLoad = future;
    return future;
  }

  Future<void> _doLoadDevices({required bool includeCustomerUsage}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _loadPairedIds();
      final fetched = await _apiService.getDevices(
        includeCustomerUsage: includeCustomerUsage,
      );
      _devices = fetched.map(_applyLocalTelemetry).toList();
      _errorMessage = null;
      onDevicesHealthChanged?.call(List.unmodifiable(_devices));
      // Refresh stock lazily in background for customer buttons with products so UI renders immediately
      if (includeCustomerUsage) {
        final withProducts = _devices
            .where((d) => d.productId != null && d.productId!.isNotEmpty)
            .take(8)
            .toList();
        if (withProducts.isNotEmpty) {
          unawaited(
            Future.wait(
              withProducts.map((d) => StockService.instance.refreshDevice(d.id)),
            ).catchError((_) => const <void>[]),
          );
        }
      }
    } catch (e) {
      _errorMessage = e.toString();
      // Nếu có lỗi kết nối, giữ lại danh sách thiết bị hiện tại nếu có
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Hủy ghép nối (Customer -> POST /devices/:id/unclaim) hoặc xóa thiết bị (Ops/Store -> DELETE /devices/:id)
  Future<void> removeDevice(
    String deviceId, {
    bool isCustomer = true,
  }) async {
    if (isCustomer) {
      await _apiService.unclaimDevice(deviceId);
    } else {
      await _apiService.deleteDevice(deviceId);
    }
    final key = _normId(deviceId);
    _pairedDeviceIds.remove(key);
    _liveTelemetry.remove(key);
    await forgetPairedDeviceId(deviceId);
    _devices.removeWhere((d) => d.id == deviceId);
    notifyListeners();
    onDevicesHealthChanged?.call(List.unmodifiable(_devices));
  }

  /// Dọn hàng loạt các nút test/nhiễu (từng nút gọi API unclaim/delete độc lập, báo kết quả tổng hợp)
  Future<({int removed, int failed, String? lastError})> removeDevicesBatch(
    Iterable<String> deviceIds, {
    bool isCustomer = true,
  }) async {
    int removed = 0;
    int failed = 0;
    String? lastError;
    final removedIds = <String>{};

    for (final rawId in deviceIds.toSet()) {
      final id = rawId.trim();
      if (id.isEmpty) continue;
      try {
        if (isCustomer) {
          await _apiService.unclaimDevice(id);
        } else {
          await _apiService.deleteDevice(id);
        }
        removed++;
        removedIds.add(id);
        final key = _normId(id);
        _pairedDeviceIds.remove(key);
        _liveTelemetry.remove(key);
        await forgetPairedDeviceId(id);
      } catch (e) {
        failed++;
        lastError = friendlyErrorMessage(e, fallback: 'Không thể gỡ thiết bị.');
      }
    }

    if (removedIds.isNotEmpty) {
      _devices.removeWhere((d) => removedIds.contains(d.id));
      if (!_disposed) notifyListeners();
      onDevicesHealthChanged?.call(List.unmodifiable(_devices));
    }
    return (removed: removed, failed: failed, lastError: lastError);
  }

  /// Đổi cửa hàng và nhận lại cấu hình nút đã xóa sản phẩm cũ từ backend.
  Future<void> updateDeviceStore(String deviceId, String storeId) async {
    if (!_devices.any((device) => device.id == deviceId)) {
      throw StateError('Không tìm thấy thiết bị');
    }
    final response = await _apiService.updateCustomerConfig(
      deviceId,
      storeId: storeId,
    );
    final updated = DeviceModel.fromJson(response);
    final index = _devices.indexWhere((device) => device.id == deviceId);
    if (index == -1) return;
    _devices[index] = updated;
    notifyListeners();
  }

  /// Chỉ cập nhật sản phẩm trên giao diện sau khi backend xác nhận.
  Future<void> updateDeviceProduct(
    String deviceId,
    ButtonProductModel product, {
    int quantity = 1,
  }) async {
    final index = _devices.indexWhere((d) => d.id == deviceId);
    if (index == -1) throw StateError('Không tìm thấy thiết bị');

    final response = await _apiService.updateCustomerConfig(
      deviceId,
      productId: product.id,
      quantity: quantity,
    );
    final currentIndex = _devices.indexWhere((d) => d.id == deviceId);
    if (currentIndex == -1) return;
    _devices[currentIndex] = DeviceModel.fromJson(response);
    notifyListeners();
    unawaited(StockService.instance.refreshDevice(deviceId));
  }

  /// Cập nhật sản phẩm tùy chỉnh (gửi kèm productId nếu có để lưu thật trên backend)
  Future<void> updateDeviceProductByName(
    String deviceId,
    String productName,
    String price, {
    String? productId,
    int? quantity,
    String? badgeText,
  }) async {
    final index = _devices.indexWhere((d) => d.id == deviceId);
    if (index == -1) return;

    final current = _devices[index];
    final badge =
        badgeText ??
        (productName.contains('Gas')
            ? '12kg'
            : (productName.contains('500ml') ||
                  productName.contains('chai') ||
                  productName.contains('lon'))
            ? '24 món'
            : '20L');

    final updated = current.copyWith(
      productId: productId ?? current.productId,
      product: productName,
      price: price.endsWith('đ') ? price : '$priceđ',
      badgeText: badge,
    );

    _devices[index] = updated;
    notifyListeners();

    if (productId != null && productId.trim().isNotEmpty) {
      final response = await _apiService.updateCustomerConfig(
        deviceId,
        productId: productId.trim(),
        quantity: quantity ?? current.quantity,
      );
      final currentIndex = _devices.indexWhere((d) => d.id == deviceId);
      if (currentIndex != -1) {
        _devices[currentIndex] = DeviceModel.fromJson(response);
        notifyListeners();
      }
    }
  }

  /// Đổi tên sau khi máy chủ xác nhận, giữ nguyên cấu hình đặt hàng.
  Future<void> renameDevice(String deviceId, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > 100) {
      throw ArgumentError('Tên nút phải có từ 1 đến 100 ký tự');
    }
    if (getDeviceById(deviceId) == null) {
      throw StateError('Không tìm thấy thiết bị');
    }
    final response = await _apiService.updateCustomerConfig(
      deviceId,
      buttonName: trimmed,
    );
    final savedName =
        response['buttonName'] ?? response['name'] ?? response['customName'];
    if (savedName is! String || savedName.trim().isEmpty) {
      throw const FormatException('Phản hồi không có tên nút đã lưu');
    }
    final index = _devices.indexWhere((device) => device.id == deviceId);
    if (index == -1) return;
    _devices[index] = _devices[index].copyWith(name: savedName);
    notifyListeners();
  }

  /// Cập nhật tên nút lên backend (chỉ gửi buttonName vì BE CustomerUpdateConfigDto không có roomLocation)
  Future<void> updateDeviceInfo(
    String deviceId, {
    String? name,
    String? room,
  }) async {
    final index = _devices.indexWhere((d) => d.id == deviceId);
    if (index == -1) return;

    final current = _devices[index];
    final trimmedName = name?.trim();
    if (trimmedName != null && trimmedName.isNotEmpty) {
      await _apiService.updateCustomerConfig(
        deviceId,
        buttonName: trimmedName,
      );
    }

    final currentIndex = _devices.indexWhere((d) => d.id == deviceId);
    if (currentIndex == -1) return;
    _devices[currentIndex] = current.copyWith(
      name: (trimmedName != null && trimmedName.isNotEmpty)
          ? trimmedName
          : current.name,
      room: room ?? current.room,
    );
    notifyListeners();
  }

  /// Tạo mã chuyển nhượng thiết bị (POST /devices/:id/transfer)
  Future<Map<String, dynamic>> transferDevice(String deviceId) async {
    final res = await _apiService.transferDevice(deviceId);
    return res;
  }

  /// Đăng ký lắng nghe sự kiện thiết bị realtime qua Socket.IO & bộ canh gác hoạt động (Watchdog 30s)
  void startLiveUpdates() {
    if (_deviceEventsSub != null) return;
    _sessionEndSub = OrderUpdates.sessionEnds.listen((_) => reset());
    final isTestBinding = WidgetsBinding.instance.runtimeType.toString().contains('Test');
    if (!isTestBinding) {
      _watchdogTimer?.cancel();
      _watchdogTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        if (!_disposed && _devices.isNotEmpty) {
          evaluateDevicesLiveness();
        }
      });
    }
    _deviceEventsSub = SocketService.instance.deviceEvents.listen((evt) {
      final payload = evt.payload;
      if (evt.name == 'DEVICE_FAULT_ALERT') {
        onDeviceFaultAlert?.call(payload);
      }
      final rawId = (payload['deviceId'] ?? payload['id'])?.toString().trim();
      if (rawId != null && rawId.isNotEmpty) {
        const liveEvents = {
          'DEVICE_HEARTBEAT',
          'DEVICE_PROVISIONED',
          'device:online',
          'device:claimed',
          'device:wifi_changed',
          'device:configured',
          'BUTTON_PRESSING',
          'BUTTON_RELEASED',
        };
        final isOfflineEvt = evt.name == 'device:offline';
        if (liveEvents.contains(evt.name) || isOfflineEvt) {
          final rawBat = payload['batteryLevel'] ?? payload['battery'];
          final bat = rawBat is int
              ? rawBat
              : int.tryParse(rawBat?.toString() ?? '');
          final rawRssi =
              payload['wifiRSSI'] ?? payload['wifiRssi'] ?? payload['rssi'];
          final rssi = rawRssi is int
              ? rawRssi
              : int.tryParse(rawRssi?.toString() ?? '');
          final seenRaw = payload['lastSeenAt'] ?? payload['timestamp'];
          final seenAt = seenRaw is String ? DateTime.tryParse(seenRaw) : null;
          unawaited(
            markDevicePaired(
              rawId,
              battery: bat,
              wifiRssi: rssi,
              lastSeenAt: seenAt ?? DateTime.now(),
              online: !isOfflineEvt,
            ),
          );
        }
      }

      _refreshDebounce?.cancel();
      _refreshDebounce = Timer(const Duration(milliseconds: 300), () {
        if (!_disposed && ApiClient().isAuthenticated) {
          loadDevices();
        }
      });
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _watchdogTimer?.cancel();
    _refreshDebounce?.cancel();
    _deviceEventsSub?.cancel();
    _sessionEndSub?.cancel();
    super.dispose();
  }

  /// Xóa dữ liệu thiết bị khi đăng xuất hoặc đổi tài khoản
  void reset() {
    _refreshDebounce?.cancel();
    _inFlightLoad = null;
    _devices = [];
    _liveTelemetry.clear();
    _isLoading = false;
    _errorMessage = null;
    notifyListeners();
  }

  /// Làm mới danh sách thiết bị
  Future<void> refreshDevices({bool includeCustomerUsage = true}) =>
      loadDevices(includeCustomerUsage: includeCustomerUsage);
}
