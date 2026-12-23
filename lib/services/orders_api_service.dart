import '../models/page_result.dart';
import '../models/order_timeline_entry.dart';
import 'stock_service.dart';
import 'products_api_service.dart';
import '../models/order_model.dart';
import 'api_client.dart';
import 'api_config.dart';

class OrdersApiService {
  static final OrdersApiService _instance = OrdersApiService._internal();
  factory OrdersApiService() => _instance;
  OrdersApiService._internal();

  final ApiClient _client = ApiClient();
  final Set<String> _ordering = {};

  /// Lấy danh sách lịch sử đơn hàng của người dùng (giới hạn tối đa 10 trang tránh lặp vô hạn)
  Future<List<OrderModel>> getOrders({String? status, int maxPages = 10}) async {
    final orders = <String, OrderModel>{};
    var page = 1;
    while (page <= maxPages) {
      final batch = await getOrdersPage(page: page, status: status);
      for (final order in batch.items) {
        orders[order.id] = order;
      }
      if (!batch.hasNextPage) return orders.values.toList();
      page++;
    }
    return orders.values.toList();
  }

  Future<PageResult<OrderModel>> getOrdersPage({
    int page = 1,
    int pageSize = 20,
    String? status,
    String? paymentStatus,
    DateTime? fromDate,
    DateTime? toDate,
  }) async {
    final query = <String, dynamic>{
      'page': page,
      'pageSize': pageSize,
      'paymentStatus': ?paymentStatus,
      if (fromDate != null) 'fromDate': fromDate.toUtc().toIso8601String(),
      if (toDate != null) 'toDate': toDate.toUtc().toIso8601String(),
    };
    if (status != null && status.isNotEmpty) query['status'] = status;

    final response = await _client.get(ApiConfig.orders, queryParams: query);
    final batch = PageResult<Map<String, dynamic>>.fromResponse(
      response,
      (row) => row,
      requestedPage: page,
      pageSize: pageSize,
    );
    final data = batch.items;
    {
      // Older order responses omit images; resolve via 3-min cached product map
      // only if any order line is missing an image.
      final needsCatalog = data.any((raw) {
        final items = raw['items'] is List ? raw['items'] : raw['orderItems'];
        if (items is! List) return false;
        return items.any((line) {
          if (line is! Map) return false;
          final nested = line['product'];
          final hasImg =
              (line['imageUrl'] ?? line['thumbnailUrl']) != null ||
              (nested is Map &&
                  (nested['imageUrl'] ?? nested['thumbnailUrl']) != null);
          return !hasImg;
        });
      });
      var catalog = <String, Map>{};
      if (needsCatalog) {
        try {
          catalog = await ProductsApiService()
              .getProductMapCached()
              .timeout(const Duration(milliseconds: 800), onTimeout: () => {});
        } catch (_) {
          // Product lookup must not prevent customers from viewing their orders.
        }
      }
      final orders = data.map((raw) {
        final item = Map<String, dynamic>.from(raw);
        final key = item['items'] is List ? 'items' : 'orderItems';
        final items = item[key];
        if (items is List) {
          item[key] = items.map((line) {
            if (line is! Map) return line;
            final copy = Map<String, dynamic>.from(line);
            final nested = copy['product'];
            final id =
                copy['productId'] ??
                (nested is Map ? nested['productId'] ?? nested['id'] : null);
            final product = id == null ? null : catalog[id.toString()];
            if (product != null) {
              copy['product'] = {
                ...product,
                if (nested is Map) ...nested,
                'imageUrl': product['imageUrl'] ?? product['thumbnailUrl'],
                'images': product['images'],
              };
            }
            return copy;
          }).toList();
        }
        return OrderModel.fromJson(item);
      }).toList();
      return PageResult(
        items: orders,
        page: batch.page,
        pageSize: batch.pageSize,
        totalItems: batch.totalItems,
        hasNextPage: batch.hasNextPage,
      );
    }
  }

  Future<List<OrderTimelineEntry>> getTimeline(String id) async {
    final response = await _client.get(
      '/orders/${Uri.encodeComponent(id)}/timeline',
    );
    final rows = response['data']?['timeline'];
    if (rows is! List) {
      throw const FormatException('Không thể tải lịch sử đơn hàng');
    }
    final entries = rows
        .map<OrderTimelineEntry>(
          (row) => OrderTimelineEntry.fromJson(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList();
    entries.sort(
      (a, b) => (a.timestamp ?? DateTime.fromMillisecondsSinceEpoch(0))
          .compareTo(b.timestamp ?? DateTime.fromMillisecondsSinceEpoch(0)),
    );
    return entries;
  }

  /// Lấy thông tin chi tiết một đơn hàng theo ID
  Future<Map<String, dynamic>> getOrderById(String id) async {
    final response = await _client.get(ApiConfig.orderDetail(id));
    return response['data'] ?? response;
  }

  /// Đặt hàng siêu tốc 1 chạm bằng deviceId của nút bấm IoT (hỗ trợ addressId & X-Idempotency-Key)
  Future<Map<String, dynamic>> quickReorder({
    required String deviceId,
    String? addressId,
    String? idempotencyKey,
  }) async {
    final id = deviceId.trim();
    if (!_ordering.add(id)) {
      throw ApiException(message: 'Đang xử lý đặt hàng', statusCode: 409);
    }
    try {
      await StockService.instance.verify(id);
      final key =
          (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
          ? idempotencyKey.trim()
          : 'app-ord-${DateTime.now().microsecondsSinceEpoch}';
      final body = <String, dynamic>{
        'deviceId': id,
        if (addressId != null && addressId.trim().isNotEmpty)
          'addressId': addressId.trim(),
        'idempotencyKey': key,
      };
      final response = await _client.post(
        ApiConfig.ordersQuickReorder,
        headers: {'X-Idempotency-Key': key},
        body: body,
      );
      await StockService.instance.refreshDevice(id, force: true);
      return response;
    } catch (error) {
      await StockService.instance.refreshDevice(id, force: true);
      if (error is ApiException &&
          error.errorCode != 'MOBILE_STOCK_UNAVAILABLE' &&
          (error.message.contains('P0007') ||
              error.message.toLowerCase().contains('không đủ tồn kho'))) {
        throw ApiException(
          message:
              'Sản phẩm vừa hết hoặc không đủ số lượng. Vui lòng kiểm tra lại tồn kho.',
          statusCode: error.statusCode,
          errorCode: 'MOBILE_STOCK_UNAVAILABLE',
        );
      }
      rethrow;
    } finally {
      _ordering.remove(id);
    }
  }

  /// Hủy đơn hàng với lý do cụ thể
  Future<Map<String, dynamic>> cancelOrder(String id, {String? reason}) async {
    final response = await _client.post(
      ApiConfig.orderCancel(id),
      body: {if (reason != null && reason.isNotEmpty) 'reason': reason},
    );
    return response;
  }

  /// Cập nhật trạng thái đơn hàng (khớp UpdateOrderStatusDto: status + optional reason)
  Future<Map<String, dynamic>> updateOrderStatus(
    String id, {
    required String status,
    String? note,
  }) async {
    final trimmedNote = note?.trim();
    final response = await _client.patch(
      ApiConfig.orderStatus(id),
      body: {
        'status': status,
        if (trimmedNote != null && trimmedNote.isNotEmpty) 'reason': trimmedNote,
      },
    );
    return response['data'] is Map<String, dynamic>
        ? response['data'] as Map<String, dynamic>
        : response;
  }

  /// Tính phí giao hàng Goong 5km freeship trực tiếp từ Backend (khớp DeliveryQuoteDto)
  Future<Map<String, dynamic>> getDeliveryQuote({
    required String deviceId,
    String? addressId,
  }) async {
    final response = await _client.post(
      ApiConfig.ordersDeliveryQuote,
      body: {
        'deviceId': deviceId.trim(),
        if (addressId != null && addressId.trim().isNotEmpty)
          'addressId': addressId.trim(),
      },
    );
    return response['data'] is Map<String, dynamic>
        ? response['data'] as Map<String, dynamic>
        : response;
  }

  /// Giả lập sự kiện nút bấm vật lý tạo đơn hàng
  Future<Map<String, dynamic>> simulateButtonPress({
    required String deviceId,
    String eventType = 'SINGLE_PRESS',
  }) async {
    final response = await _client.post(
      ApiConfig.ordersSimulatePress,
      body: {'deviceId': deviceId, 'eventType': eventType},
    );
    return response;
  }

  /// Đặt hàng trực tiếp từ cửa hàng (Storefront Checkout không cần nút IoT)
  Future<Map<String, dynamic>> createStorefrontOrder({
    required Map<String, dynamic> body,
    String? idempotencyKey,
  }) async {
    final key =
        (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
        ? idempotencyKey.trim()
        : 'sf_${DateTime.now().microsecondsSinceEpoch}';
    final response = await _client.post(
      ApiConfig.storefrontOrders,
      headers: {'X-Idempotency-Key': key},
      body: body,
    );
    return response is Map<String, dynamic>
        ? response
        : <String, dynamic>{'data': response};
  }

  /// Hàng đợi giao hàng của cửa hàng (GET /orders/delivery-queue)
  Future<List<OrderModel>> getDeliveryQueue({
    int page = 1,
    int pageSize = 30,
  }) async {
    final response = await _client.get(
      ApiConfig.ordersDeliveryQueue,
      queryParams: {'page': page, 'pageSize': pageSize},
    );
    final raw = response['data'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => OrderModel.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// Nhận giao đơn hàng (POST /orders/:id/claim)
  Future<Map<String, dynamic>> claimOrder(String id) async {
    final response = await _client.post(ApiConfig.orderClaim(id));
    return Map<String, dynamic>.from(response['data'] ?? response);
  }

  /// Chủ quán tiếp quản giao hàng (POST /orders/:id/takeover-delivery)
  Future<Map<String, dynamic>> takeoverDelivery(String id) async {
    final response = await _client.post(ApiConfig.orderTakeoverDelivery(id));
    return Map<String, dynamic>.from(response['data'] ?? response);
  }

  /// Xác nhận đã giao hàng kèm ảnh POD & GPS (khớp DeliverOrderDto)
  Future<Map<String, dynamic>> deliverOrder(
    String id, {
    required String paymentMethod,
    num? collectedAmount,
    String? podImageUrl,
    String? podObjectKey,
    double? driverLatitude,
    double? driverLongitude,
  }) async {
    final response = await _client.post(
      ApiConfig.orderDeliver(id),
      body: {
        'status': 'DELIVERED',
        'paymentMethod': paymentMethod,
        'collectedAmount': ?collectedAmount,
        if (podImageUrl != null && podImageUrl.trim().isNotEmpty)
          'podImageUrl': podImageUrl.trim(),
        if (podObjectKey != null && podObjectKey.trim().isNotEmpty)
          'podObjectKey': podObjectKey.trim(),
        if (driverLatitude != null) 'driverLatitude': driverLatitude,
        if (driverLongitude != null) 'driverLongitude': driverLongitude,
        'deliveredAt': DateTime.now().toUtc().toIso8601String(),
      },
    );
    return Map<String, dynamic>.from(response['data'] ?? response);
  }

  /// Ghi nhận giao hàng thất bại (khớp DeliveryFailureDto)
  Future<Map<String, dynamic>> failDelivery(
    String id, {
    required String failureReasonCode,
    String? failureNote,
    required String evidenceImageUrl,
  }) async {
    final response = await _client.post(
      ApiConfig.orderFailDelivery(id),
      body: {
        'failureReasonCode': failureReasonCode.trim(),
        if (failureNote != null && failureNote.trim().isNotEmpty)
          'failureNote': failureNote.trim(),
        'evidenceImageUrl': evidenceImageUrl.trim(),
      },
    );
    return Map<String, dynamic>.from(response['data'] ?? response);
  }

  /// Lấy URL xem ảnh xác thực giao hàng POD (GET /orders/:id/pod-view)
  Future<Map<String, dynamic>> getPodViewUrl(String id) async {
    final response = await _client.get(ApiConfig.orderPodView(id));
    return Map<String, dynamic>.from(response['data'] ?? response);
  }
}
