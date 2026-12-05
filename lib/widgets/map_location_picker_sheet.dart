import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/address_prediction.dart';
import '../services/address_service.dart';
import '../services/location_guard_service.dart';

class MapPickerResult {
  final double latitude;
  final double longitude;
  final String? address;

  const MapPickerResult({
    required this.latitude,
    required this.longitude,
    this.address,
  });
}

/// Interactive pure-Flutter map picker (OSM tiles + Goong/OSM search & reverse geocode).
/// Works for both Customer delivery address and Store location without extra native plugins.
class MapLocationPickerSheet extends StatefulWidget {
  final double initialLatitude;
  final double initialLongitude;
  final String? initialAddress;
  final String title;

  const MapLocationPickerSheet({
    super.key,
    required this.initialLatitude,
    required this.initialLongitude,
    this.initialAddress,
    this.title = 'Chọn vị trí trên bản đồ',
  });

  static Future<MapPickerResult?> show(
    BuildContext context, {
    double? initialLatitude,
    double? initialLongitude,
    String? initialAddress,
    String title = 'Chọn vị trí trên bản đồ',
  }) {
    final lat = (initialLatitude != null &&
            initialLatitude.isFinite &&
            initialLatitude != 0)
        ? initialLatitude
        : 10.8529; // QTSC / Trung My Tay default
    final lng = (initialLongitude != null &&
            initialLongitude.isFinite &&
            initialLongitude != 0)
        ? initialLongitude
        : 106.6295;
    return Navigator.of(context).push<MapPickerResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => MapLocationPickerSheet(
          initialLatitude: lat,
          initialLongitude: lng,
          initialAddress: initialAddress,
          title: title,
        ),
      ),
    );
  }

  @override
  State<MapLocationPickerSheet> createState() => _MapLocationPickerSheetState();
}

class _MapLocationPickerSheetState extends State<MapLocationPickerSheet> {
  static const _brandBlue = Color(0xFF0E6BA8);
  static const double _tileSize = 256.0;

  late double _lat;
  late double _lng;
  int _zoom = 16;
  String _resolvedAddress = '';
  bool _resolving = false;
  bool _gpsBusy = false;
  bool _dragging = false;

  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _reverseTimer;
  Timer? _searchTimer;
  List<AddressPrediction> _predictions = [];

  @override
  void initState() {
    super.initState();
    _lat = widget.initialLatitude.clamp(-85.0, 85.0);
    _lng = widget.initialLongitude.clamp(-180.0, 180.0);
    _resolvedAddress = widget.initialAddress?.trim() ?? '';
    if (_resolvedAddress.isEmpty) {
      _scheduleReverseGeocode();
    }
  }

  @override
  void dispose() {
    _reverseTimer?.cancel();
    _searchTimer?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  double _lngToWorldX(double lng, int z) {
    final scale = (1 << z) * _tileSize;
    return ((lng + 180.0) / 360.0) * scale;
  }

  double _latToWorldY(double lat, int z) {
    final scale = (1 << z) * _tileSize;
    final sinLat = math.sin(lat * math.pi / 180.0).clamp(-0.9999, 0.9999);
    final yNorm = 0.5 - math.log((1 + sinLat) / (1 - sinLat)) / (4 * math.pi);
    return yNorm * scale;
  }

  double _worldXToLng(double x, int z) {
    final scale = (1 << z) * _tileSize;
    return (x / scale) * 360.0 - 180.0;
  }

  double _worldYToLat(double y, int z) {
    final scale = (1 << z) * _tileSize;
    final n = math.pi - 2.0 * math.pi * (y / scale);
    return (180.0 / math.pi) * math.atan(0.5 * (math.exp(n) - math.exp(-n)));
  }

  void _panBy(Offset delta) {
    final cx = _lngToWorldX(_lng, _zoom) - delta.dx;
    final cy = _latToWorldY(_lat, _zoom) - delta.dy;
    setState(() {
      _lat = _worldYToLat(cy, _zoom).clamp(-85.0, 85.0);
      _lng = _worldXToLng(cx, _zoom).clamp(-180.0, 180.0);
    });
  }

  void _scheduleReverseGeocode() {
    _reverseTimer?.cancel();
    _reverseTimer = Timer(const Duration(milliseconds: 400), () async {
      if (!mounted) return;
      setState(() => _resolving = true);
      final addr = await AddressService.reverseGeocode(_lat, _lng);
      if (!mounted) return;
      setState(() {
        _resolving = false;
        if (addr != null && addr.isNotEmpty) {
          _resolvedAddress = addr;
        }
      });
    });
  }

  Future<void> _goToCurrentGps() async {
    if (_gpsBusy) return;
    setState(() => _gpsBusy = true);
    try {
      final pos = await LocationGuardService.getVerifiedLocation();
      if (!mounted) return;
      setState(() {
        _lat = pos.latitude;
        _lng = pos.longitude;
        _zoom = 17;
      });
      _scheduleReverseGeocode();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          content: Text('Không lấy được GPS hiện tại: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _gpsBusy = false);
    }
  }

  void _onSearchChanged(String q) {
    _searchTimer?.cancel();
    if (q.trim().length < 2) {
      setState(() => _predictions = []);
      return;
    }
    _searchTimer = Timer(const Duration(milliseconds: 350), () async {
      try {
        final list = await AddressService.autocomplete(q);
        if (!mounted) return;
        setState(() => _predictions = list);
      } catch (_) {}
    });
  }

  Future<void> _selectPrediction(AddressPrediction p) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _predictions = [];
      _searchCtrl.text = p.fullAddress;
      _resolving = true;
    });
    try {
      final model = await AddressService.resolvePrediction(p);
      if (!mounted) return;
      if (model.latitude != null && model.longitude != null) {
        setState(() {
          _lat = model.latitude!;
          _lng = model.longitude!;
          _zoom = 17;
          _resolvedAddress = model.fullAddress.isNotEmpty
              ? model.fullAddress
              : p.fullAddress;
          _resolving = false;
        });
        return;
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        _resolvedAddress = p.fullAddress;
        _resolving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final maxTile = 1 << _zoom;
    final centerX = _lngToWorldX(_lng, _zoom);
    final centerY = _latToWorldY(_lat, _zoom);
    final centerTileX = (centerX / _tileSize).floor();
    final centerTileY = (centerY / _tileSize).floor();

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0,
        title: Text(
          widget.title,
          style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
        ),
      ),
      body: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
            child: Column(
              children: [
                TextField(
                  controller: _searchCtrl,
                  onChanged: _onSearchChanged,
                  decoration: InputDecoration(
                    hintText: 'Tìm địa điểm (VD: FPT University, QTSC...)',
                    prefixIcon: const Icon(LucideIcons.search, size: 18),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _predictions = []);
                            },
                            icon: const Icon(LucideIcons.x, size: 16),
                          )
                        : null,
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                final h = constraints.maxHeight;
                final tiles = <Widget>[];
                for (var dx = -2; dx <= 2; dx++) {
                  for (var dy = -2; dy <= 2; dy++) {
                    final tx = (centerTileX + dx) % maxTile;
                    final ty = centerTileY + dy;
                    if (ty < 0 || ty >= maxTile) continue;
                    final normalizedTx = tx < 0 ? tx + maxTile : tx;
                    final left =
                        (centerTileX + dx) * _tileSize - centerX + w / 2;
                    final top =
                        (centerTileY + dy) * _tileSize - centerY + h / 2;
                    if (left > w ||
                        top > h ||
                        left + _tileSize < 0 ||
                        top + _tileSize < 0) {
                      continue;
                    }
                    final url =
                        'https://tile.openstreetmap.org/$_zoom/$normalizedTx/$ty.png';
                    tiles.add(
                      Positioned(
                        left: left,
                        top: top,
                        width: _tileSize,
                        height: _tileSize,
                        child: Image.network(
                          url,
                          fit: BoxFit.cover,
                          headers: const {
                            'User-Agent': 'SmartOrderButton/1.0',
                          },
                          errorBuilder: (_, _, _) => Container(
                            color: const Color(0xFFE2E8F0),
                          ),
                        ),
                      ),
                    );
                  }
                }

                return Stack(
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (_) => setState(() => _dragging = true),
                      onPanUpdate: (d) => _panBy(d.delta),
                      onPanEnd: (_) {
                        setState(() => _dragging = false);
                        _scheduleReverseGeocode();
                      },
                      child: SizedBox(
                        width: w,
                        height: h,
                        child: Stack(children: tiles),
                      ),
                    ),
                    // Center pin
                    IgnorePointer(
                      child: Center(
                        child: AnimatedScale(
                          scale: _dragging ? 1.18 : 1.0,
                          duration: const Duration(milliseconds: 120),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: _brandBlue,
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.25),
                                      blurRadius: 8,
                                      offset: const Offset(0, 3),
                                    ),
                                  ],
                                ),
                                child: const Icon(
                                  LucideIcons.mapPin,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                              const SizedBox(height: 18),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // Zoom + GPS controls
                    Positioned(
                      right: 14,
                      bottom: 16,
                      child: Column(
                        children: [
                          _mapControlBtn(
                            icon: LucideIcons.crosshair,
                            busy: _gpsBusy,
                            onTap: _goToCurrentGps,
                          ),
                          const SizedBox(height: 8),
                          _mapControlBtn(
                            icon: LucideIcons.plus,
                            onTap: _zoom < 18
                                ? () => setState(() => _zoom++)
                                : null,
                          ),
                          const SizedBox(height: 6),
                          _mapControlBtn(
                            icon: LucideIcons.minus,
                            onTap: _zoom > 12
                                ? () => setState(() => _zoom--)
                                : null,
                          ),
                        ],
                      ),
                    ),
                    if (_predictions.isNotEmpty)
                      Positioned(
                        top: 8,
                        left: 12,
                        right: 12,
                        child: Container(
                          constraints: BoxConstraints(
                            maxHeight: (h - 16).clamp(80.0, 180.0),
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.12),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: ListView.separated(
                            shrinkWrap: true,
                            itemCount: _predictions.length,
                            separatorBuilder: (_, _) => const Divider(height: 1),
                            itemBuilder: (_, idx) {
                              final p = _predictions[idx];
                              return ListTile(
                                dense: true,
                                leading: const Icon(
                                  LucideIcons.mapPin,
                                  size: 16,
                                  color: _brandBlue,
                                ),
                                title: Text(
                                  p.primaryText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  p.secondaryText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                                onTap: () => _selectPrediction(p),
                              );
                            },
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          Container(
            color: Colors.white,
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              MediaQuery.of(context).padding.bottom + 14,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(LucideIcons.mapPin, size: 16, color: _brandBlue),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _resolving
                            ? 'Đang xác định địa chỉ tại ghim...'
                            : (_resolvedAddress.isNotEmpty
                                ? _resolvedAddress
                                : 'Kéo bản đồ để chọn vị trí chính xác'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Tọa độ: ${_lat.toStringAsFixed(6)}, ${_lng.toStringAsFixed(6)}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFF64748B),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 48,
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).pop(
                        MapPickerResult(
                          latitude: _lat,
                          longitude: _lng,
                          address: _resolvedAddress.isNotEmpty
                              ? _resolvedAddress
                              : null,
                        ),
                      );
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _brandBlue,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text(
                      'Xác nhận vị trí trên bản đồ',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _mapControlBtn({
    required IconData icon,
    VoidCallback? onTap,
    bool busy = false,
  }) {
    return Material(
      color: Colors.white,
      elevation: 3,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: busy ? null : onTap,
        child: SizedBox(
          width: 42,
          height: 42,
          child: Center(
            child: busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(icon, size: 19, color: const Color(0xFF0F172A)),
          ),
        ),
      ),
    );
  }
}
