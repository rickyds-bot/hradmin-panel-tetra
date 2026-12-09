import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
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
// POPUP KALENDER CUTI (layout sama untuk Cuti Tahunan, Melahirkan & Khusus)
// =====================================================================
const List<String> _namaBulanCuti = [
  'Januari',
  'Februari',
  'Maret',
  'April',
  'Mei',
  'Juni',
  'Juli',
  'Agustus',
  'September',
  'Oktober',
  'November',
  'Desember'
];

// Format: "31 Desember & 4 Januari 2027"; lintas tahun: "31 Desember 2026 & 4 Januari 2027".
String _formatDaftarTanggalCuti(List<DateTime> dates) {
  const bulan = [
    'Januari',
    'Februari',
    'Maret',
    'April',
    'Mei',
    'Juni',
    'Juli',
    'Agustus',
    'September',
    'Oktober',
    'November',
    'Desember'
  ];
  if (dates.isEmpty) return '-';
  final sorted = [...dates]..sort();
  final lintasTahun = sorted.any((d) => d.year != sorted.first.year);
  // Tanggal dalam bulan yang sama digabung: nama bulan hanya ditulis di tanggal
  // terakhir tiap bulan. Contoh: "31 Desember, 4 & 5 Januari 2027"
  final tokens = <String>[];
  for (int i = 0; i < sorted.length; i++) {
    final d = sorted[i];
    final akhirBulan = i == sorted.length - 1 ||
        sorted[i + 1].month != d.month ||
        sorted[i + 1].year != d.year;
    if (akhirBulan) {
      tokens.add(
          '${d.day} ${bulan[d.month - 1]}${lintasTahun ? ' ${d.year}' : ''}');
    } else {
      tokens.add('${d.day}');
    }
  }
  String teks = tokens.length == 1
      ? tokens.first
      : '${tokens.sublist(0, tokens.length - 1).join(', ')} & ${tokens.last}';
  if (!lintasTahun) teks = '$teks ${sorted.first.year}';
  return teks;
}

String _fmtLengkapCuti(DateTime d) =>
    '${d.day} ${_namaBulanCuti[d.month - 1]} ${d.year}';

// Jenis yang tanggalnya ditulis berupa daftar tanggal (tanpa "s/d").
bool _pakaiFormatDaftarTanggal(String? jenis) {
  return jenis == 'Izin Pribadi' ||
      jenis == 'Izin Sakit' ||
      jenis == 'Dinas Luar' ||
      jenis == 'Cuti Khusus (Menikah, Kedukaan & Lahiran)';
}

// Rentang berurutan -> "28 Desember 2026" / "28 & 29 Desember 2026" /
// "28, 29 & 30 Desember 2026". Parameter denganJumlah menambah awalan "N hari".
String _formatRentangBerurutan(DateTime start, DateTime end,
    {bool denganJumlah = false}) {
  final awal = DateTime(start.year, start.month, start.day);
  final akhir = DateTime(end.year, end.month, end.day);
  final dates = <DateTime>[];
  DateTime cur = awal;
  while (!cur.isAfter(akhir)) {
    dates.add(cur);
    cur = DateTime(cur.year, cur.month, cur.day + 1);
  }
  if (dates.isEmpty) dates.add(awal);
  final teks = _formatDaftarTanggalCuti(dates);
  return denganJumlah ? '${dates.length} hari $teks' : teks;
}

// Baca kolom leave_dates (null/kosong pada data lama).
List<DateTime> _parseLeaveDates(dynamic raw) {
  final out = <DateTime>[];
  if (raw is List) {
    for (final e in raw) {
      final t = e?.toString() ?? '';
      if (t.length >= 10) {
        final d = DateTime.tryParse(t.substring(0, 10));
        if (d != null) out.add(DateTime(d.year, d.month, d.day));
      }
    }
  }
  out.sort();
  return out;
}

Future<Set<String>> _ambilHariLiburCuti(DateTime start, DateTime end) async {
  final Set<String> libur = {};
  try {
    final res = await Supabase.instance.client
        .from('hari_libur')
        .select('holiday_date')
        .gte('holiday_date', DateFormat('yyyy-MM-dd').format(start))
        .lte('holiday_date', DateFormat('yyyy-MM-dd').format(end));
    for (var h in res) {
      final raw = h['holiday_date']?.toString();
      if (raw != null && raw.length >= 10) libur.add(raw.substring(0, 10));
    }
  } catch (_) {}
  return libur;
}

// Saldo dari daftar tanggal terpilih: hanya hari kerja & bukan tanggal merah.
Future<int> _hitungHariCutiDariDaftar(List<DateTime> dates) async {
  if (dates.isEmpty) return 0;
  final sorted = [...dates]..sort();
  final libur = await _ambilHariLiburCuti(sorted.first, sorted.last);
  final unik = <String>{};
  for (final d in sorted) {
    final akhirPekan =
        d.weekday == DateTime.saturday || d.weekday == DateTime.sunday;
    final key = DateFormat('yyyy-MM-dd').format(d);
    if (!akhirPekan && !libur.contains(key)) unik.add(key);
  }
  return unik.length;
}

//  banyak  : Cuti Tahunan    -> pilih tanggal satu per satu (Sabtu/Minggu/tgl merah dikunci)
//  satu    : Cuti Melahirkan -> pilih tanggal mulai, selesai otomatis 3 bulan
//  rentang : Cuti Khusus     -> ketuk tanggal mulai lalu tanggal selesai
enum _ModePilihTanggal { banyak, satu, rentang, tunggal }
// tunggal : Lembur -> pilih satu tanggal saja (tanpa tanggal selesai otomatis)

Future<List<DateTime>?> _showPilihTanggalCuti(
  BuildContext context, {
  required DateTime firstDate,
  required DateTime lastDate,
  required List<DateTime> initial,
  _ModePilihTanggal mode = _ModePilihTanggal.banyak,
  String judul = 'Pilih Tanggal Cuti',
}) async {
  final libur = await _ambilHariLiburCuti(firstDate, lastDate);
  if (!context.mounted) return null;
  return showDialog<List<DateTime>>(
    context: context,
    builder: (_) => _MultiDatePickerDialog(
      firstDate: firstDate,
      lastDate: lastDate,
      initial: initial,
      libur: libur,
      mode: mode,
      judul: judul,
    ),
  );
}

class _MultiDatePickerDialog extends StatefulWidget {
  final DateTime firstDate;
  final DateTime lastDate;
  final List<DateTime> initial;
  final Set<String> libur;
  final _ModePilihTanggal mode;
  final String judul;
  const _MultiDatePickerDialog({
    required this.firstDate,
    required this.lastDate,
    required this.initial,
    required this.libur,
    required this.mode,
    required this.judul,
  });

  @override
  State<_MultiDatePickerDialog> createState() => _MultiDatePickerDialogState();
}

class _MultiDatePickerDialogState extends State<_MultiDatePickerDialog> {
  late DateTime _bulan;
  final Set<String> _dipilih = {};
  DateTime? _awal;
  DateTime? _akhir;
  static final _kunci = DateFormat('yyyy-MM-dd');

  @override
  void initState() {
    super.initState();
    final init = [...widget.initial]..sort();
    if (widget.mode == _ModePilihTanggal.banyak) {
      _dipilih.addAll(init.map((d) => _kunci.format(d)));
    } else if (init.isNotEmpty) {
      _awal = _norm(init.first);
      if (widget.mode == _ModePilihTanggal.rentang && init.length > 1) {
        _akhir = _norm(init.last);
      }
    }
    // Bulan awal popup = bulan berjalan (bukan bulan batas awal),
    // kecuali batas awal/akhir berada di luar hari ini.
    final hariIni = _norm(DateTime.now());
    final DateTime fokus;
    if (init.isNotEmpty) {
      fokus = init.first;
    } else if (hariIni.isBefore(_norm(widget.firstDate))) {
      fokus = widget.firstDate;
    } else if (hariIni.isAfter(_norm(widget.lastDate))) {
      fokus = widget.lastDate;
    } else {
      fokus = hariIni;
    }
    _bulan = DateTime(fokus.year, fokus.month);
  }

  DateTime _norm(DateTime d) => DateTime(d.year, d.month, d.day);

  bool _bisaDipilih(DateTime d) {
    if (d.isBefore(_norm(widget.firstDate)) ||
        d.isAfter(_norm(widget.lastDate))) return false;
    if (widget.mode == _ModePilihTanggal.banyak) {
      if (d.weekday == DateTime.saturday || d.weekday == DateTime.sunday) {
        return false;
      }
      return !widget.libur.contains(_kunci.format(d));
    }
    return true;
  }

  bool _terpilih(DateTime d) {
    switch (widget.mode) {
      case _ModePilihTanggal.banyak:
        return _dipilih.contains(_kunci.format(d));
      case _ModePilihTanggal.satu:
      case _ModePilihTanggal.tunggal:
        return _awal != null && _awal == d;
      case _ModePilihTanggal.rentang:
        return (_awal != null && _awal == d) || (_akhir != null && _akhir == d);
    }
  }

  bool _dalamRentang(DateTime d) =>
      widget.mode == _ModePilihTanggal.rentang &&
      _awal != null &&
      _akhir != null &&
      d.isAfter(_awal!) &&
      d.isBefore(_akhir!);

  void _ketuk(DateTime d) {
    setState(() {
      switch (widget.mode) {
        case _ModePilihTanggal.banyak:
          final k = _kunci.format(d);
          if (!_dipilih.remove(k)) _dipilih.add(k);
          break;
        case _ModePilihTanggal.satu:
        case _ModePilihTanggal.tunggal:
          _awal = d;
          break;
        case _ModePilihTanggal.rentang:
          if (_awal == null || _akhir != null) {
            _awal = d;
            _akhir = null;
          } else if (d.isBefore(_awal!)) {
            _awal = d;
          } else {
            _akhir = d;
          }
          break;
      }
    });
  }

  bool get _bisaMundur => DateTime(_bulan.year, _bulan.month)
      .isAfter(DateTime(widget.firstDate.year, widget.firstDate.month));
  bool get _bisaMaju => DateTime(_bulan.year, _bulan.month)
      .isBefore(DateTime(widget.lastDate.year, widget.lastDate.month));

  List<DateTime>? _hasil() {
    switch (widget.mode) {
      case _ModePilihTanggal.banyak:
        if (_dipilih.isEmpty) return null;
        return _dipilih.map((k) => DateTime.parse(k)).toList()..sort();
      case _ModePilihTanggal.satu:
      case _ModePilihTanggal.tunggal:
        return _awal == null ? null : [_awal!];
      case _ModePilihTanggal.rentang:
        return _awal == null ? null : [_awal!, _akhir ?? _awal!];
    }
  }

  String _ringkasan() {
    switch (widget.mode) {
      case _ModePilihTanggal.banyak:
        final l = _hasil();
        return l == null
            ? 'Belum ada tanggal dipilih'
            : '${l.length} hari dipilih: ${_formatDaftarTanggalCuti(l)}';
      case _ModePilihTanggal.tunggal:
        if (_awal == null) return 'Belum ada tanggal dipilih';
        return 'Lembur ${_fmtLengkapCuti(_awal!)}';
      case _ModePilihTanggal.satu:
        if (_awal == null) return 'Belum ada tanggal mulai dipilih';
        return 'Mulai ${_fmtLengkapCuti(_awal!)}\nSelesai ${_fmtLengkapCuti(portalHitungTanggalSelesaiMelahirkan(_awal!))}';
      case _ModePilihTanggal.rentang:
        if (_awal == null) return 'Belum ada tanggal dipilih';
        if (_akhir == null) {
          return 'Mulai ${_fmtLengkapCuti(_awal!)} - ketuk tanggal selesai';
        }
        return _formatRentangBerurutan(_awal!, _akhir!, denganJumlah: true);
    }
  }

  String _petunjuk() {
    switch (widget.mode) {
      case _ModePilihTanggal.banyak:
        return 'Sabtu, Minggu & tanggal merah tidak dapat dipilih';
      case _ModePilihTanggal.tunggal:
        return 'Ketuk satu tanggal lembur';
      case _ModePilihTanggal.satu:
        return 'Tanggal selesai dihitung otomatis 3 bulan';
      case _ModePilihTanggal.rentang:
        return 'Ketuk tanggal mulai, lalu tanggal selesai';
    }
  }

  @override
  Widget build(BuildContext context) {
    final hariDlmBulan = DateTime(_bulan.year, _bulan.month + 1, 0).day;
    final offset = DateTime(_bulan.year, _bulan.month, 1).weekday - 1;
    const namaHari = ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'];

    final cells = <Widget>[];
    for (final h in namaHari) {
      cells.add(Center(
          child: Text(h,
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: (h == 'Sab' || h == 'Min')
                      ? Colors.red.shade300
                      : Colors.black54))));
    }
    for (int i = 0; i < offset; i++) {
      cells.add(const SizedBox.shrink());
    }
    for (int day = 1; day <= hariDlmBulan; day++) {
      final d = DateTime(_bulan.year, _bulan.month, day);
      final aktif = _bisaDipilih(d);
      final terpilih = _terpilih(d);
      final dlmRentang = _dalamRentang(d);
      final merah = widget.libur.contains(_kunci.format(d));
      final akhirPekan =
          d.weekday == DateTime.saturday || d.weekday == DateTime.sunday;
      cells.add(MouseRegion(
        cursor: aktif ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          onTap: aktif ? () => _ketuk(d) : null,
          child: Container(
            margin: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: terpilih
                  ? Colors.teal.shade700
                  : (dlmRentang ? Colors.teal.shade100 : null),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Text('$day',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: terpilih ? FontWeight.bold : FontWeight.normal,
                  color: terpilih
                      ? Colors.white
                      : (!aktif
                          ? Colors.black26
                          : ((merah || akhirPekan)
                              ? Colors.red.shade300
                              : Colors.black87)),
                  decoration: (merah && !terpilih && !aktif)
                      ? TextDecoration.lineThrough
                      : TextDecoration.none,
                )),
          ),
        ),
      ));
    }

    final hasil = _hasil();

    return AlertDialog(
      title: Text(widget.judul, style: const TextStyle(fontSize: 15)),
      contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left),
                  onPressed: _bisaMundur
                      ? () => setState(() =>
                          _bulan = DateTime(_bulan.year, _bulan.month - 1))
                      : null,
                ),
                Expanded(
                  child: Center(
                    child: Text(
                        '${_namaBulanCuti[_bulan.month - 1]} ${_bulan.year}',
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.bold)),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right),
                  onPressed: _bisaMaju
                      ? () => setState(() =>
                          _bulan = DateTime(_bulan.year, _bulan.month + 1))
                      : null,
                ),
              ],
            ),
            GridView.count(
              crossAxisCount: 7,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: cells,
            ),
            const SizedBox(height: 6),
            Text(
              _ringkasan(),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, color: Colors.teal),
            ),
            const SizedBox(height: 4),
            Text(_petunjuk(),
                style: const TextStyle(fontSize: 10, color: Colors.black45)),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Batal')),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
              backgroundColor: Colors.teal.shade700,
              foregroundColor: Colors.white),
          onPressed: hasil == null ? null : () => Navigator.pop(context, hasil),
          child: const Text('Simpan'),
        ),
      ],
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
  List<DateTime> _selectedDates =
      []; // Cuti Tahunan: tanggal dipilih satu per satu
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

    final DateTime firstDay = DateTime(
        firstAllowedDate.year, firstAllowedDate.month, firstAllowedDate.day);
    final DateTime lastDay = DateTime.now().add(const Duration(days: 365));

    if (_mode == 'Cuti' && _selectedLeaveType == 'Cuti Tahunan') {
      // Cuti Tahunan: pilih tanggal satu per satu
      final hasil = await _showPilihTanggalCuti(
        context,
        firstDate: firstDay,
        lastDate: lastDay,
        initial: _selectedDates,
      );
      if (hasil != null) {
        setState(() {
          _selectedDates = hasil;
          _dateRange = DateTimeRange(start: hasil.first, end: hasil.last);
        });
      }
    } else if (_selectedLeaveType == 'Cuti Melahirkan') {
      final hasil = await _showPilihTanggalCuti(
        context,
        firstDate: firstDay,
        lastDate: lastDay,
        initial: _dateRange == null ? [] : [_dateRange!.start],
        mode: _ModePilihTanggal.satu,
        judul: 'Pilih Tanggal Mulai Cuti Melahirkan',
      );
      if (hasil != null) {
        setState(() {
          _dateRange = DateTimeRange(
            start: hasil.first,
            end: portalHitungTanggalSelesaiMelahirkan(hasil.first),
          );
        });
      }
    } else if (_mode == 'Cuti' &&
        _selectedLeaveType == 'Cuti Khusus (Menikah, Kedukaan & Lahiran)') {
      final hasil = await _showPilihTanggalCuti(
        context,
        firstDate: firstDay,
        lastDate: lastDay,
        initial: _dateRange == null ? [] : [_dateRange!.start, _dateRange!.end],
        mode: _ModePilihTanggal.rentang,
        judul: 'Pilih Rentang Tanggal Cuti Khusus',
      );
      if (hasil != null) {
        setState(() =>
            _dateRange = DateTimeRange(start: hasil.first, end: hasil.last));
      }
    } else {
      // IZIN (Pribadi, Sakit, Dinas Luar): rentang tanggal, popup sama dengan cuti
      final hasil = await _showPilihTanggalCuti(
        context,
        firstDate: firstDay,
        lastDate: lastDay,
        initial: _dateRange == null ? [] : [_dateRange!.start, _dateRange!.end],
        mode: _ModePilihTanggal.rentang,
        judul: 'Pilih Rentang Tanggal Izin',
      );
      if (hasil != null) {
        setState(() =>
            _dateRange = DateTimeRange(start: hasil.first, end: hasil.last));
      }
    }
  }

  Future<void> _ajukanCuti() async {
    final userUuid = Supabase.instance.client.auth.currentUser?.id;
    if (userUuid == null) return;
    final bool pilihPerTanggal =
        _mode == 'Cuti' && _selectedLeaveType == 'Cuti Tahunan';
    if (_selectedLeaveType == null ||
        (pilihPerTanggal ? _selectedDates.isEmpty : _dateRange == null) ||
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
      final awalCuti = ([..._selectedDates]..sort()).first;
      final startDate = DateTime(awalCuti.year, awalCuti.month, awalCuti.day);
      if (startDate.difference(today).inDays < 7) {
        portalSnack(
            context, 'Pengajuan Cuti Tahunan wajib minimal 7 hari sebelumnya!',
            error: true);
        return;
      }
    }

    final List<DateTime> tanggalDipilih = [..._selectedDates]..sort();
    final DateTime startDateToSave =
        pilihPerTanggal ? tanggalDipilih.first : _dateRange!.start;
    final DateTime endDateToSave =
        pilihPerTanggal ? tanggalDipilih.last : _dateRange!.end;
    // Durasi saldo = hanya tanggal yang dipilih & jatuh di hari kerja
    // (Sabtu, Minggu & tanggal merah tidak dihitung)
    final int duration = pilihPerTanggal
        ? await _hitungHariCutiDariDaftar(tanggalDipilih)
        : await portalHitungHariCutiKerja(startDateToSave, endDateToSave);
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
        if (pilihPerTanggal)
          'leave_dates': tanggalDipilih
              .map((d) => DateFormat('yyyy-MM-dd').format(d))
              .toList(),
      });

      _reasonCtrl.clear();
      if (!mounted) return;
      setState(() {
        _dateRange = null;
        _selectedDates = [];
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
                    _selectedDates = [];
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
                  _selectedDates = [];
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
                  (_mode == 'Cuti' && _selectedLeaveType == 'Cuti Tahunan')
                      ? (_selectedDates.isEmpty
                          ? 'Pilih Tanggal Cuti'
                          : _formatDaftarTanggalCuti(_selectedDates))
                      : _dateRange == null
                          ? (_selectedLeaveType == 'Cuti Melahirkan'
                              ? 'Pilih Tanggal Mulai'
                              : 'Pilih Rentang Tanggal')
                          : _pakaiFormatDaftarTanggal(_selectedLeaveType)
                              ? _formatRentangBerurutan(
                                  _dateRange!.start, _dateRange!.end,
                                  denganJumlah: true)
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

// ============================================================================
// --- OPSI LEMBUR OTOMATIS (berdasarkan data kehadiran) ---
// ============================================================================
class _LemburOpsi {
  final String judul;
  final String rincian;
  final TimeOfDay mulai;
  final TimeOfDay selesai;
  final int menit;
  const _LemburOpsi({
    required this.judul,
    required this.rincian,
    required this.mulai,
    required this.selesai,
    required this.menit,
  });
}

String _fmtJamLembur(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

String _fmtDurasiLembur(int menit) {
  final j = menit ~/ 60;
  final m = menit % 60;
  if (j > 0 && m > 0) return '$j jam $m menit';
  if (j > 0) return '$j jam';
  return '$m menit';
}

class _WebLemburFormState extends State<_WebLemburForm> {
  final GlobalKey<_LemburHistoryState> _historyKey =
      GlobalKey<_LemburHistoryState>();
  final _reasonCtrl = TextEditingController();
  DateTime? _selectedDate;
  TimeOfDay? _startTime;
  TimeOfDay? _endTime;
  bool _isSubmitting = false;

  // --- Opsi lembur otomatis dari data kehadiran ---
  List<_LemburOpsi> _opsiLembur = [];
  int? _opsiTerpilih;
  bool _loadingOpsi = false;
  bool _manualMode = false;
  String? _infoKehadiran;

  bool get _isSecurity =>
      (widget.userData['jabatan_name'] ?? '').toString().trim().toLowerCase() ==
      'security';

  void _resetOpsiLembur() {
    _opsiLembur = [];
    _opsiTerpilih = null;
    _loadingOpsi = false;
    _manualMode = false;
    _infoKehadiran = null;
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    // Lembur boleh diajukan sampai 3 minggu (21 hari) setelah tanggal lembur
    final hasil = await _showPilihTanggalCuti(
      context,
      firstDate: DateTime.now().subtract(const Duration(days: 21)),
      lastDate: DateTime.now().add(const Duration(days: 7)),
      initial: _selectedDate == null ? [] : [_selectedDate!],
      mode: _ModePilihTanggal.tunggal,
      judul: 'Pilih Tanggal Lembur',
    );
    if (hasil != null) {
      setState(() => _selectedDate = hasil.first);
      _muatOpsiLembur();
    }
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

  /// Cek kehadiran pada tanggal terpilih lalu susun pilihan jam lembur:
  /// - Lembur sore/malam : 18:00 s/d check-out (check-out harus lewat 18:00)
  /// - Lembur pagi (Driver, OB) : check-in s/d 08:00 (check-in sebelum 08:00)
  Future<void> _muatOpsiLembur() async {
    final tgl = _selectedDate;
    if (tgl == null) return;

    setState(() {
      _resetOpsiLembur();
      _startTime = null;
      _endTime = null;
    });

    // Security memakai sistem shift, jadi tetap isi jam manual.
    if (_isSecurity) {
      setState(() => _manualMode = true);
      return;
    }

    setState(() => _loadingOpsi = true);
    try {
      final awal = DateTime(tgl.year, tgl.month, tgl.day);
      final akhir = awal.add(const Duration(days: 1));

      final rows = await Supabase.instance.client
          .from('attendance')
          .select('status, created_at')
          .eq('employee_id', widget.userData['id'])
          .gte('created_at', awal.toUtc().toIso8601String())
          .lt('created_at', akhir.toUtc().toIso8601String())
          .order('created_at', ascending: true);

      // Abaikan hasil lama jika user sudah mengganti tanggal.
      if (!mounted || _selectedDate != tgl) return;

      DateTime? checkIn;
      DateTime? checkOut;
      for (final r in rows) {
        final dt =
            DateTime.tryParse((r['created_at'] ?? '').toString())?.toLocal();
        if (dt == null) continue;
        final st = (r['status'] ?? '').toString().toLowerCase();
        if (st.contains('out')) {
          if (checkOut == null || dt.isAfter(checkOut)) checkOut = dt;
        } else if (st.contains('in')) {
          if (checkIn == null || dt.isBefore(checkIn)) checkIn = dt;
        }
      }

      final jabatan = (widget.userData['jabatan_name'] ?? '')
          .toString()
          .trim()
          .toLowerCase();
      // Driver & OB: bisa lembur pagi (CS hanya lembur sore/malam) (check-in sebelum 08:00)
      final bool bisaLemburPagi = const ['driver', 'ob'].contains(jabatan);
      // Aturan minimal 60 menit
      final int minMenit = 60;

      final List<_LemburOpsi> opsi = [];

      // Lembur pagi (Driver/OB): check-in sebelum 08:00
      if (bisaLemburPagi && checkIn != null) {
        final mulai = DateTime(
            tgl.year, tgl.month, tgl.day, checkIn.hour, checkIn.minute);
        final batas = DateTime(tgl.year, tgl.month, tgl.day, 8, 0);
        final menit = batas.difference(mulai).inMinutes;
        if (menit >= minMenit) {
          opsi.add(_LemburOpsi(
            judul: 'Lembur Pagi',
            rincian: '${_fmtJamLembur(mulai)} - 08:00',
            menit: menit,
            mulai: TimeOfDay(hour: mulai.hour, minute: mulai.minute),
            selesai: const TimeOfDay(hour: 8, minute: 0),
          ));
        }
      }

      // Lembur sore/malam: check-out setelah 18:00
      if (checkOut != null) {
        final batas = DateTime(tgl.year, tgl.month, tgl.day, 18, 0);
        final selesai = DateTime(
            tgl.year, tgl.month, tgl.day, checkOut.hour, checkOut.minute);
        final menit = selesai.difference(batas).inMinutes;
        if (menit >= minMenit) {
          opsi.add(_LemburOpsi(
            judul: 'Lembur Sore/Malam',
            rincian: '18:00 - ${_fmtJamLembur(selesai)}',
            menit: menit,
            mulai: const TimeOfDay(hour: 18, minute: 0),
            selesai: TimeOfDay(hour: selesai.hour, minute: selesai.minute),
          ));
        }
      }

      setState(() {
        _loadingOpsi = false;
        _opsiLembur = opsi;
        _infoKehadiran =
            'Check-in: ${checkIn != null ? _fmtJamLembur(checkIn) : '-'}  |  Check-out: ${checkOut != null ? _fmtJamLembur(checkOut) : '-'}';
        // Hanya satu pilihan -> langsung terpilih.
        if (opsi.length == 1) {
          _opsiTerpilih = 0;
          _startTime = opsi.first.mulai;
          _endTime = opsi.first.selesai;
        } else if (opsi.isEmpty) {
          _manualMode = true;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingOpsi = false;
        _manualMode = true;
        _infoKehadiran = 'Gagal membaca data kehadiran: $e';
      });
    }
  }

  void _pilihOpsi(int index) {
    setState(() {
      _manualMode = false;
      _opsiTerpilih = index;
      _startTime = _opsiLembur[index].mulai;
      _endTime = _opsiLembur[index].selesai;
    });
  }

  Widget _kartuOpsiLembur({
    required IconData icon,
    required Color warna,
    required String judul,
    required String rincian,
    String? badge,
    required bool terpilih,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: terpilih ? warna.withOpacity(0.08) : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: terpilih ? warna : Colors.grey.shade300,
              width: terpilih ? 1.8 : 1,
            ),
            boxShadow: terpilih
                ? [
                    BoxShadow(
                      color: warna.withOpacity(0.15),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: warna.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: warna, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(judul,
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 3),
                    Text(rincian,
                        style: TextStyle(
                            fontSize: 12.5,
                            color: Colors.grey.shade800,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              if (badge != null)
                Container(
                  margin: const EdgeInsets.only(right: 8),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: warna.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(badge,
                      style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          color: warna)),
                ),
              Icon(
                terpilih
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked,
                color: terpilih ? warna : Colors.grey.shade400,
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Bagian jam pada form: pilihan otomatis dari kehadiran + opsi manual
  /// (manual selalu tersedia).
  Widget _buildBagianJamLembur() {
    if (_selectedDate == null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.blue.shade50,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(Icons.auto_awesome, size: 18, color: Colors.blue.shade700),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Pilih tanggal lembur dahulu. Jam lembur akan terisi otomatis dari data kehadiran.',
                style: TextStyle(
                    fontSize: 11.5, color: Colors.blue.shade900, height: 1.35),
              ),
            ),
          ],
        ),
      );
    }

    if (_loadingOpsi) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: 10),
            Text('Mengecek data kehadiran...', style: TextStyle(fontSize: 12)),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Pilih Jam Lembur',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold)),
        if (_infoKehadiran != null) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.fingerprint, size: 15, color: Colors.grey.shade700),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(_infoKehadiran!,
                      style:
                          TextStyle(fontSize: 11, color: Colors.grey.shade800)),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        if (_opsiLembur.isEmpty && !_isSecurity)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.orange.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.orange.shade200),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline,
                    size: 18, color: Colors.orange.shade800),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Tidak ada jam lembur otomatis pada tanggal ini. Gunakan pilihan manual di bawah.',
                    style: TextStyle(fontSize: 11.5, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
        ...List.generate(_opsiLembur.length, (i) {
          final o = _opsiLembur[i];
          final bool pagi = o.judul.contains('Pagi');
          return _kartuOpsiLembur(
            icon: pagi ? Icons.wb_twilight_rounded : Icons.nights_stay_rounded,
            warna: pagi ? Colors.orange.shade800 : Colors.indigo.shade600,
            judul: o.judul,
            rincian: o.rincian,
            badge: _fmtDurasiLembur(o.menit),
            terpilih: !_manualMode && _opsiTerpilih == i,
            onTap: () => _pilihOpsi(i),
          );
        }),
        _kartuOpsiLembur(
          icon: Icons.edit_calendar_rounded,
          warna: Colors.teal.shade700,
          judul: 'Atur Jam Manual',
          rincian: 'Isi sendiri jam mulai & selesai',
          terpilih: _manualMode,
          onTap: _pilihManual,
        ),
        if (_manualMode) ...[
          const SizedBox(height: 2),
          _manualJamRow(),
        ],
      ],
    );
  }

  void _pilihManual() {
    setState(() {
      _manualMode = true;
      _opsiTerpilih = null;
      _startTime = null;
      _endTime = null;
    });
  }

  Widget _manualJamRow() {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _pickTime(isStart: true),
            icon: const Icon(Icons.access_time, size: 18),
            label: Text(
              _startTime == null ? 'Jam Mulai' : portalFmtTod(_startTime!),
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
    );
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

      // Aturan: minimal lembur 60 menit (semua jabatan kecuali Security)
      final String jabatanUser = (widget.userData['jabatan_name'] ?? '')
          .toString()
          .trim()
          .toLowerCase();
      const List<String> jabatanTanpaAturan = ['security'];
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
        _resetOpsiLembur();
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
          _buildBagianJamLembur(),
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
  // Izin Pribadi/Sakit, Dinas Luar & Cuti Khusus: daftar tanggal tanpa "s/d".
  String? _tanggalRiwayatIzin(Map row) {
    if (!_pakaiFormatDaftarTanggal(row['leave_type']?.toString())) return null;
    final st = DateTime.tryParse(row['start_date']?.toString() ?? '');
    final en = DateTime.tryParse(row['end_date']?.toString() ?? '');
    if (st == null || en == null) return null;
    return _formatRentangBerurutan(st, en);
  }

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
          line1: (row['leave_type'] == 'Cuti Tahunan' &&
                  _parseLeaveDates(row['leave_dates']).isNotEmpty)
              ? _formatDaftarTanggalCuti(_parseLeaveDates(row['leave_dates']))
              : _tanggalRiwayatIzin(row) ??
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
