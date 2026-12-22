import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/address_model.dart';
import '../../models/device_model.dart';
import '../../providers/address_provider.dart';
import '../../providers/device_provider.dart';
import '../../providers/user_provider.dart';
import '../../screens/address/address_form_sheet.dart';
import '../../screens/customer_buttons_screen.dart';
import '../../services/address_api_service.dart';
import '../../services/api_client.dart';
import '../../services/ble_gatt_wifi_helper.dart';
import '../../services/ble_pairing_bridge.dart';
import '../../services/devices_api_service.dart';
import '../../services/stores_api_service.dart';
import '../sample_a.dart';
import '../smart_order_tour.dart';
import 'product_selection_sheet.dart';
import 'wifi_provisioning_sheet.dart';

class ConnectDeviceSheet extends StatefulWidget {
  const ConnectDeviceSheet({super.key, this.tour, this.initialDeviceId});
  final SmartOrderTour? tour;
  final String? initialDeviceId;

  static Future<bool?> showAndRefresh(
    BuildContext context, {
    SmartOrderTour? tour,
    String? initialDeviceId,
  }) async {
    final provider = context.read<DeviceProvider?>();
    final saved = await show(
      context,
      tour: tour,
      initialDeviceId: initialDeviceId,
    );
    if (saved == true && context.mounted) {
      await provider?.refreshDevices();
    }
    return saved;
  }

  static Future<bool?> show(
    BuildContext context, {
    SmartOrderTour? tour,
    String? initialDeviceId,
  }) =>
      showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        builder: (_) => ConnectDeviceSheet(
          tour: tour,
          initialDeviceId: initialDeviceId,
        ),
      );

  @override
  State<ConnectDeviceSheet> createState() => _ConnectDeviceSheetState();
}

class _ConnectDeviceSheetState extends State<ConnectDeviceSheet> {
  static const _draftKey = 'sob_last_pairing_device_code';
  static const _brandBlue = Color(0xFF0E6BA8);

  final _code = TextEditingController();
  final _pairToken = TextEditingController();

  int _step = 1; // 1: Nhận diện nút, 2: Xác nhận & cấu hình, 3: Đã lưu trên hệ thống
  bool _busy = false;
  bool _bleScanning = false;
  String? _error;
  String? _notice;

  String? _identifiedDeviceId;
  bool _isClaimed = false;
  bool _viaBle = false;
  bool _wifiConfigured = false;
  String? _configuredSsid;
  Map<String, dynamic>? _lookupData;
  DeviceModel? _claimedDevice;
  BluetoothDevice? _connectedBleDevice;
  final List<String> _scannedWifiNetworks = [];

  // Danh sách thiết bị BLE thật phát hiện trên Android/iOS
  final List<Map<String, dynamic>> _nativeBleDevices = [];
  StreamSubscription<List<ScanResult>>? _bleScanSub;

  // Kiểm tra gói cọc & địa chỉ giao hàng mặc định
  bool? _hasEligibleDeposit;
  bool _checkingDeposit = false;
  int _depositedButtonQuota = 0;
  List<String> _ownedDeviceIds = [];
  List<AddressModel> _addresses = [];
  String? _selectedAddressId;
  bool _showNewAddressForm = false;
  bool _savingAddress = false;
  final TextEditingController _addrName = TextEditingController();
  final TextEditingController _addrPhone = TextEditingController();
  final TextEditingController _addrDetail = TextEditingController();

  String? get _storeNameDisplay {
    final fromModel = _claimedDevice?.storeName?.trim();
    if (fromModel != null && fromModel.isNotEmpty) return fromModel;
    final store = _lookupData?['store'];
    final fromLookup = (store is Map
            ? (store['storeName'] ?? store['name'])
            : _lookupData?['storeName'])
        ?.toString()
        .trim();
    return (fromLookup != null && fromLookup.isNotEmpty) ? fromLookup : null;
  }

  String? get _storeIdDisplay {
    final fromModel = _claimedDevice?.storeId?.trim();
    if (fromModel != null && fromModel.isNotEmpty) return fromModel;
    final store = _lookupData?['store'];
    final fromLookup = (store is Map
            ? store['storeId']
            : _lookupData?['storeId'])
        ?.toString()
        .trim();
    return (fromLookup != null && fromLookup.isNotEmpty) ? fromLookup : null;
  }

  bool get _hasAssignedStoreProduct {
    final pid = _claimedDevice?.productId?.trim();
    final pname = _claimedDevice?.product.trim() ?? '';
    return pid != null &&
        pid.isNotEmpty &&
        pname.isNotEmpty &&
        pname != 'Chưa gán sản phẩm';
  }

  @override
  void initState() {
    super.initState();
    final userProv = context.read<UserProvider?>();
    if (userProv != null) {
      _addrName.text = userProv.name;
      _addrPhone.text = userProv.phone;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadDepositAndAddresses();
    });
    final prefilled = widget.initialDeviceId?.trim();
    if (prefilled != null && prefilled.isNotEmpty) {
      _code.text = prefilled;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _verifyCodeOnServer(prefilled, viaBle: false);
      });
    } else {
      _loadDraftCode();
    }
  }

  Future<void> _loadDepositAndAddresses() async {
    final userProv = context.read<UserProvider?>();
    final isAdmin = userProv?.isAdmin ?? false;
    final isStoreOwner = userProv?.isStoreOwner ?? false;
    final isCustomer = !isAdmin && !isStoreOwner;
    if (isAdmin) {
      if (mounted) setState(() => _hasEligibleDeposit = true);
      return;
    }
    if (isStoreOwner) {
      if (mounted) setState(() => _checkingDeposit = true);
      try {
        final storeDevices =
            await DevicesApiService().getDevices().catchError((_) => <DeviceModel>[]);
        if (!mounted) return;
        setState(() {
          _hasEligibleDeposit = storeDevices.isNotEmpty;
          _ownedDeviceIds = storeDevices
              .map((d) => d.id.trim().toUpperCase())
              .where((id) => id.isNotEmpty)
              .toList();
        });
      } finally {
        if (mounted) setState(() => _checkingDeposit = false);
      }
      return;
    }
    if (mounted) setState(() => _checkingDeposit = true);
    try {
      final rentalsFuture =
          StoresApiService().getMyRentals().catchError((_) => <dynamic>[]);
      final addrsFuture =
          AddressApiService().getAddresses().catchError((_) => <AddressModel>[]);
      final devicesFuture =
          DevicesApiService().getDevices().catchError((_) => <DeviceModel>[]);
      final rentals = await rentalsFuture;
      final addrs = await addrsFuture;
      final ownedDevices = await devicesFuture;
      if (!mounted) return;
      final activeRentals = rentals.where((r) =>
          r is Map &&
          ['PENDING_HANDOVER', 'ACTIVE']
              .contains((r['status'] ?? '').toString().toUpperCase()));
      var quota = 0;
      for (final r in activeRentals) {
        final rawQty = (r['buttonQuantity'] ?? r['package']?['buttonQuantity'] ?? 1);
        quota += int.tryParse(rawQty.toString()) ?? 1;
      }
      final eligible = isCustomer && activeRentals.isNotEmpty;
      AddressModel? def;
      if (addrs.isNotEmpty) {
        def = addrs.firstWhere((a) => a.isDefault, orElse: () => addrs.first);
      }
      setState(() {
        _hasEligibleDeposit = eligible;
        _depositedButtonQuota = quota;
        _ownedDeviceIds = ownedDevices
            .map((d) => d.id.trim().toUpperCase())
            .where((id) => id.isNotEmpty)
            .toList();
        _addresses = addrs;
        _selectedAddressId = def?.id;
        _showNewAddressForm = addrs.isEmpty;
      });
    } finally {
      if (mounted) setState(() => _checkingDeposit = false);
    }
  }

  Future<bool> _ensureDepositEligible() async {
    final userProv = context.read<UserProvider?>();
    final isAdmin = userProv?.isAdmin ?? false;
    final isStoreOwner = userProv?.isStoreOwner ?? false;
    if (isAdmin) return true;
    if (_hasEligibleDeposit == true) return true;
    if (isStoreOwner) {
      try {
        final storeDevices = await DevicesApiService().getDevices();
        final ok = storeDevices.isNotEmpty;
        if (!mounted) return false;
        setState(() => _hasEligibleDeposit = ok);
        if (!ok) {
          setState(() {
            _busy = false;
            _error =
                'Cửa hàng chưa được Admin cấp phát nút bấm nào. Vui lòng chờ Admin cấp phát nút vào kho trước khi kết nối.';
          });
        }
        return ok;
      } catch (_) {
        return _hasEligibleDeposit ?? false;
      }
    }
    try {
      final rentalsFuture = StoresApiService().getMyRentals();
      final devicesFuture =
          DevicesApiService().getDevices().catchError((_) => <DeviceModel>[]);
      final rentals = await rentalsFuture;
      final ownedDevices = await devicesFuture;
      final activeRentals = rentals.where((r) =>
          r is Map &&
          ['PENDING_HANDOVER', 'ACTIVE']
              .contains((r['status'] ?? '').toString().toUpperCase()));
      var quota = 0;
      for (final r in activeRentals) {
        final rawQty = (r['buttonQuantity'] ?? r['package']?['buttonQuantity'] ?? 1);
        quota += int.tryParse(rawQty.toString()) ?? 1;
      }
      final eligible = activeRentals.isNotEmpty;
      if (!mounted) return false;
      setState(() {
        _hasEligibleDeposit = eligible;
        _depositedButtonQuota = quota;
        _ownedDeviceIds = ownedDevices
            .map((d) => d.id.trim().toUpperCase())
            .where((id) => id.isNotEmpty)
            .toList();
      });
      if (!eligible) {
        setState(() {
          _busy = false;
          _error =
              'Bạn cần mua và thanh toán gói cọc nút bấm (trạng thái Chờ nhận nút hoặc Đang hoạt động) trước khi kết nối BLE và cấu hình nút.';
        });
      }
      return eligible;
    } catch (_) {
      return _hasEligibleDeposit ?? false;
    }
  }

  Future<void> _openFullAddressPickerSheet() async {
    if (_savingAddress || _busy) return;
    final saved = await AddressFormSheet.show(context);
    if (saved == null || !mounted) return;
    setState(() => _savingAddress = true);
    try {
      if (saved.id.isNotEmpty && !saved.isDefault) {
        await AddressApiService().setDefaultAddress(saved.id);
      }
      final addrs = await AddressApiService().getAddresses();
      if (!mounted) return;
      await context.read<AddressProvider?>()?.loadAddresses();
      if (!mounted) return;
      setState(() {
        _addresses = addrs.isNotEmpty ? addrs : [saved];
        _selectedAddressId = saved.id.isNotEmpty
            ? saved.id
            : (_addresses.isNotEmpty ? _addresses.first.id : null);
        _showNewAddressForm = false;
        _notice = 'Đã lưu địa chỉ giao hàng mặc định (kèm GPS) cho nút bấm.';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e is ApiException ? e.message : 'Không thể đồng bộ địa chỉ vừa lưu.';
        });
      }
    } finally {
      if (mounted) setState(() => _savingAddress = false);
    }
  }

  Future<void> _selectDefaultAddress(String addressId) async {
    setState(() {
      _selectedAddressId = addressId;
      _error = null;
    });
    try {
      await AddressApiService().setDefaultAddress(addressId);
      final addrs = await AddressApiService().getAddresses();
      if (!mounted) return;
      await context.read<AddressProvider?>()?.loadAddresses();
      if (!mounted) return;
      setState(() {
        _addresses = addrs;
        _notice = 'Đã đặt làm địa chỉ giao hàng mặc định cho nút bấm.';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e is ApiException ? e.message : 'Không thể đặt địa chỉ mặc định.';
        });
      }
    }
  }

  Future<void> _saveNewDefaultAddress() async {
    if (_addrName.text.trim().isEmpty ||
        _addrPhone.text.trim().isEmpty ||
        _addrDetail.text.trim().isEmpty) {
      setState(() {
        _error = 'Vui lòng nhập đầy đủ Tên người nhận, Số điện thoại và Địa chỉ giao hàng.';
      });
      return;
    }
    setState(() {
      _savingAddress = true;
      _error = null;
    });
    try {
      final created = await AddressApiService().createAddress(
        AddressModel(
          id: '',
          recipientName: _addrName.text.trim(),
          phone: _addrPhone.text.trim(),
          addressDetail: _addrDetail.text.trim(),
          isDefault: true,
        ),
      );
      final addrs = await AddressApiService().getAddresses();
      if (!mounted) return;
      await context.read<AddressProvider?>()?.loadAddresses();
      if (!mounted) return;
      setState(() {
        _addresses = addrs.isNotEmpty ? addrs : [created];
        _selectedAddressId = created.id.isNotEmpty
            ? created.id
            : (_addresses.isNotEmpty ? _addresses.first.id : null);
        _showNewAddressForm = false;
        _addrDetail.clear();
        _notice = 'Đã lưu địa chỉ giao hàng mặc định cho nút bấm.';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e is ApiException ? e.message : 'Không thể lưu địa chỉ giao hàng.';
        });
      }
    } finally {
      if (mounted) setState(() => _savingAddress = false);
    }
  }

  Future<void> _loadDraftCode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_draftKey);
      if (saved != null && saved.trim().isNotEmpty && mounted) {
        _code.text = saved.trim();
      }
    } catch (_) {}
  }

  Future<void> _saveDraftCode(String code) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_draftKey, code.trim());
    } catch (_) {}
  }

  @override
  void dispose() {
    _bleScanSub?.cancel();
    if (!kIsWeb) {
      try {
        FlutterBluePlus.stopScan();
      } catch (_) {}
      try {
        _connectedBleDevice?.disconnect();
      } catch (_) {}
    } else {
      disconnectWebBle();
    }
    _code.dispose();
    _pairToken.dispose();
    _addrName.dispose();
    _addrPhone.dispose();
    _addrDetail.dispose();
    super.dispose();
  }

  /// Bước 1A: Khôi phục / kiểm tra ghép nối đã gửi
  Future<void> _restoreOrCheckPairing() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedCode = (_code.text.trim().isNotEmpty
              ? _code.text.trim()
              : (prefs.getString(_draftKey) ?? ''))
          .trim();

      if (savedCode.isNotEmpty) {
        _code.text = savedCode;
        await _verifyCodeOnServer(savedCode, viaBle: _viaBle);
        return;
      }

      // Nếu chưa có mã lưu sẵn, tải lại danh sách nút của tài khoản từ hệ thống
      final devices = await DevicesApiService().getDevices();
      if (!mounted) return;
      if (devices.isNotEmpty) {
        setState(() {
          _notice =
              'Tài khoản đang có ${devices.length} nút bấm đã đồng bộ trên hệ thống. Bấm "Tìm & kết nối Bluetooth" hoặc nhập mã nút để kiểm tra.';
        });
      } else {
        setState(() {
          _notice =
              'Chưa có phiên ghép nối nào được lưu trước đó. Hãy bấm "Tìm & kết nối Bluetooth" để quét nút của bạn.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e is ApiException
              ? e.message
              : 'Không thể khôi phục phiên ghép nối lúc này.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Bước 1B: Tìm & kết nối Bluetooth THẬT (Web Bluetooth trên Web, FlutterBluePlus trên Android/iOS)
  Future<void> _startBluetoothConnect() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    if (!await _ensureDepositEligible()) return;

    try {
      if (kIsWeb) {
        // Gọi trực tiếp Web Bluetooth API của trình duyệt (Chrome/Edge) để mở hộp thoại chọn thiết bị ESP32 thật
        final foundId = await scanWebBleDevice();
        if (!mounted) return;
        if (foundId == null || foundId.isEmpty) {
          setState(() {
            _busy = false;
            _notice = 'Bạn đã đóng hộp thoại chọn thiết bị Bluetooth.';
          });
          return;
        }
        _code.text = foundId;
        await _saveDraftCode(foundId);
        await _verifyCodeOnServer(foundId, viaBle: true);
      } else {
        // Android / iOS: Xin quyền BLE + Location trước khi quét BLE thật qua FlutterBluePlus
        await BleGattWifiHelper.ensureWirelessPermissions();
        final supported = await FlutterBluePlus.isSupported;
        if (!supported) {
          throw StateError('Thiết bị này không hỗ trợ Bluetooth Low Energy (BLE).');
        }
        await _bleScanSub?.cancel();
        setState(() {
          _bleScanning = true;
          _nativeBleDevices.clear();
          _busy = false;
          _notice =
              'Đang quét sóng Bluetooth quanh đây... Hãy nhấn giữ nút 5 giây cho tới khi đèn xanh dương nhấp nháy.';
        });

        final seen = <String, Map<String, dynamic>>{};
        _bleScanSub = FlutterBluePlus.scanResults.listen((results) {
          var changed = false;
          for (final r in results) {
            final advName = r.advertisementData.advName.trim();
            final pName = r.device.platformName.trim();
            final name = advName.isNotEmpty ? advName : pName;
            final upper = name.toUpperCase();
            final hasPrefix = upper.startsWith('BTN') ||
                upper.startsWith('SMARTORDER') ||
                upper.startsWith('SMARTBUTTON') ||
                upper.startsWith('ESP') ||
                upper.startsWith('SOB');
            final hasService = r.advertisementData.serviceUuids.any(
              (u) => u.toString().toLowerCase().contains('fff0'),
            );
            if (hasPrefix || hasService) {
              final key = r.device.remoteId.str;
              seen[key] = {
                'deviceId': name.isNotEmpty ? name : key,
                'name': name.isNotEmpty ? name : 'SmartOrder Button ($key)',
                'rssi': r.rssi,
                'bleDevice': r.device,
              };
              changed = true;
            }
          }
          if (changed && mounted) {
            setState(() {
              _error = null;
              _nativeBleDevices
                ..clear()
                ..addAll(seen.values);
              _notice =
                  'Đã tìm thấy ${_nativeBleDevices.length} nút bấm quanh đây. Bấm "Kết nối" bên dưới.';
            });
          }
        });

        await FlutterBluePlus.startScan(timeout: const Duration(seconds: 6));
        if (mounted) {
          setState(() {
            _bleScanning = false;
            if (_nativeBleDevices.isEmpty) {
              _notice =
                  'Chưa thấy nút nào phát sóng. Hãy nhấn giữ nút vật lý 5 giây cho tới khi đèn xanh dương nhấp nháy rồi bấm Tìm lại.';
            }
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _bleScanning = false;
          _error = friendlyErrorMessage(
            e,
            fallback: 'Không thể quét Bluetooth. Vui lòng thử lại.',
          );
        });
      }
    }
  }

  /// Kết nối trực tiếp vào 1 thiết bị BLE thật tìm thấy trên Android/iOS, đọc GATT FFF1
  Future<void> _connectNativeBleDevice(BluetoothDevice bleDevice, String fallbackName) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = 'Đang kết nối Bluetooth và đọc mã thiết bị thật từ phần cứng...';
    });

    try {
      await FlutterBluePlus.stopScan();
      await bleDevice.connect(timeout: const Duration(seconds: 6));
      _connectedBleDevice = bleDevice;

      var realCode = fallbackName;
      final services = await bleDevice.discoverServices();
      final discoveredWifi = <String>[];
      for (final s in services) {
        if (s.uuid.toString().toLowerCase().contains('fff0')) {
          for (final c in s.characteristics) {
            final charUuid = c.uuid.toString().toLowerCase();
            if (charUuid.contains('fff1')) {
              final bytes = await c.read();
              final text = utf8.decode(bytes, allowMalformed: true).trim();
              if (text.isNotEmpty) {
                try {
                  final decoded = json.decode(text);
                  if (decoded is Map && decoded['deviceId'] != null) {
                    realCode = decoded['deviceId'].toString().trim();
                    final bat = decoded['battery'];
                    final volt = decoded['voltage'];
                    if (bat != null || volt != null) {
                      final batText = bat != null ? '$bat%' : '';
                      final voltText = volt != null ? '${volt}V' : '';
                      final combined = [batText, voltText].where((s) => s.isNotEmpty).join(' · ');
                      if (combined.isNotEmpty && mounted) {
                        setState(() {
                          _notice = 'Đã đọc nút $realCode (Pin $combined) qua Bluetooth.';
                        });
                      }
                    }
                  } else {
                    realCode = text;
                  }
                } catch (_) {
                  realCode = text;
                }
              }
            } else if (charUuid.contains('fff4')) {
              try {
                final wifiBytes = await c.read();
                final wifiText = utf8.decode(wifiBytes, allowMalformed: true).trim();
                discoveredWifi.addAll(
                  BleGattWifiHelper.parseWifiScanPayload(wifiText),
                );
              } catch (_) {}
            }
          }
        }
      }
      if (discoveredWifi.isNotEmpty) {
        _scannedWifiNetworks
          ..clear()
          ..addAll(discoveredWifi);
      }

      _code.text = realCode;
      await _saveDraftCode(realCode);
      await _verifyCodeOnServer(realCode, viaBle: true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyErrorMessage(
            e,
            fallback: 'Không thể đọc dữ liệu từ nút Bluetooth. Vui lòng giữ nút 5 giây và thử lại.',
          );
        });
      }
    }
  }

  Future<Map<String, dynamic>?> _hydrateStoreContext(
    String deviceId, {
    Map<String, dynamic>? rawDevice,
  }) async {
    try {
      final raw = rawDevice ?? await DevicesApiService().getDeviceById(deviceId);
      final model = DeviceModel.fromJson(raw);
      if (mounted) {
        setState(() {
          _claimedDevice = model;
          _lookupData = <String, dynamic>{...?_lookupData, ...raw};
        });
      } else {
        _claimedDevice = model;
        _lookupData = <String, dynamic>{...?_lookupData, ...raw};
      }
      return raw;
    } catch (_) {
      return rawDevice;
    }
  }

  /// Bước 3 phụ: Chọn sản phẩm thuộc đúng cửa hàng Store A đang giữ/kích hoạt nút
  Future<void> _pickProductForBoundStore() async {
    final id = _identifiedDeviceId ?? _code.text.trim();
    if (id.isEmpty || _busy) return;
    final dp = context.read<DeviceProvider?>();
    await ProductSelectionSheet.show(
      context: context,
      buttonName: _claimedDevice?.name ?? id,
      currentProductName: _claimedDevice?.product ?? '',
      deviceId: id,
      onSave: (product, quantity) async {
        if (dp != null && dp.getDeviceById(id) != null) {
          await dp.updateDeviceProduct(id, product, quantity: quantity);
        } else {
          final updatedRaw = await DevicesApiService().updateCustomerConfig(
            id,
            productId: product.id,
            quantity: quantity,
          );
          final model = DeviceModel.fromJson(updatedRaw);
          if (dp != null) {
            await dp.markDevicePaired(id, device: model);
          }
        }
        await _hydrateStoreContext(id);
      },
    );
    await _hydrateStoreContext(id);
  }

  /// Bước 1C: Đối chiếu mã nút với Backend (POST /devices/lookup-code)
  Future<void> _verifyCodeOnServer(String rawCode, {bool viaBle = false}) async {
    if (!await _ensureDepositEligible()) return;
    final code = rawCode.trim();
    if (code.isEmpty) {
      setState(() {
        _busy = false;
        _error = 'Vui lòng nhập mã nút bấm hoặc bấm "Tìm & kết nối Bluetooth".';
      });
      return;
    }

    widget.tour?.setBusy(true);
    setState(() {
      _busy = true;
      _error = null;
      _claimedDevice = null;
    });

    try {
      await _saveDraftCode(code);
      Map<String, dynamic> lookup;
      try {
        lookup = await DevicesApiService().lookupCode(code);
      } catch (e) {
        if (e is ApiException && e.statusCode == 403) {
          rethrow;
        }
        // Nếu đã đọc thật qua Bluetooth nhưng nút chưa đăng ký hoặc lỗi lookup,
        // vẫn kiểm tra hạn mức cọc của khách trước khi cho nạp Wi-Fi.
        if (viaBle) {
          if (!mounted) return;
          final userProv = context.read<UserProvider?>();
          if (userProv?.isCustomer ?? true) {
            final codeUpper = code.trim().toUpperCase();
            final alreadyOwned = _ownedDeviceIds.contains(codeUpper);
            if (!alreadyOwned &&
                (_depositedButtonQuota <= 0 ||
                    _ownedDeviceIds.length >= _depositedButtonQuota)) {
              throw ApiException(
                message:
                    'Bạn đã dùng hết ${_ownedDeviceIds.length}/$_depositedButtonQuota suất nút đã đặt cọc. Vui lòng đặt cọc thêm gói nút mới để ghép nối nút khác.',
                statusCode: 403,
              );
            }
          }
          widget.tour?.setBusy(false);
          setState(() {
            _busy = false;
            _identifiedDeviceId = code;
            _viaBle = true;
            _isClaimed = false;
            _lookupData = {'deviceId': code};
            _step = 2;
            _notice =
                'Đã đọc mã thật $code qua Bluetooth. Bạn có thể nạp Wi-Fi 2.4GHz trực tiếp cho nút hoặc kiểm tra lại trên hệ thống.';
          });
          return;
        }
        rethrow;
      }

      if (mounted) {
        final userProv = context.read<UserProvider?>();
        if (userProv?.isCustomer ?? true) {
          final codeUpper = code.trim().toUpperCase();
          final alreadyOwned = _ownedDeviceIds.contains(codeUpper);
          if (!alreadyOwned &&
              (_depositedButtonQuota <= 0 ||
                  _ownedDeviceIds.length >= _depositedButtonQuota)) {
            throw ApiException(
              message:
                  'Bạn đã dùng hết ${_ownedDeviceIds.length}/$_depositedButtonQuota suất nút đã đặt cọc. Vui lòng đặt cọc thêm gói nút mới để ghép nối nút khác.',
              statusCode: 403,
            );
          }
        }
        if (userProv?.isStoreOwner == true) {
          final myStoreId = userProv?.storeId?.trim() ?? '';
          final devStoreId = (lookup['custodyStoreId'] ??
                  lookup['storeId'] ??
                  lookup['store']?['storeId'] ??
                  '')
              .toString()
              .trim();
          final codeUpper = code.trim().toUpperCase();
          final lookupIdUpper =
              (lookup['deviceId'] ?? '').toString().trim().toUpperCase();
          final lookupCodeUpper =
              (lookup['buttonCode'] ?? '').toString().trim().toUpperCase();
          final inMyStoreDevices =
              _ownedDeviceIds.contains(codeUpper) ||
              (lookupIdUpper.isNotEmpty &&
                  _ownedDeviceIds.contains(lookupIdUpper)) ||
              (lookupCodeUpper.isNotEmpty &&
                  _ownedDeviceIds.contains(lookupCodeUpper));
          if (!inMyStoreDevices &&
              ((devStoreId.isNotEmpty &&
                      myStoreId.isNotEmpty &&
                      devStoreId != myStoreId) ||
                  (devStoreId.isEmpty && _ownedDeviceIds.isNotEmpty))) {
            throw ApiException(
              message:
                  'Nút $code chưa được Admin cấp phát cho cửa hàng của bạn.',
              statusCode: 403,
            );
          }
        }
      }

      final verifiedId = lookup['deviceId']?.toString().trim().isNotEmpty == true
          ? lookup['deviceId'].toString().trim()
          : code;
      final claimedOnServer = lookup['isClaimed'] == true;
      Map<String, dynamic>? detail;
      if (claimedOnServer) {
        try {
          detail = await DevicesApiService().getDeviceById(verifiedId);
        } catch (_) {}
      }

      if (!mounted) return;
      widget.tour?.setBusy(false);
      setState(() {
        _busy = false;
        _identifiedDeviceId = verifiedId;
        _isClaimed = claimedOnServer;
        _viaBle = viaBle;
        _lookupData = detail != null ? <String, dynamic>{...lookup, ...detail} : lookup;
        if (detail != null) {
          _claimedDevice = DeviceModel.fromJson(detail);
        }
        _step = 2;
        _notice = viaBle
            ? 'Đã đọc mã thật $verifiedId qua Bluetooth và đối chiếu thành công trên hệ thống.'
            : 'Đã tìm thấy nút $verifiedId trên hệ thống. Xác nhận ghép nối để đồng bộ dữ liệu cửa hàng.';
      });
      if (viaBle && !_wifiConfigured) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_wifiConfigured) {
            _openWifiProvisioning();
          }
        });
      }
    } catch (e) {
      widget.tour?.setBusy(false);
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e is ApiException
              ? e.message
              : e is StateError
                  ? e.message.toString()
                  : 'Không tìm thấy mã nút trên hệ thống. Vui lòng kiểm tra lại mã.';
        });
      }
    }
  }

  /// Bước 2A: Mở bảng nạp Wi-Fi 2.4GHz qua BLE thật (GATT FFF2 + quét mạng FFF4)
  Future<void> _openWifiProvisioning() async {
    final id = _identifiedDeviceId ?? _code.text.trim();
    await WifiProvisioningSheet.show(
      context: context,
      initialSsid: _configuredSsid ?? '',
      deviceId: id,
      bleDevice: _connectedBleDevice,
      initialNetworks: List<String>.unmodifiable(_scannedWifiNetworks),
      onConnected: (newSsid) {
        if (!mounted) return;
        unawaited(
          context.read<DeviceProvider?>()?.markDevicePaired(id) ??
              DeviceProvider.persistPairedDeviceId(id),
        );
        setState(() {
          _wifiConfigured = true;
          _configuredSsid = newSsid;
          _notice = 'Đã gửi cấu hình Wi-Fi "$newSsid" tới nút $id qua Bluetooth!';
        });
      },
    );
  }

  String _friendlyErrorMessage(Object e) {
    if (e is ApiException) {
      if (e.statusCode == 401 ||
          e.message.trim().toLowerCase() == 'unauthorized') {
        return 'Phiên đăng nhập đã hết hạn hoặc chưa hợp lệ. Vui lòng đăng xuất và đăng nhập lại.';
      }
      return e.message;
    }
    if (e is StateError) {
      return e.message.toString();
    }
    return 'Không thể lưu thiết bị lên hệ thống. Vui lòng kiểm tra lại mã ghép nối.';
  }

  /// Bước 2B: Xác nhận ghép nối, tự động đồng bộ data cửa hàng Store A & lưu nút → Bước 3
  Future<void> _confirmAndSaveDevice() async {
    final id = _identifiedDeviceId ?? _code.text.trim();
    if (id.isEmpty || _busy) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      await ApiClient().ensureAuthenticated();
      if (!ApiClient().isAuthenticated) {
        await ApiClient().refreshSession();
      }
      if (!mounted) return;
      final isCustomer = context.read<UserProvider?>()?.isCustomer ?? true;
      if (isCustomer) {
        if (_addresses.isEmpty) {
          setState(() {
            _busy = false;
            _error =
                'Vui lòng thêm và lưu địa chỉ giao hàng mặc định trước khi hoàn tất lưu nút bấm.';
          });
          return;
        }
        final chosen = _addresses.firstWhere(
          (a) => a.id == _selectedAddressId,
          orElse: () => _addresses.firstWhere(
            (a) => a.isDefault,
            orElse: () => _addresses.first,
          ),
        );
        if (!chosen.isDefault && chosen.id.isNotEmpty) {
          final addrProv = context.read<AddressProvider?>();
          await AddressApiService().setDefaultAddress(chosen.id);
          await addrProv?.loadAddresses();
        }
      }

      Map<String, dynamic>? claimedRaw;
      if (!_isClaimed) {
        if (_viaBle && isCustomer) {
          Object? primaryBleError;
          try {
            claimedRaw = await DevicesApiService().bleClaim(id, bleConnected: true);
          } catch (e) {
            debugPrint('[ConnectDeviceSheet] bleClaim note: $e');
            primaryBleError = e;
            if (e is ApiException && e.statusCode == 401) {
              final refreshed = await ApiClient().refreshSession();
              if (refreshed) {
                try {
                  claimedRaw = await DevicesApiService().bleClaim(id, bleConnected: true);
                  primaryBleError = null;
                } catch (retryErr) {
                  primaryBleError = retryErr;
                }
              }
            }
            if (claimedRaw == null) {
              final payload = <String, dynamic>{'code': id};
              if (_pairToken.text.trim().isNotEmpty) {
                payload['pairingCode'] = _pairToken.text.trim();
              }
              try {
                claimedRaw = await DevicesApiService().configureByCode(payload);
              } catch (err2) {
                debugPrint('[ConnectDeviceSheet] configureByCode fallback note: $err2');
                if (!_wifiConfigured) {
                  if (primaryBleError is ApiException &&
                      primaryBleError.statusCode != 401 &&
                      primaryBleError.message.trim().toLowerCase() != 'unauthorized') {
                    throw primaryBleError;
                  }
                  rethrow;
                }
              }
            }
          }
        } else {
          final payload = <String, dynamic>{'code': id};
          if (_pairToken.text.trim().isNotEmpty) {
            payload['pairingCode'] = _pairToken.text.trim();
          }
          try {
            claimedRaw = await DevicesApiService().configureByCode(payload);
          } catch (e) {
            debugPrint('[ConnectDeviceSheet] configureByCode note: $e');
            if (!_wifiConfigured) {
              if (e is ApiException && e.statusCode == 403 && isCustomer) {
                throw StateError(
                  'Nút đang thuộc kho cửa hàng. Hãy bấm "Tìm & kết nối Bluetooth" ở Bước 1 để nhận quyền ghép nối vào tài khoản của bạn.',
                );
              }
              rethrow;
            }
          }
        }
      }

      // Đọc bản ghi đầy đủ (gồm storeId, storeName, products của cửa hàng kích hoạt nút)
      Map<String, dynamic>? freshRaw = await _hydrateStoreContext(id, rawDevice: claimedRaw);
      try {
        freshRaw = await _hydrateStoreContext(id);
      } catch (_) {}

      final DeviceModel? syncedModel =
          freshRaw != null ? DeviceModel.fromJson(freshRaw) : _claimedDevice;

      if (_viaBle || _wifiConfigured || syncedModel != null) {
        if (mounted) {
          final dp = context.read<DeviceProvider?>();
          if (dp != null) {
            await dp.markDevicePaired(
              id,
              battery: syncedModel?.reportedBattery,
              wifiRssi: syncedModel?.wifiRssi,
              lastSeenAt: syncedModel?.lastSeenAt,
              device: syncedModel,
            );
          } else {
            await DeviceProvider.persistPairedDeviceId(id);
          }
        } else {
          await DeviceProvider.persistPairedDeviceId(id);
        }
      }

      if (!mounted) return;
      setState(() {
        _busy = false;
        if (syncedModel != null) _claimedDevice = syncedModel;
        _step = 3;
        _notice = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _friendlyErrorMessage(e);
        });
      }
    }
  }

  Widget _buildStepPill(int index, String label) {
    final active = _step == index;
    final done = _step > index;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: active || done
            ? const Color(0xFFE0F2FE)
            : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: active || done
              ? _brandBlue.withValues(alpha: 0.35)
              : Colors.transparent,
        ),
      ),
      child: Text(
        '$index. $label',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: active || done ? FontWeight.w700 : FontWeight.w600,
          color: active || done ? _brandBlue : const Color(0xFF64748B),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_busy,
        child: ASheetScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header matching Web "Kết nối nút bấm thông minh"
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Kết nối nút bấm thông minh',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                            letterSpacing: -0.3,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Đọc mã thật trên nút và đối chiếu với hệ thống.',
                          style: TextStyle(
                            fontSize: 13,
                            color: Color(0xFF64748B),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: _busy ? null : () => Navigator.pop(context, _step == 3),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: const Icon(
                        LucideIcons.x,
                        size: 18,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // 3 Step Pills (single clean row)
              Row(
                children: [
                  Expanded(child: _buildStepPill(1, 'Nhận diện')),
                  const SizedBox(width: 6),
                  Expanded(child: _buildStepPill(2, 'Cấu hình')),
                  const SizedBox(width: 6),
                  Expanded(child: _buildStepPill(3, 'Hoàn tất')),
                ],
              ),
              const SizedBox(height: 18),

              // Notice banner
              if (_notice != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0F9FF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFBAE6FD)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(LucideIcons.info, size: 17, color: _brandBlue),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _notice!,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF0C4A6E),
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],

              // Error banner
              if (_error != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFFECACA)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(LucideIcons.alertCircle, size: 17, color: Color(0xFFDC2626)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _error!,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFFDC2626),
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],

              // ================= STEP 1: NHẬN DIỆN NÚT =================
              if (_step == 1) ...[
                if (_hasEligibleDeposit == false) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFFDE68A)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          (context.read<UserProvider?>()?.isStoreOwner ?? false)
                              ? 'Cửa hàng chưa được cấp phát nút bấm'
                              : 'Chưa được kích hoạt gói',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF92400E),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          (context.read<UserProvider?>()?.isStoreOwner ?? false)
                              ? 'Cửa hàng của bạn chưa được Admin cấp phát nút bấm nào vào kho. Vui lòng chờ Admin cấp phát nút trước khi quét và kết nối.'
                              : 'Chưa được kích hoạt gói, hãy ra cửa hàng đặt cọc nút và kích hoạt nhé.',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF78350F),
                            height: 1.4,
                          ),
                        ),
                        if (!(context.read<UserProvider?>()?.isStoreOwner ??
                            false)) ...[
                          const SizedBox(height: 10),
                          ElevatedButton(
                            onPressed: () {
                              Navigator.of(context).pop(false);
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const CustomerButtonsScreen(),
                                ),
                              );
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _brandBlue,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: const Text(
                              'Xem gói & hợp đồng thuê nút',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                // Card 1: Bluetooth (Primary)
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Cách 1 · Kết nối trực tiếp qua Bluetooth',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Giữ nút vật lý 5 giây cho tới khi đèn xanh dương nhấp nháy.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 48,
                        child: ElevatedButton.icon(
                          onPressed: (_busy || _bleScanning || _checkingDeposit || _hasEligibleDeposit != true)
                              ? null
                              : _startBluetoothConnect,
                          icon: (_busy || _bleScanning)
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                                  ),
                                )
                              : const Icon(LucideIcons.bluetooth, size: 18),
                          label: Text(
                            _bleScanning
                                ? 'Đang quét sóng Bluetooth...'
                                : _busy
                                    ? 'Đang kết nối Bluetooth...'
                                    : 'Tìm & kết nối Bluetooth',
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _brandBlue,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: (_busy || _checkingDeposit || _hasEligibleDeposit != true)
                            ? null
                            : _restoreOrCheckPairing,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF334155),
                          side: const BorderSide(color: Color(0xFFE2E8F0)),
                          backgroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        ),
                        child: const Text(
                          'Khôi phục / kiểm tra ghép nối đã gửi',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),

                // Native Android/iOS real BLE scan results
                if (!kIsWeb && _nativeBleDevices.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Text(
                    'Thiết bị Bluetooth phát hiện quanh đây:',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF64748B),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ..._nativeBleDevices.map((dev) {
                    final bleDev = dev['bleDevice'] as BluetoothDevice;
                    final dName = dev['name'] as String;
                    final dId = dev['deviceId'] as String;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.45)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: const Color(0xFFECFDF5),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              LucideIcons.bluetoothConnected,
                              color: Color(0xFF059669),
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  dName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                Text(
                                  'Sóng: ${dev['rssi']} dBm',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          ElevatedButton(
                            onPressed: _busy
                                ? null
                                : () => _connectNativeBleDevice(bleDev, dId),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _brandBlue,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: const Text(
                              'Kết nối',
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],

                const SizedBox(height: 16),
                Row(
                  children: const [
                    Expanded(child: Divider(color: Color(0xFFE2E8F0))),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: 10),
                      child: Text(
                        'HOẶC NHẬP MÃ NÚT',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF94A3B8),
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                    Expanded(child: Divider(color: Color(0xFFE2E8F0))),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  key: widget.tour?.key(TourStep.code),
                  controller: _code,
                  onChanged: (value) => widget.tour?.codeChanged(value),
                  enabled: !_busy && _hasEligibleDeposit == true,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (val) => _verifyCodeOnServer(val, viaBle: false),
                  decoration: InputDecoration(
                    hintText: 'Nhập mã nút (VD: SOB-000003)',
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: _brandBlue, width: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 46,
                  child: OutlinedButton(
                    key: widget.tour?.key(TourStep.connect),
                    onPressed: (_busy || _checkingDeposit || _hasEligibleDeposit != true)
                        ? null
                        : () => _verifyCodeOnServer(_code.text, viaBle: false),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF0F172A),
                      side: const BorderSide(color: Color(0xFFCBD5E1)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'Kiểm tra nút trên hệ thống',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],

              // ================= STEP 2: XÁC NHẬN & CẤU HÌNH =================
              if (_step == 2) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: const Color(0xFFE0F2FE),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(LucideIcons.cpu, color: _brandBlue, size: 20),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _identifiedDeviceId ?? _code.text.trim(),
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  !(context.read<UserProvider?>()?.isCustomer ??
                                          true)
                                      ? 'Đã đối chiếu ID với kho cửa hàng (chỉ pair, không nạp Wi-Fi)'
                                      : _viaBle
                                          ? 'Đã kết nối Bluetooth thật • Sẵn sàng nạp Wi-Fi'
                                          : _isClaimed
                                              ? 'Đã thuộc tài khoản của bạn trên hệ thống'
                                              : 'Sẵn sàng ghép nối vào tài khoản',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (_storeNameDisplay != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          'Cửa hàng kích hoạt: $_storeNameDisplay',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _hasAssignedStoreProduct
                              ? 'Sản phẩm đã gán: ${_claimedDevice!.product}'
                              : 'Chưa gán sản phẩm — chọn món của $_storeNameDisplay ngay ở bước hoàn tất.',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: _hasAssignedStoreProduct
                                ? const Color(0xFF047857)
                                : const Color(0xFFB45309),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                if (context.read<UserProvider?>()?.isCustomer ?? true) ...[
                  // Nạp Wi-Fi 2.4GHz qua BLE (chỉ dành cho Khách hàng)
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _openWifiProvisioning,
                    icon: Icon(
                      _wifiConfigured ? LucideIcons.checkCircle2 : LucideIcons.wifi,
                      size: 18,
                      color: _wifiConfigured ? const Color(0xFF059669) : _brandBlue,
                    ),
                    label: Text(
                      _wifiConfigured
                          ? 'Đã nạp Wi-Fi: $_configuredSsid (Đổi mạng khác)'
                          : 'Cấu hình Wi-Fi 2.4GHz qua Bluetooth',
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF0F172A),
                      side: BorderSide(
                        color: _wifiConfigured
                            ? const Color(0xFF10B981)
                            : _brandBlue.withValues(alpha: 0.45),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                ] else ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0F9FF),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFBAE6FD)),
                    ),
                    child: const Text(
                      'Cửa hàng chỉ thực hiện nhận diện / pair nút trong lô được cấp phát. Khách hàng sẽ tự cấu hình Wi-Fi 2.4GHz và chọn sản phẩm khi mang nút về nhà.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF0369A1),
                        height: 1.4,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                if (context.read<UserProvider?>()?.isCustomer ?? true) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Expanded(
                              child: Row(
                                children: [
                                  Icon(LucideIcons.mapPin, size: 16, color: _brandBlue),
                                  SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      'Địa chỉ giao hàng mặc định',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (_addresses.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              TextButton(
                                onPressed: _savingAddress
                                    ? null
                                    : _openFullAddressPickerSheet,
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(0, 28),
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: const Text(
                                  '+ Thêm (Search / GPS)',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: _brandBlue,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (_addresses.isNotEmpty && !_showNewAddressForm)
                          DropdownButtonFormField<String>(
                            initialValue: _addresses.any((a) => a.id == _selectedAddressId)
                                ? _selectedAddressId
                                : _addresses.first.id,
                            isExpanded: true,
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: Colors.white,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                              ),
                            ),
                            items: _addresses.map((addr) {
                              final label =
                                  '${addr.recipientName} · ${addr.phone} · ${addr.fullAddress}${addr.isDefault ? ' (Mặc định)' : ''}';
                              return DropdownMenuItem<String>(
                                value: addr.id,
                                child: Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              );
                            }).toList(),
                            onChanged: _busy
                                ? null
                                : (val) {
                                    if (val != null) _selectDefaultAddress(val);
                                  },
                          )
                        else ...[
                          OutlinedButton.icon(
                            onPressed: _savingAddress
                                ? null
                                : _openFullAddressPickerSheet,
                            icon: const Icon(LucideIcons.mapPin, size: 15),
                            label: const Text(
                              'Tìm địa chỉ · Lấy GPS · Bản đồ',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _brandBlue,
                              side: const BorderSide(color: _brandBlue),
                              backgroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _addrName,
                            enabled: !_savingAddress,
                            decoration: InputDecoration(
                              hintText: 'Tên người nhận',
                              filled: true,
                              fillColor: Colors.white,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _addrPhone,
                            enabled: !_savingAddress,
                            keyboardType: TextInputType.phone,
                            decoration: InputDecoration(
                              hintText: 'Số điện thoại nhận hàng',
                              filled: true,
                              fillColor: Colors.white,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _addrDetail,
                            enabled: !_savingAddress,
                            decoration: InputDecoration(
                              hintText: 'Địa chỉ chi tiết (số nhà, đường, phường/xã...)',
                              filled: true,
                              fillColor: Colors.white,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton(
                            onPressed: _savingAddress ? null : _saveNewDefaultAddress,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _brandBlue,
                              side: const BorderSide(color: _brandBlue),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: Text(
                              _savingAddress
                                  ? 'Đang lưu địa chỉ...'
                                  : 'Lưu làm địa chỉ mặc định',
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                Row(
                  children: [
                    OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _step = 1;
                                _error = null;
                                _notice = null;
                              }),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF475569),
                        side: const BorderSide(color: Color(0xFFE2E8F0)),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text('Quay lại'),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: ElevatedButton(
                          onPressed: _busy ? null : _confirmAndSaveDevice,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _brandBlue,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: _busy
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                                  ),
                                )
                              : const Text(
                                  'Xác nhận & lưu thiết bị',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],

              // ================= STEP 3: ĐÃ LƯU TRÊN HỆ THỐNG =================
              if (_step == 3) ...[
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: Column(
                    children: [
                      const Icon(
                        LucideIcons.checkCircle2,
                        size: 44,
                        color: Color(0xFF059669),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Đã lưu nút bấm trên hệ thống!',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF065F46),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Mã thiết bị: ${_identifiedDeviceId ?? _code.text.trim()}${_configuredSsid != null ? ' • Wi-Fi: $_configuredSsid' : ''}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFF047857),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (_storeNameDisplay != null || _storeIdDisplay != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFA7F3D0)),
                          ),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(
                                    LucideIcons.store,
                                    size: 15,
                                    color: _brandBlue,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      _storeNameDisplay ?? 'Đã liên kết cửa hàng ($_storeIdDisplay)',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _hasAssignedStoreProduct
                                    ? 'Sản phẩm sẵn sàng: ${_claimedDevice!.product}'
                                    : 'Chưa gán sản phẩm — hãy chọn món của cửa hàng này để đặt 1 chạm.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: _hasAssignedStoreProduct
                                      ? const Color(0xFF047857)
                                      : const Color(0xFFB45309),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (!_hasAssignedStoreProduct) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 48,
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _pickProductForBoundStore,
                      icon: const Icon(LucideIcons.packagePlus, size: 18),
                      label: Text(
                        _storeNameDisplay != null
                            ? 'Chọn sản phẩm của $_storeNameDisplay'
                            : 'Chọn sản phẩm của cửa hàng',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _brandBlue,
                        side: const BorderSide(color: _brandBlue, width: 1.4),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                SizedBox(
                  height: 48,
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(context, true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _brandBlue,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text(
                      'Hoàn tất',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
}
