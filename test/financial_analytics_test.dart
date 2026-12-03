import 'package:flutter_test/flutter_test.dart';
import 'package:smart_order_button/models/financial_analytics.dart';
import 'package:smart_order_button/services/api_config.dart';
import 'package:smart_order_button/services/financial_analytics_service.dart';

void main() {
  group('FinancialDateRange', () {
    test('uses customer grouping thresholds', () {
      final weekly = FinancialDateRange.fromSelection(
        DateTime(2026, 1, 1),
        DateTime(2026, 3, 1),
        customer: true,
      );
      final monthly = FinancialDateRange.fromSelection(
        DateTime(2026, 1, 1),
        DateTime(2026, 6, 1),
        customer: true,
      );
      final yearly = FinancialDateRange.fromSelection(
        DateTime(2023, 1, 1),
        DateTime(2026, 1, 1),
        customer: true,
      );
      expect(weekly.groupBy, CashflowGroupBy.week);
      expect(monthly.groupBy, CashflowGroupBy.month);
      expect(yearly.groupBy, CashflowGroupBy.year);
    });

    test('uses day grouping for a short store/admin range', () {
      final value = FinancialDateRange.fromSelection(
        DateTime(2026, 11, 1),
        DateTime(2026, 11, 30),
        customer: false,
      );
      expect(value.groupBy, CashflowGroupBy.day);
      expect(value.fromQuery, '2026-11-01');
      expect(value.toQuery, '2026-11-30');
    });
  });

  group('FinancialPayload', () {
    test('keeps pending refunds separate from received refunds', () {
      final payload = FinancialPayload.fromResponse({
        'data': {
          'orderRefunds': {
            'pendingVerificationAmount': 100,
            'processingAmount': 200,
          },
          'deposits': {'refundReservedAmount': 300},
          'bankVerification': {'pendingRefundAmount': 400},
          'totalReceivedBack': 5000,
        },
      });
      expect(payload.customerPendingRefund, 1000);
      expect(payload.money('totalReceivedBack', required: true), 5000);
    });

    test('throws when a required money field is missing', () {
      final payload = FinancialPayload.fromResponse({
        'data': <String, dynamic>{},
      });
      expect(
        () => payload.money('sales.realizedRevenue', required: true),
        throwsFormatException,
      );
    });

    test('adds only the three documented store service costs', () {
      final payload = FinancialPayload.fromResponse({
        'data': {
          'serviceCosts': {
            'subscriptionPayosAmount': 10,
            'subscriptionWalletAmount': 20,
            'rentalFeeByStoreAmount': 30,
            'pendingAmount': 999,
          },
        },
      });
      expect(payload.storeServiceCosts, 60);
    });

    test('reads admin aggregate groups in scalar or object form', () {
      final payload = FinancialPayload.fromResponse({
        'data': {
          'realCashInflow': {'totalAmount': 1200},
          'realCashOutflow': 450,
        },
      });
      expect(payload.groupMoney('realCashInflow', required: true), 1200);
      expect(payload.groupMoney('realCashOutflow', required: true), 450);
    });
  });

  test('service sends range, grouping and refresh contract', () async {
    String? path;
    Map<String, dynamic>? query;
    final service = FinancialAnalyticsService(
      get: (requestPath, {queryParams}) async {
        path = requestPath;
        query = queryParams;
        return {'data': <String, dynamic>{}};
      },
    );
    final range = FinancialDateRange.fromSelection(
      DateTime(2026, 11, 1),
      DateTime(2026, 11, 30),
      customer: false,
    );
    await service.getStoreCashflow(range, refresh: true);
    expect(path, ApiConfig.storeCashflow);
    expect(query, {
      'fromDate': '2026-11-01',
      'toDate': '2026-11-30',
      'groupBy': 'day',
      'refresh': true,
    });
  });

  test('paged service forwards filters and parses pagination', () async {
    Map<String, dynamic>? query;
    final service = FinancialAnalyticsService(
      get: (_, {queryParams}) async {
        query = queryParams;
        return {
          'data': {
            'items': [
              {'id': 'tx-1'},
            ],
            'page': 2,
            'pageSize': 20,
            'hasNextPage': false,
          },
        };
      },
    );
    final range = FinancialDateRange.last30Days(
      now: DateTime(2026, 12, 1),
      customer: true,
    );
    final page = await service.getCustomerTransactions(
      range,
      page: 2,
      type: 'ORDER_REFUND',
      paymentMethod: 'PAYOS',
    );
    expect(page.items.single['id'], 'tx-1');
    expect(page.hasNextPage, isFalse);
    expect(query?['page'], 2);
    expect(query?['type'], 'ORDER_REFUND');
    expect(query?['paymentMethod'], 'PAYOS');
    expect(query?['groupBy'], isNull);
  });
}
