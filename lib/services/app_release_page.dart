import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Halaman admin: upload APK ke Supabase Storage + isi tabel app_versions.
/// Simpan di mis. lib/pages/app_release_page.dart
class AppReleasePage extends StatefulWidget {
  const AppReleasePage({super.key});

  @override
  State<AppReleasePage> createState() => _AppReleasePageState();
}

class _AppReleasePageState extends State<AppReleasePage> {
  final _supabase = Supabase.instance.client;
  static const _bucket = 'app-releases';

  final _versionCtrl = TextEditingController();
  final _buildCtrl = TextEditingController();
  final _minBuildCtrl = TextEditingController(text: '0');
  final _notesCtrl = TextEditingController();

  String _flavor = 'karyawan';
  PlatformFile? _apk;
  bool _busy = false;
  List<Map<String, dynamic>> _versions = [];

  @override
  void initState() {
    super.initState();
    _loadVersions();
  }

  @override
  void dispose() {
    _versionCtrl.dispose();
    _buildCtrl.dispose();
    _minBuildCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadVersions() async {
    final rows = await _supabase
        .from('app_versions')
        .select()
        .order('created_at', ascending: false)
        .limit(20);
    if (!mounted) return;
    setState(() => _versions = List<Map<String, dynamic>>.from(rows));
  }

  Future<void> _pickApk() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['apk'],
      withData: true, // wajib di web agar bytes tersedia
    );
    if (result != null && result.files.single.bytes != null) {
      setState(() => _apk = result.files.single);
    }
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: error ? Colors.red.shade700 : null,
      ),
    );
  }

  Future<void> _submit() async {
    final version = _versionCtrl.text.trim();
    final build = int.tryParse(_buildCtrl.text.trim());
    final minBuild = int.tryParse(_minBuildCtrl.text.trim()) ?? 0;

    if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
      return _snack('Versi harus berformat 1.0.2', error: true);
    }
    if (build == null || build <= 0) {
      return _snack('Build number harus berupa angka > 0', error: true);
    }
    if (_apk == null) {
      return _snack('Pilih file APK dulu', error: true);
    }

    setState(() => _busy = true);
    String? uploadedPath;
    try {
      // Build number harus lebih besar dari versi terbaru flavor ini
      final latest = await _supabase
          .from('app_versions')
          .select('build_number')
          .eq('platform', 'android')
          .eq('flavor', _flavor)
          .order('build_number', ascending: false)
          .limit(1)
          .maybeSingle();
      if (latest != null && build <= (latest['build_number'] as int)) {
        _snack(
          'Build number harus lebih besar dari ${latest['build_number']} '
          '(versi terbaru $_flavor)',
          error: true,
        );
        return;
      }

      // 1) Upload APK dulu (nama unik per versi, tidak menimpa file lama)
      uploadedPath = '$_flavor/$_flavor-$version-b$build.apk';
      await _supabase.storage.from(_bucket).uploadBinary(
            uploadedPath,
            _apk!.bytes!,
            fileOptions: const FileOptions(
              contentType: 'application/vnd.android.package-archive',
              upsert: false,
            ),
          );
      final url = _supabase.storage.from(_bucket).getPublicUrl(uploadedPath);

      // 2) Baru insert barisnya
      await _supabase.from('app_versions').insert({
        'platform': 'android',
        'flavor': _flavor,
        'version_name': version,
        'build_number': build,
        'min_build_number': minBuild,
        'apk_url': url,
        'release_notes': _notesCtrl.text.trim(),
        'is_active': true,
      });

      _snack('Rilis $version+$build ($_flavor) berhasil dipublikasikan');
      setState(() {
        _apk = null;
        _versionCtrl.clear();
        _buildCtrl.clear();
        _notesCtrl.clear();
      });
      await _loadVersions();
    } on StorageException catch (e) {
      _snack('Upload gagal: ${e.message}', error: true);
    } on PostgrestException catch (e) {
      _snack(
        'File terupload (${uploadedPath ?? '-'}) tapi simpan data gagal: '
        '${e.message}',
        error: true,
      );
    } catch (e) {
      _snack('Terjadi kesalahan: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleActive(Map<String, dynamic> row, bool value) async {
    try {
      await _supabase
          .from('app_versions')
          .update({'is_active': value}).eq('id', row['id']);
      await _loadVersions();
    } on PostgrestException catch (e) {
      _snack('Gagal mengubah status: ${e.message}', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sizeMb =
        _apk == null ? null : (_apk!.size / (1024 * 1024)).toStringAsFixed(1);

    return Scaffold(
      appBar: AppBar(title: const Text('Rilis Aplikasi Mobile')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('Rilis versi baru',
                            style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          value: _flavor,
                          decoration: const InputDecoration(
                              labelText: 'Aplikasi (flavor)',
                              border: OutlineInputBorder()),
                          items: const [
                            DropdownMenuItem(
                                value: 'karyawan', child: Text('karyawan')),
                            DropdownMenuItem(
                                value: 'admin', child: Text('admin')),
                          ],
                          onChanged: _busy
                              ? null
                              : (v) => setState(() => _flavor = v!),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _versionCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Versi (mis. 1.0.2)',
                                    border: OutlineInputBorder()),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: _buildCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                    labelText: 'Build number (mis. 3)',
                                    border: OutlineInputBorder()),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _minBuildCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText:
                                'Build minimum (wajib update jika di bawah ini)',
                            helperText: 'Isi 0 jika update tidak wajib',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _notesCtrl,
                          maxLines: 3,
                          decoration: const InputDecoration(
                              labelText: 'Catatan rilis',
                              border: OutlineInputBorder()),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _pickApk,
                          icon: const Icon(Icons.attach_file),
                          label: Text(_apk == null
                              ? 'Pilih file APK'
                              : '${_apk!.name} ($sizeMb MB)'),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _busy ? null : _submit,
                          icon: _busy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.cloud_upload),
                          label: Text(_busy
                              ? 'Mengunggah... jangan tutup halaman'
                              : 'Upload & Publikasikan'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text('Riwayat rilis',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                if (_versions.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('Belum ada rilis.'),
                  ),
                for (final v in _versions)
                  Card(
                    child: ListTile(
                      title: Text(
                          '${v['flavor']} ${v['version_name']}+${v['build_number']}'),
                      subtitle: Text('Min build: ${v['min_build_number']}'
                          '${(v['release_notes'] ?? '').toString().isEmpty ? '' : '\n${v['release_notes']}'}'),
                      isThreeLine:
                          (v['release_notes'] ?? '').toString().isNotEmpty,
                      trailing: Switch(
                        value: v['is_active'] == true,
                        onChanged: (val) => _toggleActive(v, val),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
