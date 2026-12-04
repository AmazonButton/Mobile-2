import 'dart:async';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../services/api_client.dart';
import '../../services/system_staff_api_service.dart';
import '../../utils/formatters.dart';
import '../../widgets/sample_a.dart';

/// Màn hình Thu hồi nút thuê cho SYSTEM_STAFF:
/// - GET /rentals/returns (lọc PENDING_RECEIPT / RECEIVED / ALL)
/// - POST /rentals/returns/:returnId/confirm-receipt kèm biên bản kiểm tra ngoại quan
class SystemStaffReturnsScreen extends StatefulWidget {
  const SystemStaffReturnsScreen({super.key});

  @override
  State<SystemStaffReturnsScreen> createState() =>
      _SystemStaffReturnsScreenState();
}

class _SystemStaffReturnsScreenState extends State<SystemStaffReturnsScreen> {
  final _api = SystemStaffApiService();

  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String _status = 'PENDING_RECEIPT';
  String _search = '';
  Timer? _searchDebounce;
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _search = value;
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), _load);
  }

  Future<void> _load() async {
    if (!mounted) return;
    final seq = ++_loadSeq;
    setState(() => _loading = true);
    try {
      final res = await _api.listReturnRequests(
        status: _status,
        search: _search,
        page: 1,
        pageSize: 30,
      );
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _items = res.items;
        _loading = false;
      });
    } catch (e) {
      if (mounted && seq == _loadSeq) {
        setState(() => _loading = false);
        _snack(e is ApiException ? e.message : 'Không tải được phiếu thu hồi.', error: true);
      }
    }
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: error ? const Color(0xFFDC2626) : const Color(0xFF0E6BA8),
        content: Text(msg),
      ),
    );
  }

  Future<void> _confirmReceipt(Map<String, dynamic> row) async {
    final returnId = (row['returnId'] ?? row['id']).toString();
    final noteCtrl = TextEditingController(
      text: 'Ngoại quan bình thường, đã nhận lại thiết bị về kho.',
    );
    String gradeGroup = 'GROUP_A';
    String condition = 'GOOD';
    int deductionPercent = 0;
    final rawDeposit =
        row['depositAmount'] ??
        row['buttonDepositAmount'] ??
        (row['rental'] is Map ? row['rental']['depositAmount'] : null);
    final depositAmt = rawDeposit is num
        ? rawDeposit.toDouble()
        : (double.tryParse('${rawDeposit ?? ''}') ?? 0);
    bool? ok;
    String noteText = '';
    try {
      ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialog) {
            final deductPercent = deductionPercent.clamp(0, 100);
            final refundPercent = 100 - deductPercent;
            final deductAmt = (depositAmt * deductPercent / 100).round();
            final refundAmt = (depositAmt - deductAmt).round().clamp(0, depositAmt.round());
            return AlertDialog(
              title: Text(
                'Kiểm định & thu hồi ${row['deviceId'] ?? row['returnCode']}',
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Phiếu: ${row['returnCode']} • HĐ: ${row['rentalCode'] ?? '#${row['rentalId']}'}',
                      style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Cửa hàng thu hồi: ${row['store']?['name'] ?? row['storeName'] ?? 'Kho hệ thống'}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF0E6BA8),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: gradeGroup,
                      decoration: const InputDecoration(
                        labelText: 'Đánh giá mức độ (Nhóm A / B / C / D)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'GROUP_A',
                          child: Text('Nhóm A · Nguyên vẹn / Lỗi NSX (0%)'),
                        ),
                        DropdownMenuItem(
                          value: 'GROUP_B',
                          child: Text('Nhóm B · Sự cố mạng / Bấm nhầm (0%)'),
                        ),
                        DropdownMenuItem(
                          value: 'GROUP_C',
                          child: Text('Nhóm C · Hư hỏng nhẹ (Khấu trừ 30%)'),
                        ),
                        DropdownMenuItem(
                          value: 'GROUP_D',
                          child: Text('Nhóm D · Hư hỏng nặng / Mất (70–100%)'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v == null) return;
                        setDialog(() {
                          gradeGroup = v;
                          if (v == 'GROUP_A' || v == 'GROUP_B') {
                            condition = 'GOOD';
                            deductionPercent = 0;
                          } else if (v == 'GROUP_C') {
                            condition = 'MINOR_DAMAGE';
                            deductionPercent = 30;
                          } else {
                            condition = 'SEVERE_DAMAGE';
                            deductionPercent = 100;
                          }
                        });
                      },
                    ),
                    if (condition == 'SEVERE_DAMAGE') ...[
                      const SizedBox(height: 10),
                      Text(
                        'Mức khấu trừ cọc: $deductionPercent%',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      Slider(
                        value: deductionPercent.toDouble().clamp(70, 100),
                        min: 70,
                        max: 100,
                        divisions: 6,
                        label: '$deductionPercent%',
                        onChanged: (val) =>
                            setDialog(() => deductionPercent = val.round()),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFA7F3D0)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            depositAmt > 0
                                ? 'Khấu trừ $deductPercent% (-${CurrencyFormatter.format(deductAmt)})'
                                : 'Khấu trừ $deductPercent%',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFFB45309),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            depositAmt > 0
                                ? 'Hoàn khách trực tiếp $refundPercent%: ${CurrencyFormatter.format(refundAmt)}'
                                : 'Hoàn khách trực tiếp $refundPercent%',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF047857),
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Hoàn tiền mặt trực tiếp cho khách khi thu hồi nút. Hệ thống chốt thẳng trạng thái Đã hoàn cọc (REFUNDED).',
                            style: TextStyle(fontSize: 11, color: Color(0xFF065F46)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteCtrl,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Ghi chú kiểm định thiết bị',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Hủy'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Xác nhận thu hồi & hoàn tiền mặt'),
                ),
              ],
            );
          },
        ),
      );
      noteText = noteCtrl.text.trim();
    } finally {
      noteCtrl.dispose();
    }
    if (ok != true) return;
    try {
      final groupLabel = switch (gradeGroup) {
        'GROUP_A' => '[Nhóm A]',
        'GROUP_B' => '[Nhóm B]',
        'GROUP_C' => '[Nhóm C]',
        _ => '[Nhóm D]',
      };
      final finalNote = noteText.startsWith('[Nhóm ')
          ? noteText
          : '$groupLabel $noteText';
      final res = await _api.confirmReturnReceipt(
        returnId,
        condition: condition,
        deductionPercent: deductionPercent,
        inspectionNote: finalNote,
        autoPayout: false,
      );
      _snack(res['message']?.toString() ?? 'Đã thu hồi nút & hoàn tiền mặt trực tiếp!');
      _load();
    } catch (e) {
      _snack(e is ApiException ? e.message : 'Xác nhận thất bại.', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FB),
      body: AContent(
        maxWidth: SampleA.listWidth,
        child: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: [
                Row(
                  children: [
                    if (Navigator.of(context).canPop()) ...[
                      IconButton(
                        tooltip: 'Quay lại',
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(LucideIcons.arrowLeft, size: 20),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 36,
                          minHeight: 36,
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Thu hồi nút thuê', style: SampleA.title),
                          SizedBox(height: 2),
                          Text(
                            'Kiểm tra nút khách trả về kho & xác nhận tiếp nhận',
                            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ),
                    IconButton(onPressed: _load, icon: const Icon(LucideIcons.refreshCw, size: 19)),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        onChanged: _onSearchChanged,
                        decoration: InputDecoration(
                          hintText: 'Tìm mã trả, mã nút...',
                          prefixIcon: const Icon(LucideIcons.search, size: 16),
                          filled: true,
                          fillColor: Colors.white,
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    DropdownButton<String>(
                      value: _status,
                      items: const [
                        DropdownMenuItem(value: 'PENDING_RECEIPT', child: Text('Chờ nhận')),
                        DropdownMenuItem(value: 'RECEIVED', child: Text('Đã nhận')),
                        DropdownMenuItem(value: 'ALL', child: Text('Tất cả')),
                      ],
                      onChanged: (v) {
                        setState(() => _status = v ?? 'PENDING_RECEIPT');
                        _load();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_loading)
                  const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
                else if (_items.isEmpty)
                  const ACard(child: Text('Không có yêu cầu thu hồi nút nào.', textAlign: TextAlign.center))
                else
                  ..._items.map((r) {
                    final st = (r['status'] ?? 'PENDING_RECEIPT').toString();
                    final isPending = st == 'PENDING_RECEIPT' || st == 'PENDING' || st == 'IN_TRANSIT';
                    final refund = r['depositRefund'];
                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${r['deviceId'] ?? '#${r['buttonId']}'} · ${r['returnCode'] ?? ''}',
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: isPending ? const Color(0xFFFFFBEB) : const Color(0xFFECFDF5),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  isPending ? 'Chờ nhận kho' : 'Đã nhận kho',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: isPending ? const Color(0xFFB45309) : const Color(0xFF047857),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Khách: ${r['customerName'] ?? '—'} • HĐ: ${r['rentalCode'] ?? '#${r['rentalId']}'}',
                            style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
                          ),
                          if (refund is Map) ...[
                            const SizedBox(height: 4),
                            Builder(
                              builder: (context) {
                                final refundStatus =
                                    (refund['status'] ?? '').toString().toUpperCase();
                                final refundAmt = num.tryParse(
                                      '${refund['refundAmount'] ?? refund['amount'] ?? 0}',
                                    ) ??
                                    0;
                                final deductAmt = num.tryParse(
                                      '${refund['deductionAmount'] ?? 0}',
                                    ) ??
                                    0;
                                final gross = refundAmt + deductAmt;
                                final deductPct = num.tryParse(
                                      '${refund['deductionPercent'] ?? ''}',
                                    )?.round() ??
                                    (gross > 0
                                        ? (deductAmt * 100 / gross).round()
                                        : 0);
                                final refundPct = num.tryParse(
                                      '${refund['refundPercent'] ?? ''}',
                                    )?.round() ??
                                    (100 - deductPct);
                                final statusText = refundStatus == 'REFUNDED'
                                    ? 'Đã hoàn cọc'
                                    : refundStatus;
                                final condText = switch ((refund['damageCondition'] ??
                                        r['damageCondition'] ??
                                        '')
                                    .toString()
                                    .toUpperCase()) {
                                  'GOOD' => 'Nguyên vẹn',
                                  'MINOR_DAMAGE' => 'Hư hỏng nhẹ',
                                  'SEVERE_DAMAGE' => 'Hư hỏng nặng',
                                  'LOST' || 'MISSING_PARTS' => 'Mất linh kiện',
                                  _ => null,
                                };
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '$statusText: ${CurrencyFormatter.format(refundAmt)} (Hoàn $refundPct% · Khấu trừ $deductPct%)',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: refundStatus == 'REFUNDED'
                                            ? const Color(0xFF047857)
                                            : const Color(0xFF0E6BA8),
                                      ),
                                    ),
                                    if (condText != null)
                                      Text(
                                        'Tình trạng: $condText',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: Color(0xFF475569),
                                        ),
                                      ),
                                  ],
                                );
                              },
                            ),
                          ],
                          if ((r['inspectionNote'] ?? '').toString().isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(r['inspectionNote'].toString(), style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
                          ],
                          if (isPending) ...[
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: () => _confirmReceipt(r),
                                icon: const Icon(LucideIcons.checkCircle2, size: 15),
                                label: const Text('Kiểm tra & Xác nhận nhận nút'),
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                  }),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
