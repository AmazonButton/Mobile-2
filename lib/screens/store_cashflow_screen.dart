import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../models/financial_analytics.dart';
import '../services/api_client.dart';
import '../services/api_config.dart';
import '../services/financial_analytics_service.dart';
import '../utils/formatters.dart';
import '../widgets/financial_analytics_widgets.dart';
import '../widgets/sample_a.dart';

class StoreCashflowScreen extends StatefulWidget {
  final FinancialAnalyticsService? service;
  const StoreCashflowScreen({super.key, this.service});

  @override
  State<StoreCashflowScreen> createState() => _StoreCashflowScreenState();
}

class _StoreCashflowScreenState extends State<StoreCashflowScreen>
    with SingleTickerProviderStateMixin {
  late final FinancialAnalyticsService _service =
      widget.service ?? FinancialAnalyticsService();
  final _client = ApiClient();
  late final TabController _tabs = TabController(length: 5, vsync: this);
  FinancialDateRange _range = FinancialDateRange.last30Days();
  FinancialPayload? _summary;
  String? _summaryError;
  bool _summaryLoading = true;
  final _lists = <String, List<Map<String, dynamic>>>{
    'ledger': [],
    'withdrawals': [],
    'storeCash': [],
  };
  final _pages = <String, int>{};
  final _more = <String, bool>{};
  final _busy = <String>{};
  final _errors = <String, String?>{};
  String? _ledgerType;
  String? _withdrawalStatus;
  Map<String, dynamic>? _subscription;
  List<Map<String, dynamic>> _devices = [];
  String? _servicesError;
  bool _servicesLoading = true;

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
      _loadPage('ledger', refresh: refresh),
      _loadPage('withdrawals', refresh: refresh),
      _loadPage('storeCash', refresh: refresh),
      _loadServices(refresh: refresh),
    ]);
  }

  Future<void> _loadSummary({bool refresh = false}) async {
    setState(() {
      _summaryLoading = true;
      _summaryError = null;
    });
    try {
      final value = await _service.getStoreCashflow(_range, refresh: refresh);
      for (final path in const [
        'sales.realizedRevenue',
        'sales.platformCommission',
        'sales.netRevenue',
        'paymentChannels.codCollectedAmount',
        'walletCurrent.availableBalance',
        'walletCurrent.frozenBalance',
        'withdrawals.succeededAmount',
      ]) {
        value.money(path, required: true);
      }
      if (mounted) setState(() => _summary = value);
    } catch (error) {
      if (mounted) setState(() => _summaryError = financialErrorMessage(error));
    } finally {
      if (mounted) setState(() => _summaryLoading = false);
    }
  }

  Future<void> _loadPage(
    String key, {
    bool more = false,
    bool refresh = false,
  }) async {
    if (_busy.contains(key)) return;
    setState(() {
      _busy.add(key);
      _errors[key] = null;
      if (!more) {
        _lists[key] = [];
        _pages[key] = 0;
        _more[key] = false;
      }
    });
    final page = more ? (_pages[key] ?? 0) + 1 : 1;
    try {
      final FinancialPage result;
      switch (key) {
        case 'ledger':
          result = await _service.getStoreLedger(
            _range,
            page: page,
            type: _ledgerType,
            refresh: refresh,
          );
        case 'withdrawals':
          result = await _service.getStoreWithdrawals(
            _range,
            page: page,
            status: _withdrawalStatus,
            refresh: refresh,
          );
        default:
          result = await _service.getStoreCash(
            _range,
            page: page,
            refresh: refresh,
          );
      }
      if (!mounted) return;
      setState(() {
        final rows = <String, Map<String, dynamic>>{
          if (more)
            for (final row in _lists[key]!) financialRowKey(row): row,
          for (final row in result.items) financialRowKey(row): row,
        };
        _lists[key] = rows.values.toList();
        _pages[key] = result.page;
        _more[key] = result.hasNextPage;
      });
    } catch (error) {
      if (mounted) setState(() => _errors[key] = financialErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Future<void> _loadServices({bool refresh = false}) async {
    setState(() {
      _servicesLoading = true;
      _servicesError = null;
    });
    try {
      final results = await Future.wait([
        _client.get(
          ApiConfig.storeSubscriptionCurrent,
          queryParams: {if (refresh) 'refresh': true},
        ),
        _client.get(
          ApiConfig.devices,
          queryParams: {
            if (refresh) 'refresh': true,
            'page': 1,
            'pageSize': 100,
          },
        ),
      ]);
      final subRoot = results[0] as Map;
      final subData = subRoot['data'];
      final deviceRoot = results[1] as Map;
      final deviceData = deviceRoot['data'];
      final deviceRows = deviceData is List
          ? deviceData
          : deviceData is Map && deviceData['items'] is List
          ? deviceData['items'] as List
          : null;
      if (deviceRows == null) {
        throw const FormatException('Danh sách thiết bị không hợp lệ.');
      }
      if (mounted) {
        setState(() {
          _subscription = subData is Map
              ? Map<String, dynamic>.from(subData)
              : Map<String, dynamic>.from(subRoot);
          _devices = deviceRows
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList();
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _servicesError = financialErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _servicesLoading = false);
    }
  }

  Future<void> _pickRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      initialDateRange: DateTimeRange(start: _range.from, end: _range.to),
      helpText: 'Chọn kỳ dòng tiền',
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
        'Dòng tiền cửa hàng',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      bottom: TabBar(
        controller: _tabs,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        labelColor: const Color(0xFF0E6BA8),
        indicatorColor: const Color(0xFF0E6BA8),
        tabs: const [
          Tab(text: 'Tổng quan'),
          Tab(text: 'Ví & Sổ'),
          Tab(text: 'Rút tiền'),
          Tab(text: 'Thu tiền mặt'),
          Tab(text: 'Dịch vụ & IoT'),
        ],
      ),
    ),
    body: TabBarView(
      controller: _tabs,
      children: [
        _refreshable(_overview()),
        _refreshable(_wallet()),
        _refreshable(_withdrawals()),
        _refreshable(_storeCash()),
        _refreshable(_services()),
      ],
    ),
  );

  Widget _refreshable(List<Widget> children) =>
      NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.metrics.extentAfter >= 280) return false;
          final key = switch (_tabs.index) {
            1 => 'ledger',
            2 => 'withdrawals',
            3 => 'storeCash',
            _ => null,
          };
          if (key != null && _more[key] == true && !_busy.contains(key)) {
            _loadPage(key, more: true);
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
              ...children,
              const SizedBox(height: 28),
            ],
          ),
        ),
      );

  List<Widget> _overview() {
    if (_summaryLoading && _summary == null) return [_loading()];
    if (_summaryError != null) {
      return [
        const SizedBox(height: 12),
        FinancialErrorPanel(message: _summaryError!, onRetry: _loadSummary),
      ];
    }
    final data = _summary!;
    final serviceCosts = data.storeServiceCosts;
    return [
      const FinancialSectionTitle('Kết quả dòng tiền'),
      FinancialKpiGrid(
        items: [
          FinancialKpi(
            'Doanh thu thực nhận',
            data.money('sales.realizedRevenue', required: true),
            const Color(0xFF047857),
          ),
          FinancialKpi(
            'Hoa hồng nền tảng',
            data.money('sales.platformCommission', required: true),
            const Color(0xFFD97706),
          ),
          FinancialKpi(
            'Doanh thu ròng',
            data.money('sales.netRevenue', required: true),
            const Color(0xFF059669),
          ),
          FinancialKpi(
            'COD đã thu',
            data.money('paymentChannels.codCollectedAmount', required: true),
            const Color(0xFF0E6BA8),
          ),
          FinancialKpi(
            'Số dư khả dụng',
            data.money('walletCurrent.availableBalance', required: true),
            const Color(0xFF047857),
          ),
          FinancialKpi(
            'Số dư đóng băng',
            data.money('walletCurrent.frozenBalance', required: true),
            const Color(0xFFEA580C),
          ),
          FinancialKpi(
            'Đã rút thành công',
            data.money('withdrawals.succeededAmount', required: true),
            const Color(0xFF7C3AED),
          ),
          FinancialKpi(
            'Chi phí dịch vụ',
            serviceCosts,
            const Color(0xFFDC2626),
          ),
        ],
      ),
      const FinancialSectionTitle('Dòng tiền theo thời gian'),
      FinancialTimelineChart(
        points: data.rows('timeline'),
        series: const [
          FinancialChartSeries(
            'realizedRevenue',
            'Doanh thu',
            Color(0xFF047857),
          ),
          FinancialChartSeries('netRevenue', 'Ròng', Color(0xFF0E6BA8)),
        ],
      ),
      const FinancialSectionTitle('Kênh bán hàng'),
      _breakdown(
        data.rows('sales.byChannel'),
        labelKeys: const ['channel', 'name'],
        amountKeys: const ['revenue', 'amount'],
      ),
      const FinancialSectionTitle('PayOS & xác minh ngân hàng'),
      FinancialKpiGrid(
        items: [
          FinancialKpi(
            'PayOS đã thanh toán',
            data.money('paymentChannels.payosPaidAmount'),
            const Color(0xFF0E6BA8),
          ),
          FinancialKpi(
            'Đã vào ví',
            data.money('paymentChannels.payosCreditedToWalletAmount'),
            const Color(0xFF059669),
          ),
          FinancialKpi(
            'Chờ quyết toán',
            data.money('paymentChannels.payosPendingSettlementAmount'),
            const Color(0xFFD97706),
          ),
          FinancialKpi(
            'Xác minh ngân hàng',
            data.money('bankVerification.amount'),
            const Color(0xFF7C3AED),
          ),
        ],
      ),
      const FinancialSectionTitle('Sản phẩm & danh mục nổi bật'),
      _breakdown(
        [...data.rows('byProduct'), ...data.rows('byCategory')],
        labelKeys: const ['productName', 'categoryName', 'name'],
        amountKeys: const ['revenue', 'amount'],
      ),
    ];
  }

  List<Widget> _wallet() {
    final data = _summary;
    return [
      const FinancialSectionTitle('Số dư trong kỳ'),
      if (data == null)
        FinancialErrorPanel(
          message: _summaryError ?? 'Chưa tải được số dư.',
          onRetry: _loadSummary,
        )
      else ...[
        FinancialKpiGrid(
          items: [
            FinancialKpi(
              'Đầu kỳ',
              data.money('walletPeriod.openingBalance'),
              const Color(0xFF64748B),
            ),
            FinancialKpi(
              'Tổng ghi có',
              data.money('walletPeriod.totalCredit'),
              const Color(0xFF059669),
            ),
            FinancialKpi(
              'Tổng ghi nợ',
              data.money('walletPeriod.totalDebit'),
              const Color(0xFFDC2626),
            ),
            FinancialKpi(
              'Cuối kỳ',
              data.money('walletPeriod.closingBalance'),
              const Color(0xFF047857),
            ),
          ],
        ),
        if (data.at('walletPeriod.hasOpeningBalanceHistory') == false)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: ACard(
              color: Color(0xFFFFFBEB),
              child: Text('Ví mới hoặc chưa có lịch sử trước kỳ đã chọn.'),
            ),
          ),
      ],
      const FinancialSectionTitle('Sổ giao dịch'),
      DropdownButtonFormField<String?>(
        initialValue: _ledgerType,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Loại bút toán'),
        items: const [
          DropdownMenuItem(value: null, child: Text('Tất cả')),
          DropdownMenuItem(
            value: 'ORDER_REVENUE',
            child: Text('Doanh thu đơn'),
          ),
          DropdownMenuItem(
            value: 'SUBSCRIPTION_PAYMENT',
            child: Text('Thanh toán gói'),
          ),
          DropdownMenuItem(
            value: 'WITHDRAWAL_DEBIT',
            child: Text('Ghi nợ rút tiền'),
          ),
          DropdownMenuItem(
            value: 'WITHDRAWAL_REFUND',
            child: Text('Hoàn lệnh rút'),
          ),
          DropdownMenuItem(
            value: 'RENTAL_CASH_COLLECTION_OFFSET',
            child: Text('Bù trừ thu hộ'),
          ),
        ],
        onChanged: (value) {
          setState(() => _ledgerType = value);
          _loadPage('ledger');
        },
      ),
      const SizedBox(height: 10),
      ..._pageRows(
        'ledger',
        (row) => _tile(
          (row['type'] ?? 'Bút toán').toString(),
          _number(row['amount'] ?? row['balanceAfter']),
          subtitle:
              '${row['referenceId'] ?? ''} · ${CurrencyFormatter.format(_number(row['balanceBefore']))} → ${CurrencyFormatter.format(_number(row['balanceAfter']))}',
        ),
      ),
    ];
  }

  List<Widget> _withdrawals() => [
    const FinancialSectionTitle('Theo dõi rút tiền'),
    DropdownButtonFormField<String?>(
      initialValue: _withdrawalStatus,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Trạng thái'),
      items: const [
        DropdownMenuItem(value: null, child: Text('Tất cả')),
        DropdownMenuItem(value: 'PENDING', child: Text('Đang chờ')),
        DropdownMenuItem(value: 'SUCCEEDED', child: Text('Thành công')),
        DropdownMenuItem(value: 'FAILED', child: Text('Thất bại')),
      ],
      onChanged: (value) {
        setState(() => _withdrawalStatus = value);
        _loadPage('withdrawals');
      },
    ),
    const SizedBox(height: 10),
    ..._pageRows(
      'withdrawals',
      (row) => _tile(
        'Yêu cầu ${CurrencyFormatter.format(_number(row['requestedAmount']))}',
        _number(row['transferredAmount']),
        subtitle: [
          row['status'],
          row['bankAccountMasked'],
          row['processedAt'],
          row['failureReason'],
          if (row['refundedToWallet'] == true) 'Đã hoàn về ví',
        ].where((e) => e != null && e.toString().isNotEmpty).join(' · '),
      ),
    ),
  ];

  List<Widget> _storeCash() => [
    const FinancialSectionTitle(
      'Thu tiền mặt hộ',
      subtitle: 'Khoản thu hộ này được tách khỏi doanh thu bán hàng.',
    ),
    ..._pageRows(
      'storeCash',
      (row) => _tile(
        (row['voucherCode'] ?? row['rentalId'] ?? 'Phiếu thu').toString(),
        _number(row['offsetAmount']),
        subtitle: [
          row['collectorName'],
          row['rentalId'],
          row['reconciliationStatus'],
        ].where((e) => e != null && e.toString().isNotEmpty).join(' · '),
      ),
    ),
  ];

  List<Widget> _services() {
    if (_servicesLoading && _subscription == null) return [_loading()];
    if (_servicesError != null) {
      return [
        const SizedBox(height: 12),
        FinancialErrorPanel(message: _servicesError!, onRetry: _loadServices),
      ];
    }
    return [
      const FinancialSectionTitle('Gói dịch vụ hiện tại'),
      ACard(
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(
            LucideIcons.packageCheck,
            color: Color(0xFF047857),
          ),
          title: Text(
            (_subscription?['planName'] ??
                    _subscription?['plan']?['planName'] ??
                    'Chưa có gói hoạt động')
                .toString(),
          ),
          subtitle: Text(
            [
              _subscription?['status'],
              _subscription?['endDate'],
            ].where((e) => e != null && e.toString().isNotEmpty).join(' · '),
          ),
        ),
      ),
      const FinancialSectionTitle('Nút IoT'),
      if (_devices.isEmpty)
        const ACard(child: Text('Chưa có thiết bị.', style: SampleA.caption))
      else
        for (final row in _devices)
          _tile(
            (row['deviceCode'] ?? row['name'] ?? row['id']).toString(),
            0,
            subtitle: [
              row['status'],
              row['product']?['name'],
            ].where((e) => e != null && e.toString().isNotEmpty).join(' · '),
            showAmount: false,
          ),
    ];
  }

  List<Widget> _pageRows(
    String key,
    Widget Function(Map<String, dynamic>) build,
  ) {
    final rows = _lists[key]!;
    final error = _errors[key];
    if (rows.isEmpty && _busy.contains(key)) return [_loading()];
    if (rows.isEmpty && error != null) {
      return [
        FinancialErrorPanel(message: error, onRetry: () => _loadPage(key)),
      ];
    }
    if (rows.isEmpty) {
      return const [
        ACard(child: Text('Chưa có dữ liệu trong kỳ.', style: SampleA.caption)),
      ];
    }
    return [
      for (final row in rows) build(row),
      if (error != null)
        FinancialErrorPanel(
          message: error,
          onRetry: () => _loadPage(key, more: true),
        ),
      if (_busy.contains(key)) _loading(),
      if (_more[key] == true && !_busy.contains(key))
        const Padding(
          padding: EdgeInsets.all(8),
          child: Center(child: Text('Cuộn xuống để tải thêm')),
        ),
    ];
  }

  Widget _breakdown(
    List<Map<String, dynamic>> rows, {
    required List<String> labelKeys,
    required List<String> amountKeys,
  }) {
    if (rows.isEmpty) {
      return const ACard(
        child: Text('Chưa có dữ liệu.', style: SampleA.caption),
      );
    }
    return Column(
      children: [
        for (final row in rows)
          _tile(
            _first(row, labelKeys) ?? 'Khác',
            _number(_first(row, amountKeys)),
          ),
      ],
    );
  }

  Widget _tile(
    String title,
    num amount, {
    String? subtitle,
    bool showAmount = true,
  }) => Padding(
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
                if (subtitle != null && subtitle.isNotEmpty)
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
          if (showAmount)
            Text(
              CurrencyFormatter.format(amount),
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
        ],
      ),
    ),
  );

  Widget _loading() => const Padding(
    padding: EdgeInsets.all(24),
    child: Center(child: CircularProgressIndicator()),
  );
  static dynamic _first(Map<String, dynamic> row, List<String> keys) {
    for (final key in keys) {
      if (row[key] != null) return row[key];
    }
    return null;
  }

  static num _number(dynamic value) =>
      value is num ? value : num.tryParse(value?.toString() ?? '') ?? 0;
}
