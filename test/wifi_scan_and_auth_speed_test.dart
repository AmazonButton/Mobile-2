import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_order_button/providers/address_provider.dart';
import 'package:smart_order_button/providers/device_provider.dart';
import 'package:smart_order_button/providers/notification_provider.dart';
import 'package:smart_order_button/providers/order_provider.dart';
import 'package:smart_order_button/providers/user_provider.dart';
import 'package:smart_order_button/screens/dashboard_screen.dart';
import 'package:smart_order_button/screens/home_screen.dart';
import 'package:smart_order_button/screens/signup_screen.dart';
import 'package:smart_order_button/services/api_client.dart';
import 'package:smart_order_button/services/ble_gatt_wifi_helper.dart';
import 'package:smart_order_button/widgets/modals/wifi_provisioning_sheet.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ApiClient().clearTokens();
  });

  tearDown(() {
    ApiClient().testClient = http.Client();
  });

  test('BleGattWifiHelper.parseWifiScanPayload parses CSV, JSON, and filters SoftAP', () {
    expect(
      BleGattWifiHelper.parseWifiScanPayload(
        'NhaMinh_2.4G, Cafe_FPT, SMARTORDER_SETUP_0001, SOB-8829, NhaMinh_2.4G',
      ),
      equals(['NhaMinh_2.4G', 'Cafe_FPT']),
    );

    expect(
      BleGattWifiHelper.parseWifiScanPayload(
        '[{"ssid":"PhongKhach_2.4G","rssi":-52},{"ssid":"Tang2_5G","rssi":-60}]',
      ),
      equals(['PhongKhach_2.4G', 'Tang2_5G']),
    );
  });

  testWidgets(
    'WifiProvisioningSheet displays nearby Wi-Fi networks, selects 2.4GHz, and blocks 5GHz',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => WifiProvisioningSheet.show(
                  context: context,
                  deviceId: 'SOB-000052',
                  initialNetworks: const [
                    'GiaDinh_2.4G',
                    'QuanCafe_Free',
                    'GiaDinh_5G',
                  ],
                ),
                child: const Text('Open Wifi'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Wifi'));
      await tester.pumpAndSettle();

      expect(find.text('Mạng Wi-Fi xung quanh'), findsOneWidget);
      expect(find.text('Quét lại'), findsOneWidget);
      expect(find.text('GiaDinh_2.4G'), findsWidgets);
      expect(find.text('QuanCafe_Free'), findsOneWidget);
      expect(find.text('GiaDinh_5G'), findsOneWidget);

      // Selecting another 2.4GHz nearby network updates SSID field
      await tester.tap(find.text('QuanCafe_Free'));
      await tester.pumpAndSettle();
      final ssidField = tester.widget<TextFormField>(
        find.byType(TextFormField).first,
      );
      expect(ssidField.controller?.text, 'QuanCafe_Free');

      // Tapping a 5GHz network warns and keeps the valid 2.4GHz SSID
      await tester.tap(find.text('GiaDinh_5G'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('5GHz'),
        findsWidgets,
      );
      expect(ssidField.controller?.text, 'QuanCafe_Free');
    },
  );

  testWidgets(
    'SignUpScreen registers email and enters DashboardScreen directly without forcing button pairing or tour blocker',
    (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      ApiClient().testClient = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/auth/register')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'accessToken': 'reg-access-token',
                'refreshToken': 'reg-refresh-token',
                'user': {
                  'id': '99',
                  'fullName': 'Nguyễn Thành Tài',
                  'email': 'tai@example.com',
                  'role': 'CUSTOMER',
                },
              },
            }),
            201,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({'success': true, 'data': []}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final deviceProvider = DeviceProvider();
      final orderProvider = OrderProvider();
      final userProvider = UserProvider();
      final addressProvider = AddressProvider();
      final notificationProvider = NotificationProvider();
      addTearDown(() {
        deviceProvider.dispose();
        orderProvider.dispose();
        userProvider.dispose();
        addressProvider.dispose();
        notificationProvider.dispose();
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: deviceProvider),
            ChangeNotifierProvider.value(value: orderProvider),
            ChangeNotifierProvider.value(value: userProvider),
            ChangeNotifierProvider.value(value: addressProvider),
            ChangeNotifierProvider.value(value: notificationProvider),
          ],
          child: const MaterialApp(home: SignUpScreen(initialStep: 1)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('CÀI ĐẶT THIẾT BỊ'), findsNothing);
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Nguyễn Thành Tài');
      await tester.enterText(fields.at(1), 'tai@example.com');
      await tester.pump();
      await tester.enterText(fields.at(4), 'Password123!');
      await tester.enterText(fields.at(5), 'Password123!');
      await tester.pump();

      final submitBtn = find.text('Đăng ký bằng Email');
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      // Lands directly inside DashboardScreen (Home) without Step 3 BLE pairing or spotlight blocker
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.text('Đánh thức thiết bị của bạn'), findsNothing);
      expect(find.text('Làm quen với SmartOrder'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'HomeScreen loads devices and orders immediately in parallel without waiting on /auth/me',
    (tester) async {
      await ApiClient().setTokens(accessToken: 'fast-token');
      final slowAuthMe = Completer<http.Response>();
      var devicesRequestedBeforeAuthMeDone = false;
      var ordersRequestedBeforeAuthMeDone = false;

      ApiClient().testClient = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/auth/me')) {
          return slowAuthMe.future;
        }
        if (path.endsWith('/devices')) {
          devicesRequestedBeforeAuthMeDone = !slowAuthMe.isCompleted;
          return http.Response(
            jsonEncode({'success': true, 'data': []}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (path.endsWith('/orders')) {
          ordersRequestedBeforeAuthMeDone = !slowAuthMe.isCompleted;
          return http.Response(
            jsonEncode({'success': true, 'data': []}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({'success': true, 'data': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final deviceProvider = DeviceProvider();
      final orderProvider = OrderProvider();
      final userProvider = UserProvider();
      final addressProvider = AddressProvider();
      final notificationProvider = NotificationProvider();
      addTearDown(() {
        deviceProvider.dispose();
        orderProvider.dispose();
        userProvider.dispose();
        addressProvider.dispose();
        notificationProvider.dispose();
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: deviceProvider),
            ChangeNotifierProvider.value(value: orderProvider),
            ChangeNotifierProvider.value(value: userProvider),
            ChangeNotifierProvider.value(value: addressProvider),
            ChangeNotifierProvider.value(value: notificationProvider),
          ],
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(devicesRequestedBeforeAuthMeDone, isTrue);
      expect(ordersRequestedBeforeAuthMeDone, isTrue);

      slowAuthMe.complete(
        http.Response(
          jsonEncode({
            'success': true,
            'data': {'id': '1', 'role': 'CUSTOMER', 'fullName': 'Tris'},
          }),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
