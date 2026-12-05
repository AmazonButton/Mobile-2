import '../../widgets/map_location_picker_sheet.dart';
import '../../widgets/sample_a.dart';
import 'dart:async';
import '../../services/address_service.dart';
import '../../models/address_prediction.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import '../../models/address_model.dart';
import '../../providers/address_provider.dart';
import '../../providers/user_provider.dart';
import '../../services/address_api_service.dart';
import '../../services/api_client.dart';
import '../../services/goong_service.dart';
import '../../services/location_guard_service.dart';
import '../../utils/validators.dart';

class AddressFormSheet extends StatefulWidget {
  final AddressModel? initialAddress;
  final Function(AddressModel savedAddress)? onSaved;

  final Future<List<AddressPrediction>> Function(String) autocomplete;
  final Future<AddressModel> Function(AddressPrediction) resolveAddress;

  const AddressFormSheet({
    super.key,
    this.initialAddress,
    this.onSaved,
    this.autocomplete = AddressService.autocomplete,
    this.resolveAddress = AddressService.resolvePrediction,
  });

  /// Phương thức tĩnh mở bottom sheet thêm/sửa địa chỉ tiện lợi
  static Future<AddressModel?> show(
    BuildContext context, {
    AddressModel? initialAddress,
    Function(AddressModel savedAddress)? onSaved,
  }) {
    HapticFeedback.lightImpact();
    return showModalBottomSheet<AddressModel>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) =>
          AddressFormSheet(initialAddress: initialAddress, onSaved: onSaved),
    );
  }

  @override
  State<AddressFormSheet> createState() => _AddressFormSheetState();
}

class _AddressFormSheetState extends State<AddressFormSheet> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _nameController;
  late TextEditingController _phoneController;
  late TextEditingController _detailController;
  late TextEditingController _wardController;
  late TextEditingController _districtController;
  late TextEditingController _provinceController;

  late bool _isDefault;
  bool _isSubmitting = false;
  bool _gpsBusy = false;
  bool _gpsPickedExplicitly = false;
  bool _addressTextChanged = false;
  double? _latitude;
  double? _longitude;
  String? _submitError;

  Timer? _searchTimer;
  int _searchVersion = 0;
  bool _searching = false;
  String? _searchError;
  List<AddressPrediction> _predictions = [];

  bool _hasValidCoords(double? lat, double? lng) {
    if (lat == null || lng == null) return false;
    if (!lat.isFinite || !lng.isFinite) return false;
    if (lat < -90 || lat > 90 || lng < -180 || lng > 180) return false;
    return lat != 0 || lng != 0;
  }

  Future<void> _captureCurrentGps() async {
    if (_gpsBusy || _isSubmitting) return;
    setState(() {
      _gpsBusy = true;
      _submitError = null;
    });
    try {
      final pos = await LocationGuardService.getVerifiedLocation();
      if (!mounted) return;
      setState(() {
        _latitude = pos.latitude;
        _longitude = pos.longitude;
        _gpsPickedExplicitly = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitError = e is ApiException
            ? e.message
            : 'Không lấy được tọa độ GPS hiện tại. Hệ thống vẫn sẽ tự định vị theo địa chỉ khi lưu.';
      });
    } finally {
      if (mounted) setState(() => _gpsBusy = false);
    }
  }

  void _searchAddress(String query) {
    _addressTextChanged = true;
    _searchTimer?.cancel();
    final version = ++_searchVersion;
    setState(() {
      _predictions = [];
      _searchError = null;
      _searching = query.trim().length >= 2;
    });
    if (!_searching) return;
    _searchTimer = Timer(const Duration(milliseconds: 400), () async {
      try {
        final results = await widget.autocomplete(query);
        if (!mounted || version != _searchVersion) return;
        setState(() {
          _predictions = results.take(5).toList();
          _searching = false;
          if (results.isEmpty) {
            _searchError =
                'Không tìm thấy gợi ý. Bạn có thể nhập địa chỉ thủ công.';
          }
        });
      } catch (_) {
        if (!mounted || version != _searchVersion) return;
        setState(() {
          _searching = false;
          _searchError = 'Chưa tải được gợi ý. Bạn có thể nhập thủ công hoặc bấm "Bản đồ".';
        });
      }
    });
  }

  Future<void> _selectPrediction(AddressPrediction prediction) async {
    _searchTimer?.cancel();
    final version = ++_searchVersion;
    FocusScope.of(context).unfocus();
    setState(() {
      _predictions = [];
      _searching = true;
      _searchError = null;
    });
    try {
      final address = await widget.resolveAddress(prediction);
      if (!mounted || version != _searchVersion) return;
      setState(() {
        _detailController.text = address.addressDetail;
        _wardController.text = address.ward ?? '';
        _districtController.text = address.district ?? '';
        _provinceController.text = address.province ?? '';
        if (_hasValidCoords(address.latitude, address.longitude)) {
          _latitude = address.latitude;
          _longitude = address.longitude;
          _gpsPickedExplicitly = false;
          _addressTextChanged = false;
        }
        _searching = false;
      });
    } catch (_) {
      if (!mounted || version != _searchVersion) return;
      setState(() {
        _detailController.text = prediction.fullAddress;
        _wardController.clear();
        _districtController.clear();
        _provinceController.clear();
        _searching = false;
        _searchError =
            'Chưa tải được chi tiết địa chỉ. Bạn có thể điền các ô bên dưới.';
      });
    }
  }

  @override
  void initState() {
    super.initState();
    final a = widget.initialAddress;

    // Lấy thông tin user hiện tại nếu là thêm mới
    String defaultName = '';
    String defaultPhone = '';
    try {
      final userProv = Provider.of<UserProvider>(context, listen: false);
      defaultName = userProv.name;
      defaultPhone = userProv.phone;
    } catch (_) {}

    _nameController = TextEditingController(
      text: a?.recipientName ?? (defaultName.isNotEmpty ? defaultName : ''),
    );
    _phoneController = TextEditingController(
      text: a?.phone ?? (defaultPhone.isNotEmpty ? defaultPhone : ''),
    );
    _detailController = TextEditingController(text: a?.addressDetail ?? '');
    _wardController = TextEditingController(text: a?.ward ?? '');
    _districtController = TextEditingController(text: a?.district ?? '');
    _provinceController = TextEditingController(text: a?.province ?? '');

    _isDefault = a?.isDefault ?? false;
    if (_hasValidCoords(a?.latitude, a?.longitude)) {
      _latitude = a!.latitude;
      _longitude = a.longitude;
    }
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    ++_searchVersion;
    _nameController.dispose();
    _phoneController.dispose();
    _detailController.dispose();
    _wardController.dispose();
    _districtController.dispose();
    _provinceController.dispose();
    super.dispose();
  }

  bool get _isEditing => widget.initialAddress != null;

  Future<void> _submit() async {
    if (_isSubmitting) return;
    FocusScope.of(context).unfocus();
    final invalidFields = _formKey.currentState!.validateGranularly();
    if (invalidFields.isNotEmpty) {
      HapticFeedback.vibrate();
      setState(
        () => _submitError = 'Vui lòng kiểm tra các ô thông tin được đánh dấu.',
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Scrollable.ensureVisible(
          invalidFields.first.context,
          duration: const Duration(milliseconds: 250),
          alignment: 0.15,
        );
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _submitError = null;
    });
    HapticFeedback.mediumImpact();

    try {
      double? resolvedLat = _latitude;
      double? resolvedLng = _longitude;

      if (_gpsPickedExplicitly && _hasValidCoords(resolvedLat, resolvedLng)) {
        // Giữ tọa độ GPS người dùng vừa chọn trực tiếp
      } else if (_addressTextChanged || !_hasValidCoords(resolvedLat, resolvedLng)) {
        final point = await GoongService().geocode(
          [
            _detailController.text,
            _wardController.text,
            _districtController.text,
            _provinceController.text,
          ].where((s) => s.trim().isNotEmpty).join(', '),
        );
        if (point != null && _hasValidCoords(point.$1, point.$2)) {
          resolvedLat = point.$1;
          resolvedLng = point.$2;
        } else if (_addressTextChanged) {
          // Để trống để Backend tự geocode Goong theo địa chỉ mới
          resolvedLat = null;
          resolvedLng = null;
        }
      }
      if (!mounted) return;
      final address = AddressModel(
        latitude: _hasValidCoords(resolvedLat, resolvedLng) ? resolvedLat : null,
        longitude: _hasValidCoords(resolvedLat, resolvedLng) ? resolvedLng : null,
        id: widget.initialAddress?.id ?? '',
        recipientName: _nameController.text.trim(),
        phone: PhoneValidator.normalize(_phoneController.text),
        addressDetail: _detailController.text.trim(),
        ward: _wardController.text.trim(),
        district: _districtController.text.trim(),
        province: _provinceController.text.trim(),
        isDefault: _isDefault,
        label: widget.initialAddress?.label ?? 'Nhà riêng',
      );

      AddressProvider? provider;
      try {
        provider = Provider.of<AddressProvider>(context, listen: false);
      } catch (_) {}

      AddressModel? saved;
      if (provider != null) {
        if (_isEditing) {
          final ok = await provider.updateAddress(address);
          if (ok) saved = address;
        } else {
          saved = await provider.addAddress(address);
        }
      } else {
        // Fallback trực tiếp qua AddressService nếu không có provider
        saved = _isEditing
            ? await AddressApiService().updateAddress(address)
            : await AddressApiService().createAddress(address);
      }

      if (saved == null) {
        throw Exception(provider?.errorMessage ?? "Không thể lưu địa chỉ");
      }
      if (mounted) {
        widget.onSaved?.call(saved);
        Navigator.pop(context, saved);
      }
    } catch (e) {
      if (mounted) {
        final message = e is ApiException ? e.message : e.toString();
        setState(() => _submitError = 'Không thể lưu địa chỉ. $message');
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final screenHeight = MediaQuery.of(context).size.height;

    return Container(
      constraints: BoxConstraints(maxHeight: screenHeight * 0.90),
      padding: EdgeInsets.only(bottom: bottomInset),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Handle bar
            const SizedBox(height: 12),
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: SampleA.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Modal Header
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: SampleA.pale,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            _isEditing ? LucideIcons.pencil : LucideIcons.mapPin,
                            size: 18,
                            color: SampleA.primary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _isEditing ? 'Sửa địa chỉ' : 'Thêm địa chỉ nhận hàng',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF1E293B),
                              letterSpacing: -0.3,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(
                      LucideIcons.x,
                      color: Color(0xFF94A3B8),
                      size: 20,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
            ),
            const Divider(color: Color(0xFFF1F5F9), height: 24),

            // Form Body
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 2. Họ và tên người nhận
                      const Text(
                        'NGƯỜI NHẬN',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      _buildTextField(
                        controller: _nameController,
                        hint: 'Họ và tên người nhận hàng',
                        prefixIcon: LucideIcons.user,
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) {
                            return 'Vui lòng nhập tên người nhận';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 14),

                      // 3. Số điện thoại
                      const Text(
                        'SỐ ĐIỆN THOẠI',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      _buildTextField(
                        controller: _phoneController,
                        hint: 'Số điện thoại nhận hàng (10 số)',
                        prefixIcon: LucideIcons.phone,
                        keyboardType: TextInputType.phone,
                        validator: (v) => PhoneValidator.validateContact(v),
                      ),
                      const SizedBox(height: 14),

                      // 4. Số phòng, Tòa nhà, Địa chỉ chi tiết
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Expanded(
                            child: Text(
                              'SỐ NHÀ / CĂN HỘ / TÒA NHÀ',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF64748B),
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Flexible(
                            child: Text(
                              'VD: P.1204 - Tòa S2.05',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: Color(0xFF94A3B8),
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      _buildTextField(
                        controller: _detailController,
                        onChanged: _searchAddress,
                        hint: 'Nhập số phòng, tòa nhà, tên đường...',
                        prefixIcon: LucideIcons.building,
                        maxLines: 2,
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) {
                            return 'Vui lòng nhập số nhà / căn hộ chi tiết';
                          }
                          return null;
                        },
                      ),

                      if (_searching)
                        const Padding(
                          padding: EdgeInsets.all(12),
                          child: LinearProgressIndicator(),
                        ),
                      if (_searchError != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            _searchError!,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      if (_predictions.isNotEmpty)
                        Container(
                          margin: const EdgeInsets.only(top: 8),
                          decoration: BoxDecoration(
                            border: Border.all(color: SampleA.border),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Material(
                            color: Colors.transparent,
                            borderRadius: BorderRadius.circular(14),
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              children: _predictions
                                  .map(
                                    (prediction) => ListTile(
                                      dense: true,
                                      leading: const Icon(
                                        Icons.location_on_outlined,
                                        color: SampleA.primary,
                                      ),
                                      title: Text(prediction.primaryText),
                                      subtitle: Text(prediction.secondaryText),
                                      onTap: () =>
                                          _selectPrediction(prediction),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ),
                        ),
                      const SizedBox(height: 20),

                      // 5. Phường / Xã, Quận / Huyện, Tỉnh / Thành
                      _buildTextField(
                        controller: _wardController,
                        onChanged: (_) {
                          _addressTextChanged = true;
                          _searchTimer?.cancel();
                          ++_searchVersion;
                          setState(() => _searching = false);
                        },
                        hint: 'Phường / Xã',
                        prefixIcon: LucideIcons.map,
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _buildTextField(
                              controller: _districtController,
                              onChanged: (_) {
                                _addressTextChanged = true;
                                _searchTimer?.cancel();
                                ++_searchVersion;
                                setState(() => _searching = false);
                              },
                              hint: 'Quận / Huyện',
                              prefixIcon: LucideIcons.navigation,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _buildTextField(
                              controller: _provinceController,
                              onChanged: (_) {
                                _addressTextChanged = true;
                                _searchTimer?.cancel();
                                ++_searchVersion;
                                setState(() => _searching = false);
                              },
                              hint: 'Tỉnh / TP',
                              prefixIcon: LucideIcons.globe,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: _hasValidCoords(_latitude, _longitude)
                              ? const Color(0xFFE0F2FE)
                              : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: _hasValidCoords(_latitude, _longitude)
                                ? const Color(0xFFBAE6FD)
                                : SampleA.border,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              LucideIcons.navigation,
                              size: 16,
                              color: _hasValidCoords(_latitude, _longitude)
                                  ? const Color(0xFF0E6BA8)
                                  : const Color(0xFF64748B),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _hasValidCoords(_latitude, _longitude)
                                    ? 'Tọa độ GPS: ${_latitude!.toStringAsFixed(5)}, ${_longitude!.toStringAsFixed(5)}'
                                    : 'Chưa gắn GPS (sẽ tự định vị theo địa chỉ khi lưu)',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: _hasValidCoords(_latitude, _longitude)
                                      ? const Color(0xFF0E6BA8)
                                      : const Color(0xFF475569),
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _gpsBusy || _isSubmitting
                                  ? null
                                  : _captureCurrentGps,
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 6,
                                ),
                                minimumSize: const Size(0, 32),
                              ),
                              child: Text(
                                _gpsBusy ? 'Đang lấy...' : 'Lấy GPS',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0E6BA8),
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _gpsBusy || _isSubmitting
                                  ? null
                                  : () async {
                                      final picked =
                                          await MapLocationPickerSheet.show(
                                        context,
                                        initialLatitude: _latitude,
                                        initialLongitude: _longitude,
                                        initialAddress:
                                            _detailController.text.trim(),
                                        title: 'Chọn vị trí nhận hàng',
                                      );
                                      if (picked == null || !mounted) return;
                                      setState(() {
                                        _latitude = picked.latitude;
                                        _longitude = picked.longitude;
                                        _gpsPickedExplicitly = true;
                                        if (picked.address != null &&
                                            picked.address!.isNotEmpty) {
                                          _detailController.text =
                                              picked.address!;
                                        }
                                      });
                                    },
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 6,
                                ),
                                minimumSize: const Size(0, 32),
                              ),
                              child: const Text(
                                'Bản đồ',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0E6BA8),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),

                      // 6. Đặt làm mặc định toggle
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: SampleA.border),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Expanded(
                              child: Row(
                                children: [
                                  Icon(
                                    LucideIcons.checkCircle2,
                                    size: 18,
                                    color: SampleA.primary,
                                  ),
                                  SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Đặt làm địa chỉ mặc định',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFF1E293B),
                                          ),
                                        ),
                                        SizedBox(height: 2),
                                        Text(
                                          'Ưu tiên khi bấm nút đặt hàng',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: Color(0xFF64748B),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Switch(
                              value: _isDefault,
                              activeThumbColor: SampleA.primary,
                              onChanged: (val) {
                                setState(() => _isDefault = val);
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),

                      if (_submitError != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            _submitError!,
                            key: const ValueKey('address-save-error'),
                            semanticsLabel: _submitError,
                            style: const TextStyle(
                              color: Color(0xFFDC2626),
                              fontSize: 13,
                            ),
                          ),
                        ),

                      // Save button
                      SizedBox(
                        width: double.infinity,

                        child: ElevatedButton(
                          onPressed: _isSubmitting || _searching
                              ? null
                              : _submit,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: SampleA.primary,
                            disabledBackgroundColor: const Color(0xFF94A3B8),
                            elevation: 0,
                            minimumSize: const Size(48, 48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: _isSubmitting
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      Colors.white,
                                    ),
                                  ),
                                )
                              : Text(
                                  _isEditing
                                      ? 'Cập nhật địa chỉ'
                                      : 'Lưu địa chỉ mới',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String hint,
    required IconData prefixIcon,
    TextInputType keyboardType = TextInputType.text,
    int maxLines = 1,
    String? Function(String?)? validator,
    ValueChanged<String>? onChanged,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: SampleA.border),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: TextFormField(
        controller: controller,
        keyboardType: keyboardType,
        maxLines: maxLines,
        validator: validator,
        onChanged: onChanged,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: Color(0xFF1E293B),
        ),
        decoration: InputDecoration(
          icon: Icon(prefixIcon, size: 18, color: const Color(0xFF64748B)),
          border: InputBorder.none,
          hintText: hint,
          hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
          errorStyle: const TextStyle(fontSize: 11, color: Color(0xFFEF4444)),
        ),
      ),
    );
  }
}
