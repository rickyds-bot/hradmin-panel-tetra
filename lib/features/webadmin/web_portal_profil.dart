import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'web_portal_common.dart';

class _ChildInput {
  final TextEditingController nameCtrl = TextEditingController();
  DateTime? birthDate;
}

/// Profil karyawan (sama dengan tab Profil di aplikasi mobile): foto, data diri,
/// data keluarga (termasuk anak), kontak darurat, ubah password, logout.
class WebProfilPage extends StatefulWidget {
  final Map<String, dynamic> userData;
  final Future<void> Function() onProfileUpdated;
  final VoidCallback onLogout;

  const WebProfilPage({
    super.key,
    required this.userData,
    required this.onProfileUpdated,
    required this.onLogout,
  });

  @override
  State<WebProfilPage> createState() => _WebProfilPageState();
}

class _WebProfilPageState extends State<WebProfilPage> {
  static const List<String> _religions = [
    'Islam',
    'Kristen Protestan',
    'Kristen Katolik',
    'Hindu',
    'Budha',
    'Konghucu',
    'Lainnya',
  ];
  static const List<String> _educations = [
    'SD',
    'SMP',
    'SMA/SMK',
    'D3',
    'D4',
    'S1',
    'S2',
    'S3',
  ];
  static const List<String> _genders = ['Laki-laki', 'Perempuan'];
  static const List<String> _maritals = ['Single', 'Menikah', 'Bercerai'];

  bool _isEditing = false;
  bool _isSaving = false;
  bool _isUploadingPhoto = false;

  final _nameCtrl = TextEditingController();
  final _birthPlaceCtrl = TextEditingController();
  final _ktpCtrl = TextEditingController();
  final _npwpCtrl = TextEditingController();
  final _addrKtpCtrl = TextEditingController();
  final _addrNowCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _spouseCtrl = TextEditingController();
  final _emerNameCtrl = TextEditingController();
  final _emerPhoneCtrl = TextEditingController();

  DateTime? _birthDate;
  DateTime? _spouseBirthDate;
  String? _religion;
  String? _education;
  String? _gender;
  String _marital = 'Single';
  final List<_ChildInput> _children = [];

  String? _photoUrl;
  String _deptName = '-';

  @override
  void initState() {
    super.initState();
    _loadForm();
    _loadDept();
  }

  @override
  void didUpdateWidget(WebProfilPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.userData != oldWidget.userData && !_isEditing) _loadForm();
  }

  @override
  void dispose() {
    for (final c in [
      _nameCtrl,
      _birthPlaceCtrl,
      _ktpCtrl,
      _npwpCtrl,
      _addrKtpCtrl,
      _addrNowCtrl,
      _phoneCtrl,
      _spouseCtrl,
      _emerNameCtrl,
      _emerPhoneCtrl,
    ]) {
      c.dispose();
    }
    for (final c in _children) {
      c.nameCtrl.dispose();
    }
    super.dispose();
  }

  // ------------------------------------------------------------- DATA
  DateTime? _parseDate(String? s) {
    if (s == null || s.trim().isEmpty || s == 'null') return null;
    try {
      if (s.contains('-')) {
        final p = s.split('T')[0].split('-');
        if (p.length == 3) {
          if (p[2].length == 4) {
            return DateTime(int.parse(p[2]), int.parse(p[1]), int.parse(p[0]));
          } else if (p[0].length == 4) {
            return DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
          }
        }
      }
      return DateTime.tryParse(s);
    } catch (_) {
      return null;
    }
  }

  String _s(String key) => (widget.userData[key] ?? '').toString();

  void _loadForm() {
    final u = widget.userData;
    _nameCtrl.text = _s('full_name');
    _birthPlaceCtrl.text = _s('birth_place');
    _ktpCtrl.text = _s('ktp_number');
    _npwpCtrl.text = _s('npwp_number');
    _addrKtpCtrl.text = _s('address_ktp');
    _addrNowCtrl.text = _s('address_now');
    _phoneCtrl.text = _s('phone');
    _spouseCtrl.text = _s('spouse_name');
    _emerNameCtrl.text = _s('emergency_name');
    _emerPhoneCtrl.text = _s('emergency_phone');

    _religion = _religions.contains(u['religion']) ? u['religion'] : null;
    _education = _educations.contains(u['education']) ? u['education'] : null;
    _gender = _genders.contains(u['gender']) ? u['gender'] : null;
    _marital = _maritals.contains(u['marital_status'])
        ? u['marital_status']
        : 'Single';

    _birthDate = _parseDate(u['birth_date']?.toString());
    _spouseBirthDate = _parseDate(u['spouse_birth_date']?.toString());
    _photoUrl = u['photo_url']?.toString();

    for (final c in _children) {
      c.nameCtrl.dispose();
    }
    _children.clear();
    final raw = u['children_data'];
    if (raw is List) {
      for (final child in raw) {
        if (child is Map) {
          final ci = _ChildInput();
          ci.nameCtrl.text = child['name']?.toString() ?? '';
          ci.birthDate = _parseDate(child['birth_date']?.toString());
          _children.add(ci);
        }
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _loadDept() async {
    try {
      final id = widget.userData['department_id'];
      if (id == null) return;
      final row = await Supabase.instance.client
          .from('departments')
          .select('name')
          .eq('id', id)
          .maybeSingle();
      if (row != null && mounted) {
        setState(() => _deptName = (row['name'] ?? '-').toString());
      }
    } catch (_) {}
  }

  Future<void> _deleteOldPhoto(String? oldUrl) async {
    if (oldUrl == null || oldUrl.isEmpty) return;
    try {
      final segments = Uri.parse(oldUrl).pathSegments;
      final idx = segments.indexOf('profile_photos');
      if (idx == -1 || idx == segments.length - 1) return;
      await Supabase.instance.client.storage
          .from('profile_photos')
          .remove([segments.sublist(idx + 1).join('/')]);
    } catch (_) {}
  }

  Future<void> _uploadPhoto() async {
    final XFile? image = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1024,
      maxHeight: 1024,
    );
    if (image == null) return;

    setState(() => _isUploadingPhoto = true);
    try {
      final String? oldUrl =
          _photoUrl ?? widget.userData['photo_url']?.toString();
      final raw = await image.readAsBytes();
      final compressed = portalCompressJpg(raw, maxWidth: 800, quality: 70);
      final String ext = compressed != null
          ? 'jpg'
          : (image.name.contains('.')
              ? image.name.split('.').last.toLowerCase()
              : 'jpg');
      final fileName =
          'profil_${widget.userData['id']}_${DateTime.now().millisecondsSinceEpoch}.$ext';

      await Supabase.instance.client.storage
          .from('profile_photos')
          .uploadBinary(
            fileName,
            compressed ?? raw,
            fileOptions: FileOptions(
                contentType: compressed != null ? 'image/jpeg' : 'image/$ext'),
          );

      final imageUrl = Supabase.instance.client.storage
              .from('profile_photos')
              .getPublicUrl(fileName) +
          '?v=${DateTime.now().millisecondsSinceEpoch}';

      await Supabase.instance.client
          .from('employees')
          .update({'photo_url': imageUrl}).eq('id', widget.userData['id']);

      await _deleteOldPhoto(oldUrl);

      if (!mounted) return;
      setState(() => _photoUrl = imageUrl);
      await widget.onProfileUpdated();
      if (mounted) portalSnack(context, 'Foto profil berhasil diperbarui!');
    } catch (e) {
      portalSnack(context, 'Gagal upload: $e', error: true);
    } finally {
      if (mounted) setState(() => _isUploadingPhoto = false);
    }
  }

  Future<void> _save() async {
    if (_nameCtrl.text.trim().isEmpty) {
      portalSnack(context, 'Nama lengkap tidak boleh kosong.', error: true);
      return;
    }
    setState(() => _isSaving = true);
    try {
      final childrenJson = _children
          .map((c) => {
                'name': c.nameCtrl.text.trim(),
                'birth_date':
                    c.birthDate != null ? portalYmd(c.birthDate!) : null,
              })
          .toList();

      await Supabase.instance.client.from('employees').update({
        'full_name': _nameCtrl.text.trim(),
        'birth_place': _birthPlaceCtrl.text.trim(),
        'birth_date': _birthDate != null ? portalYmd(_birthDate!) : null,
        'gender': _gender,
        'religion': _religion,
        'marital_status': _marital,
        'ktp_number': _ktpCtrl.text.trim(),
        'npwp_number': _npwpCtrl.text.trim(),
        'address_ktp': _addrKtpCtrl.text.trim(),
        'address_now': _addrNowCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
        'education': _education,
        'spouse_name': _spouseCtrl.text.trim(),
        'spouse_birth_date':
            _spouseBirthDate != null ? portalYmd(_spouseBirthDate!) : null,
        'children_data': childrenJson,
        'emergency_name': _emerNameCtrl.text.trim(),
        'emergency_phone': _emerPhoneCtrl.text.trim(),
      }).eq('id', widget.userData['id']);

      if (!mounted) return;
      setState(() => _isEditing = false);
      await widget.onProfileUpdated();
      if (mounted) portalSnack(context, 'Profil berhasil diperbarui!');
    } catch (e) {
      portalSnack(context, 'Error: $e', error: true);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<DateTime?> _pickDate(DateTime? initial) {
    return showDatePicker(
      context: context,
      initialDate: initial ?? DateTime(1990),
      firstDate: DateTime(1940),
      lastDate: DateTime.now(),
    );
  }

  // --------------------------------------------------------- ubah password
  void _showChangePassword() {
    final newCtrl = TextEditingController();
    final confCtrl = TextEditingController();
    bool updating = false;
    bool obscure = true;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        return AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(Icons.lock_reset, color: Colors.blue[800]),
              const SizedBox(width: 10),
              Text('Ubah Password',
                  style: GoogleFonts.plusJakartaSans(
                      fontSize: 15, fontWeight: FontWeight.bold)),
            ],
          ),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: newCtrl,
                  obscureText: obscure,
                  style: const TextStyle(fontSize: 13),
                  decoration: portalDeco('Password Baru').copyWith(
                    suffixIcon: IconButton(
                      icon: Icon(
                          obscure
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                          size: 18),
                      onPressed: () => setD(() => obscure = !obscure),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: confCtrl,
                  obscureText: obscure,
                  style: const TextStyle(fontSize: 13),
                  decoration: portalDeco('Konfirmasi Password Baru'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: updating ? null : () => Navigator.pop(ctx),
              child: const Text('Batal', style: TextStyle(fontSize: 13)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue[800],
                foregroundColor: Colors.white,
                elevation: 0,
              ),
              onPressed: updating
                  ? null
                  : () async {
                      final pass = newCtrl.text;
                      if (pass.isEmpty || confCtrl.text.isEmpty) {
                        portalSnack(context, 'Password tidak boleh kosong!',
                            error: true);
                        return;
                      }
                      if (pass != confCtrl.text) {
                        portalSnack(context, 'Password baru tidak cocok!',
                            error: true);
                        return;
                      }
                      if (pass.length < 6) {
                        portalSnack(context, 'Password minimal 6 karakter!',
                            error: true);
                        return;
                      }
                      setD(() => updating = true);
                      try {
                        await Supabase.instance.client.auth
                            .updateUser(UserAttributes(password: pass));
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          portalSnack(context, 'Password berhasil diubah!');
                        }
                      } catch (e) {
                        if (mounted) {
                          portalSnack(context, 'Gagal mengubah password: $e',
                              error: true);
                        }
                        if (ctx.mounted) setD(() => updating = false);
                      }
                    },
              child: updating
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Text('Simpan', style: TextStyle(fontSize: 13)),
            ),
          ],
        );
      }),
    );
  }

  Future<void> _confirmLogout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Konfirmasi', style: TextStyle(fontSize: 15)),
        content: const Text('Apakah Anda yakin ingin keluar?',
            style: TextStyle(fontSize: 13)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ya, Keluar'),
          ),
        ],
      ),
    );
    if (ok == true) widget.onLogout();
  }

  // --------------------------------------------------------------- UI
  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            children: [
              _buildHeader(),
              const SizedBox(height: 16),
              _buildDataDiri(),
              const SizedBox(height: 16),
              _buildKeluarga(),
              const SizedBox(height: 16),
              _buildDarurat(),
              const SizedBox(height: 16),
              _buildActions(),
              if (!_isEditing) ...[
                const SizedBox(height: 16),
                _buildAccount(),
              ],
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final photo = _photoUrl ?? '';
    final joinRaw = _s('join_date');
    final join = _parseDate(joinRaw);

    Widget stat(String label, String value) => Expanded(
          child: Column(
            children: [
              Text(label,
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade500)),
              const SizedBox(height: 4),
              Text(value,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey.shade800)),
            ],
          ),
        );

    return PortalCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Stack(
            alignment: Alignment.bottomRight,
            children: [
              CircleAvatar(
                key: ValueKey(photo),
                radius: 48,
                backgroundColor: Colors.grey.shade300,
                backgroundImage:
                    photo.startsWith('http') ? NetworkImage(photo) : null,
                child: photo.startsWith('http')
                    ? null
                    : const Icon(Icons.person, size: 40, color: Colors.white),
              ),
              if (_isUploadingPhoto)
                const Positioned.fill(child: CircularProgressIndicator()),
              InkWell(
                onTap: _isUploadingPhoto ? null : _uploadPhoto,
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.all(7),
                  decoration: const BoxDecoration(
                      color: Colors.blue, shape: BoxShape.circle),
                  child: const Icon(Icons.camera_alt,
                      color: Colors.white, size: 18),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _isEditing ? 'Mode Edit Profil' : _s('full_name'),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: _isEditing ? Colors.orange.shade800 : Colors.black,
            ),
          ),
          if (!_isEditing)
            Text(_s('nik').isEmpty ? '-' : _s('nik'),
                style: const TextStyle(color: Colors.grey, fontSize: 13)),
          const Divider(height: 28),
          Row(
            children: [
              stat('Divisi', _deptName),
              Container(height: 26, width: 1, color: Colors.grey.shade300),
              stat('Jabatan',
                  _s('jabatan_name').isEmpty ? '-' : _s('jabatan_name')),
              Container(height: 26, width: 1, color: Colors.grey.shade300),
              stat('Join Date', join == null ? '-' : portalFmtDate(join)),
            ],
          ),
        ],
      ),
    );
  }

  // Dua kolom di layar lebar, satu kolom di layar sempit.
  Widget _grid(List<Widget> items) {
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth >= 520 ? (c.maxWidth - 12) / 2 : c.maxWidth;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: items.map((e) => SizedBox(width: w, child: e)).toList(),
      );
    });
  }

  Widget _readTile(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
        const SizedBox(height: 2),
        Text(value.isEmpty ? '-' : value,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      ],
    );
  }

  Widget _text(String label, TextEditingController c, {int maxLines = 1}) {
    if (!_isEditing) return _readTile(label, c.text);
    return TextField(
      controller: c,
      maxLines: maxLines,
      style: const TextStyle(fontSize: 13),
      decoration: portalDeco(label),
    );
  }

  Widget _dropdown(String label, String? value, List<String> items,
      ValueChanged<String?> onChanged) {
    if (!_isEditing) return _readTile(label, value ?? '');
    return DropdownButtonFormField<String>(
      value: value,
      isExpanded: true,
      style: const TextStyle(fontSize: 13, color: Colors.black87),
      decoration: portalDeco(label),
      items: items
          .map((e) => DropdownMenuItem(
              value: e, child: Text(e, style: const TextStyle(fontSize: 13))))
          .toList(),
      onChanged: onChanged,
    );
  }

  Widget _date(String label, DateTime? date, VoidCallback onTap) {
    final text = date != null ? portalFmtDate(date) : '';
    if (!_isEditing) return _readTile(label, text);
    return InkWell(
      onTap: onTap,
      child: InputDecorator(
        decoration: portalDeco(label),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(text.isEmpty ? 'Pilih Tanggal' : text,
                style: TextStyle(
                    fontSize: 13,
                    color: text.isEmpty ? Colors.black45 : Colors.black87)),
            const Icon(Icons.calendar_today, size: 16, color: Colors.grey),
          ],
        ),
      ),
    );
  }

  Widget _section(String title, IconData icon, List<Widget> children) {
    return PortalCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          portalTitle(title, icon: icon),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    );
  }

  Widget _buildDataDiri() {
    return _section('Data Diri', Icons.person_outline, [
      _grid([
        _text('Nama Lengkap', _nameCtrl),
        _text('Tempat Lahir', _birthPlaceCtrl),
        _date('Tanggal Lahir', _birthDate, () async {
          final p = await _pickDate(_birthDate);
          if (p != null) setState(() => _birthDate = p);
        }),
        _dropdown('Jenis Kelamin', _gender, _genders,
            (v) => setState(() => _gender = v)),
        _dropdown('Agama', _religion, _religions,
            (v) => setState(() => _religion = v)),
        _dropdown('Pendidikan Terakhir', _education, _educations,
            (v) => setState(() => _education = v)),
        _text('Nomor KTP', _ktpCtrl),
        _text('Nomor NPWP', _npwpCtrl),
        _text('Nomor HP', _phoneCtrl),
      ]),
      const SizedBox(height: 12),
      _text('Alamat Sesuai KTP', _addrKtpCtrl, maxLines: 2),
      const SizedBox(height: 12),
      _text('Alamat Domisili', _addrNowCtrl, maxLines: 2),
    ]);
  }

  Widget _buildKeluarga() {
    return _section('Data Keluarga', Icons.family_restroom, [
      _grid([
        _dropdown('Status Pernikahan', _marital, _maritals,
            (v) => setState(() => _marital = v ?? 'Single')),
        if (_marital != 'Single') _text('Nama Suami/Istri', _spouseCtrl),
        if (_marital != 'Single')
          _date('Tanggal Lahir Suami/Istri', _spouseBirthDate, () async {
            final p = await _pickDate(_spouseBirthDate);
            if (p != null) setState(() => _spouseBirthDate = p);
          }),
      ]),
      const Divider(height: 28),
      Text('Data Anak',
          style: GoogleFonts.plusJakartaSans(
              fontSize: 13, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      if (!_isEditing && _children.isEmpty)
        const Text('- Tidak ada data anak -',
            style: TextStyle(
                color: Colors.grey, fontStyle: FontStyle.italic, fontSize: 12)),
      ...List.generate(_children.length, (i) {
        final c = _children[i];
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.grey.shade50,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.grey.shade200),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Anak ke-${i + 1}',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Colors.blue.shade700)),
                  ),
                  if (_isEditing)
                    InkWell(
                      onTap: () => setState(() {
                        _children[i].nameCtrl.dispose();
                        _children.removeAt(i);
                      }),
                      child: const Icon(Icons.remove_circle,
                          color: Colors.red, size: 20),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              _grid([
                _text('Nama Anak', c.nameCtrl),
                _date('Tanggal Lahir', c.birthDate, () async {
                  final p = await _pickDate(c.birthDate);
                  if (p != null) setState(() => c.birthDate = p);
                }),
              ]),
            ],
          ),
        );
      }),
      if (_isEditing && _children.length < 5)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.add_circle_outline, size: 18),
            label:
                const Text('Tambah Data Anak', style: TextStyle(fontSize: 13)),
            onPressed: () => setState(() => _children.add(_ChildInput())),
          ),
        ),
    ]);
  }

  Widget _buildDarurat() {
    return _section('Kontak Darurat', Icons.contact_emergency_outlined, [
      _grid([
        _text('Nama Kontak', _emerNameCtrl),
        _text('Nomor HP', _emerPhoneCtrl),
      ]),
    ]);
  }

  Widget _buildActions() {
    if (_isEditing) {
      return Row(
        children: [
          Expanded(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                foregroundColor: Colors.red,
                side: const BorderSide(color: Colors.red),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: _isSaving
                  ? null
                  : () {
                      setState(() => _isEditing = false);
                      _loadForm();
                    },
              child: const Text('Batal', style: TextStyle(fontSize: 13)),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green.shade700,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: _isSaving ? null : _save,
              child: _isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Text('Simpan Perubahan',
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      );
    }
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        icon: const Icon(Icons.edit, size: 18),
        label: const Text('Update Data Profil',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.blue.shade800,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        onPressed: () => setState(() => _isEditing = true),
      ),
    );
  }

  Widget _buildAccount() {
    Widget tile(IconData icon, String text, VoidCallback onTap,
        {Color color = Colors.red}) {
      return ListTile(
        leading: Icon(icon, color: color),
        title: Text(text,
            style: TextStyle(
                fontSize: 13, fontWeight: FontWeight.bold, color: color)),
        trailing: const Icon(Icons.chevron_right, color: Colors.grey),
        onTap: onTap,
      );
    }

    return PortalCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          tile(Icons.lock_outline, 'Ubah Password', _showChangePassword),
          const Divider(height: 1),
          tile(Icons.logout, 'Logout', _confirmLogout),
        ],
      ),
    );
  }
}
