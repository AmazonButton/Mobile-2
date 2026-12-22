import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../models/financial_analytics.dart';
import '../services/api_client.dart';
import '../services/api_config.dart';
import '../services/financial_analytics_service.dart';
import '../utils/formatters.dart';
import '../widgets/financial_analytics_widgets.dart';
import '../widgets/sample_a.dart';
import 'store_catalog_screen.dart';

/// Thống kê tiền dành riêng cho CUSTOMER. Khách hàng không có ví.
class CustomerInsightsScreen extends StatefulWidget {
  final FinancialAnalyticsService? service;
  const CustomerInsightsScreen({super.key, this.service});

  @override
  State<CustomerInsightsScreen> createState() => _CustomerInsightsScreenState();
}

class _CustomerInsightsScreenState extends State<CustomerInsightsScreen> {
  late final FinancialAnalyticsService _service =
      widget.service ?? FinancialAnalyticsService();
  final _client = ApiClient();
  final _scroll = ScrollController();
  FinancialDateRange _range = FinancialDateRange.last30Days(customer: true);
  FinancialPayload? _summary;
  String? _summaryError;
  bool _summaryLoading = true;
  List<Map<String, dynamic>> _transactions = [];
  String? _transactionsError;
  bool _transactionsLoading = false;
  bool _transactionsMore = false;
  int _transactionsPage = 0;
  String? _transactionType;
  String? _paymentMethod;
  List<Map<String, dynamic>> _stores = [];
  String? _storesError;
  bool _storesLoading = true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _reloadAll();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.position.extentAfter < 320 &&
        _transactionsMore &&
        !_transactionsLoading) {
      _loadTransactions(more: true);
    }
  }

  Future<void> _reloadAll({bool refresh = false}) async {
    await Future.wait([
      _loadSummary(refresh: refresh),
      _loadTransactions(refresh: refresh),
      _loadStores(refresh: refresh),
    ]);
  }

  Future<void> _loadSummary({bool refresh = false}) async {
    setState(() {
      _summaryLoading = true;
      _summaryError = null;
    });
    try {
      final value = await _service.getCustomerCashflow(
        _range,
        refresh: refresh,
      );
      _validateSummary(value);
      if (mounted) setState(() => _summary = value);
    } catch (error) {
      if (mounted) setState(() => _summaryError = financialErrorMessage(error));
    } finally {
      if (mounted) setState(() => _summaryLoading = false);
    }
  }

  void _validateSummary(FinancialPayload value) {
    for (final path in const [
      'purchases.paidTotal',
      'rentalFeesByCustomer',
      'deposits.heldAmount',
      'orderRefunds.pendingVerificationAmount',
      'orderRefunds.processingAmount',
      'deposits.refundReservedAmount',
      'bankVerification.pendingRefundAmount',
      'totalReceivedBack',
      'unpaid.unpaidOrdersAmount',
    ]) {
      value.money(path, required: true);
    }
  }

  Future<void> _loadTransactions({
    bool more = false,
    bool refresh = false,
  }) async {
    if (_transactionsLoading) return;
    setState(() {
      _transactionsLoading = true;
      _transactionsError = null;
      if (!more) {
        _transactions = [];
        _transactionsPage = 0;
        _transactionsMore = false;
      }
    });
    final page = more ? _transactionsPage + 1 : 1;
    try {
      final batch = await _service.getCustomerTransactions(
        _range,
        page: page,
        type: _transactionType,
        paymentMethod: _paymentMethod,
        refresh: refresh,
      );
      if (!mounted) return;
      setState(() {
        final rows = <String, Map<String, dynamic>>{
          if (more)
            for (final row in _transactions) financialRowKey(row): row,
          for (final row in batch.items) financialRowKey(row): row,
        };
        _transactions = rows.values.toList();
        _transactionsPage = batch.page;
        _transactionsMore = batch.hasNextPage;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _transactionsError = financialErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _transactionsLoading = false);
    }
  }

  Future<void> _loadStores({bool refresh = false}) async {
    setState(() {
      _storesLoading = true;
      _storesError = null;
    });
    try {
      final response = await _client.get(
        ApiConfig.customerStores,
        queryParams: {if (refresh) 'refresh': true},
      );
      final raw = response is Map
          ? response['data'] ?? response['items']
          : null;
      final rows = raw is List
          ? raw
          : raw is Map && raw['items'] is List
          ? raw['items'] as List
          : null;
      if (rows == null) {
        throw const FormatException('Danh sách cửa hàng không hợp lệ.');
      }
      if (mounted) {
        setState(
          () => _stores = rows
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList(),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _storesError = financialErrorMessage(error));
    } finally {
      if (mounted) setState(() => _storesLoading = false);
    }
  }

  Future<void> _pickRange() async {
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      initialDateRange: DateTimeRange(start: _range.from, end: _range.to),
      helpText: 'Chọn kỳ thống kê',
    );
    if (selected == null || !mounted) return;
    setState(
      () => _range = FinancialDateRange.fromSelection(
        selected.start,
        selected.end,
        customer: true,
      ),
    );
    await _reloadAll();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF4F7FB),
    appBar: AppBar(
      title: const Text(
        'Chi tiêu & Hoàn tiền',
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
      ),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
    ),
    body: RefreshIndicator(
      onRefresh: () => _reloadAll(refresh: true),
      child: ListView(
        controller: _scroll,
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
          if (_summaryLoading && _summary == null)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_summaryError != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: FinancialErrorPanel(
                message: _summaryError!,
                onRetry: _loadSummary,
              ),
            )
          else if (_summary != null)
            ..._buildSummary(_summary!),
          const FinancialSectionTitle('Lịch sử giao dịch cá nhân'),
          _buildTransactionFilters(),
          const SizedBox(height: 10),
          ..._buildTransactions(),
          const FinancialSectionTitle('Cửa hàng quen dùng'),
          ..._buildStores(),
          const SizedBox(height: 28),
        ],
      ),
    ),
  );

  List<Widget> _buildSummary(FinancialPayload data) {
    final pending = data.customerPendingRefund;
    final unpaidCount = _number(data.at('unpaid.unpaidOrdersCount')).round();
    final byStore = data.rows('byStore');
    final deductions = data.rows('deposits.deductionDetails');
    return [
      const FinancialSectionTitle('Tổng quan'),
      FinancialKpiGrid(
        items: [
          FinancialKpi(
            'Đã thanh toán mua hàng',
            data.money('purchases.paidTotal', required: true),
            const Color(0xFF0E6BA8),
          ),
          FinancialKpi(
            'Phí thuê đã trả',
            data.money('rentalFeesByCustomer', required: true),
            const Color(0xFF7C3AED),
          ),
          FinancialKpi(
            'Cọc đang giữ',
            data.money('deposits.heldAmount', required: true),
            const Color(0xFFD97706),
          ),
          FinancialKpi('Hoàn đang chờ nhận', pending, const Color(0xFFEA580C)),
          FinancialKpi(
            'Đã nhận lại trong kỳ',
            data.money('totalReceivedBack', required: true),
            const Color(0xFF059669),
          ),
          FinancialKpi(
            'Khoản chưa thanh toán',
            data.money('unpaid.unpaidOrdersAmount', required: true),
            const Color(0xFFDC2626),
            note: '$unpaidCount đơn',
          ),
        ],
      ),
      const FinancialSectionTitle('Chi tiêu theo thời gian'),
      FinancialTimelineChart(
        points: data.rows('timeline'),
        series: const [
          FinancialChartSeries(
            'paidTotal',
            'Tổng thanh toán',
            Color(0xFF0E6BA8),
          ),
          FinancialChartSeries('codAmount', 'COD', Color(0xFFD97706)),
          FinancialChartSeries('payosAmount', 'PayOS', Color(0xFF059669)),
        ],
      ),
      const FinancialSectionTitle('Chi tiết chi tiêu'),
      FinancialKpiGrid(
        items: [
          FinancialKpi(
            'Tiền tiết kiệm',
            data.money('purchases.discountAmount'),
            const Color(0xFF059669),
          ),
          FinancialKpi(
            'Phí vận chuyển',
            data.money('purchases.shippingFee'),
            const Color(0xFF64748B),
          ),
        ],
      ),
      const FinancialSectionTitle('Chi tiêu theo cửa hàng'),
      if (byStore.isEmpty)
        const ACard(
          child: Text('Chưa có chi tiêu trong kỳ.', style: SampleA.caption),
        )
      else
        for (final row in byStore)
          _moneyTile(
            row['storeName']?.toString() ?? 'Cửa hàng',
            _number(row['paidTotal'] ?? row['amount']),
            icon: LucideIcons.store,
          ),
      const FinancialSectionTitle('Khấu trừ tiền cọc'),
      if (deductions.isEmpty)
        const ACard(
          child: Text('Không có khoản khấu trừ cọc.', style: SampleA.caption),
        )
      else
        for (final row in deductions)
          _moneyTile(
            (row['rentalCode'] ?? 'Hợp đồng thuê').toString(),
            _number(row['amount'] ?? row['deductedAmount']),
            subtitle: row['reason']?.toString(),
            icon: LucideIcons.fileWarning,
          ),
    ];
  }

  Widget _buildTransactionFilters() => Row(
    children: [
      Expanded(
        child: DropdownButtonFormField<String?>(
          initialValue: _transactionType,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Loại giao dịch'),
          items: const [
            DropdownMenuItem(value: null, child: Text('Tất cả')),
            DropdownMenuItem(value: 'ORDER_PURCHASE', child: Text('Mua hàng')),
            DropdownMenuItem(value: 'DEPOSIT_REFUND', child: Text('Hoàn cọc')),
            DropdownMenuItem(value: 'ORDER_REFUND', child: Text('Hoàn đơn')),
          ],
          onChanged: (value) {
            setState(() => _transactionType = value);
            _loadTransactions();
          },
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: DropdownButtonFormField<String?>(
          initialValue: _paymentMethod,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Thanh toán'),
          items: const [
            DropdownMenuItem(value: null, child: Text('Tất cả')),
            DropdownMenuItem(value: 'COD', child: Text('COD')),
            DropdownMenuItem(value: 'PAYOS', child: Text('PayOS')),
          ],
          onChanged: (value) {
            setState(() => _paymentMethod = value);
            _loadTransactions();
          },
        ),
      ),
    ],
  );

  List<Widget> _buildTransactions() {
    if (_transactions.isEmpty && _transactionsLoading) {
      return const [Center(child: CircularProgressIndicator())];
    }
    if (_transactions.isEmpty && _transactionsError != null) {
      return [
        FinancialErrorPanel(
          message: _transactionsError!,
          onRetry: _loadTransactions,
        ),
      ];
    }
    if (_transactions.isEmpty) {
      return const [
        ACard(
          child: Text('Chưa có giao dịch phù hợp.', style: SampleA.caption),
        ),
      ];
    }
    return [
      for (final row in _transactions)
        _moneyTile(
          (row['referenceCode'] ?? row['originReference'] ?? 'Giao dịch')
              .toString(),
          _number(row['amount']),
          subtitle:
              [
                    row['storeName'],
                    row['paymentMethod'],
                    row['status'],
                    row['maskedAccount'],
                    if (row['date'] != null || row['createdAt'] != null)
                      _formatDate(row['date'] ?? row['createdAt']),
                  ]
                  .where(
                    (value) => value != null && value.toString().isNotEmpty,
                  )
                  .join(' · '),
          icon: _transactionIcon(row['type']?.toString()),
        ),
      if (_transactionsLoading)
        const Padding(
          padding: EdgeInsets.all(12),
          child: Center(child: CircularProgressIndicator()),
        ),
      if (_transactionsError != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: FinancialErrorPanel(
            message: _transactionsError!,
            onRetry: () => _loadTransactions(more: true),
          ),
        ),
    ];
  }

  List<Widget> _buildStores() {
    if (_storesLoading && _stores.isEmpty) {
      return const [Center(child: CircularProgressIndicator())];
    }
    if (_storesError != null) {
      return [
        FinancialErrorPanel(message: _storesError!, onRetry: _loadStores),
      ];
    }
    if (_stores.isEmpty) {
      return const [
        ACard(
          child: Text(
            'Bạn chưa có cửa hàng quen dùng.',
            style: SampleA.caption,
          ),
        ),
      ];
    }
    return [
      for (final item in _stores)
        Builder(
          builder: (context) {
            final store = item['store'] is Map
                ? Map<String, dynamic>.from(item['store'] as Map)
                : item;
            return Card(
              elevation: 0,
              margin: const EdgeInsets.only(bottom: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              child: ListTile(
                leading: const Icon(
                  LucideIcons.store,
                  color: Color(0xFF0E6BA8),
                ),
                title: Text(
                  (store['name'] ?? store['storeName'] ?? 'Cửa hàng')
                      .toString(),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text((store['address'] ?? '').toString()),
                trailing: const Icon(LucideIcons.chevronRight, size: 17),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => StoreCatalogScreen(store: store),
                  ),
                ),
              ),
            );
          },
        ),
    ];
  }

  Widget _moneyTile(
    String title,
    num amount, {
    String? subtitle,
    IconData icon = LucideIcons.receiptText,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: ACard(
      child: Row(
        children: [
          Icon(icon, size: 20, color: const Color(0xFF0E6BA8)),
          const SizedBox(width: 10),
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
          Text(
            CurrencyFormatter.format(amount),
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
        ],
      ),
    ),
  );

  static num _number(dynamic value) =>
      value is num ? value : num.tryParse(value?.toString() ?? '') ?? 0;
  static String _formatDate(dynamic value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    return date == null ? value.toString() : formatVietnamDateTime(date);
  }

  static IconData _transactionIcon(String? type) => switch (type) {
    'DEPOSIT_REFUND' => LucideIcons.landmark,
    'ORDER_REFUND' => LucideIcons.undo2,
    _ => LucideIcons.shoppingBag,
  };
}
