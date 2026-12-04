import '../widgets/smart_order_tour.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../widgets/resident_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/customer_bank_account.dart';
import '../services/customer_bank_api_service.dart';
import '../services/merchant_api_service.dart';
import '../services/api_client.dart';
import '../utils/formatters.dart';
import '../widgets/modals/bank_picker_sheet.dart';

String _bankError(Object error) => error is ApiException
    ? error.message
    : 'Không thể tải thông tin ngân hàng. Vui lòng thử lại.';

class CustomerBankAccountsScreen extends StatefulWidget {
  final CustomerBankApiService? service;
  const CustomerBankAccountsScreen({super.key, this.service, this.tour});
  final SmartOrderTour? tour;
  @override
  State<CustomerBankAccountsScreen> createState() =>
      _CustomerBankAccountsScreenState();
}

class _CustomerBankAccountsScreenState
    extends State<CustomerBankAccountsScreen> {
  late final _api = widget.service ?? CustomerBankApiService();
  late Future<List<CustomerBankAccount>> _accounts;
  @override
  void initState() {
    super.initState();
    _accounts = _api.getAccounts();
  }

  Future<void> _reload() async {
    final next = _api.getAccounts();
    setState(() {
      _accounts = next;
    });
    try {
      await next;
    } catch (_) {
      /* FutureBuilder owns the error. */
    }
  }

  Future<void> _add() async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => Theme(
        data: residentTheme(context),
        child: _AddBankAccountSheet(api: _api),
      ),
    );
    if (mounted && saved == true) await _reload();
  }

  Future<void> _verify(CustomerBankAccount account) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => CustomerBankVerificationScreen(
          account: account,
          service: _api,
          initiate: !account.isVerified,
        ),
      ),
    );
    if (mounted) await _reload();
  }

  Future<void> _setDefault(CustomerBankAccount account) async {
    try {
      await _api.setDefaultAccount(account.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Đã đặt ${account.bankName} làm tài khoản mặc định.'),
        ),
      );
      await _reload();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          content: Text(_bankError(e)),
        ),
      );
    }
  }

  Future<void> _deleteAccount(CustomerBankAccount account) async {
    final ok = await showResidentConfirmation(
      context,
      title: 'Xóa tài khoản ngân hàng?',
      message:
          'Xóa tài khoản ${account.bankName} (${account.maskedNumber}) khỏi danh sách nhận hoàn cọc?',
      confirmLabel: 'Xóa tài khoản',
      cancelLabel: 'Hủy',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    try {
      await _api.deleteAccount(account.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Đã xóa tài khoản ngân hàng.')),
      );
      await _reload();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          content: Text(_bankError(e)),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    widget.tour?.trackRoute(context, TourStep.bankInfo);
    return ResidentScaffold(
      appBar: AppBar(
        title: const Text('Tài khoản hoàn cọc'),
        actions: [
          IconButton(
            tooltip: 'Lịch sử xác minh',
            icon: const Icon(Icons.history),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => _BankHistoryScreen(api: _api),
              ),
            ),
          ),
        ],
      ),
      actions: [
        FilledButton.icon(
          onPressed: _add,
          icon: const Icon(Icons.add),
          label: const Text('Thêm tài khoản'),
        ),
      ],
      body: FutureBuilder<List<CustomerBankAccount>>(
        future: _accounts,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_bankError(snapshot.error!)),
                  TextButton(onPressed: _reload, child: const Text('Thử lại')),
                ],
              ),
            );
          }
          final accounts = snapshot.data ?? [];
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView(
              padding: const EdgeInsets.all(20),
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: Text(
                    'Nhận lại tiền cọc khi hoàn tất thủ tục trả nút.',
                    key: widget.tour?.key(TourStep.bankInfo),
                    style: const TextStyle(fontSize: 16, color: residentMuted),
                  ),
                ),
                if (accounts.isEmpty)
                  const ResidentPanel(
                    child: Text('Bạn chưa đăng ký tài khoản nhận hoàn cọc.'),
                  ),
                for (final account in accounts)
                  ResidentPanel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const ResidentIcon(
                            Icons.account_balance_outlined,
                          ),
                          title: Text(
                            account.bankName,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(account.maskedNumber),
                              Text(account.accountName),
                            ],
                          ),
                        ),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            if (account.isDefault)
                              const ResidentBadge('Tài khoản mặc định'),
                            ResidentBadge(
                              account.isVerified
                                  ? 'Đã xác minh chính chủ'
                                  : 'Chưa xác minh chính chủ',
                              success: account.isVerified,
                              waiting: !account.isVerified,
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        if (!account.isVerified)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE6F0FF),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Text(
                                  'Xác minh tài khoản ngân hàng',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                const Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  spacing: 12,
                                  runSpacing: 6,
                                  children: [
                                    Text('Số tiền xác minh'),
                                    Text(
                                      '2.000đ',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                const Text(
                                  'Hoàn tất bước xác minh để kiểm tra tài khoản nhận hoàn cọc.',
                                ),
                                const SizedBox(height: 12),
                                OutlinedButton(
                                  onPressed: () => _verify(account),
                                  child: const Text('Xác minh tài khoản'),
                                ),
                              ],
                            ),
                          ),
                        if (account.isVerified)
                          TextButton(
                            onPressed: () => _verify(account),
                            child: Text(
                              account.isVerified
                                  ? 'Xem trạng thái xác minh'
                                  : 'Xác minh tài khoản',
                            ),
                          ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (!account.isDefault)
                              OutlinedButton.icon(
                                onPressed: () => _setDefault(account),
                                icon: const Icon(Icons.star_outline, size: 16),
                                label: const Text('Đặt làm mặc định'),
                              ),
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                foregroundColor: const Color(0xFFDC2626),
                              ),
                              onPressed: () => _deleteAccount(account),
                              icon: const Icon(Icons.delete_outline, size: 16),
                              label: const Text('Xóa'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ResidentPanel(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.history),
                    title: const Text('Lịch sử xác minh'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => _BankHistoryScreen(api: _api),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _AddBankAccountSheet extends StatefulWidget {
  final CustomerBankApiService api;
  const _AddBankAccountSheet({required this.api});
  @override
  State<_AddBankAccountSheet> createState() => _AddBankAccountSheetState();
}

class _AddBankAccountSheetState extends State<_AddBankAccountSheet> {
  final _form = GlobalKey<FormState>();
  final _number = TextEditingController();
  final _name = TextEditingController();
  late Future<List<Map<String, dynamic>>> _banks;
  Map<String, dynamic>? _bank;
  Timer? _lookupTimer;
  int _lookupSeq = 0;
  bool _lookingUp = false;
  bool _saving = false;
  bool _default = true;
  String? _lookedUpName;
  String? _lookupHint;
  String? _error;
  @override
  void initState() {
    super.initState();
    _banks = widget.api.getBanks();
  }

  @override
  void dispose() {
    _lookupTimer?.cancel();
    _number.dispose();
    _name.dispose();
    super.dispose();
  }

  void _scheduleLookup({bool immediate = false}) {
    _lookupTimer?.cancel();
    final bin = (_bank?['bin'] ?? '').toString().trim();
    final accNum = _number.text.trim();
    if (!RegExp(r'^[0-9]{6}$').hasMatch(bin) ||
        !RegExp(r'^[0-9]{6,19}$').hasMatch(accNum)) {
      if (mounted) {
        setState(() {
          _lookingUp = false;
          _lookedUpName = null;
          _lookupHint = null;
        });
      }
      return;
    }
    if (immediate) {
      _runLookup(bin, accNum);
      return;
    }
    _lookupTimer = Timer(
      const Duration(milliseconds: 700),
      () => _runLookup(bin, accNum),
    );
  }

  Future<void> _runLookup(String bin, String accNum) async {
    final seq = ++_lookupSeq;
    if (mounted) {
      setState(() {
        _lookingUp = true;
        _lookupHint = null;
      });
    }
    try {
      await ApiClient().ensureAuthenticated();
      final res = await MerchantApiService().lookupBankAccount(
        bankBin: bin,
        accountNumber: accNum,
      );
      if (!mounted || seq != _lookupSeq) return;
      final name = (res['accountName'] ?? '').toString().trim().toUpperCase();
      if (name.isNotEmpty) {
        _name.text = name;
        setState(() {
          _lookingUp = false;
          _lookedUpName = name;
          _lookupHint = null;
        });
      } else {
        setState(() {
          _lookingUp = false;
          _lookedUpName = null;
          _lookupHint = 'Chưa tìm thấy tên chủ tài khoản tự động.';
        });
      }
    } catch (e) {
      if (!mounted || seq != _lookupSeq) return;
      setState(() {
        _lookingUp = false;
        _lookedUpName = null;
        final isAuthOrUpstream = e is ApiException &&
            (e.statusCode == 401 ||
                e.statusCode == 503 ||
                e.message.toLowerCase().contains('unauthorized'));
        _lookupHint = (e is ApiException && !isAuthOrUpstream)
            ? e.message
            : 'Chưa tự tra cứu được tên tự động, bạn có thể nhập tay tên chủ tài khoản không dấu bên dưới.';
      });
    }
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.addAccount(
        bankBin: _bank!['bin'].toString(),
        bankName: _bank!['name'].toString(),
        accountNumber: _number.text.trim(),
        accountName: _name.text,
        isDefault: _default,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() => _error = _bankError(error));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          24,
          12,
          24,
          24 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ResidentHero(
                icon: Icons.account_balance_outlined,
                eyebrow: 'Hoàn cọc',
                title: 'Thêm tài khoản hoàn cọc',
                description: 'Nhập thông tin tài khoản ngân hàng chính chủ.',
              ),
              FutureBuilder<List<Map<String, dynamic>>>(
                future: _banks,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return TextButton(
                      onPressed: () => setState(() {
                        _banks = widget.api.getBanks();
                      }),
                      child: const Text('Tải lại danh sách ngân hàng'),
                    );
                  }
                  if (!snapshot.hasData) {
                    return const LinearProgressIndicator();
                  }
                  final bankList = snapshot.data!;
                  final pickerItems = bankList
                      .map(
                        (b) => {
                          'bin': (b['bin'] ?? '').toString(),
                          'name': (b['name'] ?? '').toString(),
                          'shortName': (b['shortName'] ?? '').toString(),
                        },
                      )
                      .toList();
                  final selectedName = (_bank?['shortName']?.toString().isNotEmpty == true
                          ? _bank!['shortName'].toString()
                          : (_bank?['name'] ?? '').toString());
                  return FormField<String>(
                    validator: (_) =>
                        _bank == null ? 'Vui lòng chọn ngân hàng' : null,
                    builder: (field) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        BankSelectorField(
                          label: 'Ngân hàng',
                          bankName: selectedName,
                          bankBin: (_bank?['bin'] ?? '').toString(),
                          onTap: _saving
                              ? null
                              : () async {
                                  final picked = await showBankPickerSheet(
                                    context,
                                    banks: pickerItems,
                                    selectedBin: _bank?['bin']?.toString(),
                                  );
                                  if (picked == null || !mounted) return;
                                  setState(() {
                                    _bank = bankList.firstWhere(
                                      (b) => b['bin'].toString() == picked['bin'],
                                    );
                                    _lookedUpName = null;
                                    _lookupHint = null;
                                  });
                                  field.didChange(picked['bin']);
                                  _scheduleLookup();
                                },
                        ),
                        if (field.hasError)
                          Padding(
                            padding: const EdgeInsets.only(top: 6, left: 12),
                            child: Text(
                              field.errorText!,
                              style: const TextStyle(
                                color: Color(0xFFDC2626),
                                fontSize: 12,
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('bank-number'),
                controller: _number,
                enabled: !_saving,
                keyboardType: TextInputType.number,
                onChanged: (_) => _scheduleLookup(),
                decoration: InputDecoration(
                  labelText: 'Số tài khoản',
                  suffixIcon: _lookingUp
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : TextButton(
                          onPressed: _saving
                              ? null
                              : () => _scheduleLookup(immediate: true),
                          child: const Text('Tra cứu'),
                        ),
                ),
                validator: (value) =>
                    RegExp(r'^\d{6,20}$').hasMatch(value?.trim() ?? '')
                    ? null
                    : 'Số tài khoản phải gồm 6 đến 20 chữ số',
              ),
              if (_lookingUp) ...[
                const SizedBox(height: 8),
                const Text(
                  'Đang tra cứu tên chủ tài khoản qua VietQR...',
                  style: TextStyle(fontSize: 12, color: Color(0xFF0E6BA8)),
                ),
              ] else if (_lookedUpName != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.check_circle_rounded,
                        size: 16,
                        color: Color(0xFF059669),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Đã đối soát chính chủ: $_lookedUpName',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF065F46),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else if (_lookupHint != null) ...[
                const SizedBox(height: 8),
                Text(
                  _lookupHint!,
                  style: const TextStyle(fontSize: 12, color: Color(0xFFD97706)),
                ),
              ],
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('bank-name'),
                controller: _name,
                enabled: !_saving,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Tên chủ tài khoản',
                  helperText: 'Nhập tên chính chủ, viết hoa không dấu',
                ),
                validator: (value) => value?.trim().isNotEmpty == true
                    ? null
                    : 'Vui lòng nhập tên chủ tài khoản',
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Dùng làm tài khoản nhận hoàn cọc mặc định'),
                value: _default,
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _default = value ?? true),
              ),
              if (_error != null) ResidentNotice(_error!, error: true),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _saving || _bank == null ? null : _save,
                child: Text(_saving ? 'Đang lưu...' : 'Lưu tài khoản'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class CustomerBankVerificationScreen extends StatefulWidget {
  final CustomerBankAccount account;
  final CustomerBankApiService? service;
  final bool initiate;
  const CustomerBankVerificationScreen({
    super.key,
    required this.account,
    this.service,
    this.initiate = false,
  });
  @override
  State<CustomerBankVerificationScreen> createState() =>
      _CustomerBankVerificationScreenState();
}

class _CustomerBankVerificationScreenState
    extends State<CustomerBankVerificationScreen>
    with WidgetsBindingObserver {
  late final _api = widget.service ?? CustomerBankApiService();
  BankVerificationState? _state;
  Map<String, dynamic>? _session;
  String? _error;
  bool _starting = false, _checking = false, _opening = false;
  Timer? _timer;
  int _polls = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.initiate) {
      _start();
    } else {
      _refresh();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
      _poll();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _timer?.cancel();
    }
  }

  void _poll() {
    _timer?.cancel();
    _polls = 0;
    _timer = Timer.periodic(const Duration(seconds: 5), (timer) {
      if (!mounted ||
          ++_polls > 60 ||
          (_state?.isVerified == true &&
              {'REFUNDED', 'NONE'}.contains(_state?.refundStatus))) {
        timer.cancel();
        return;
      }
      _refresh();
    });
  }

  Future<void> _refresh() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final state = await _api.getStatus(widget.account.id);
      if (mounted) setState(() => _state = state);
    } catch (error) {
      if (mounted) {
        setState(() => _error = _bankError(error));
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _start() async {
    if (_starting) return;
    setState(() {
      _starting = true;
      _error = null;
      _session = null;
    });
    try {
      final session = await _api.initiateVerification(widget.account.id);
      if (!mounted) return;
      setState(() => _session = session);
      await _refresh();
      if (mounted) _poll();
    } catch (error) {
      if (mounted) {
        setState(() => _error = _bankError(error));
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _openPayment() async {
    if (_opening) return;
    final uri = _checkoutUri;
    if (uri == null) {
      setState(
        () => _error = 'Liên kết thanh toán chưa hợp lệ. Vui lòng thử lại.',
      );
      return;
    }
    setState(() => _opening = true);
    try {
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw StateError('Cannot open checkout');
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Không thể mở trang thanh toán. Vui lòng thử lại.',
        );
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Uri? get _checkoutUri {
    final uri = Uri.tryParse(_session?['checkoutUrl']?.toString() ?? '');
    if (uri == null ||
        uri.scheme != 'https' ||
        !(uri.host == 'payos.vn' || uri.host.endsWith('.payos.vn'))) {
      return null;
    }
    return uri;
  }

  String? get _qrPayload {
    final qrCode = _session?['qrCode']?.toString().trim() ?? '';
    if (qrCode.isEmpty) return null;
    return qrCode;
  }

  @override
  Widget build(BuildContext context) {
    final canPay =
        _session != null &&
        _state != null &&
        num.tryParse(_session!['amount'].toString()) == 2000 &&
        _session!['sessionStatus']?.toString() == 'ACTIVE' &&
        _state?.isVerified != true &&
        _state?.expired != true &&
        _state?.rejectionReason == null &&
        !{'PAID', 'PENDING_RECONCILIATION'}.contains(_state?.paymentStatus);
    final qrPayload = canPay ? _qrPayload : null;
    final checkoutUri = canPay ? _checkoutUri : null;
    return ResidentScaffold(
      appBar: AppBar(title: const Text('Xác minh tài khoản')),
      actions: [
        if (checkoutUri != null)
          FilledButton(
            onPressed: _starting || _opening ? null : _openPayment,
            child: const Text('Mở thanh toán xác minh 2.000đ'),
          ),
        if (_state?.isVerified != true)
          OutlinedButton(
            onPressed: _starting ? null : _start,
            child: const Text('Tạo / lấy lại phiên xác minh'),
          ),
        TextButton(
          onPressed: _checking ? null : _refresh,
          child: const Text('Kiểm tra trạng thái'),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: ResidentNotice(_error!, error: true),
            ),
          const ResidentHero(
            icon: Icons.account_balance_outlined,
            eyebrow: 'Khoản xác minh',
            title: '2.000 ₫',
            description:
                'Chuyển đúng số tiền qua PayOS từ tài khoản cần xác minh.',
          ),
          if (qrPayload != null)
            ResidentPanel(
              child: Column(
                children: [
                  const Text(
                    'Quét mã VietQR để xác minh',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SizedBox(
                      width: 220,
                      height: 220,
                      child: QrImageView(
                        key: const Key('bank-verification-qr'),
                        data: qrPayload,
                        version: QrVersions.auto,
                        backgroundColor: Colors.white,
                        errorCorrectionLevel: QrErrorCorrectLevel.M,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Dùng tài khoản ngân hàng cần xác minh để chuyển đúng 2.000đ.',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ResidentPanel(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const ResidentIcon(Icons.account_balance_outlined),
              title: Text(widget.account.bankName),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(widget.account.maskedNumber),
                  Text(widget.account.accountName),
                ],
              ),
            ),
          ),
          if (_starting || _checking) const LinearProgressIndicator(),
          if (_state != null) ...[
            ResidentPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ResidentBadge(
                    _state!.verificationLabel,
                    key: const Key('bank-verification-status'),
                    success: _state!.isVerified,
                    waiting: !_state!.isVerified,
                  ),
                  if (_state!.rejectionReason != null)
                    Text(_state!.rejectionReason!),
                  const Divider(height: 24),
                  const Text(
                    'Hoàn khoản xác minh',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(BankVerificationState.refundLabel(_state!.refundStatus)),
                  Text(
                    'Khoản xác minh đã hoàn: ${CurrencyFormatter.format(_state!.refundedAmount)}',
                  ),
                  if (_state!.pendingRefundAmount > 0)
                    Text(
                      'Khoản xác minh đang chờ hoàn: ${CurrencyFormatter.format(_state!.pendingRefundAmount)}',
                    ),
                ],
              ),
            ),
          ],
          const ResidentNotice(
            'Khoản xác minh 2.000đ được xử lý riêng. Tiền cọc nút chỉ được hoàn sau khi cửa hàng xác nhận đã nhận lại nút.',
          ),
        ],
      ),
    );
  }
}

class _BankHistoryScreen extends StatefulWidget {
  final CustomerBankApiService api;
  const _BankHistoryScreen({required this.api});
  @override
  State<_BankHistoryScreen> createState() => _BankHistoryScreenState();
}

class _BankHistoryScreenState extends State<_BankHistoryScreen> {
  final List<Map> _items = [];
  int _page = 1;
  bool _loading = false, _hasMore = true;
  String? _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.api.getHistory(page: _page);
      if (!mounted) return;
      final rows = (result['data'] as List).cast<Map>();
      final total = int.tryParse(
        result['pagination']?['total']?.toString() ?? '',
      );
      setState(() {
        _items.addAll(rows);
        _page++;
        _hasMore = total != null ? _items.length < total : rows.length == 20;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = _bankError(error));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => ResidentScaffold(
    appBar: AppBar(title: const Text('Lịch sử xác minh')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        for (final item in _items)
          ResidentPanel(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const ResidentIcon(Icons.history),
              title: Text(
                item['verificationStatus'] == 'VERIFIED'
                    ? 'Đã xác minh chính chủ'
                    : 'Chưa xác minh',
              ),
              subtitle: Text(
                '${item['createdAt'] ?? ''}\n${BankVerificationState.refundLabel(item['refundStatus']?.toString() ?? 'NONE')}',
              ),
            ),
          ),
        if (_items.isEmpty && !_loading && _error == null)
          const ResidentPanel(child: Text('Chưa có lịch sử xác minh.')),
        if (_error != null) ResidentNotice(_error!, error: true),
        if (_loading) const Center(child: CircularProgressIndicator()),
        if (_hasMore && !_loading)
          TextButton(
            onPressed: _load,
            child: Text(_error == null ? 'Tải thêm' : 'Thử lại'),
          ),
      ],
    ),
  );
}
