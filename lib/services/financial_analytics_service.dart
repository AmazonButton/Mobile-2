import '../models/financial_analytics.dart';
import 'api_client.dart';
import 'api_config.dart';

typedef FinancialGet =
    Future<dynamic> Function(String path, {Map<String, dynamic>? queryParams});

class FinancialAnalyticsService {
  final FinancialGet _get;

  FinancialAnalyticsService({FinancialGet? get})
    : _get = get ?? ApiClient().get;

  Map<String, dynamic> _rangeQuery(
    FinancialDateRange range, {
    bool refresh = false,
    bool includeGroupBy = true,
  }) => {
    'fromDate': range.fromQuery,
    'toDate': range.toQuery,
    if (includeGroupBy) 'groupBy': range.groupByQuery,
    if (refresh) 'refresh': true,
  };

  Future<FinancialPayload> getCustomerCashflow(
    FinancialDateRange range, {
    bool refresh = false,
  }) async => FinancialPayload.fromResponse(
    await _get(
      ApiConfig.customerCashflow,
      queryParams: _rangeQuery(range, refresh: refresh),
    ),
  );

  Future<FinancialPayload> getStoreCashflow(
    FinancialDateRange range, {
    bool refresh = false,
  }) async => FinancialPayload.fromResponse(
    await _get(
      ApiConfig.storeCashflow,
      queryParams: _rangeQuery(range, refresh: refresh),
    ),
  );

  Future<FinancialPayload> getAdminCashflow(
    FinancialDateRange range, {
    bool refresh = false,
  }) async => FinancialPayload.fromResponse(
    await _get(
      ApiConfig.adminCashflow,
      queryParams: _rangeQuery(range, refresh: refresh),
    ),
  );

  Future<FinancialPage> getCustomerTransactions(
    FinancialDateRange range, {
    int page = 1,
    String? type,
    String? paymentMethod,
    bool refresh = false,
  }) => _page(
    ApiConfig.customerCashflowTransactions,
    range,
    page: page,
    refresh: refresh,
    filters: {'type': type, 'paymentMethod': paymentMethod},
  );

  Future<FinancialPage> getStoreLedger(
    FinancialDateRange range, {
    int page = 1,
    String? type,
    bool refresh = false,
  }) => _page(
    ApiConfig.storeCashflowLedger,
    range,
    page: page,
    refresh: refresh,
    filters: {'type': type},
  );

  Future<FinancialPage> getStoreWithdrawals(
    FinancialDateRange range, {
    int page = 1,
    String? status,
    bool refresh = false,
  }) => _page(
    ApiConfig.storeCashflowWithdrawals,
    range,
    page: page,
    refresh: refresh,
    filters: {'status': status},
  );

  Future<FinancialPage> getStoreCash(
    FinancialDateRange range, {
    int page = 1,
    bool refresh = false,
  }) => _page(
    ApiConfig.storeCashflowStoreCash,
    range,
    page: page,
    refresh: refresh,
  );

  Future<FinancialPage> getReconciliation(
    FinancialDateRange range, {
    required String type,
    int page = 1,
    bool refresh = false,
  }) => _page(
    ApiConfig.adminReconciliation,
    range,
    page: page,
    refresh: refresh,
    filters: {'type': type},
  );

  Future<FinancialPayload> getSubscriptionOverview({
    bool refresh = false,
  }) async => FinancialPayload.fromResponse(
    await _get(
      ApiConfig.adminStoreSubscriptionsOverview,
      queryParams: {if (refresh) 'refresh': true},
    ),
  );

  Future<FinancialPage> _page(
    String path,
    FinancialDateRange range, {
    required int page,
    bool refresh = false,
    Map<String, dynamic> filters = const {},
  }) async {
    final response = await _get(
      path,
      queryParams: {
        ..._rangeQuery(range, refresh: refresh, includeGroupBy: false),
        'page': page,
        'pageSize': 20,
        for (final entry in filters.entries)
          if (entry.value != null && entry.value.toString().isNotEmpty)
            entry.key: entry.value,
      },
    );
    return FinancialPage.fromResponse(response, requestedPage: page);
  }
}
