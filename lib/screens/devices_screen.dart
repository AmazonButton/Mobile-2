import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';
import '../models/device_model.dart';
import '../providers/address_provider.dart';
import '../providers/device_provider.dart';
import '../providers/order_provider.dart';
import '../providers/user_provider.dart';
import '../services/api_client.dart';
import '../widgets/app_motion.dart';
import '../widgets/sample_a.dart';
import '../widgets/devices/device_card.dart';
import '../widgets/modals/product_selection_sheet.dart';
import '../widgets/modals/connect_device_sheet.dart';
import '../widgets/modals/notification_sheet.dart';
import 'device_detail_screen.dart';
import 'customer_buttons_screen.dart';
import '../widgets/smart_order_tour.dart';

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key, this.tour});
  final SmartOrderTour? tour;
  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  bool _connectOpen = false;
  final Map<String, String> _buttonStateMap = {};
  final Map<String, Timer> _orderResetTimers = {};
  String _filter = 'ALL'; // ALL | PAIRED | UNPAIRED
  bool _cleanupMode = false;
  bool _cleaningBatch = false;
  final Set<String> _selectedIds = {};

  Future<void> _confirmBatchDelete(bool isCustomer) async {
    if (_selectedIds.isEmpty || _cleaningBatch) return;
    final count = _selectedIds.length;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          isCustomer ? 'Gỡ $count nút đã chọn?' : 'Xóa $count nút đã chọn?',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
        content: Text(
          isCustomer
              ? 'Các nút test hoặc chưa ghép nối được chọn sẽ được gỡ khỏi tài khoản của bạn. Nút đang thuê có hiệu lực sẽ được giữ lại nếu chưa thu hồi.'
              : 'Xác nhận xóa $count thiết bị đã chọn khỏi hệ thống?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy', style: TextStyle(color: Color(0xFF64748B))),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
            child: Text(isCustomer ? 'Gỡ $count nút' : 'Xóa $count nút'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _cleaningBatch = true);
    try {
      final result = await context.read<DeviceProvider>().removeDevicesBatch(
        _selectedIds.toList(),
        isCustomer: isCustomer,
      );
      if (!mounted) return;
      setState(() {
        _cleaningBatch = false;
        _selectedIds.clear();
        _cleanupMode = false;
      });
      final msg = result.failed > 0
          ? 'Đã gỡ ${result.removed} nút. ${result.failed} nút không thể gỡ${result.lastError != null ? " (${result.lastError})" : ""}.'
          : 'Đã dọn sạch ${result.removed} nút nhiễu khỏi danh sách!';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor:
              result.failed > 0 ? const Color(0xFFD97706) : const Color(0xFF059669),
          content: Text(msg),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _cleaningBatch = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            backgroundColor: const Color(0xFFDC2626),
            content: Text('Không thể gỡ hàng loạt: $e'),
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    for (final t in _orderResetTimers.values) {
      t.cancel();
    }
    _orderResetTimers.clear();
    super.dispose();
  }

  Future<void> _handleOneTouchOrder(DeviceModel device) async {
    if (_buttonStateMap[device.id] == 'ordering') return;
    HapticFeedback.lightImpact();
    setState(() => _buttonStateMap[device.id] = 'ordering');
    try {
      final orderProvider = context.read<OrderProvider>();
      final userName = context.read<UserProvider?>()?.name ?? 'Khách hàng';
      final addrProv = context.read<AddressProvider?>();
      final address = addrProv?.currentAddressDisplay ?? '';
      await orderProvider.createOneTouchOrder(
        deviceId: device.id,
        buttonName: device.name,
        productName: device.product,
        productPrice: device.price,
        customerName: userName,
        apartment: address,
        addressId: addrProv?.selectedAddress?.id,
      );
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() => _buttonStateMap[device.id] = 'ordered');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF059669),
          content: Text('⚡ Đã đặt 1 chạm: ${device.product} (${device.name})!'),
        ),
      );
      _orderResetTimers[device.id]?.cancel();
      _orderResetTimers[device.id] = Timer(const Duration(milliseconds: 2800), () {
        _orderResetTimers.remove(device.id);
        if (mounted) setState(() => _buttonStateMap[device.id] = 'idle');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _buttonStateMap[device.id] = 'idle');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFFDC2626),
          content: Text(
            e is ApiException ? e.message : 'Không thể đặt hàng. Vui lòng thử lại.',
          ),
        ),
      );
    }
  }
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final isCustomer = context.read<UserProvider?>()?.isCustomer ?? true;
      context.read<DeviceProvider?>()?.loadDevices(
        includeCustomerUsage: isCustomer,
      );
    });
  }

  Future<void> _confirmDelete(DeviceModel d) async {
    final isCustomer = context.read<UserProvider?>()?.isCustomer ?? true;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          isCustomer ? 'Hủy ghép nối nút này?' : 'Xóa nút này?',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
        content: Text(
          isCustomer
              ? 'Bạn có chắc chắn muốn gỡ "${d.name}" khỏi tài khoản của mình không?'
              : 'Bạn có chắc chắn muốn xóa "${d.name}" khỏi hệ thống không?',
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
          d.id,
          isCustomer: isCustomer,
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              backgroundColor: const Color(0xFF0F172A),
              content: Text(
                isCustomer
                    ? 'Đã gỡ nút bấm khỏi tài khoản thành công'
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

  void _detail(DeviceModel d) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => DeviceDetailScreen(
        deviceId: d.id,
        deviceName: d.name,
        room: d.room,
        productName: d.product,
        productPrice: d.price,
        battery: d.battery,
        wifiSsid: d.wifiSsid,
        productImageUrl: d.imageUrl,
      ),
    ),
  );
  Future<void> _connect([String? initialDeviceId]) async {
    if (_connectOpen) return;
    _connectOpen = true;
    final tour = widget.tour;
    tour?.openConnect();
    try {
      final result = await ConnectDeviceSheet.showAndRefresh(
        context,
        tour: tour,
        initialDeviceId: initialDeviceId,
      );
      tour?.connectClosed(result == true);
    } finally {
      _connectOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<DeviceProvider?>();
    final userProv = context.watch<UserProvider?>();
    final isAdmin = userProv?.isAdmin ?? false;
    final isStoreOwner = userProv?.isStoreOwner ?? false;
    final isCustomer = !isAdmin && !isStoreOwner;
    final devices = provider?.devices ?? const <DeviceModel>[];
    final loading = provider?.isLoading ?? false;
    return Scaffold(
      backgroundColor: SampleA.background,
      body: AContent(
        maxWidth: SampleA.listWidth,
        child: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            onRefresh: () async {
              await provider?.refreshDevices(includeCustomerUsage: isCustomer);
            },
            color: SampleA.primary,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                Text(
                  isAdmin
                      ? 'Kho nút bấm hệ thống'
                      : isStoreOwner
                          ? 'Nút bấm đại lý'
                          : 'Nút của tôi',
                  style: SampleA.title,
                ),
                const SizedBox(height: 6),
                Text(
                  isAdmin
                      ? 'Giám sát toàn bộ thiết bị nút bấm IoT trên toàn nền tảng'
                      : isStoreOwner
                          ? 'Theo dõi nút bấm IoT gắn với sản phẩm tại ${userProv?.storeName?.isNotEmpty == true ? userProv!.storeName! : "cửa hàng"}'
                          : 'Đặt hàng 1 chạm và quản lý các nút trong nhà',
                  style: SampleA.body,
                ),
                if (!isCustomer && devices.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      _statBox(
                        '${devices.length}',
                        isAdmin ? 'Tổng thiết bị' : 'Nút tại đại lý',
                        const Color(0xFF0E6BA8),
                      ),
                      const SizedBox(width: 10),
                      _statBox(
                        '${devices.where((d) => d.isHardwarePaired && d.isOnline).length}',
                        'Đã ghép nối',
                        const Color(0xFF059669),
                      ),
                      const SizedBox(width: 10),
                      _statBox(
                        '${devices.where((d) => d.isHardwarePaired && d.battery <= 20).length}',
                        'Pin yếu',
                        const Color(0xFFD97706),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 18),
                Row(
                  children: [
                    if (isStoreOwner && devices.isEmpty)
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 13,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFFDE68A)),
                          ),
                          child: const Text(
                            'Chưa được Admin cấp phát nút bấm nào cho cửa hàng.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF92400E),
                            ),
                          ),
                        ),
                      )
                    else
                      Expanded(
                        child: AButton(
                          key: widget.tour?.key(TourStep.add),
                          label: isAdmin
                              ? 'Quét kiểm tra nút BLE'
                              : isStoreOwner
                                  ? 'Kiểm tra nút BLE'
                                  : 'Kết nối nút',
                          icon: isCustomer ? LucideIcons.plus : LucideIcons.bluetooth,
                          onPressed: _connect,
                        ),
                      ),
                    if (isCustomer) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(LucideIcons.cpu, size: 18),
                          label: const Text('Thuê gói nút'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: SampleA.primary,
                            side: const BorderSide(color: SampleA.primary),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const CustomerButtonsScreen(initialTab: 0),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 20),
                if (loading && devices.isEmpty)
                  AppMotion.allowAmbient(context)
                      ? Shimmer.fromColors(
                          baseColor: const Color(0xFFF1F5F9),
                          highlightColor: const Color(0xFFFFFFFF),
                          child: Column(
                            children: List.generate(
                              3,
                              (index) => Container(
                                height: 100,
                                margin: const EdgeInsets.only(bottom: 12),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: const Color(0xFFE2E8F0),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      : Column(
                          children: List.generate(
                            3,
                            (index) => Container(
                              height: 100,
                              margin: const EdgeInsets.only(bottom: 12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFE2E8F0),
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                          ),
                        )
                else if (devices.isEmpty && provider?.errorMessage != null)
                  ACard(
                    child: Column(
                      children: [
                        const Text(
                          'Không thể tải thiết bị',
                          style: SampleA.section,
                        ),
                        const SizedBox(height: 16),
                        AButton(
                          label: 'Thử lại',
                          onPressed: provider?.loadDevices,
                        ),
                      ],
                    ),
                  )
                else if (devices.isEmpty) ...[
                  const SizedBox(height: 32),
                  const Center(child: ABuddy(size: 96, icon: LucideIcons.cpu)),
                  const SizedBox(height: 22),
                  Text(
                    isStoreOwner
                        ? 'Chưa có nút bấm IoT nào tại đại lý'
                        : isAdmin
                            ? 'Kho nút bấm đang trống'
                            : 'Chào người bạn mới!',
                    style: SampleA.title,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    isStoreOwner
                        ? 'Khi nhân viên kỹ thuật cấp phát hoặc khách hàng gán sản phẩm của đại lý vào nút bấm, danh sách sẽ hiển thị tại đây.'
                        : isAdmin
                            ? 'Chưa có thiết bị nào được đăng ký trên nền tảng.'
                            : 'Thêm nút bấm đầu tiên.',
                    style: SampleA.body,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                ] else ...[
                  Builder(
                    builder: (context) {
                      final sorted = [...devices]
                        ..sort((a, b) {
                          final aScore = a.isPairedAndOnline
                              ? 2
                              : (a.isHardwarePaired ? 1 : 0);
                          final bScore = b.isPairedAndOnline
                              ? 2
                              : (b.isHardwarePaired ? 1 : 0);
                          return bScore.compareTo(aScore);
                        });
                      final pairedList = sorted
                          .where((d) => d.isHardwarePaired)
                          .toList();
                      final unpairedList = sorted
                          .where((d) => !d.isHardwarePaired)
                          .toList();
                      final filtered = switch (_filter) {
                        'PAIRED' => pairedList,
                        'UNPAIRED' => unpairedList,
                        _ => sorted,
                      };
                      final attentionDevices = pairedList
                          .where((d) => d.needsActivityAttention())
                          .toList();
                      final offlinePairedCount = attentionDevices
                          .where((d) => d.isOffline || d.isHeartbeatStale())
                          .length;
                      final inactiveLongCount = attentionDevices
                          .where(
                            (d) =>
                                !d.isOffline &&
                                !d.isHeartbeatStale() &&
                                d.isProlongedInactive(),
                          )
                          .length;
                      final lowBatCount = attentionDevices
                          .where((d) => d.battery <= 20)
                          .length;

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (attentionDevices.isNotEmpty) ...[
                            InkWell(
                              onTap: () => NotificationSheet.show(context),
                              borderRadius: BorderRadius.circular(16),
                              child: Container(
                                padding: const EdgeInsets.all(13),
                                margin: const EdgeInsets.only(bottom: 12),
                                decoration: BoxDecoration(
                                  color: offlinePairedCount > 0
                                      ? const Color(0xFFFEF2F2)
                                      : const Color(0xFFFFFBEB),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: offlinePairedCount > 0
                                        ? const Color(0xFFFECACA)
                                        : const Color(0xFFFDE68A),
                                  ),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Icon(
                                        offlinePairedCount > 0
                                            ? LucideIcons.wifiOff
                                            : LucideIcons.clockAlert,
                                        size: 18,
                                        color: offlinePairedCount > 0
                                            ? const Color(0xFFDC2626)
                                            : const Color(0xFFD97706),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Cần kiểm tra hoạt động (${attentionDevices.length} nút)',
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w800,
                                              color: offlinePairedCount > 0
                                                  ? const Color(0xFF991B1B)
                                                  : const Color(0xFF92400E),
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            [
                                              if (offlinePairedCount > 0)
                                                '$offlinePairedCount nút mất tín hiệu (> 2 phút)',
                                              if (inactiveLongCount > 0)
                                                '$inactiveLongCount nút chưa hoạt động (> 24 giờ)',
                                              if (lowBatCount > 0)
                                                '$lowBatCount nút pin yếu (≤ 20%)',
                                            ].join(' · '),
                                            style: TextStyle(
                                              fontSize: 12,
                                              height: 1.35,
                                              color: offlinePairedCount > 0
                                                  ? const Color(0xFFB91C1C)
                                                  : const Color(0xFFB45309),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Icon(
                                      LucideIcons.chevronRight,
                                      size: 16,
                                      color: offlinePairedCount > 0
                                          ? const Color(0xFFDC2626)
                                          : const Color(0xFFD97706),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                          if (isCustomer) ...[
                            Row(
                              children: [
                                Expanded(
                                  child: _filterChip(
                                    'ALL',
                                    'Tất cả (${sorted.length})',
                                    _filter == 'ALL',
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _filterChip(
                                    'PAIRED',
                                    'Đã ghép nối (${pairedList.length})',
                                    _filter == 'PAIRED',
                                    activeColor: const Color(0xFF059669),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _filterChip(
                                    'UNPAIRED',
                                    'Chưa ghép nối (${unpairedList.length})',
                                    _filter == 'UNPAIRED',
                                    activeColor: const Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                            if (sorted.length > 1 || unpairedList.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  InkWell(
                                    onTap: () {
                                      setState(() {
                                        _cleanupMode = !_cleanupMode;
                                        if (_cleanupMode && _selectedIds.isEmpty) {
                                          _selectedIds.addAll(
                                            unpairedList.map((d) => d.id),
                                          );
                                        } else if (!_cleanupMode) {
                                          _selectedIds.clear();
                                        }
                                      });
                                    },
                                    borderRadius: BorderRadius.circular(20),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 7,
                                      ),
                                      decoration: BoxDecoration(
                                        color: _cleanupMode
                                            ? const Color(0xFFFEF2F2)
                                            : Colors.white,
                                        borderRadius: BorderRadius.circular(20),
                                        border: Border.all(
                                          color: _cleanupMode
                                              ? const Color(0xFFEF4444)
                                              : const Color(0xFFE2E8F0),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            _cleanupMode
                                                ? LucideIcons.x
                                                : LucideIcons.trash2,
                                            size: 13,
                                            color: _cleanupMode
                                                ? const Color(0xFFDC2626)
                                                : const Color(0xFF64748B),
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            _cleanupMode
                                                ? 'Đóng dọn dẹp'
                                                : 'Dọn nút nhiễu',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: _cleanupMode
                                                  ? const Color(0xFFDC2626)
                                                  : const Color(0xFF475569),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 12),
                            if (_cleanupMode) ...[
                              Container(
                                padding: const EdgeInsets.all(12),
                                margin: const EdgeInsets.only(bottom: 12),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFEF2F2),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: const Color(0xFFFECACA),
                                  ),
                                ),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      'Đã chọn ${_selectedIds.length} nút',
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF991B1B),
                                      ),
                                    ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (unpairedList.isNotEmpty)
                                          TextButton(
                                            onPressed: _cleaningBatch
                                                ? null
                                                : () => setState(() {
                                                    _selectedIds
                                                      ..clear()
                                                      ..addAll(
                                                        unpairedList.map((d) => d.id),
                                                      );
                                                  }),
                                            child: const Text(
                                              'Chọn chưa pair',
                                              style: TextStyle(fontSize: 12),
                                            ),
                                          ),
                                        const SizedBox(width: 4),
                                        FilledButton.icon(
                                          onPressed: (_selectedIds.isEmpty || _cleaningBatch)
                                              ? null
                                              : () => _confirmBatchDelete(isCustomer),
                                          style: FilledButton.styleFrom(
                                            backgroundColor: const Color(0xFFDC2626),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                              vertical: 8,
                                            ),
                                            minimumSize: const Size(0, 34),
                                          ),
                                          icon: _cleaningBatch
                                              ? const SizedBox(
                                                  width: 13,
                                                  height: 13,
                                                  child: CircularProgressIndicator(
                                                    strokeWidth: 2,
                                                    color: Colors.white,
                                                  ),
                                                )
                                              : const Icon(LucideIcons.trash2, size: 14),
                                          label: Text(
                                            _cleaningBatch
                                                ? 'Đang gỡ...'
                                                : 'Gỡ (${_selectedIds.length})',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                          if (filtered.isEmpty)
                            Container(
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: const Color(0xFFE2E8F0)),
                              ),
                              child: Column(
                                children: [
                                  const Icon(
                                    LucideIcons.bluetoothSearching,
                                    size: 28,
                                    color: Color(0xFF94A3B8),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    _filter == 'PAIRED'
                                        ? 'Chưa có nút nào ghép nối thành công'
                                        : 'Không có nút chưa ghép nối nào',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  const Text(
                                    'Chỉ các nút đã ghép nối Bluetooth/Wi-Fi mới sáng xanh và hiển thị phần trăm pin thực tế.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  TextButton(
                                    onPressed: () => setState(() => _filter = 'ALL'),
                                    child: const Text('Xem tất cả nút'),
                                  ),
                                ],
                              ),
                            )
                          else
                            for (int idx = 0; idx < filtered.length; idx++)
                              StaggeredReveal(
                                index: idx < 5 ? idx : 4,
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: DeviceCard(
                                    id: filtered[idx].id,
                                    name: filtered[idx].name,
                                    room: filtered[idx].room,
                                    storeName: filtered[idx].storeName,
                                    product: filtered[idx].product,
                                    price: filtered[idx].price,
                                    batteryLevel: filtered[idx].battery,
                                    imageUrl: filtered[idx].imageUrl,
                                    badgeText: filtered[idx].badgeText,
                                    signal: filtered[idx].signal,
                                    inactivityText:
                                        filtered[idx].inactivitySummary(),
                                    isOnline: filtered[idx].isOnline,
                                    isPaired: filtered[idx].isHardwarePaired,
                                    canOrder: filtered[idx].orderRestriction == null,
                                    showOrderButton: isCustomer,
                                    state: _buttonStateMap[filtered[idx].id] ?? 'idle',
                                    selectionMode: _cleanupMode,
                                    selected: _selectedIds.contains(filtered[idx].id),
                                    onToggleSelect: () {
                                      setState(() {
                                        if (!_selectedIds.add(filtered[idx].id)) {
                                          _selectedIds.remove(filtered[idx].id);
                                        }
                                      });
                                    },
                                    onOrder: isCustomer
                                        ? () => _handleOneTouchOrder(filtered[idx])
                                        : null,
                                    onPair: isCustomer
                                        ? () => _connect(filtered[idx].id)
                                        : null,
                                    onTap: () => _detail(filtered[idx]),
                                    onSettings: () => _detail(filtered[idx]),
                                    onDelete: isCustomer
                                        ? () => _confirmDelete(filtered[idx])
                                        : null,
                                    onSelectProduct: isCustomer
                                        ? () => ProductSelectionSheet.show(
                                              context: context,
                                              buttonName: filtered[idx].name,
                                              currentProductName:
                                                  filtered[idx].product,
                                              deviceId: filtered[idx].id,
                                              onSave: (product, quantity) => context
                                                  .read<DeviceProvider>()
                                                  .updateDeviceProduct(
                                                    filtered[idx].id,
                                                    product,
                                                    quantity: quantity,
                                                  ),
                                            )
                                        : null,
                                  ),
                                ),
                              ),
                        ],
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _filterChip(
    String value,
    String label,
    bool active, {
    Color activeColor = const Color(0xFF2563EB),
  }) {
    return InkWell(
      onTap: () => setState(() => _filter = value),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: active ? activeColor.withValues(alpha: 0.1) : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active ? activeColor : const Color(0xFFE2E8F0),
          ),
        ),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: active ? activeColor : const Color(0xFF475569),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _statBox(String value, String label, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
