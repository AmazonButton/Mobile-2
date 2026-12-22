import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import '../providers/user_provider.dart';
import '../services/api_client.dart';
import '../services/api_config.dart';
import '../utils/formatters.dart';
import '../widgets/sample_a.dart';

/// Màn hình Dòng tiền & Đối soát theo vai trò:
/// - CUSTOMER: /customers/me/analytics/cashflow + /transactions
/// - STORE_OWNER: /analytics/cashflow + /{ledger,withdrawals,store-cash}
/// - ADMIN / SYSTEM_ADMIN / SUPER_ADMIN: /admin/analytics/cashflow + /reconciliation
class CashflowScreen extends StatefulWidget {
  const CashflowScreen({super.key});

  @override
  State<CashflowScreen> createState() => _CashflowScreenState();
}

class _CashflowScreenState extends State<CashflowScreen> {
  final _client = ApiClient();

  int _days = 30;
  String _groupBy = 'day';
  int _tabIndex = 0; // 0 = Tổng quan, 1 = Chi tiết / Đối soát
  String _detailType = '';
  bool _loading = true;
  String? _error;

  Map<String, dynamic> _summary = {};
  List<Map<String, dynamic>> _rows = [];
  int _page = 1;
  int _totalPages = 1;

  static const Map<String, String> _fieldLabels = {
    'realCashInflow': 'Tiền thực nhận',
    'realCashOutflow': 'Tiền thực chi',
    'internalLedgerMovements': 'Biến động nội bộ ví',
    'platformRevenue': 'Doanh thu nền tảng',
    'storeCashCollected': 'COD & thu hộ tại shop',
    'grossOrders': 'Tổng giá trị đơn',
    'realizedRevenue': 'Doanh thu thực nhận',
    'websiteRevenue': 'Doanh thu Website',
    'iotButtonRevenue': 'Doanh thu Nút IoT',
    'totalSpent': 'Tổng chi tiêu',
    'ordersPaid': 'Đã thanh toán đơn',
    'rentalDeposits': 'Tiền cọc thuê nút',
    'refundsReceived': 'Tiền hoàn đã nhận',
    'netOutflow': 'Chi ròng',
    'totalOrders': 'Tổng số đơn',
    'totalAmount': 'Tổng tiền',
    'amount': 'Số tiền',
    'walletBalance': 'Số dư ví',
    'pendingWithdrawals': 'Chờ rút tiền',
    'completedWithdrawals': 'Đã rút thành công',
    'commissionAmount': 'Hoa hồng sàn',
    'codCollected': 'COD đã thu',
    'payosCollected': 'PayOS đã thu',
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final user = context.read<UserProvider?>();
      setState(() {
        _detailType = (user?.isAdmin ?? false)
            ? 'orders'
            : (user?.isStoreOwner ?? false)
                ? 'ledger'
                : 'transactions';
      });
      _load();
    });
  }

  String _fmtDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final user = context.read<UserProvider?>();
    final isAdmin = user?.isAdmin ?? false;
    final isStore = user?.isStoreOwner ?? false;

    final now = DateTime.now();
    final from = now.subtract(Duration(days: _days - 1));
    final query = <String, dynamic>{
      'fromDate': _fmtDate(from),
      'toDate': _fmtDate(now),
      'groupBy': _groupBy,
      if (forceRefresh) 'refresh': 'true',
    };

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      if (_tabIndex == 0) {
        final path = isAdmin
            ? ApiConfig.adminAnalyticsCashflow
            : isStore
                ? ApiConfig.analyticsCashflow
                : ApiConfig.customerCashflow;
        final res = await _client.get(path, queryParams: query);
        final data = res['data'];
        if (!mounted) return;
        setState(() {
          _summary = data is Map ? Map<String, dynamic>.from(data) : {};
          _loading = false;
        });
      } else {
        final String path;
        final detailQuery = <String, dynamic>{
          ...query,
          'page': _page,
          'pageSize': 20,
        };
        if (isAdmin) {
          path = ApiConfig.adminAnalyticsReconciliation;
          detailQuery['type'] = _detailType.isEmpty ? 'orders' : _detailType;
        } else if (isStore) {
          final t = _detailType.isEmpty ? 'ledger' : _detailType;
          path = t == 'withdrawals'
              ? ApiConfig.analyticsCashflowWithdrawals
              : t == 'store-cash'
                  ? ApiConfig.analyticsCashflowStoreCash
                  : ApiConfig.analyticsCashflowLedger;
        } else {
          path = ApiConfig.customerCashflowTransactions;
        }

        final res = await _client.get(path, queryParams: detailQuery);
        final rawData = res['data'];
        final List<dynamic> list = rawData is List
            ? rawData
            : (rawData is Map && rawData['items'] is List
                ? rawData['items'] as List
                : const []);
        final pag = res['pagination'] is Map
            ? Map<String, dynamic>.from(res['pagination'] as Map)
            : <String, dynamic>{};
        if (!mounted) return;
        setState(() {
          _rows = list
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          _totalPages =
              (int.tryParse(pag['totalPages']?.toString() ?? '') ?? 1).clamp(1, 999);
          _loading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException ? e.message : 'Không tải được dữ liệu dòng tiền.';
        _loading = false;
      });
    }
  }

  num? _tryNum(dynamic v) {
    if (v is num) return v;
    if (v is String) return num.tryParse(v.trim());
    return null;
  }

  String _formatMetricValue(String key, dynamic val) {
    final n = _tryNum(val);
    if (n == null) return val?.toString() ?? '—';
    if (RegExp(r'(count|orders|quantity)$', caseSensitive: false).hasMatch(key)) {
      return '${n.round()}';
    }
    return CurrencyFormatter.format(n);
  }

  String _humanLabel(String key) {
    if (_fieldLabels.containsKey(key)) return _fieldLabels[key]!;
    return key.replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}');
  }

  List<MapEntry<String, String>> _detailOptions(bool isAdmin, bool isStore) {
    if (isAdmin) {
      return const [
        MapEntry('orders', 'Đơn hàng'),
        MapEntry('wallets', 'Biến động ví'),
        MapEntry('deposits', 'Tiền cọc'),
        MapEntry('payouts', 'Chi trả Payout'),
        MapEntry('overpayments', 'Nộp thừa'),
        MapEntry('bank-verifications', 'Xác minh NH'),
      ];
    }
    if (isStore) {
      return const [
        MapEntry('ledger', 'Sổ giao dịch ví'),
        MapEntry('withdrawals', 'Rút tiền'),
        MapEntry('store-cash', 'Thu hộ tiền mặt'),
      ];
    }
    return const [MapEntry('transactions', 'Lịch sử giao dịch')];
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<UserProvider?>();
    final isAdmin = user?.isAdmin ?? false;
    final isStore = user?.isStoreOwner ?? false;
    final accent = isAdmin
        ? const Color(0xFF4338CA)
        : isStore
            ? const Color(0xFF047857)
            : const Color(0xFF0E6BA8);

    final detailOpts = _detailOptions(isAdmin, isStore);

    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FB),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        title: const Text(
          'Dòng tiền & Đối soát',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            onPressed: _loading ? null : () => _load(forceRefresh: true),
            icon: const Icon(LucideIcons.refreshCw, size: 18),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: accent,
        onRefresh: () => _load(forceRefresh: true),
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            16 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            // Bộ lọc khoảng thời gian & nhóm kỳ
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final d in const [7, 30, 90])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text('$d ngày'),
                        selected: _days == d,
                        selectedColor: accent.withValues(alpha: 0.14),
                        onSelected: (_) {
                          setState(() {
                            _days = d;
                            _page = 1;
                          });
                          _load();
                        },
                      ),
                    ),
                  const SizedBox(width: 8),
                  for (final g in const [
                    MapEntry('day', 'Ngày'),
                    MapEntry('week', 'Tuần'),
                    MapEntry('month', 'Tháng'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(g.value),
                        selected: _groupBy == g.key,
                        selectedColor: accent.withValues(alpha: 0.14),
                        onSelected: (_) {
                          setState(() => _groupBy = g.key);
                          _load();
                        },
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Chuyển chế độ Tổng quan / Chi tiết
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _tabIndex == 0 ? accent : Colors.white,
                      foregroundColor:
                          _tabIndex == 0 ? Colors.white : const Color(0xFF475569),
                    ),
                    onPressed: () {
                      if (_tabIndex == 0) return;
                      setState(() => _tabIndex = 0);
                      _load();
                    },
                    child: const Text('Tổng quan'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _tabIndex == 1 ? accent : Colors.white,
                      foregroundColor:
                          _tabIndex == 1 ? Colors.white : const Color(0xFF475569),
                    ),
                    onPressed: () {
                      if (_tabIndex == 1) return;
                      setState(() {
                        _tabIndex = 1;
                        _page = 1;
                      });
                      _load();
                    },
                    child: Text(isAdmin ? 'Đối soát' : 'Sổ giao dịch'),
                  ),
                ),
              ],
            ),

            if (_tabIndex == 1 && detailOpts.length > 1) ...[
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final opt in detailOpts)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(opt.value),
                          selected: _detailType == opt.key,
                          selectedColor: accent.withValues(alpha: 0.14),
                          onSelected: (_) {
                            setState(() {
                              _detailType = opt.key;
                              _page = 1;
                            });
                            _load();
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),

            if (_loading)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator(color: accent)),
              )
            else if (_error != null)
              ACard(
                child: Column(
                  children: [
                    Text(
                      _error!,
                      style: const TextStyle(color: Color(0xFFDC2626), fontSize: 13.5),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton(
                      onPressed: () => _load(forceRefresh: true),
                      child: const Text('Thử lại'),
                    ),
                  ],
                ),
              )
            else if (_tabIndex == 0)
              ..._buildSummarySections(accent)
            else
              ..._buildDetailRows(accent),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildSummarySections(Color accent) {
    if (_summary.isEmpty) {
      return [
        const ACard(
          child: Text('Chưa có dữ liệu dòng tiền trong khoảng thời gian này.', style: SampleA.caption),
        ),
      ];
    }

    final scalarEntries = _summary.entries
        .where((e) =>
            e.value != null &&
            e.value is! Map &&
            e.value is! List &&
            e.value is! bool &&
            !const {'asOf', 'timezone', 'periodBoundary', 'fromDate', 'toDate', 'groupBy'}
                .contains(e.key))
        .toList();

    final nestedSections = _summary.entries
        .where((e) => e.value is Map && (e.value as Map).isNotEmpty)
        .toList();

    return [
      if (scalarEntries.isNotEmpty)
        ACard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Chỉ số chính',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: accent),
              ),
              const SizedBox(height: 10),
              for (final e in scalarEntries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          _humanLabel(e.key),
                          style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
                        ),
                      ),
                      Text(
                        _formatMetricValue(e.key, e.value),
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      for (final sec in nestedSections) ...[
        const SizedBox(height: 12),
        _buildNestedCard(sec.key, Map<String, dynamic>.from(sec.value as Map), accent),
      ],
    ];
  }

  Widget _buildNestedCard(String titleKey, Map<String, dynamic> map, Color accent) {
    final entries = map.entries
        .where((e) => e.value != null && e.value is! List && e.value is! bool)
        .toList();
    if (entries.isEmpty) return const SizedBox.shrink();
    return ACard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _humanLabel(titleKey),
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: accent),
          ),
          const SizedBox(height: 8),
          for (final e in entries)
            if (e.value is Map)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _humanLabel(e.key),
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                    ),
                    for (final sub in (e.value as Map).entries)
                      if (sub.value != null && sub.value is! Map && sub.value is! List)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 8),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  _humanLabel(sub.key.toString()),
                                  style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                ),
                              ),
                              Text(
                                _formatMetricValue(sub.key.toString(), sub.value),
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        _humanLabel(e.key),
                        style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
                      ),
                    ),
                    Text(
                      _formatMetricValue(e.key, e.value),
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  List<Widget> _buildDetailRows(Color accent) {
    if (_rows.isEmpty) {
      return [
        const ACard(
          child: Text('Không có bản ghi nào trong kỳ đã chọn.', style: SampleA.caption),
        ),
      ];
    }

    return [
      for (final row in _rows)
        Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      (row['orderCode'] ??
                              row['rentalCode'] ??
                              row['voucherCode'] ??
                              row['referenceId'] ??
                              row['type'] ??
                              'Giao dịch')
                          .toString(),
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                    ),
                  ),
                  Text(
                    CurrencyFormatter.format(
                      _tryNum(row['amount'] ??
                              row['totalAmount'] ??
                              row['requestedAmount'] ??
                              row['offsetAmount']) ??
                          0,
                    ),
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: accent),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (row['status'] != null || row['orderStatus'] != null || row['reconciliationStatus'] != null)
                    Text(
                      'Trạng thái: ${row['status'] ?? row['orderStatus'] ?? row['reconciliationStatus']}',
                      style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
                    ),
                  if (row['createdAt'] != null)
                    Text(
                      row['createdAt'].toString().split('T').first,
                      style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                    ),
                ],
              ),
            ],
          ),
        ),
      if (_totalPages > 1)
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            OutlinedButton(
              onPressed: _page > 1
                  ? () {
                      setState(() => _page -= 1);
                      _load();
                    }
                  : null,
              child: const Text('Trang trước'),
            ),
            Flexible(
              child: Text(
                'Trang $_page / $_totalPages',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            OutlinedButton(
              onPressed: _page < _totalPages
                  ? () {
                      setState(() => _page += 1);
                      _load();
                    }
                  : null,
              child: const Text('Trang sau'),
            ),
          ],
        ),
    ];
  }
}
