import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../providers/user_provider.dart';
import '../services/api_client.dart';
import '../services/merchant_api_service.dart';
import '../services/socket_service.dart';
import '../services/stores_api_service.dart';

class StoreButtonOrdersScreen extends StatefulWidget {
  const StoreButtonOrdersScreen({super.key});

  @override
  State<StoreButtonOrdersScreen> createState() =>
      _StoreButtonOrdersScreenState();
}

class _StoreButtonOrdersScreenState extends State<StoreButtonOrdersScreen> {
  static const _brandBlue = Color(0xFF0E6BA8);

  bool _loading = true;
  String? _error;
  String? _storeId;
  String _statusFilter = 'ALL';
  List<Map<String, dynamic>> _items = [];
  StreamSubscription<SocketEvent>? _socketSub;

  static const Set<String> _rentalEvents = {
    'RENTAL_CREATED',
    'RENTAL_CASH_VISIT_CREATED',
    'RENTAL_PAYMENT_CONFIRMED',
    'RENTAL_CASH_COLLECTED',
    'RENTAL_HANDOVER_COMPLETED',
    'RENTAL_CANCELLED',
  };

  @override
  void initState() {
    super.initState();
    _load();
    _socketSub = SocketService.instance.orderEvents.listen((evt) {
      if (_rentalEvents.contains(evt.name) && mounted) {
        _load(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _socketSub?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      var sid = context.read<UserProvider?>()?.storeId?.trim() ?? '';
      if (sid.isEmpty) {
        final store = await StoresApiService().getMyStore();
        sid = (store['id'] ?? store['storeId'] ?? '').toString().trim();
      }
      if (sid.isEmpty) {
        throw ApiException(
          message: 'Không tìm thấy thông tin cửa hàng của bạn.',
          statusCode: 400,
        );
      }
      _storeId = sid;
      final res = await MerchantApiService().getStoreRentals(sid);
      final rawItems = res['items'] ?? res['data'] ?? const [];
      final list = rawItems is List
          ? rawItems
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : <Map<String, dynamic>>[];
      if (!mounted) return;
      setState(() {
        _items = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException
            ? e.message
            : 'Không thể tải danh sách đơn cọc nút bấm.';
        _loading = false;
      });
    }
  }

  String _formatVnd(dynamic raw) {
    final val = (num.tryParse(raw?.toString() ?? '') ?? 0).round();
    final digits = val.toString();
    final buf = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0 && digits[i - 1] != '-') {
        buf.write('.');
      }
      buf.write(digits[i]);
    }
    return '${buf.toString()} ₫';
  }

  (String label, Color bg, Color fg) _statusStyle(String status) {
    switch (status.toUpperCase()) {
      case 'PENDING_PAYMENT':
        return ('Chờ thanh toán', const Color(0xFFFEF3C7), const Color(0xFFB45309));
      case 'PENDING_HANDOVER':
        return ('Chờ nhận nút', const Color(0xFFE0F2FE), const Color(0xFF0369A1));
      case 'ACTIVE':
        return ('Đang hoạt động', const Color(0xFFDCFCE7), const Color(0xFF15803D));
      case 'CANCELLED':
        return ('Đã hủy', const Color(0xFFFEE2E2), const Color(0xFFB91C1C));
      case 'COMPLETED':
        return ('Hoàn tất', const Color(0xFFF1F5F9), const Color(0xFF475569));
      default:
        return (status, const Color(0xFFF1F5F9), const Color(0xFF475569));
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _statusFilter == 'ALL'
        ? _items
        : _items
            .where((item) =>
                (item['status'] ?? '').toString().toUpperCase() ==
                _statusFilter)
            .toList();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0,
        title: const Text(
          'Đơn cọc nút bấm',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            onPressed: _loading ? null : () => _load(),
            icon: const Icon(LucideIcons.refreshCw, size: 19),
            tooltip: 'Làm mới',
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _filterChip('ALL', 'Tất cả (${_items.length})'),
                  const SizedBox(width: 8),
                  _filterChip('PENDING_PAYMENT', 'Chờ thanh toán'),
                  const SizedBox(width: 8),
                  _filterChip('PENDING_HANDOVER', 'Chờ nhận nút'),
                  const SizedBox(width: 8),
                  _filterChip('ACTIVE', 'Đang hoạt động'),
                  const SizedBox(width: 8),
                  _filterChip('CANCELLED', 'Đã hủy'),
                ],
              ),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => _load(),
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? ListView(
                          padding: const EdgeInsets.all(24),
                          children: [
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFEF2F2),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: const Color(0xFFFECACA),
                                ),
                              ),
                              child: Column(
                                children: [
                                  Text(
                                    _error!,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Color(0xFFDC2626),
                                      fontSize: 13.5,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  ElevatedButton(
                                    onPressed: _load,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _brandBlue,
                                      foregroundColor: Colors.white,
                                    ),
                                    child: const Text('Thử lại'),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        )
                      : filtered.isEmpty
                          ? ListView(
                              padding: const EdgeInsets.all(32),
                              children: const [
                                Icon(
                                  LucideIcons.packageOpen,
                                  size: 42,
                                  color: Color(0xFF94A3B8),
                                ),
                                SizedBox(height: 12),
                                Text(
                                  'Chưa có đơn cọc nút bấm nào ở mục này.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            )
                          : ListView.separated(
                              padding: EdgeInsets.fromLTRB(
                                16,
                                16,
                                16,
                                16 + MediaQuery.paddingOf(context).bottom,
                              ),
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 12),
                              itemBuilder: (_, idx) =>
                                  _buildRentalCard(filtered[idx]),
                            ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterChip(String value, String label) {
    final selected = _statusFilter == value;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: selected ? Colors.white : const Color(0xFF334155),
        ),
      ),
      selected: selected,
      selectedColor: _brandBlue,
      backgroundColor: const Color(0xFFF1F5F9),
      side: BorderSide.none,
      onSelected: (_) => setState(() => _statusFilter = value),
    );
  }

  Widget _buildRentalCard(Map<String, dynamic> item) {
    final status = (item['status'] ?? '').toString();
    final (statusLabel, badgeBg, badgeFg) = _statusStyle(status);
    final code =
        (item['rentalCode'] ?? item['code'] ?? item['id'] ?? '').toString();
    final pkg = item['package'] is Map
        ? Map<String, dynamic>.from(item['package'])
        : <String, dynamic>{};
    final pkgName =
        (item['packageName'] ?? pkg['name'] ?? 'Gói cọc nút bấm').toString();
    final qty = item['buttonCount'] ?? item['quantity'] ?? pkg['buttonCount'] ?? 1;
    final deposit = item['depositAmount'] ?? item['totalAmount'] ?? 0;
    final method =
        (item['paymentMethod'] ?? 'PAYOS').toString().toUpperCase();
    final customer = item['customer'] is Map
        ? Map<String, dynamic>.from(item['customer'])
        : <String, dynamic>{};
    final custName =
        (item['customerName'] ?? customer['fullName'] ?? customer['name'] ?? 'Khách hàng')
            .toString();
    final custPhone =
        (item['customerPhone'] ?? customer['phone'] ?? '').toString();
    final noteAddr =
        (item['deliveryAddress'] ?? item['shippingAddress'] ?? '').toString();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: status.toUpperCase() == 'CANCELLED'
              ? const Color(0xFFFECACA)
              : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '#$code · $pkgName',
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: badgeFg,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Số lượng: $qty nút · Tiền cọc: ${_formatVnd(deposit)} · ${method == 'CASH_STORE' ? 'Tiền mặt tại shop' : 'PayOS'}',
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: Color(0xFF334155),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Khách: $custName${custPhone.isNotEmpty ? ' · $custPhone' : ''}',
            style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
          ),
          if (noteAddr.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Địa chỉ: $noteAddr',
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
            ),
          ],
          if (_storeId != null && _storeId!.isNotEmpty) ...[
            const SizedBox(height: 4),
          ],
        ],
      ),
    );
  }
}
