enum CashflowGroupBy { day, week, month, year }

class FinancialDateRange {
  final DateTime from;
  final DateTime to;
  final CashflowGroupBy groupBy;

  const FinancialDateRange({
    required this.from,
    required this.to,
    required this.groupBy,
  });

  factory FinancialDateRange.last30Days({
    DateTime? now,
    bool customer = false,
  }) {
    final today = _dateOnly(now ?? DateTime.now());
    final from = today.subtract(const Duration(days: 29));
    return FinancialDateRange(
      from: from,
      to: today,
      groupBy: customer ? CashflowGroupBy.week : CashflowGroupBy.day,
    );
  }

  factory FinancialDateRange.fromSelection(
    DateTime from,
    DateTime to, {
    required bool customer,
  }) {
    final start = _dateOnly(from);
    final end = _dateOnly(to);
    final days = end.difference(start).inDays + 1;
    final groupBy = customer
        ? (days <= 90
              ? CashflowGroupBy.week
              : days <= 730
              ? CashflowGroupBy.month
              : CashflowGroupBy.year)
        : (days <= 31
              ? CashflowGroupBy.day
              : days <= 90
              ? CashflowGroupBy.week
              : days <= 730
              ? CashflowGroupBy.month
              : CashflowGroupBy.year);
    return FinancialDateRange(from: start, to: end, groupBy: groupBy);
  }

  static DateTime _dateOnly(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  String get fromQuery => _queryDate(from);
  String get toQuery => _queryDate(to);
  String get groupByQuery => groupBy.name;

  static String _queryDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}

class FinancialPayload {
  final Map<String, dynamic> values;
  final String timezone;
  final DateTime? asOf;
  final DateTime? periodFrom;
  final DateTime? periodToExclusive;

  const FinancialPayload({
    required this.values,
    required this.timezone,
    this.asOf,
    this.periodFrom,
    this.periodToExclusive,
  });

  factory FinancialPayload.fromResponse(dynamic response) {
    if (response is! Map) {
      throw const FormatException('Phản hồi thống kê không hợp lệ.');
    }
    final root = Map<String, dynamic>.from(response);
    final rawData = root['data'];
    final data = rawData is Map ? Map<String, dynamic>.from(rawData) : root;
    final boundary = data['periodBoundary'] is Map
        ? Map<String, dynamic>.from(data['periodBoundary'] as Map)
        : const <String, dynamic>{};
    return FinancialPayload(
      values: data,
      timezone: (data['timezone'] ?? '+07:00').toString(),
      asOf: _parseDate(data['asOf']),
      periodFrom: _parseDate(boundary['from']),
      periodToExclusive: _parseDate(boundary['toExclusive']),
    );
  }

  dynamic at(String path) {
    dynamic current = values;
    for (final part in path.split('.')) {
      if (current is! Map || !current.containsKey(part)) return null;
      current = current[part];
    }
    return current;
  }

  num money(String path, {bool required = false}) {
    final value = at(path);
    if (value is num) return value;
    final parsed = num.tryParse(value?.toString() ?? '');
    if (parsed != null) return parsed;
    if (required) {
      throw FormatException('Thiếu hoặc sai dữ liệu tiền: $path');
    }
    return 0;
  }

  /// Aggregate ADMIN fields may be scalar or wrapped in an amount object.
  num groupMoney(String path, {bool required = false}) {
    final value = at(path);
    if (value is Map) {
      final nested = value['totalAmount'] ?? value['amount'];
      if (nested is num) return nested;
      final parsed = num.tryParse(nested?.toString() ?? '');
      if (parsed != null) return parsed;
    }
    return money(path, required: required);
  }

  List<Map<String, dynamic>> rows(String path) {
    final value = at(path);
    if (value == null) return const [];
    if (value is! List) throw FormatException('Danh sách $path không hợp lệ.');
    return value
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  num get customerPendingRefund =>
      money('orderRefunds.pendingVerificationAmount', required: true) +
      money('orderRefunds.processingAmount', required: true) +
      money('deposits.refundReservedAmount', required: true) +
      money('bankVerification.pendingRefundAmount', required: true);

  num get storeServiceCosts =>
      money('serviceCosts.subscriptionPayosAmount') +
      money('serviceCosts.subscriptionWalletAmount') +
      money('serviceCosts.rentalFeeByStoreAmount');

  static DateTime? _parseDate(dynamic value) {
    if (value == null) return null;
    return DateTime.tryParse(value.toString());
  }
}

class FinancialPage {
  final List<Map<String, dynamic>> items;
  final int page;
  final int pageSize;
  final bool hasNextPage;

  const FinancialPage({
    required this.items,
    required this.page,
    required this.pageSize,
    required this.hasNextPage,
  });

  factory FinancialPage.fromResponse(
    dynamic response, {
    required int requestedPage,
    int requestedPageSize = 20,
  }) {
    if (response is! Map) {
      throw const FormatException('Phản hồi danh sách không hợp lệ.');
    }
    final root = Map<String, dynamic>.from(response);
    final rawData = root['data'];
    final data = rawData is Map
        ? Map<String, dynamic>.from(rawData)
        : <String, dynamic>{};
    final rawItems = rawData is List
        ? rawData
        : data['items'] ?? data['data'] ?? root['items'];
    if (rawItems is! List) {
      throw const FormatException('Không thể đọc danh sách tài chính.');
    }
    final rawPagination = root['pagination'] is Map
        ? root['pagination'] as Map
        : data['pagination'] is Map
        ? data['pagination'] as Map
        : data;
    int? integer(dynamic value) =>
        value is num ? value.toInt() : int.tryParse(value?.toString() ?? '');
    final page = integer(rawPagination['page']) ?? requestedPage;
    final pageSize =
        integer(rawPagination['pageSize'] ?? rawPagination['limit']) ??
        requestedPageSize;
    final totalPages = integer(rawPagination['totalPages']);
    final total = integer(
      rawPagination['totalItems'] ?? rawPagination['total'],
    );
    final hasNext = rawPagination['hasNextPage'] is bool
        ? rawPagination['hasNextPage'] as bool
        : totalPages != null
        ? page < totalPages
        : total != null
        ? page * pageSize < total
        : rawItems.length >= requestedPageSize;
    if (page != requestedPage ||
        pageSize <= 0 ||
        (hasNext && rawItems.isEmpty)) {
      throw const FormatException('Thông tin phân trang không hợp lệ.');
    }
    return FinancialPage(
      items: rawItems
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList(),
      page: page,
      pageSize: pageSize,
      hasNextPage: hasNext,
    );
  }
}

String financialRowKey(Map<String, dynamic> row) =>
    (row['transactionId'] ??
            row['ledgerId'] ??
            row['withdrawalId'] ??
            row['reconciliationId'] ??
            row['id'] ??
            row['referenceCode'] ??
            row['referenceId'] ??
            row.hashCode)
        .toString();
