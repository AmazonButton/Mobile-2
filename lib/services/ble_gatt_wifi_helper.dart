import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

class BleDiagnosticsResult {
  final String? deviceId;
  final String? firmware;
  final int? battery;
  final double? voltage;
  final bool? oledReady;
  final String? keypad;
  final String? healthSummary;
  final String statusMessage;

  const BleDiagnosticsResult({
    this.deviceId,
    this.firmware,
    this.battery,
    this.voltage,
    this.oledReady,
    this.keypad,
    this.healthSummary,
    required this.statusMessage,
  });
}

/// Shared native BLE GATT helper for ESP32 / ESP32-S3 Smart Order Button:
/// - FFF1: Read device identity JSON (`{"deviceId":"...","battery":...}`)
/// - FFF2: Write `ssid:password`
/// - FFF3: Listen/poll `CHECKING` / `WIFI_OK` / `CONFIG_OK` / `0x03` / `WIFI_FAIL`
/// - FFF4: Read/rescan real nearby 2.4GHz Wi-Fi list from button antenna
class BleGattWifiHelper {
  static bool _isTestBinding() {
    try {
      final name = debugInstrumentationEnabled.toString();
      if (name.isEmpty) return false;
    } catch (_) {}
    return false;
  }

  /// Requests BLE + Location permissions needed on Android 10–15 to scan BLE & read Wi-Fi SSID.
  static Future<void> ensureWirelessPermissions() async {
    if (kIsWeb || _isTestBinding()) return;
    try {
      await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.locationWhenInUse,
      ].request();
    } catch (_) {}
  }

  static bool _isSmartButtonCandidate(String name, List<Guid> serviceUuids) {
    final upper = name.trim().toUpperCase();
    final hasPrefix = upper.startsWith('BTN') ||
        upper.startsWith('SMARTORDER') ||
        upper.startsWith('SMARTBUTTON') ||
        upper.startsWith('ESP') ||
        upper.startsWith('SOB');
    final hasService = serviceUuids.any(
      (u) => u.toString().toLowerCase().contains('fff0'),
    );
    return hasPrefix || hasService;
  }

  static List<String> parseWifiScanPayload(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return const [];

    final collected = <String>[];
    if (trimmed.startsWith('[')) {
      try {
        final decoded = json.decode(trimmed);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is String) {
              collected.add(item);
            } else if (item is Map && item['ssid'] != null) {
              collected.add(item['ssid'].toString());
            }
          }
        }
      } catch (_) {}
    }

    if (collected.isEmpty) {
      collected.addAll(trimmed.split(RegExp(r'[,\r\n;]+')));
    }

    final seen = <String>{};
    final result = <String>[];
    for (final raw in collected) {
      var ssid = raw.trim();
      if (ssid.contains('|')) {
        ssid = ssid.split('|').first.trim();
      }
      if (ssid.isEmpty) continue;
      final upper = ssid.toUpperCase();
      if (upper.startsWith('SMARTORDER_SETUP') || upper.startsWith('SOB-')) {
        continue;
      }
      if (seen.add(ssid)) {
        result.add(ssid);
      }
    }
    return result;
  }

  static Future<BluetoothService?> _findService(BluetoothDevice dev) async {
    try {
      if (!dev.isConnected) {
        await dev.connect(timeout: const Duration(seconds: 5));
      }
    } catch (_) {
      try {
        await dev.connect(timeout: const Duration(seconds: 5));
      } catch (_) {}
    }
    try {
      final services = await dev.discoverServices();
      for (final s in services) {
        if (s.uuid.toString().toLowerCase().contains('fff0')) return s;
      }
    } catch (_) {}
    return null;
  }

  /// Auto-discovers a nearby awake SmartOrder Button over BLE when the sheet
  /// was opened without an existing `BluetoothDevice` handle.
  static Future<BluetoothDevice?> findNearbyButton({
    String? preferredDeviceId,
    Duration timeout = const Duration(milliseconds: 2800),
  }) async {
    if (kIsWeb) return null;
    try {
      final supported = await FlutterBluePlus.isSupported;
      if (!supported) return null;
    } catch (_) {
      return null;
    }

    await ensureWirelessPermissions();
    final target = preferredDeviceId?.trim().toUpperCase() ?? '';

    try {
      for (final connected in FlutterBluePlus.connectedDevices) {
        final pName = connected.platformName.trim().toUpperCase();
        if (target.isNotEmpty && pName.contains(target)) {
          return connected;
        }
        final service = await _findService(connected);
        if (service != null) return connected;
      }
    } catch (_) {}

    BluetoothDevice? bestMatch;
    BluetoothDevice? fallbackMatch;
    StreamSubscription<List<ScanResult>>? sub;
    final foundPreferred = Completer<BluetoothDevice?>();

    try {
      sub = FlutterBluePlus.scanResults.listen((results) {
        for (final r in results) {
          final advName = r.advertisementData.advName.trim();
          final pName = r.device.platformName.trim();
          final name = advName.isNotEmpty ? advName : pName;
          if (!_isSmartButtonCandidate(name, r.advertisementData.serviceUuids)) {
            continue;
          }
          fallbackMatch ??= r.device;
          if (target.isNotEmpty && name.toUpperCase().contains(target)) {
            bestMatch = r.device;
            if (!foundPreferred.isCompleted) {
              foundPreferred.complete(r.device);
            }
            break;
          }
        }
      });

      await FlutterBluePlus.startScan(timeout: timeout);
      if (bestMatch != null) return bestMatch;
      return fallbackMatch;
    } catch (_) {
      return bestMatch ?? fallbackMatch;
    } finally {
      await sub?.cancel();
      try {
        await FlutterBluePlus.stopScan();
      } catch (_) {}
    }
  }

  /// Reads (and optionally triggers `SCAN` on) BLE GATT Characteristic `FFF4`
  /// so Mobile lists real nearby 2.4GHz Wi-Fi networks seen by the hardware button.
  static Future<List<String>> scanWifiNetworks(
    BluetoothDevice dev, {
    bool rescan = false,
  }) async {
    final service = await _findService(dev);
    if (service == null) return [];
    BluetoothCharacteristic? scanChar;
    for (final c in service.characteristics) {
      if (c.uuid.toString().toLowerCase().contains('fff4')) {
        scanChar = c;
        break;
      }
    }
    if (scanChar == null) return [];

    Future<List<String>> readCurrent() async {
      try {
        final raw = await scanChar!.read();
        final text = utf8.decode(raw, allowMalformed: true).trim();
        return parseWifiScanPayload(text);
      } catch (_) {
        return [];
      }
    }

    Future<void> triggerRescanIfSupported() async {
      final props = scanChar!.properties;
      if (!props.write && !props.writeWithoutResponse) return;
      try {
        await scanChar.write(
          utf8.encode('SCAN'),
          withoutResponse: !props.write && props.writeWithoutResponse,
        );
        await Future<void>.delayed(const Duration(milliseconds: 1500));
      } catch (_) {}
    }

    if (rescan) {
      await triggerRescanIfSupported();
      return readCurrent();
    }

    final initial = await readCurrent();
    if (initial.isNotEmpty) return initial;

    await triggerRescanIfSupported();
    return readCurrent();
  }

  static Future<bool> writeWifiAndAwaitAck(
    BluetoothDevice dev,
    String ssid,
    String password,
  ) async {
    final service = await _findService(dev);
    if (service == null) return false;

    BluetoothCharacteristic? wifiChar;
    BluetoothCharacteristic? statusChar;
    for (final c in service.characteristics) {
      final u = c.uuid.toString().toLowerCase();
      if (u.contains('fff2')) wifiChar = c;
      if (u.contains('fff3')) statusChar = c;
    }
    if (wifiChar == null) return false;

    final completer = Completer<String>();
    StreamSubscription<List<int>>? sub;
    StreamSubscription<BluetoothConnectionState>? connSub;
    Timer? pollTimer;
    var credentialsWritten = false;

    void handleStatusBytes(List<int> bytes) {
      if (bytes.isEmpty || completer.isCompleted) return;
      // Production ESP32 firmware notifies single byte 0x03 (SUCCESS) before rebooting
      if (bytes.length == 1 && bytes.first == 0x03) {
        completer.complete('WIFI_OK');
        return;
      }
      final msg = utf8.decode(bytes, allowMalformed: true).trim();
      if (msg.isEmpty || completer.isCompleted) return;
      if (msg.startsWith('WIFI_OK') || msg.startsWith('CONFIG_OK')) {
        completer.complete(msg);
      } else if (msg.startsWith('WIFI_FAIL')) {
        completer.completeError(
          StateError(
            msg.contains('NO_AP') ||
                    msg.contains('NOT_FOUND') ||
                    msg.contains('KHONG_TIM_THAY_SSID')
                ? 'Nút không tìm thấy mạng Wi-Fi "$ssid" (chỉ hỗ trợ 2.4GHz).'
                : 'Sai mật khẩu Wi-Fi hoặc nút không thể kết nối. Vui lòng kiểm tra lại!',
          ),
        );
      }
    }

    if (statusChar != null) {
      try {
        await statusChar.setNotifyValue(true);
        sub = statusChar.onValueReceived.listen(
          handleStatusBytes,
          onError: (_) {},
        );
      } catch (_) {}
      pollTimer = Timer.periodic(const Duration(milliseconds: 900), (_) async {
        if (completer.isCompleted || !credentialsWritten) return;
        try {
          final bytes = await statusChar!.read();
          handleStatusBytes(bytes);
        } catch (_) {}
      });
    }

    connSub = dev.connectionState.listen((state) {
      // ESP32 reboots ~1s after saving credentials to NVS, dropping BLE cleanly
      if (credentialsWritten &&
          state == BluetoothConnectionState.disconnected &&
          !completer.isCompleted) {
        completer.complete('REBOOT_ACK');
      }
    });

    try {
      await wifiChar.write(
        utf8.encode('${ssid.trim()}:$password'),
        withoutResponse: false,
      );
      credentialsWritten = true;
      if (statusChar == null) return true;
      await completer.future.timeout(
        const Duration(seconds: 16),
        onTimeout: () => throw StateError(
          'Hết thời gian chờ nút xác nhận Wi-Fi. Vui lòng kiểm tra lại mật khẩu Wi-Fi 2.4GHz!',
        ),
      );
      return true;
    } finally {
      pollTimer?.cancel();
      await sub?.cancel();
      await connSub.cancel();
    }
  }

  /// System Staff BLE Diagnostics (FFF1 Info, FFF2 URL:<url>, FFF5 Test, FFF6 SYNC)
  static Future<BleDiagnosticsResult> runStaffDiagnostics({
    String? cloudUrl,
    String? fff5Command,
    bool syncKeymap = true,
  }) async {
    if (kIsWeb) {
      throw StateError('Chức năng BLE native chỉ hỗ trợ trên ứng dụng Android/iOS.');
    }
    await ensureWirelessPermissions();
    final dev = await findNearbyButton(timeout: const Duration(seconds: 4));
    if (dev == null) {
      throw StateError(
        'Không tìm thấy nút bấm đang bật BLE. Hãy giữ phím A 5 giây trên mạch để mở Bluetooth!',
      );
    }

    final service = await _findService(dev);
    if (service == null) {
      try {
        await dev.disconnect();
      } catch (_) {}
      throw StateError('Không tìm thấy dịch vụ BLE FFF0 trên thiết bị ${dev.platformName}.');
    }

    BluetoothCharacteristic? infoChar;
    BluetoothCharacteristic? wifiChar;
    BluetoothCharacteristic? statusChar;
    BluetoothCharacteristic? diagChar;
    BluetoothCharacteristic? keymapChar;

    for (final c in service.characteristics) {
      final uuid = c.uuid.toString().toLowerCase();
      if (uuid.contains('fff1')) infoChar = c;
      if (uuid.contains('fff2')) wifiChar = c;
      if (uuid.contains('fff3')) statusChar = c;
      if (uuid.contains('fff5')) diagChar = c;
      if (uuid.contains('fff6')) keymapChar = c;
    }

    String? deviceId;
    String? firmware;
    int? battery;
    double? voltage;
    bool? oledReady;
    String? keypad;
    final notes = <String>[];

    try {
      if (infoChar != null) {
        final rawInfo = utf8.decode(await infoChar.read(), allowMalformed: true).trim();
        try {
          final parsed = json.decode(rawInfo);
          if (parsed is Map) {
            deviceId = parsed['deviceId']?.toString();
            firmware = parsed['firmware']?.toString();
            battery = int.tryParse(parsed['battery']?.toString() ?? '');
            voltage = double.tryParse(parsed['voltage']?.toString() ?? '');
            oledReady = parsed['oled'] == true || parsed['oled']?.toString() == 'true';
            keypad = parsed['keypad']?.toString();
          }
        } catch (_) {}
      }

      if (cloudUrl != null && cloudUrl.trim().isNotEmpty && wifiChar != null) {
        final cleanUrl = cloudUrl.trim();
        await wifiChar.write(utf8.encode('URL:$cleanUrl'), withoutResponse: false);
        await Future.delayed(const Duration(milliseconds: 350));
        notes.add('Đã đẩy URL:$cleanUrl (FFF2)');
      }

      String? healthSummary;
      if (fff5Command != null && fff5Command.trim().isNotEmpty) {
        if (diagChar == null) {
          throw StateError('Mạch chưa bật đặc tính Diagnostics FFF5.');
        }
        final cmd = fff5Command.trim();
        if (cmd == 'PING_HEALTH') {
          final completer = Completer<String?>();
          StreamSubscription<List<int>>? sub;
          try {
            await diagChar.setNotifyValue(true);
            sub = diagChar.lastValueStream.listen((bytes) {
              final text = utf8.decode(bytes, allowMalformed: true).trim();
              if (text.startsWith('HEALTH:') && !completer.isCompleted) {
                completer.complete(text);
              }
            });
          } catch (_) {}
          await diagChar.write(utf8.encode(cmd), withoutResponse: false);
          healthSummary = await completer.future.timeout(
            const Duration(seconds: 5),
            onTimeout: () => null,
          );
          await sub?.cancel();
          notes.add(healthSummary != null ? healthSummary : 'Đã gửi PING_HEALTH (FFF5)');
        } else {
          await diagChar.write(utf8.encode(cmd), withoutResponse: false);
          await Future.delayed(const Duration(milliseconds: 250));
          notes.add('Đã gửi $cmd (FFF5)');
        }
      }

      if (syncKeymap && keymapChar != null) {
        await keymapChar.write(utf8.encode('SYNC'), withoutResponse: false);
        await Future.delayed(const Duration(milliseconds: 250));
        notes.add('Đã kích hoạt đồng bộ (FFF6)');
      }

      if (statusChar != null) {
        try {
          final st = utf8.decode(await statusChar.read(), allowMalformed: true).trim();
          if (st.isNotEmpty) notes.add('FFF3: $st');
        } catch (_) {}
      }

      return BleDiagnosticsResult(
        deviceId: deviceId ?? (dev.platformName.isNotEmpty ? dev.platformName : null),
        firmware: firmware,
        battery: battery,
        voltage: voltage,
        oledReady: oledReady,
        keypad: keypad,
        healthSummary: healthSummary,
        statusMessage: notes.isEmpty ? 'Đã đọc thông số mạch FFF1 thành công.' : notes.join(' · '),
      );
    } finally {
      try {
        await dev.disconnect();
      } catch (_) {}
    }
  }
}
