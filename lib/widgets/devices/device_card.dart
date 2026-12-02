import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../app_motion.dart';

/// Thẻ quản lý thiết bị nhỏ gọn, hiện đại với logo nhỏ và nút xóa tiện lợi.
class DeviceCard extends StatelessWidget {
  final String id, name, room, product, price, badgeText, signal, state;
  final int batteryLevel;
  final String? imageUrl, storeName, inactivityText;
  final bool isOnline, isPaired, canOrder, showOrderButton, selectionMode, selected;
  final VoidCallback? onTap, onSettings, onOrder, onPair, onSelectProduct, onDelete, onToggleSelect;

  const DeviceCard({
    super.key,
    required this.id,
    required this.name,
    required this.room,
    required this.product,
    required this.price,
    required this.batteryLevel,
    this.imageUrl,
    this.storeName,
    this.inactivityText,
    this.badgeText = '20L',
    this.signal = 'Rất tốt',
    this.isOnline = true,
    this.isPaired = true,
    this.canOrder = true,
    this.onTap,
    this.onSettings,
    this.onOrder,
    this.onPair,
    this.onSelectProduct,
    this.onDelete,
    this.onToggleSelect,
    this.state = 'idle',
    this.showOrderButton = false,
    this.selectionMode = false,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final unassigned = product == 'Chưa gán sản phẩm' || product.trim().isEmpty;
    final battery = batteryLevel.clamp(0, 100);
    final isLowBattery = battery <= 20;
    final showLiveTelemetry = isOnline && isPaired;
    final hasInactivityNote =
        isPaired && inactivityText != null && inactivityText!.trim().isNotEmpty;
    final ordering = state == 'ordering';
    final ordered = state == 'ordered';
    final cardTap = selectionMode ? (onToggleSelect ?? onTap) : onTap;

    return TactilePress(
      scaleDown: 0.985,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFFEF2F2) : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected
                ? const Color(0xFFEF4444)
                : const Color(0xFFE2E8F0),
            width: selected ? 1.5 : 1,
          ),
          boxShadow: AppMotion.cardShadow,
        ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: cardTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                if (selectionMode) ...[
                  Icon(
                    selected ? LucideIcons.checkCircle2 : LucideIcons.circle,
                    size: 20,
                    color: selected
                        ? const Color(0xFFEF4444)
                        : const Color(0xFF94A3B8),
                  ),
                  const SizedBox(width: 10),
                ],
                // ── LOGO THUMBNAIL NHỎ GỌN (52x52) ──
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: unassigned
                          ? [const Color(0xFFF1F5F9), const Color(0xFFE2E8F0)]
                          : [const Color(0xFFEFF6FF), const Color(0xFFDBEAFE)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: unassigned ? const Color(0xFFCBD5E1) : const Color(0xFFBFDBFE),
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(13),
                    child: imageUrl != null && imageUrl!.trim().isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: imageUrl!.trim(),
                            fit: BoxFit.cover,
                            memCacheWidth: 140,
                            memCacheHeight: 140,
                            placeholder: (_, _) => Center(
                              child: Icon(
                                unassigned ? LucideIcons.radio : LucideIcons.packageCheck,
                                size: 24,
                                color: unassigned ? const Color(0xFF64748B) : const Color(0xFF0E6BA8),
                              ),
                            ),
                            errorWidget: (_, _, _) => Center(
                              child: Icon(
                                unassigned ? LucideIcons.radio : LucideIcons.packageCheck,
                                size: 24,
                                color: unassigned ? const Color(0xFF64748B) : const Color(0xFF0E6BA8),
                              ),
                            ),
                          )
                        : Center(
                            child: Icon(
                              unassigned ? LucideIcons.radio : LucideIcons.packageCheck,
                              size: 24,
                              color: unassigned ? const Color(0xFF64748B) : const Color(0xFF0E6BA8),
                            ),
                          ),
                  ),
                ),

                const SizedBox(width: 12),

                // ── NỘI DUNG CHI TIẾT NÚT ──
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ),
                          Container(
                            width: 6,
                            height: 6,
                            margin: const EdgeInsets.only(left: 4),
                            decoration: BoxDecoration(
                              color: !showLiveTelemetry
                                  ? (isPaired
                                      ? const Color(0xFFEF4444)
                                      : const Color(0xFF94A3B8))
                                  : hasInactivityNote
                                      ? const Color(0xFFD97706)
                                      : const Color(0xFF10B981),
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      if (unassigned) ...[
                        Wrap(
                          spacing: 6,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const Text(
                              'Chưa gán sản phẩm',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: Color(0xFF64748B),
                              ),
                            ),
                            if (onSelectProduct != null)
                              InkWell(
                                onTap: () {
                                  HapticFeedback.lightImpact();
                                  onSelectProduct?.call();
                                },
                                borderRadius: BorderRadius.circular(6),
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 2,
                                  ),
                                  child: Text(
                                    'Gán món ngay',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF0E6BA8),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ] else ...[
                        Text(
                          product,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF334155),
                          ),
                        ),
                        if (storeName?.isNotEmpty == true) ...[
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              const Icon(
                                LucideIcons.store,
                                size: 12,
                                color: Color(0xFF64748B),
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  storeName!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(
                              !showLiveTelemetry
                                  ? (isPaired
                                      ? LucideIcons.wifiOff
                                      : LucideIcons.bluetoothOff)
                                  : hasInactivityNote
                                      ? LucideIcons.clockAlert
                                      : isLowBattery
                                          ? LucideIcons.batteryLow
                                          : LucideIcons.batteryMedium,
                              size: 13,
                              color: !showLiveTelemetry
                                  ? (isPaired
                                      ? const Color(0xFFDC2626)
                                      : const Color(0xFF94A3B8))
                                  : hasInactivityNote
                                      ? const Color(0xFFD97706)
                                      : isLowBattery
                                          ? const Color(0xFFEF4444)
                                          : const Color(0xFF16A34A),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                !showLiveTelemetry
                                    ? (isPaired
                                        ? (hasInactivityNote
                                            ? inactivityText!
                                            : 'Mất kết nối Wi-Fi')
                                        : 'Chưa ghép nối')
                                    : hasInactivityNote
                                        ? '${inactivityText!} · Pin $battery%'
                                        : 'Pin $battery% · $price',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: !showLiveTelemetry
                                      ? (isPaired
                                          ? const Color(0xFFDC2626)
                                          : const Color(0xFF94A3B8))
                                      : hasInactivityNote
                                          ? const Color(0xFFD97706)
                                          : isLowBattery
                                              ? const Color(0xFFEF4444)
                                              : const Color(0xFF059669),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(width: 6),

                // ── NÚT XÓA BỚT DATA NÚT RỖNG / THÙNG RÁC ──
                if (!selectionMode && onDelete != null)
                  Tooltip(
                    message: 'Gỡ $name',
                    child: InkWell(
                      onTap: () {
                        HapticFeedback.lightImpact();
                        onDelete?.call();
                      },
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 32,
                        height: 32,
                        margin: const EdgeInsets.only(right: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Center(
                          child: Icon(
                            LucideIcons.trash2,
                            size: 15,
                            color: Color(0xFFEF4444),
                          ),
                        ),
                      ),
                    ),
                  ),

                // Mũi tên xem chi tiết
                if (!selectionMode)
                  Tooltip(
                    message: 'Cài đặt $name',
                    child: InkWell(
                      onTap: onSettings ?? onTap,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: const Center(
                          child: Icon(
                            LucideIcons.chevronRight,
                            size: 16,
                            color: Color(0xFF0E6BA8),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            if (!selectionMode && !isPaired && onPair != null) ...[
              const SizedBox(height: 10),
              InkWell(
                onTap: () {
                  HapticFeedback.lightImpact();
                  onPair?.call();
                },
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0F9FF),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: const Color(0xFFBAE6FD),
                    ),
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        LucideIcons.bluetooth,
                        size: 14,
                        color: Color(0xFF0E6BA8),
                      ),
                      SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'Ghép nối',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0E6BA8),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ] else if (!selectionMode &&
                showOrderButton &&
                onOrder != null &&
                showLiveTelemetry &&
                canOrder &&
                !unassigned) ...[
              const SizedBox(height: 10),
              InkWell(
                onTap: ordering
                    ? null
                    : () {
                        HapticFeedback.mediumImpact();
                        onOrder?.call();
                      },
                borderRadius: BorderRadius.circular(10),
                child: AnimatedContainer(
                  width: double.infinity,
                  duration: AppMotion.fastDuration,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: ordered
                        ? const Color(0xFF059669)
                        : const Color(0xFF0E6BA8),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Center(
                    child: ordering
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                Colors.white,
                              ),
                            ),
                          )
                        : Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                ordered
                                    ? LucideIcons.check
                                    : LucideIcons.zap,
                                size: 14,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  ordered ? 'Đã đặt' : 'Đặt nhanh',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ],
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}
