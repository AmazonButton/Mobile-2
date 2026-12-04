import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'api_client.dart';

class VerifiedGpsPosition {
  final double latitude;
  final double longitude;
  final double accuracy;

  const VerifiedGpsPosition({
    required this.latitude,
    required this.longitude,
    required this.accuracy,
  });
}

class LocationGuardService {
  static const MethodChannel _channel = MethodChannel('smartorder/location');
  static const double geofenceRadiusMeters = 300.0;

  /// Yêu cầu quyền vị trí chính xác, lấy GPS thực tế và chặn Mock Location.
  static Future<VerifiedGpsPosition> getVerifiedLocation() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      throw ApiException(
        message: 'Tính năng kiểm tra GPS giao hàng chỉ hỗ trợ trên ứng dụng Android.',
        statusCode: 0,
      );
    }

    final status = await Permission.locationWhenInUse.request();
    if (!status.isGranted) {
      throw ApiException(
        message: 'Vui lòng cấp quyền vị trí chính xác (GPS) để xác nhận giao hàng.',
        statusCode: 0,
        errorCode: 'PERMISSION_DENIED',
      );
    }

    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>('getCurrentLocation');
      if (raw == null) {
        throw ApiException(
          message: 'Không lấy được tọa độ GPS hiện tại.',
          statusCode: 0,
        );
      }

      final isMock = raw['isMock'] == true;
      if (isMock) {
        throw ApiException(
          message:
              'Thiết bị đang bật giả lập vị trí (Mock Location). Vui lòng tắt để xác nhận giao hàng.',
          statusCode: 0,
          errorCode: 'MOCK_LOCATION_DETECTED',
        );
      }

      final lat = (raw['latitude'] as num?)?.toDouble();
      final lng = (raw['longitude'] as num?)?.toDouble();
      final acc = (raw['accuracy'] as num?)?.toDouble() ?? 0;
      if (lat == null || lng == null) {
        throw ApiException(
          message: 'Tọa độ GPS trả về không hợp lệ. Vui lòng thử lại.',
          statusCode: 0,
        );
      }

      return VerifiedGpsPosition(latitude: lat, longitude: lng, accuracy: acc);
    } on PlatformException catch (e) {
      throw ApiException(
        message: e.message ?? 'Không thể lấy vị trí GPS. Vui lòng kiểm tra lại GPS.',
        statusCode: 0,
        errorCode: e.code,
      );
    }
  }

  /// Khoảng cách Haversine (mét) giữa 2 tọa độ WGS-84.
  static double haversineMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const earthRadiusMeters = 6371000.0;
    final dLat = _toRadians(lat2 - lat1);
    final dLon = _toRadians(lon2 - lon1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_toRadians(lat1)) *
            math.cos(_toRadians(lat2)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return earthRadiusMeters * c;
  }

  static double _toRadians(double deg) => deg * math.pi / 180.0;
}
