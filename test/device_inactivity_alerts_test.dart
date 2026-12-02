import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_order_button/models/device_model.dart';
import 'package:smart_order_button/providers/device_provider.dart';
import 'package:smart_order_button/providers/notification_provider.dart';
import 'package:smart_order_button/providers/user_provider.dart';
import 'package:smart_order_button/widgets/devices/device_card.dart';
import 'package:smart_order_button/widgets/modals/notification_sheet.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('DeviceModel inactivity & heartbeat thresholds', () {
    test('marks heartbeat stale after 2 minutes and formats Vietnamese summary', () {
      final now = DateTime.utc(2026, 12, 2, 12, 0, 0);
      final stale = DeviceModel.fromJson({
        'deviceId': 'SOB-000101',
        'buttonName': 'Nút Nước Bếp',
        'status': 'ACTIVE',
        'batteryLevel': 88,
        'isPaired': true,
        'canOrder': true,
        'lastSeenAt': now.subtract(const Duration(minutes: 8)).toIso8601String(),
      });

      expect(stale.isHeartbeatStale(now), isTrue);
      expect(stale.inactivitySummary(now), 'Mất tín hiệu 8 phút');
      expect(stale.needsActivityAttention(now), isTrue);
    });

    test('detects prolonged 24h inactivity without breaking mock fixtures lacking timestamps', () {
      final now = DateTime.utc(2026, 12, 2, 12, 0, 0);

      final timelessMock = DeviceModel.fromJson({
        'deviceId': 'SOB-MOCK-01',
        'status': 'ACTIVE',
        'inventoryState': 'IN_CUSTOMER_CUSTODY',
        'rentalStatus': 'ACTIVE',
        'storeId': 'store-1',
        'canOrder': true,
      });
      expect(timelessMock.isPairedAndOnline, isTrue);
      expect(timelessMock.isProlongedInactive(now), isFalse);

      final inactiveTwoDays = DeviceModel.fromJson({
        'deviceId': 'SOB-000102',
        'buttonName': 'Nút Bình Gas',
        'status': 'ACTIVE',
        'inventoryState': 'IN_CUSTOMER_CUSTODY',
        'rentalStatus': 'ACTIVE',
        'storeId': 'store-1',
        'canOrder': true,
        'batteryLevel': 75,
        'updatedAt': now.subtract(const Duration(hours: 50)).toIso8601String(),
      });
      expect(inactiveTwoDays.isProlongedInactive(now), isTrue);
      expect(inactiveTwoDays.inactivitySummary(now), 'Không hoạt động 2 ngày');
      expect(inactiveTwoDays.needsActivityAttention(now), isTrue);
    });
  });

  group('DeviceProvider watchdog & NotificationProvider proactive alerts', () {
    test('generates offline, 24h inactive, low-battery & fault notifications and auto-clears on recovery', () async {
      final notifProvider = NotificationProvider();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final t0 = DateTime.now();
      final onlinePaired = DeviceModel(
        id: 'SOB-LIVE-01',
        name: 'Nút Lavie Phòng Khách',
        room: 'Phòng khách',
        product: 'Nước Lavie 19L',
        price: '65.000đ',
        battery: 18,
        reportedBattery: 18,
        status: DeviceStatus.warning,
        paired: true,
        canOrder: true,
        lastSeenAt: t0.subtract(const Duration(seconds: 30)),
      );
      final dormantPaired = DeviceModel(
        id: 'SOB-DORMANT-02',
        name: 'Nút Gas Nhà Bếp',
        room: 'Nhà bếp',
        product: 'Gas Petrolimex 12kg',
        price: '420.000đ',
        battery: 92,
        reportedBattery: 92,
        status: DeviceStatus.online,
        paired: true,
        canOrder: true,
        updatedAt: t0.subtract(const Duration(hours: 30)),
      );

      final deviceProvider = DeviceProvider(
        initialDevices: [onlinePaired, dormantPaired],
      );

      // 1) Initial check: SOB-LIVE-01 has low battery (18%), SOB-DORMANT-02 is > 24h inactive
      deviceProvider.evaluateDevicesLiveness(now: t0);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(
        notifProvider.notifications.any(
          (n) => n.id == 'dev_lowbat_SOB-LIVE-01' && n.type == 'LOW_BATTERY',
        ),
        isTrue,
      );
      expect(
        notifProvider.notifications.any(
          (n) =>
              n.id == 'dev_inactive_SOB-DORMANT-02' &&
              n.type == 'DEVICE_INACTIVE',
        ),
        isTrue,
      );

      // 2) Advance clock 5 minutes (> 2 min TTL): SOB-LIVE-01 transitions to offline & triggers DEVICE_OFFLINE
      final t5Min = t0.add(const Duration(minutes: 5));
      final changed = deviceProvider.evaluateDevicesLiveness(now: t5Min);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(changed, isTrue);
      expect(
        deviceProvider.getDeviceById('SOB-LIVE-01')!.isOffline,
        isTrue,
      );
      expect(
        notifProvider.notifications.any(
          (n) =>
              n.id == 'dev_offline_SOB-LIVE-01' && n.type == 'DEVICE_OFFLINE',
        ),
        isTrue,
      );

      // 3) Device recovers with fresh heartbeat & 95% battery -> offline & low-battery alerts auto-resolve
      await deviceProvider.markDevicePaired(
        'SOB-LIVE-01',
        battery: 95,
        lastSeenAt: DateTime.now(),
        online: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(
        notifProvider.notifications.any((n) => n.id == 'dev_offline_SOB-LIVE-01'),
        isFalse,
      );
      expect(
        notifProvider.notifications.any((n) => n.id == 'dev_lowbat_SOB-LIVE-01'),
        isFalse,
      );

      // 4) Realtime hardware fault alert via Socket hook
      await notifProvider.handleRealtimeDeviceFault({
        'deviceId': 'SOB-LIVE-01',
        'buttonName': 'Nút Lavie Phòng Khách',
        'alertType': 'BUTTON_STUCK',
      });
      expect(
        notifProvider.notifications.any(
          (n) =>
              n.type == 'DEVICE_FAULT_ALERT' &&
              n.deviceId == 'SOB-LIVE-01' &&
              n.title.contains('kẹt nút'),
        ),
        isTrue,
      );

      deviceProvider.dispose();
      notifProvider.dispose();
    });
  });

  testWidgets(
    'NotificationSheet & DeviceCard render inactivity alerts cleanly at 320px @ 1.6x and route to Devices tab',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final notifProvider = NotificationProvider();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await notifProvider.syncDeviceHealthAlerts(
        [
          DeviceModel(
            id: 'SOB-UI-09',
            name: 'Nút Nước Tinh Khiết',
            room: 'Phòng ăn',
            product: 'Bình Vĩnh Hảo 20L',
            price: '68.000đ',
            battery: 15,
            reportedBattery: 15,
            status: DeviceStatus.offline,
            paired: true,
            canOrder: true,
            lastSeenAt: DateTime.now().subtract(const Duration(minutes: 12)),
          ),
        ],
      );

      int? switchedTab;
      final userProv = UserProvider();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<NotificationProvider>.value(
              value: notifProvider,
            ),
            ChangeNotifierProvider<UserProvider>.value(value: userProv),
          ],
          child: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 720),
              textScaler: TextScaler.linear(1.6),
            ),
            child: MaterialApp(
              home: Scaffold(
                body: Column(
                  children: [
                    const DeviceCard(
                      id: 'SOB-UI-09',
                      name: 'Nút Nước Tinh Khiết',
                      room: 'Phòng ăn',
                      product: 'Bình Vĩnh Hảo 20L',
                      price: '68.000đ',
                      batteryLevel: 15,
                      isOnline: false,
                      isPaired: true,
                      inactivityText: 'Mất tín hiệu 12 phút',
                    ),
                    Expanded(
                      child: NotificationSheet(
                        onSwitchTab: (idx) => switchedTab = idx,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Mất tín hiệu 12 phút'), findsOneWidget);
      expect(find.text('Kiểm tra nút'), findsWidgets);

      await tester.scrollUntilVisible(
        find.text('Kiểm tra nút').first,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('Kiểm tra nút').first);
      await tester.pump(const Duration(milliseconds: 250));
      expect(switchedTab, 1);

      notifProvider.dispose();
    },
  );
}
