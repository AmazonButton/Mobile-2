class ProductStock {
  final int available;
  final int threshold;
  const ProductStock(this.available, this.threshold);

  static int? _parseInt(dynamic v) =>
      v is int ? v : int.tryParse(v?.toString() ?? '');

  static ProductStock? fromJson(dynamic value) {
    if (value is! Map) return null;
    final onHand =
        _parseInt(value['quantityOnHand']) ??
        _parseInt(value['availableQuantity']) ??
        _parseInt(value['availableStock']) ??
        _parseInt(value['stockQuantity']) ??
        _parseInt(value['stock']);
    if (onHand == null || onHand < 0) {
      return null;
    }
    final reserved =
        _parseInt(value['reservedQuantity'] ?? value['quantityReserved']) ?? 0;
    final safeReserved = reserved < 0 ? 0 : reserved;
    return ProductStock(
      (onHand - safeReserved).clamp(0, onHand),
      _parseInt(value['minStockAlert'] ?? value['lowStockThreshold']) ?? 5,
    );
  }

  /// Resolves stock from either nested `inventory` object or top-level product fields.
  static ProductStock? fromProductJson(Map<String, dynamic> json) {
    return fromJson(json['inventory']) ?? fromJson(json);
  }

  String label([int quantity = 1]) {
    if (available == 0) return 'Hết hàng';
    if (available < quantity) return 'Còn $available, cần $quantity';
    if (available <= threshold) return 'Sắp hết · Còn $available';
    return 'Còn $available sản phẩm';
  }
}
