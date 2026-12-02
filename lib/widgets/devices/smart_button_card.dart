import 'package:cached_network_image/cached_network_image.dart';
import '../app_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Thẻ Nút Thông Minh nhỏ gọn, hiện đại với Logo sản phẩm nhỏ tinh tế chuẩn Grab Blue.
class SmartButtonCard extends StatelessWidget {
  final String id;
  final String name;
  final String? room;
  final String? storeName;
  final String product;
  final String price;
  final int battery;
  final String? imageUrl;
  final String badgeText;
  final String state; // 'idle', 'ordering', 'ordered'
  final bool isOnline;
  final bool isPaired;
  final bool canOrder;
  final VoidCallback? onOrder;
  final VoidCallback? onSettings;

  const SmartButtonCard({
    super.key,
    required this.id,
    required this.name,
    this.room,
    this.storeName,
    required this.product,
    required this.price,
    required this.battery,
    this.imageUrl,
    this.badgeText = '20L',
    this.state = 'idle',
    this.isOnline = true,
    this.isPaired = true,
    this.canOrder = true,
    this.onOrder,
    this.onSettings,
  });

  String _formatPrice(String raw) {
    final clean = raw.replaceAll(RegExp(r'[^0-9]'), '');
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
    return raw.isNotEmpty ? raw : '0 ₫';
  }

  @override
  Widget build(BuildContext context) {
    final ordering = state == 'ordering';
    final ordered = state == 'ordered';
    final url = imageUrl?.trim();
    final displayPrice = _formatPrice(price);
    final clampedBattery = battery.clamp(0, 100);
    final isLowBattery = clampedBattery <= 20;
    final pairedOnline = isPaired && isOnline;
    final orderReady = pairedOnline && canOrder;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: pairedOnline ? const Color(0xFFE2E8F0) : const Color(0xFFE2E8F0),
        ),
        boxShadow: AppMotion.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // ── HÀNG ĐẦU: Tên nút & Nút cài đặt ──
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                  decoration: BoxDecoration(
                    color: pairedOnline
                        ? const Color(0xFFEFF6FF)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: pairedOnline
                          ? const Color(0xFFDBEAFE)
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: pairedOnline
                              ? const Color(0xFF10B981)
                              : const Color(0xFF94A3B8),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: pairedOnline
                                ? const Color(0xFF1E40AF)
                                : const Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: 'Cài đặt thiết bị',
                child: TactilePress(
                  scaleDown: 0.9,
                  borderRadius: BorderRadius.circular(8),
                  onTap: () {
                    HapticFeedback.lightImpact();
                    onSettings?.call();
                  },
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: const Icon(
                      LucideIcons.slidersHorizontal,
                      size: 15,
                      color: Color(0xFF0E6BA8),
                    ),
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 10),

          // ── HÀNG GIỮA: Logo nhỏ + Tên món sản phẩm ──
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Logo sản phẩm nhỏ gọn (50x50) bo góc đẹp mắt
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFEFF6FF), Color(0xFFDBEAFE)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFBFDBFE)),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(13),
                  child: url != null && url.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: url,
                          fit: BoxFit.cover,
                          memCacheWidth: 140,
                          memCacheHeight: 140,
                          placeholder: (_, _) => const Center(
                            child: Icon(
                              LucideIcons.packageCheck,
                              size: 24,
                              color: Color(0xFF2563EB),
                            ),
                          ),
                          errorWidget: (_, _, _) => const Center(
                            child: Icon(
                              LucideIcons.packageCheck,
                              size: 24,
                              color: Color(0xFF2563EB),
                            ),
                          ),
                        )
                      : const Center(
                          child: Icon(
                            LucideIcons.packageCheck,
                            size: 24,
                            color: Color(0xFF2563EB),
                          ),
                        ),
                ),
              ),

              const SizedBox(width: 10),

              // Tên sản phẩm & Cửa hàng
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      storeName?.trim().isNotEmpty == true
                          ? storeName!
                          : 'Đại lý Nước & Gas Gia Định',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 10),

          // ── GIÁ TIỀN & THÔNG SỐ PIN (Chỉ sáng xanh và hiện % pin khi đã ghép nối & online) ──
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Flexible(
                child: Text(
                  displayPrice,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w900,
                    color: pairedOnline
                        ? const Color(0xFF2563EB)
                        : const Color(0xFF64748B),
                    letterSpacing: -0.3,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      !pairedOnline
                          ? (isPaired ? LucideIcons.wifiOff : LucideIcons.bluetoothOff)
                          : isLowBattery
                              ? LucideIcons.batteryLow
                              : LucideIcons.batteryMedium,
                      size: 13,
                      color: !pairedOnline
                          ? const Color(0xFF94A3B8)
                          : isLowBattery
                              ? const Color(0xFFEF4444)
                              : const Color(0xFF16A34A),
                    ),
                    const SizedBox(width: 3),
                    Flexible(
                      child: Text(
                        !pairedOnline
                            ? (isPaired ? 'Offline' : 'Chưa pair')
                            : '$clampedBattery%',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: !pairedOnline
                              ? const Color(0xFF94A3B8)
                              : isLowBattery
                                  ? const Color(0xFFEF4444)
                                  : const Color(0xFF059669),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 5),

          // Mini progress bar pin
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: pairedOnline ? clampedBattery / 100 : 0,
              minHeight: 4,
              backgroundColor: const Color(0xFFF1F5F9),
              color: !pairedOnline
                  ? const Color(0xFFCBD5E1)
                  : isLowBattery
                      ? const Color(0xFFEF4444)
                      : const Color(0xFF10B981),
            ),
          ),

          const SizedBox(height: 10),

          // ── NÚT BẤM ĐẶT HÀNG: CHỈ SẴN SÀNG KHI ĐÃ GHÉP NỐI & ONLINE ──
          TactilePress(
            scaleDown: 0.96,
            borderRadius: BorderRadius.circular(12),
            onTap: ordering
                ? null
                : () {
                    HapticFeedback.mediumImpact();
                    if (!pairedOnline) {
                      onSettings?.call();
                    } else {
                      onOrder?.call();
                    }
                  },
            child: AnimatedContainer(
              duration: AppMotion.uiDuration,
              curve: AppMotion.easeOut,
              height: 40,
              decoration: BoxDecoration(
                color: !pairedOnline
                    ? const Color(0xFFF1F5F9)
                    : !canOrder
                        ? const Color(0xFFFEF3C7)
                        : ordered
                            ? const Color(0xFF059669)
                            : ordering
                                ? const Color(0xFF0E6BA8).withValues(alpha: 0.72)
                                : const Color(0xFF0E6BA8),
                borderRadius: BorderRadius.circular(12),
                border: !pairedOnline
                    ? Border.all(color: const Color(0xFFE2E8F0))
                    : !canOrder
                        ? Border.all(color: const Color(0xFFFDE68A))
                        : null,
                boxShadow: (ordering || !orderReady)
                    ? const []
                    : [
                        BoxShadow(
                          color: (ordered
                                  ? const Color(0xFF059669)
                                  : const Color(0xFF0E6BA8))
                              .withValues(alpha: 0.24),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
              ),
              child: Center(
                child: AnimatedSwitcher(
                  duration: AppMotion.fastDuration,
                  switchInCurve: AppMotion.easeOut,
                  switchOutCurve: AppMotion.easeOut,
                  child: ordering
                      ? const SizedBox(
                          key: ValueKey('ordering'),
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              Colors.white,
                            ),
                          ),
                        )
                      : Row(
                          key: ValueKey(
                            !pairedOnline
                                ? 'unpaired'
                                : !canOrder
                                    ? 'locked'
                                    : ordered
                                        ? 'ordered'
                                        : 'idle',
                          ),
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              !pairedOnline
                                  ? LucideIcons.slidersHorizontal
                                  : !canOrder
                                      ? LucideIcons.lock
                                      : ordered
                                          ? LucideIcons.checkCircle2
                                          : LucideIcons.zap,
                              size: 14,
                              color: !pairedOnline
                                  ? const Color(0xFF64748B)
                                  : !canOrder
                                      ? const Color(0xFFB45309)
                                      : Colors.white,
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                !isPaired
                                    ? 'Chưa pair'
                                    : !isOnline
                                        ? 'Offline'
                                        : !canOrder
                                            ? 'Tạm khóa'
                                            : ordered
                                                ? 'Đã đặt'
                                                : 'Đặt 1 chạm',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: !pairedOnline
                                      ? const Color(0xFF64748B)
                                      : !canOrder
                                          ? const Color(0xFFB45309)
                                          : Colors.white,
                                ),
                              ),
                            ),
                          ],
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
