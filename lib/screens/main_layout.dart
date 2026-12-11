import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import '../models/notification_item.dart';
import '../providers/notification_provider.dart';
import '../providers/order_provider.dart';
import '../providers/user_provider.dart';
import '../widgets/app_motion.dart';
import '../widgets/smart_order_tour.dart';
import 'admin_stores_screen.dart';
import 'devices_screen.dart';
import 'home_screen.dart';
import 'orders_screen.dart';
import 'profile_screen.dart';
import 'store_products_screen.dart';
import 'system_staff/system_staff_devices_screen.dart';
import 'system_staff/system_staff_returns_screen.dart';

/// Role-segmented App Shell with persistent bottom navigation, smooth tab transitions,
/// and strict per-role workspace isolation (CUSTOMER / STORE_OWNER / SYSTEM_STAFF / ADMIN).
class MainLayout extends StatefulWidget {
  final int initialIndex;

  const MainLayout({super.key, this.initialIndex = 0});

  /// Allows child widgets to programmatically switch tabs without pushing new routes.
  static void switchToTab(BuildContext context, int index) {
    final state = context.findAncestorStateOfType<_MainLayoutState>();
    state?.changeTab(index);
  }

  @override
  State<MainLayout> createState() => _MainLayoutState();
}

class _MainLayoutState extends State<MainLayout> {
  late int _currentIndex;
  late final SmartOrderTour _tour;
  String? _lastRoleKey;
  bool _showingAlertPopup = false;

  @override
  void dispose() {
    _tour.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _tour = SmartOrderTour(context: context, changeTab: changeTab);
  }

  int _tabCountFor(UserProvider? userProv) {
    if (userProv == null) return 4;
    if (userProv.isStoreOwner || userProv.isSystemStaff || userProv.isAdmin) {
      return 5;
    }
    return 4;
  }

  void changeTab(int index) {
    final userProv = context.read<UserProvider?>();
    final maxTabs = _tabCountFor(userProv);
    if (index >= 0 && index < maxTabs && index != _currentIndex) {
      HapticFeedback.selectionClick();
      setState(() {
        _currentIndex = index;
      });
    }
  }

  Future<void> _showUrgentNotificationPopup(NotificationItem item) async {
    final notifProv = context.read<NotificationProvider?>();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                LucideIcons.triangleAlert,
                color: Color(0xFFD97706),
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                item.title,
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        content: Text(
          item.body,
          style: const TextStyle(fontSize: 13.5, height: 1.45, color: Color(0xFF334155)),
        ),
        actions: [
          TextButton(
            onPressed: () {
              notifProv?.markAsRead(item.id);
              notifProv?.clearPendingPopup();
              Navigator.of(ctx).pop();
            },
            child: const Text('Đã hiểu'),
          ),
          FilledButton(
            onPressed: () {
              notifProv?.markAsRead(item.id);
              notifProv?.clearPendingPopup();
              Navigator.of(ctx).pop();
              final userProv = context.read<UserProvider?>();
              if (userProv?.isStoreOwner == true) {
                changeTab(2);
              } else if (userProv?.isCustomer == true) {
                changeTab(1);
              }
            },
            child: const Text('Kiểm tra thiết bị'),
          ),
        ],
      ),
    );
    notifProv?.clearPendingPopup();
  }

  @override
  Widget build(BuildContext context) {
    final userProv = context.watch<UserProvider?>();
    final account = userProv?.accountId;
    final role = userProv?.role ?? 'CUSTOMER';
    final isAdmin = userProv?.isAdmin ?? false;
    final isSystemStaff = userProv?.isSystemStaff ?? false;
    final isStoreOwner = userProv?.isStoreOwner ?? false;
    final isDeprecatedStoreRole = userProv?.isDeprecatedStoreRole ?? false;
    final pendingStoreOrders = isStoreOwner
        ? context.select<OrderProvider?, int>(
            (p) =>
                p?.orders
                    .where((o) => o.rawStatus.toUpperCase() == 'PENDING')
                    .length ??
                0,
          )
        : 0;
    final activeCustomerOrders = (!isStoreOwner && !isAdmin && !isSystemStaff)
        ? context.select<OrderProvider?, int>(
            (p) =>
                p?.orders
                    .where((o) {
                      final st = o.rawStatus.toUpperCase();
                      return st == 'PENDING' ||
                          st == 'CONFIRMED' ||
                          st == 'DELIVERING' ||
                          st == 'OUT_FOR_DELIVERY';
                    })
                    .length ??
                0,
          )
        : 0;

    final roleKey = '$account:$role';
    if (_lastRoleKey != null && _lastRoleKey != roleKey && _currentIndex != 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _currentIndex = 0);
      });
    }
    _lastRoleKey = roleKey;

    if (isAdmin || isStoreOwner || isSystemStaff) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _tour.dismiss();
      });
    }

    final pendingPopup = context.watch<NotificationProvider?>()?.pendingPopup;
    if (pendingPopup != null && !_showingAlertPopup) {
      _showingAlertPopup = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) {
          _showingAlertPopup = false;
          return;
        }
        await _showUrgentNotificationPopup(pendingPopup);
        _showingAlertPopup = false;
      });
    }

    final screens = isSystemStaff
        ? [
            HomePage(tour: _tour),
            const SystemStaffDevicesScreen(),
            const SystemStaffReturnsScreen(),
            ProfileScreen(showBackButton: false, tour: _tour),
          ]
        : isAdmin
        ? [
            HomePage(tour: _tour),
            const AdminStoresScreen(),
            const SystemStaffDevicesScreen(),
            OrdersScreen(showBackButton: false, tour: _tour),
            ProfileScreen(showBackButton: false, tour: _tour),
          ]
        : isStoreOwner
        ? [
            HomePage(tour: _tour),
            const StoreProductsScreen(),
            DevicesScreen(tour: _tour),
            OrdersScreen(showBackButton: false, tour: _tour),
            ProfileScreen(showBackButton: false, tour: _tour),
          ]
        : [
            HomePage(tour: _tour),
            DevicesScreen(tour: _tour),
            OrdersScreen(showBackButton: false, tour: _tour),
            ProfileScreen(showBackButton: false, tour: _tour),
          ];

    final safeIndex = _currentIndex.clamp(0, screens.length - 1);

    final navItems = isSystemStaff
        ? const [
            AppNavItem(icon: LucideIcons.layoutDashboard, label: 'Tổng quan'),
            AppNavItem(icon: LucideIcons.cpu, label: 'Kho nút'),
            AppNavItem(icon: LucideIcons.rotateCcw, label: 'Thu hồi'),
            AppNavItem(icon: LucideIcons.userRound, label: 'Tài khoản'),
          ]
        : isAdmin
        ? const [
            AppNavItem(icon: LucideIcons.layoutDashboard, label: 'Tổng quan'),
            AppNavItem(icon: LucideIcons.store, label: 'Cửa hàng'),
            AppNavItem(icon: LucideIcons.cpu, label: 'Kho nút'),
            AppNavItem(icon: LucideIcons.receiptText, label: 'Đơn hàng'),
            AppNavItem(icon: LucideIcons.userRound, label: 'Tài khoản'),
          ]
        : isStoreOwner
        ? const [
            AppNavItem(icon: LucideIcons.store, label: 'Tổng quan'),
            AppNavItem(icon: LucideIcons.package, label: 'Sản phẩm'),
            AppNavItem(icon: LucideIcons.cpu, label: 'Nút IoT'),
            AppNavItem(icon: LucideIcons.receiptText, label: 'Đơn hàng'),
            AppNavItem(icon: LucideIcons.userRound, label: 'Tài khoản'),
          ]
        : const [
            AppNavItem(icon: LucideIcons.home, label: 'Trang chủ'),
            AppNavItem(icon: LucideIcons.smartphone, label: 'Nút của tôi'),
            AppNavItem(icon: LucideIcons.receiptText, label: 'Đơn hàng'),
            AppNavItem(icon: LucideIcons.userRound, label: 'Tài khoản'),
          ];

    const accentColor = Color(0xFF0E6BA8);
    const accentSoftColor = Color(0xFFE0F2FE);

    if (isDeprecatedStoreRole) {
      return Scaffold(
        backgroundColor: const Color(0xFFF4F7FB),
        body: SafeArea(
          child: Column(
            children: [
              Container(
                margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFFDE68A)),
                ),
                child: Row(
                  children: [
                    const Icon(LucideIcons.triangleAlert, color: Color(0xFFD97706), size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Vai trò $role đã ngừng hỗ trợ. Vui lòng đăng xuất để chuyển sang tài khoản hợp lệ.',
                        style: const TextStyle(fontSize: 12.5, color: Color(0xFF92400E), fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(child: ProfileScreen(showBackButton: false, tour: _tour)),
            ],
          ),
        ),
      );
    }

    return PopScope(
      onPopInvokedWithResult: (_, _) => _tour.dismiss(),
      child: Scaffold(
        backgroundColor: const Color(0xFFF4F7FB),
        body: AppAnimatedTabBody(
          key: ValueKey<String>(role),
          currentIndex: safeIndex,
          children: screens,
        ),
        bottomNavigationBar: AppFloatingNavBar(
          selectedIndex: safeIndex,
          onSelected: changeTab,
          items: navItems,
          compactLabels: isStoreOwner || isSystemStaff || isAdmin,
          accentColor: accentColor,
          accentSoftColor: accentSoftColor,
          badges: isStoreOwner
              ? (pendingStoreOrders > 0 ? {3: pendingStoreOrders} : const {})
              : (!isAdmin && !isSystemStaff && activeCustomerOrders > 0
                    ? {2: activeCustomerOrders}
                    : const {}),
        ),
      ),
    );
  }
}
