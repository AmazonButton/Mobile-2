import 'package:flutter/material.dart';
import '../models/financial_analytics.dart';
import '../services/financial_analytics_service.dart';
import '../utils/formatters.dart';
import '../widgets/financial_analytics_widgets.dart';
import '../widgets/sample_a.dart';

class AdminCashflowScreen extends StatefulWidget {
  final FinancialAnalyticsService? service;
  const AdminCashflowScreen({super.key, this.service});

  @override
  State<AdminCashflowScreen> createState() => _AdminCashflowScreenState();
}

class _AdminCashflowScreenState extends State<AdminCashflowScreen>
    with SingleTickerProviderStateMixin {
  late final FinancialAnalyticsService _service =
      widget.service ?? FinancialAnalyticsService();
  late final TabController _tabs = TabController(length: 6, vsync: this);
  FinancialDateRange _range = FinancialDateRange.last30Days();
  FinancialPayload? _summary;
  FinancialPayload? _subscriptions;
  bool _summaryLoading = true;
  bool _subscriptionsLoading = true;
  String? _summaryError;
  String? _subscriptionsError;
  String _reconciliationType = 'orders';
  List<Map<String, dynamic>> _reconciliation = [];
  bool _reconciliationLoading = false;
  bool _reconciliationMore = false;
  int _reconciliationPage = 0;
  String? _reconciliationError;

  static const _reconciliationTypes = <String, String>{
    'orders': 'Đơn hàng',
    'wallets': 'Ví cửa hàng',
    'deposits': 'Tiền cọc',
    'payouts': 'Chi trả',
    'overpayments': 'Trả thừa',
    'bank-verifications': 'Xác minh NH',
    'store-cash': 'Tiền mặt shop',
  };

  @override
  void initState() {
    super.initState();
    _reloadAll();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _reloadAll({bool refresh = false}) async {
    await Future.wait([
      _loadSummary(refresh: refresh),
      _loadSubscriptions(refresh: refresh),
      _loadReconciliation(refresh: refresh),
    ]);
  }

  Future<void> _loadSummary({bool refresh = false}) async {
    setState(() {
      _summaryLoading = true;
      _summaryError = null;
    });
    try {
      final value = await _service.getAdminCashflow(_range, refresh: refresh);
      for (final path in const [
        'realCashInflow',
        'internalLedgerMovements',
        'platformRevenue',
        'storeCashCollected',
        'realCashOutflow',
      ]) {
        value.groupMoney(path, required: true);
      }
      if (mounted) setState(() => _summary = value);
    } catch (error) {
      if (mounted) setState(() => _summaryError = financialErrorMessage(error));
    } finally {
      if (mounted) setState(() => _summaryLoading = false);
    }
  }

  Future<void> _loadSubscriptions({bool refresh = false}) async {
    setState(() {
      _subscriptionsLoading = true;
      _subscriptionsError = null;
    });
    try {
      final value = await _service.getSubscriptionOverview(refresh: refresh);
      if (mounted) setState(() => _subscriptions = value);
    } catch (error) {
      if (mounted) {
        setState(() => _subscriptionsError = financialErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _subscriptionsLoading = false);
    }
  }

  Future<void> _loadReconciliation({
    bool more = false,
    bool refresh = false,
  }) async {
    if (_reconciliationLoading) return;
    setState(() {
      _reconciliationLoading = true;
      _reconciliationError = null;
      if (!more) {
        _reconciliation = [];
        _reconciliationPage = 0;
        _reconciliationMore = false;
      }
    });
    final page = more ? _reconciliationPage + 1 : 1;
    try {
      final result = await _service.getReconciliation(
        _range,
        type: _reconciliationType,
        page: page,
        refresh: refresh,
      );
      if (!mounted) return;
      setState(() {
        final rows = <String, Map<String, dynamic>>{
          if (more)
            for (final row in _reconciliation) financialRowKey(row): row,
          for (final row in result.items) financialRowKey(row): row,
        };
        _reconciliation = rows.values.toList();
        _reconciliationPage = result.page;
        _reconciliationMore = result.hasNextPage;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _reconciliationError = financialErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _reconciliationLoading = false);
    }
  }

  Future<void> _pickRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      initialDateRange: DateTimeRange(start: _range.from, end: _range.to),
      helpText: 'Chọn kỳ tài chính',
    );
    if (picked == null || !mounted) return;
    setState(
      () => _range = FinancialDateRange.fromSelection(
        picked.start,
        picked.end,
        customer: false,
      ),
    );
    await _reloadAll();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF4F7FB),
    appBar: AppBar(
      title: const Text(
        'Tài chính nền tảng',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      bottom: TabBar(
        controller: _tabs,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        labelColor: const Color(0xFF4338CA),
        indicatorColor: const Color(0xFF4338CA),
        tabs: const [
          Tab(text: 'Tổng quan'),
          Tab(text: 'Khoản thu'),
          Tab(text: 'Khoản chi'),
          Tab(text: 'Doanh thu'),
          Tab(text: 'Nghĩa vụ'),
          Tab(text: 'Đối soát'),
        ],
      ),
    ),
    body: TabBarView(
      controller: _tabs,
      children: [
        _page(_overview()),
        _page(_inflow()),
        _page(_outflow()),
        _page(_platformRevenue()),
        _page(_obligations()),
        _page(_reconciliationTab()),
      ],
    ),
  );

  Widget _page(List<Widget> content) =>
      NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (_tabs.index == 5 &&
              notification.metrics.extentAfter < 280 &&
              _reconciliationMore &&
              !_reconciliationLoading) {
            _loadReconciliation(more: true);
          }
          return false;
        },
        child: RefreshIndicator(
          onRefresh: () => _reloadAll(refresh: true),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              FinancialPeriodHeader(
                range: _range,
                asOf: _summary?.asOf,
                busy: _summaryLoading,
                onPickRange: _pickRange,
                onRefresh: () => _reloadAll(refresh: true),
              ),
              ...content,
              const SizedBox(height: 28),
            ],
          ),
        ),
      );

  List<Widget> _overview() {
    final data = _readySummary();
    if (data == null) return _summaryState();
    return [
      const FinancialSectionTitle(
        'Bốn nhóm tài chính độc lập',
        subtitle: 'Không cộng gộp thành một tổng duy nhất.',
      ),
      FinancialKpiGrid(
        items: [
          FinancialKpi(
            'Tiền thực nhận',
            data.groupMoney('realCashInflow', required: true),
            const Color(0xFF059669),
          ),
          FinancialKpi(
            'Biến động ví nội bộ',
            data.groupMoney('internalLedgerMovements', required: true),
            const Color(0xFF0E6BA8),
          ),
          FinancialKpi(
            'Doanh thu nền tảng',
            data.groupMoney('platformRevenue', required: true),
            const Color(0xFF4338CA),
          ),
          FinancialKpi(
            'Tiền mặt cửa hàng thu',
            data.groupMoney('storeCashCollected', required: true),
            const Color(0xFFD97706),
          ),
        ],
      ),
      const FinancialSectionTitle('Tiền vào và tiền ra thực tế'),
      FinancialTimelineChart(
        points: data.rows('timeline'),
        series: const [
          FinancialChartSeries('realCashInflow', 'Tiền vào', Color(0xFF059669)),
          FinancialChartSeries('realCashOutflow', 'Tiền ra', Color(0xFFDC2626)),
        ],
      ),
    ];
  }

  List<Widget> _inflow() {
    final data = _readySummary();
    if (data == null) return _summaryState();
    return [
      const FinancialSectionTitle(
        'Khoản thu thực tế',
        subtitle: 'Chỉ tiền PayOS thực nhận có chứng từ.',
      ),
      FinancialKpiGrid(
        items: [
          FinancialKpi(
            'Tiền thực nhận',
            data.groupMoney('realCashInflow', required: true),
            const Color(0xFF059669),
          ),
          FinancialKpi(
            'Biến động ví nội bộ',
            data.groupMoney('internalLedgerMovements'),
            const Color(0xFF0E6BA8),
          ),
          FinancialKpi(
            'Tiền mặt shop thu',
            data.groupMoney('storeCashCollected'),
            const Color(0xFFD97706),
          ),
        ],
      ),
      const FinancialSectionTitle('Chi tiết khoản thu'),
      ..._detailRows(data, const [
        'realCashInflow.breakdown',
        'realCashInflowBreakdown',
        'cashInflowBreakdown',
      ]),
    ];
  }

  List<Widget> _outflow() {
    final data = _readySummary();
    if (data == null) return _summaryState();
    return [
      const FinancialSectionTitle('Khoản chi thực tế'),
      FinancialKpiGrid(
        items: [
          FinancialKpi(
            'Tiền thực chi',
            data.groupMoney('realCashOutflow', required: true),
            const Color(0xFFDC2626),
          ),
          FinancialKpi(
            'Đã xử lý nghĩa vụ',
            data.money('billingOverpayment.resolvedObligationsAmount'),
            const Color(0xFFD97706),
            note: 'Không phải chi hoàn thực tế',
          ),
        ],
      ),
      const FinancialSectionTitle('Chi tiết khoản chi'),
      ..._detailRows(data, const [
        'realCashOutflow.breakdown',
        'realCashOutflowBreakdown',
        'cashOutflowBreakdown',
      ]),
    ];
  }

  List<Widget> _platformRevenue() {
    final data = _readySummary();
    if (data == null) return _summaryState();
    return [
      const FinancialSectionTitle('Doanh thu nền tảng'),
      FinancialKpiGrid(
        items: [
          FinancialKpi(
            'Hoa hồng 1%',
            data.money('platformRevenueBreakdown.commissionAmount'),
            const Color(0xFF4338CA),
          ),
          FinancialKpi(
            'Phí gói dịch vụ',
            data.money('platformRevenueBreakdown.subscriptionAmount'),
            const Color(0xFF0E6BA8),
          ),
          FinancialKpi(
            'Thuê nút IoT',
            data.money('platformRevenueBreakdown.rentalAmount'),
            const Color(0xFF059669),
          ),
          FinancialKpi(
            'Khấu trừ cọc',
            data.money('platformRevenueBreakdown.depositDeductionAmount'),
            const Color(0xFFD97706),
          ),
        ],
      ),
      const FinancialSectionTitle('Gói dịch vụ cửa hàng'),
      ..._subscriptionOverview(),
    ];
  }

  List<Widget> _obligations() {
    final data = _readySummary();
    if (data == null) return _summaryState();
    final rows = data.rows('pendingObligations.items');
    return [
      const FinancialSectionTitle(
        'Nghĩa vụ hiện tại',
        subtitle: 'Không chịu bộ lọc ngày và không cộng trùng số dư đóng băng.',
      ),
      FinancialKpiGrid(
        items: [
          FinancialKpi(
            'Nghĩa vụ đang chờ',
            data.money('pendingObligations.totalAmount'),
            const Color(0xFFD97706),
          ),
          FinancialKpi(
            'Ví cửa hàng đóng băng',
            data.money('storeWalletsFrozen'),
            const Color(0xFFEA580C),
          ),
        ],
      ),
      if (rows.isEmpty)
        const ACard(
          child: Text('Không có nghĩa vụ đang chờ.', style: SampleA.caption),
        )
      else
        for (final row in rows) _rowTile(row),
    ];
  }

  List<Widget> _reconciliationTab() => [
    const FinancialSectionTitle('Bảng đối soát'),
    DropdownButtonFormField<String>(
      initialValue: _reconciliationType,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Loại đối soát'),
      items: [
        for (final entry in _reconciliationTypes.entries)
          DropdownMenuItem(value: entry.key, child: Text(entry.value)),
      ],
      onChanged: (value) {
        if (value == null) return;
        setState(() => _reconciliationType = value);
        _loadReconciliation();
      },
    ),
    const SizedBox(height: 10),
    ..._reconciliationRows(),
  ];

  List<Widget> _reconciliationRows() {
    if (_reconciliation.isEmpty && _reconciliationLoading) return [_loading()];
    if (_reconciliation.isEmpty && _reconciliationError != null) {
      return [
        FinancialErrorPanel(
          message: _reconciliationError!,
          onRetry: _loadReconciliation,
        ),
      ];
    }
    if (_reconciliation.isEmpty) {
      return const [
        ACard(
          child: Text('Không có chênh lệch đối soát.', style: SampleA.caption),
        ),
      ];
    }
    return [
      for (final row in _reconciliation) _rowTile(row),
      if (_reconciliationError != null)
        FinancialErrorPanel(
          message: _reconciliationError!,
          onRetry: () => _loadReconciliation(more: true),
        ),
      if (_reconciliationLoading) _loading(),
      if (_reconciliationMore && !_reconciliationLoading)
        const Padding(
          padding: EdgeInsets.all(8),
          child: Center(child: Text('Cuộn xuống để tải thêm')),
        ),
    ];
  }

  List<Widget> _subscriptionOverview() {
    if (_subscriptionsLoading && _subscriptions == null) return [_loading()];
    if (_subscriptionsError != null) {
      return [
        FinancialErrorPanel(
          message: _subscriptionsError!,
          onRetry: _loadSubscriptions,
        ),
      ];
    }
    final data = _subscriptions!;
    final rows = data.rows('items').isNotEmpty
        ? data.rows('items')
        : data.rows('subscriptions');
    return [
      FinancialKpiGrid(
        items: [
          FinancialKpi(
            'Đang hoạt động',
            data.money('summary.activeAmount'),
            const Color(0xFF059669),
            note: '${_integer(data.at('summary.activeCount'))} cửa hàng',
          ),
          FinancialKpi(
            'Sắp hết hạn',
            data.money('summary.expiringAmount'),
            const Color(0xFFD97706),
            note: '${_integer(data.at('summary.expiringCount'))} cửa hàng',
          ),
        ],
      ),
      const SizedBox(height: 10),
      if (rows.isEmpty)
        const ACard(
          child: Text('Chưa có dữ liệu gói dịch vụ.', style: SampleA.caption),
        )
      else
        for (final row in rows) _rowTile(row),
    ];
  }

  List<Widget> _detailRows(FinancialPayload data, List<String> paths) {
    List<Map<String, dynamic>> rows = const [];
    for (final path in paths) {
      rows = data.rows(path);
      if (rows.isNotEmpty) break;
    }
    if (rows.isEmpty) {
      return const [
        ACard(child: Text('Chưa có dữ liệu chi tiết.', style: SampleA.caption)),
      ];
    }
    return [for (final row in rows) _rowTile(row)];
  }

  FinancialPayload? _readySummary() => _summaryError == null ? _summary : null;

  List<Widget> _summaryState() {
    if (_summaryLoading) return [_loading()];
    return [
      const SizedBox(height: 12),
      FinancialErrorPanel(
        message: _summaryError ?? 'Chưa tải được dữ liệu tài chính.',
        onRetry: _loadSummary,
      ),
    ];
  }

  Widget _rowTile(Map<String, dynamic> row) {
    final title =
        (row['referenceCode'] ??
                row['storeName'] ??
                row['type'] ??
                row['name'] ??
                row['id'] ??
                'Bản ghi')
            .toString();
    final amount = _number(
      row['amount'] ?? row['totalAmount'] ?? row['differenceAmount'],
    );
    final subtitle = [
      row['status'],
      row['reason'],
      row['createdAt'],
      row['referenceId'],
    ].where((e) => e != null && e.toString().isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ACard(
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF64748B),
                      ),
                    ),
                ],
              ),
            ),
            Text(
              CurrencyFormatter.format(amount),
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
          ],
        ),
      ),
    );
  }

  Widget _loading() => const Padding(
    padding: EdgeInsets.all(24),
    child: Center(child: CircularProgressIndicator()),
  );
  static num _number(dynamic value) =>
      value is num ? value : num.tryParse(value?.toString() ?? '') ?? 0;
  static int _integer(dynamic value) =>
      value is num ? value.toInt() : int.tryParse(value?.toString() ?? '') ?? 0;
}
