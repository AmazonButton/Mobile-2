import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import '../../providers/device_provider.dart';
import '../../services/devices_api_service.dart';
import '../../services/products_api_service.dart';
import '../../services/stores_api_service.dart';

class _KeySlotDraft {
  final int keyNum; // 1..9
  String? storeId;
  String? storeName;
  String? productId;
  String? productName;
  num? price;
  int qty;
  bool enabled;

  _KeySlotDraft({
    required this.keyNum,
    this.storeId,
    this.storeName,
    this.productId,
    this.productName,
    this.price,
    this.qty = 1,
    this.enabled = true,
  });

  bool get isAssigned =>
      productId != null && productId!.isNotEmpty && storeId != null && storeId!.isNotEmpty;
}

/// Bottom sheet cấu hình 9 phím (1..9) đa cửa hàng trực quan cho nút bấm 4x4.
class KeymapConfigSheet extends StatefulWidget {
  final String deviceId;
  final String deviceName;

  const KeymapConfigSheet({
    super.key,
    required this.deviceId,
    required this.deviceName,
  });

  static Future<bool?> show({
    required BuildContext context,
    required String deviceId,
    required String deviceName,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => KeymapConfigSheet(
        deviceId: deviceId,
        deviceName: deviceName,
      ),
    );
  }

  @override
  State<KeymapConfigSheet> createState() => _KeymapConfigSheetState();
}

class _KeymapConfigSheetState extends State<KeymapConfigSheet> {
  final List<_KeySlotDraft> _slots = List.generate(
    9,
    (i) => _KeySlotDraft(keyNum: i + 1),
  );
  int _selectedKey = 1; // 1..9
  bool _loadingInit = true;
  bool _loadingProducts = false;
  bool _saving = false;
  String? _error;

  List<Map<String, dynamic>> _stores = [];
  String? _selectedStoreId;
  List<Map<String, dynamic>> _products = [];
  String _search = '';

  @override
  void initState() {
    super.initState();
    _initData();
  }

  Future<void> _initData() async {
    setState(() {
      _loadingInit = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        DevicesApiService().getDeviceById(widget.deviceId),
        StoresApiService().getStores(),
      ]);

      final deviceRaw = results[0] as Map<String, dynamic>;
      final storesRaw = results[1] as List<dynamic>;

      final parsedStores = <Map<String, dynamic>>[];
      for (final s in storesRaw) {
        if (s is Map) {
          final m = Map<String, dynamic>.from(s);
          final sid = (m['storeId'] ?? m['id'] ?? '').toString();
          if (sid.isNotEmpty) {
            parsedStores.add({
              'id': sid,
              'name': (m['name'] ?? m['storeName'] ?? 'Cửa hàng #$sid').toString(),
            });
          }
        }
      }

      // Đọc keymaps hiện có trên thiết bị
      final rawKeymaps = deviceRaw['keymaps'];
      if (rawKeymaps is List) {
        for (final k in rawKeymaps) {
          if (k is! Map) continue;
          final keyNum = int.tryParse((k['keyCode'] ?? k['key'] ?? '').toString());
          if (keyNum == null || keyNum < 1 || keyNum > 9) continue;
          final slot = _slots[keyNum - 1];
          final productObj = k['product'] is Map ? k['product'] as Map : null;
          final storeObj = k['store'] is Map ? k['store'] as Map : null;
          slot.storeId = (k['storeId'] ?? storeObj?['storeId'] ?? '').toString();
          slot.storeName =
              (k['storeName'] ?? storeObj?['name'] ?? '').toString();
          slot.productId =
              (k['productId'] ?? productObj?['productId'] ?? '').toString();
          slot.productName =
              (k['label'] ?? productObj?['name'] ?? k['productName'] ?? '')
                  .toString();
          slot.price = num.tryParse(
            (productObj?['price'] ?? k['price'] ?? '').toString(),
          );
          slot.qty = (int.tryParse((k['quantity'] ?? k['qty'] ?? 1).toString()) ?? 1)
              .clamp(1, 99);
          slot.enabled = k['enabled'] != false;
        }
      }

      String? defaultStoreId =
          (deviceRaw['activeStoreId'] ?? deviceRaw['storeId'])?.toString();
      if ((defaultStoreId == null || defaultStoreId.isEmpty) &&
          parsedStores.isNotEmpty) {
        defaultStoreId = parsedStores.first['id']?.toString();
      }

      if (!mounted) return;
      setState(() {
        _stores = parsedStores;
        _selectedStoreId = defaultStoreId;
        _loadingInit = false;
      });
      if (defaultStoreId != null && defaultStoreId.isNotEmpty) {
        await _loadProductsForStore(defaultStoreId);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingInit = false;
        _error = 'Không thể tải cấu hình nút: $e';
      });
    }
  }

  Future<void> _loadProductsForStore(String storeId) async {
    setState(() {
      _loadingProducts = true;
      _products = [];
    });
    try {
      final list = await ProductsApiService().getProducts(storeId: storeId);
      final parsed = <Map<String, dynamic>>[];
      for (final item in list) {
        if (item is Map) {
          parsed.add(Map<String, dynamic>.from(item));
        }
      }
      if (!mounted) return;
      setState(() {
        _products = parsed;
        _loadingProducts = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingProducts = false);
    }
  }

  String _currentStoreName() {
    for (final s in _stores) {
      if (s['id'] == _selectedStoreId) return s['name'].toString();
    }
    return 'Cửa hàng';
  }

  bool _isOutOfStock(Map<String, dynamic> p) {
    final inStock = p['inStock'];
    final isAvail = p['isAvailable'];
    final stock = num.tryParse((p['stock'] ?? p['stockQuantity'] ?? '').toString());
    if (inStock == false || isAvail == false) return true;
    if (stock != null && stock <= 0) return true;
    return false;
  }

  void _assignProductToSelectedKey(Map<String, dynamic> p) {
    final pid = (p['productId'] ?? p['id'] ?? '').toString();
    final pname = (p['name'] ?? p['productName'] ?? 'Sản phẩm').toString();
    final price = num.tryParse((p['price'] ?? '').toString());
    final sid = _selectedStoreId;
    if (pid.isEmpty || sid == null || sid.isEmpty) return;

    setState(() {
      final slot = _slots[_selectedKey - 1];
      slot.storeId = sid;
      slot.storeName = _currentStoreName();
      slot.productId = pid;
      slot.productName = pname;
      slot.price = price;
      if (slot.qty < 1) slot.qty = 1;
      slot.enabled = true;

      // Tự động nhảy sang phím trống tiếp theo nếu có để gán liên tiếp thật nhanh
      final nextEmpty = _slots.indexWhere((s) => !s.isAssigned && s.keyNum > _selectedKey);
      if (nextEmpty != -1) {
        _selectedKey = _slots[nextEmpty].keyNum;
      }
    });
  }

  Future<void> _saveKeymap() async {
    final assigned = _slots.where((s) => s.isAssigned).toList();
    if (assigned.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vui lòng gán ít nhất 1 sản phẩm cho phím từ 1 đến 9.'),
          backgroundColor: Color(0xFFD97706),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final payload = assigned
          .map((s) => <String, dynamic>{
                'keyCode': s.keyNum.toString(),
                'storeId': s.storeId,
                'productId': s.productId,
                'quantity': s.qty,
                'label': s.productName,
                'enabled': s.enabled,
              })
          .toList();

      await DevicesApiService().updateDeviceKeymap(
        widget.deviceId,
        activeStoreId: _selectedStoreId ?? assigned.first.storeId,
        replaceAll: true,
        keymap: payload,
      );

      if (mounted) {
        try {
          await context.read<DeviceProvider>().refreshDevices();
        } catch (_) {}
      }
      if (!mounted) return;
      Navigator.pop(context, true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Đã lưu ${assigned.length} phím! Nút sẽ tự đồng bộ cấu hình mới.',
          ),
          backgroundColor: const Color(0xFF059669),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Lỗi lưu keymap: $e'),
          backgroundColor: const Color(0xFFDC2626),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentSlot = _slots[_selectedKey - 1];
    final filteredProducts = _products.where((p) {
      if (_search.trim().isEmpty) return true;
      final name = (p['name'] ?? p['productName'] ?? '').toString().toLowerCase();
      return name.contains(_search.trim().toLowerCase());
    }).toList();

    return Container(
      height: MediaQuery.of(context).size.height * 0.9,
      decoration: const BoxDecoration(
        color: Color(0xFFF8FAFC),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          // Handle & Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
            child: Column(
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Icon(LucideIcons.grid3x3, size: 20, color: Color(0xFF0E6BA8)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Cấu hình 9 phím · ${widget.deviceName}',
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const Text(
                            'Chạm phím (1–9) rồi chạm món bên dưới để gán',
                            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context, false),
                      icon: const Icon(LucideIcons.x, size: 20),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1),

          if (_loadingInit)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (_error != null)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(_error!, textAlign: TextAlign.center),
                ),
              ),
            )
          else
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  // 1. Lưới 3x3 các phím 1..9
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      childAspectRatio: 1.45,
                    ),
                    itemCount: 9,
                    itemBuilder: (_, idx) {
                      final slot = _slots[idx];
                      final isSelected = slot.keyNum == _selectedKey;
                      return GestureDetector(
                        onTap: () => setState(() => _selectedKey = slot.keyNum),
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? const Color(0xFFE0F2FE)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isSelected
                                  ? const Color(0xFF0E6BA8)
                                  : (slot.isAssigned
                                        ? const Color(0xFFBAE6FD)
                                        : const Color(0xFFE2E8F0)),
                              width: isSelected ? 2 : 1,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? const Color(0xFF0E6BA8)
                                          : const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      'Phím ${slot.keyNum}',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                        color: isSelected
                                            ? Colors.white
                                            : const Color(0xFF334155),
                                      ),
                                    ),
                                  ),
                                  if (slot.isAssigned)
                                    Text(
                                      'x${slot.qty}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: slot.enabled
                                            ? const Color(0xFF0E6BA8)
                                            : const Color(0xFFDC2626),
                                      ),
                                    ),
                                ],
                              ),
                              Text(
                                slot.isAssigned
                                    ? (slot.productName ?? 'Đã gán')
                                    : 'Trống',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: slot.isAssigned
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: slot.isAssigned
                                      ? const Color(0xFF0F172A)
                                      : const Color(0xFF94A3B8),
                                ),
                              ),
                              if (slot.isAssigned && (slot.storeName ?? '').isNotEmpty)
                                Text(
                                  slot.storeName!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 9.5,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),

                  // 2. Thanh chỉnh nhanh phím đang chọn
                  if (currentSlot.isAssigned)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFBAE6FD)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Phím ${currentSlot.keyNum}: ${currentSlot.productName}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  currentSlot.storeName ?? '',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: currentSlot.qty > 1
                                ? () => setState(() => currentSlot.qty--)
                                : null,
                            icon: const Icon(LucideIcons.minusCircle, size: 20),
                            color: const Color(0xFF0E6BA8),
                          ),
                          Text(
                            '${currentSlot.qty}',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          IconButton(
                            onPressed: currentSlot.qty < 99
                                ? () => setState(() => currentSlot.qty++)
                                : null,
                            icon: const Icon(LucideIcons.plusCircle, size: 20),
                            color: const Color(0xFF0E6BA8),
                          ),
                          IconButton(
                            tooltip: 'Xóa phím này',
                            onPressed: () => setState(() {
                              currentSlot.productId = null;
                              currentSlot.productName = null;
                              currentSlot.storeId = null;
                              currentSlot.storeName = null;
                              currentSlot.qty = 1;
                            }),
                            icon: const Icon(LucideIcons.trash2, size: 18),
                            color: const Color(0xFFDC2626),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),

                  // 3. Chọn cửa hàng (đa cửa hàng)
                  const Text(
                    'Chọn cửa hàng lấy món',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 36,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _stores.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, idx) {
                        final st = _stores[idx];
                        final active = st['id'] == _selectedStoreId;
                        return ChoiceChip(
                          label: Text(
                            st['name'].toString(),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: active ? Colors.white : const Color(0xFF334155),
                            ),
                          ),
                          selected: active,
                          selectedColor: const Color(0xFF0E6BA8),
                          onSelected: (_) {
                            setState(() => _selectedStoreId = st['id'].toString());
                            _loadProductsForStore(st['id'].toString());
                          },
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 10),

                  // 4. Tìm & chọn sản phẩm
                  TextField(
                    onChanged: (v) => setState(() => _search = v),
                    decoration: InputDecoration(
                      hintText: 'Tìm món để gán vào Phím $_selectedKey...',
                      prefixIcon: const Icon(LucideIcons.search, size: 16),
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_loadingProducts)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (filteredProducts.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        'Cửa hàng này chưa có sản phẩm phù hợp.',
                        style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                      ),
                    )
                  else
                    ...filteredProducts.map((p) {
                      final pid = (p['productId'] ?? p['id'] ?? '').toString();
                      final pname = (p['name'] ?? p['productName'] ?? 'Sản phẩm').toString();
                      final price = num.tryParse((p['price'] ?? 0).toString()) ?? 0;
                      final oos = _isOutOfStock(p);
                      final assignedKeys = _slots
                          .where((s) => s.productId == pid)
                          .map((s) => s.keyNum)
                          .toList();
                      return Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: assignedKeys.isNotEmpty
                                ? const Color(0xFFBAE6FD)
                                : const Color(0xFFE2E8F0),
                          ),
                        ),
                        child: ListTile(
                          dense: true,
                          onTap: () => _assignProductToSelectedKey(p),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  pname,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (oos)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFEE2E2),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Text(
                                    'Hết hàng',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFFDC2626),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          subtitle: Text(
                            '${price.toStringAsFixed(0)} ₫${assignedKeys.isNotEmpty ? ' · Đã gán phím ${assignedKeys.join(", ")}' : ''}',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE0F2FE),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '+ Phím $_selectedKey',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0E6BA8),
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                ],
              ),
            ),

          // Nút Lưu dưới cùng
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: (_loadingInit || _saving) ? null : _saveKeymap,
                  icon: _saving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(LucideIcons.check, size: 17),
                  label: Text(
                    _saving
                        ? 'Đang lưu cấu hình...'
                        : 'Lưu cấu hình 9 phím (${_slots.where((s) => s.isAssigned).length}/9)',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0E6BA8),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
