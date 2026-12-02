import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_order_button/models/customer_button_contract.dart';
import 'package:smart_order_button/models/device_model.dart';
import 'package:smart_order_button/providers/address_provider.dart';
import 'package:smart_order_button/providers/device_provider.dart';
import 'package:smart_order_button/providers/user_provider.dart';
import 'package:smart_order_button/screens/device_detail_screen.dart';
import 'package:smart_order_button/screens/devices_screen.dart';
import 'package:smart_order_button/screens/home/widgets/home_smart_buttons_grid.dart';
import 'package:smart_order_button/screens/profile_screen.dart';
import 'package:smart_order_button/services/api_client.dart';
import 'package:smart_order_button/services/customer_buttons_api_service.dart';
import 'package:smart_order_button/services/devices_api_service.dart';
import 'package:smart_order_button/widgets/devices/device_card.dart';
import 'package:smart_order_button/widgets/devices/smart_button_card.dart';

http.Response _jsonResponse(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

class _StubDevicesApiService implements DevicesApiService {
  List<DeviceModel> serverDevices = [];
  final List<String> unclaimedIds = [];
  final Set<String> failUnclaimIds = {};

  @override
  Future<List<DeviceModel>> getDevices({
    String? status,
    String? search,
    bool includeCustomerUsage = true,
  }) async {
    return List<DeviceModel>.from(serverDevices);
  }

  @override
  Future<Map<String, dynamic>> unclaimDevice(String deviceId) async {
    if (failUnclaimIds.contains(deviceId)) {
      throw Exception('Nút đang trong hợp đồng thuê');
    }
    unclaimedIds.add(deviceId);
    serverDevices.removeWhere((d) => d.id == deviceId);
    return {'success': true, 'deviceId': deviceId};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final api = ApiClient();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await api.setTokens(accessToken: 'test-token');
  });

  tearDown(() async {
    api.testClient = http.Client();
    await api.clearTokens();
  });

  testWidgets('DeviceDetailScreen sticky footer stays at bottom without hiding body', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    api.testClient = MockClient((req) async => _jsonResponse({'success': true, 'data': []}));

    final pairedDevice = DeviceModel.fromJson({
      'deviceId': 'SOB-DETAIL-1',
      'buttonName': 'Nút Bếp Test',
      'roomLocation': 'Bếp',
      'wifiSsid': 'Home_2.4G',
      'batteryLevel': 92,
      'status': 'ACTIVE',
      'products': [
        {
          'productId': 'p1',
          'price': 420000,
          'product': {'name': 'Bình Gas Petrolimex', 'price': 420000},
        },
      ],
    });

    final devProv = DeviceProvider(initialDevices: [pairedDevice]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: devProv),
          ChangeNotifierProvider(create: (_) => AddressProvider()),
        ],
        child: const MaterialApp(
          home: DeviceDetailScreen(
            deviceId: 'SOB-DETAIL-1',
            deviceName: 'Nút Bếp Test',
            room: 'Bếp',
            productName: 'Bình Gas Petrolimex',
            productPrice: '420000',
            battery: 92,
            wifiSsid: 'Home_2.4G',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.descendant(of: find.byType(AppBar), matching: find.text('Nút Bếp Test')), findsOneWidget);
    expect(find.text('Sẵn sàng 1 chạm'), findsOneWidget);
    expect(find.text('92%'), findsOneWidget);
    expect(find.text('Đặt 1 chạm'), findsOneWidget);

    final titleY = tester
        .getTopLeft(
          find.descendant(of: find.byType(AppBar), matching: find.text('Nút Bếp Test')),
        )
        .dy;
    final ctaY = tester.getTopLeft(find.text('Đặt 1 chạm')).dy;
    expect(titleY, lessThan(150));
    expect(ctaY, greaterThan(750));

    await tester.pumpWidget(const SizedBox.shrink());
    devProv.dispose();
  });

  test('Unpaired DB records stay non-paired until Wi-Fi or BLE pair exists', () {
    final noise = DeviceModel.fromJson({
      'deviceId': 'noise-1',
      'buttonName': 'iuts',
      'status': 'ACTIVE',
      'batteryLevel': 87,
      'products': [
        {
          'productId': 'p1',
          'price': 555000,
          'product': {'name': 'GAS', 'price': 555000},
        },
      ],
    });
    expect(noise.isHardwarePaired, isFalse);
    expect(noise.isPairedAndOnline, isFalse);

    final inactive = DeviceModel.fromJson({
      'deviceId': 'noise-2',
      'buttonName': 'OTA',
      'status': 'INACTIVE',
      'wifiSsid': 'OfficeWifi',
      'batteryLevel': 100,
    });
    expect(inactive.isOffline, isTrue);
    expect(inactive.isPairedAndOnline, isFalse);

    final pairedReady = DeviceModel.fromJson({
      'deviceId': 'real-1',
      'buttonName': 'Nút Bình Nước',
      'status': 'ACTIVE',
      'wifiSsid': 'HomeWifi',
      'batteryLevel': 88,
    });
    expect(pairedReady.isHardwarePaired, isTrue);
    expect(pairedReady.isPairedAndOnline, isTrue);
  });

  testWidgets('Unpaired SmartButtonCard and DeviceCard do not fake 100% battery', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SmartButtonCard(
                id: 'noise-1',
                name: 'iuts',
                product: 'GAS',
                price: '555000',
                battery: 100,
                isPaired: false,
                isOnline: true,
              ),
              DeviceCard(
                id: 'noise-2',
                name: 'OTA',
                room: 'Khu bếp',
                product: 'Nước Lavie',
                price: '30000',
                batteryLevel: 100,
                isPaired: false,
                isOnline: true,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('100%'), findsNothing);
    expect(find.textContaining('Pin 100%'), findsNothing);
    expect(find.text('Chưa pair'), findsAtLeastNWidgets(1));
    expect(find.text('Chưa ghép nối'), findsOneWidget);
  });

  test('DeviceProvider persists local BLE pairing and supports batch noise removal', () async {
    final stubApi = _StubDevicesApiService();
    stubApi.serverDevices = [
      const DeviceModel(
        id: 'BLE-REAL-1',
        name: 'Nút Bếp Thật',
        room: 'Bếp',
        battery: 95,
        status: DeviceStatus.online,
      ),
      const DeviceModel(
        id: 'NOISE-1',
        name: 'iuts',
        room: 'Bếp',
        battery: 100,
        status: DeviceStatus.online,
      ),
      const DeviceModel(
        id: 'NOISE-2',
        name: 'OTA',
        room: 'Bếp',
        battery: 100,
        status: DeviceStatus.online,
      ),
    ];

    final provider = DeviceProvider(apiService: stubApi);
    await provider.markDevicePaired('BLE-REAL-1', battery: 91);
    await provider.loadDevices();

    final realBtn = provider.getDeviceById('BLE-REAL-1');
    expect(realBtn, isNotNull);
    expect(realBtn!.isHardwarePaired, isTrue);
    expect(realBtn.battery, 91);

    final batch = await provider.removeDevicesBatch(['NOISE-1', 'NOISE-2']);
    expect(batch.removed, 2);
    expect(batch.failed, 0);
    expect(provider.devices, hasLength(1));
    provider.dispose();
  });

  test('UserProvider parses emailVerifiedAt cleanly', () async {
    api.testClient = MockClient((req) async {
      if (req.url.path.endsWith('/auth/me')) {
        return _jsonResponse({
          'success': true,
          'data': {
            'id': 'u-1',
            'fullName': 'Tris Test',
            'email': 'tris@example.com',
            'role': 'CUSTOMER',
            'emailVerifiedAt': '2026-12-01T10:00:00.000Z',
          },
        });
      }
      return _jsonResponse({'success': true, 'data': []});
    });

    final userProv = UserProvider();
    await userProv.loadProfile(force: true);
    expect(userProv.emailVerified, isTrue);
    userProv.reset();
    expect(userProv.emailVerified, isFalse);
  });

  test('CustomerButtonContract & API support cancelRental and issueCashVoucher', () async {
    String? cancelledPath;
    Map<String, dynamic>? voucherBody;

    api.testClient = MockClient((req) async {
      if (req.url.path.endsWith('/rentals/7/cancel')) {
        cancelledPath = req.url.path;
        return _jsonResponse({'success': true, 'data': {'status': 'CANCELLED'}});
      }
      if (req.url.path.endsWith('/rentals/7/cash-vouchers')) {
        voucherBody = Map<String, dynamic>.from(jsonDecode(req.body) as Map);
        return _jsonResponse({
          'success': true,
          'data': {
            'rentalId': '7',
            'chargeId': '99',
            'collectingStoreId': '3',
            'voucherToken': 'CV-TOKEN-XYZ',
            'amount': 150000,
          },
        });
      }
      return _jsonResponse({'success': true, 'data': {}});
    });

    final contract = CustomerButtonContract.fromJson({
      'rentalId': '7',
      'rentalCode': 'RNT-7',
      'status': 'PENDING_PAYMENT',
      'depositAmount': 100000,
      'monthlyPrice': 50000,
      'chargeId': '99',
      'startDate': '2026-12-01T00:00:00.000Z',
      'endDate': '2027-01-01T00:00:00.000Z',
      'buttons': [],
    });

    expect(contract.canCancelBeforeHandover, isTrue);
    expect(contract.chargeId, '99');
    expect(contract.monthlyFee, 50000);

    final svc = CustomerButtonsApiService();
    await svc.cancelRental('7', reason: 'Đổi gói');
    expect(cancelledPath, endsWith('/rentals/7/cancel'));

    final voucher = await svc.issueCashVoucher(
      rentalId: '7',
      chargeId: '99',
      collectingStoreId: '3',
    );
    expect(voucherBody, {'chargeId': '99', 'collectingStoreId': '3'});
    expect(voucher['voucherToken'], 'CV-TOKEN-XYZ');
  });

  testWidgets('DevicesScreen deduplicates cards, gates unpaired battery, and batch-removes noise', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final stubApi = _StubDevicesApiService();
    stubApi.serverDevices = [
      DeviceModel.fromJson({
        'deviceId': 'paired-1',
        'buttonName': 'Nút Gas Bếp',
        'roomLocation': 'Bếp',
        'wifiSsid': 'Home_2.4G',
        'batteryLevel': 88,
        'status': 'ACTIVE',
        'products': [
          {
            'productId': 'p1',
            'price': 420000,
            'product': {'name': 'Bình Gas Petrolimex', 'price': 420000},
          },
        ],
      }),
      DeviceModel.fromJson({
        'deviceId': 'noise-1',
        'buttonName': 'iuts',
        'roomLocation': 'Kho',
        'batteryLevel': 100,
        'status': 'ACTIVE',
        'products': [
          {
            'productId': 'p2',
            'price': 555000,
            'product': {'name': 'GAS', 'price': 555000},
          },
        ],
      }),
    ];

    final provider = DeviceProvider(
      apiService: stubApi,
      initialDevices: List<DeviceModel>.from(stubApi.serverDevices),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: provider),
          ChangeNotifierProvider(create: (_) => AddressProvider()),
        ],
        child: const MaterialApp(home: DevicesScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(DeviceCard), findsNWidgets(2));
    expect(find.byType(SmartButtonCard), findsNothing);
    expect(find.text('Nút Gas Bếp'), findsOneWidget);
    expect(find.text('Tất cả (2)'), findsOneWidget);
    expect(find.text('Đã ghép nối (1)'), findsOneWidget);
    expect(find.text('Chưa ghép nối (1)'), findsOneWidget);
    expect(find.text('Chưa ghép nối'), findsOneWidget);
    expect(find.textContaining('Pin 88%'), findsOneWidget);
    expect(find.textContaining('Pin 100%'), findsNothing);

    await tester.tap(find.text('Dọn nút nhiễu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gỡ (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gỡ 1 nút'));
    await tester.pumpAndSettle();

    expect(stubApi.unclaimedIds, ['noise-1']);
    expect(find.byType(DeviceCard), findsOneWidget);
    expect(find.text('iuts'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    provider.dispose();
  });

  testWidgets('HomeSmartButtonsGrid handles narrow 360px & textScale 2.0 with zero overflow', (tester) async {
    for (final scale in [1.0, 2.0]) {
      tester.view.physicalSize = const Size(360, 1000);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(360, 1000),
              textScaler: TextScaler.linear(scale),
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: HomeSmartButtonsGrid(
                  devices: [
                    DeviceModel.fromJson({
                      'deviceId': 'p1',
                      'buttonName': 'Nút Gas',
                      'wifiSsid': 'HomeWifi',
                      'batteryLevel': 90,
                      'status': 'ACTIVE',
                      'products': [
                        {
                          'productId': '1',
                          'price': 420000,
                          'product': {'name': 'Bình Gas', 'price': 420000},
                        },
                      ],
                    }),
                    DeviceModel.fromJson({
                      'deviceId': 'u1',
                      'buttonName': 'iuts',
                      'batteryLevel': 100,
                      'status': 'ACTIVE',
                      'products': [
                        {
                          'productId': '2',
                          'price': 555000,
                          'product': {'name': 'GAS', 'price': 555000},
                        },
                      ],
                    }),
                  ],
                  onManage: () {},
                  onAddDevice: () {},
                  onDeviceOrder: (_) {},
                  onDeviceSettings: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('ProfileScreen exposes avatar picker tooltip and verified email pill', (tester) async {
    api.testClient = MockClient((req) async {
      if (req.url.path.endsWith('/auth/me')) {
        return _jsonResponse({
          'success': true,
          'data': {
            'id': 'u-99',
            'fullName': 'Tris Account',
            'email': 'tris@smartorder.vn',
            'role': 'CUSTOMER',
            'emailVerifiedAt': '2026-12-01T10:00:00.000Z',
          },
        });
      }
      return _jsonResponse({'success': true, 'data': []});
    });

    final userProv = UserProvider();
    await userProv.loadProfile(force: true);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: userProv),
          ChangeNotifierProvider(create: (_) => AddressProvider()),
        ],
        child: const MaterialApp(home: ProfileScreen(showBackButton: false)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Đổi ảnh đại diện'), findsOneWidget);
    expect(find.text('Đã xác minh'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('Store A activated rental button hydrates storeName and marks paired ready', () {
    final storeActivated = DeviceModel.fromJson({
      'deviceId': 'SOB-STORE-A-01',
      'buttonName': 'Nút Gas Bếp',
      'status': 'ACTIVE',
      'inventoryState': 'IN_CUSTOMER_CUSTODY',
      'rentalStatus': 'ACTIVE',
      'canOrder': true,
      'batteryLevel': 92,
      'storeId': 'store-a-1',
      'store': {
        'storeId': 'store-a-1',
        'storeName': 'Cửa hàng A',
      },
      'products': [
        {
          'productId': 'prod-lavie',
          'price': 65000,
          'product': {'name': 'Nước Lavie 20L', 'price': 65000},
        },
      ],
    });

    expect(storeActivated.storeId, 'store-a-1');
    expect(storeActivated.storeName, 'Cửa hàng A');
    expect(storeActivated.product, 'Nước Lavie 20L');
    expect(storeActivated.isHardwarePaired, isTrue);
    expect(storeActivated.canOrder, isTrue);
  });

  test('DeviceProvider.markDevicePaired upserts newly claimed Store A device immediately', () async {
    SharedPreferences.setMockInitialValues({});
    final stubApi = _StubDevicesApiService();
    final provider = DeviceProvider(apiService: stubApi);
    await provider.loadDevices();
    expect(provider.devices, isEmpty);

    final claimed = DeviceModel.fromJson({
      'deviceId': 'SOB-STORE-A-99',
      'buttonName': 'Nút Bình Gas Store A',
      'status': 'ACTIVE',
      'inventoryState': 'IN_CUSTOMER_CUSTODY',
      'rentalStatus': 'ACTIVE',
      'canOrder': true,
      'batteryLevel': 96,
      'storeId': 'store-a-1',
      'store': {
        'storeId': 'store-a-1',
        'storeName': 'Cửa hàng A',
      },
      'products': [
        {
          'productId': 'prod-gas',
          'price': 420000,
          'product': {'name': 'Bình Gas 12kg', 'price': 420000},
        },
      ],
    });

    await provider.markDevicePaired('SOB-STORE-A-99', device: claimed);

    final synced = provider.getDeviceById('SOB-STORE-A-99');
    expect(synced, isNotNull);
    expect(synced!.storeId, 'store-a-1');
    expect(synced.storeName, 'Cửa hàng A');
    expect(synced.product, 'Bình Gas 12kg');
    expect(synced.isHardwarePaired, isTrue);
  });

  testWidgets('Unpaired DeviceCard renders Ghep noi CTA and hides it when paired', (tester) async {
    bool pairTapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              DeviceCard(
                id: 'SOB-PAIR-1',
                name: 'Nút Mới Nhận',
                room: 'Bếp',
                product: 'Bình Gas',
                price: '555.000đ',
                batteryLevel: 90,
                storeName: 'Cửa hàng A',
                isPaired: false,
                isOnline: false,
                onPair: () => pairTapped = true,
              ),
              const DeviceCard(
                id: 'SOB-PAIR-2',
                name: 'Nút Đã Ghép',
                room: 'Bếp',
                product: 'Bình Gas',
                price: '555.000đ',
                batteryLevel: 90,
                storeName: 'Cửa hàng A',
                isPaired: true,
                isOnline: true,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cửa hàng A'), findsNWidgets(2));
    expect(find.text('Ghép nối'), findsOneWidget);
    await tester.tap(find.text('Ghép nối'));
    await tester.pump();
    expect(pairTapped, isTrue);
  });
}
