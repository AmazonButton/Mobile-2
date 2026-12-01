import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../utils/validators.dart';

class OtaUpdateSheet extends StatefulWidget {
  final String deviceId;
  final String defaultBinUrl;
  final String targetVersion;
  final String? defaultIpAddress;

  const OtaUpdateSheet({
    super.key,
    required this.deviceId,
    this.defaultBinUrl = '',
    this.targetVersion = '',
    this.defaultIpAddress,
  });

  static Future<void> show(
    BuildContext context, {
    required String deviceId,
    String defaultBinUrl = '',
    String targetVersion = '',
    String? defaultIpAddress,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => OtaUpdateSheet(
        deviceId: deviceId,
        defaultBinUrl: defaultBinUrl,
        targetVersion: targetVersion,
        defaultIpAddress: defaultIpAddress,
      ),
    );
  }

  @override
  State<OtaUpdateSheet> createState() => _OtaUpdateSheetState();
}

class _OtaUpdateSheetState extends State<OtaUpdateSheet> {
  late final TextEditingController _hostCtrl;
  late final TextEditingController _urlCtrl;
  final _filePathCtrl = TextEditingController();
  bool _useFile = false;
  bool _busy = false;
  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    final cleanIp = widget.defaultIpAddress?.trim() ?? '';
    final defaultHost = cleanIp.isNotEmpty
        ? (cleanIp.startsWith('http://') || cleanIp.startsWith('https://')
            ? cleanIp
            : 'http://$cleanIp')
        : 'http://${widget.deviceId.trim().toLowerCase()}.local';
    _hostCtrl = TextEditingController(text: defaultHost);
    _urlCtrl = TextEditingController(text: widget.defaultBinUrl);
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    _urlCtrl.dispose();
    _filePathCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final base = _hostCtrl.text.trim().replaceAll(RegExp(r'/+$'), '');
    final hostErr = UrlValidator.validateHttpUrl(
      base,
      label: 'Địa chỉ nút (mDNS / IP)',
    );
    if (hostErr != null) {
      setState(() => _statusMsg = hostErr);
      return;
    }
    if (!_useFile) {
      final urlErr = UrlValidator.validateHttpUrl(
        _urlCtrl.text,
        label: 'URL file .bin',
      );
      if (urlErr != null) {
        setState(() => _statusMsg = urlErr);
        return;
      }
    } else if (_filePathCtrl.text.trim().isEmpty) {
      setState(() => _statusMsg = 'Vui lòng nhập đường dẫn file .bin');
      return;
    }
    setState(() {
      _busy = true;
      _statusMsg = null;
    });

    try {
      if (_useFile) {
        final path = _filePathCtrl.text.trim();
        final req = http.MultipartRequest('POST', Uri.parse('$base/update'));
        req.files.add(await http.MultipartFile.fromPath('update', path));
        final streamed = await req.send().timeout(const Duration(seconds: 60));
        if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
          throw StateError('Nút trả mã lỗi ${streamed.statusCode}');
        }
      } else {
        final url = _urlCtrl.text.trim();
        final res = await http
            .post(
              Uri.parse('$base/update-url'),
              headers: {'Content-Type': 'application/json'},
              body: json.encode({'url': url}),
            )
            .timeout(const Duration(seconds: 60));
        if (res.statusCode < 200 || res.statusCode >= 300) {
          throw StateError('Nút trả mã lỗi ${res.statusCode}');
        }
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Nạp OTA thành công! Nút đang khởi động lại...')),
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMsg = e.toString().replaceFirst('Bad state: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(LucideIcons.upload, size: 18, color: Color(0xFF0E6BA8)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Cập nhật OTA · ${widget.deviceId}',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(LucideIcons.x, size: 18),
              ),
            ],
          ),
          if (widget.targetVersion.isNotEmpty)
            Text(
              'Phiên bản mới: ${widget.targetVersion}',
              style: const TextStyle(fontSize: 12, color: Color(0xFF0E6BA8)),
            ),
          const SizedBox(height: 10),
          TextField(
            controller: _hostCtrl,
            decoration: const InputDecoration(
              labelText: 'Địa chỉ nút (mDNS / IP)',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('URL .bin')),
              ButtonSegment(value: true, label: Text('File .bin')),
            ],
            selected: {_useFile},
            onSelectionChanged: (s) => setState(() => _useFile = s.first),
          ),
          const SizedBox(height: 10),
          if (!_useFile)
            TextField(
              controller: _urlCtrl,
              decoration: const InputDecoration(
                labelText: 'URL file .bin',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            )
          else
            TextField(
              controller: _filePathCtrl,
              decoration: const InputDecoration(
                labelText: 'Đường dẫn file .bin trên máy',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          if (_statusMsg != null) ...[
            const SizedBox(height: 8),
            Text(_statusMsg!, style: const TextStyle(fontSize: 12, color: Colors.red)),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _busy ? null : _submit,
              child: Text(_busy ? 'Đang nạp OTA...' : 'Bắt đầu cập nhật'),
            ),
          ),
        ],
      ),
    );
  }
}
