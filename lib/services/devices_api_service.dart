import 'paged_list_service.dart';
import '../models/device_model.dart';
import 'api_client.dart';
import 'api_config.dart';
import 'products_api_service.dart';
import 'customer_buttons_api_service.dart';
import '../models/customer_button_contract.dart';

class DevicesApiService {
  static final DevicesApiService _instance = DevicesApiService._internal();
  factory DevicesApiService() => _instance;
  DevicesApiService._internal() {
    _client.tokenChanges.listen((_) => invalidateUsageCache());
  }

  final ApiClient _client = ApiClient();
  Map<String, CustomerButtonContract>? _cachedUsage;
  DateTime? _cachedUsageAt;
  Future<Map<String, CustomerButtonContract>>? _inFlightUsage;
  static const Duration _usageTtl = Duration(seconds: 15);

  void invalidateUsageCache() {
    _cachedUsage = null;
    _cachedUsageAt = null;
    _inFlightUsage = null;
  }

  Future<Map<String, CustomerButtonContract>> _usageByButton({
    bool forceRefresh = false,
  }) {
    final now = DateTime.now();
    if (!forceRefresh &&
        _cachedUsage != null &&
        _cachedUsageAt != null &&
        now.difference(_cachedUsageAt!) < _usageTtl) {
      return Future.value(_cachedUsage!);
    }
    if (!forceRefresh && _inFlightUsage != null) {
      return _inFlightUsage!;
    }
    final future = () async {
      try {
        final contracts = await CustomerButtonsApiService().getMyButtons();
        final map = <String, CustomerButtonContract>{
          for (final contract in contracts)
            for (final button in contract.buttons) button.id: contract,
        };
        _cachedUsage = map;
        _cachedUsageAt = DateTime.now();
        return map;
      } catch (_) {
        return <String, CustomerButtonContract>{};
      } finally {
        _inFlightUsage = null;
      }
    }();
    _inFlightUsage = future;
    return future;
  }

  Map<String, dynamic> _withUsage(
    Map<String, dynamic> data,
    Map<String, CustomerButtonContract> usage,
  ) {
    final contract =
        usage[data['buttonId']?.toString() ?? data['id']?.toString()];
    if (contract == null) return data;
    return {
      ...data,
      'rentalId': contract.id,
      'rentalStatus': contract.status,
      if (data['canOrder'] is! bool && contract.canOrder != null)
        'canOrder': contract.canOrder,
    };
  }

  /// Lấy danh sách tất cả các nút bấm IoT của người dùng được ánh xạ thành DeviceModel
  Future<List<DeviceModel>> getDevices({
    String? status,
    String? search,
    bool includeCustomerUsage = true,
  }) async {
    final query = <String, dynamic>{};
    if (status != null && status.isNotEmpty) query['status'] = status;
    if (search != null && search.isNotEmpty) query['search'] = search;

    // Tải song song danh sách thiết bị và hợp đồng thuê bao thay vì xếp hàng tuần tự
    final pagesFuture = getAllApiPages(ApiConfig.devices, query: query);
    final usageFuture = includeCustomerUsage
        ? _usageByButton()
        : Future.value(const <String, CustomerButtonContract>{});

    final data = await pagesFuture;
    final needsUsage =
        includeCustomerUsage &&
        data.any(
          (item) =>
              item['buttonId'] != null &&
              (item['canOrder'] is! bool || item['rentalId'] == null),
        );
    final usage = needsUsage
        ? await usageFuture
        : const <String, CustomerButtonContract>{};

    final devices = data
        .map((item) => DeviceModel.fromJson(_withUsage(item, usage)))
        .toList();

    // Chỉ bổ sung ảnh sản phẩm khi nút thực sự đã gán productId mà thiếu imageUrl
    final needsProductImage = devices.any(
      (device) =>
          device.imageUrl == null &&
          device.productId != null &&
          device.productId!.trim().isNotEmpty,
    );
    if (!needsProductImage) return devices;

    try {
      final byId = await ProductsApiService()
          .getProductMapCached()
          .timeout(const Duration(milliseconds: 800), onTimeout: () => {});
      if (byId.isEmpty) return devices;
      return devices.map((device) {
        final product = byId[device.productId];
        if (device.imageUrl != null || product == null) return device;
        final enriched = DeviceModel.fromJson({
          'products': [
            {'product': product},
          ],
        });
        return device.copyWith(imageUrl: enriched.imageUrl);
      }).toList();
    } catch (_) {
      return devices;
    }
  }

  /// Lấy thông tin chi tiết một nút bấm dạng strongly-typed DeviceModel
  Future<DeviceModel> getDeviceModelById(String id) async {
    final data = await getDeviceById(id);
    return DeviceModel.fromJson(data);
  }

  /// Lấy thông tin chi tiết một nút bấm
  Future<Map<String, dynamic>> getDeviceById(
    String id, {
    bool includeCustomerUsage = true,
  }) async {
    final response = await _client.get(ApiConfig.deviceDetail(id));
    final data = Map<String, dynamic>.from(response['data'] ?? response);
    if (!includeCustomerUsage || data['buttonId'] == null) return data;
    if (data['canOrder'] is bool && data['rentalId'] != null) return data;
    return _withUsage(data, await _usageByButton());
  }

  /// Tra cứu thiết bị theo mã PIN 6 số hoặc payload QR
  Future<Map<String, dynamic>> lookupCode(String code) async {
    final response = await _client.post(
      ApiConfig.devicesLookupCode,
      body: {'code': code.trim()},
    );
    return response['data'] ?? response;
  }

  /// Nhận quyền sở hữu nút vật lý chưa có chủ sau khi xác nhận kết nối BLE
  Future<Map<String, dynamic>> bleClaim(
    String id, {
    bool bleConnected = true,
    String? buttonName,
    String? addressId,
  }) async {
    final body = <String, dynamic>{'bleConnected': bleConnected};
    if (buttonName != null && buttonName.trim().isNotEmpty) {
      body['buttonName'] = buttonName.trim();
    }
    if (addressId != null && addressId.trim().isNotEmpty) {
      body['addressId'] = addressId.trim();
    }
    final response = await _client.post(
      ApiConfig.deviceBleClaim(id),
      body: body,
    );
    invalidateUsageCache();
    return response['data'] ?? response;
  }

  /// Lấy danh sách thông báo cập nhật OTA đang hiệu lực
  Future<List<Map<String, dynamic>>> listOtaReleases({String? deviceId}) async {
    final res = await _client.get(
      ApiConfig.devicesOtaReleases,
      queryParams: deviceId != null && deviceId.trim().isNotEmpty
          ? {'deviceId': deviceId.trim()}
          : null,
    );
    final raw = res['data'];
    if (raw is List) {
      return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return [];
  }

  /// Admin phát hành thông báo OTA mới
  Future<Map<String, dynamic>> publishOtaRelease({
    required String version,
    required String binUrl,
    String notes = '',
    String targetScope = 'ALL',
    String? targetDeviceId,
  }) async {
    final res = await _client.post(
      ApiConfig.devicesOtaReleases,
      body: {
        'version': version.trim(),
        'binUrl': binUrl.trim(),
        'notes': notes.trim(),
        'targetScope': targetScope,
        if (targetScope == 'DEVICE' && targetDeviceId != null)
          'targetDeviceId': targetDeviceId.trim().toUpperCase(),
      },
    );
    return res['data'] ?? res;
  }

  /// Admin thu hồi thông báo OTA
  Future<void> revokeOtaRelease(String id) async {
    await _client.delete(ApiConfig.deviceOtaReleaseRevoke(id));
  }

  /// Cấu hình và kích hoạt nút trực tiếp qua mã code / QR
  Future<Map<String, dynamic>> configureByCode(
    Map<String, dynamic> payload,
  ) async {
    final response = await _client.post(
      ApiConfig.devicesConfigureByCode,
      body: payload,
    );
    invalidateUsageCache();
    return response['data'] ?? response;
  }

  /// Khách hàng cập nhật cấu hình nút (chỉ gửi các trường được whitelist trong CustomerUpdateConfigDto)
  Future<Map<String, dynamic>> updateCustomerConfig(
    String id, {
    String? buttonName,
    String? productId,
    String? storeId,
    int? defaultQuantity,
    int? quantity,
    bool? isActive,
    bool? canOrder,
    int? holdDurationMs,
    String? roomLocation,
  }) async {
    final body = <String, dynamic>{};
    if (buttonName != null) body['buttonName'] = buttonName;
    if (productId != null) body['productId'] = productId;
    if (storeId != null) body['storeId'] = storeId;
    if (quantity != null || defaultQuantity != null) {
      body['quantity'] = quantity ?? defaultQuantity;
    }

    final response = await _client.put(
      ApiConfig.deviceCustomerConfig(id),
      body: body,
    );
    return response['data'] ?? response;
  }

  /// Bật / Tắt trạng thái hoạt động của nút bấm
  Future<Map<String, dynamic>> toggleActive(String id, String status) async {
    final response = await _client.patch(
      ApiConfig.deviceToggleActive(id),
      body: {'status': status},
    );
    return response['data'] ?? response;
  }

  /// Giả lập nhấn nút từ app để kích hoạt tạo đơn hàng tự động (khớp SimulatePressDto.pressType)
  Future<Map<String, dynamic>> simulatePress(
    String id, {
    String pressType = 'SINGLE_PRESS',
    String? eventType,
  }) async {
    final response = await _client.post(
      ApiConfig.deviceSimulatePress(id),
      body: {'pressType': eventType ?? pressType},
    );
    return response;
  }

  /// Lấy danh sách lịch sử đo kiểm tín hiệu thiết bị (Pin, Wi-Fi RSSI)
  Future<List<Map<String, dynamic>>> getTelemetryList(String id) async {
    final response = await _client.get(ApiConfig.deviceTelemetry(id));
    final data = response['data'];
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    if (data is Map) {
      return [Map<String, dynamic>.from(data)];
    }
    return const [];
  }

  /// Lấy bản ghi telemetry mới nhất (an toàn khi BE trả về List)
  Future<Map<String, dynamic>> getTelemetry(String id) async {
    final list = await getTelemetryList(id);
    return list.isNotEmpty ? list.first : const {};
  }

  /// Gán sản phẩm của cửa hàng vào nút bấm
  Future<Map<String, dynamic>> assignProduct(
    String deviceId, {
    required String productId,
    int quantity = 1,
  }) async {
    final response = await _client.post(
      ApiConfig.deviceAssignProduct(deviceId),
      body: {'productId': productId, 'quantity': quantity},
    );
    return response['data'] ?? response;
  }

  /// Xóa liên kết sản phẩm khỏi nút bấm
  Future<void> removeProduct(String deviceId) async {
    await _client.delete(ApiConfig.deviceRemoveProduct(deviceId));
  }

  /// Khách hàng hủy ghép nối nút khỏi tài khoản (POST /devices/:id/unclaim)
  Future<Map<String, dynamic>> unclaimDevice(String deviceId) async {
    final response = await _client.post(
      ApiConfig.deviceUnclaim(Uri.encodeComponent(deviceId)),
    );
    invalidateUsageCache();
    return response is Map<String, dynamic>
        ? response
        : <String, dynamic>{'data': response};
  }

  /// Khách hàng tạo phiên chuyển nhượng nút bấm (POST /devices/:id/transfer)
  Future<Map<String, dynamic>> transferDevice(String deviceId) async {
    final response = await _client.post(
      ApiConfig.deviceTransfer(Uri.encodeComponent(deviceId)),
    );
    return response is Map<String, dynamic>
        ? response
        : <String, dynamic>{'data': response};
  }

  /// Xóa thiết bị (chỉ dành cho Store Owner / System Staff / Admin)
  Future<void> deleteDevice(String deviceId) async {
    await _client.delete(ApiConfig.deviceDetail(Uri.encodeComponent(deviceId)));
    invalidateUsageCache();
  }
}
