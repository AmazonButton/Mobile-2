import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/auth_api_service.dart';
import '../services/media_api_service.dart';
import '../services/api_client.dart';
import '../services/socket_service.dart';
import '../services/stores_api_service.dart';
import '../services/user_profile_service.dart';

class UserProvider extends ChangeNotifier {
  static const String _cachedMetaKey = 'sob_cached_user_meta_v1';
  final AuthApiService _authService;
  final UserProfileService _localProfile;
  final MediaApiService _media;
  String? accountId;
  String _role = 'CUSTOMER';
  String? _storeId;
  String? _storeName;
  String? _storeAddress;
  bool _savingAvatar = false;
  bool _emailVerified = false;
  int _avatarRevision = 0;
  int _sessionRevision = 0;
  bool get savingAvatar => _savingAvatar;
  bool get emailVerified => _emailVerified;
  String? get avatarUrl => _localProfile.avatarUrl;
  String get role => _role;
  String? get storeId => _storeId;
  String? get storeName => _storeName;
  String? get storeAddress => _storeAddress;
  bool get isAdmin =>
      _role == 'SUPER_ADMIN' || _role == 'SYSTEM_ADMIN' || _role == 'ADMIN';
  bool get isSystemStaff => _role == 'SYSTEM_STAFF';
  bool get isStoreOwner => _role == 'STORE_OWNER';
  bool get isDeprecatedStoreRole => const {
    'STORE_MANAGER',
    'STORE_STAFF',
    'STAFF_ORDER',
    'STAFF_INVENTORY',
    'STAFF_BUTTON',
    'STAFF_DELIVERY',
    'DRIVER',
    'TECHNICIAN',
    'STAFF',
  }.contains(_role);
  bool get isCustomer =>
      !isAdmin && !isStoreOwner && !isSystemStaff && !isDeprecatedStoreRole;
  String get roleLabel => isAdmin
      ? 'Quản trị viên'
      : isSystemStaff
          ? 'Kỹ thuật hệ thống'
          : isStoreOwner
              ? 'Chủ cửa hàng'
              : 'Khách hàng';

  void updateStoreInfo({String? name, String? address, String? storeId}) {
    if (name != null && name.trim().isNotEmpty) _storeName = name.trim();
    if (address != null && address.trim().isNotEmpty) {
      _storeAddress = address.trim();
    }
    if (storeId != null && storeId.trim().isNotEmpty) {
      _storeId = storeId.trim();
    }
    notifyListeners();
  }

  void _extractStoreInfo(Map<String, dynamic> me) {
    final directStoreId = me['storeId']?.toString().trim();
    if (directStoreId != null && directStoreId.isNotEmpty) {
      _storeId = directStoreId;
    }
    final storeObj = me['store'];
    if (storeObj is Map) {
      if (storeObj['name'] != null) _storeName = storeObj['name'].toString().trim();
      if (storeObj['address'] != null && storeObj['address'].toString().trim().isNotEmpty) {
        _storeAddress = storeObj['address'].toString().trim();
      }
      if (_storeId == null && (storeObj['storeId'] ?? storeObj['id']) != null) {
        _storeId = (storeObj['storeId'] ?? storeObj['id']).toString();
      }
    }
    final storeStaffs = me['storeStaffs'];
    if (storeStaffs is List && storeStaffs.isNotEmpty && storeStaffs.first is Map) {
      final first = storeStaffs.first as Map;
      if (_storeId == null && first['storeId'] != null) {
        _storeId = first['storeId'].toString();
      }
      final staffStore = first['store'];
      if (staffStore is Map) {
        if ((_storeName == null || _storeName!.isEmpty) && staffStore['name'] != null) {
          _storeName = staffStore['name'].toString().trim();
        }
        if ((_storeAddress == null || _storeAddress!.isEmpty) &&
            staffStore['address'] != null &&
            staffStore['address'].toString().trim().isNotEmpty) {
          _storeAddress = staffStore['address'].toString().trim();
        }
        if (_storeId == null && (staffStore['storeId'] ?? staffStore['id']) != null) {
          _storeId = (staffStore['storeId'] ?? staffStore['id']).toString();
        }
      }
    }
    final ownedStores = me['ownedStores'];
    if (ownedStores is List && ownedStores.isNotEmpty && ownedStores.first is Map) {
      final first = ownedStores.first as Map;
      if ((_storeName == null || _storeName!.isEmpty) && first['name'] != null) {
        _storeName = first['name'].toString().trim();
      }
      if ((_storeAddress == null || _storeAddress!.isEmpty) &&
          first['address'] != null &&
          first['address'].toString().trim().isNotEmpty) {
        _storeAddress = first['address'].toString().trim();
      }
      if (_storeId == null && (first['storeId'] ?? first['id']) != null) {
        _storeId = (first['storeId'] ?? first['id']).toString();
      }
    }
  }

  static bool _parseEmailVerified(Map<String, dynamic> map) {
    return map['emailVerified'] == true ||
        map['isEmailVerified'] == true ||
        (map['emailVerifiedAt'] != null &&
            map['emailVerifiedAt'].toString().trim().isNotEmpty);
  }

  /// Đồng bộ ngay role & storeId từ payload đăng nhập (không bị nháy giao diện role cũ)
  void applyLoginUser(Map<String, dynamic> user) {
    _sessionRevision++;
    accountId = (user['id'] ?? user['userId'])?.toString();
    _emailVerified = _parseEmailVerified(user);
    final rawRole = user['role']?.toString().trim().toUpperCase();
    if (rawRole != null && rawRole.isNotEmpty) {
      _role = rawRole;
    } else {
      _role = 'CUSTOMER';
    }
    _storeId = null;
    _storeName = null;
    _storeAddress = null;
    _extractStoreInfo(user);
    SocketService.instance.subscribeStore(_storeId);
    final cp = user['customerProfile'];
    final cid = (user['customerId'] ?? (cp is Map ? cp['customerId'] : null))?.toString();
    SocketService.instance.subscribeCustomer(cid);
    unawaited(_persistCachedMeta());
    notifyListeners();
  }

  Future<void> _persistCachedMeta() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _cachedMetaKey,
        jsonEncode({
          'accountId': accountId,
          'role': _role,
          'storeId': _storeId,
          'storeName': _storeName,
          'storeAddress': _storeAddress,
          'emailVerified': _emailVerified,
          'name': _localProfile.name,
          'email': _localProfile.email,
          'phone': _localProfile.phone,
          'avatarUrl': _localProfile.avatarUrl,
        }),
      );
    } catch (_) {}
  }

  Future<void> _restoreCachedMeta() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cachedMetaKey);
      if (raw == null || raw.isEmpty || accountId != null) return;
      final map = jsonDecode(raw);
      if (map is! Map) return;
      accountId = map['accountId']?.toString();
      final r = map['role']?.toString().trim().toUpperCase();
      if (r != null && r.isNotEmpty) _role = r;
      _storeId = map['storeId']?.toString();
      _storeName = map['storeName']?.toString();
      _storeAddress = map['storeAddress']?.toString();
      _emailVerified = map['emailVerified'] == true;
      if (map['name'] is String && (map['name'] as String).isNotEmpty) {
        _localProfile.updateName(map['name'] as String);
      }
      if (map['email'] is String && (map['email'] as String).isNotEmpty) {
        _localProfile.updateEmail(map['email'] as String);
      }
      if (map['phone'] is String && (map['phone'] as String).isNotEmpty) {
        _localProfile.updatePhone(map['phone'] as String);
      }
      if (map['avatarUrl'] is String && (map['avatarUrl'] as String).isNotEmpty) {
        _localProfile.updateAvatarUrl(map['avatarUrl'] as String);
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _clearCachedMeta() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cachedMetaKey);
    } catch (_) {}
  }

  bool _isLoading = false;
  String? _errorMessage;
  Future<void>? _inFlightProfile;

  UserProvider({
    AuthApiService? authService,
    UserProfileService? localProfile,
    MediaApiService? mediaService,
  }) : _authService = authService ?? AuthApiService(),
       _localProfile = localProfile ?? UserProfileService(),
       _media = mediaService ?? MediaApiService() {
    if (ApiClient().isAuthenticated) {
      unawaited(_restoreCachedMeta());
    }
  }

  String get name => _localProfile.name;
  String get phone => _localProfile.phone;
  String get email => _localProfile.email;
  String get address => _localProfile.address;
  File? get avatarFile => _localProfile.avatarFile;
  String get shortName => _localProfile.shortName;
  String get initials => _localProfile.initials;

  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  /// Tải thông tin người dùng từ backend (coalesce lời gọi trùng khi khởi động)
  Future<void> loadProfile({bool force = false}) {
    if (!force && _inFlightProfile != null) return _inFlightProfile!;
    final future = _doLoadProfile().whenComplete(() => _inFlightProfile = null);
    _inFlightProfile = future;
    return future;
  }

  Future<void> _doLoadProfile() async {
    final session = _sessionRevision, avatarRevision = _avatarRevision;
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final me = await _authService.getMe();
      if (session != _sessionRevision) return;
      if (me.isNotEmpty) {
        accountId = (me['id'] ?? me['userId'])?.toString();
        _emailVerified = _parseEmailVerified(me);
        final rawRole = me['role']?.toString().trim().toUpperCase();
        if (rawRole != null && rawRole.isNotEmpty) {
          _role = rawRole;
        }
        _storeId = null;
        _storeName = null;
        _storeAddress = null;
        _extractStoreInfo(me);
      }
      if (isStoreOwner &&
          (_storeName == null ||
              _storeName!.isEmpty ||
              _storeAddress == null ||
              _storeAddress!.isEmpty)) {
        try {
          final myStore = await StoresApiService().getMyStore();
          if (session == _sessionRevision) {
            if (myStore['name'] != null) {
              _storeName = myStore['name'].toString().trim();
            }
            if (myStore['address'] != null &&
                myStore['address'].toString().trim().isNotEmpty) {
              _storeAddress = myStore['address'].toString().trim();
            }
            if (_storeId == null && (myStore['storeId'] ?? myStore['id']) != null) {
              _storeId = (myStore['storeId'] ?? myStore['id']).toString();
            }
          }
        } catch (_) {}
      }
      if (session != _sessionRevision) return;
      if (avatarRevision == _avatarRevision) {
        _localProfile.updateAvatarUrl(me['avatarUrl']?.toString());
      }
      if (me.isNotEmpty) {
        final fullName = me['fullName'] ?? me['name'];
        if (fullName != null && fullName.toString().trim().isNotEmpty) {
          _localProfile.updateName(fullName.toString().trim());
        }
        final phone = me['phone'] ?? me['phoneNumber'];
        if (phone != null && phone.toString().trim().isNotEmpty) {
          _localProfile.updatePhone(phone.toString().trim());
        }
        final email = me['email'];
        if (email != null && email.toString().trim().isNotEmpty) {
          _localProfile.updateEmail(email.toString().trim());
        }
        final customerProfile = me['customerProfile'];
        final addr =
            me['address'] ??
            me['deliveryAddress'] ??
            (customerProfile is Map
                ? (customerProfile['defaultAddress'] ??
                      customerProfile['deliveryAddress'])
                : null);
        if (addr != null && addr.toString().trim().isNotEmpty) {
          _localProfile.updateAddress(addr.toString().trim());
        }
        final cid = (me['customerId'] ??
                (customerProfile is Map ? customerProfile['customerId'] : null))
            ?.toString();
        SocketService.instance.subscribeCustomer(cid);
      }
      SocketService.instance.subscribeStore(_storeId);
      unawaited(_persistCachedMeta());
      _errorMessage = null;
    } catch (e) {
      if (session != _sessionRevision) return;
      _errorMessage = e.toString();
    } finally {
      if (session == _sessionRevision) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> updateName(String value) => updateProfile(fullName: value);

  Future<void> updatePhone(String value) => updateProfile(phone: value);

  Future<void> updateEmail(String value) => updateProfile(email: value);

  Future<void> updateAddress(String value) => updateProfile(address: value);

  bool _isSaving = false;

  /// Publish changes only after the backend has accepted them.
  Future<void> updateProfile({
    String? fullName,
    String? phone,
    String? email,
    String? address,
  }) async {
    if (_isSaving) {
      throw StateError('Đang lưu hồ sơ. Vui lòng chờ.');
    }
    _isSaving = true;
    _errorMessage = null;
    try {
      if (email != null || address != null) {
        throw StateError(
          'Email không thể sửa tại đây. Vui lòng quản lý địa chỉ trong sổ địa chỉ.',
        );
      }
      final response = await _authService.updateProfile(
        fullName: fullName,
        phone: phone,
      );
      final data = response['data'];
      if (fullName != null) {
        _localProfile.updateName(
          data is Map && data['fullName'] is String
              ? data['fullName'] as String
              : fullName.trim(),
        );
      }
      if (phone != null) {
        _localProfile.updatePhone(
          data is Map && data['phone'] is String
              ? data['phone'] as String
              : phone.trim(),
        );
      }
    } catch (error) {
      _errorMessage = error.toString();
      rethrow;
    } finally {
      _isSaving = false;
      notifyListeners();
    }
  }

  Future<void> updateAvatar(File? file) async {
    if (_savingAvatar) throw StateError('Đang lưu ảnh đại diện. Vui lòng chờ.');
    if (file == null) {
      throw ApiException(
        message: 'Chưa thể gỡ ảnh đại diện. Bạn có thể thay bằng ảnh khác.',
        statusCode: 400,
      );
    }
    _savingAvatar = true;
    final session = _sessionRevision;
    _avatarRevision++;
    _errorMessage = null;
    notifyListeners();
    try {
      final size = await file.length();
      if (size <= 0 || size > 5 * 1024 * 1024) {
        throw ApiException(
          message: 'Ảnh phải có dung lượng từ 1 byte đến 5 MB.',
          statusCode: 400,
        );
      }
      final url = await _media.uploadImage(file);
      if (session != _sessionRevision) return;
      final response = await _authService.updateProfile(avatarUrl: url);
      if (session != _sessionRevision) return;
      final saved = response['data'] is Map
          ? response['data']['avatarUrl']
          : null;
      final savedUri = saved is String ? Uri.tryParse(saved) : null;
      if (saved is! String ||
          savedUri == null ||
          !{'http', 'https'}.contains(savedUri.scheme) ||
          savedUri.host.isEmpty) {
        throw const FormatException('Máy chủ chưa xác nhận ảnh đại diện');
      }
      _localProfile.updateAvatarUrl(saved);
    } catch (error) {
      _errorMessage = error.toString();
      rethrow;
    } finally {
      _savingAvatar = false;
      notifyListeners();
    }
  }

  /// Xóa sạch thông tin tài khoản khi logout
  void reset() {
    _sessionRevision++;
    accountId = null;
    _role = 'CUSTOMER';
    _emailVerified = false;
    _storeId = null;
    _storeName = null;
    _storeAddress = null;
    _avatarRevision++;
    _localProfile.reset();
    unawaited(_clearCachedMeta());
    _errorMessage = null;
    _isLoading = false;
    notifyListeners();
  }
}
