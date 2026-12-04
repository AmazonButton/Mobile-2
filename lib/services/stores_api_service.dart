import 'paged_list_service.dart';
import 'api_client.dart';
import 'api_config.dart';

class StoresApiService {
  static final StoresApiService _instance = StoresApiService._internal();
  factory StoresApiService() => _instance;
  StoresApiService._internal();

  final ApiClient _client = ApiClient();

  /// Lấy danh sách đối tác cửa hàng
  Future<List<dynamic>> getStores() => getAllApiPages(ApiConfig.stores);

  /// Lấy toàn bộ cửa hàng (bao gồm chờ duyệt / tạm dừng) dành cho Admin, fallback sang /stores
  Future<List<dynamic>> getAdminStores() async {
    try {
      return await getAllApiPages(ApiConfig.adminStores);
    } catch (_) {
      return getStores();
    }
  }

  /// Thông tin cửa hàng hiện tại của Chủ cửa hàng (GET /stores/me)
  Future<Map<String, dynamic>> getMyStore() async {
    final response = await _client.get(ApiConfig.storeMe);
    return Map<String, dynamic>.from(response['data'] ?? response);
  }

  /// Cập nhật thông tin cửa hàng hiện tại (PATCH /stores/me)
  Future<Map<String, dynamic>> updateMyStore({
    String? name,
    String? phone,
    String? address,
    double? latitude,
    double? longitude,
  }) async {
    final body = <String, dynamic>{};
    if (name != null && name.trim().isNotEmpty) body['name'] = name.trim();
    if (phone != null && phone.trim().isNotEmpty) body['phone'] = phone.trim();
    if (address != null && address.trim().isNotEmpty) {
      body['address'] = address.trim();
    }
    if (latitude != null && longitude != null) {
      body['latitude'] = latitude;
      body['longitude'] = longitude;
    }
    final response = await _client.patch(ApiConfig.storeMe, body: body);
    return Map<String, dynamic>.from(response['data'] ?? response);
  }

  /// Chi tiết thông tin cửa hàng
  Future<Map<String, dynamic>> getStoreById(String id) async {
    final response = await _client.get(ApiConfig.storeDetail(id));
    return response['data'] ?? response;
  }

  /// Kiểm tra khoảng cách giao hàng hàng loạt qua BE (dùng /orders/... khi đã đăng nhập, /stores/... cho khách vãng lai)
  Future<Map<String, dynamic>> checkBatchDeliveryEligibility({
    required List<String> storeIds,
    String? addressId,
    double? latitude,
    double? longitude,
    String? requestKey,
  }) async {
    final cleanIds = storeIds
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .take(30)
        .toList();
    if (cleanIds.isEmpty) {
      return const {'results': []};
    }

    final isAuthed = _client.isAuthenticated;
    final endpoint = isAuthed
        ? '/orders/delivery-eligibility/batch'
        : '/stores/delivery-eligibility/batch';
    final body = <String, dynamic>{'storeIds': cleanIds};
    if (isAuthed && addressId != null && addressId.trim().isNotEmpty) {
      body['addressId'] = addressId.trim();
    } else if (latitude != null && longitude != null) {
      body['latitude'] = latitude;
      body['longitude'] = longitude;
    }
    if (requestKey != null && requestKey.trim().isNotEmpty) {
      body['requestKey'] = requestKey.trim();
    }

    final response = await _client.post(endpoint, body: body);
    final data = response['data'] ?? response;
    return data is Map ? Map<String, dynamic>.from(data) : const {'results': []};
  }

  /// Danh sách các gói thuê nút bấm thông minh
  Future<List<dynamic>> getRentalPackages() async {
    final response = await _client.get(ApiConfig.rentalPackages);
    final data = response['data'] ?? response;
    if (data is List) return data;
    if (data is Map && data['items'] is List) return data['items'] as List;
    if (response['items'] is List) return response['items'] as List;
    return [];
  }

  /// Đặt thuê gói nút bấm IoT (khớp CreateRentalOrderDto + bắt buộc X-Idempotency-Key)
  Future<Map<String, dynamic>> orderRentalPackage({
    required String packageId,
    int months = 1,
    String? deliveryAddress,
    String? idempotencyKey,
  }) async {
    final safeMonths = months.clamp(1, 12);
    final body = <String, dynamic>{
      'packageId': int.tryParse(packageId) ?? packageId,
      'monthsRented': safeMonths,
    };
    final key =
        idempotencyKey ??
        'rent_${DateTime.now().microsecondsSinceEpoch}_$packageId';

    final response = await _client.post(
      ApiConfig.rentalOrder,
      headers: {'X-Idempotency-Key': key},
      body: body,
    );
    final data = response['data'] ?? response;
    return data is Map
        ? Map<String, dynamic>.from(data)
        : <String, dynamic>{'data': data};
  }

  /// Danh sách gói thiết bị đang thuê của người dùng
  Future<List<dynamic>> getMyRentals() async {
    final response = await _client.get(ApiConfig.myRentals);
    final data = response['data'] ?? response;
    if (data is List) return data;
    if (data is Map && data['items'] is List) return data['items'] as List;
    return [];
  }

  /// Xem số dư ví doanh thu cửa hàng
  Future<Map<String, dynamic>> getStoreWallet() async {
    final response = await _client.get(ApiConfig.storeWallet);
    return response['data'] ?? response;
  }

  /// Lịch sử giao dịch ví cửa hàng
  Future<List<dynamic>> getStoreTransactions() async {
    final response = await _client.get(ApiConfig.storeWalletTransactions);
    final data = response['data'] ?? response;
    if (data is List) return data;
    return [];
  }

  /// Yêu cầu rút tiền về tài khoản ngân hàng (yêu cầu X-Idempotency-Key & số tiền nguyên >= 50.000đ)
  Future<Map<String, dynamic>> requestWithdrawal(
    int amount, {
    String? idempotencyKey,
  }) async {
    final key =
        idempotencyKey ?? 'wd_${DateTime.now().microsecondsSinceEpoch}_$amount';
    final response = await _client.post(
      ApiConfig.storeWalletWithdrawals,
      headers: {'X-Idempotency-Key': key},
      body: {'amount': amount},
    );
    return Map<String, dynamic>.from(response['data'] ?? response);
  }

  /// Danh sách yêu cầu rút tiền của cửa hàng (GET /store/wallet/withdrawals)
  Future<List<Map<String, dynamic>>> getStoreWithdrawals({
    int page = 1,
    int pageSize = 20,
    String? status,
  }) async {
    final query = <String, dynamic>{'page': page, 'pageSize': pageSize};
    if (status != null && status.isNotEmpty) query['status'] = status;
    final response = await _client.get(
      ApiConfig.storeWalletWithdrawals,
      queryParams: query,
    );
    final data = response['data'];
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return const [];
  }

  /// Đồng bộ trạng thái chi trả lệnh rút tiền từ PayOS (POST /store/wallet/withdrawals/:id/sync-status)
  Future<Map<String, dynamic>> syncWithdrawalStatus(String id) async {
    final response = await _client.post(
      ApiConfig.storeWalletWithdrawalSync(Uri.encodeComponent(id)),
    );
    return Map<String, dynamic>.from(response['data'] ?? response);
  }

  /// Thiết lập tài khoản ngân hàng nhận tiền quyết toán (khớp UpdateBankAccountDto backend)
  Future<Map<String, dynamic>> updateBankAccount({
    required String bankBin,
    required String bankName,
    required String bankAccountNumber,
    required String bankAccountHolder,
  }) async {
    final response = await _client.put(
      ApiConfig.storeWalletBankAccount,
      body: {
        'bankBin': bankBin.trim(),
        'bankName': bankName.trim(),
        'bankAccountNumber': bankAccountNumber.trim(),
        'bankAccountHolder': bankAccountHolder.trim(),
      },
    );
    return Map<String, dynamic>.from(response['data'] ?? response);
  }
}
