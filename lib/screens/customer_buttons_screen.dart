import 'dart:async';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shimmer/shimmer.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/customer_button_contract.dart';
import '../services/api_client.dart';
import '../services/customer_buttons_api_service.dart';
import '../services/stores_api_service.dart';
import '../utils/formatters.dart';
import '../widgets/app_motion.dart';
import '../widgets/resident_ui.dart';
import '../widgets/smart_order_tour.dart';
import 'device_detail_screen.dart';

num _parseNum(dynamic value, {num fallback = 0}) {
  if (value == null) return fallback;
  if (value is num) return value;
  return num.tryParse(value.toString().trim()) ?? fallback;
}

int _parseInt(dynamic value, {int fallback = 1}) {
  final parsed = _parseNum(value, fallback: fallback);
  return parsed.round();
}

String _formatVnDate(dynamic raw, {bool withTime = false}) {
  DateTime? dt;
  if (raw is DateTime) {
    dt = raw.toLocal();
  } else if (raw is String && raw.trim().isNotEmpty) {
    dt = DateTime.tryParse(raw.trim())?.toLocal();
  }
  if (dt == null) return '—';
  String two(int n) => n < 10 ? '0$n' : '$n';
  final datePart = '${two(dt.day)}/${two(dt.month)}/${dt.year}';
  if (!withTime) return datePart;
  return '${two(dt.hour)}:${two(dt.minute)} · $datePart';
}

class CustomerButtonsScreen extends StatefulWidget {
  final CustomerButtonsApiService? service;
  final StoresApiService? storesService;
  final SmartOrderTour? tour;
  final int initialTab;

  const CustomerButtonsScreen({
    super.key,
    this.service,
    this.storesService,
    this.tour,
    this.initialTab = 1,
  });

  @override
  State<CustomerButtonsScreen> createState() => _CustomerButtonsScreenState();
}

class _CustomerButtonsScreenState extends State<CustomerButtonsScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final _service = widget.service ?? CustomerButtonsApiService();
  late final _storesService = widget.storesService ?? StoresApiService();

  late TabController _tabController;
  Future<List<CustomerButtonContract>>? _contracts;
  Future<List<dynamic>>? _packages;

  final Set<String> _pendingReturns = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final startTab = widget.initialTab.clamp(0, 1);
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: startTab,
    )..addListener(_handleTabChanged);

    if (startTab == 0) {
      _packages = _storesService.getRentalPackages();
      _contracts = _service.getMyButtons();
    } else {
      _contracts = _service.getMyButtons();
    }
  }

  void _ensureTabLoaded(int index) {
    if (!mounted) return;
    if (index == 0 && _packages == null) {
      setState(() {
        _packages = _storesService.getRentalPackages();
      });
    } else if (index == 1 && _contracts == null) {
      setState(() {
        _contracts = _service.getMyButtons();
      });
    }
  }

  void _handleTabChanged() => _ensureTabLoaded(_tabController.index);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tabController.removeListener(_handleTabChanged);
    _tabController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_busy) _reload();
  }

  Future<void> _reload() async {
    final activeIndex = _tabController.index;
    final Future<List<dynamic>>? nextPackages =
        (activeIndex == 0 || _packages != null)
        ? _storesService.getRentalPackages()
        : null;
    final Future<List<CustomerButtonContract>>? nextContracts =
        (activeIndex == 1 || _contracts != null)
        ? _service.getMyButtons()
        : null;

    setState(() {
      if (nextPackages != null) _packages = nextPackages;
      if (nextContracts != null) _contracts = nextContracts;
    });

    final pending = <Future<dynamic>>[?nextPackages, ?nextContracts];
    try {
      await Future.wait(pending);
    } catch (_) {
      /* FutureBuilders own their error states */
    }
  }

  Future<void> _reloadPackagesOnly() async {
    final next = _storesService.getRentalPackages();
    setState(() => _packages = next);
    try {
      await next;
    } catch (_) {}
  }

  Future<void> _reloadContractsOnly() async {
    final next = _service.getMyButtons();
    setState(() => _contracts = next);
    try {
      await next;
    } catch (_) {}
  }

  String? _minUsageLockText(CustomerButtonContract contract) {
    final start = contract.startDate ?? contract.createdAt;
    if (start == null) return null;
    final unlockAt = start.add(const Duration(days: 3));
    final diff = unlockAt.difference(DateTime.now());
    if (diff.isNegative || diff.inMinutes <= 0) return null;
    final days = diff.inDays;
    final hours = diff.inHours % 24;
    if (days > 0) {
      return '$days ngày${hours > 0 ? ' $hours giờ' : ''}';
    }
    return '${diff.inHours > 0 ? diff.inHours : 1} giờ';
  }

  Future<void> _requestReturn(
    CustomerButtonContract contract,
    CustomerContractButton button,
  ) async {
    final key = '${contract.id}:${button.id}';
    if (_busy || _pendingReturns.contains(key)) return;
    final lockRemaining = _minUsageLockText(contract);
    if (lockRemaining != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFFD97706),
          content: Text(
            'Chính sách yêu cầu sử dụng tối thiểu 3 ngày kể từ khi kích hoạt (còn $lockRemaining nữa mới được trả nút).',
          ),
        ),
      );
      return;
    }
    final confirmed = await showResidentConfirmation(
      context,
      title: 'Trả lại nút?',
      message:
          'Gửi yêu cầu trả ${button.name}. Tiền cọc chỉ được hoàn sau khi cửa hàng xác nhận đã nhận lại nút.',
      confirmLabel: 'Gửi yêu cầu',
      cancelLabel: 'Quay lại',
      destructive: true,
    );
    if (!mounted ||
        confirmed != true ||
        _busy ||
        _pendingReturns.contains(key)) {
      return;
    }
    setState(() => _busy = true);
    try {
      await _service.requestReturn(
        contractId: contract.id,
        buttonId: button.id,
      );
      if (!mounted) return;
      setState(() => _pendingReturns.add(key));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Đã gửi yêu cầu. Vui lòng trả nút cho cửa hàng và chờ xác nhận tiếp nhận.',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is ApiException
                  ? error.message
                  : 'Không thể gửi yêu cầu trả nút. Vui lòng tải lại và thử lại.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _buildReturnInspectionSection(
    List<Map<String, dynamic>> returns,
    List<Map<String, dynamic>> refunds,
  ) {
    if (returns.isEmpty && refunds.isEmpty) {
      return const SizedBox.shrink();
    }

    final entries = <Map<String, dynamic>>[];
    if (returns.isNotEmpty) {
      for (var i = 0; i < returns.length; i++) {
        final ret = returns[i];
        final retId = (ret['returnId'] ?? ret['id'])?.toString();
        Map<String, dynamic>? matchedRefund;
        for (final rf in refunds) {
          final rfRetId = rf['returnId']?.toString();
          if (retId != null && rfRetId == retId) {
            matchedRefund = rf;
            break;
          }
        }
        matchedRefund ??= i < refunds.length ? refunds[i] : null;
        entries.add({
          ...?matchedRefund,
          ...ret,
          if (matchedRefund != null) '_refundStatus': matchedRefund['status'],
          if (matchedRefund != null && ret['refundAmount'] == null)
            'refundAmount': matchedRefund['refundAmount'] ?? matchedRefund['amount'],
          if (matchedRefund != null && ret['deductionAmount'] == null)
            'deductionAmount': matchedRefund['deductionAmount'],
          if (matchedRefund != null && ret['deductionPercent'] == null)
            'deductionPercent': matchedRefund['deductionPercent'],
          if (matchedRefund != null && ret['refundPercent'] == null)
            'refundPercent': matchedRefund['refundPercent'],
          if (matchedRefund != null && ret['damageCondition'] == null)
            'damageCondition': matchedRefund['damageCondition'],
        });
      }
    } else {
      for (final rf in refunds) {
        entries.add({
          ...rf,
          '_refundStatus': rf['status'],
        });
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final entry in entries) ...[
          const SizedBox(height: 12),
          Builder(
            builder: (context) {
              final retStatus = (entry['status'] ?? '').toString().toUpperCase();
              final refundStatus =
                  (entry['_refundStatus'] ?? entry['refundStatus'] ?? '')
                      .toString()
                      .toUpperCase();
              final isPending =
                  retStatus == 'PENDING_RECEIPT' && refundStatus != 'REFUNDED';
              final isRefunded =
                  retStatus == 'RECEIVED' ||
                  retStatus == 'REFUNDED' ||
                  refundStatus == 'REFUNDED';
              final statusLabel = isPending
                  ? 'Chờ thu hồi & kiểm tra'
                  : isRefunded
                  ? 'Đã hoàn cọc'
                  : switch (retStatus) {
                      'PENDING_APPROVAL' => 'Chờ duyệt hoàn cọc',
                      'APPROVED' => 'Đã duyệt hoàn cọc',
                      'PROCESSING' => 'Đang hoàn cọc',
                      'REJECTED' => 'Từ chối hoàn cọc',
                      'CANCELLED' => 'Đã hủy',
                      _ => retStatus,
                    };

              final condCode =
                  (entry['damageCondition'] ?? entry['condition'] ?? '')
                      .toString()
                      .toUpperCase();
              final condLabel = switch (condCode) {
                'GOOD' => 'Nguyên vẹn',
                'MINOR_DAMAGE' => 'Hư hỏng nhẹ',
                'SEVERE_DAMAGE' => 'Hư hỏng nặng',
                'LOST' || 'MISSING_PARTS' => 'Mất linh kiện',
                _ => null,
              };

              final refundAmt = _parseNum(
                entry['refundAmount'] ?? entry['amount'],
              );
              final deductAmt = _parseNum(entry['deductionAmount']);
              final rawDeductPct = entry['deductionPercent'];
              final deductPct = rawDeductPct != null
                  ? _parseNum(rawDeductPct).round().clamp(0, 100)
                  : ((refundAmt + deductAmt) > 0
                        ? ((deductAmt * 100) / (refundAmt + deductAmt))
                              .round()
                              .clamp(0, 100)
                        : 0);
              final rawRefundPct = entry['refundPercent'];
              final refundPct = rawRefundPct != null
                  ? _parseNum(rawRefundPct).round().clamp(0, 100)
                  : (100 - deductPct);
              final note = (entry['inspectionNote'] ?? '').toString().trim();

              return Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isPending
                      ? const Color(0xFFFFFBEB)
                      : const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isPending
                        ? const Color(0xFFFDE68A)
                        : const Color(0xFFA7F3D0),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          isPending
                              ? LucideIcons.clock
                              : LucideIcons.checkCircle2,
                          size: 16,
                          color: isPending
                              ? const Color(0xFFB45309)
                              : const Color(0xFF047857),
                        ),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            'Kiểm tra trả nút & Hoàn cọc',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            statusLabel,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: isPending
                                  ? const Color(0xFFB45309)
                                  : const Color(0xFF047857),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (!isPending) ...[
                      const SizedBox(height: 8),
                      if (condLabel != null)
                        Text(
                          'Tình trạng nút sau sử dụng: $condLabel',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                      const SizedBox(height: 3),
                      Text(
                        'Tỷ lệ hư hỏng / khấu trừ: $deductPct% (-${CurrencyFormatter.format(deductAmt)})',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF475569),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Tỷ lệ hoàn tiền cọc: $refundPct%',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF475569),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Expanded(
                            child: Text(
                              'Số tiền cọc được hoàn lại:',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF065F46),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            CurrencyFormatter.format(refundAmt),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF047857),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (note.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Ghi chú kiểm tra của Staff: $note',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontStyle: FontStyle.italic,
                          color: Color(0xFF475569),
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  Future<void> _showRentalDetail(CustomerButtonContract contract) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final detail = await _service.getRentalDetail(contract.id);
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (ctx) {
          final buttons = detail['buttons'] is List ? detail['buttons'] as List : const [];
          final rawStatus = (detail['status'] ?? contract.status).toString().toUpperCase();
          final expiryRaw = detail['effectiveExpiresAt'] ?? detail['endDate'] ?? contract.displayExpiryDate;
          final rentAmount = detail['totalRentAmount'] ?? detail['rentTotal'];
          String formatButtonStatus(String raw) {
            return switch (raw.trim().toUpperCase()) {
              'ACTIVE' => 'Đang hoạt động',
              'PENDING_HANDOVER' => 'Chờ bàn giao',
              'DISABLED' => 'Tạm khóa',
              'RETURN_REQUESTED' => 'Chờ trả nút',
              'RETURNED' => 'Đã hoàn trả',
              'AVAILABLE' || 'IN_WAREHOUSE' => 'Trong kho',
              _ => raw,
            };
          }

          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Chi tiết hợp đồng ${contract.code}',
                            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(LucideIcons.x, size: 18),
                        ),
                      ],
                    ),
                    const Divider(height: 16),
                    Text('Trạng thái: ${rawStatus == contract.status ? contract.statusLabel : rawStatus}'),
                    const SizedBox(height: 4),
                    if (detail['startDate'] != null || contract.startDate != null)
                      Text('Ngày bắt đầu: ${_formatVnDate(detail['startDate'] ?? contract.startDate)}'),
                    if (expiryRaw != null)
                      Text('Hết hạn hiệu lực: ${_formatVnDate(expiryRaw, withTime: true)}'),
                    if (detail['monthlyFee'] != null || contract.monthlyFee != null)
                      Text(
                        'Cước hàng tháng: ${CurrencyFormatter.format(_parseNum(detail['monthlyFee'] ?? contract.monthlyFee))}',
                      ),
                    if (rentAmount != null)
                      Text('Tổng cước gói đã tính: ${CurrencyFormatter.format(_parseNum(rentAmount))}'),
                    Text(
                      'Tiền cọc hoàn 100%: ${CurrencyFormatter.format(_parseNum(detail['depositAmount'], fallback: contract.depositAmount))}',
                      style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                    ),
                    if (buttons.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      const Text('Thiết bị thuộc hợp đồng:', style: TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      for (final b in buttons.whereType<Map>())
                        Text(
                          '• ${b['buttonCode'] ?? b['deviceId'] ?? b['id']} (${formatButtonStatus((b['status'] ?? '').toString())})',
                        ),
                    ],
                    _buildReturnInspectionSection(
                      detail['returns'] is List
                          ? (detail['returns'] as List)
                                .whereType<Map>()
                                .map((e) => Map<String, dynamic>.from(e))
                                .toList()
                          : contract.returns,
                      detail['refunds'] is List
                          ? (detail['refunds'] as List)
                                .whereType<Map>()
                                .map((e) => Map<String, dynamic>.from(e))
                                .toList()
                          : contract.refunds,
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),
          );
        },
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFFDC2626),
            content: Text(e is ApiException ? e.message : 'Không tải được chi tiết hợp đồng.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _extendContract(CustomerButtonContract contract) async {
    if (_busy) return;
    int months = 1;
    final baseExpiry = contract.displayExpiryDate ?? DateTime.now();
    final selected = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final previewExpiry = DateTime(
            baseExpiry.year,
            baseExpiry.month + months,
            baseExpiry.day,
            baseExpiry.hour,
            baseExpiry.minute,
          );
          final estimatedFee = contract.monthlyFee != null
              ? contract.monthlyFee! * months
              : null;
          return AlertDialog(
            title: Text(
              'Gia hạn hợp đồng ${contract.code}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Chọn số tháng muốn gia hạn thêm (1–24 tháng):'),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [1, 3, 6, 12].map((m) {
                    return ChoiceChip(
                      label: Text('$m tháng'),
                      selected: months == m,
                      onSelected: (_) => setLocal(() => months = m),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (contract.displayExpiryDate != null)
                        Text(
                          'Hạn cũ: ${_formatVnDate(contract.displayExpiryDate)}',
                          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                      Text(
                        'Hạn mới dự kiến: ${_formatVnDate(previewExpiry)}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      if (estimatedFee != null && estimatedFee > 0)
                        Text(
                          'Cước dự kiến: ${CurrencyFormatter.format(estimatedFee)}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF2563EB),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Hủy'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, months),
                child: const Text('Gia hạn ngay'),
              ),
            ],
          );
        },
      ),
    );
    if (selected == null || !mounted) return;

    setState(() => _busy = true);
    try {
      final res = await _service.extendRental(
        contractId: contract.id,
        additionalMonths: selected,
      );
      if (!mounted) return;
      final checkoutUrl = res['checkoutUrl']?.toString().trim() ??
          (res['payment'] is Map ? res['payment']['checkoutUrl']?.toString().trim() : null);
      if (checkoutUrl != null && checkoutUrl.isNotEmpty) {
        final uri = Uri.tryParse(checkoutUrl);
        if (uri != null && await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF16A34A),
          content: Text('Đã gửi yêu cầu gia hạn thêm $selected tháng thành công!'),
        ),
      );
      await _reloadContractsOnly();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFFDC2626),
            content: Text(
              e is ApiException ? e.message : 'Không thể gia hạn hợp đồng. Vui lòng thử lại.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmCancelRental(CustomerButtonContract contract) async {
    if (_busy) return;
    final reasonCtrl = TextEditingController();
    final isPaidHandover = contract.status == 'PENDING_HANDOVER';
    final isActiveOrExpired =
        contract.status == 'ACTIVE' || contract.status == 'EXPIRED';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          isActiveOrExpired
              ? 'Hủy hợp đồng & trả nút ${contract.code}?'
              : 'Hủy hợp đồng ${contract.code}?',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isActiveOrExpired
                  ? 'Hợp đồng đang có nút vật lý. Khi hủy, hệ thống sẽ tự động tạo phiếu thu hồi để nhân viên đến nhận lại nút, đánh giá theo Mức A/B/C/D và hoàn tiền mặt trực tiếp.'
                  : isPaidHandover
                  ? 'Hợp đồng chưa bàn giao nút vật lý. Khi hủy, hệ thống sẽ ghi nhận hủy hợp đồng và hoàn cọc 100% trực tiếp.'
                  : 'Hợp đồng đang chờ thanh toán sẽ được hủy và giải phóng phiên thanh toán đang chờ.',
              style: const TextStyle(fontSize: 13, color: Color(0xFF475569), height: 1.4),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                hintText: 'Lý do hủy (tuỳ chọn)...',
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.all(10),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Đóng'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
            child: const Text('Xác nhận hủy'),
          ),
        ],
      ),
    );
    final reason = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await _service.cancelRental(contract.id, reason: reason);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF059669),
          content: Text(
            isPaidHandover
                ? 'Đã hủy hợp đồng và lập phiếu hoàn cọc 100%!'
                : 'Đã hủy hợp đồng ${contract.code}.',
          ),
        ),
      );
      await _reloadContractsOnly();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFFDC2626),
            content: Text(
              e is ApiException ? e.message : 'Không thể hủy hợp đồng. Vui lòng thử lại.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _buildPackagesLoadingPlaceholder(BuildContext context) {
    final skeletonList = ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: 3,
      itemBuilder: (_, _) => Container(
        height: 180,
        margin: const EdgeInsets.only(bottom: 14),
        decoration: BoxDecoration(
          color: const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(20),
        ),
      ),
    );
    if (!AppMotion.allowAmbient(context)) {
      return skeletonList;
    }
    return Shimmer.fromColors(
      baseColor: const Color(0xFFF1F5F9),
      highlightColor: Colors.white,
      child: skeletonList,
    );
  }

  Widget _buildTabError({
    required IconData icon,
    required String title,
    required String detail,
    required VoidCallback onRetry,
    Widget? secondaryAction,
  }) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: const BoxDecoration(
                color: Color(0xFFFEF2F2),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 28, color: const Color(0xFFDC2626)),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0F172A),
              ),
            ),
            if (detail.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                detail,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  color: Color(0xFF64748B),
                ),
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 8,
              children: [
                TextButton(
                  onPressed: onRetry,
                  child: const Text('Thử lại'),
                ),
                ?secondaryAction,
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    widget.tour?.trackRoute(context, TourStep.amount);
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Thuê nút & Tiền cọc',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: Color(0xFF0F172A),
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Làm mới',
            onPressed: _busy ? null : _reload,
            icon: const Icon(
              LucideIcons.refreshCw,
              size: 20,
              color: Color(0xFF2563EB),
            ),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          onTap: _ensureTabLoaded,
          labelColor: const Color(0xFF2563EB),
          unselectedLabelColor: const Color(0xFF64748B),
          indicatorColor: const Color(0xFF2563EB),
          indicatorWeight: 3,
          labelStyle: const TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 14,
          ),
          unselectedLabelStyle: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 14,
          ),
          tabs: const [
            Tab(text: 'Gói thuê nút IoT'),
            Tab(text: 'Hợp đồng của tôi'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        physics: const BouncingScrollPhysics(),
        children: [
          // ── TAB 1: GÓI THUÊ NÚT IOT ──
          FutureBuilder<List<dynamic>>(
            future: _packages,
            builder: (context, snapshot) {
              if (_packages == null ||
                  snapshot.connectionState != ConnectionState.done) {
                return _buildPackagesLoadingPlaceholder(context);
              }

              if (snapshot.hasError) {
                final err = snapshot.error;
                final detail = err is ApiException
                    ? err.message
                    : 'Vui lòng kiểm tra kết nối mạng và thử lại.';
                return _buildTabError(
                  icon: LucideIcons.wifiOff,
                  title: 'Không thể tải danh sách gói thuê nút IoT.',
                  detail: detail,
                  onRetry: _reloadPackagesOnly,
                );
              }

              final packages = (snapshot.data ?? [])
                  .whereType<Map>()
                  .map((p) => Map<String, dynamic>.from(p))
                  .toList();

              if (packages.isEmpty) {
                return Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: const BoxDecoration(
                            color: Color(0xFFEFF6FF),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            LucideIcons.cpu,
                            size: 36,
                            color: Color(0xFF2563EB),
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Chưa có gói thuê nút khả dụng',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Hệ thống đang cập nhật các gói nút bấm IoT mới.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Color(0xFF64748B),
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: _reloadPackagesOnly,
                          child: const Text('Tải lại'),
                        ),
                      ],
                    ),
                  ),
                );
              }

              return RefreshIndicator(
                onRefresh: _reloadPackagesOnly,
                color: const Color(0xFF2563EB),
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
                  padding: const EdgeInsets.all(16),
                  itemCount: packages.length + 1,
                  itemBuilder: (context, rawIndex) {
                    if (rawIndex == 0) {
                      return Container(
                        margin: const EdgeInsets.only(bottom: 14),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFFDBEAFE)),
                        ),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final cardW =
                                ((constraints.maxWidth - 16) / 3).floorToDouble();
                            return Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                SizedBox(
                                  width: cardW,
                                  child: _benefitMini(
                                    LucideIcons.shieldCheck,
                                    'Hỗ trợ kỹ thuật',
                                    'Kiểm định thu hồi minh bạch',
                                  ),
                                ),
                                SizedBox(
                                  width: cardW,
                                  child: _benefitMini(
                                    LucideIcons.truck,
                                    'Giao & cài miễn phí',
                                    'Nhận nút tại nhà',
                                  ),
                                ),
                                SizedBox(
                                  width: cardW,
                                  child: _benefitMini(
                                    LucideIcons.refreshCw,
                                    'Hoàn cọc 100%',
                                    'Chuyển khoản nhanh',
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      );
                    }
                    final index = rawIndex - 1;
                    final pkg = packages[index];
                    final name =
                        (pkg['packageName'] ??
                                pkg['name'] ??
                                'Gói nút thông minh')
                            .toString();
                    final rawDesc = pkg['description']?.toString().trim();
                    final desc = (rawDesc != null && rawDesc.isNotEmpty)
                        ? rawDesc
                        : 'Trải nghiệm đặt hàng một chạm ngay tại nhà';
                    final price = _parseNum(
                      pkg['monthlyPrice'] ??
                          pkg['monthlyFee'] ??
                          pkg['price'] ??
                          pkg['rentalPrice'],
                    );
                    final deposit = _parseNum(
                      pkg['depositFee'] ?? pkg['depositAmount'],
                    );
                    final count = _parseInt(
                      pkg['buttonQuantity'] ?? pkg['numberOfButtons'],
                      fallback: 1,
                    );
                    final packageCode =
                        pkg['packageCode']?.toString().trim() ?? '';

                    return StaggeredReveal(
                      index: index,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.03),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                runAlignment: WrapAlignment.center,
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFEFF6FF),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          LucideIcons.radio,
                                          size: 12,
                                          color: Color(0xFF2563EB),
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          '$count Nút bấm IoT',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF2563EB),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFECFDF5),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: const Text(
                                      'Bảo hành trọn đời',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF059669),
                                      ),
                                    ),
                                  ),
                                  if (count == 2)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFEF3C7),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Text(
                                        'Khuyên dùng',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFFB45309),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Text(
                                name,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              if (packageCode.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  'Mã gói: $packageCode',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF94A3B8),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 6),
                              Text(
                                desc,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                              const SizedBox(height: 16),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: const Color(0xFFE2E8F0),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.baseline,
                                      textBaseline: TextBaseline.alphabetic,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            CurrencyFormatter.format(
                                              deposit > 0
                                                  ? deposit
                                                  : 200000 * count,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 20,
                                              fontWeight: FontWeight.w800,
                                              color: Color(0xFF0E6BA8),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          'cọc ($count nút)',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFF64748B),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const Divider(
                                      height: 16,
                                      color: Color(0xFFE2E8F0),
                                    ),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            price > 0
                                                ? 'Cước thuê tháng:'
                                                : 'Hoàn cọc 100% khi trả nút',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Color(0xFF64748B),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          price > 0
                                              ? '${CurrencyFormatter.format(price)}/tháng'
                                              : '200.000đ / nút',
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF059669),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 14),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF0F9FF),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: const Color(0xFFBAE6FD),
                                  ),
                                ),
                                child: const Text(
                                  'Đến trực tiếp cửa hàng gần bạn để tạo hợp đồng thuê nút & nộp cọc tiền mặt.',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF0369A1),
                                    height: 1.4,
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
              );
            },
          ),

          // ── TAB 2: HỢP ĐỒNG CỦA TÔI & TIỀN CỌC ──
          FutureBuilder<List<CustomerButtonContract>>(
            future: _contracts,
            builder: (context, snapshot) {
              if (_contracts == null ||
                  snapshot.connectionState != ConnectionState.done) {
                return const Center(
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      Color(0xFF2563EB),
                    ),
                  ),
                );
              }
              if (snapshot.hasError) {
                final error = snapshot.error;
                final isForbidden =
                    error is ApiException && error.statusCode == 403;
                final isUnauthorized =
                    error is ApiException && error.statusCode == 401;
                final title = isForbidden
                    ? 'Tài khoản hiện tại chưa có hồ sơ khách hàng.'
                    : isUnauthorized
                    ? 'Phiên đăng nhập đã hết hạn.'
                    : 'Không thể tải thông tin nút và tiền cọc.';
                final detail = error is ApiException
                    ? error.message
                    : 'Vui lòng kiểm tra kết nối mạng và thử lại.';
                return _buildTabError(
                  icon: isForbidden
                      ? LucideIcons.userX
                      : LucideIcons.alertCircle,
                  title: title,
                  detail: detail,
                  onRetry: _reloadContractsOnly,
                  secondaryAction: OutlinedButton(
                    onPressed: () => _tabController.animateTo(0),
                    child: const Text('Xem gói thuê nút'),
                  ),
                );
              }
              final contracts = snapshot.data ?? [];
              return RefreshIndicator(
                onRefresh: _reloadContractsOnly,
                color: const Color(0xFF2563EB),
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
                  padding: const EdgeInsets.all(16),
                  children: [
                    const ResidentNotice(
                      'Theo dõi nút và tiền cọc của bạn. Cửa hàng xác nhận nhận lại nút trước khi xử lý hoàn cọc.',
                    ),
                    if (contracts.isEmpty)
                      ResidentPanel(
                        child: Column(
                          children: [
                            const Text('Bạn chưa có hợp đồng thuê nút nào.'),
                            const SizedBox(height: 10),
                            ElevatedButton.icon(
                              onPressed: () => _tabController.animateTo(0),
                              icon: const Icon(LucideIcons.plus, size: 16),
                              label: const Text('Xem các gói thuê nút ngay'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF2563EB),
                                foregroundColor: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    for (final contract in contracts)
                      ResidentPanel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                Text(
                                  'Hồ sơ ${contract.code}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                ResidentBadge(
                                  contract.statusLabel,
                                  success: contract.status == 'RETURNED',
                                  waiting:
                                      (contract.canOrder == false &&
                                          contract.status != 'RETURNED') ||
                                      contract.status == 'PENDING_PAYMENT' ||
                                      contract.status == 'PENDING_HANDOVER' ||
                                      contract.status == 'RETURN_REQUESTED',
                                ),
                              ],
                            ),
                            if (contract.packageName != null) ...[
                              const SizedBox(height: 6),
                              Text(
                                contract.packageName!,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                            ],
                            if (contract.startDate != null ||
                                contract.displayExpiryDate != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Hiệu lực: ${_formatVnDate(contract.startDate)} → ${_formatVnDate(contract.displayExpiryDate)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: Color(0xFF475569),
                                ),
                              ),
                            ],
                            for (final button in contract.buttons) ...[
                              const SizedBox(height: 12),
                              Builder(
                                builder: (context) {
                                  final isPendingReturn =
                                      _pendingReturns.contains(
                                        '${contract.id}:${button.id}',
                                      ) ||
                                      contract.pendingReturnButtonIds.contains(
                                        button.id,
                                      );
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      ListTile(
                                        contentPadding: EdgeInsets.zero,
                                        leading: const ResidentIcon(
                                          Icons.smart_button_outlined,
                                        ),
                                        title: Text(
                                          button.name,
                                          style: const TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        subtitle: isPendingReturn
                                            ? const Text(
                                                'Đã gửi yêu cầu — chờ cửa hàng nhận lại',
                                              )
                                            : null,
                                      ),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: [
                                          if (contract.status == 'ACTIVE')
                                            FilledButton.icon(
                                              onPressed: () =>
                                                  Navigator.of(context).push(
                                                MaterialPageRoute<void>(
                                                  builder: (_) =>
                                                      DeviceDetailScreen(
                                                    deviceId: button.id,
                                                    deviceName: button.name,
                                                  ),
                                                ),
                                              ),
                                              icon: const Icon(
                                                LucideIcons.grid3x3,
                                                size: 15,
                                              ),
                                              label: const Text('Cấu hình 9 phím'),
                                            ),
                                          if (contract.canRequestReturn) ...[
                                            Builder(
                                              builder: (context) {
                                                final lockRemaining =
                                                    _minUsageLockText(contract);
                                                return OutlinedButton(
                                                  onPressed: _busy ||
                                                          isPendingReturn ||
                                                          lockRemaining != null
                                                      ? null
                                                      : () => _requestReturn(
                                                          contract,
                                                          button,
                                                        ),
                                                  child: Text(
                                                    lockRemaining != null
                                                        ? 'Trả nút sau $lockRemaining'
                                                        : 'Yêu cầu trả nút',
                                                  ),
                                                );
                                              },
                                            ),
                                            const Padding(
                                              padding: EdgeInsets.only(top: 4),
                                              child: Text(
                                                'Dùng tối thiểu 3 ngày · Bảo hành 1 năm',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: Color(0xFF0E6BA8),
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ],
                            const Divider(height: 24),
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              spacing: 12,
                              runSpacing: 8,
                              children: [
                                const Text('Tiền cọc theo hồ sơ'),
                                Text(
                                  CurrencyFormatter.format(
                                    contract.depositAmount,
                                  ),
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF2563EB),
                                  ),
                                ),
                              ],
                            ),
                            if (contract.status == 'PENDING_HANDOVER' &&
                                contract.buttons.isEmpty) ...[
                              const SizedBox(height: 12),
                              const ResidentNotice(
                                'Đã tiếp nhận tiền cọc. Cửa hàng đang chuẩn bị và bàn giao nút bấm IoT cho bạn.',
                              ),
                            ],
                            if (contract.canOrder == false &&
                                contract.status == 'ACTIVE') ...[
                              const SizedBox(height: 12),
                              const ResidentNotice(
                                'Nút đang tạm ngừng sử dụng. Vui lòng liên hệ cửa hàng.',
                              ),
                            ],
                            if (contract.status == 'RETURNED' &&
                                contract.returns.isEmpty &&
                                contract.refunds.isEmpty) ...[
                              const SizedBox(height: 12),
                              const ResidentNotice(
                                'Cửa hàng đã thu hồi nút và hoàn tiền cọc trực tiếp.',
                              ),
                            ],
                            _buildReturnInspectionSection(
                              contract.returns,
                              contract.refunds,
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: _busy
                                        ? null
                                        : () => _showRentalDetail(contract),
                                    icon: const Icon(LucideIcons.fileText, size: 15),
                                    label: const Text(
                                      'Chi tiết',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(vertical: 11),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                  ),
                                ),
                                if (contract.canCancelBeforeHandover) ...[
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: _busy
                                          ? null
                                          : () => _confirmCancelRental(contract),
                                      icon: const Icon(
                                        LucideIcons.xCircle,
                                        size: 15,
                                        color: Color(0xFFDC2626),
                                      ),
                                      label: const Text(
                                        'Hủy hợp đồng',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(color: Color(0xFFDC2626)),
                                      ),
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(vertical: 11),
                                        side: const BorderSide(color: Color(0xFFFECACA)),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _benefitMini(IconData icon, String title, String subtitle) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: const Color(0xFF2563EB)),
          const SizedBox(height: 5),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10,
              color: Color(0xFF64748B),
            ),
          ),
        ],
      ),
    );
  }
}
