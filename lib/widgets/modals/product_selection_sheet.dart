import '../sample_a.dart';
import '../../services/stock_service.dart';
import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import '../../models/button_product_model.dart';
import '../../providers/address_provider.dart';
import '../../providers/device_provider.dart';
import '../../screens/store_selection_screen.dart';
import '../../services/api_client.dart';
import '../../services/devices_api_service.dart';
import '../../services/goong_service.dart';
import '../../services/products_api_service.dart';
import '../../services/stores_api_service.dart';

/// Minimalist Product Selection Bottom Sheet matching Screen 3 in the design.
class ProductSelectionSheet extends StatefulWidget {
  final String buttonName;
  final String currentProductName;
  final String? deviceId;
  final FutureOr<void> Function(
    ButtonProductModel selectedProduct,
    int quantity,
  )
  onSave;

  const ProductSelectionSheet({
    super.key,
    required this.buttonName,
    required this.currentProductName,
    this.deviceId,
    required this.onSave,
  });

  /// Opens the Product Selection bottom sheet.
  static Future<ButtonProductModel?> show({
    required BuildContext context,
    required String buttonName,
    required String currentProductName,
    String? deviceId,
    required FutureOr<void> Function(
      ButtonProductModel selectedProduct,
      int quantity,
    )
    onSave,
  }) {
    return showModalBottomSheet<ButtonProductModel>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (ctx) => ProductSelectionSheet(
        buttonName: buttonName,
        currentProductName: currentProductName,
        deviceId: deviceId,
        onSave: onSave,
      ),
    );
  }

  @override
  State<ProductSelectionSheet> createState() => _ProductSelectionSheetState();
}

class _ProductSelectionSheetState extends State<ProductSelectionSheet>
    with WidgetsBindingObserver {
  List<ButtonProductModel> _products = [];
  ButtonProductModel? _selectedProduct;
  int _quantity = 1;
  final TextEditingController _qtyController = TextEditingController(text: '1');
  bool get _canSave =>
      _loadError == null &&
      !_isLoading &&
      !_isSaving &&
      _selectedProduct != null &&
      _quantity > 0 &&
      (_selectedProduct!.stock == null ||
          _quantity <= _selectedProduct!.stock!.available);
  bool _initialized = false;
  bool _isLoading = true;
  bool _isSaving = false;
  String? _loadError;
  String? _saveError;
  String _searchQuery = '';
  String _selectedCategory = 'Tất cả';
  String? _storeName;
  double? _storeDistanceKm;

  List<String> get _categories => [
    'Tất cả',
    ..._products.map((p) => p.category).toSet(),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadProducts();
  }

  @override
  void dispose() {
    _qtyController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_isSaving && !_isLoading) {
      _loadProducts();
    }
  }

  Future<void> _loadProducts() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
    });
    try {
      final deviceId = widget.deviceId;
      if (deviceId == null || deviceId.isEmpty) {
        throw StateError('Missing device');
      }
      final device = await DevicesApiService().getDeviceById(deviceId);
      final storeId = device['storeId']?.toString();
      if (storeId == null || storeId.isEmpty) throw StateError('Missing store');
      String? resolvedStoreName = (device['store'] is Map
              ? (device['store']['name'] ?? device['store']['storeName'])
              : device['storeName'])
          ?.toString()
          .trim();
      double? resolvedDistKm;
      try {
        final addr = mounted ? context.read<AddressProvider?>()?.selectedAddress : null;
        final stores = await StoresApiService().getStores();
        final matchedStore = stores.whereType<Map>().firstWhere(
          (s) => (s['storeId'] ?? s['id'])?.toString() == storeId,
          orElse: () => <String, dynamic>{},
        );
        if ((resolvedStoreName == null || resolvedStoreName.isEmpty) &&
            matchedStore['name'] != null) {
          resolvedStoreName = matchedStore['name'].toString().trim();
        }
        if (addr?.latitude != null &&
            addr?.longitude != null &&
            (addr!.latitude != 0 || addr.longitude != 0)) {
          final sLat = double.tryParse((matchedStore['latitude'] ?? '').toString());
          final sLng = double.tryParse((matchedStore['longitude'] ?? '').toString());
          if (sLat != null && sLng != null && (sLat != 0 || sLng != 0)) {
            resolvedDistKm = GoongService.distanceKm(
              (addr.latitude!, addr.longitude!),
              (sLat, sLng),
            );
          }
        }
      } catch (_) {}
      final rows = await ProductsApiService().getProducts(storeId: storeId);
      for (final row in rows.whereType<Map>()) {
        StockService.instance.remember(
          (row['productId'] ?? row['id']).toString(),
          row['inventory'],
        );
      }
      final products = rows
          .whereType<Map>()
          .where(
            (p) =>
                p['status'] == 'ACTIVE' && p['storeId']?.toString() == storeId,
          )
          .map((p) => ButtonProductModel.fromJson(Map<String, dynamic>.from(p)))
          .toList();
      final mappings = device['products'] ?? device['buttonProducts'];
      String? currentId;
      int savedQuantity = 1;
      if (mappings is List && mappings.isNotEmpty && mappings.first is Map) {
        savedQuantity =
            int.tryParse(mappings.first['quantity'].toString()) ?? 1;
        currentId =
            (mappings.first['productId'] ??
                    mappings.first['product']?['productId'])
                ?.toString();
      }
      ButtonProductModel? selected;
      for (final product in products) {
        if (product.id == currentId ||
            (currentId == null && product.name == widget.currentProductName)) {
          selected = product;
          break;
        }
      }
      if (!mounted) return;
      setState(() {
        _products = products;
        _storeName = resolvedStoreName;
        _storeDistanceKm = resolvedDistKm;
        if (!_initialized) {
          _selectedProduct = selected;
          _quantity = savedQuantity;
          _qtyController.text = '$savedQuantity';
          _initialized = true;
        } else {
          final id = _selectedProduct?.id;
          _selectedProduct = products.where((p) => p.id == id).firstOrNull;
        }
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError = 'Không thể tải sản phẩm của cửa hàng. Vui lòng thử lại.';
      });
    }
  }

  bool _isProductGas(ButtonProductModel p) {
    final lower = '${p.shortName} ${p.name} ${p.category}'.toLowerCase();
    return lower.contains('gas') ||
        lower.contains('petrolimex') ||
        lower.contains('saigon petro');
  }

  List<ButtonProductModel> get _filteredProducts {
    return _products.where((p) {
      // Category filter
      if (_selectedCategory != 'Tất cả' && p.category != _selectedCategory) {
        return false;
      }

      // Search query filter
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        final matches =
            p.name.toLowerCase().contains(q) ||
            p.shortName.toLowerCase().contains(q) ||
            p.category.toLowerCase().contains(q);
        if (!matches) return false;
      }

      return true;
    }).toList();
  }

  Future<void> _handleSave() async {
    final product = _selectedProduct;
    if (product == null || !_canSave) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _isSaving = true;
      _saveError = null;
    });
    try {
      await widget.onSave(product, _quantity);
      if (mounted) Navigator.of(context).pop(product);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _saveError = error is ApiException
            ? error.message
            : 'Không thể lưu sản phẩm. Vui lòng thử lại.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final bottomSafeArea = MediaQuery.of(context).padding.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: AContent(
        child: Container(
          constraints: BoxConstraints(maxHeight: screenHeight * .88),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(SampleA.sheetRadius),
            ),
          ),
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  children: [
                    // ── Top Header with Drag Handle ──
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 16, 12),
                      child: Column(
                        children: [
                          Center(
                            child: Container(
                              width: 36,
                              height: 4,
                              decoration: BoxDecoration(
                                color: SampleA.border,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  'Cấu hình ${widget.buttonName}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                    color: SampleA.ink,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                              ),
                              GestureDetector(
                                onTap: () => Navigator.pop(context),
                                child: Container(
                                  width: 32,
                                  height: 32,
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFF1F5F9),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Center(
                                    child: Icon(
                                      LucideIcons.x,
                                      size: 16,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (_storeName != null && _storeName!.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: const Color(0xFFE2E8F0),
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    LucideIcons.store,
                                    size: 15,
                                    color: Color(0xFF0E6BA8),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _storeDistanceKm != null
                                          ? '$_storeName · ${_storeDistanceKm!.toStringAsFixed(1)} km'
                                          : _storeName!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF334155),
                                      ),
                                    ),
                                  ),
                                  if (widget.deviceId != null &&
                                      widget.deviceId!.isNotEmpty)
                                    TextButton(
                                      onPressed: _isSaving
                                          ? null
                                          : () async {
                                              final devId = widget.deviceId!;
                                              final dp = context
                                                  .read<DeviceProvider?>();
                                              final changed =
                                                  await StoreSelectionScreen.show(
                                                    context: context,
                                                    deviceId: devId,
                                                    onSave: (newStoreId) async {
                                                      if (dp != null) {
                                                        await dp
                                                            .updateDeviceStore(
                                                              devId,
                                                              newStoreId,
                                                            );
                                                      } else {
                                                        await DevicesApiService()
                                                            .updateCustomerConfig(
                                                              devId,
                                                              storeId:
                                                                  newStoreId,
                                                            );
                                                      }
                                                    },
                                                  );
                                              if (changed == true && mounted) {
                                                _initialized = false;
                                                await _loadProducts();
                                              }
                                            },
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                        minimumSize: const Size(0, 28),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      child: const Text(
                                        'Đổi cửa hàng',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF0E6BA8),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          const SizedBox(height: 8),
                        ],
                      ),
                    ),

                    // ── Search Bar ──
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 48),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: SampleA.border),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              LucideIcons.search,
                              size: 18,
                              color: Color(0xFF94A3B8),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                onChanged: (val) =>
                                    setState(() => _searchQuery = val.trim()),
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  color: SampleA.ink,
                                ),
                                decoration: const InputDecoration(
                                  hintText: 'Tìm theo tên sản phẩm, danh mục',
                                  hintStyle: TextStyle(
                                    fontSize: 13.5,
                                    color: Color(0xFF94A3B8),
                                  ),
                                  border: InputBorder.none,
                                  isDense: true,
                                  contentPadding: EdgeInsets.zero,
                                ),
                              ),
                            ),
                            if (_searchQuery.isNotEmpty)
                              GestureDetector(
                                onTap: () => setState(() => _searchQuery = ''),
                                child: const Icon(
                                  LucideIcons.x,
                                  size: 16,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 12),

                    // ── Category Filter Chips ──
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: _categories.map((category) {
                            final isSelected = _selectedCategory == category;
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _selectedCategory = category);
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? SampleA.primary
                                        : Colors.white,
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: isSelected
                                          ? SampleA.primary
                                          : SampleA.border,
                                    ),
                                  ),
                                  child: Text(
                                    category,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: isSelected
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                      color: isSelected
                                          ? Colors.white
                                          : const Color(0xFF475569),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ),

                    const SizedBox(height: 12),

                    // ── Freeship Notification ──
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          Icon(
                            LucideIcons.check,
                            size: 15,
                            color: Color(0xFF16A34A),
                          ),
                          SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Freeship cho đơn từ 150.000đ',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: Color(0xFF16A34A),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 12),
                  ],
                ),
              ),
              if (_isLoading)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                )
              else if (_loadError != null)
                SliverToBoxAdapter(
                  child: Column(
                    children: [
                      Text(_loadError!, textAlign: TextAlign.center),
                      TextButton(
                        onPressed: _loadProducts,
                        child: const Text('Thử lại'),
                      ),
                    ],
                  ),
                )
              else if (_filteredProducts.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      _products.isEmpty
                          ? 'Cửa hàng chưa có sản phẩm đang bán'
                          : 'Không tìm thấy sản phẩm',
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverList.builder(
                    itemCount: _filteredProducts.length,
                    itemBuilder: (context, index) {
                      final product = _filteredProducts[index];
                      final isSelected = product.id == _selectedProduct?.id;
                      final isGas = _isProductGas(product);

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: GestureDetector(
                          onTap:
                              _isSaving ||
                                  (product.stock != null &&
                                      product.stock!.available == 0)
                              ? null
                              : () {
                                  HapticFeedback.selectionClick();
                                  setState(() {
                                    if (_selectedProduct?.id != product.id) {
                                      _quantity = 1;
                                      _qtyController.text = '1';
                                    }
                                    _selectedProduct = product;
                                  });
                                },
                          child: Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: isSelected
                                    ? SampleA.primary
                                    : SampleA.border,
                                width: isSelected ? 1.6 : 1.0,
                              ),
                            ),
                            child: Row(
                              children: [
                                // Icon Box
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: isGas
                                        ? const Color(0xFFFFF7ED)
                                        : SampleA.pale,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Center(
                                    child: Icon(
                                      isGas
                                          ? LucideIcons.flame
                                          : LucideIcons.droplets,
                                      size: 20,
                                      color: isGas
                                          ? const Color(0xFFEA580C)
                                          : SampleA.primary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 14),

                                // Product Info
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        product.shortName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.bold,
                                          color: SampleA.ink,
                                        ),
                                      ),
                                      Text(
                                        product.stock?.label() ??
                                            'Sẵn sàng đặt hàng',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color:
                                              (product.stock != null &&
                                                      product.stock!.available ==
                                                          0)
                                                  ? const Color(0xFFDC2626)
                                                  : const Color(0xFF64748B),
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        product.priceFormatted,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: isSelected
                                              ? FontWeight.bold
                                              : FontWeight.w500,
                                          color: isSelected
                                              ? SampleA.primary
                                              : const Color(0xFF475569),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),

                                const SizedBox(width: 10),

                                // Radio Check Icon
                                if (isSelected)
                                  Container(
                                    width: 22,
                                    height: 22,
                                    decoration: const BoxDecoration(
                                      color: SampleA.primary,
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Center(
                                      child: Icon(
                                        LucideIcons.check,
                                        size: 14,
                                        color: Colors.white,
                                      ),
                                    ),
                                  )
                                else
                                  Container(
                                    width: 22,
                                    height: 22,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: const Color(0xFFCBD5E1),
                                        width: 1.5,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              SliverToBoxAdapter(
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    14,
                    20,
                    max(20.0, bottomSafeArea + 12),
                  ),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(
                      top: BorderSide(color: SampleA.border, width: 1),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_selectedProduct != null) ...[
                        Row(
                          children: [
                            const Expanded(child: Text('Số lượng')),
                            IconButton(
                              tooltip: 'Giảm số lượng',
                              onPressed: !_isSaving && _quantity > 1
                                  ? () => setState(() {
                                        _quantity--;
                                        _qtyController.text = '$_quantity';
                                      })
                                  : null,
                              icon: const Icon(Icons.remove),
                            ),
                            SizedBox(
                              width: 56,
                              child: TextField(
                                controller: _qtyController,
                                enabled: !_isSaving,
                                keyboardType: TextInputType.number,
                                textAlign: TextAlign.center,
                                decoration: const InputDecoration(
                                  isDense: true,
                                  contentPadding: EdgeInsets.symmetric(
                                    vertical: 8,
                                    horizontal: 4,
                                  ),
                                  border: OutlineInputBorder(),
                                ),
                                onChanged: (val) {
                                  final maxQty =
                                      _selectedProduct?.stock?.available ?? 99;
                                  final parsed = int.tryParse(val.trim());
                                  if (parsed != null) {
                                    final clamped = parsed.clamp(1, maxQty);
                                    setState(() => _quantity = clamped);
                                  }
                                },
                              ),
                            ),
                            IconButton(
                              tooltip: 'Tăng số lượng',
                              onPressed:
                                  !_isSaving &&
                                      _quantity <
                                          (_selectedProduct?.stock?.available ??
                                              99)
                                  ? () => setState(() {
                                        _quantity++;
                                        _qtyController.text = '$_quantity';
                                      })
                                  : null,
                              icon: const Icon(Icons.add),
                            ),
                          ],
                        ),
                        Text(
                          _selectedProduct?.stock?.label(_quantity) ??
                              'Sẵn sàng đặt hàng',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                      TextButton(
                        onPressed: _isSaving || _isLoading
                            ? null
                            : _loadProducts,
                        child: const Text('Kiểm tra lại tồn kho'),
                      ),
                      // Selected Item Summary
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Đã chọn',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _selectedProduct?.shortName ??
                                      'Chọn sản phẩm',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: SampleA.ink,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            _selectedProduct?.priceFormatted ?? '',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: SampleA.primary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      if (_saveError != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            _saveError!,
                            style: const TextStyle(color: Colors.red),
                          ),
                        ),

                      // Save Changes Button
                      GestureDetector(
                        onTap: !_canSave ? null : _handleSave,
                        child: Container(
                          width: double.infinity,
                          constraints: const BoxConstraints(minHeight: 48),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          decoration: BoxDecoration(
                            color: !_canSave
                                ? const Color(0xFF94A3B8)
                                : SampleA.primary,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                LucideIcons.check,
                                color: Colors.white,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  _isSaving ? 'Đang lưu...' : 'Lưu thay đổi',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.bold,
                                  ),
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
            ],
          ),
        ),
      ),
    );
  }
}
