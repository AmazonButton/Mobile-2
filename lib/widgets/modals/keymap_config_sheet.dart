import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
      productId != null &&
      productId!.isNotEmpty &&
      storeId != null &&
      storeId!.isNotEmpty;
}

/// Bottom sheet cấu hình 9 phím (1..9) chuẩn chỉ 2 chế độ:
/// 1) Mặc định theo cửa hàng: tự chia sản phẩm 1, 2, 3... cho từng cửa hàng
/// 2) Cá nhân hóa: khách tự chọn từng phím 1..9 từ nhiều cửa hàng & số lượng riêng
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
  bool _isCustomMode = false; // false = Mặc định theo cửa hàng (1,2,3...), true = Cá nhân hóa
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
              'name':
                  (m['name'] ?? m['storeName'] ?? 'Cửa hàng #$sid').toString(),
            });
          }
        }
      }

      int loadedKeyCount = 0;
      final distinctStoresInKeymap = <String>{};
      final rawKeymaps = deviceRaw['keymaps'];
      if (rawKeymaps is List) {
        for (final k in rawKeymaps) {
          if (k is! Map) continue;
          final keyNum =
              int.tryParse((k['keyCode'] ?? k['key'] ?? '').toString());
          if (keyNum == null || keyNum < 1 || keyNum > 9) continue;
          final slot = _slots[keyNum - 1];
          final productObj = k['product'] is Map ? k['product'] as Map : null;
          final storeObj = k['store'] is Map ? k['store'] as Map : null;
          slot.storeId =
              (k['storeId'] ?? storeObj?['storeId'] ?? '').toString();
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
          slot.qty = (int.tryParse((k['quantity'] ?? k['qty'] ?? 1).toString()) ??
                  1)
              .clamp(1, 99);
          slot.enabled = k['enabled'] != false;
          if (slot.isAssigned) {
            loadedKeyCount++;
            distinctStoresInKeymap.add(slot.storeId!);
          }
        }
      }

      String? defaultStoreId =
          (deviceRaw['activeStoreId'] ?? deviceRaw['storeId'])?.toString();
      if ((defaultStoreId == null || defaultStoreId.isEmpty) &&
          parsedStores.isNotEmpty) {
        defaultStoreId = parsedStores.first['id']?.toString();
      }

      // Nếu khách đã gắn nhiều cửa hàng hoặc có custom keymap -> mở sẵn tab Cá nhân hóa nếu muốn,
      // mặc định ưu tiên hiển thị tab Mặc định (1,2,3...) nếu chưa custom nhiều cửa hàng.
      final preferCustom = distinctStoresInKeymap.length > 1 || loadedKeyCount > 0;

      if (!mounted) return;
      setState(() {
        _stores = parsedStores;
        _selectedStoreId = defaultStoreId;
        _isCustomMode = preferCustom;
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
    final stock =
        num.tryParse((p['stock'] ?? p['stockQuantity'] ?? '').toString());
    if (inStock == false || isAvail == false) return true;
    if (stock != null && stock <= 0) return true;
    return false;
  }

  void _swapKeys(int fromKey, int toKey) {
    if (fromKey == toKey) return;
    HapticFeedback.mediumImpact();
    setState(() {
      final src = _slots[fromKey - 1];
      final dst = _slots[toKey - 1];
      _slots[toKey - 1] = _KeySlotDraft(
        keyNum: toKey,
        storeId: src.storeId,
        storeName: src.storeName,
        productId: src.productId,
        productName: src.productName,
        price: src.price,
        qty: src.qty,
        enabled: src.enabled,
      );
      _slots[fromKey - 1] = _KeySlotDraft(
        keyNum: fromKey,
        storeId: dst.storeId,
        storeName: dst.storeName,
        productId: dst.productId,
        productName: dst.productName,
        price: dst.price,
        qty: dst.qty,
        enabled: dst.enabled,
      );
      _selectedKey = toKey;
    });
  }

  /// Mở bảng chọn món trực tiếp cho phím [keyNum] để khỏi phải cuộn tìm trên Mobile.
  Future<void> _openDirectProductPickerForKey(int keyNum) async {
    setState(() => _selectedKey = keyNum);
    HapticFeedback.selectionClick();
    String modalSearch = '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final filtered = _products.where((p) {
            if (modalSearch.trim().isEmpty) return true;
            final name =
                (p['name'] ?? p['productName'] ?? '').toString().toLowerCase();
            return name.contains(modalSearch.trim().toLowerCase());
          }).toList();
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Container(
              height: MediaQuery.of(ctx).size.height * 0.72,
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
              ),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0E6BA8),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Phím $keyNum',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Chọn món gán nhanh',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(LucideIcons.x, size: 18),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 36,
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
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
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: active
                                  ? Colors.white
                                  : const Color(0xFF334155),
                            ),
                          ),
                          selected: active,
                          selectedColor: const Color(0xFF0E6BA8),
                          onSelected: (_) async {
                            setState(() => _selectedStoreId = st['id'].toString());
                            await _loadProductsForStore(st['id'].toString());
                            if (ctx.mounted) setModalState(() {});
                          },
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: TextField(
                      onChanged: (v) => setModalState(() => modalSearch = v),
                      decoration: InputDecoration(
                        hintText: 'Tìm tên món...',
                        prefixIcon: const Icon(LucideIcons.search, size: 16),
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: _loadingProducts
                        ? const Center(child: CircularProgressIndicator())
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                            itemCount: filtered.length,
                            separatorBuilder: (_, __) => const Divider(height: 1),
                            itemBuilder: (_, idx) {
                              final p = filtered[idx];
                              final pname =
                                  (p['name'] ?? p['productName'] ?? 'Sản phẩm')
                                      .toString();
                              final price =
                                  num.tryParse((p['price'] ?? 0).toString()) ?? 0;
                              final oos = _isOutOfStock(p);
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                onTap: () {
                                  _selectedKey = keyNum;
                                  _assignProductToSelectedKey(p);
                                  Navigator.pop(ctx);
                                },
                                title: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        pname,
                                        style: const TextStyle(
                                          fontSize: 13.5,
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
                                subtitle: Text('${price.toStringAsFixed(0)} ₫'),
                                trailing: const Icon(
                                  LucideIcons.plusCircle,
                                  size: 18,
                                  color: Color(0xFF0E6BA8),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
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

      final nextEmpty =
          _slots.indexWhere((s) => !s.isAssigned && s.keyNum > _selectedKey);
      if (nextEmpty != -1) {
        _selectedKey = _slots[nextEmpty].keyNum;
      }
    });
  }

  /// Tự động điền danh sách món của cửa hàng đang chọn vào phím 1..9 theo thứ tự 1, 2, 3...
  void _fillDefaultFromCurrentStore({bool switchToCustom = false}) {
    final sid = _selectedStoreId;
    if (sid == null || sid.isEmpty || _products.isEmpty) return;
    final storeName = _currentStoreName();
    setState(() {
      for (int i = 0; i < 9; i++) {
        final slot = _slots[i];
        if (i < _products.length) {
          final p = _products[i];
          slot.storeId = sid;
          slot.storeName = storeName;
          slot.productId = (p['productId'] ?? p['id'] ?? '').toString();
          slot.productName =
              (p['name'] ?? p['productName'] ?? 'Món ${i + 1}').toString();
          slot.price = num.tryParse((p['price'] ?? '').toString());
          slot.qty = 1;
          slot.enabled = true;
        } else {
          slot.storeId = null;
          slot.storeName = null;
          slot.productId = null;
          slot.productName = null;
          slot.price = null;
          slot.qty = 1;
          slot.enabled = true;
        }
      }
      if (switchToCustom) {
        _isCustomMode = true;
        _selectedKey = 1;
      }
    });
  }

  Future<void> _saveDefaultStoreMode() async {
    final sid = _selectedStoreId;
    if (sid == null || sid.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vui lòng chọn một cửa hàng.'),
          backgroundColor: Color(0xFFD97706),
        ),
      );
      return;
    }
    if (_products.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cửa hàng này chưa có sản phẩm để gán phím 1–9.'),
          backgroundColor: Color(0xFFD97706),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final storeName = _currentStoreName();
      final count = _products.length > 9 ? 9 : _products.length;
      final payload = List.generate(count, (i) {
        final p = _products[i];
        return <String, dynamic>{
          'keyCode': '${i + 1}',
          'storeId': sid,
          'productId': (p['productId'] ?? p['id'] ?? '').toString(),
          'quantity': 1,
          'label': (p['name'] ?? p['productName'] ?? 'Món ${i + 1}').toString(),
          'enabled': true,
        };
      });

      await DevicesApiService().updateDeviceKeymap(
        widget.deviceId,
        activeStoreId: sid,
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
            'Đã áp dụng $storeName (phím 1–$count mặc định)! Trên nút bấm cũng có thể bấm C để chuyển qua lại giữa các cửa hàng.',
          ),
          backgroundColor: const Color(0xFF059669),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Lỗi lưu cấu hình: $e'),
          backgroundColor: const Color(0xFFDC2626),
        ),
      );
    }
  }

  Future<void> _saveCustomKeymap() async {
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
            'Đã lưu cấu hình cá nhân hóa (${assigned.length}/9 phím)! Nút sẽ tự đồng bộ.',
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
      final name =
          (p['name'] ?? p['productName'] ?? '').toString().toLowerCase();
      return name.contains(_search.trim().toLowerCase());
    }).toList();

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
      height: MediaQuery.of(context).size.height * 0.9,
      decoration: const BoxDecoration(
        color: Color(0xFFF8FAFC),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          // Handle & Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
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
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE0F2FE),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        LucideIcons.grid3x3,
                        size: 18,
                        color: Color(0xFF0E6BA8),
                      ),
                    ),
                    const SizedBox(width: 10),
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
                            'Mỗi cửa hàng mặc định chia phím 1, 2, 3... hoặc tự cá nhân hóa',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFF64748B),
                            ),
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
                const SizedBox(height: 10),
                // Segmented Mode Switch
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE2E8F0),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => _isCustomMode = false),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOutCubic,
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            decoration: BoxDecoration(
                              color: !_isCustomMode
                                  ? Colors.white
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(9),
                              boxShadow: !_isCustomMode
                                  ? [
                                      BoxShadow(
                                        color: Colors.black
                                            .withValues(alpha: 0.06),
                                        blurRadius: 4,
                                      ),
                                    ]
                                  : null,
                            ),
                            child: Text(
                              'Mặc định (1, 2, 3...)',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: !_isCustomMode
                                    ? const Color(0xFF0E6BA8)
                                    : const Color(0xFF475569),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => _isCustomMode = true),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOutCubic,
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            decoration: BoxDecoration(
                              color: _isCustomMode
                                  ? Colors.white
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(9),
                              boxShadow: _isCustomMode
                                  ? [
                                      BoxShadow(
                                        color: Colors.black
                                            .withValues(alpha: 0.06),
                                        blurRadius: 4,
                                      ),
                                    ]
                                  : null,
                            ),
                            child: Text(
                              'Cá nhân hóa (1–9)',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: _isCustomMode
                                    ? const Color(0xFF0E6BA8)
                                    : const Color(0xFF475569),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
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
                  // Chọn cửa hàng
                  _buildStoreSelectorCard(),
                  const SizedBox(height: 12),

                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: !_isCustomMode
                        ? KeyedSubtree(
                            key: const ValueKey('default_mode'),
                            child: _buildDefaultModeSection(),
                          )
                        : KeyedSubtree(
                            key: const ValueKey('custom_mode'),
                            child: _buildCustomGridSection(
                              currentSlot,
                              filteredProducts,
                            ),
                          ),
                  ),
                ],
              ),
            ),

          // Sticky Bottom Save Bar
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
              ),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: (_loadingInit || _saving)
                      ? null
                      : (_isCustomMode
                            ? _saveCustomKeymap
                            : _saveDefaultStoreMode),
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
                        : (_isCustomMode
                              ? 'Lưu cấu hình cá nhân hóa (${_slots.where((s) => s.isAssigned).length}/9)'
                              : 'Áp dụng ${_currentStoreName()} (Phím 1–${_products.length > 9 ? 9 : _products.length})'),
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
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
    ),
    );
  }

  Widget _buildStoreSelectorCard() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: const [
              Icon(LucideIcons.store, size: 15, color: Color(0xFF0E6BA8)),
              SizedBox(width: 6),
              Text(
                'Chọn cửa hàng',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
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
        ],
      ),
    );
  }

  Widget _buildDefaultModeSection() {
    final previewCount = _products.length > 9 ? 9 : _products.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFEFF6FF),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFBFDBFE)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              Icon(LucideIcons.info, size: 16, color: Color(0xFF0E6BA8)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Mỗi cửa hàng tự động chia các sản phẩm theo thứ tự phím 1, 2, 3... Trên nút bấm cứng, chỉ cần bấm phím C để chuyển nhanh giữa các cửa hàng.',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: Color(0xFF1E3A8A),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                'Bố cục mặc định · ${_currentStoreName()}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
            ),
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: _products.isEmpty
                  ? null
                  : () => _fillDefaultFromCurrentStore(switchToCustom: true),
              icon: const Icon(LucideIcons.slidersHorizontal, size: 14),
              label: const Text(
                'Tùy chỉnh từ đây',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (_loadingProducts)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (previewCount == 0)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                'Cửa hàng này chưa có sản phẩm.',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
              ),
            ),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              mainAxisExtent:
                  96 + (MediaQuery.textScalerOf(context).scale(11.5) - 11.5) * 5.0,
            ),
            itemCount: 9,
            itemBuilder: (_, idx) {
              final hasItem = idx < previewCount;
              final p = hasItem ? _products[idx] : null;
              final pname = p != null
                  ? (p['name'] ?? p['productName'] ?? 'Món ${idx + 1}')
                      .toString()
                  : 'Trống';
              final price =
                  p != null ? (num.tryParse((p['price'] ?? 0).toString()) ?? 0) : 0;
              final oos = p != null && _isOutOfStock(p);
              return Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: hasItem ? Colors.white : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: oos
                        ? const Color(0xFFFECACA)
                        : (hasItem
                              ? const Color(0xFFBAE6FD)
                              : const Color(0xFFE2E8F0)),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: hasItem
                                  ? const Color(0xFF0E6BA8)
                                  : const Color(0xFFCBD5E1),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'Phím ${idx + 1}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                        if (oos)
                          const Text(
                            'Hết',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFFDC2626),
                            ),
                          ),
                      ],
                    ),
                    Flexible(
                      child: Text(
                        pname,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: hasItem ? FontWeight.w700 : FontWeight.w500,
                          color: hasItem
                              ? const Color(0xFF0F172A)
                              : const Color(0xFF94A3B8),
                        ),
                      ),
                    ),
                    if (hasItem)
                      Text(
                        '${price.toStringAsFixed(0)} ₫',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF0E6BA8),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildCustomGridSection(
    _KeySlotDraft currentSlot,
    List<Map<String, dynamic>> filteredProducts,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Expanded(
              child: Text(
                'Chạm phím để gán món · Giữ kéo để đổi chỗ',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                ),
              ),
            ),
            TextButton(
              onPressed: _products.isEmpty
                  ? null
                  : () => _fillDefaultFromCurrentStore(switchToCustom: false),
              child: const Text(
                'Điền 1–9',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
            mainAxisExtent:
                96 + (MediaQuery.textScalerOf(context).scale(11.5) - 11.5) * 5.0,
          ),
          itemCount: 9,
          itemBuilder: (_, idx) {
            final slot = _slots[idx];
            final isSelected = slot.keyNum == _selectedKey;
            Widget buildTile({bool isHover = false}) {
              return Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: isHover
                      ? const Color(0xFFBAE6FD)
                      : (isSelected ? const Color(0xFFE0F2FE) : Colors.white),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isHover || isSelected
                        ? const Color(0xFF0E6BA8)
                        : (slot.isAssigned
                              ? const Color(0xFFBAE6FD)
                              : const Color(0xFFE2E8F0)),
                    width: (isHover || isSelected) ? 2 : 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Container(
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
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: isSelected
                                    ? Colors.white
                                    : const Color(0xFF334155),
                              ),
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
                          : '+ Chạm gán',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight:
                            slot.isAssigned ? FontWeight.w700 : FontWeight.w600,
                        color: slot.isAssigned
                            ? const Color(0xFF0F172A)
                            : const Color(0xFF0E6BA8),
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
              );
            }

            return DragTarget<int>(
              onWillAcceptWithDetails: (details) => details.data != slot.keyNum,
              onAcceptWithDetails: (details) =>
                  _swapKeys(details.data, slot.keyNum),
              builder: (_, candidateData, __) {
                final isHover = candidateData.isNotEmpty;
                return LongPressDraggable<int>(
                  data: slot.keyNum,
                  feedback: Material(
                    color: Colors.transparent,
                    child: SizedBox(
                      width: 105,
                      height: 85,
                      child: Opacity(opacity: 0.9, child: buildTile(isHover: true)),
                    ),
                  ),
                  childWhenDragging: Opacity(opacity: 0.35, child: buildTile()),
                  child: GestureDetector(
                    onTap: () {
                      if (!slot.isAssigned) {
                        _openDirectProductPickerForKey(slot.keyNum);
                      } else {
                        setState(() => _selectedKey = slot.keyNum);
                      }
                    },
                    child: buildTile(isHover: isHover),
                  ),
                );
              },
            );
          },
        ),
        const SizedBox(height: 12),

        // Thanh chỉnh nhanh phím đang chọn
        if (currentSlot.isAssigned) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  onPressed: currentSlot.qty > 1
                      ? () => setState(() => currentSlot.qty--)
                      : null,
                  icon: const Icon(LucideIcons.minusCircle, size: 19),
                  color: const Color(0xFF0E6BA8),
                ),
                Text(
                  '${currentSlot.qty}',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  onPressed: currentSlot.qty < 99
                      ? () => setState(() => currentSlot.qty++)
                      : null,
                  icon: const Icon(LucideIcons.plusCircle, size: 19),
                  color: const Color(0xFF0E6BA8),
                ),
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  tooltip: 'Đổi món cho phím này',
                  onPressed: () =>
                      _openDirectProductPickerForKey(currentSlot.keyNum),
                  icon: const Icon(LucideIcons.repeat, size: 17),
                  color: const Color(0xFF0E6BA8),
                ),
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  tooltip: currentSlot.enabled ? 'Khóa phím' : 'Mở khóa phím',
                  onPressed: () =>
                      setState(() => currentSlot.enabled = !currentSlot.enabled),
                  icon: Icon(
                    currentSlot.enabled ? LucideIcons.unlock : LucideIcons.lock,
                    size: 17,
                  ),
                  color: currentSlot.enabled
                      ? const Color(0xFF059669)
                      : const Color(0xFFD97706),
                ),
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  tooltip: 'Xóa phím này',
                  onPressed: () => setState(() {
                    currentSlot.productId = null;
                    currentSlot.productName = null;
                    currentSlot.storeId = null;
                    currentSlot.storeName = null;
                    currentSlot.qty = 1;
                    currentSlot.enabled = true;
                  }),
                  icon: const Icon(LucideIcons.trash2, size: 18),
                  color: const Color(0xFFDC2626),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // Tìm & gán món vào phím đang chọn
        TextField(
          onChanged: (v) => setState(() => _search = v),
          decoration: InputDecoration(
            hintText: 'Tìm món của ${_currentStoreName()} để gán Phím $_selectedKey...',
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
            final pname =
                (p['name'] ?? p['productName'] ?? 'Sản phẩm').toString();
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
    );
  }
}
