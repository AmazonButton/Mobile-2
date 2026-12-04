import 'dart:convert';
import 'dart:math' as math;
import 'package:http/http.dart' as http;
import 'api_client.dart';

class GoongService {
  static const _key = String.fromEnvironment('GOONG_API_KEY');
  static final _cache = <String, (double, double)>{};
  static final http.Client _http = http.Client();

  Future<(double, double)?> geocode(String address) async {
    final clean = address.trim();
    if (clean.isEmpty) return null;
    if (_cache.containsKey(clean)) return _cache[clean];
    try {
      Map<String, dynamic>? data;
      if (_key.isNotEmpty) {
        final response = await _http
            .get(
              Uri.https('rsapi.goong.io', '/Geocode', {
                'address': clean,
                'api_key': _key,
              }),
            )
            .timeout(const Duration(seconds: 12));
        if (response.statusCode == 200) {
          data = Map<String, dynamic>.from(jsonDecode(response.body));
        }
      }
      if (data == null || data['status'] != 'OK' || (data['results'] as List?)?.isEmpty != false) {
        final res = await ApiClient().get(
          '/maps/geocode?address=${Uri.encodeQueryComponent(clean)}',
        );
        data = Map<String, dynamic>.from(res['data'] ?? res);
      }
      if (data['status'] != 'OK' || (data['results'] as List).isEmpty) {
        return null;
      }
      final location = data['results'][0]['geometry']['location'];
      final point = (
        (location['lat'] as num).toDouble(),
        (location['lng'] as num).toDouble(),
      );
      _cache[clean] = point;
      return point;
    } catch (_) {
      return null;
    }
  }

  static double distanceKm((double, double) a, (double, double) b) {
    double rad(double n) => n * math.pi / 180;
    final h =
        math.pow(math.sin(rad(b.$1 - a.$1) / 2), 2) +
        math.cos(rad(a.$1)) *
            math.cos(rad(b.$1)) *
            math.pow(math.sin(rad(b.$2 - a.$2) / 2), 2);
    return 6371 * 2 * math.asin(math.sqrt(h.clamp(0, 1)));
  }
}
