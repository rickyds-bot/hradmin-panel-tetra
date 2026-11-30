import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'web_portal_common.dart';

/// Menu Pengajuan: Cuti/Izin | Lembur (sama dengan aplikasi mobile).
class WebPengajuanPage extends StatelessWidget {
  final Map<String, dynamic> userData;
  const WebPengajuanPage({super.key, required this.userData});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          Container(
            color: Colors.white,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: TabBar(
                  labelColor: Colors.blue[800],
                  unselectedLabelColor: Colors.black54,
                  indicatorColor: Colors.blue[800],
                  labelStyle: GoogleFonts.plusJakartaSans(
                      fontSize: 13, fontWeight: FontWeight.bold),
                  unselectedLabelStyle:
                      GoogleFonts.plusJakartaSans(fontSize: 13),
                  tabs: const [
                    Tab(text: 'Cuti / Izin'),
                    Tab(text: 'Lembur'),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              children: [
                _WebCutiForm(userData: userData),
                _WebLemburForm(userData: userData),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// =====================================================================
// CUTI / IZIN
// =====================================================================
class _WebCutiForm extends StatefulWidget {
  final Map<String, dynamic> userData;
  const _WebCutiForm({required this.userData});

  @override
  State<_WebCutiForm> createState() => _WebCutiFormState();
}

class _WebCutiFormState extends State<_WebCutiForm> {
  final GlobalKey<_CutiHistoryState> _historyKey =
      GlobalKey<_CutiHistoryState>();
  final _reasonCtrl = TextEditingController();
  bool _isSubmitting = false;
  int _remainingLeave = 0;
  DateTimeRange? _dateRange;
  DateTime? _nextResetDate;

  String _mode = 'Cuti';
  String? _selectedLeaveType;
  XFile? _lampiran;

  static const List<String> _opsiCuti = [
    'Cuti Tahunan',
    'Cuti Melahirkan',
    'Cuti Khusus (Menikah, Kedukaan & Lahiran)',
  ];
  static const List<String> _opsiIzin = [
    'Izin Pribadi',
    'Izin Sakit',
    'Dinas Luar',
  ];

  @override
  void initState() {
    super.initState();
    _fetchRemainingLeave();
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchRemainingLeave() async {
    try {
      final userUuid = Supabase.instance.client.auth.currentUser?.id;
      if (userUuid == null) return;

      final data = await Supabase.instance.client
          .from('leave_balance')
          .select('*')
          .eq('user_id', userUuid)
          .maybeSingle();

      if (!mounted || data == null) return;

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);

      if (data['next_reset_date'] != null) {
        final DateTime nextReset =
            DateTime.parse(data['next_reset_date'].toString());

        if (today.isAfter(nextReset) || today.isAtSameMomentAs(nextReset)) {
          final DateTime newResetDate =
              DateTime(nextReset.year + 1, nextReset.month, nextReset.day);

          await Supabase.instance.client.from('leave_balance').update({
            'total_leave': 12,
            'used_leave': 0,
            'remaining_leave': 12,
            'next_reset_date': portalYmd(newResetDate),
          }).eq('user_id', userUuid);

          if (!mounted) return;
          setState(() {
            _remainingLeave = 12;
            _nextResetDate = newResetDate;
          });
          return;
        }
      }

      setState(() {
        _remainingLeave = data['remaining_leave'] ?? 0;
        if (data['next_reset_date'] != null) {
          _nextResetDate =
              DateTime.tryParse(data['next_reset_date'].toString());
        }
      });
    } catch (e) {
      debugPrint('Error loading leave balance: $e');
    }
  }

  Future<void> _pickLampiran() async {
    final XFile? file = await ImagePicker()
        .pickImage(source: ImageSource.gallery, imageQuality: 70);
    if (file != null) setState(() => _lampiran = file);
  }

  Future<void> _pickDates() async {
    if (_selectedLeaveType == null) {
      portalSnack(context, 'Pilih jenis cuti/izin terlebih dahulu!',
          error: true);
      return;
    }

    DateTime firstAllowedDate = DateTime.now();
    if (_mode == 'Cuti' && _selectedLeaveType == 'Cuti Tahunan') {
      firstAllowedDate = DateTime.now().add(const Duration(days: 7));
    } else if (_mode == 'Izin') {
      firstAllowedDate = DateTime.now().subtract(const Duration(days: 14));
    }

    if (_selectedLeaveType == 'Cuti Melahirkan') {
      final pickedDate = await showDatePicker(
        context: context,
        initialDate: firstAllowedDate,
        firstDate: firstAllowedDate,
        lastDate: DateTime.now().add(const Duration(days: 365)),
        helpText: 'Pilih Tanggal Mulai Cuti Melahirkan',
      );
      if (pickedDate != null) {
        setState(() {
          _dateRange = DateTimeRange(
            start: pickedDate,
            end: portalHitungTanggalSelesaiMelahirkan(pickedDate),
          );
        });
      }
    } else {
      final picked = await showDateRangePicker(
        context: context,
        firstDate: firstAllowedDate,
        lastDate: DateTime.now().add(const Duration(days: 365)),
        helpText: 'Pilih Rentang Tanggal',
      );
      if (picked != null) setState(() => _dateRange = picked);
    }
  }

  Future<void> _ajukanCuti() async {
    final userUuid = Supabase.instance.client.auth.currentUser?.id;
    if (userUuid == null) return;
    if (_selectedLeaveType == null ||
        _dateRange == null ||
        _reasonCtrl.text.trim().isEmpty) {
      portalSnack(context, 'Mohon lengkapi semua data!', error: true);
      return;
    }

    if (_selectedLeaveType == 'Izin Sakit' && _lampiran == null) {
      portalSnack(context, 'Surat Dokter wajib dilampirkan untuk Izin Sakit!',
          error: true);
      return;
    }

    if (_mode == 'Cuti' && _selectedLeaveType == 'Cuti Tahunan') {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final startDate = DateTime(_dateRange!.start.year,
          _dateRange!.start.month, _dateRange!.start.day);
      if (startDate.difference(today).inDays < 7) {
        portalSnack(
            context, 'Pengajuan Cuti Tahunan wajib minimal 7 hari sebelumnya!',
            error: true);
        return;
      }
    }

    final DateTime startDateToSave = _dateRange!.start;
    final DateTime endDateToSave = _dateRange!.end;
    // Durasi saldo = hari kerja saja (Sabtu, Minggu & tanggal merah tidak dihitung)
    final int duration =
        await portalHitungHariCutiKerja(startDateToSave, endDateToSave);
    if (!mounted) return;

    if (_selectedLeaveType == 'Cuti Tahunan' && duration == 0) {
      portalSnack(context,
          'Tanggal yang dipilih hanya Sabtu/Minggu/tanggal merah. Pilih minimal satu hari kerja.',
          error: true);
      return;
    }

    if (_selectedLeaveType == 'Cuti Tahunan' && duration > _remainingLeave) {
      portalSnack(context, 'Durasi cuti melebihi sisa saldo cuti tahunan!',
          error: true);
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      String? attachmentUrl;
      if (_lampiran != null) {
        final raw = await _lampiran!.readAsBytes();
        final compressed = portalCompressJpg(raw);
        final String ext = compressed != null
            ? 'jpg'
            : (_lampiran!.name.contains('.')
                ? _lampiran!.name.split('.').last
                : 'jpg');
        final fileName =
            '${widget.userData['id']}_${DateTime.now().millisecondsSinceEpoch}.$ext';

        await Supabase.instance.client.storage
            .from('medical_document')
            .uploadBinary(
              fileName,
              compressed ?? raw,
              fileOptions: FileOptions(
                  contentType: compressed != null ? 'image/jpeg' : null),
            );
        attachmentUrl = Supabase.instance.client.storage
            .from('medical_document')
            .getPublicUrl(fileName);
      }

      await Supabase.instance.client.from('leave_requests').insert({
        'user_id': userUuid,
        'employee_id': widget.userData['id'],
        'leave_type': _selectedLeaveType,
        'start_date': portalYmd(startDateToSave),
        'end_date': portalYmd(endDateToSave),
        'reason': _reasonCtrl.text.trim(),
        'attachment_url': attachmentUrl,
        'status': 'pending',
      });

      _reasonCtrl.clear();
      if (!mounted) return;
      setState(() {
        _dateRange = null;
        _lampiran = null;
        _selectedLeaveType = null;
      });
      _fetchRemainingLeave();
      _historyKey.currentState?.reload();
      portalSnack(
          context, 'Pengajuan berhasil dikirim & Atasan telah diberitahu!');
    } catch (e) {
      portalSnack(context, 'Gagal: $e', error: true);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = _mode == 'Cuti' ? _opsiCuti : _opsiIzin;

    final formColumn = Column(
      children: [
        // ---- saldo cuti
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.teal.shade50,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.teal.shade200),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  const Icon(Icons.info_outline, color: Colors.teal),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text('Jumlah Cuti Tahunan',
                        style: TextStyle(fontSize: 13)),
                  ),
                  Text('$_remainingLeave Hari',
                      style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          color: Colors.teal)),
                ],
              ),
              if (_nextResetDate != null) ...[
                const SizedBox(height: 6),
                Text(
                  'Sisa cuti reset pada: ${portalFmtDate(_nextResetDate!)}',
                  style: const TextStyle(
                      fontSize: 11,
                      color: Colors.teal,
                      fontWeight: FontWeight.bold),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        // ---- form
        PortalCard(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              portalTitle('Form Pengajuan', icon: Icons.edit_calendar),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<String>(
                  style: ButtonStyle(
                    textStyle:
                        WidgetStateProperty.all(const TextStyle(fontSize: 13)),
                  ),
                  segments: const [
                    ButtonSegment(value: 'Cuti', label: Text('Cuti')),
                    ButtonSegment(value: 'Izin', label: Text('Izin / Sakit')),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (v) => setState(() {
                    _mode = v.first;
                    _selectedLeaveType = null;
                    _lampiran = null;
                    _dateRange = null;
                  }),
                ),
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                value: _selectedLeaveType,
                isExpanded: true,
                style: const TextStyle(fontSize: 13, color: Colors.black87),
                decoration: portalDeco(
                    _mode == 'Cuti' ? 'Jenis Cuti' : 'Kategori Izin'),
                items: options
                    .map((t) => DropdownMenuItem(
                        value: t,
                        child: Text(t, style: const TextStyle(fontSize: 13))))
                    .toList(),
                onChanged: (v) => setState(() {
                  _selectedLeaveType = v;
                  _dateRange = null;
                }),
              ),
              const SizedBox(height: 14),
              if (_selectedLeaveType == 'Izin Sakit') ...[
                OutlinedButton.icon(
                  onPressed: _pickLampiran,
                  icon: Icon(
                    _lampiran == null ? Icons.upload_file : Icons.check_circle,
                    size: 18,
                    color: _lampiran == null ? Colors.blue : Colors.green,
                  ),
                  label: Text(
                    _lampiran == null
                        ? 'Unggah Surat Dokter (Wajib)'
                        : 'Surat Dokter: ${_lampiran!.name}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 46),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    side: BorderSide(
                        color: _lampiran == null ? Colors.blue : Colors.green),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              OutlinedButton.icon(
                onPressed: _pickDates,
                icon: const Icon(Icons.calendar_today, size: 18),
                label: Text(
                  _dateRange == null
                      ? (_selectedLeaveType == 'Cuti Melahirkan'
                          ? 'Pilih Tanggal Mulai'
                          : 'Pilih Rentang Tanggal')
                      : '${portalFmtDate(_dateRange!.start)} s/d ${portalFmtDate(_dateRange!.end)}',
                  style: const TextStyle(fontSize: 13),
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 46),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
              ),
              if (_mode == 'Cuti' && _selectedLeaveType == 'Cuti Tahunan')
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    '*Pengajuan cuti tahunan minimal 7 hari sebelumnya',
                    style: TextStyle(
                        fontSize: 11,
                        color: Colors.red,
                        fontWeight: FontWeight.bold),
                  ),
                ),
              const SizedBox(height: 14),
              TextField(
                controller: _reasonCtrl,
                style: const TextStyle(fontSize: 13),
                decoration: portalDeco('Keterangan / Alasan'),
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _isSubmitting ? null : _ajukanCuti,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.teal.shade700,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  child: _isSubmitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Text('Kirim Pengajuan',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        ),
      ],
    );

    return _twoPane(form: formColumn, history: _CutiHistory(key: _historyKey));
  }
}

// =====================================================================
// LEMBUR
// =====================================================================
class _WebLemburForm extends StatefulWidget {
  final Map<String, dynamic> userData;
  const _WebLemburForm({required this.userData});

  @override
  State<_WebLemburForm> createState() => _WebLemburFormState();
}

class _WebLemburFormState extends State<_WebLemburForm> {
  final GlobalKey<_LemburHistoryState> _historyKey =
      GlobalKey<_LemburHistoryState>();
  final _reasonCtrl = TextEditingController();
  DateTime? _selectedDate;
  TimeOfDay? _startTime;
  TimeOfDay? _endTime;
  bool _isSubmitting = false;

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      // Lembur boleh diajukan sampai 3 minggu (21 hari) setelah tanggal lembur
      firstDate: DateTime.now().subtract(const Duration(days: 21)),
      lastDate: DateTime.now().add(const Duration(days: 7)),
    );
    if (picked != null) setState(() => _selectedDate = picked);
  }

  Future<void> _pickTime({required bool isStart}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked != null) {
      setState(() {
        if (isStart) {
          _startTime = picked;
        } else {
          _endTime = picked;
        }
      });
    }
  }

  Future<void> _ajukanLembur() async {
    if (_selectedDate == null ||
        _startTime == null ||
        _endTime == null ||
        _reasonCtrl.text.trim().isEmpty) {
      portalSnack(context, 'Mohon lengkapi semua data lembur!', error: true);
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      final DateTime startDateTime = DateTime(
        _selectedDate!.year,
        _selectedDate!.month,
        _selectedDate!.day,
        _startTime!.hour,
        _startTime!.minute,
      );

      DateTime endDateTime = DateTime(
        _selectedDate!.year,
        _selectedDate!.month,
        _selectedDate!.day,
        _endTime!.hour,
        _endTime!.minute,
      );

      if (endDateTime.isBefore(startDateTime)) {
        endDateTime = endDateTime.add(const Duration(days: 1));
      }

      final int durationInMinutes =
          endDateTime.difference(startDateTime).inMinutes;
      final double durationInHours = durationInMinutes / 60.0;

      // Aturan: minimal lembur 60 menit (semua jabatan kecuali CS & Security)
      final String jabatanUser = (widget.userData['jabatan_name'] ?? '')
          .toString()
          .trim()
          .toLowerCase();
      const List<String> jabatanTanpaAturan = ['security', 'cs'];
      if (!jabatanTanpaAturan.contains(jabatanUser) && durationInMinutes < 60) {
        portalSnack(context, 'Minimal lembur adalah 60 menit.', error: true);
        return;
      }

      // Cegah pengajuan ganda: 1 tanggal lembur hanya boleh 1 pengajuan
      // (pengajuan yang ditolak boleh diajukan ulang)
      final String tglStr = portalYmd(_selectedDate!);
      final existing = await Supabase.instance.client
          .from('overtime_requests')
          .select('id, status')
          .eq('employee_id', widget.userData['id'])
          .gte('start_time', '${tglStr}T00:00:00')
          .lte('start_time', '${tglStr}T23:59:59');
      final List<dynamic> aktif = existing.where((e) {
        final st = (e['status'] ?? 'pending').toString().trim().toLowerCase();
        return st != 'rejected' && st != 'ditolak';
      }).toList();
      if (aktif.isNotEmpty) {
        final String stLama =
            (aktif.first['status'] ?? 'pending').toString().toLowerCase();
        if (mounted) {
          portalSnack(context,
              'Lembur tanggal ${portalFmtDate(_selectedDate!)} sudah pernah diajukan (status: $stLama). Satu tanggal hanya bisa 1 pengajuan.',
              error: true);
        }
        return;
      }

      await Supabase.instance.client.from('overtime_requests').insert({
        'user_id': Supabase.instance.client.auth.currentUser!.id,
        'employee_id': widget.userData['id'],
        'start_time': startDateTime.toIso8601String(),
        'end_time': endDateTime.toIso8601String(),
        'duration_hours': durationInHours,
        'reason': _reasonCtrl.text.trim(),
        'status': 'pending',
        'notes': null,
      });

      _reasonCtrl.clear();
      if (!mounted) return;
      setState(() {
        _selectedDate = null;
        _startTime = null;
        _endTime = null;
      });
      _historyKey.currentState?.reload();
      portalSnack(context,
          'Pengajuan Lembur berhasil dikirim & Atasan telah diberitahu!');
    } catch (e) {
      portalSnack(context, 'Gagal: $e', error: true);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final formCard = PortalCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          portalTitle('Form Pengajuan Lembur', icon: Icons.more_time),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _pickDate,
            icon: const Icon(Icons.calendar_today, size: 18),
            label: Text(
              _selectedDate == null
                  ? 'Pilih Tanggal Mulai Lembur'
                  : portalFmtDateLong(_selectedDate!),
              style: const TextStyle(fontSize: 13),
            ),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 46),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _pickTime(isStart: true),
                  icon: const Icon(Icons.access_time, size: 18),
                  label: Text(
                    _startTime == null
                        ? 'Jam Mulai'
                        : portalFmtTod(_startTime!),
                    style: const TextStyle(fontSize: 13),
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 46),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _pickTime(isStart: false),
                  icon: const Icon(Icons.access_time_filled, size: 18),
                  label: Text(
                    _endTime == null ? 'Jam Selesai' : portalFmtTod(_endTime!),
                    style: const TextStyle(fontSize: 13),
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 46),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _reasonCtrl,
            maxLines: 2,
            style: const TextStyle(fontSize: 13),
            decoration: portalDeco('Detail Pekerjaan Lembur'),
          ),
          const SizedBox(height: 6),
          const Text(
            '*Minimal lembur 60 menit. Satu tanggal hanya bisa 1 pengajuan.',
            style: TextStyle(fontSize: 11, color: Colors.black54),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _isSubmitting ? null : _ajukanLembur,
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue.shade800,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              child: _isSubmitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Text('Kirim Pengajuan Lembur',
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );

    return _twoPane(form: formCard, history: _LemburHistory(key: _historyKey));
  }
}

// =====================================================================
// Tata letak: form di kiri, riwayat di kanan (layar lebar); atau atas-bawah.
// =====================================================================
Widget _twoPane({required Widget form, required Widget history}) {
  return SingleChildScrollView(
    padding: const EdgeInsets.all(20),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: LayoutBuilder(builder: (context, c) {
          if (c.maxWidth >= 900) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: form),
                const SizedBox(width: 20),
                Expanded(child: history),
              ],
            );
          }
          return Column(
            children: [form, const SizedBox(height: 20), history],
          );
        }),
      ),
    ),
  );
}

Widget _historyCard({
  required String title,
  required VoidCallback onRefresh,
  required bool loading,
  required String emptyText,
  required List<Widget> items,
}) {
  return PortalCard(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: portalTitle(title, icon: Icons.history)),
            IconButton(
              tooltip: 'Muat ulang',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.refresh, size: 18),
              onPressed: onRefresh,
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (loading)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(emptyText,
                style: const TextStyle(fontSize: 12, color: Colors.black54)),
          )
        else
          ...items,
      ],
    ),
  );
}

Widget _itemCard({
  required String title,
  required String line1,
  required String line2,
  String? line3,
  required String status,
}) {
  return Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.grey.shade50,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Colors.grey.shade200),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: GoogleFonts.plusJakartaSans(
                      fontSize: 13, fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(line1,
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(line2,
                  style: const TextStyle(
                      fontSize: 12,
                      fontStyle: FontStyle.italic,
                      color: Colors.black54)),
              if (line3 != null) ...[
                const SizedBox(height: 4),
                Text(line3,
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.blue.shade800)),
              ],
            ],
          ),
        ),
        const SizedBox(width: 10),
        portalStatusChip(status),
      ],
    ),
  );
}

// ---------------------------------------------------------- riwayat cuti
class _CutiHistory extends StatefulWidget {
  const _CutiHistory({super.key});

  @override
  State<_CutiHistory> createState() => _CutiHistoryState();
}

class _CutiHistoryState extends State<_CutiHistory> {
  bool _loading = true;
  List<Map<String, dynamic>> _rows = [];
  Map<int, String> _names = {};

  void reload() => _load();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final uid = Supabase.instance.client.auth.currentUser!.id;
      final data = await Supabase.instance.client
          .from('leave_requests')
          .select('*')
          .eq('user_id', uid)
          .order('created_at', ascending: false)
          .limit(30);
      final names = await portalLoadNames(data.map((r) => r['approved_by']));
      if (!mounted) return;
      setState(() {
        _rows = List<Map<String, dynamic>>.from(data);
        _names = names;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      portalSnack(context, 'Gagal memuat riwayat cuti: $e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _historyCard(
      title: 'Riwayat Cuti / Izin',
      onRefresh: _load,
      loading: _loading,
      emptyText: 'Belum ada riwayat cuti',
      items: _rows.map((row) {
        final status = (row['status'] ?? 'pending').toString();
        final appId = int.tryParse(row['approved_by']?.toString() ?? '');
        final approver = appId != null ? (_names[appId] ?? '') : '';
        final pending = status.toLowerCase() == 'pending';
        return _itemCard(
          title: row['leave_type']?.toString() ?? 'Cuti',
          line1:
              '${portalTanggal(row['start_date']?.toString())} s/d ${portalTanggal(row['end_date']?.toString())}',
          line2: 'Alasan: ${row['reason'] ?? '-'}',
          line3: (!pending && approver.isNotEmpty)
              ? 'Approved by: $approver'
              : null,
          status: status,
        );
      }).toList(),
    );
  }
}

// -------------------------------------------------------- riwayat lembur
class _LemburHistory extends StatefulWidget {
  const _LemburHistory({super.key});

  @override
  State<_LemburHistory> createState() => _LemburHistoryState();
}

class _LemburHistoryState extends State<_LemburHistory> {
  bool _loading = true;
  List<Map<String, dynamic>> _rows = [];
  Map<int, String> _names = {};

  void reload() => _load();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final uid = Supabase.instance.client.auth.currentUser!.id;
      final data = await Supabase.instance.client
          .from('overtime_requests')
          .select('*')
          .eq('user_id', uid)
          .order('created_at', ascending: false)
          .limit(30);
      final names = await portalLoadNames(data.map((r) => r['approved_by']));
      if (!mounted) return;
      setState(() {
        _rows = List<Map<String, dynamic>>.from(data);
        _names = names;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      portalSnack(context, 'Gagal memuat riwayat lembur: $e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _historyCard(
      title: 'Riwayat Lembur',
      onRefresh: _load,
      loading: _loading,
      emptyText: 'Belum ada riwayat lembur',
      items: _rows.map((row) {
        final status = (row['status'] ?? 'pending').toString();
        final appId = int.tryParse(row['approved_by']?.toString() ?? '');
        final approver = appId != null ? (_names[appId] ?? '') : '';
        final pending = status.toLowerCase() == 'pending';
        final start = row['start_time']?.toString();
        final end = row['end_time']?.toString();
        final notes = (row['notes'] ?? '').toString().trim();

        final lines = <String>[];
        if (!pending && approver.isNotEmpty)
          lines.add('Approved by: $approver');
        if (notes.isNotEmpty) lines.add('Catatan HR: $notes');

        return _itemCard(
          title: 'Lembur',
          line1:
              '${portalTanggal(row['overtime_date']?.toString() ?? start)}  •  ${portalJam(start)} - ${portalJam(end)} WIB ${portalDurasi(start, end)}',
          line2: 'Pekerjaan: ${row['reason'] ?? row['description'] ?? '-'}',
          line3: lines.isEmpty ? null : lines.join('\n'),
          status: status,
        );
      }).toList(),
    );
  }
}
