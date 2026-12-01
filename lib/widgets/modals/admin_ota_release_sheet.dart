import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../services/api_client.dart';
import '../../services/devices_api_service.dart';
import '../../utils/validators.dart';

class AdminOtaReleaseSheet extends StatefulWidget {
  const AdminOtaReleaseSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const AdminOtaReleaseSheet(),
    );
  }

  @override
  State<AdminOtaReleaseSheet> createState() => _AdminOtaReleaseSheetState();
}

class _AdminOtaReleaseSheetState extends State<AdminOtaReleaseSheet> {
  final _versionCtrl = TextEditingController(text: '4.8.0-ESP32S3-OTA-TEST');
  final _urlCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _deviceIdCtrl = TextEditingController();
  String _scope = 'ALL';
  bool _busy = false;
  bool _loading = true;
  List<Map<String, dynamic>> _releases = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _versionCtrl.dispose();
    _urlCtrl.dispose();
    _notesCtrl.dispose();
    _deviceIdCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = await DevicesApiService().listOtaReleases();
      if (mounted) setState(() => _releases = list);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _publish() async {
    final version = _versionCtrl.text.trim();
    final binUrl = _urlCtrl.text.trim();
    final targetDeviceId = _deviceIdCtrl.text.trim().toUpperCase();
    if (version.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Vui lòng nhập phiên bản firmware')),
      );
      return;
    }
    final urlErr = UrlValidator.validateHttpUrl(binUrl, label: 'URL file .bin');
    if (urlErr != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(urlErr)),
      );
      return;
    }
    if (_scope == 'DEVICE' && targetDeviceId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vui lòng nhập Device ID khi chọn đối tượng cụ thể'),
        ),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await DevicesApiService().publishOtaRelease(
        version: version,
        binUrl: binUrl,
        notes: _notesCtrl.text.trim(),
        targetScope: _scope,
        targetDeviceId: targetDeviceId,
      );
      _notesCtrl.clear();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Đã phát hành bản cập nhật OTA!')),
        );
      }
    } catch (e) {
      final msg = e is ApiException ? e.message : e.toString();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revoke(String id) async {
    try {
      await DevicesApiService().revokeOtaRelease(id);
      await _load();
    } catch (_) {}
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
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(LucideIcons.upload, size: 18, color: Color(0xFF0E6BA8)),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Phát hành Firmware Web OTA',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(LucideIcons.x, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _versionCtrl,
              decoration: const InputDecoration(
                labelText: 'Phiên bản Firmware',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _urlCtrl,
              decoration: const InputDecoration(
                labelText: 'URL file .bin',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _scope,
              decoration: const InputDecoration(
                labelText: 'Đối tượng',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: const [
                DropdownMenuItem(value: 'ALL', child: Text('Tất cả thiết bị (ALL)')),
                DropdownMenuItem(value: 'DEVICE', child: Text('Theo Device ID')),
              ],
              onChanged: (v) => setState(() => _scope = v ?? 'ALL'),
            ),
            if (_scope == 'DEVICE') ...[
              const SizedBox(height: 10),
              TextField(
                controller: _deviceIdCtrl,
                decoration: const InputDecoration(
                  labelText: 'Device ID (VD: SOB-000054)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
            const SizedBox(height: 10),
            TextField(
              controller: _notesCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Ghi chú cập nhật',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _busy ? null : _publish,
                child: Text(_busy ? 'Đang phát hành...' : 'Phát hành & Gửi thông báo'),
              ),
            ),
            const SizedBox(height: 14),
            if (_loading)
              const Center(child: CircularProgressIndicator(strokeWidth: 2))
            else
              ..._releases.map(
                (r) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${r['version']} (${r['targetScope'] == 'DEVICE' ? r['targetDeviceId'] : 'ALL'})'),
                  subtitle: Text('${r['binUrl']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: IconButton(
                    icon: const Icon(LucideIcons.trash2, size: 16, color: Colors.red),
                    onPressed: () => _revoke('${r['id']}'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
