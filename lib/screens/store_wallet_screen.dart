import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shimmer/shimmer.dart';
import 'package:url_launcher/url_launcher.dart';
import '../providers/user_provider.dart';
import '../services/api_client.dart';
import '../services/merchant_api_service.dart';
import '../services/stores_api_service.dart';
import '../widgets/app_motion.dart';
import '../widgets/modals/bank_picker_sheet.dart';
import '../widgets/sample_a.dart';

/// Màn hình Ví doanh thu & Rút tiền dành riêng cho Chủ cửa hàng (STORE_OWNER).
class StoreWalletScreen extends StatefulWidget {
  const StoreWalletScreen({super.key});

  @override
  State<StoreWalletScreen> createState() => _StoreWalletScreenState();
}

class _StoreWalletScreenState extends State<StoreWalletScreen> {
  final _storesApi = StoresApiService();

  static const List<Map<String, String>> _vnBanks = [
    {'bin': '970436', 'name': 'Vietcombank'},
    {'bin': '970407', 'name': 'Techcombank'},
    {'bin': '970422', 'name': 'MB Bank'},
    {'bin': '970415', 'name': 'VietinBank'},
    {'bin': '970418', 'name': 'BIDV'},
    {'bin': '970405', 'name': 'Agribank'},
    {'bin': '970416', 'name': 'ACB'},
    {'bin': '970432', 'name': 'VPBank'},
    {'bin': '970423', 'name': 'TPBank'},
    {'bin': '970403', 'name': 'Sacombank'},
    {'bin': '970437', 'name': 'HDBank'},
    {'bin': '970441', 'name': 'VIB'},
    {'bin': '970443', 'name': 'SHB'},
    {'bin': '970448', 'name': 'OCB'},
    {'bin': '970426', 'name': 'MSB'},
    {'bin': '970431', 'name': 'Eximbank'},
    {'bin': '970440', 'name': 'SeABank'},
    {'bin': '970449', 'name': 'LPBank'},
    {'bin': '970428', 'name': 'Nam A Bank'},
    {'bin': 'CUSTOM', 'name': 'Ngân hàng khác (nhập mã BIN)'},
  ];

  Map<String, dynamic>? _wallet;
  List<Map<String, dynamic>> _transactions = [];
  List<Map<String, dynamic>> _withdrawals = [];
  List<Map<String, dynamic>> _refundObligations = [];
  bool _loading = true;
  bool _syncingWithdrawal = false;
  bool _processingRefund = false;
  bool _bankVerified = false;
  String? _error;
  String? _lastFullBankAccountNumber;

  String? _bankField(String key) {
    final nested = _wallet?['bankAccount'];
    if (nested is Map && nested[key] != null) {
      final v = nested[key].toString().trim();
      if (v.isNotEmpty) return v;
    }
    final top = _wallet?[key]?.toString().trim();
    return (top != null && top.isNotEmpty) ? top : null;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final storeId = context.read<UserProvider?>()?.storeId ?? '';
      final results = await Future.wait([
        _storesApi.getStoreWallet(),
        _storesApi.getStoreTransactions().catchError((_) => <dynamic>[]),
        _storesApi.getStoreWithdrawals().catchError((_) => <Map<String, dynamic>>[]),
        MerchantApiService().listRefundObligations().catchError((_) => <Map<String, dynamic>>[]),
        if (storeId.isNotEmpty)
          MerchantApiService().listStoreBankAccounts(storeId).catchError((_) => <Map<String, dynamic>>[])
        else
          Future.value(<Map<String, dynamic>>[]),
      ]);
      if (!mounted) return;
      final wallet = results[0] is Map
          ? Map<String, dynamic>.from(results[0] as Map)
          : <String, dynamic>{};
      final txList = (results[1] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final wdList = (results[2] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final oblList = (results[3] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final bankAccounts = (results[4] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      final nestedBank = wallet['bankAccount'];
      final bin = (nestedBank is Map ? nestedBank['bankBin'] : wallet['bankBin'])?.toString().trim() ?? '';
      final masked = (nestedBank is Map ? nestedBank['bankAccountNumber'] : wallet['bankAccountNumber'])?.toString().trim() ?? '';
      final isVerified = bankAccounts.any((acc) {
        final accSt = (acc['verificationStatus'] ?? '').toString().toUpperCase();
        if (accSt != 'VERIFIED') return false;
        final accBin = (acc['bankBin'] ?? '').toString().trim();
        return bin.isEmpty || accBin == bin;
      });

      String? restoredNumber = _lastFullBankAccountNumber;
      if ((restoredNumber == null || restoredNumber.isEmpty) && storeId.isNotEmpty && bin.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        final cached = prefs.getString('store_bank_acc_${storeId}_$bin')?.trim();
        if (cached != null && RegExp(r'^[0-9]{6,19}$').hasMatch(cached)) {
          final tail = masked.replaceAll('*', '');
          if (tail.isEmpty || cached.endsWith(tail)) {
            restoredNumber = cached;
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _wallet = wallet;
        _transactions = txList;
        _withdrawals = wdList;
        _refundObligations = oblList;
        _bankVerified = isVerified;
        if (restoredNumber != null && restoredNumber.isNotEmpty) {
          _lastFullBankAccountNumber = restoredNumber;
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException
            ? e.message
            : 'Không thể tải ví doanh thu cửa hàng.';
        _loading = false;
      });
    }
  }

  Future<void> _payoutRefundObligation(
    String id,
    String orderLabel,
    num amount,
  ) async {
    if (_processingRefund) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Xác nhận hoàn tiền đơn hủy?',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        content: Text(
          'Hệ thống sẽ chi trả ${_formatVnd(amount)} cho $orderLabel qua PayOS Payout.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0E6BA8),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Chi hoàn tiền'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _processingRefund = true);
    try {
      await MerchantApiService().payoutRefundObligation(id);
      _snack('Đã gửi yêu cầu hoàn tiền qua PayOS!');
      await _load();
    } catch (e) {
      _snack(
        e is ApiException ? e.message : 'Không thể chi hoàn tiền.',
        error: true,
      );
    } finally {
      if (mounted) setState(() => _processingRefund = false);
    }
  }

  Future<void> _syncRefundObligation(String id) async {
    if (_processingRefund) return;
    setState(() => _processingRefund = true);
    try {
      await MerchantApiService().syncRefundObligation(id);
      _snack('Đã đồng bộ trạng thái hoàn tiền PayOS!');
      await _load();
    } catch (e) {
      _snack(
        e is ApiException ? e.message : 'Đồng bộ hoàn tiền thất bại.',
        error: true,
      );
    } finally {
      if (mounted) setState(() => _processingRefund = false);
    }
  }

  num _numValue(dynamic v) => num.tryParse(v?.toString() ?? '') ?? 0;

  String _formatVnd(num value) {
    final neg = value < 0;
    final str = value.abs().round().toString();
    final buf = StringBuffer();
    for (int i = 0; i < str.length; i++) {
      final pos = str.length - i;
      buf.write(str[i]);
      if (pos > 1 && pos % 3 == 1) buf.write('.');
    }
    return '${neg ? '-' : ''}${buf.toString()} ₫';
  }

  String _formatDate(dynamic raw) {
    final dt = DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
    if (dt == null) return '';
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$h:$min · $d/$m/${dt.year}';
  }

  void _snack(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: error
            ? const Color(0xFFDC2626)
            : const Color(0xFF047857),
        content: Text(message),
      ),
    );
  }

  Future<void> _openBankAccountSheet() async {
    HapticFeedback.lightImpact();
    final storeId = context.read<UserProvider?>()?.storeId ?? '';
    final existingNumber = _lastFullBankAccountNumber ?? (_bankField('bankAccountNumber') ?? '');
    final savedAccNum = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _StoreBankAccountSheet(
        banks: _vnBanks,
        storesApi: _storesApi,
        existingBin: _bankField('bankBin') ?? '',
        existingName: _bankField('bankName') ?? '',
        existingNumber: existingNumber,
        existingHolder: _bankField('bankAccountHolder') ?? '',
      ),
    );
    if (savedAccNum != null && savedAccNum.isNotEmpty) {
      _lastFullBankAccountNumber = savedAccNum;
      _bankVerified = false;
      if (storeId.isNotEmpty) {
        await _load();
        final bin = _bankField('bankBin') ?? '';
        if (bin.isNotEmpty) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('store_bank_acc_${storeId}_$bin', savedAccNum);
        }
      } else {
        _load();
      }
      _snack('Đã lưu tài khoản ngân hàng nhận tiền!');
    }
  }

  Future<void> _syncWithdrawal(String withdrawalId) async {
    if (_syncingWithdrawal) return;
    setState(() => _syncingWithdrawal = true);
    try {
      await _storesApi.syncWithdrawalStatus(withdrawalId);
      _snack('Đã đồng bộ trạng thái chi trả PayOS!');
      await _load();
    } catch (e) {
      _snack(e is ApiException ? e.message : 'Đồng bộ trạng thái thất bại.', error: true);
    } finally {
      if (mounted) setState(() => _syncingWithdrawal = false);
    }
  }

  Future<void> _verifyStoreBankAccount() async {
    final storeId = context.read<UserProvider?>()?.storeId ?? '';
    final bin = _bankField('bankBin') ?? '';
    final name = _bankField('bankName') ?? '';
    final rawNumber = _bankField('bankAccountNumber') ?? '';
    final number =
        (rawNumber.isEmpty || rawNumber.contains('*'))
            ? (_lastFullBankAccountNumber ?? '')
            : rawNumber;
    final holder = _bankField('bankAccountHolder') ?? '';
    if (storeId.isEmpty || bin.isEmpty || number.isEmpty || number.contains('*')) {
      _snack('Vui lòng cập nhật đầy đủ số tài khoản ngân hàng trước khi xác minh.', error: true);
      await _openBankAccountSheet();
      return;
    }
    try {
      final res = await MerchantApiService().createBankVerification(
        storeId: storeId,
        bankBin: bin,
        bankName: name,
        accountNumber: number,
        accountHolder: holder,
      );
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (_) => _StoreBankVerificationSheet(initialSession: res),
      );
      if (mounted) {
        await _load();
      }
    } catch (e) {
      _snack(e is ApiException ? e.message : 'Không khởi tạo được xác minh tài khoản.', error: true);
    }
  }

  Future<void> _openWithdrawSheet() async {
    HapticFeedback.lightImpact();
    final balance = _numValue(_wallet?['balance']);
    final amountCtrl = TextEditingController();
    bool submitting = false;
    String? sheetError;

    bool? ok;
    try {
      ok = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        backgroundColor: Colors.white,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setSheet) => Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              4,
              20,
              MediaQuery.of(ctx).viewInsets.bottom + 24,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Yêu cầu rút tiền doanh thu',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Số dư khả dụng: ${_formatVnd(balance)} · Tối thiểu 50.000 ₫',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF0E6BA8),
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (sheetError != null) ...[
                    Container(
                      padding: const EdgeInsets.all(11),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFFECACA)),
                      ),
                      child: Text(
                        sheetError!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFB91C1C),
                        ),
                      ),
                    ),
                  ],
                  TextField(
                    controller: amountCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Số tiền muốn rút (VNĐ)',
                      hintText: 'VD: 500000',
                      prefixIcon: Icon(LucideIcons.banknote, size: 18),
                    ),
                  ),
                  const SizedBox(height: 18),
                  AButton(
                    label: 'Gửi yêu cầu rút tiền',
                    busy: submitting,
                    onPressed: submitting
                        ? null
                        : () async {
                            final digits = amountCtrl.text.replaceAll(
                              RegExp(r'[^0-9]'),
                              '',
                            );
                            final amount = int.tryParse(digits);
                            if (amount == null || amount < 50000) {
                              setSheet(
                                () => sheetError =
                                    'Số tiền rút tối thiểu là 50.000 ₫ (số nguyên VNĐ).',
                              );
                              return;
                            }
                            if (amount > balance) {
                              setSheet(
                                () => sheetError =
                                    'Số tiền rút vượt quá số dư khả dụng.',
                              );
                              return;
                            }
                            setSheet(() {
                              submitting = true;
                              sheetError = null;
                            });
                            try {
                              await _storesApi.requestWithdrawal(amount);
                              if (ctx.mounted) Navigator.pop(ctx, true);
                            } catch (e) {
                              if (ctx.mounted) {
                                setSheet(() {
                                  submitting = false;
                                  sheetError = e is ApiException
                                      ? e.message
                                      : 'Không thể gửi yêu cầu rút tiền.';
                                });
                              }
                            }
                          },
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    } finally {
      amountCtrl.dispose();
    }
    if (ok == true) {
      _snack('Đã gửi yêu cầu rút tiền! Chờ hệ thống đối soát & chi trả.');
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final storeName = context.watch<UserProvider?>()?.storeName;
    final balance = _numValue(_wallet?['balance']);
    final frozen = _numValue(_wallet?['frozenBalance']);
    final bankName = _bankField('bankName');
    final bankMasked =
        _bankField('bankAccountNumberMasked') ??
        _bankField('bankAccountNumber');
    final allowAmbient = AppMotion.allowAmbient(context);
    final loadingSkeleton = Column(
      children: [
        Container(
          height: 180,
          decoration: BoxDecoration(
            color: const Color(0xFFE2E8F0),
            borderRadius: BorderRadius.circular(24),
          ),
        ),
        const SizedBox(height: 16),
        for (int i = 0; i < 3; i++)
          Container(
            height: 76,
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFE2E8F0),
              borderRadius: BorderRadius.circular(16),
            ),
          ),
      ],
    );

    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FB),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        title: const Text(
          'Ví doanh thu cửa hàng',
          style: TextStyle(fontSize: 17.5, fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            tooltip: 'Làm mới',
            onPressed: _loading ? null : _load,
            icon: const Icon(LucideIcons.refreshCw, size: 19),
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: Color(0xFFE2E8F0)),
        ),
      ),
      body: AContent(
        maxWidth: SampleA.listWidth,
        child: RefreshIndicator(
          onRefresh: _load,
          color: const Color(0xFF0E6BA8),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 32),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              if (_loading)
                allowAmbient
                    ? Shimmer.fromColors(
                        baseColor: const Color(0xFFE2E8F0),
                        highlightColor: Colors.white,
                        child: loadingSkeleton,
                      )
                    : loadingSkeleton
              else if (_error != null)
                ACard(
                  child: Column(
                    children: [
                      const Icon(
                        LucideIcons.wallet,
                        size: 36,
                        color: Color(0xFF94A3B8),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: SampleA.body,
                      ),
                      const SizedBox(height: 14),
                      AButton(label: 'Thử lại', onPressed: _load),
                    ],
                  ),
                )
              else ...[
                // Emerald Revenue Hero Card
                StaggeredReveal(
                  index: 0,
                  child: Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color(0xFF0B5586),
                          Color(0xFF0E6BA8),
                          Color(0xFF1D4ED8),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF0E6BA8).withValues(alpha: 0.24),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const PulsingDot(
                                      color: Color(0xFF7DD3FC),
                                      size: 6,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        storeName?.isNotEmpty == true
                                            ? storeName!
                                            : 'Ví doanh thu đại lý',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Số dư khả dụng',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: Colors.white.withValues(alpha: 0.8),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _formatVnd(balance),
                          style: const TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.6,
                            color: Colors.white,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            const Icon(
                              LucideIcons.lock,
                              size: 13,
                              color: Color(0xFFBAE6FD),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              'Đang đối soát / tạm giữ: ${_formatVnd(frozen)}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFFE0F2FE),
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: TactilePress(
                                scaleDown: 0.96,
                                borderRadius: BorderRadius.circular(13),
                                child: ElevatedButton.icon(
                                  onPressed: _openWithdrawSheet,
                                  icon: const Icon(
                                    LucideIcons.arrowUpRight,
                                    size: 16,
                                  ),
                                  label: const Text(
                                    'Rút tiền',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.white,
                                    foregroundColor: const Color(0xFF0E6BA8),
                                    elevation: 0,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 11,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(13),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TactilePress(
                                scaleDown: 0.96,
                                borderRadius: BorderRadius.circular(13),
                                child: OutlinedButton.icon(
                                  onPressed: _openBankAccountSheet,
                                  icon: const Icon(
                                    LucideIcons.landmark,
                                    size: 15,
                                  ),
                                  label: const Text(
                                    'Ngân hàng',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    side: BorderSide(
                                      color: Colors.white.withValues(
                                        alpha: 0.42,
                                      ),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 11,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(13),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 14),

                // Bank Account Status Banner
                StaggeredReveal(
                  index: 1,
                  child: TactilePress(
                    scaleDown: 0.985,
                    haptic: true,
                    borderRadius: BorderRadius.circular(16),
                    onTap: _openBankAccountSheet,
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                        boxShadow: AppMotion.cardShadow,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: const Color(0xFFE0F2FE),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(
                              LucideIcons.landmark,
                              size: 19,
                              color: Color(0xFF0E6BA8),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  bankName != null && bankName.isNotEmpty
                                      ? '$bankName · ${bankMasked ?? ''}'
                                      : 'Chưa liên kết tài khoản ngân hàng',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                const Text(
                                  'Chạm để thiết lập hoặc cập nhật tài khoản nhận tiền',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            LucideIcons.chevronRight,
                            size: 17,
                            color: Color(0xFF94A3B8),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 10),
                if (_bankVerified)
                  Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFFA7F3D0)),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            LucideIcons.badgeCheck,
                            size: 16,
                            color: Color(0xFF059669),
                          ),
                          SizedBox(width: 6),
                          Text(
                            'Đã xác minh chính chủ',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF065F46),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (bankName != null && bankName.isNotEmpty)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: _verifyStoreBankAccount,
                      icon: const Icon(LucideIcons.badgeCheck, size: 16),
                      label: const Text('Xác minh chính chủ TK (2.000đ)'),
                    ),
                  ),

                if (_withdrawals.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Lịch sử rút tiền',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      Text(
                        '${_withdrawals.length} lệnh',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  for (final w in _withdrawals) ...[
                    Builder(
                      builder: (_) {
                        final wid = (w['withdrawalId'] ?? w['id'] ?? '').toString();
                        final st = (w['status'] ?? 'PENDING').toString().toUpperCase();
                        final amt = _numValue(w['amount']);
                        final when = _formatDate(w['createdAt']);
                        final isDone = st == 'COMPLETED' || st == 'PAID';
                        final isRejected = st == 'REJECTED' || st == 'FAILED';
                        return Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _formatVnd(amt),
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '$st${when.isNotEmpty ? ' · $when' : ''}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: isDone
                                            ? const Color(0xFF059669)
                                            : isRejected
                                            ? const Color(0xFFDC2626)
                                            : const Color(0xFFD97706),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (!isDone && !isRejected && wid.isNotEmpty)
                                OutlinedButton(
                                  onPressed: _syncingWithdrawal
                                      ? null
                                      : () => _syncWithdrawal(wid),
                                  child: const Text('Đồng bộ'),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ],

                if (_refundObligations.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Hoàn tiền đơn hủy',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      Text(
                        '${_refundObligations.length} khoản',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  for (final ob in _refundObligations) ...[
                    Builder(
                      builder: (_) {
                        final oid = (ob['obligationId'] ?? ob['id'] ?? '').toString();
                        final orderCode = (ob['order']?['orderCode'] ?? ob['orderCode'] ?? '').toString();
                        final orderLabel = orderCode.isNotEmpty ? 'Đơn #$orderCode' : 'Nghĩa vụ #$oid';
                        final st = (ob['status'] ?? 'PENDING').toString().toUpperCase();
                        final amt = _numValue(ob['refundAmount'] ?? ob['amount']);
                        final failReason = ob['failureReason']?.toString().trim() ?? '';
                        final isDone = st == 'REFUNDED';
                        final isCancelled = st == 'CANCELLED';
                        final isProcessing = st == 'PROCESSING' || st == 'PENDING_RECONCILIATION';
                        final isFailed = st == 'FAILED';
                        final canPayout = oid.isNotEmpty && !isDone && !isCancelled && !isProcessing;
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
                                      orderLabel,
                                      style: const TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                  ),
                                  Text(
                                    _formatVnd(amt),
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0E6BA8),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Trạng thái: $st',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: isDone
                                      ? const Color(0xFF059669)
                                      : (isFailed || isCancelled)
                                      ? const Color(0xFFDC2626)
                                      : const Color(0xFFD97706),
                                ),
                              ),
                              if (failReason.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  failReason,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Color(0xFFDC2626),
                                  ),
                                ),
                              ],
                              if (!isDone && !isCancelled && oid.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    if (canPayout)
                                      FilledButton(
                                        style: FilledButton.styleFrom(
                                          backgroundColor: const Color(0xFF0E6BA8),
                                        ),
                                        onPressed: _processingRefund
                                            ? null
                                            : () => _payoutRefundObligation(
                                                  oid,
                                                  orderLabel,
                                                  amt,
                                                ),
                                        child: const Text('Chi hoàn tiền'),
                                      ),
                                    OutlinedButton(
                                      onPressed: _processingRefund
                                          ? null
                                          : () => _syncRefundObligation(oid),
                                      child: const Text('Đồng bộ'),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ],

                const SizedBox(height: 16),

                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Lịch sử giao dịch ví',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    Text(
                      '${_transactions.length} giao dịch',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                if (_transactions.isEmpty)
                  const ACard(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Column(
                        children: [
                          Icon(
                            LucideIcons.receipt,
                            size: 32,
                            color: Color(0xFF94A3B8),
                          ),
                          SizedBox(height: 8),
                          Text(
                            'Chưa có biến động số dư nào',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF334155),
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Doanh thu từ các đơn hàng hoàn tất sẽ tự động ghi có tại đây.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  ..._transactions.asMap().entries.map((entry) {
                    final tx = entry.value;
                    final amount = _numValue(tx['amount']);
                    final type = (tx['type'] ?? '').toString().toUpperCase();
                    final isDebit =
                        amount < 0 ||
                        ((type.contains('WITHDRAW') ||
                                type.contains('FEE') ||
                                type.contains('DEBIT') ||
                                type.contains('HOLD')) &&
                            !type.contains('REFUND') &&
                            !type.contains('RELEASE') &&
                            !type.contains('CREDIT'));
                    final isCredit = !isDebit && amount > 0;
                    final desc = (tx['description'] ?? type).toString();
                    final ref = tx['referenceId']?.toString() ?? '';
                    final when = _formatDate(tx['createdAt']);

                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                        boxShadow: AppMotion.cardShadow,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: isCredit
                                  ? const Color(0xFFECFDF5)
                                  : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Icon(
                              isCredit
                                  ? LucideIcons.arrowDownLeft
                                  : LucideIcons.arrowUpRight,
                              size: 18,
                              color: isCredit
                                  ? const Color(0xFF059669)
                                  : const Color(0xFF475569),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  desc,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF0F172A),
                                    height: 1.35,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  [
                                    if (ref.isNotEmpty) ref,
                                    if (when.isNotEmpty) when,
                                  ].join(' · '),
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${isCredit ? '+' : ''}${_formatVnd(amount)}',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: isCredit
                                  ? const Color(0xFF059669)
                                  : const Color(0xFF334155),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _StoreBankAccountSheet extends StatefulWidget {
  final List<Map<String, String>> banks;
  final StoresApiService storesApi;
  final String existingBin;
  final String existingName;
  final String existingNumber;
  final String existingHolder;

  const _StoreBankAccountSheet({
    required this.banks,
    required this.storesApi,
    required this.existingBin,
    required this.existingName,
    required this.existingNumber,
    required this.existingHolder,
  });

  @override
  State<_StoreBankAccountSheet> createState() => _StoreBankAccountSheetState();
}

class _StoreBankAccountSheetState extends State<_StoreBankAccountSheet> {
  late String _selectedBin;
  late final TextEditingController _binCtrl;
  late final TextEditingController _bankCtrl;
  late final TextEditingController _accNumCtrl;
  late final TextEditingController _holderCtrl;
  Timer? _lookupTimer;
  int _lookupSeq = 0;
  bool _lookingUp = false;
  bool _saving = false;
  String? _lookedUpName;
  String? _lookupHint;
  String? _sheetError;

  @override
  void initState() {
    super.initState();
    _selectedBin = widget.banks.any((b) => b['bin'] == widget.existingBin)
        ? widget.existingBin
        : (widget.existingBin.isNotEmpty
            ? 'CUSTOM'
            : widget.banks.first['bin']!);
    final matched = widget.banks.firstWhere(
      (b) => b['bin'] == _selectedBin,
      orElse: () => widget.banks.first,
    );
    _binCtrl = TextEditingController(
      text: _selectedBin == 'CUSTOM' ? widget.existingBin : _selectedBin,
    );
    _bankCtrl = TextEditingController(
      text: widget.existingName.isNotEmpty
          ? widget.existingName
          : (_selectedBin == 'CUSTOM' ? '' : matched['name']!),
    );
    final cleanNumber = RegExp(r'^[0-9]{6,19}$').hasMatch(widget.existingNumber)
        ? widget.existingNumber
        : '';
    _accNumCtrl = TextEditingController(text: cleanNumber);
    _holderCtrl = TextEditingController(text: widget.existingHolder);
  }

  @override
  void dispose() {
    _lookupTimer?.cancel();
    _binCtrl.dispose();
    _bankCtrl.dispose();
    _accNumCtrl.dispose();
    _holderCtrl.dispose();
    super.dispose();
  }

  void _scheduleLookup({bool immediate = false}) {
    _lookupTimer?.cancel();
    final bin = _binCtrl.text.trim();
    final accNum = _accNumCtrl.text.trim();
    if (!RegExp(r'^[0-9]{6}$').hasMatch(bin) ||
        !RegExp(r'^[0-9]{6,19}$').hasMatch(accNum)) {
      if (mounted) {
        setState(() {
          _lookingUp = false;
          _lookedUpName = null;
          _lookupHint = null;
        });
      }
      return;
    }
    if (immediate) {
      _runLookup(bin, accNum);
      return;
    }
    _lookupTimer = Timer(
      const Duration(milliseconds: 700),
      () => _runLookup(bin, accNum),
    );
  }

  Future<void> _runLookup(String bin, String accNum) async {
    final seq = ++_lookupSeq;
    if (mounted) {
      setState(() {
        _lookingUp = true;
        _lookupHint = null;
      });
    }
    try {
      final res = await MerchantApiService().lookupBankAccount(
        bankBin: bin,
        accountNumber: accNum,
      );
      if (!mounted || seq != _lookupSeq) return;
      final name = (res['accountName'] ?? '').toString().trim().toUpperCase();
      if (name.isNotEmpty) {
        _holderCtrl.text = name;
        setState(() {
          _lookingUp = false;
          _lookedUpName = name;
          _lookupHint = null;
          _sheetError = null;
        });
      } else {
        setState(() {
          _lookingUp = false;
          _lookedUpName = null;
          _lookupHint =
              'Không tìm thấy tên chủ tài khoản tự động, vui lòng kiểm tra lại.';
        });
      }
    } catch (e) {
      if (!mounted || seq != _lookupSeq) return;
      setState(() {
        _lookingUp = false;
        _lookedUpName = null;
        _lookupHint = e is ApiException
            ? e.message
            : 'Chưa tự tra cứu được tên, bạn có thể nhập tay tên không dấu.';
      });
    }
  }

  Future<void> _pickBank() async {
    final picked = await showBankPickerSheet(
      context,
      banks: widget.banks,
      selectedBin: _selectedBin,
      title: 'Chọn ngân hàng nhận tiền',
    );
    if (picked == null || !mounted) return;
    final bin = picked['bin'] ?? '';
    setState(() {
      _selectedBin = bin;
      _sheetError = null;
      _lookedUpName = null;
      _lookupHint = null;
      if (bin != 'CUSTOM') {
        _binCtrl.text = bin;
        _bankCtrl.text = picked['name'] ?? '';
      } else {
        _binCtrl.clear();
        _bankCtrl.clear();
      }
    });
    _scheduleLookup();
  }

  Future<void> _save() async {
    final bin = _binCtrl.text.trim();
    final name = _bankCtrl.text.trim();
    final accNum = _accNumCtrl.text.trim();
    final holder = _holderCtrl.text.trim().toUpperCase();
    if (!RegExp(r'^[0-9]{6}$').hasMatch(bin)) {
      setState(() => _sheetError = 'Mã BIN ngân hàng phải gồm đúng 6 chữ số.');
      return;
    }
    if (name.isEmpty) {
      setState(() => _sheetError = 'Vui lòng nhập tên ngân hàng.');
      return;
    }
    if (!RegExp(r'^[0-9]{6,19}$').hasMatch(accNum)) {
      setState(
        () => _sheetError = 'Số tài khoản phải gồm từ 6 đến 19 chữ số.',
      );
      return;
    }
    if (holder.isEmpty) {
      setState(() => _sheetError = 'Vui lòng nhập tên chủ tài khoản.');
      return;
    }
    setState(() {
      _saving = true;
      _sheetError = null;
    });
    try {
      await widget.storesApi.updateBankAccount(
        bankBin: bin,
        bankName: name,
        bankAccountNumber: accNum,
        bankAccountHolder: holder,
      );
      if (mounted) Navigator.pop(context, accNum);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _sheetError = e is ApiException
              ? e.message
              : 'Không thể cập nhật ngân hàng.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Tài khoản ngân hàng nhận tiền',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Chọn ngân hàng và nhập số tài khoản để tự động tra cứu tên chính chủ.',
              style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 14),
            if (_sheetError != null) ...[
              Container(
                padding: const EdgeInsets.all(11),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: Text(
                  _sheetError!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFB91C1C),
                  ),
                ),
              ),
            ],
            BankSelectorField(
              label: 'Ngân hàng (Napas BIN)',
              bankName: _selectedBin == 'CUSTOM'
                  ? 'Ngân hàng khác (nhập mã BIN)'
                  : _bankCtrl.text,
              bankBin: _selectedBin,
              onTap: _saving ? null : _pickBank,
            ),
            if (_selectedBin == 'CUSTOM') ...[
              const SizedBox(height: 12),
              TextField(
                controller: _binCtrl,
                keyboardType: TextInputType.number,
                maxLength: 6,
                onChanged: (_) => _scheduleLookup(),
                decoration: const InputDecoration(
                  labelText: 'Mã BIN ngân hàng (6 chữ số)',
                  counterText: '',
                  prefixIcon: Icon(LucideIcons.hash, size: 18),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _bankCtrl,
                decoration: const InputDecoration(
                  labelText: 'Tên ngân hàng',
                  prefixIcon: Icon(LucideIcons.landmark, size: 18),
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _accNumCtrl,
              keyboardType: TextInputType.number,
              onChanged: (_) => _scheduleLookup(),
              decoration: InputDecoration(
                labelText: 'Số tài khoản (6–19 chữ số)',
                hintText: widget.existingNumber.contains('*')
                    ? 'Nhập lại đầy đủ số tài khoản'
                    : null,
                prefixIcon: const Icon(LucideIcons.creditCard, size: 18),
                suffixIcon: _lookingUp
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : TextButton(
                        onPressed: _saving
                            ? null
                            : () => _scheduleLookup(immediate: true),
                        child: const Text('Tra cứu'),
                      ),
              ),
            ),
            if (_lookingUp) ...[
              const SizedBox(height: 8),
              const Text(
                'Đang tra cứu tên chủ tài khoản qua VietQR...',
                style: TextStyle(fontSize: 12, color: Color(0xFF0E6BA8)),
              ),
            ] else if (_lookedUpName != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFA7F3D0)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      LucideIcons.checkCircle2,
                      size: 16,
                      color: Color(0xFF059669),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Đã đối soát chính chủ: $_lookedUpName',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF065F46),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ] else if (_lookupHint != null) ...[
              const SizedBox(height: 8),
              Text(
                _lookupHint!,
                style: const TextStyle(fontSize: 12, color: Color(0xFFD97706)),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _holderCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Tên chủ tài khoản (không dấu)',
                prefixIcon: Icon(LucideIcons.user, size: 18),
              ),
            ),
            const SizedBox(height: 18),
            AButton(
              label: 'Lưu tài khoản ngân hàng',
              busy: _saving,
              onPressed: _saving ? null : _save,
            ),
          ],
        ),
      ),
    );
  }
}

class _StoreBankVerificationSheet extends StatefulWidget {
  final Map<String, dynamic> initialSession;

  const _StoreBankVerificationSheet({required this.initialSession});

  @override
  State<_StoreBankVerificationSheet> createState() =>
      _StoreBankVerificationSheetState();
}

class _StoreBankVerificationSheetState extends State<_StoreBankVerificationSheet>
    with WidgetsBindingObserver {
  late Map<String, dynamic> _data;
  Timer? _pollTimer;
  int _pollCount = 0;
  bool _checking = false;
  String? _error;

  String get _verificationId =>
      (_data['verificationId'] ?? _data['id'] ?? '').toString().trim();
  String get _status => (_data['status'] ?? 'PENDING').toString().toUpperCase();
  String get _refundStatus =>
      (_data['refundStatus'] ?? 'NONE').toString().toUpperCase();
  bool get _isDone =>
      _status == 'VERIFIED' &&
      (_refundStatus == 'REFUNDED' || _refundStatus == 'NONE');

  @override
  void initState() {
    super.initState();
    _data = Map<String, dynamic>.from(widget.initialSession);
    WidgetsBinding.instance.addObserver(this);
    _startPolling();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkStatus();
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollCount = 0;
    if (_verificationId.isEmpty) return;
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (timer) {
      if (!mounted || ++_pollCount > 72 || _isDone) {
        timer.cancel();
        return;
      }
      _checkStatus();
    });
  }

  Future<void> _checkStatus() async {
    final id = _verificationId;
    if (id.isEmpty || _checking) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final latest = await MerchantApiService().getBankVerificationDetail(id);
      if (!mounted) return;
      setState(() {
        _data = {..._data, ...latest};
        _checking = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _error = e is ApiException
            ? e.message
            : 'Chưa kiểm tra được trạng thái xác minh.';
      });
    }
  }

  String _statusLabel() {
    switch (_status) {
      case 'VERIFIED':
        return 'Đã xác minh chính chủ';
      case 'FAILED':
      case 'REJECTED':
        return 'Xác minh chưa hợp lệ';
      case 'EXPIRED':
        return 'Phiên xác minh đã hết hạn';
      default:
        return 'Đang chờ chuyển 2.000đ';
    }
  }

  String _refundLabel() {
    switch (_refundStatus) {
      case 'REFUNDED':
        return 'Đã tự động hoàn lại 2.000đ';
      case 'PROCESSING_REFUND':
      case 'PENDING_RECONCILIATION':
        return 'Đang tự động hoàn 2.000đ qua PayOS...';
      case 'PENDING_REFUND':
      case 'PENDING_MANUAL_REFUND':
        return 'Đang chờ xử lý hoàn 2.000đ';
      case 'REFUND_FAILED':
        return 'Hoàn 2.000đ chưa thành công';
      default:
        return _status == 'VERIFIED'
            ? 'Đang kích hoạt hoàn lại 2.000đ...'
            : 'Hệ thống sẽ tự động hoàn lại sau khi nhận 2.000đ';
    }
  }

  @override
  Widget build(BuildContext context) {
    final qrUrl = (_data['qrCodeUrl'] ?? '').toString().trim();
    final checkoutUrl =
        (_data['checkoutUrl'] ?? _data['paymentUrl'] ?? '').toString().trim();
    final bankName = (_data['recipientBankName'] ?? '').toString().trim();
    final accNum = (_data['recipientAccountNumber'] ?? '').toString().trim();
    final holder = (_data['recipientAccountHolder'] ?? '').toString().trim();
    final content =
        (_data['transferDescription'] ?? _data['referenceCode'] ?? '')
            .toString()
            .trim();
    final failReason = (_data['failureReason'] ?? '').toString().trim();
    final isVerified = _status == 'VERIFIED';
    final isRefunded = _refundStatus == 'REFUNDED';

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          4,
          20,
          MediaQuery.of(context).viewInsets.bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Xác minh chính chủ (2.000 ₫)',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Bắt buộc chuyển đúng 2.000đ từ tài khoản cần xác minh. Hệ thống sẽ tự động kiểm tra và hoàn lại 2.000đ ngay sau khi đối soát.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.35,
                  color: Color(0xFF475569),
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isVerified
                      ? const Color(0xFFECFDF5)
                      : const Color(0xFFF0F9FF),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isVerified
                        ? const Color(0xFFA7F3D0)
                        : const Color(0xFFBAE6FD),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          isVerified
                              ? LucideIcons.checkCircle2
                              : LucideIcons.clock,
                          size: 17,
                          color: isVerified
                              ? const Color(0xFF059669)
                              : const Color(0xFF0E6BA8),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _statusLabel(),
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: isVerified
                                  ? const Color(0xFF065F46)
                                  : const Color(0xFF0C4A6E),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _refundLabel(),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: isRefunded
                            ? const Color(0xFF059669)
                            : const Color(0xFF0369A1),
                      ),
                    ),
                    if (failReason.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        failReason,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFFDC2626),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (_checking) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(minHeight: 2.5),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFFDC2626),
                  ),
                ),
              ],
              if (!isVerified && qrUrl.isNotEmpty) ...[
                const SizedBox(height: 14),
                Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.network(
                      qrUrl,
                      width: 220,
                      height: 220,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const SizedBox(
                        height: 80,
                        child: Center(
                          child: Text(
                            'Chưa tải được ảnh VietQR, vui lòng mở link PayOS bên dưới.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              if (bankName.isNotEmpty || accNum.isNotEmpty || content.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (bankName.isNotEmpty)
                        Text('Ngân hàng nhận: $bankName',
                            style: const TextStyle(fontSize: 12.5)),
                      if (accNum.isNotEmpty)
                        Text('Số tài khoản: $accNum${holder.isNotEmpty ? ' · $holder' : ''}',
                            style: const TextStyle(fontSize: 12.5)),
                      if (content.isNotEmpty)
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Nội dung CK: $content',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: content));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Đã sao chép nội dung chuyển khoản!'),
                                  ),
                                );
                              },
                              child: const Text('Chép'),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              if (!isVerified && checkoutUrl.isNotEmpty) ...[
                AButton(
                  label: 'Mở trang thanh toán PayOS (2.000đ)',
                  onPressed: () async {
                    final uri = Uri.tryParse(checkoutUrl);
                    if (uri != null && await canLaunchUrl(uri)) {
                      await launchUrl(uri, mode: LaunchMode.externalApplication);
                    }
                  },
                ),
                const SizedBox(height: 10),
              ],
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _checking ? null : _checkStatus,
                      icon: const Icon(LucideIcons.refreshCw, size: 15),
                      label: const Text('Kiểm tra ngay'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Đóng'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
