import 'package:flutter/material.dart';
import '../constants/app_colors.dart';

enum DeviceStatus { online, warning, offline }

class DeviceModel {
  final String? productId;
  final int quantity;
  final String id;
  final String name;
  final String room;
  final String product;
  final String price;
  final int battery;
  final String badgeText;
  final String signal;
  final DeviceStatus status;
  final String wifiSsid;
  final String? imageUrl;
  final String? storeId;
  final String? storeName;
  final bool? canOrder;
  final String? inventoryState;
  final String? rentalId;
  final String? rentalStatus;
  final String? ipAddress;
  final String? firmwareVersion;
  final int? reportedBattery;
  final bool? paired;
  final DateTime? lastSeenAt;
  final DateTime? updatedAt;
  final DateTime? installedAt;
  final int? wifiRssi;
  final String? macAddress;

  /// Ngưỡng mất nhịp tim trực tuyến (2 phút không có gói tin heartbeat/telemetry)
  static const Duration heartbeatTtl = Duration(minutes: 2);

  /// Ngưỡng cảnh báo nút không phát sinh hoạt động kéo dài (24 giờ)
  static const Duration prolongedInactivityThreshold = Duration(hours: 24);

  String? get orderRestriction {
    if (inventoryState == 'RETURN_IN_TRANSIT') {
      return 'Nút đang chờ cửa hàng nhận lại';
    }
    if (inventoryState == 'RETURNED_RESTOCKED' || rentalStatus == 'RETURNED') {
      return 'Nút đã được trả lại';
    }
    if (rentalStatus == 'PENDING_HANDOVER') return 'Nút chưa được bàn giao';
    if (rentalStatus == 'PENDING_PAYMENT') return 'Chưa hoàn tất tiền cọc';
    if (canOrder == false) {
      return 'Nút đang tạm ngừng sử dụng. Vui lòng liên hệ cửa hàng';
    }
    return null;
  }

  const DeviceModel({
    this.productId,
    this.quantity = 1,
    required this.id,
    this.name = 'Nút thông minh',
    required this.room,
    this.product = 'Nhu yếu phẩm',
    this.price = 'Giá tiêu chuẩn',
    required this.battery,
    this.badgeText = '20L',
    this.signal = 'Rất tốt',
    required this.status,
    this.wifiSsid = '',
    this.imageUrl,
    this.storeId,
    this.storeName,
    this.canOrder,
    this.inventoryState,
    this.rentalId,
    this.rentalStatus,
    this.ipAddress,
    this.firmwareVersion,
    this.reportedBattery,
    this.paired,
    this.lastSeenAt,
    this.updatedAt,
    this.installedAt,
    this.wifiRssi,
    this.macAddress,
  });

  /// Backward-compatible alias for room
  String get location => room;

  bool get hasWifiConfig => wifiSsid.trim().isNotEmpty;
  bool get hasNetworkLink =>
      hasWifiConfig ||
      (ipAddress?.trim().isNotEmpty ?? false) ||
      (macAddress?.trim().isNotEmpty ?? false);
  bool get isHardwarePaired =>
      paired ?? (hasWifiConfig || (ipAddress?.trim().isNotEmpty ?? false) || lastSeenAt != null);
  bool get isPairedAndOnline =>
      isHardwarePaired && isOnline && orderRestriction == null;

  bool get isOffline => status == DeviceStatus.offline;
  bool get isOnline => status != DeviceStatus.offline;

  /// Thời điểm hoạt động gần nhất được ghi nhận của thiết bị
  DateTime? get lastActivityAt => lastSeenAt ?? installedAt ?? updatedAt;

  /// Khoảng thời gian kể từ lần hoạt động gần nhất
  Duration? inactiveDuration([DateTime? now]) {
    final anchor = lastActivityAt;
    if (anchor == null) return null;
    final diff = (now ?? DateTime.now()).difference(anchor);
    return diff.isNegative ? Duration.zero : diff;
  }

  /// Đã từng có nhịp tim trực tuyến nhưng quá 2 phút chưa gửi lại
  bool isHeartbeatStale([DateTime? now]) {
    if (lastSeenAt == null) return false;
    return (now ?? DateTime.now()).difference(lastSeenAt!) >= heartbeatTtl;
  }

  /// Nút đã ghép nối hợp lệ nhưng quá 24 giờ chưa có tín hiệu / hoạt động mới
  bool isProlongedInactive([DateTime? now]) {
    if (!isHardwarePaired || orderRestriction != null) return false;
    final anchor = lastActivityAt;
    if (anchor == null) return false;
    return (now ?? DateTime.now()).difference(anchor) >=
        prolongedInactivityThreshold;
  }

  /// Thiết bị cần người dùng kiểm tra hoạt động (offline, mất heartbeat > 2p, không hoạt động > 24h, hoặc pin <= 20%)
  bool needsActivityAttention([DateTime? now]) {
    if (!isHardwarePaired || orderRestriction != null) return false;
    return isOffline ||
        isHeartbeatStale(now) ||
        isProlongedInactive(now) ||
        battery <= 20;
  }

  static String formatElapsedDuration(Duration diff) {
    if (diff.inMinutes < 1) return 'vừa xong';
    if (diff.inMinutes < 60) return '${diff.inMinutes} phút';
    if (diff.inHours < 24) return '${diff.inHours} giờ';
    return '${diff.inDays} ngày';
  }

  /// Chuỗi mô tả ngắn gọn thời gian mất tín hiệu / không hoạt động cho thẻ thiết bị & banner
  String? inactivitySummary([DateTime? now]) {
    if (!isHardwarePaired || orderRestriction != null) return null;
    final checkTime = now ?? DateTime.now();
    if (isHeartbeatStale(checkTime)) {
      final elapsed = formatElapsedDuration(checkTime.difference(lastSeenAt!));
      return 'Mất tín hiệu $elapsed';
    }
    if (isOffline) {
      final dur = inactiveDuration(checkTime);
      if (dur != null && dur.inMinutes >= 2) {
        return 'Mất tín hiệu ${formatElapsedDuration(dur)}';
      }
      return 'Mất kết nối Wi-Fi';
    }
    if (isProlongedInactive(checkTime)) {
      final dur = inactiveDuration(checkTime)!;
      return 'Không hoạt động ${formatElapsedDuration(dur)}';
    }
    return null;
  }

  Color get batteryColor {
    if (isOffline || battery <= 15) {
      return AppColors.danger;
    }
    if (battery <= 30) {
      return AppColors.warning;
    }
    return AppColors.success;
  }

  Color get statusBgColor {
    if (isOffline || battery <= 15) {
      return AppColors.dangerLight;
    }
    if (battery <= 30) {
      return AppColors.warningLight;
    }
    return AppColors.successLight;
  }

  String get batteryText => isOffline ? 'Offline' : '$battery%';

  DeviceModel copyWith({
    String? productId,
    int? quantity,
    String? id,
    String? name,
    String? room,
    String? product,
    String? price,
    int? battery,
    String? badgeText,
    String? signal,
    DeviceStatus? status,
    String? wifiSsid,
    String? imageUrl,
    String? storeId,
    String? storeName,
    bool? canOrder,
    String? inventoryState,
    String? rentalId,
    String? rentalStatus,
    String? ipAddress,
    String? firmwareVersion,
    int? reportedBattery,
    bool? paired,
    DateTime? lastSeenAt,
    DateTime? updatedAt,
    DateTime? installedAt,
    int? wifiRssi,
    String? macAddress,
  }) {
    return DeviceModel(
      productId: productId ?? this.productId,
      quantity: quantity ?? this.quantity,
      id: id ?? this.id,
      name: name ?? this.name,
      room: room ?? this.room,
      product: product ?? this.product,
      price: price ?? this.price,
      battery: battery ?? this.battery,
      badgeText: badgeText ?? this.badgeText,
      signal: signal ?? this.signal,
      status: status ?? this.status,
      wifiSsid: wifiSsid ?? this.wifiSsid,
      imageUrl: imageUrl ?? this.imageUrl,
      storeId: storeId ?? this.storeId,
      storeName: storeName ?? this.storeName,
      canOrder: canOrder ?? this.canOrder,
      inventoryState: inventoryState ?? this.inventoryState,
      rentalId: rentalId ?? this.rentalId,
      rentalStatus: rentalStatus ?? this.rentalStatus,
      ipAddress: ipAddress ?? this.ipAddress,
      firmwareVersion: firmwareVersion ?? this.firmwareVersion,
      reportedBattery: reportedBattery ?? this.reportedBattery,
      paired: paired ?? this.paired,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
      updatedAt: updatedAt ?? this.updatedAt,
      installedAt: installedAt ?? this.installedAt,
      wifiRssi: wifiRssi ?? this.wifiRssi,
      macAddress: macAddress ?? this.macAddress,
    );
  }

  static String? _imageOf(Map? product) {
    if (product == null) return null;
    String? valid(dynamic value) {
      if (value is! String) return null;
      final uri = Uri.tryParse(value.trim());
      return uri != null &&
              (uri.scheme == 'https' || uri.scheme == 'http') &&
              uri.host.isNotEmpty
          ? value.trim()
          : null;
    }

    final direct = valid(product['imageUrl']) ?? valid(product['thumbnailUrl']);
    if (direct != null) return direct;
    final images = product['images'];
    if (images is List) {
      for (final image in [
        ...images.where((e) => e is Map && e['isThumbnail'] == true),
        ...images,
      ]) {
        final url = valid(image is Map ? image['imageUrl'] : image);
        if (url != null) return url;
      }
    }
    return null;
  }

  factory DeviceModel.fromJson(Map<String, dynamic> json) {
    final rawStatus = (json['status'] ?? 'ACTIVE').toString().toUpperCase();
    final hasRawBattery =
        json['batteryLevel'] != null || json['battery'] != null;
    final rawBattery = json['batteryLevel'] ?? json['battery'] ?? 100;
    final int batteryInt = rawBattery is int
        ? rawBattery
        : (int.tryParse(rawBattery.toString()) ?? 100);
    final int? reportedBattery = hasRawBattery ? batteryInt : null;

    const offlineStatuses = {
      'OFFLINE',
      'DISABLED',
      'INACTIVE',
      'UNASSIGNED',
      'PENDING',
      'LOCKED',
      'RETIRED',
      'SUSPENDED',
      'RETURNED',
    };
    final rawLastSeen = json['lastSeenAt'] ?? json['lastHeartbeatAt'];
    final DateTime? lastSeenAt = rawLastSeen is String
        ? DateTime.tryParse(rawLastSeen)
        : null;
    final rawUpdatedAt = json['updatedAt'] ?? json['updated_at'];
    final DateTime? updatedAt = rawUpdatedAt is String
        ? DateTime.tryParse(rawUpdatedAt)
        : null;
    final rawInstalledAt =
        json['installedAt'] ??
        json['installed_at'] ??
        (json['rental'] is Map ? json['rental']['startDate'] : null);
    final DateTime? installedAt = rawInstalledAt is String
        ? DateTime.tryParse(rawInstalledAt)
        : null;
    final bool staleHeartbeat =
        lastSeenAt != null &&
        DateTime.now().difference(lastSeenAt) >= heartbeatTtl;

    DeviceStatus status = DeviceStatus.online;
    if (offlineStatuses.contains(rawStatus) ||
        json['isOnline'] == false ||
        staleHeartbeat) {
      status = DeviceStatus.offline;
    } else if (batteryInt <= 20) {
      status = DeviceStatus.warning;
    }

    final id =
        json['deviceId']?.toString() ?? json['id']?.toString() ?? 'ESP32';
    final name =
        json['buttonName']?.toString() ??
        json['name']?.toString() ??
        json['customName']?.toString() ??
        'Nút thông minh';
    final room =
        json['roomLocation']?.toString() ??
        json['room']?.toString() ??
        json['location']?.toString() ??
        'Khu vực trong nhà';

    String product = 'Nhu yếu phẩm';
    String price = 'Giá tiêu chuẩn';
    String badge = '20L';

    final rawProds = json['products'] ?? json['buttonProducts'];
    if (rawProds is List && rawProds.isEmpty) {
      product = 'Chưa gán sản phẩm';
      price = '';
      badge = '';
    }
    if (rawProds is List && rawProds.isNotEmpty) {
      final bp = rawProds.first;
      if (bp is Map) {
        final p = bp['product'];
        if (p is Map) {
          product =
              p['productName']?.toString() ?? p['name']?.toString() ?? product;
          final pPrice = p['basePrice'] ?? p['price'];
          if (pPrice != null) {
            final pStr = pPrice.toString();
            price = pStr.endsWith('đ') ? pStr : '$pStrđ';
          }
        } else {
          product =
              bp['productName']?.toString() ??
              bp['name']?.toString() ??
              product;
          final bPrice = bp['basePrice'] ?? bp['price'];
          if (bPrice != null) {
            final bStr = bPrice.toString();
            price = bStr.endsWith('đ') ? bStr : '$bStrđ';
          }
        }
      }
    } else if (json['product'] != null) {
      product = json['product'].toString();
    } else if (json['productName'] != null) {
      product = json['productName'].toString();
    }

    if (json['price'] != null) {
      final pr = json['price'].toString();
      price = pr.endsWith('đ') ? pr : '$prđ';
    }

    if (json['badgeText'] != null) {
      badge = json['badgeText'].toString();
    } else if (product.contains('Gas')) {
      badge = '12kg';
    } else if (product.contains('500ml') || product.contains('Aquafina')) {
      badge = '24 chai';
    } else if (product.contains('20L') || product.contains('19L')) {
      badge = '20L';
    }

    final signal =
        json['signal']?.toString() ??
        (status == DeviceStatus.online ? 'Rất tốt' : 'Mất tín hiệu');
    final wifi =
        json['wifiSsid']?.toString() ??
        json['wifi']?.toString() ??
        '';
    final assigned =
        rawProds is List && rawProds.isNotEmpty && rawProds.first is Map
        ? rawProds.first as Map
        : null;
    final assignedProduct = assigned?['product'] is Map
        ? assigned!['product'] as Map
        : json['product'] is Map
        ? json['product'] as Map
        : null;
    final img =
        _imageOf(assignedProduct) ??
        _imageOf(assigned) ??
        _imageOf(json) ??
        json['productImageUrl']?.toString();

    final rawRssi = json['wifiRSSI'] ?? json['wifiRssi'] ?? json['rssi'];
    final int? wifiRssi = rawRssi is int
        ? rawRssi
        : int.tryParse(rawRssi?.toString() ?? '');
    final ipAddress = json['ipAddress']?.toString().trim();
    final macAddress = (json['macAddress'] ?? json['mac'])?.toString().trim();
    final explicitPaired = json['isBlePaired'] == true || json['isPaired'] == true;
    final hasLinkEvidence =
        wifi.trim().isNotEmpty ||
        (ipAddress != null && ipAddress.isNotEmpty) ||
        lastSeenAt != null;
    final storeIdStr =
        json['storeId']?.toString() ?? json['store']?['storeId']?.toString();
    final invState = json['inventoryState']?.toString().toUpperCase() ?? '';
    final rentalStatusStr =
        (json['rentalStatus'] ??
                (json['rental'] is Map ? json['rental']['status'] : null))
            ?.toString()
            .toUpperCase() ??
        '';
    final hasStoreRentalActivation =
        rawStatus == 'ACTIVE' &&
        invState == 'IN_CUSTOMER_CUSTODY' &&
        rentalStatusStr == 'ACTIVE' &&
        storeIdStr != null &&
        storeIdStr.trim().isNotEmpty &&
        json['canOrder'] == true;

    return DeviceModel(
      canOrder: json['canOrder'] is bool ? json['canOrder'] as bool : null,
      inventoryState: json['inventoryState']?.toString(),
      rentalId: json['rentalId']?.toString(),
      rentalStatus:
          json['rentalStatus']?.toString() ??
          (json['rental'] is Map ? json['rental']['status']?.toString() : null),
      productId: rawProds is List && rawProds.isNotEmpty
          ? rawProds.first['productId']?.toString()
          : null,
      quantity: rawProds is List && rawProds.isNotEmpty
          ? int.tryParse(rawProds.first['quantity'].toString()) ?? 1
          : 1,
      id: id,
      name: name,
      room: room,
      product: product,
      price: price,
      battery: batteryInt,
      badgeText: badge,
      signal: signal,
      status: status,
      wifiSsid: wifi,
      imageUrl: img,
      storeId: storeIdStr,
      storeName:
          json['store']?['storeName']?.toString() ??
          json['store']?['name']?.toString() ??
          json['storeName']?.toString(),
      ipAddress: (ipAddress != null && ipAddress.isNotEmpty) ? ipAddress : null,
      firmwareVersion: json['firmwareVersion']?.toString(),
      reportedBattery: reportedBattery,
      paired: explicitPaired || hasLinkEvidence || hasStoreRentalActivation,
      lastSeenAt: lastSeenAt,
      updatedAt: updatedAt,
      installedAt: installedAt,
      wifiRssi: wifiRssi,
      macAddress: (macAddress != null && macAddress.isNotEmpty) ? macAddress : null,
    );
  }

  static List<DeviceModel> get sampleDevices => const [
    DeviceModel(
      id: 'btn-1',
      name: 'Nút Bếp',
      room: 'Khu vực Bếp ăn',
      product: 'Nước Lavie 20L',
      price: '65.000đ',
      battery: 85,
      badgeText: '20L',
      signal: 'Rất tốt',
      status: DeviceStatus.online,
      wifiSsid: 'Home_Network_5G',
    ),
    DeviceModel(
      id: 'btn-2',
      name: 'Nút Phòng Khách',
      room: 'Bàn trà sofa',
      product: 'Aquafina 500ml · 24 chai',
      price: '98.000đ',
      battery: 15,
      badgeText: '24 chai',
      signal: 'Ổn định',
      status: DeviceStatus.warning,
      wifiSsid: 'Home_Network_5G',
    ),
    DeviceModel(
      id: 'btn-3',
      name: 'Nút Ban Công',
      room: 'Khu vực Ban công',
      product: 'Gas Petrolimex 12kg',
      price: '380.000đ',
      battery: 90,
      badgeText: '12kg',
      signal: 'Rất tốt',
      status: DeviceStatus.online,
      wifiSsid: 'Home_Network_5G',
    ),
  ];
}
