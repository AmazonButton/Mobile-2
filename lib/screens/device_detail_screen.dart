import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../providers/device_provider.dart';
import '../providers/user_provider.dart';
import '../services/api_client.dart';
import '../services/devices_api_service.dart';
import '../services/system_staff_api_service.dart';
import '../widgets/devices/device_order_sheet.dart';
import '../widgets/modals/connect_device_sheet.dart';
import '../widgets/modals/keymap_config_sheet.dart';
import '../widgets/modals/product_selection_sheet.dart';
import '../widgets/modals/rename_device_dialog.dart';
import '../widgets/modals/wifi_provisioning_sheet.dart';
import 'customer_buttons_screen.dart';
import 'store_selection_screen.dart';

class DeviceDetailScreen extends StatefulWidget {
  final String? deviceId;
  final String deviceName;
  final String room;
  final String productName;
  final String productPrice;
  final String? productImageUrl;
  final int battery;
  final String wifiSsid;

  const DeviceDetailScreen({
    super.key,
    this.deviceId,
    this.deviceName = 'Nút Bếp',
    this.room = 'Khu vực Bếp',
    this.productName = 'Nước Lavie 20L',
    this.productPrice = '65.000đ',
    this.productImageUrl,
    this.battery = 85,
    this.wifiSsid = '',
  });

  @override
  State<DeviceDetailScreen> createState() => _DeviceDetailScreenState();
}

enum _DevicePage { overview, connection }

class _DeviceDetailScreenState extends State<DeviceDetailScreen> {
  late String _deviceName;
  late String _productName;
  late String _productPrice;
  late int _battery;
  late String _wifiSsid;
  _DevicePage _page = _DevicePage.overview;
  bool _wifiChanged = false;
  bool _checkingLiveness = false;
  bool _submittingReturn = false;
  bool _returnRequestedLocally = false;

  String? _minUsageLockText(dynamic device) {
    final start = device?.installedAt as DateTime?;
    if (start == null) return null;
    final diff = start.add(const Duration(days: 3)).difference(DateTime.now());
    if (diff.isNegative || diff.inMinutes <= 0) return null;
    final days = diff.inDays;
    final hours = diff.inHours % 24;
    if (days > 0) {
      return '$days ngày${hours > 0 ? ' $hours giờ' : ''}';
    }
    return '${diff.inHours > 0 ? diff.inHours : 1} giờ';
  }

  Future<void> _handleRequestDeviceReturn(String targetDeviceId, {dynamic device}) async {
    final lockRemaining = _minUsageLockText(device);
    if (lockRemaining != null) {
      _showToast('Chính sách yêu cầu dùng tối thiểu 3 ngày kể từ khi kích hoạt (còn $lockRemaining nữa).');
      return;
    }
    final cleanId = targetDeviceId.trim();
    if (cleanId.isEmpty) {
      _showToast('Không xác định được mã thiết bị để gửi yêu cầu trả nút.');
      return;
    }
    if (_submittingReturn) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Xác nhận gửi yêu cầu trả nút?',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        content: SingleChildScrollView(
          child: Text(
            'Yêu cầu trả nút $cleanId sẽ được gửi ngay sang bộ phận Nhận nút trả. Nhân viên sẽ đến thu hồi nút, kiểm tra tình trạng hư hỏng và hoàn cọc tiền mặt trực tiếp theo tỷ lệ nguyên vẹn.',
            style: const TextStyle(fontSize: 13.5, height: 1.45, color: Color(0xFF475569)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB45309)),
            child: const Text('Gửi yêu cầu trả nút'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _submittingReturn = true);
    try {
      final res = await DevicesApiService().requestDeviceReturn(cleanId);
      if (!mounted) return;
      setState(() => _returnRequestedLocally = true);
      try {
        await context.read<DeviceProvider>().refreshDevices();
      } catch (_) {}
      final msg = (res['message'] ?? '').toString().trim();
      _showToast(
        msg.isNotEmpty
            ? msg
            : 'Đã gửi yêu cầu trả nút! Nhân viên sẽ đến thu hồi nút.',
      );
    } catch (e) {
      if (!mounted) return;
      _showToast(
        e is ApiException
            ? e.message
            : 'Không thể gửi yêu cầu trả nút lúc này. Vui lòng thử lại.',
      );
    } finally {
      if (mounted) setState(() => _submittingReturn = false);
    }
  }

  List<Map<String, dynamic>> _keymaps = const [];

  @override
  void initState() {
    super.initState();
    _deviceName = widget.deviceName;
    _productName = widget.productName;
    _productPrice = widget.productPrice;
    _battery = widget.battery;
    _wifiSsid = widget.wifiSsid;
    _loadKeymaps();
  }

  Future<void> _loadKeymaps() async {
    final id = widget.deviceId;
    if (id == null || id.trim().isEmpty) return;
    try {
      final raw = await DevicesApiService().getDeviceById(id, includeCustomerUsage: false);
      final list = raw['keymaps'];
      if (mounted && list is List) {
        final parsed = <Map<String, dynamic>>[];
        for (final item in list) {
          if (item is Map) {
            parsed.add(Map<String, dynamic>.from(item));
          }
        }
        setState(() => _keymaps = parsed);
      }
    } catch (_) {}
  }

  Future<void> _checkButtonActivity() async {
    final id = widget.deviceId;
    if (id == null || id.trim().isEmpty || _checkingLiveness) return;
    HapticFeedback.lightImpact();
    setState(() => _checkingLiveness = true);
    try {
      final provider = context.read<DeviceProvider>();
      final telemetry = await DevicesApiService().getTelemetry(id);
      await provider.loadDevices();

      final rawSeen =
          telemetry['lastSeenAt'] ??
          telemetry['occurredAt'] ??
          telemetry['createdAt'] ??
          telemetry['timestamp'];
      final parsedSeen = rawSeen is String ? DateTime.tryParse(rawSeen) : null;
      final rawBat = telemetry['batteryLevel'] ?? telemetry['battery'];
      final bat = rawBat is int ? rawBat : int.tryParse(rawBat?.toString() ?? '');
      final rawRssi =
          telemetry['wifiRSSI'] ?? telemetry['wifiRssi'] ?? telemetry['rssi'];
      final rssi = rawRssi is int ? rawRssi : int.tryParse(rawRssi?.toString() ?? '');

      if (parsedSeen != null || bat != null || rssi != null) {
        final now = DateTime.now();
        final isFresh =
            parsedSeen != null && now.difference(parsedSeen).inMinutes < 2;
        await provider.markDevicePaired(
          id,
          battery: bat,
          wifiRssi: rssi,
          lastSeenAt: parsedSeen,
          online: isFresh,
        );
      }

      if (!mounted) return;
      final latest = provider.getDeviceById(id);
      final summary = latest?.inactivitySummary();
      final msg = summary != null
          ? '⚠️ ${latest?.name ?? _deviceName}: $summary (Pin ${latest?.battery ?? _battery}%)'
          : (latest?.isOffline ?? false)
              ? '⚠️ Chưa nhận được tín hiệu hoạt động gần đây từ nút.'
              : '✅ ${latest?.name ?? _deviceName} đang hoạt động bình thường · Pin ${latest?.battery ?? _battery}%${rssi != null ? " · Wi-Fi $rssi dBm" : ""}';
      _showToast(msg);
    } catch (_) {
      if (mounted) {
        _showToast('Không thể kiểm tra tín hiệu nút lúc này. Vui lòng thử lại.');
      }
    } finally {
      if (mounted) setState(() => _checkingLiveness = false);
    }
  }

  String _formatPrice(String price) {
    final clean = price.replaceAll(RegExp(r'[^0-9]'), '');
    final numVal = int.tryParse(clean);
    if (numVal != null && numVal > 0) {
      final s = numVal.toString();
      final buffer = StringBuffer();
      for (int i = 0; i < s.length; i++) {
        if (i > 0 && (s.length - i) % 3 == 0) buffer.write('.');
        buffer.write(s[i]);
      }
      return '${buffer.toString()} ₫';
    }
    return price.isNotEmpty ? price : '0 ₫';
  }

  Future<void> _handleRename() async {
    final id = widget.deviceId;
    if (id == null || id.isEmpty) {
      _showToast('Không tìm thấy thiết bị');
      return;
    }
    final provider = context.read<DeviceProvider>();
    final current = provider.getDeviceById(id);
    if (current == null) {
      _showToast('Không tìm thấy thiết bị');
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => RenameDeviceDialog(
        initialName: current.name,
        onSave: (name) => provider.renameDevice(id, name),
      ),
    );
    if (!mounted || saved != true) return;
    setState(
      () => _deviceName = provider.getDeviceById(id)?.name ?? _deviceName,
    );
    _showToast('Đã đổi tên nút');
  }

  Future<void> _handleOpenKeymapConfig() async {
    HapticFeedback.lightImpact();
    final deviceId = widget.deviceId;
    if (deviceId == null || deviceId.isEmpty) {
      _showToast('Không tìm thấy thiết bị');
      return;
    }
    final saved = await KeymapConfigSheet.show(
      context: context,
      deviceId: deviceId,
      deviceName: _deviceName,
    );
    if (!mounted || saved != true) return;
    await _loadKeymaps();
    if (!mounted) return;
    final provider = context.read<DeviceProvider>();
    final device = provider.getDeviceById(deviceId);
    if (device != null) {
      setState(() {
        _productName = device.product;
        _productPrice = device.price;
      });
    }
  }

  void _handleChangeProduct() {
    HapticFeedback.lightImpact();
    ProductSelectionSheet.show(
      context: context,
      buttonName: _deviceName,
      currentProductName: _productName,
      deviceId: widget.deviceId,
      onSave: (selectedProduct, quantity) async {
        final deviceId = widget.deviceId;
        if (deviceId == null || deviceId.isEmpty) {
          throw StateError('Không tìm thấy thiết bị');
        }
        await context.read<DeviceProvider>().updateDeviceProduct(
          deviceId,
          selectedProduct,
          quantity: quantity,
        );
        if (!mounted) return;
        setState(() {
          _productName = selectedProduct.shortName;
          _productPrice = selectedProduct.priceFormatted;
        });

        _showToast('Đã gán $_productName vào $_deviceName');
      },
    );
  }

  Future<void> _handleChangeStore() async {
    final deviceId = widget.deviceId;
    if (deviceId == null || deviceId.isEmpty) {
      _showToast('Không tìm thấy thiết bị');
      return;
    }
    final provider = context.read<DeviceProvider>();
    final saved = await StoreSelectionScreen.show(
      context: context,
      deviceId: deviceId,
      onSave: (storeId) => provider.updateDeviceStore(deviceId, storeId),
    );
    if (!mounted || saved != true) return;
    final device = provider.getDeviceById(deviceId);
    if (device != null) {
      setState(() {
        _productName = device.product;
        _productPrice = device.price;
      });
    }
    _showToast('Đã đổi cửa hàng. Hãy chọn sản phẩm của cửa hàng mới.');
  }

  void _handleResetWifi() {
    HapticFeedback.lightImpact();
    WifiProvisioningSheet.show(
      context: context,
      deviceId: widget.deviceId,
      initialSsid: _wifiSsid,
      onConnected: (newSsid) {
        if (!mounted) return;
        setState(() {
          _wifiChanged = true;
          _wifiSsid = newSsid;
        });
        _showToast('Đã cấu hình Wi-Fi thành công: $newSsid');
      },
    );
  }

  Future<void> _handleRequestWarranty() async {
    final id = widget.deviceId;
    if (id == null || id.trim().isEmpty) {
      _showToast('Không tìm thấy thiết bị để gửi bảo hành');
      return;
    }
    final userProv = context.read<UserProvider?>();
    final canCreateWarrantyTicket =
        userProv != null && !userProv.isCustomer;
    if (!canCreateWarrantyTicket) {
      final goRecall = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text(
            'Bảo hành & thu hồi nút',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          content: const Text(
            'Để bảo hành hoặc thu hồi nút lỗi về kho, vui lòng gửi yêu cầu trả/thu hồi nút. Nhân viên kỹ thuật sẽ đến kiểm định tình trạng thiết bị và tự động hoàn cọc hoặc hỗ trợ đổi mới 1-1.',
            style: TextStyle(fontSize: 13.5, height: 1.45, color: Color(0xFF334155)),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Đóng'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Gửi yêu cầu thu hồi nút'),
            ),
          ],
        ),
      );
      if (goRecall == true && mounted) {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const CustomerButtonsScreen(initialTab: 1),
          ),
        );
      }
      return;
    }
    String issueType = 'BUTTON_STUCK';
    final descCtrl = TextEditingController();
    bool submitting = false;
    String? formErr;
    final submitted = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text(
            'Yêu cầu bảo hành 1-1',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Thiết bị: $_deviceName ($id)',
                  style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569)),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: issueType,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Tình trạng lỗi',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: const [
                    DropdownMenuItem(value: 'BUTTON_STUCK', child: Text('Nút bấm bị kẹt / không nhạy')),
                    DropdownMenuItem(value: 'BATTERY_DRAIN', child: Text('Pin tụt nhanh / không sạc được')),
                    DropdownMenuItem(value: 'WIFI_FAILURE', child: Text('Mất kết nối Wi-Fi liên tục')),
                    DropdownMenuItem(value: 'HARDWARE_FAULT', child: Text('Lỗi phần cứng khác')),
                  ],
                  onChanged: submitting
                      ? null
                      : (v) {
                          if (v != null) setDialog(() => issueType = v);
                        },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descCtrl,
                  maxLines: 3,
                  enabled: !submitting,
                  decoration: const InputDecoration(
                    labelText: 'Mô tả chi tiết lỗi',
                    hintText: 'Ví dụ: Bấm nút không sáng đèn, mất tín hiệu...',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (formErr != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    formErr!,
                    style: const TextStyle(fontSize: 12, color: Color(0xFFDC2626)),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.pop(ctx, false),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: submitting
                  ? null
                  : () async {
                      final desc = descCtrl.text.trim();
                      if (desc.length < 5) {
                        setDialog(() => formErr = 'Vui lòng mô tả lỗi tối thiểu 5 ký tự.');
                        return;
                      }
                      setDialog(() {
                        submitting = true;
                        formErr = null;
                      });
                      try {
                        await SystemStaffApiService().createWarrantyTicket({
                          'deviceId': id,
                          'faultGroup': 'GROUP_A',
                          'faultCode': issueType,
                          'inspectionNote': desc,
                        });
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } catch (e) {
                        if (ctx.mounted) {
                          setDialog(() {
                            submitting = false;
                            formErr = e is ApiException
                                ? e.message
                                : 'Không thể gửi phiếu bảo hành. Vui lòng thử lại.';
                          });
                        }
                      }
                    },
              child: Text(submitting ? 'Đang gửi...' : 'Gửi bảo hành'),
            ),
          ],
        ),
      ),
    );
    descCtrl.dispose();
    if (submitted == true && mounted) {
      _showToast('Đã gửi yêu cầu bảo hành 1-1 cho kỹ thuật viên!');
    }
  }

  Future<void> _handleTransferDevice() async {
    final id = widget.deviceId;
    if (id == null || id.isEmpty) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text(
          'Chuyển nhượng nút bấm',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
        content: Text(
          'Hủy gắn "$_deviceName" khỏi tài khoản hiện tại và tạo mã ghép nối mới để bàn giao cho người nhận?',
          style: const TextStyle(fontSize: 13.5, color: Color(0xFF475569)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Xác nhận chuyển'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      final res = await context.read<DeviceProvider>().transferDevice(id);
      if (!mounted) return;
      final data = res['data'] is Map ? res['data'] as Map : res;
      final newCode = (data['pairingCode'] ?? data['code'] ?? '').toString().trim();
      final msg = newCode.isNotEmpty
          ? 'Đã chuyển nhượng nút! Mã ghép nối mới: $newCode'
          : (res['message'] ?? 'Đã chuyển nhượng nút bấm thành công!').toString();
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF059669),
          duration: const Duration(seconds: 5),
          content: Text(msg),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            backgroundColor: const Color(0xFFDC2626),
            content: Text(
              e is ApiException
                  ? e.message
                  : 'Không thể chuyển nhượng nút bấm. Vui lòng thử lại.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _handleDeleteDevice() async {
    final id = widget.deviceId;
    if (id == null || id.isEmpty) return;
    final isCustomer = context.read<UserProvider?>()?.isCustomer ?? true;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          isCustomer ? 'Gỡ nút này khỏi tài khoản?' : 'Xóa nút này?',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
        content: Text(
          isCustomer
              ? 'Bạn có chắc chắn muốn hủy ghép nối "$_deviceName" khỏi tài khoản không?'
              : 'Bạn có chắc chắn muốn xóa "$_deviceName" khỏi hệ thống không?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy', style: TextStyle(color: Color(0xFF64748B))),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
            child: Text(isCustomer ? 'Gỡ nút' : 'Xóa nút'),
          ),
        ],
      ),
    );
    if (confirm == true && mounted) {
      try {
        await context.read<DeviceProvider>().removeDevice(
          id,
          isCustomer: isCustomer,
        );
        if (mounted) {
          Navigator.of(context).pop();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              backgroundColor: const Color(0xFF0F172A),
              content: Text(
                isCustomer
                    ? 'Đã hủy ghép nối nút bấm thành công'
                    : 'Đã xóa nút bấm thành công',
              ),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              backgroundColor: const Color(0xFFDC2626),
              content: Text(
                e is ApiException
                    ? e.message
                    : 'Không thể gỡ nút bấm. Vui lòng thử lại.',
              ),
            ),
          );
        }
      }
    }
  }

  void _showToast(String message) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF0F172A),
        content: Text(
          message,
          style: const TextStyle(fontWeight: FontWeight.w600, color: Colors.white),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _showPage(_DevicePage page) {
    FocusScope.of(context).unfocus();
    setState(() => _page = page);
  }

  @override
  Widget build(BuildContext context) {
    final device = context.select<DeviceProvider, dynamic>(
      (p) => widget.deviceId != null ? p.getDeviceById(widget.deviceId!) : null,
    );
    final userProv = context.watch<UserProvider?>();
    final isCustomer = userProv?.isCustomer ?? true;
    final userAddress = userProv?.address;
    final deliveryAddress = (userAddress != null && userAddress.trim().isNotEmpty)
        ? userAddress.trim()
        : 'Địa chỉ nhận hàng mặc định của bạn';

    final name = device?.name ?? _deviceName;
    final product = device?.product ?? _productName;
    final price = _formatPrice(device?.price ?? _productPrice);
    final battery = device?.battery ?? _battery;
    final store = (device?.storeName != null && device!.storeName!.trim().isNotEmpty)
        ? device.storeName!.trim()
        : 'Chưa liên kết cửa hàng';
    final wifi = (_wifiChanged ? _wifiSsid : device?.wifiSsid ?? _wifiSsid).trim();
    final hasWifi = wifi.isNotEmpty;
    final offline = device?.isOffline ?? false;
    final isPaired = hasWifi || (device?.isHardwarePaired ?? false);
    final isReady = isPaired && !offline && (device?.canOrder ?? true);
    final String? inactivityLabel = device?.inactivitySummary() as String?;
    final bool prolongedInactive = device?.isProlongedInactive() == true;
    final bool isReturnRequested =
        _returnRequestedLocally ||
        device?.inventoryState == 'RETURN_IN_TRANSIT' ||
        device?.rentalStatus == 'RETURN_REQUESTED';

    return PopScope(
      canPop: _page == _DevicePage.overview,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _showPage(_DevicePage.overview);
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          toolbarHeight: 64,
          leadingWidth: 68,
          leading: Padding(
            padding: const EdgeInsets.only(left: 14),
            child: Center(
              child: InkWell(
                onTap: () {
                  if (_page == _DevicePage.overview) {
                    Navigator.of(context).maybePop();
                  } else {
                    _showPage(_DevicePage.overview);
                  }
                },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: const Icon(LucideIcons.chevronLeft, size: 20, color: Color(0xFF0F172A)),
                ),
              ),
            ),
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _page == _DevicePage.overview ? name : 'Cấu hình Wi-Fi',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
              if (_page == _DevicePage.overview) ...[
                const SizedBox(height: 2),
                Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: !isPaired
                            ? const Color(0xFF94A3B8)
                            : offline
                                ? const Color(0xFFDC2626)
                                : prolongedInactive
                                    ? const Color(0xFFD97706)
                                    : isReady
                                        ? const Color(0xFF10B981)
                                        : const Color(0xFF94A3B8),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        !isPaired
                            ? 'Chưa ghép nối'
                            : offline
                                ? (inactivityLabel ?? 'Mất kết nối Wi-Fi')
                                : prolongedInactive
                                    ? (inactivityLabel ?? 'Không hoạt động > 24h')
                                    : isReady
                                        ? 'Sẵn sàng 1 chạm'
                                        : 'Tạm khóa đặt hàng',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: !isPaired
                              ? const Color(0xFF64748B)
                              : offline
                                  ? const Color(0xFFDC2626)
                                  : prolongedInactive
                                      ? const Color(0xFFD97706)
                                      : isReady
                                          ? const Color(0xFF059669)
                                          : const Color(0xFF64748B),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
          actions: [
            if (isCustomer && _page == _DevicePage.overview)
              Padding(
                padding: const EdgeInsets.only(right: 14),
                child: Center(
                  child: InkWell(
                    key: const ValueKey('renameDevice'),
                    onTap: _handleRename,
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFDBEAFE)),
                      ),
                      child: const Icon(LucideIcons.pencil, size: 16, color: Color(0xFF2563EB)),
                    ),
                  ),
                ),
              ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Container(color: const Color(0xFFF1F5F9), height: 1),
          ),
        ),

        // ── STICKY FLOATING ORDER BAR (CHỈ DÀNH CHO KHÁCH HÀNG) ──
        bottomNavigationBar: isCustomer && _page == _DevicePage.overview
            ? Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: const Border(
                    top: BorderSide(color: Color(0xFFE2E8F0), width: 1),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      blurRadius: 16,
                      offset: const Offset(0, -4),
                    ),
                  ],
                ),
                child: SafeArea(
                  top: false,
                  child: Center(
                    heightFactor: 1.0,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: Builder(
                        builder: (context) {
                          final assignedKeyCount = _keymaps.where((km) {
                            final prodMap = km['product'] is Map ? km['product'] as Map : null;
                            return (km['productId'] ?? prodMap?['id']) != null &&
                                km['enabled'] != false;
                          }).length;
                          final isMultiKey = assignedKeyCount > 1;
                          return Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        isMultiKey ? 'Cấu hình nút bấm' : 'Đơn giá món chính',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w500,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        isMultiKey ? 'Đã gán $assignedKeyCount/9 phím' : price,
                                        style: const TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w900,
                                          color: Color(0xFF0E6BA8),
                                          letterSpacing: -0.3,
                                        ),
                                      ),
                                      const SizedBox(height: 1),
                                      Text(
                                        isMultiKey
                                            ? 'Bấm phím 1–9 trên nút hoặc đặt tại đây'
                                            : 'Freeship • Giao ngay ⚡',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w500,
                                          color: Color(0xFF94A3B8),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Flexible(
                                  flex: 0,
                                  child: ElevatedButton(
                                    onPressed: () {
                                      HapticFeedback.mediumImpact();
                                      showDeviceOrderSheet(context, device);
                                    },
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF0E6BA8),
                                      foregroundColor: Colors.white,
                                      elevation: 0,
                                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(LucideIcons.zap, size: 17),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            isMultiKey ? 'Đặt hàng nhanh' : 'Đặt hàng ngay',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 14.5,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: 0.2,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              )
            : null,

        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: switch (_page) {
                    _DevicePage.overview => [
                      if (!isCustomer) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFFA7F3D0)),
                          ),
                          child: const Row(
                            children: [
                              Icon(
                                LucideIcons.eye,
                                color: Color(0xFF047857),
                                size: 18,
                              ),
                              SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Chế độ giám sát thiết bị — chỉ xem trạng thái nút, pin và sản phẩm đang gán.',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF065F46),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      if (isPaired && (offline || prolongedInactive)) ...[
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: offline
                                ? const Color(0xFFFEF2F2)
                                : const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: offline
                                  ? const Color(0xFFFECACA)
                                  : const Color(0xFFFDE68A),
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  offline
                                      ? LucideIcons.wifiOff
                                      : LucideIcons.clockAlert,
                                  size: 18,
                                  color: offline
                                      ? const Color(0xFFDC2626)
                                      : const Color(0xFFD97706),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      inactivityLabel ??
                                          (offline
                                              ? 'Nút mất kết nối trực tuyến'
                                              : 'Nút không hoạt động quá 24 giờ'),
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w800,
                                        color: offline
                                            ? const Color(0xFF991B1B)
                                            : const Color(0xFF92400E),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      offline
                                          ? 'Quá 2 phút chưa nhận tín hiệu nhịp tim từ nút. Vui lòng kiểm tra nguồn pin hoặc Wi-Fi 2.4GHz.'
                                          : 'Hơn 24 giờ chưa ghi nhận tương tác mới. Hãy bấm thử kiểm tra hoặc cài đặt lại Wi-Fi.',
                                      style: TextStyle(
                                        fontSize: 12,
                                        height: 1.35,
                                        color: offline
                                            ? const Color(0xFFB91C1C)
                                            : const Color(0xFFB45309),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (isCustomer) ...[
                                const SizedBox(width: 8),
                                Flexible(
                                  flex: 0,
                                  child: TextButton(
                                    onPressed: () =>
                                        _showPage(_DevicePage.connection),
                                    child: const Text(
                                      'Kiểm tra',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      if (isCustomer) ...[
                      if (!isPaired &&
                          widget.deviceId != null &&
                          widget.deviceId!.trim().isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFFFDE68A)),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(
                                  LucideIcons.bluetoothSearching,
                                  size: 18,
                                  color: Color(0xFFD97706),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Nút chưa ghép nối phần cứng',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF92400E),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      store == 'Chưa liên kết cửa hàng'
                                          ? 'Ghép nối để nhận dữ liệu cửa hàng & nạp Wi-Fi.'
                                          : 'Ghép nối để đồng bộ từ $store & đặt hàng 1 chạm.',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Color(0xFFB45309),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton(
                                onPressed: () => ConnectDeviceSheet.showAndRefresh(
                                  context,
                                  initialDeviceId: widget.deviceId,
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF0E6BA8),
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                child: const Text(
                                  'Ghép nối',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      // ── 1. GRAB DELIVERY STRIP (Thanh địa chỉ giao hàng) ──
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.02),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: const Color(0xFFEFF6FF),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                LucideIcons.mapPin,
                                color: Color(0xFF2563EB),
                                size: 18,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 2,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      const Text(
                                        'Giao đến',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w500,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFDCFCE7),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: const Text(
                                          '⚡ 15-30 phút',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF15803D),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    deliveryAddress,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 14),

                      // ── 2. GRAB QUICK SERVICE SHORTCUTS (4 Icon Tròn Phong Cách Grab) ──
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.02),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: _GrabServiceIcon(
                                icon: LucideIcons.activity,
                                iconWidget: const _Keypad9GridIcon(color: Color(0xFF0E6BA8)),
                                label: '9 phím',
                                iconColor: const Color(0xFF0E6BA8),
                                bgColor: const Color(0xFFE0F2FE),
                                onTap: _handleOpenKeymapConfig,
                              ),
                            ),
                            Expanded(
                              child: _GrabServiceIcon(
                                icon: LucideIcons.store,
                                label: 'Cửa hàng',
                                iconColor: const Color(0xFF7C3AED),
                                bgColor: const Color(0xFFF5F3FF),
                                onTap: _handleChangeStore,
                              ),
                            ),
                            Expanded(
                              child: _GrabServiceIcon(
                                icon: LucideIcons.activity,
                                label: _checkingLiveness ? 'Đang đo...' : 'Kiểm tra',
                                iconColor: const Color(0xFF0E7490),
                                bgColor: const Color(0xFFECFEFF),
                                onTap: _checkButtonActivity,
                              ),
                            ),
                            Expanded(
                              child: _GrabServiceIcon(
                                icon: LucideIcons.wifi,
                                label: 'Cài Wi-Fi',
                                iconColor: const Color(0xFF059669),
                                bgColor: const Color(0xFFECFDF5),
                                onTap: () => _showPage(_DevicePage.connection),
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 14),
                      ],

                      // ── 3. THẺ DANH SÁCH MÓN TRÊN 9 PHÍM ──
                      Builder(
                        builder: (context) {
                          final assignedKeys = _keymaps
                              .where((km) {
                                final prodMap = km['product'] is Map ? km['product'] as Map : null;
                                return (km['productId'] ?? prodMap?['id']) != null &&
                                    km['enabled'] != false;
                              })
                              .toList()
                            ..sort((a, b) =>
                                (int.tryParse('${a['keyCode'] ?? a['key'] ?? 0}') ?? 0).compareTo(
                                    int.tryParse('${b['keyCode'] ?? b['key'] ?? 0}') ?? 0));

                          return Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.03),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Expanded(
                                      child: Text(
                                        'Danh sách món trên 9 phím',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    InkWell(
                                      onTap: _handleOpenKeymapConfig,
                                      borderRadius: BorderRadius.circular(8),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFEFF6FF),
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(color: const Color(0xFFDBEAFE)),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const _Keypad9GridIcon(color: Color(0xFF0E6BA8), size: 12),
                                            const SizedBox(width: 5),
                                            Text(
                                              assignedKeys.isNotEmpty
                                                  ? '${assignedKeys.length}/9 PHÍM'
                                                  : '9 PHÍM',
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w800,
                                                color: Color(0xFF0E6BA8),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),
                                if (assignedKeys.length > 1) ...[
                                  for (int i = 0; i < assignedKeys.length; i++) ...[
                                    Builder(
                                      builder: (_) {
                                        final km = assignedKeys[i];
                                        final prodMap = km['product'] is Map ? km['product'] as Map : null;
                                        final storeMap = km['store'] is Map ? km['store'] as Map : null;
                                        final kNum = '${km['keyCode'] ?? km['key'] ?? (i + 1)}';
                                        final kName = '${km['label'] ?? prodMap?['name'] ?? 'Sản phẩm'}';
                                        final kQty = '${km['quantity'] ?? km['qty'] ?? 1}';
                                        final kStore = '${km['storeName'] ?? storeMap?['name'] ?? store}';
                                        return Padding(
                                          padding: EdgeInsets.only(
                                            bottom: i < assignedKeys.length - 1 ? 8 : 0,
                                          ),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFF8FAFC),
                                              borderRadius: BorderRadius.circular(14),
                                              border: Border.all(color: const Color(0xFFE2E8F0)),
                                            ),
                                            child: Row(
                                              children: [
                                                Container(
                                                  width: 28,
                                                  height: 28,
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFF0E6BA8),
                                                    borderRadius: BorderRadius.circular(8),
                                                  ),
                                                  alignment: Alignment.center,
                                                  child: Text(
                                                    kNum,
                                                    style: const TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 13,
                                                      fontWeight: FontWeight.w800,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      Text(
                                                        kName,
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: const TextStyle(
                                                          fontSize: 14,
                                                          fontWeight: FontWeight.w700,
                                                          color: Color(0xFF0F172A),
                                                        ),
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        kStore,
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: const TextStyle(
                                                          fontSize: 11.5,
                                                          color: Color(0xFF64748B),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFE0F2FE),
                                                    borderRadius: BorderRadius.circular(8),
                                                  ),
                                                  child: Text(
                                                    '×$kQty',
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.w800,
                                                      color: Color(0xFF0E6BA8),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ],
                                ] else ...[
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        width: 72,
                                        height: 72,
                                        decoration: BoxDecoration(
                                          gradient: const LinearGradient(
                                            colors: [Color(0xFFEFF6FF), Color(0xFFDBEAFE)],
                                            begin: Alignment.topLeft,
                                            end: Alignment.bottomRight,
                                          ),
                                          borderRadius: BorderRadius.circular(18),
                                          border: Border.all(color: const Color(0xFFBFDBFE)),
                                        ),
                                        child: const Center(
                                          child: Icon(
                                            LucideIcons.packageCheck,
                                            color: Color(0xFF2563EB),
                                            size: 34,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              product,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w800,
                                                color: Color(0xFF0F172A),
                                                height: 1.25,
                                              ),
                                            ),
                                            const SizedBox(height: 5),
                                            Row(
                                              children: [
                                                const Icon(LucideIcons.store, size: 12, color: Color(0xFF64748B)),
                                                const SizedBox(width: 4),
                                                Expanded(
                                                  child: Text(
                                                    store,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.w500,
                                                      color: Color(0xFF64748B),
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 4),
                                                const Icon(
                                                  LucideIcons.badgeCheck,
                                                  size: 13,
                                                  color: Color(0xFF2563EB),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 6),
                                            Wrap(
                                              spacing: 8,
                                              runSpacing: 4,
                                              crossAxisAlignment: WrapCrossAlignment.center,
                                              children: [
                                                Text(
                                                  price,
                                                  style: const TextStyle(
                                                    fontSize: 18,
                                                    fontWeight: FontWeight.w900,
                                                    color: Color(0xFF0E6BA8),
                                                    letterSpacing: -0.3,
                                                  ),
                                                ),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFF1F5F9),
                                                    borderRadius: BorderRadius.circular(6),
                                                  ),
                                                  child: const Text(
                                                    'Giá chuẩn',
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.w600,
                                                      color: Color(0xFF64748B),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                                const SizedBox(height: 14),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF0FDF4),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: const Color(0xFFBBF7D0)),
                                  ),
                                  child: const Row(
                                    children: [
                                      Icon(LucideIcons.checkCircle2, size: 15, color: Color(0xFF16A34A)),
                                      SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Miễn phí giao hàng cho mọi đơn đặt từ nút bấm',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFF15803D),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),

                      const SizedBox(height: 14),

                      // ── 4. THẺ THÔNG SỐ THIẾT BỊ PIN & WI-FI CÂN BẰNG ──
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.02),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: IntrinsicHeight(
                          child: Row(
                            children: [
                              // Pin (chỉ sáng và hiển thị % khi thiết bị đã ghép nối & online)
                              Expanded(
                                child: Builder(
                                  builder: (context) {
                                    final showBattery = isPaired && !offline;
                                    final lowBattery = showBattery && battery <= 20;
                                    final midBattery = showBattery && battery > 20 && battery <= 50;
                                    final bgColor = !showBattery
                                        ? const Color(0xFFF1F5F9)
                                        : lowBattery
                                            ? const Color(0xFFFEE2E2)
                                            : midBattery
                                                ? const Color(0xFFFEF3C7)
                                                : const Color(0xFFDCFCE7);
                                    final iconColor = !showBattery
                                        ? const Color(0xFF94A3B8)
                                        : lowBattery
                                            ? const Color(0xFFDC2626)
                                            : midBattery
                                                ? const Color(0xFFD97706)
                                                : const Color(0xFF16A34A);
                                    final batteryText = showBattery ? '$battery%' : '--%';
                                    final batterySub = !isPaired
                                        ? 'Chưa ghép nối'
                                        : offline
                                            ? 'Chờ kết nối pin'
                                            : lowBattery
                                                ? 'Pin yếu, cần sạc'
                                                : midBattery
                                                    ? 'Pin trung bình'
                                                    : 'Pin rất tốt';
                                    return Row(
                                      children: [
                                        Container(
                                          width: 40,
                                          height: 40,
                                          decoration: BoxDecoration(
                                            color: bgColor,
                                            borderRadius: BorderRadius.circular(12),
                                          ),
                                          child: Icon(
                                            lowBattery
                                                ? LucideIcons.batteryWarning
                                                : showBattery
                                                    ? LucideIcons.batteryMedium
                                                    : LucideIcons.battery,
                                            color: iconColor,
                                            size: 20,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            children: [
                                              Text(
                                                batteryText,
                                                style: TextStyle(
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w800,
                                                  color: showBattery
                                                      ? const Color(0xFF0F172A)
                                                      : const Color(0xFF94A3B8),
                                                ),
                                              ),
                                              const SizedBox(height: 1),
                                              Text(
                                                batterySub,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w500,
                                                  color: lowBattery
                                                      ? const Color(0xFFDC2626)
                                                      : const Color(0xFF64748B),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ),

                              const VerticalDivider(width: 20, thickness: 1, color: Color(0xFFF1F5F9)),

                              // Wi-Fi
                              Expanded(
                                child: InkWell(
                                  onTap: isCustomer
                                      ? () => _showPage(_DevicePage.connection)
                                      : null,
                                  borderRadius: BorderRadius.circular(10),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 40,
                                        height: 40,
                                        decoration: BoxDecoration(
                                          color: hasWifi ? const Color(0xFFEFF6FF) : const Color(0xFFF1F5F9),
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                        child: Icon(
                                          hasWifi ? LucideIcons.wifi : LucideIcons.wifiOff,
                                          color: hasWifi ? const Color(0xFF2563EB) : const Color(0xFF94A3B8),
                                          size: 19,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            Text(
                                              hasWifi ? wifi : 'Chưa có Wi-Fi',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w700,
                                                color: hasWifi ? const Color(0xFF0F172A) : const Color(0xFF64748B),
                                              ),
                                            ),
                                            const SizedBox(height: 1),
                                            Text(
                                              isCustomer
                                                  ? (hasWifi ? 'Chạm để đổi' : 'Cài Wi-Fi ngay')
                                                  : (hasWifi ? 'Đã cấu hình' : 'Chưa cấu hình'),
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: isCustomer
                                                    ? const Color(0xFF2563EB)
                                                    : const Color(0xFF64748B),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 14),

                      // ── 5. GRAB TRUST & SAFETY BANNER (Cam kết chất lượng Zero-Touch) ──
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0F9FF),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: const Color(0xFFBAE6FD)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Row(
                              children: [
                                Icon(LucideIcons.shieldCheck, size: 18, color: Color(0xFF0284C7)),
                                SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Cam kết dịch vụ Zero-Touch',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0369A1),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            _buildCommitItem('Tự động tạo đơn ngay khi bạn nhấn nút vật lý'),
                            _buildCommitItem('Cửa sổ 120s hủy an toàn trên ứng dụng nếu bấm nhầm'),
                            _buildCommitItem('Đối tác giao hàng chính hãng, đổi trả tận cửa'),
                          ],
                        ),
                      ),

                      const SizedBox(height: 14),

                      if (isCustomer) ...[
                      // ── 6. CÀI ĐẶT THIẾT BỊ (Settings Card) ──
                      const Text(
                        'Cài đặt & Tùy chỉnh',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 8),

                      Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.02),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Column(
                          children: [
                            _SettingsTile(
                              icon: LucideIcons.shoppingBag,
                              iconColor: const Color(0xFFEA580C),
                              iconBg: const Color(0xFFFFF7ED),
                              title: 'Đổi sản phẩm 1-chạm',
                              subtitle: product.isNotEmpty ? product : 'Chọn món mặc định cho nút',
                              onTap: _handleChangeProduct,
                            ),
                            const Divider(height: 1, indent: 56, color: Color(0xFFF1F5F9)),
                            _SettingsTile(
                              icon: LucideIcons.pencil,
                              iconColor: const Color(0xFF7C3AED),
                              iconBg: const Color(0xFFF5F3FF),
                              title: 'Đổi tên nút bấm',
                              subtitle: name,
                              onTap: _handleRename,
                            ),
                            const Divider(height: 1, indent: 56, color: Color(0xFFF1F5F9)),
                            _SettingsTile(
                              icon: isReturnRequested ? LucideIcons.clock : LucideIcons.rotateCcw,
                              iconColor: const Color(0xFFB45309),
                              iconBg: const Color(0xFFFEF3C7),
                              title: isReturnRequested
                                  ? 'Đã gửi yêu cầu trả nút · Chờ nhân viên thu hồi'
                                  : _submittingReturn
                                      ? 'Đang gửi yêu cầu trả nút...'
                                      : (_minUsageLockText(device) != null
                                          ? 'Trả nút sau ${_minUsageLockText(device)}'
                                          : 'Gửi yêu cầu trả nút'),
                              subtitle: isReturnRequested
                                  ? 'Chạm để theo dõi hợp đồng & kiểm tra hoàn cọc'
                                  : 'Dùng tối thiểu 3 ngày · Hoàn cọc khi trả nút',
                              onTap: isReturnRequested
                                  ? () => Navigator.of(context).push(
                                        MaterialPageRoute<void>(
                                          builder: (_) => const CustomerButtonsScreen(initialTab: 1),
                                        ),
                                      )
                                  : () {
                                      if (!_submittingReturn) {
                                        _handleRequestDeviceReturn(
                                          device?.id ?? widget.deviceId ?? '',
                                          device: device,
                                        );
                                      }
                                    },
                            ),
                            const Divider(height: 1, indent: 56, color: Color(0xFFF1F5F9)),
                            _SettingsTile(
                              icon: LucideIcons.trash2,
                              iconColor: const Color(0xFFEF4444),
                              iconBg: const Color(0xFFFEF2F2),
                              title: 'Gỡ nút khỏi tài khoản',
                              subtitle: 'Hủy liên kết nút bấm này',
                              onTap: _handleDeleteDevice,
                            ),
                          ],
                        ),
                      ),
                      ],
                      const SizedBox(height: 24),
                    ],

                    _DevicePage.connection => [
                      // TRANG CẤU HÌNH WI-FI CHO THIẾT BỊ
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEFF6FF),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Icon(LucideIcons.wifi, color: Color(0xFF2563EB), size: 24),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        hasWifi ? wifi : 'Chưa kết nối Wi-Fi',
                                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        hasWifi ? 'Thiết bị đang sử dụng mạng này' : 'Bấm nút dưới để nạp Wi-Fi vào nút',
                                        style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 20),
                            ElevatedButton.icon(
                              onPressed: () {
                                _wifiSsid = wifi;
                                _handleResetWifi();
                              },
                              icon: const Icon(LucideIcons.refreshCw, size: 16),
                              label: const Text('Cấu hình mạng Wi-Fi mới'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF2563EB),
                                foregroundColor: Colors.white,
                                minimumSize: const Size.fromHeight(48),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      OutlinedButton(
                        onPressed: () => _showPage(_DevicePage.overview),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          side: const BorderSide(color: Color(0xFFCBD5E1)),
                        ),
                        child: const Text('Quay lại chi tiết nút', style: TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ],
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCommitItem(String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('• ', style: TextStyle(color: Color(0xFF0284C7), fontWeight: FontWeight.w700)),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 12, color: Color(0xFF0369A1), height: 1.3),
            ),
          ),
        ],
      ),
    );
  }
}

class _GrabServiceIcon extends StatelessWidget {
  final IconData icon;
  final Widget? iconWidget;
  final String label;
  final Color iconColor;
  final Color bgColor;
  final VoidCallback onTap;

  const _GrabServiceIcon({
    required this.icon,
    this.iconWidget,
    required this.label,
    required this.iconColor,
    required this.bgColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: bgColor,
                shape: BoxShape.circle,
              ),
              child: Center(
                child: iconWidget ?? Icon(icon, color: iconColor, size: 22),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0F172A),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Keypad9GridIcon extends StatelessWidget {
  final Color color;
  final double size;

  const _Keypad9GridIcon({required this.color, this.size = 20});

  @override
  Widget build(BuildContext context) {
    final cell = (size - 4) / 3;
    return SizedBox(
      width: size,
      height: size,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (int r = 0; r < 3; r++)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (int c = 0; c < 3; c++)
                  Container(
                    width: cell,
                    height: cell,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(cell * 0.28),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _SettingsTile({
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: iconBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: iconColor),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
            const Icon(LucideIcons.chevronRight, size: 16, color: Color(0xFF94A3B8)),
          ],
        ),
      ),
    );
  }
}
