import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../services/api_client.dart';
import '../../services/api_config.dart';
import '../../services/ble_gatt_wifi_helper.dart';

/// Màn hình Kiểm tra mạch & BLE (Diagnostics) cho SYSTEM_STAFF:
/// - Kiểm tra nhanh mạch ESP32-S3 qua BLE (FFF1 Info, FFF2 URL:, FFF5 Test OLED/Buzzer, FFF6 SYNC)
/// - Giám sát danh sách thiết bị cảnh báo pin yếu (<= 20%), mất kết nối (OFFLINE) hoặc lỗi mạch
class SystemStaffDiagnosticsScreen extends StatefulWidget {
  const SystemStaffDiagnosticsScreen({super.key});

  @override
  State<SystemStaffDiagnosticsScreen> createState() =>
      _SystemStaffDiagnosticsScreenState();
}

class _SystemStaffDiagnosticsScreenState
    extends State<SystemStaffDiagnosticsScreen> {
  final TextEditingController _urlController = TextEditingController();
  bool _loading = true;
  bool _bleBusy = false;
  String? _bleError;
  BleDiagnosticsResult? _bleResult;
  List<Map<String, dynamic>> _issueDevices = [];
  int _totalDevices = 0;

  @override
  void initState() {
    super.initState();
    var base = ApiConfig.baseUrl.trim();
    if (base.endsWith('/api/v1')) {
      base = base.substring(0, base.length - '/api/v1'.length);
    }
    _urlController.text = base.isNotEmpty ? base : 'https://backend-fae8.onrender.com';
    _loadDiagnostics();
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _loadDiagnostics() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final res = await ApiClient().get('/devices?limit=100');
      final rawData = res['data'];
      final List<dynamic> rows = rawData is List
          ? rawData
          : (rawData is Map && rawData['items'] is List
                ? rawData['items'] as List
                : const []);
      final issues = <Map<String, dynamic>>[];
      for (final item in rows) {
        if (item is! Map) continue;
        final d = Map<String, dynamic>.from(item);
        final telemetry = d['telemetry'] is Map ? d['telemetry'] as Map : null;
        final bat = num.tryParse(
          (d['batteryLevel'] ?? telemetry?['batteryLevel'] ?? 100).toString(),
        );
        final offline = d['isOnline'] == false ||
            d['connectionStatus']?.toString().toUpperCase() == 'OFFLINE';
        final fault =
            d['healthStatus']?.toString().toUpperCase() == 'FAULT' ||
            d['status']?.toString().toUpperCase() == 'ERROR';
        if ((bat != null && bat <= 20) || offline || fault) {
          issues.add(d);
        }
      }
      if (!mounted) return;
      setState(() {
        _totalDevices = rows.length;
        _issueDevices = issues;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _issueDevices = [];
        _loading = false;
      });
    }
  }

  Future<void> _runBleAction({
    bool sendUrl = true,
    String? fff5Command,
    bool syncKeymap = true,
  }) async {
    setState(() {
      _bleBusy = true;
      _bleError = null;
    });
    try {
      final res = await BleGattWifiHelper.runStaffDiagnostics(
        cloudUrl: sendUrl ? _urlController.text.trim() : null,
        fff5Command: fff5Command,
        syncKeymap: syncKeymap,
      );
      if (!mounted) return;
      setState(() => _bleResult = res);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.statusMessage),
          backgroundColor: const Color(0xFF059669),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Bad state: ', '');
      setState(() => _bleError = msg);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: const Color(0xFFDC2626),
        ),
      );
    } finally {
      if (mounted) setState(() => _bleBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FB),
      appBar: AppBar(
        title: const Text(
          'Kiểm tra mạch & BLE',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0.5,
        actions: [
          IconButton(
            onPressed: _loading ? null : _loadDiagnostics,
            icon: const Icon(LucideIcons.refreshCw, size: 19),
            tooltip: 'Quét lại thiết bị',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadDiagnostics,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _buildBleTestCard(),
            const SizedBox(height: 16),
            _buildIssueDevicesCard(),
          ],
        ),
      ),
    );
  }

  Widget _buildBleTestCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: const [
              Icon(LucideIcons.bluetooth, size: 18, color: Color(0xFF0E6BA8)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Kiểm tra nhanh mạch ESP32-S3 & BLE (FFF0–FFF6)',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Giữ phím A 5 giây trên nút bấm để mở BLE, sau đó kiểm tra FFF1, đẩy Cloud URL (FFF2), test OLED/Buzzer (FFF5) và đồng bộ FFF6.',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.4,
              color: Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _urlController,
            decoration: InputDecoration(
              labelText: 'Cloud URL đẩy qua FFF2',
              hintText: 'https://backend-fae8.onrender.com',
              isDense: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            style: const TextStyle(fontSize: 13, fontFamily: 'monospace'),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _bleBusy
                  ? null
                  : () => _runBleAction(sendUrl: true, syncKeymap: true),
              icon: _bleBusy
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(LucideIcons.bluetoothSearching, size: 16),
              label: Text(
                _bleBusy
                    ? 'Đang kết nối BLE...'
                    : 'Kết nối BLE · Đẩy URL & Sync (FFF2/FFF6)',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0E6BA8),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _bleBusy
                      ? null
                      : () => _runBleAction(
                            sendUrl: false,
                            fff5Command: 'TEST_OLED',
                            syncKeymap: false,
                          ),
                  icon: const Icon(LucideIcons.monitorCheck, size: 15),
                  label: const Text('Test OLED', style: TextStyle(fontSize: 12.5)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF0E6BA8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _bleBusy
                      ? null
                      : () => _runBleAction(
                            sendUrl: false,
                            fff5Command: 'TEST_BUZZER',
                            syncKeymap: false,
                          ),
                  icon: const Icon(LucideIcons.volume2, size: 15),
                  label: const Text('Test Buzzer', style: TextStyle(fontSize: 12.5)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF0E6BA8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _bleBusy
                  ? null
                  : () => _runBleAction(
                        sendUrl: false,
                        fff5Command: 'PING_HEALTH',
                        syncKeymap: false,
                      ),
              icon: const Icon(LucideIcons.heartPulse, size: 15),
              label: const Text(
                'Kiểm tra sống/lỗi mạch (PING_HEALTH)',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF047857),
                side: const BorderSide(color: Color(0xFFA7F3D0)),
                backgroundColor: const Color(0xFFECFDF5),
                padding: const EdgeInsets.symmetric(vertical: 11),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
          if (_bleError != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Text(
                _bleError!,
                style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C)),
              ),
            ),
          ],
          if (_bleResult != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF0FDF4),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFBBF7D0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Thiết bị: ${_bleResult!.deviceId ?? 'N/A'} · FW ${_bleResult!.firmware ?? '—'}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF166534),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Pin: ${_bleResult!.battery ?? '--'}% (${_bleResult!.voltage?.toStringAsFixed(2) ?? '--'}V) · OLED: ${_bleResult!.oledReady == true ? 'OK' : '—'} · Keypad: ${_bleResult!.keypad ?? '—'}',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF15803D)),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _bleResult!.statusMessage,
                    style: const TextStyle(fontSize: 12, color: Color(0xFF166534)),
                  ),
                  if (_bleResult!.healthSummary != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Kết quả mạch: ${_bleResult!.healthSummary}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF065F46),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildIssueDevicesCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(LucideIcons.activity, size: 18, color: Color(0xFF0E6BA8)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Thiết bị cảnh báo pin yếu / mất kết nối (${_issueDevices.length}/$_totalDevices)',
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_issueDevices.isEmpty)
            const Text(
              'Chưa ghi nhận thiết bị nào báo lỗi mạch, mất kết nối hoặc pin yếu (≤ 20%).',
              style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
            )
          else
            ..._issueDevices.map((d) {
              final telemetry = d['telemetry'] is Map ? d['telemetry'] as Map : null;
              final bat = d['batteryLevel'] ?? telemetry?['batteryLevel'] ?? '--';
              final isOffline = d['isOnline'] == false ||
                  d['connectionStatus']?.toString().toUpperCase() == 'OFFLINE';
              final code = (d['deviceId'] ?? d['buttonCode'] ?? 'N/A').toString();
              final status = (d['healthStatus'] ?? d['status'] ?? '').toString();
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFFDE68A)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            code,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Row(
                          children: [
                            Icon(
                              isOffline
                                  ? LucideIcons.wifiOff
                                  : LucideIcons.batteryWarning,
                              size: 14,
                              color: const Color(0xFFB45309),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              isOffline ? 'Mất kết nối' : 'Pin $bat%',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFFB45309),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Trạng thái: ${status.isEmpty ? 'Cảnh báo' : status} · Pin: $bat%',
                      style: const TextStyle(fontSize: 12, color: Color(0xFF78350F)),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}
