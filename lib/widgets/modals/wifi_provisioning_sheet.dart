import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../services/api_client.dart';
import '../../services/ble_gatt_wifi_helper.dart';
import '../../services/ble_pairing_bridge.dart';
import '../../services/provisioning_api_service.dart';
import '../sample_a.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';

/// Reusable tactile bounce helper: scales down to 0.96 on press.
class _TactileBounce extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;

  const _TactileBounce({required this.child, this.onTap});

  @override
  State<_TactileBounce> createState() => _TactileBounceState();
}

class _TactileBounceState extends State<_TactileBounce> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) {
        HapticFeedback.lightImpact();
        setState(() => _isPressed = true);
      },
      onTapUp: (_) => setState(() => _isPressed = false),
      onTapCancel: () => setState(() => _isPressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _isPressed ? 0.96 : 1.0,
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

class _NearbyWifiOption {
  final String ssid;
  final String subtitle;
  final bool isCurrentPhoneWifi;
  final bool is5Ghz;

  const _NearbyWifiOption({
    required this.ssid,
    required this.subtitle,
    this.isCurrentPhoneWifi = false,
    this.is5Ghz = false,
  });
}

/// Premium iOS-style Wi-Fi Provisioning modal bottom sheet with real nearby Wi-Fi scanning.
class WifiProvisioningSheet extends StatefulWidget {
  final String initialSsid;
  final String? deviceId;
  final BluetoothDevice? bleDevice;
  final List<String> initialNetworks;
  final Function(String newSsid)? onConnected;

  const WifiProvisioningSheet({
    super.key,
    this.initialSsid = '',
    this.deviceId,
    this.bleDevice,
    this.initialNetworks = const [],
    this.onConnected,
  });

  /// Opens the Wi-Fi Provisioning bottom sheet with nearby Wi-Fi scanning.
  static Future<bool?> show({
    required BuildContext context,
    String initialSsid = '',
    String? deviceId,
    BluetoothDevice? bleDevice,
    List<String> initialNetworks = const [],
    Function(String newSsid)? onConnected,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.4),
      builder: (ctx) => WifiProvisioningSheet(
        initialSsid: initialSsid,
        deviceId: deviceId,
        bleDevice: bleDevice,
        initialNetworks: initialNetworks,
        onConnected: onConnected,
      ),
    );
  }

  @override
  State<WifiProvisioningSheet> createState() => _WifiProvisioningSheetState();
}

class _WifiProvisioningSheetState extends State<WifiProvisioningSheet> {
  static const String _recentWifiKey = 'sob_recent_wifi_ssids';

  late final TextEditingController _ssidController;
  final TextEditingController _passwordController = TextEditingController();
  final FocusNode _passwordFocusNode = FocusNode();
  bool _ssidEdited = false;
  bool _obscurePassword = true;
  bool _isConnecting = false;
  bool _isScanningWifi = false;
  String? _phoneWifiSsid;
  String? _wifiError;
  BluetoothDevice? _resolvedBleDevice;
  final List<_NearbyWifiOption> _nearbyNetworks = [];

  static bool _looksLike5Ghz(String ssid) {
    final upper = ssid.trim().toUpperCase();
    return upper.endsWith('_5G') ||
        upper.endsWith('-5G') ||
        upper.endsWith(' 5G') ||
        upper.contains('5GHZ');
  }

  @override
  void initState() {
    super.initState();
    _resolvedBleDevice = widget.bleDevice;
    _ssidController = TextEditingController(text: widget.initialSsid);
    _ssidController.addListener(() {
      if (mounted) setState(() {});
    });
    _seedInitialNetworks();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scanNearbyWifi(rescan: false);
    });
  }

  void _seedInitialNetworks() {
    final seen = <String>{};
    for (final raw in widget.initialNetworks) {
      final clean = raw.trim();
      if (clean.isEmpty || !seen.add(clean)) continue;
      final is5g = _looksLike5Ghz(clean);
      _nearbyNetworks.add(
        _NearbyWifiOption(
          ssid: clean,
          subtitle: is5g ? '5GHz · Không hỗ trợ' : '2.4GHz · Quét từ nút xung quanh',
          is5Ghz: is5g,
        ),
      );
    }
    if (_ssidController.text.trim().isEmpty) {
      final firstSupported = _nearbyNetworks.where((n) => !n.is5Ghz).firstOrNull;
      if (firstSupported != null) {
        _ssidController.text = firstSupported.ssid;
      }
    }
  }

  bool get _isWidgetTest {
    final bindingName = WidgetsBinding.instance.runtimeType.toString();
    return bindingName.contains('Test');
  }

  Future<List<String>> _loadRecentWifiSsids() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getStringList(_recentWifiKey) ?? const <String>[])
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _rememberWifiSsid(String ssid) async {
    final clean = ssid.trim();
    if (clean.isEmpty || _looksLike5Ghz(clean)) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final prev = prefs.getStringList(_recentWifiKey) ?? const <String>[];
      final updated = <String>[
        clean,
        ...prev.where((e) => e.trim().isNotEmpty && e.trim() != clean),
      ].take(6).toList();
      await prefs.setStringList(_recentWifiKey, updated);
    } catch (_) {}
  }

  Future<void> _scanNearbyWifi({required bool rescan}) async {
    if (_isScanningWifi || _isConnecting) return;
    if (_isWidgetTest && !rescan) return;

    setState(() => _isScanningWifi = true);

    String? detectedPhoneSsid = _phoneWifiSsid;
    final bleSsids = <String>[...widget.initialNetworks];
    final recentSsids = await _loadRecentWifiSsids();

    try {
      if (!kIsWeb && !_isWidgetTest) {
        try {
          final status = await Permission.locationWhenInUse.status;
          if (!status.isGranted) {
            await Permission.locationWhenInUse.request();
          }
          final wifiName = await NetworkInfo().getWifiName();
          if (wifiName != null) {
            final clean = wifiName.startsWith('"') &&
                    wifiName.endsWith('"') &&
                    wifiName.length >= 2
                ? wifiName.substring(1, wifiName.length - 1).trim()
                : wifiName.trim();
            if (clean.isNotEmpty && clean.toLowerCase() != '<unknown ssid>') {
              detectedPhoneSsid = clean;
            }
          }
        } catch (_) {}

        var targetBle = _resolvedBleDevice ?? widget.bleDevice;
        targetBle ??= await BleGattWifiHelper.findNearbyButton(
          preferredDeviceId: widget.deviceId,
        );
        if (targetBle != null) {
          _resolvedBleDevice = targetBle;
          final scanned = await BleGattWifiHelper.scanWifiNetworks(
            targetBle,
            rescan: rescan,
          );
          if (scanned.isNotEmpty) {
            bleSsids
              ..clear()
              ..addAll(scanned);
          }
        }
      }
    } finally {
      if (mounted) {
        final merged = <_NearbyWifiOption>[];
        final seen = <String>{};

        if (detectedPhoneSsid != null && detectedPhoneSsid.isNotEmpty) {
          seen.add(detectedPhoneSsid);
          final is5g = _looksLike5Ghz(detectedPhoneSsid);
          merged.add(
            _NearbyWifiOption(
              ssid: detectedPhoneSsid,
              subtitle: is5g
                  ? 'Đang kết nối · 5GHz (Nút không hỗ trợ)'
                  : 'Đang kết nối trên điện thoại · 2.4GHz',
              isCurrentPhoneWifi: true,
              is5Ghz: is5g,
            ),
          );
        }

        for (final raw in bleSsids) {
          final s = raw.trim();
          if (s.isEmpty || !seen.add(s)) continue;
          final is5g = _looksLike5Ghz(s);
          merged.add(
            _NearbyWifiOption(
              ssid: s,
              subtitle: is5g
                  ? '5GHz · Không hỗ trợ'
                  : '2.4GHz · Mạng Wi-Fi xung quanh',
              is5Ghz: is5g,
            ),
          );
        }

        for (final saved in recentSsids) {
          final s = saved.trim();
          if (s.isEmpty || !seen.add(s)) continue;
          merged.add(
            _NearbyWifiOption(
              ssid: s,
              subtitle: '2.4GHz · Đã dùng gần đây',
            ),
          );
        }

        final initClean = widget.initialSsid.trim();
        if (initClean.isNotEmpty &&
            initClean.toLowerCase() != 'chưa kết nối' &&
            seen.add(initClean)) {
          final is5g = _looksLike5Ghz(initClean);
          merged.add(
            _NearbyWifiOption(
              ssid: initClean,
              subtitle: 'Wi-Fi hiện tại của thiết bị',
              is5Ghz: is5g,
            ),
          );
        }

        setState(() {
          _phoneWifiSsid = detectedPhoneSsid;
          _nearbyNetworks
            ..clear()
            ..addAll(merged);
          _isScanningWifi = false;

          if (!_ssidEdited &&
              !_isConnecting &&
              _ssidController.text.trim().isEmpty) {
            final best = merged.where((n) => !n.is5Ghz).firstOrNull;
            if (best != null) {
              _ssidController.text = best.ssid;
            }
          }
        });
      }
    }
  }

  void _selectNearbyNetwork(_NearbyWifiOption option) {
    if (_isConnecting) return;
    if (option.is5Ghz) {
      HapticFeedback.heavyImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFFDC2626),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          content: Text(
            'Mạng "${option.ssid}" là băng tần 5GHz. Vui lòng chọn mạng Wi-Fi 2.4GHz.',
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
      );
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _ssidEdited = true;
      _ssidController.text = option.ssid;
    });
    _passwordFocusNode.requestFocus();
  }

  @override
  void dispose() {
    _ssidController.dispose();
    _passwordController.dispose();
    _passwordFocusNode.dispose();
    super.dispose();
  }

  void _handleConnect() async {
    final ssid = _ssidController.text;
    final password = _passwordController.text.trim();
    if (ssid.trim().isEmpty || password.isEmpty) {
      HapticFeedback.heavyImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF1E293B),
          elevation: 0,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          content: Text(
            ssid.trim().isEmpty
                ? 'Vui lòng chọn hoặc nhập tên mạng Wi-Fi.'
                : 'Vui lòng nhập mật khẩu Wi-Fi để tiếp tục.',
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
      );
      return;
    }

    final cleanSsid = ssid.trim();
    if (_looksLike5Ghz(cleanSsid)) {
      HapticFeedback.heavyImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFFDC2626),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          content: const Text(
            'Thiết bị chỉ hỗ trợ mạng Wi-Fi 2.4GHz (không hỗ trợ 5GHz).',
            style: TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
      );
      return;
    }

    HapticFeedback.mediumImpact();
    setState(() {
      _isConnecting = true;
      _wifiError = null;
    });

    try {
      final activeBle = _resolvedBleDevice ?? widget.bleDevice;
      if (kIsWeb) {
        await sendWebBleWifi(widget.deviceId ?? '', cleanSsid, password);
      } else if (activeBle != null) {
        final ok = await BleGattWifiHelper.writeWifiAndAwaitAck(
          activeBle,
          cleanSsid,
          password,
        );
        if (!ok) {
          throw StateError(
            'Không tìm thấy kênh cấu hình Wi-Fi (FFF2) trên nút Bluetooth.',
          );
        }
      } else if (widget.deviceId != null && widget.deviceId!.trim().isNotEmpty) {
        await ProvisioningApiService().changeWifi(
          deviceId: widget.deviceId!.trim(),
          ssid: cleanSsid,
          password: password,
        );
      } else {
        throw StateError(
          'Chưa xác định được nút bấm hoặc kết nối Bluetooth. Vui lòng ghép nối Bluetooth trước.',
        );
      }
      await _rememberWifiSsid(cleanSsid);
    } catch (e) {
      if (!mounted) return;
      final msg = friendlyErrorMessage(
        e,
        fallback: 'Nạp Wi-Fi thất bại. Vui lòng thử lại.',
      );
      setState(() {
        _isConnecting = false;
        _wifiError = msg;
      });
      return;
    }

    if (!mounted) return;
    setState(() => _isConnecting = false);

    widget.onConnected?.call(cleanSsid);
    Navigator.of(context).pop(true);
  }

  Widget _buildNearbyWifiSection() {
    final currentInput = _ssidController.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(
              LucideIcons.radio,
              size: 15,
              color: Color(0xFF0E6BA8),
            ),
            const SizedBox(width: 6),
            const Expanded(
              child: Text(
                'Mạng Wi-Fi xung quanh',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF1E293B),
                ),
              ),
            ),
            _TactileBounce(
              onTap: (_isScanningWifi || _isConnecting)
                  ? null
                  : () => _scanNearbyWifi(rescan: true),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFF0F9FF),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: const Color(0xFFBAE6FD)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_isScanningWifi)
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: Color(0xFF0E6BA8),
                        ),
                      )
                    else
                      const Icon(
                        LucideIcons.refreshCw,
                        size: 12,
                        color: Color(0xFF0E6BA8),
                      ),
                    const SizedBox(width: 5),
                    Text(
                      _isScanningWifi ? 'Đang quét...' : 'Quét lại',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0E6BA8),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_nearbyNetworks.isNotEmpty)
          Container(
            constraints: const BoxConstraints(maxHeight: 176),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 4),
              itemCount: _nearbyNetworks.length,
              separatorBuilder: (_, _) => const Divider(
                height: 1,
                thickness: 1,
                color: Color(0xFFE2E8F0),
              ),
              itemBuilder: (context, index) {
                final option = _nearbyNetworks[index];
                final selected = !option.is5Ghz && currentInput == option.ssid;
                return InkWell(
                  onTap: () => _selectNearbyNetwork(option),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: option.is5Ghz
                                ? const Color(0xFFFEF2F2)
                                : selected
                                    ? const Color(0xFFE0F2FE)
                                    : Colors.white,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(
                              color: option.is5Ghz
                                  ? const Color(0xFFFECACA)
                                  : selected
                                      ? const Color(0xFF7DD3FC)
                                      : const Color(0xFFE2E8F0),
                            ),
                          ),
                          child: Icon(
                            option.is5Ghz ? LucideIcons.wifiOff : LucideIcons.wifi,
                            size: 16,
                            color: option.is5Ghz
                                ? const Color(0xFFDC2626)
                                : selected
                                    ? const Color(0xFF0E6BA8)
                                    : const Color(0xFF475569),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                option.ssid,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: option.is5Ghz
                                      ? const Color(0xFF94A3B8)
                                      : const Color(0xFF0F172A),
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                option.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: option.is5Ghz
                                      ? const Color(0xFFDC2626)
                                      : option.isCurrentPhoneWifi
                                          ? const Color(0xFF059669)
                                          : const Color(0xFF64748B),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (selected)
                          const Icon(
                            LucideIcons.circleCheck,
                            size: 18,
                            color: Color(0xFF0E6BA8),
                          )
                        else
                          const Icon(
                            LucideIcons.lock,
                            size: 14,
                            color: Color(0xFF94A3B8),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          )
        else
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Text(
              _isScanningWifi
                  ? 'Đang tìm các mạng Wi-Fi 2.4GHz xung quanh thiết bị...'
                  : 'Bật Wi-Fi 2.4GHz trên điện thoại hoặc để nút nháy đèn xanh rồi bấm "Quét lại" để tự nhận diện mạng xung quanh.',
              style: const TextStyle(
                fontSize: 12,
                color: Color(0xFF64748B),
                height: 1.35,
              ),
            ),
          ),
        const SizedBox(height: 16),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final bottomSafeArea = MediaQuery.of(context).padding.bottom;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: true,
          bottom: true,
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, 12, 20, 16 + bottomInset),
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── 1. Header (Drag Handle + Title + Close Button) ──
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: SampleA.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const SizedBox(width: 34), // Center balance
                    const Text(
                      'Cài đặt Wi-Fi',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1E293B),
                        letterSpacing: -0.3,
                      ),
                    ),
                    _TactileBounce(
                      onTap: () => Navigator.pop(context),
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: const BoxDecoration(
                          color: Color(0xFFF1F5F9),
                          shape: BoxShape.circle,
                        ),
                        child: const Center(
                          child: Icon(
                            LucideIcons.x,
                            size: 18,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // ── 2. 2.4GHz Warning Banner (IoT Standard) ──
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF7ED),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: const Color(0xFFFED7AA),
                      width: 1,
                    ),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        LucideIcons.alertTriangle,
                        size: 19,
                        color: Color(0xFFEA580C),
                      ),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Thiết bị chỉ hỗ trợ mạng Wi-Fi 2.4GHz. Chọn mạng bên dưới hoặc nhập thủ công nếu mạng ẩn.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFFC2410C),
                            height: 1.38,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                if (_wifiError != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xFFFECACA),
                        width: 1,
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          LucideIcons.alertCircle,
                          size: 18,
                          color: Color(0xFFDC2626),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _wifiError!,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: Color(0xFFB91C1C),
                              height: 1.38,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                // ── 2B. Nearby Wi-Fi Scanner List ──
                _buildNearbyWifiSection(),

                // ── 3. Network Form (Grouped List Style) ──
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: const Color(0xFFE2E8F0),
                      width: 1,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(15),
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 6,
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                LucideIcons.wifi,
                                size: 20,
                                color: Color(0xFF64748B),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: TextFormField(
                                  controller: _ssidController,
                                  enabled: !_isConnecting,
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  onChanged: (_) => _ssidEdited = true,
                                  decoration: const InputDecoration(
                                    labelText: 'Tên mạng Wi-Fi (SSID)',
                                    hintText: 'Nhập đúng tên mạng 2,4 GHz',
                                    border: InputBorder.none,
                                    isDense: true,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                        const Divider(
                          height: 1,
                          thickness: 1,
                          color: Color(0xFFF1F5F9),
                        ),

                        // Password Field
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 6,
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                LucideIcons.lock,
                                size: 20,
                                color: Color(0xFF64748B),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: TextFormField(
                                  controller: _passwordController,
                                  focusNode: _passwordFocusNode,
                                  obscureText: _obscurePassword,
                                  autofocus: _nearbyNetworks.isEmpty,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    color: Color(0xFF1E293B),
                                    fontWeight: FontWeight.w500,
                                  ),
                                  decoration: const InputDecoration(
                                    hintText: 'Mật khẩu Wi-Fi',
                                    hintStyle: TextStyle(
                                      fontSize: 14,
                                      color: Color(0xFF94A3B8),
                                    ),
                                    border: InputBorder.none,
                                    isDense: true,
                                    contentPadding: EdgeInsets.symmetric(
                                      vertical: 12,
                                    ),
                                  ),
                                ),
                              ),
                              _TactileBounce(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(
                                    () => _obscurePassword = !_obscurePassword,
                                  );
                                },
                                child: Padding(
                                  padding: const EdgeInsets.all(8.0),
                                  child: Icon(
                                    _obscurePassword
                                        ? LucideIcons.eye
                                        : LucideIcons.eyeOff,
                                    size: 18,
                                    color: const Color(0xFF64748B),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),

                // ── 4. Action Button ("Kết nối thiết bị") ──
                _TactileBounce(
                  onTap: _isConnecting ? null : _handleConnect,
                  child: Container(
                    width: double.infinity,
                    height: 52,
                    decoration: BoxDecoration(
                      color: _isConnecting
                          ? const Color(0xFF3B82F6)
                          : SampleA.primaryDark,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Center(
                      child: _isConnecting
                          ? const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 2,
                                  ),
                                ),
                                SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    'Đang kết nối thiết bị...',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  LucideIcons.wifi,
                                  size: 18,
                                  color: Colors.white,
                                ),
                                SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    'Kết nối thiết bị',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.2,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
                SizedBox(height: bottomSafeArea > 0 ? 0 : 8),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}
