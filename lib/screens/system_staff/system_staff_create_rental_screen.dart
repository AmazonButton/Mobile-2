import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../services/api_client.dart';
import '../../services/merchant_api_service.dart';
import '../../services/stores_api_service.dart';

/// Màn hình dành cho SYSTEM_STAFF tạo hồ sơ thuê nút cho khách hàng
/// và gắn nút kích hoạt ngay theo cửa hàng phụ trách.
class SystemStaffCreateRentalScreen extends StatefulWidget {
  const SystemStaffCreateRentalScreen({super.key});

  @override
  State<SystemStaffCreateRentalScreen> createState() =>
      _SystemStaffCreateRentalScreenState();
}

class _SystemStaffCreateRentalScreenState
    extends State<SystemStaffCreateRentalScreen> {
  final _merchantApi = MerchantApiService();
  final _storesApi = StoresApiService();

  bool _loadingInit = true;
  bool _lookingUp = false;
  bool _submitting = false;
  bool _loadingPreview = false;
  bool _activating = false;

  List<Map<String, dynamic>> _stores = [];
  List<Map<String, dynamic>> _packages = [];
  String? _selectedStoreId;
  String? _selectedPackageId;
  int _buttonQuantity = 1;

  final _lookupCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  String? _errorMsg;
  Map<String, dynamic>? _createdRental;
  List<Map<String, dynamic>> _availableButtons = [];
  final Set<String> _selectedButtonIds = {};

  @override
  void initState() {
    super.initState();
    _loadInitial();
  }

  @override
  void dispose() {
    _lookupCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _nameCtrl.dispose();
    _addressCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loadingInit = true;
      _errorMsg = null;
    });
    try {
      final results = await Future.wait([
        _storesApi.getStores(),
        _storesApi.getRentalPackages(),
      ]);
      final rawStores = results[0];
      final rawPkgs = results[1];
      final parsedStores = rawStores
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((s) => (s['storeId'] ?? s['id'] ?? '').toString().isNotEmpty)
          .toList();
      final parsedPkgs = rawPkgs
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((p) => (p['packageId'] ?? p['id'] ?? '').toString().isNotEmpty)
          .toList();

      if (!mounted) return;
      setState(() {
        _stores = parsedStores;
        _packages = parsedPkgs;
        if (parsedStores.isNotEmpty) {
          _selectedStoreId =
              (parsedStores.first['storeId'] ?? parsedStores.first['id'])
                  .toString();
        }
        if (parsedPkgs.isNotEmpty) {
          final first = parsedPkgs.first;
          _selectedPackageId =
              (first['packageId'] ?? first['id']).toString();
          _buttonQuantity =
              (int.tryParse('${first['buttonQuantity'] ?? 1}') ?? 1)
                  .clamp(1, 100);
        }
        _loadingInit = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingInit = false;
        _errorMsg = e is ApiException
            ? e.message
            : 'Không tải được danh sách cửa hàng & gói thuê.';
      });
    }
  }

  Future<void> _lookupCustomer() async {
    final sid = _selectedStoreId;
    final query = _lookupCtrl.text.trim();
    if (sid == null || sid.isEmpty || query.isEmpty) {
      _snack('Vui lòng chọn cửa hàng và nhập SĐT hoặc email khách.', error: true);
      return;
    }
    setState(() {
      _lookingUp = true;
      _errorMsg = null;
    });
    try {
      final res = await _merchantApi.lookupStoreCustomer(sid, query);
      if (!mounted) return;
      setState(() {
        _phoneCtrl.text = (res['phone'] ?? res['phoneNumber'] ?? '').toString();
        _emailCtrl.text = (res['email'] ?? '').toString();
        _nameCtrl.text = (res['fullName'] ?? res['name'] ?? '').toString();
        final addr = (res['defaultAddress'] ?? res['address'] ?? '').toString();
        if (addr.isNotEmpty) _addressCtrl.text = addr;
        _lookingUp = false;
      });
      _snack('Đã tìm thấy thông tin khách hàng!');
    } catch (e) {
      if (!mounted) return;
      setState(() => _lookingUp = false);
      final msg = e is ApiException && e.statusCode == 403
          ? 'Backend chưa mở quyền SYSTEM_STAFF cho API tra cứu khách hàng.'
          : (e is ApiException ? e.message : 'Không tìm thấy khách hàng.');
      _snack(msg, error: true);
    }
  }

  Future<void> _createRental() async {
    final sid = _selectedStoreId;
    final pid = _selectedPackageId;
    if (sid == null || sid.isEmpty) {
      setState(() => _errorMsg = 'Vui lòng chọn cửa hàng phụ trách.');
      return;
    }
    if (pid == null || pid.isEmpty) {
      setState(() => _errorMsg = 'Vui lòng chọn gói thuê nút.');
      return;
    }
    if (_phoneCtrl.text.trim().isEmpty && _emailCtrl.text.trim().isEmpty) {
      setState(
        () => _errorMsg = 'Vui lòng nhập SĐT hoặc email khách hàng đã đăng ký.',
      );
      return;
    }
    setState(() {
      _submitting = true;
      _errorMsg = null;
    });
    try {
      final created = await _merchantApi.createStoreRental(sid, {
        'packageId': pid,
        'buttonQuantity': _buttonQuantity,
        'paymentMethod': 'CASH_STORE',
        if (_phoneCtrl.text.trim().isNotEmpty)
          'customerPhone': _phoneCtrl.text.trim(),
        if (_emailCtrl.text.trim().isNotEmpty)
          'customerEmail': _emailCtrl.text.trim(),
        if (_nameCtrl.text.trim().isNotEmpty)
          'recipientName': _nameCtrl.text.trim(),
        if (_addressCtrl.text.trim().isNotEmpty)
          'deliveryAddress': _addressCtrl.text.trim(),
        if (_noteCtrl.text.trim().isNotEmpty) 'note': _noteCtrl.text.trim(),
      });
      if (!mounted) return;
      setState(() {
        _createdRental = created;
        _submitting = false;
      });
      _snack('Đã tạo hồ sơ thuê nút thành công!');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorMsg = e is ApiException && e.statusCode == 403
            ? 'Backend chưa mở quyền SYSTEM_STAFF cho API tạo hồ sơ thuê nút (POST /stores/:storeId/rentals).'
            : (e is ApiException ? e.message : 'Không thể tạo hồ sơ thuê nút.');
      });
    }
  }

  Future<void> _loadHandoverButtons() async {
    final sid = _selectedStoreId;
    final rentalId =
        (_createdRental?['rentalId'] ?? _createdRental?['id'] ?? '').toString();
    if (sid == null || sid.isEmpty || rentalId.isEmpty) return;
    setState(() {
      _loadingPreview = true;
      _errorMsg = null;
    });
    try {
      final preview = await _merchantApi.getRentalHandoverPreview(sid, rentalId);
      final raw = preview['availableStoreButtons'] ?? preview['availableButtons'];
      final list = raw is List
          ? raw
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : <Map<String, dynamic>>[];
      if (!mounted) return;
      setState(() {
        _availableButtons = list;
        _selectedButtonIds
          ..clear()
          ..addAll(
            list
                .take(_buttonQuantity)
                .map((b) => (b['buttonId'] ?? b['id'] ?? '').toString())
                .where((id) => id.isNotEmpty),
          );
        _loadingPreview = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingPreview = false;
        _errorMsg = e is ApiException && e.statusCode == 403
            ? 'Backend chưa mở quyền SYSTEM_STAFF cho API xem kho nút bàn giao.'
            : (e is ApiException ? e.message : 'Chưa tải được nút khả dụng.');
      });
    }
  }

  Future<void> _activateButtons() async {
    final sid = _selectedStoreId;
    final rentalId =
        (_createdRental?['rentalId'] ?? _createdRental?['id'] ?? '').toString();
    if (sid == null || sid.isEmpty || rentalId.isEmpty) return;
    if (_selectedButtonIds.length < _buttonQuantity) {
      setState(
        () => _errorMsg = 'Vui lòng chọn đủ $_buttonQuantity nút để kích hoạt.',
      );
      return;
    }
    setState(() {
      _activating = true;
      _errorMsg = null;
    });
    try {
      await _merchantApi.handoverActivateStoreRental(
        sid,
        rentalId,
        _selectedButtonIds.toList(),
      );
      if (!mounted) return;
      setState(() => _activating = false);
      _snack('Đã gắn nút & kích hoạt hợp đồng cho khách thành công!');
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _activating = false;
        _errorMsg = e is ApiException && e.statusCode == 403
            ? 'Backend chưa mở quyền SYSTEM_STAFF cho API gắn nút & kích hoạt.'
            : (e is ApiException ? e.message : 'Không kích hoạt được hợp đồng.');
      });
    }
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor:
            error ? const Color(0xFFDC2626) : const Color(0xFF0E6BA8),
        content: Text(msg),
      ),
    );
  }

  String _formatVnd(num amount) {
    final s = amount.round().toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write('.');
      buf.write(s[i]);
    }
    return '${buf.toString()} ₫';
  }

  @override
  Widget build(BuildContext context) {
    Map<String, dynamic>? selectedPkg;
    for (final p in _packages) {
      if ((p['packageId'] ?? p['id']).toString() == _selectedPackageId) {
        selectedPkg = p;
        break;
      }
    }
    final depositPerBtn = num.tryParse('${selectedPkg?['depositFee'] ?? 0}') ?? 0;
    final totalDeposit = depositPerBtn * _buttonQuantity;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text(
          'Tạo hồ sơ thuê nút (Staff)',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
      ),
      body: _loadingInit
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _card(
                  title: '1. Cửa hàng & Khách hàng',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DropdownButtonFormField<String>(
                        value: _selectedStoreId,
                        isExpanded: true,
                        decoration: _dec('Cửa hàng phụ trách *'),
                        items: _stores.map((s) {
                          final sid = (s['storeId'] ?? s['id']).toString();
                          final sname =
                              (s['name'] ?? s['storeName'] ?? 'Cửa hàng #$sid')
                                  .toString();
                          return DropdownMenuItem(
                            value: sid,
                            child: Text(sname, overflow: TextOverflow.ellipsis),
                          );
                        }).toList(),
                        onChanged: (v) => setState(() => _selectedStoreId = v),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _lookupCtrl,
                              decoration: _dec('Tìm nhanh SĐT hoặc Email khách'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            onPressed: _lookingUp ? null : _lookupCustomer,
                            icon: const Icon(LucideIcons.search, size: 15),
                            label: Text(_lookingUp ? 'Tìm...' : 'Tra cứu'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _phoneCtrl,
                        decoration: _dec('Số điện thoại khách'),
                        keyboardType: TextInputType.phone,
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _emailCtrl,
                        decoration: _dec('Email khách'),
                        keyboardType: TextInputType.emailAddress,
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _nameCtrl,
                        decoration: _dec('Tên người nhận'),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _addressCtrl,
                        decoration: _dec('Địa chỉ (tùy chọn)'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                _card(
                  title: '2. Gói thuê & Tiền cọc',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DropdownButtonFormField<String>(
                        value: _selectedPackageId,
                        isExpanded: true,
                        decoration: _dec('Gói thuê nút *'),
                        items: _packages.map((p) {
                          final pid = (p['packageId'] ?? p['id']).toString();
                          final pname =
                              (p['packageName'] ?? p['name'] ?? 'Gói #$pid')
                                  .toString();
                          final dep =
                              num.tryParse('${p['depositFee'] ?? 0}') ?? 0;
                          return DropdownMenuItem(
                            value: pid,
                            child: Text(
                              '$pname — Cọc ${_formatVnd(dep)}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }).toList(),
                        onChanged: (v) {
                          setState(() {
                            _selectedPackageId = v;
                            for (final p in _packages) {
                              if ((p['packageId'] ?? p['id']).toString() == v) {
                                _buttonQuantity =
                                    (int.tryParse('${p['buttonQuantity'] ?? 1}') ??
                                            1)
                                        .clamp(1, 100);
                                break;
                              }
                            }
                          });
                        },
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const Text(
                            'Số lượng nút:',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const Spacer(),
                          IconButton(
                            onPressed: _buttonQuantity > 1
                                ? () => setState(() => _buttonQuantity--)
                                : null,
                            icon: const Icon(LucideIcons.minus),
                          ),
                          Text(
                            '$_buttonQuantity',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          IconButton(
                            onPressed: _buttonQuantity < 100
                                ? () => setState(() => _buttonQuantity++)
                                : null,
                            icon: const Icon(LucideIcons.plus),
                          ),
                        ],
                      ),
                      TextField(
                        controller: _noteCtrl,
                        decoration: _dec('Ghi chú hợp đồng'),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0F9FF),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Tổng cọc (dùng tối thiểu 3 ngày):',
                              style: TextStyle(fontSize: 12.5),
                            ),
                            Text(
                              _formatVnd(totalDeposit),
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0E6BA8),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (_errorMsg != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Text(
                      _errorMsg!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFFB91C1C),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                if (_createdRental == null)
                  SizedBox(
                    height: 46,
                    child: FilledButton(
                      onPressed: _submitting ? null : _createRental,
                      child: Text(
                        _submitting
                            ? 'Đang tạo hồ sơ...'
                            : 'Tạo hồ sơ thuê nút',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  )
                else ...[
                  _card(
                    title:
                        '3. Gắn nút & Kích hoạt (#${_createdRental!['rentalCode'] ?? _createdRental!['rentalId']})',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_availableButtons.isEmpty)
                          OutlinedButton.icon(
                            onPressed:
                                _loadingPreview ? null : _loadHandoverButtons,
                            icon: const Icon(LucideIcons.cpu, size: 16),
                            label: Text(
                              _loadingPreview
                                  ? 'Đang tải nút trong kho...'
                                  : 'Tải nút khả dụng từ kho cửa hàng',
                            ),
                          )
                        else ...[
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: _availableButtons.map((b) {
                              final bid = (b['buttonId'] ?? b['id']).toString();
                              final label =
                                  (b['deviceId'] ?? b['buttonCode'] ?? '#$bid')
                                      .toString();
                              final selected = _selectedButtonIds.contains(bid);
                              return FilterChip(
                                label: Text(label),
                                selected: selected,
                                onSelected: (v) {
                                  setState(() {
                                    if (v) {
                                      _selectedButtonIds.add(bid);
                                    } else {
                                      _selectedButtonIds.remove(bid);
                                    }
                                  });
                                },
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: _activating ? null : _activateButtons,
                            icon: const Icon(LucideIcons.check, size: 16),
                            label: Text(
                              _activating
                                  ? 'Đang kích hoạt...'
                                  : 'Xác nhận gắn nút & Kích hoạt',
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

  Widget _card({required String title, required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  InputDecoration _dec(String label) => InputDecoration(
        labelText: label,
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      );
}
