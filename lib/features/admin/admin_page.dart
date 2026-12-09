import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:convert';
import 'package:mobile_absensi/features/webadmin/web_ruang_meeting_page.dart';
import 'package:mobile_absensi/features/webadmin/admin_access.dart';

// Daftar tanggal cuti yang dipilih karyawan satu per satu (kolom leave_dates).
// Kosong/null pada data lama -> kembali memakai rentang start_date s/d end_date.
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

// "31 Desember & 4 Januari 2027"; lintas tahun: "31 Desember 2026 & 4 Januari 2027".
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

// Saldo dari daftar tanggal terpilih: hanya hari kerja & bukan tanggal merah.
Future<int> _hitungHariCutiDariDaftar(List<DateTime> dates) async {
  if (dates.isEmpty) return 0;
  final sorted = [...dates]..sort();
  Set<String> libur = {};
  try {
    final res = await Supabase.instance.client
        .from('hari_libur')
        .select('holiday_date')
        .gte('holiday_date', DateFormat('yyyy-MM-dd').format(sorted.first))
        .lte('holiday_date', DateFormat('yyyy-MM-dd').format(sorted.last));
    for (var h in res) {
      final raw = h['holiday_date']?.toString();
      if (raw != null && raw.length >= 10) libur.add(raw.substring(0, 10));
    }
  } catch (_) {
    libur = {};
  }
  final unik = <String>{};
  for (final d in sorted) {
    final akhirPekan =
        d.weekday == DateTime.saturday || d.weekday == DateTime.sunday;
    final key = DateFormat('yyyy-MM-dd').format(d);
    if (!akhirPekan && !libur.contains(key)) unik.add(key);
  }
  return unik.length;
}

Future<int> _hitungHariCutiKerja(DateTime start, DateTime end) async {
  final DateTime first = DateTime(start.year, start.month, start.day);
  final DateTime last = DateTime(end.year, end.month, end.day);

  Set<String> libur = {};
  try {
    final res = await Supabase.instance.client
        .from('hari_libur')
        .select('holiday_date')
        .gte('holiday_date', DateFormat('yyyy-MM-dd').format(first))
        .lte('holiday_date', DateFormat('yyyy-MM-dd').format(last));
    for (var h in res) {
      final raw = h['holiday_date']?.toString();
      if (raw != null && raw.length >= 10) libur.add(raw.substring(0, 10));
    }
  } catch (_) {
    // Jika data hari libur gagal dimuat, hanya Sabtu/Minggu yang dikecualikan
    libur = {};
  }

  int count = 0;
  DateTime cur = first;
  while (!cur.isAfter(last)) {
    final bool akhirPekan =
        cur.weekday == DateTime.saturday || cur.weekday == DateTime.sunday;
    if (!akhirPekan && !libur.contains(DateFormat('yyyy-MM-dd').format(cur))) {
      count++;
    }
    cur = DateTime(cur.year, cur.month, cur.day + 1);
  }
  return count;
}

class AdminPage extends StatefulWidget {
  const AdminPage({Key? key}) : super(key: key);

  @override
  _AdminPageState createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  bool _isLoadingStats = true;

  int _totalKaryawan = 0;
  int _totalTetap = 0;
  int _totalKontrak = 0;
  int _totalHadirHariIni = 0;
  int _totalTidakHadirHariIni = 0;
  List<Map<String, dynamic>> _tidakHadirList = [];
  int _totalPendingCuti = 0;
  int _totalPendingLembur = 0;
  // Daftar pengajuan pending (untuk popup saat card diklik)
  List<Map<String, dynamic>> _pendingCutiList = [];
  List<Map<String, dynamic>> _pendingLemburList = [];
  Map<String, String> _empNameMap = {};

  @override
  void initState() {
    super.initState();
    _fetchStats();
  }

  Future<void> _fetchStats() async {
    setState(() => _isLoadingStats = true);
    try {
      // 1. Ambil data karyawan (Filter non-admin)
      final karyawanRes = await Supabase.instance.client
          .from('employees')
          .select(
              'id, full_name, employee_status, role, is_active, jabatan_name');

      int tetap = 0, kontrak = 0;
      List<dynamic> nonAdminIds = [];
      final List<Map<String, dynamic>> activeEmps = [];
      final Map<String, String> empNameMap = {};

      for (var emp in karyawanRes) {
        final role = (emp['role'] ?? '').toString().trim().toLowerCase();
        if (role == 'admin') continue;

        nonAdminIds.add(emp['id']);
        empNameMap[emp['id'].toString()] =
            (emp['full_name'] ?? 'Tanpa Nama').toString();

        // Karyawan non-aktif tidak ikut dihitung sebagai "tidak hadir"
        if (emp['is_active'] != false) {
          activeEmps.add({
            'id': emp['id'],
            'name': emp['full_name'] ?? 'Tanpa Nama',
            'jabatan': (emp['jabatan_name'] ?? '-').toString(),
          });
        }

        final empStatus =
            (emp['employee_status'] ?? '').toString().trim().toLowerCase();
        if (empStatus == 'tetap') {
          tetap++;
        } else if (empStatus == 'kontrak') {
          kontrak++;
        }
      }

      final DateTime now = DateTime.now();
      final DateTime todayLocal = DateTime(now.year, now.month, now.day);
      final String startOfTodayUtcStr = todayLocal.toUtc().toIso8601String();
      final String todayStr = todayLocal.toIso8601String().split('T')[0];

      // 2. Absen Hari Ini
      final absensiRes = await Supabase.instance.client
          .from('attendance')
          .select('employee_id, status, created_at')
          .gte('created_at', startOfTodayUtcStr);

      // Sama dengan web dashboard: hanya check-in (check-out saja tidak dihitung hadir)
      // dan tanggalnya harus hari ini menurut waktu lokal
      Set uniqueHadir = {};
      for (var e in absensiRes) {
        final id = e['employee_id'];
        final status = (e['status'] ?? '').toString().toLowerCase();

        if (!nonAdminIds.contains(id)) continue;
        if (status.contains('out')) continue;

        if (e['created_at'] != null) {
          try {
            final DateTime localDate =
                DateTime.parse(e['created_at'].toString()).toLocal();
            final String dateStr = DateFormat('yyyy-MM-dd').format(localDate);

            if (dateStr == todayStr) {
              uniqueHadir.add(id);
            }
          } catch (_) {}
        }
      }

      // 3. Karyawan yang SEDANG cuti/izin hari ini (approved) - hanya untuk label "Tidak Hadir"
      final cutiRes = await Supabase.instance.client
          .from('leave_requests')
          .select('employee_id, leave_dates')
          .ilike('status', 'approved')
          .lte('start_date', todayStr)
          .gte('end_date', todayStr);

      // Cuti yang dipilih per tanggal: hanya dihitung jika hari ini termasuk
      // tanggal yang dipilih (bukan tanggal di antara awal & akhir)
      final Set cutiIds = cutiRes
          .where((e) {
            final dates = _parseLeaveDates(e['leave_dates']);
            if (dates.isEmpty) return true;
            return dates
                .any((d) => DateFormat('yyyy-MM-dd').format(d) == todayStr);
          })
          .map((e) => e['employee_id'])
          .toSet();
      final tidakHadir = activeEmps
          .where((e) => !uniqueHadir.contains(e['id']))
          .map((e) => {
                'name': e['name'],
                'jabatan': e['jabatan'],
                'on_leave': cutiIds.contains(e['id']),
              })
          .toList();
      tidakHadir.sort((a, b) => a['name']
          .toString()
          .toLowerCase()
          .compareTo(b['name'].toString().toLowerCase()));

      final List<String> nonAdminStrings =
          nonAdminIds.map((id) => id.toString()).toList();

      // 4. Cuti/Izin Pending (belum di-approve/reject), per karyawan unik
      final cutiPendingRes = await Supabase.instance.client
          .from('leave_requests')
          .select()
          .ilike('status', 'pending');
      final int totalPendingCuti = cutiPendingRes
          .map((e) => e['employee_id'].toString())
          .where((id) => nonAdminStrings.contains(id))
          .toSet()
          .length;

      // Daftar pengajuan cuti pending untuk popup (urut terbaru dulu)
      final List<Map<String, dynamic>> pendingCutiList = cutiPendingRes
          .where((e) => nonAdminStrings.contains(e['employee_id'].toString()))
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      pendingCutiList.sort((a, b) => (b['created_at'] ?? '')
          .toString()
          .compareTo((a['created_at'] ?? '').toString()));

      // 5. Lembur Pending (belum di-approve/reject)
      // Dihitung per PENGAJUAN (bukan per karyawan unik), supaya satu karyawan
      // dengan beberapa pengajuan pending tetap terhitung semuanya.
      final lemburRes = await Supabase.instance.client
          .from('overtime_requests')
          .select()
          .ilike('status', 'pending');
      final int totalPendingLembur = lemburRes
          .where((e) => nonAdminStrings.contains(e['employee_id'].toString()))
          .length;

      // Daftar pengajuan lembur pending untuk popup (urut terbaru dulu)
      final List<Map<String, dynamic>> pendingLemburList = lemburRes
          .where((e) => nonAdminStrings.contains(e['employee_id'].toString()))
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      pendingLemburList.sort((a, b) => (b['created_at'] ?? '')
          .toString()
          .compareTo((a['created_at'] ?? '').toString()));

      if (mounted) {
        setState(() {
          _totalKaryawan = nonAdminIds.length;
          _totalTetap = tetap;
          _totalKontrak = kontrak;
          _totalHadirHariIni = uniqueHadir.length;
          _tidakHadirList = tidakHadir;
          _totalTidakHadirHariIni = tidakHadir.length;
          _totalPendingCuti = totalPendingCuti;
          _totalPendingLembur = totalPendingLembur;
          _pendingCutiList = pendingCutiList;
          _pendingLemburList = pendingLemburList;
          _empNameMap = empNameMap;
          _isLoadingStats = false;
        });
      }
    } catch (e) {
      debugPrint('Error fetching stats: $e');
      if (mounted) setState(() => _isLoadingStats = false);
    }
  }

  void _showTidakHadirDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.person_off_outlined, color: Colors.red, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Tidak Hadir Hari Ini (${_tidakHadirList.length})',
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          height: 400,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                DateFormat('dd-MM-yyyy').format(DateTime.now()),
                style: TextStyle(fontSize: 11, color: Colors.grey[600]),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _tidakHadirList.isEmpty
                    ? const Center(
                        child: Text(
                          'Semua karyawan sudah check-in.',
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      )
                    : ListView.separated(
                        itemCount: _tidakHadirList.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final emp = _tidakHadirList[index];
                          final bool onLeave = emp['on_leave'] == true;
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: CircleAvatar(
                              radius: 14,
                              backgroundColor: Colors.red[50],
                              child: Text(
                                '${index + 1}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.red[700],
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            title: Text(
                              emp['name'].toString(),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              emp['jabatan'].toString(),
                              style: TextStyle(
                                  fontSize: 11, color: Colors.grey[600]),
                            ),
                            trailing: onLeave
                                ? Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.orange[50],
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      'Cuti/Izin',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: Colors.orange[800],
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  )
                                : null,
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Tutup', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  // ----------------------------------------------------------------------
  // Popup daftar pengajuan Cuti/Izin & Lembur yang masih PENDING (hanya lihat)
  // ----------------------------------------------------------------------
  String _fmtTglPendek(dynamic raw) {
    final t = raw?.toString() ?? '';
    if (t.length < 10) return '-';
    final d = DateTime.tryParse(t.substring(0, 10));
    return d == null ? '-' : DateFormat('dd-MM-yyyy').format(d);
  }

  String _teksTanggalCutiPending(Map<String, dynamic> row) {
    final raw = row['leave_dates'];
    if (row['leave_type'] == 'Cuti Tahunan' && raw is List && raw.isNotEmpty) {
      final out = <String>[];
      for (final e in raw) {
        final t = _fmtTglPendek(e);
        if (t != '-') out.add(t);
      }
      if (out.isNotEmpty) return out.join(', ');
    }
    // Izin Pribadi, Izin Sakit, Dinas Luar & Cuti Khusus: tanpa "s/d",
    // contoh "28 Desember 2026" / "28 & 29 Desember 2026"
    final jenis = row['leave_type']?.toString();
    if (jenis == 'Izin Pribadi' ||
        jenis == 'Izin Sakit' ||
        jenis == 'Dinas Luar' ||
        jenis == 'Cuti Khusus (Menikah, Kedukaan & Lahiran)') {
      final st = DateTime.tryParse(row['start_date']?.toString() ?? '');
      final en = DateTime.tryParse(row['end_date']?.toString() ?? '');
      if (st != null && en != null) {
        final daftar = <DateTime>[];
        DateTime cur = DateTime(st.year, st.month, st.day);
        final akhir = DateTime(en.year, en.month, en.day);
        while (!cur.isAfter(akhir)) {
          daftar.add(cur);
          cur = DateTime(cur.year, cur.month, cur.day + 1);
        }
        if (daftar.isNotEmpty) return _formatDaftarTanggalCuti(daftar);
      }
    }
    return '${_fmtTglPendek(row['start_date'])} s/d ${_fmtTglPendek(row['end_date'])}';
  }

  String _fmtJamLembur(dynamic raw) {
    final t = raw?.toString() ?? '';
    if (t.isEmpty || t == 'null') return '-';
    try {
      String clean = t;
      if (clean.contains('+')) clean = clean.substring(0, clean.indexOf('+'));
      clean = clean.replaceAll('Z', '');
      if (clean.contains('T') || clean.contains('-')) {
        return DateFormat('HH:mm').format(DateTime.parse(clean));
      }
      return clean.length >= 5 ? clean.substring(0, 5) : clean;
    } catch (_) {
      return '-';
    }
  }

  int _menitLemburPending(Map<String, dynamic> row) {
    try {
      final String? start = row['start_time']?.toString();
      final String? end = row['end_time']?.toString();
      if (start != null && end != null && start != 'null' && end != 'null') {
        DateTime p(String v) {
          String c = v;
          if (c.contains('+')) c = c.substring(0, c.indexOf('+'));
          c = c.replaceAll('Z', '');
          return (c.contains('T') || c.contains('-'))
              ? DateTime.parse(c)
              : DateTime.parse('1970-01-01 $c');
        }

        final dtStart = p(start);
        final dtEnd = p(end);
        Duration diff = dtEnd.difference(dtStart);
        if (diff.isNegative) {
          diff = dtEnd.add(const Duration(days: 1)).difference(dtStart);
        }
        return diff.inMinutes;
      }
    } catch (_) {}
    final double jam =
        double.tryParse(row['duration_hours']?.toString() ?? '0') ?? 0.0;
    return (jam * 60).round();
  }

  String _teksDurasi(int menit) {
    final j = menit ~/ 60;
    final m = menit % 60;
    if (j > 0 && m > 0) return '$j Jam $m Menit';
    if (j > 0) return '$j Jam';
    return '$m Menit';
  }

  void _showPendingDialog({
    required String title,
    required IconData icon,
    required Color color,
    required String emptyText,
    required List<Map<String, dynamic>> items,
    required String Function(Map<String, dynamic>) titleOf,
    required String Function(Map<String, dynamic>) subtitleOf,
    required String Function(Map<String, dynamic>) detailOf,
  }) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '$title (${items.length})',
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          height: 400,
          child: items.isEmpty
              ? Center(
                  child: Text(
                    emptyText,
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                )
              : ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final row = items[index];
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        radius: 14,
                        backgroundColor: color.withValues(alpha: 0.12),
                        child: Text(
                          '${index + 1}',
                          style: TextStyle(
                            fontSize: 11,
                            color: color,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      title: Text(
                        titleOf(row),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        '${subtitleOf(row)}\n${detailOf(row)}',
                        style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                      ),
                      isThreeLine: true,
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Tutup', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  void _showPendingCutiDialog() {
    _showPendingDialog(
      title: 'Cuti/Izin Pending',
      icon: Icons.pending_actions_outlined,
      color: Colors.orange,
      emptyText: 'Tidak ada pengajuan Cuti/Izin yang pending.',
      items: _pendingCutiList,
      titleOf: (r) => _empNameMap[r['employee_id'].toString()] ?? 'Karyawan',
      subtitleOf: (r) =>
          '${r['leave_type'] ?? 'Cuti'}  |  ${_teksTanggalCutiPending(r)}',
      detailOf: (r) => 'Alasan: ${(r['reason'] ?? '-').toString()}',
    );
  }

  void _showPendingLemburDialog() {
    _showPendingDialog(
      title: 'Lembur Pending',
      icon: Icons.timer_outlined,
      color: Colors.purple,
      emptyText: 'Tidak ada pengajuan Lembur yang pending.',
      items: _pendingLemburList,
      titleOf: (r) => _empNameMap[r['employee_id'].toString()] ?? 'Karyawan',
      subtitleOf: (r) =>
          '${_fmtTglPendek(r['start_time'])}  |  ${_fmtJamLembur(r['start_time'])} - ${_fmtJamLembur(r['end_time'])}  |  ${_teksDurasi(_menitLemburPending(r))}',
      detailOf: (r) {
        final note = (r['notes'] ?? r['reason'] ?? '-').toString().trim();
        return 'Catatan: ${note.isEmpty ? '-' : note}';
      },
    );
  }

  // --- PERUBAHAN: Ukuran card dibuat lebih kecil ---
  Widget _buildStatCard(String title, String value, IconData icon, Color color,
      {VoidCallback? onTap}) {
    final card = Container(
      width: 115, // Lebar diperkecil dari 140
      margin: const EdgeInsets.only(right: 10), // Margin lebih rapat
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 6,
            offset: const Offset(0, 2),
          )
        ],
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: color, width: 3.5), // Garis di kiri
            ),
          ),
          padding: const EdgeInsets.all(10), // Padding diperkecil dari 12
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      title.toUpperCase(),
                      style: TextStyle(
                        fontSize: 8.5, // Font judul diperkecil
                        color: Colors.grey[600],
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: color.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child:
                        Icon(icon, color: color, size: 14), // Ikon diperkecil
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 20, // Angka diperkecil sedikit dari 22
                  fontWeight: FontWeight.bold,
                  color: Colors.black87,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (onTap == null) return card;
    return GestureDetector(onTap: onTap, child: card);
  }

  Widget _buildStatsHeader() {
    if (_isLoadingStats) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 30),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    return Container(
      decoration: const BoxDecoration(
        color: Colors.transparent,
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          children: [
            _buildStatCard('Total Karyawan', _totalKaryawan.toString(),
                Icons.people_outline, Colors.blue),
            _buildStatCard('Karyawan Tetap', _totalTetap.toString(),
                Icons.verified_user_outlined, Colors.indigo),
            _buildStatCard('Karyawan Kontrak', _totalKontrak.toString(),
                Icons.assignment_ind_outlined, Colors.teal),
            _buildStatCard('Hadir Hari Ini', _totalHadirHariIni.toString(),
                Icons.how_to_reg_outlined, Colors.green),
            _buildStatCard(
                'Tidak Hadir Hari Ini',
                _totalTidakHadirHariIni.toString(),
                Icons.person_off_outlined,
                Colors.red,
                onTap: _showTidakHadirDialog),
            _buildStatCard('Cuti / Izin Pending', _totalPendingCuti.toString(),
                Icons.pending_actions_outlined, Colors.orange,
                onTap: _showPendingCutiDialog),
            _buildStatCard('Lembur Pending', _totalPendingLembur.toString(),
                Icons.timer_outlined, Colors.purple,
                onTap: _showPendingLemburDialog),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        backgroundColor: Colors.grey.shade100,
        appBar: AppBar(
          title: const Text(
            "Admin Tetra",
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
          ),
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          automaticallyImplyLeading: false,
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: _fetchStats,
              tooltip: "Refresh Data",
            ),
            IconButton(
              icon: const Icon(Icons.logout),
              onPressed: () async {
                await Supabase.instance.client.auth.signOut();
                Navigator.pushReplacementNamed(context, '/');
              },
            ),
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildStatsHeader(),
            Container(
              color: Colors.black,
              child: const TabBar(
                isScrollable: false,
                labelColor: Colors.white,
                unselectedLabelColor: Colors.white60,
                indicatorColor: Colors.white,
                labelPadding: EdgeInsets.symmetric(horizontal: 4),
                labelStyle:
                    TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                tabs: [
                  Tab(text: "Karyawan"),
                  Tab(text: "Aktifitas"),
                  Tab(text: "Pengajuan"),
                  Tab(text: "Lokasi"),
                  Tab(text: "Booking"),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  KaryawanTab(),
                  AktivitasTab(),
                  PengajuanTab(),
                  LokasiTab(),
                  WebRuangMeetingPage(
                    isAdmin: true,
                    padding: EdgeInsets.all(12),
                    tabStyleSwitch: true,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ==========================================
// TAB 1: KARYAWAN
// ==========================================
class KaryawanTab extends StatefulWidget {
  const KaryawanTab({Key? key}) : super(key: key);
  @override
  _KaryawanTabState createState() => _KaryawanTabState();
}

class _KaryawanTabState extends State<KaryawanTab> {
  String _search = "";
  late Future<List<Map<String, dynamic>>> _karyawanFuture;

  @override
  void initState() {
    super.initState();
    _refreshData();
  }

  Future<void> _refreshData() async {
    setState(() {
      _karyawanFuture = Supabase.instance.client
          .from('employees')
          .select()
          .order('full_name', ascending: true)
          .limit(100); // --- PERUBAHAN: Limit 100 baris pencarian ---
    });
  }

  void _viewDetail(Map<String, dynamic> karyawan) {
    showDialog(
      context: context,
      builder: (context) => _DetailKaryawanDialog(karyawan: karyawan),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextField(
            decoration: const InputDecoration(
              hintText: "Cari nama atau NIK karyawan...",
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
              contentPadding: EdgeInsets.symmetric(vertical: 0),
            ),
            onChanged: (v) => setState(() => _search = v),
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refreshData,
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _karyawanFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (!snapshot.hasData || snapshot.data!.isEmpty) {
                  return const Center(child: Text("Tidak ada data karyawan."));
                }
                final list = snapshot.data!.where((e) {
                  final name = (e['full_name'] ?? '').toString().toLowerCase();
                  final nik = (e['nik'] ?? '').toString().toLowerCase();
                  final query = _search.toLowerCase();
                  return name.contains(query) || nik.contains(query);
                }).toList();

                return ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final dataKaryawan = list[i];
                    final rawPhoto = dataKaryawan['photo_url'];
                    final photoUrl = (rawPhoto != null &&
                            rawPhoto.toString().trim().isNotEmpty &&
                            rawPhoto.toString().startsWith('http'))
                        ? rawPhoto.toString()
                        : null;

                    String rawEmpStatus = dataKaryawan['employee_status']
                            ?.toString()
                            .toLowerCase() ??
                        'tetap';
                    String displayStatus = 'Tetap';
                    if (rawEmpStatus == 'kontrak') {
                      displayStatus = 'Kontrak';
                    } else if (rawEmpStatus == 'magang') {
                      displayStatus = 'Magang';
                    }

                    return Card(
                      margin: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      child: ListTile(
                        dense: true,
                        leading: CircleAvatar(
                          radius: 18,
                          backgroundColor: Colors.blue.shade100,
                          backgroundImage:
                              photoUrl != null ? NetworkImage(photoUrl) : null,
                          child: photoUrl == null
                              ? const Icon(
                                  Icons.person,
                                  color: Colors.blue,
                                  size: 20,
                                )
                              : null,
                        ),
                        title: Text(
                          dataKaryawan['full_name'] ?? 'Tanpa Nama',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                        subtitle: Text(
                          "${dataKaryawan['nik'] ?? 'NIK Kosong'} • $displayStatus",
                          style: const TextStyle(fontSize: 11),
                        ),
                        trailing: const Icon(Icons.chevron_right, size: 20),
                        onTap: () => _viewDetail(dataKaryawan),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

// ==========================================
// POPUP DETAIL / FULL BIODATA KARYAWAN
// ==========================================
class _DetailKaryawanDialog extends StatefulWidget {
  final Map<String, dynamic> karyawan;
  const _DetailKaryawanDialog({required this.karyawan});

  @override
  State<_DetailKaryawanDialog> createState() => _DetailKaryawanDialogState();
}

class _DetailKaryawanDialogState extends State<_DetailKaryawanDialog> {
  bool _isLoadingContracts = true;
  List<dynamic> _contractHistory = [];

  // Opsi absen bebas lokasi (centang = karyawan boleh absen dari lokasi mana saja)
  bool _isFreeLocation = false;
  bool _isSavingFreeLocation = false;

  // Mode verifikasi absen: face (GPS+wajah), photo_gps (foto+GPS), gps_only
  String _attendanceMode = 'face';
  bool _isSavingMode = false;

  @override
  void initState() {
    super.initState();
    _isFreeLocation = widget.karyawan['is_free_location'] == true;
    final m = widget.karyawan['attendance_mode']?.toString();
    _attendanceMode = (m == 'photo_gps' || m == 'gps_only') ? m! : 'face';
    _fetchContractHistory();
  }

  Future<void> _changeAttendanceMode(String? value) async {
    if (value == null || value == _attendanceMode) return;
    if (AdminAccess.denyIfViewOnly(context)) return;

    final String originalValue = _attendanceMode;
    setState(() {
      _attendanceMode = value;
      _isSavingMode = true;
    });

    try {
      await Supabase.instance.client
          .from('employees')
          .update({'attendance_mode': value}).eq('id', widget.karyawan['id']);

      widget.karyawan['attendance_mode'] = value;

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Mode absen ${widget.karyawan['full_name'] ?? ''} diperbarui'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 1),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _attendanceMode = originalValue);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal memperbarui mode absen: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSavingMode = false);
    }
  }

  Future<void> _toggleFreeLocation(bool? value) async {
    if (value == null) return;
    if (AdminAccess.denyIfViewOnly(context)) return;

    final bool originalValue = _isFreeLocation;
    setState(() {
      _isFreeLocation = value;
      _isSavingFreeLocation = true;
    });

    try {
      await Supabase.instance.client
          .from('employees')
          .update({'is_free_location': value}).eq('id', widget.karyawan['id']);

      // Samakan data di daftar karyawan agar saat dibuka lagi nilainya sudah baru
      widget.karyawan['is_free_location'] = value;

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Status absen bebas ${widget.karyawan['full_name'] ?? ''} diperbarui'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 1),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isFreeLocation = originalValue);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal memperbarui status: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSavingFreeLocation = false);
    }
  }

  Future<void> _fetchContractHistory() async {
    try {
      final res = await Supabase.instance.client
          .from('employee_contracts')
          .select()
          .eq('employee_id', widget.karyawan['id'])
          .order('contract_start', ascending: false);

      setState(() {
        _contractHistory = res;
        _isLoadingContracts = false;
      });
    } catch (_) {
      setState(() => _isLoadingContracts = false);
    }
  }

  Future<void> _downloadFile(String? fileUrl) async {
    if (fileUrl != null && fileUrl.isNotEmpty) {
      final uri = Uri.parse(fileUrl);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    }
  }

  String _formatDate(String? dateStr) {
    if (dateStr == null || dateStr.isEmpty || dateStr == 'null') return '-';
    try {
      final dt = DateTime.parse(
          dateStr.contains('T') ? dateStr.split('T')[0] : dateStr);
      return DateFormat('dd-MM-yyyy').format(dt);
    } catch (_) {
      return dateStr;
    }
  }

  @override
  Widget build(BuildContext context) {
    String childrenStr = '-';
    final rawChildrenData = widget.karyawan['children_data'];

    if (rawChildrenData != null &&
        rawChildrenData.toString().trim().isNotEmpty) {
      try {
        List<dynamic> childrenList = [];

        if (rawChildrenData is String) {
          childrenList = jsonDecode(rawChildrenData);
        } else if (rawChildrenData is List) {
          childrenList = rawChildrenData;
        }

        if (childrenList.isNotEmpty) {
          List<String> formattedList = [];
          for (int i = 0; i < childrenList.length; i++) {
            final child = childrenList[i];
            final name = child['name'] ?? 'Tanpa Nama';
            final birthDate = child['birth_date'] != null
                ? _formatDate(child['birth_date'])
                : '-';

            formattedList.add('${i + 1}. $name ($birthDate)');
          }
          childrenStr = formattedList.join('\n');
        }
      } catch (e) {
        childrenStr = rawChildrenData.toString();
      }
    }

    final photoUrl = widget.karyawan['photo_url'] ?? widget.karyawan['photo'];

    String rawEmpStatus =
        widget.karyawan['employee_status']?.toString().toLowerCase() ?? 'tetap';
    String displayStatus = 'Tetap';
    if (rawEmpStatus == 'kontrak') {
      displayStatus = 'Kontrak';
    } else if (rawEmpStatus == 'magang') {
      displayStatus = 'Magang';
    }

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 600, maxHeight: 650),
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Detail Biodata Karyawan & Riwayat',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const Divider(height: 20),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Column(
                        children: [
                          CircleAvatar(
                            radius: 35,
                            backgroundColor: Colors.blue[100],
                            backgroundImage: (photoUrl != null &&
                                    photoUrl.toString().isNotEmpty)
                                ? NetworkImage(photoUrl.toString())
                                : null,
                            child: (photoUrl == null ||
                                    photoUrl.toString().isEmpty)
                                ? const Icon(Icons.person,
                                    size: 35, color: Colors.blue)
                                : null,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            widget.karyawan['full_name'] ?? '-',
                            style: const TextStyle(
                                fontSize: 15, fontWeight: FontWeight.bold),
                          ),
                          Text(
                            widget.karyawan['jabatan_name'] ?? '-',
                            style: TextStyle(
                                fontSize: 12, color: Colors.grey[600]),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    _buildSectionTitle('Informasi Akun & Pekerjaan'),
                    _buildInfoRow('NIK', widget.karyawan['nik']),
                    _buildInfoRow('Email', widget.karyawan['email']),
                    _buildInfoRow('No. Telepon', widget.karyawan['phone']),
                    _buildInfoRow('Jabatan', widget.karyawan['jabatan_name']),
                    _buildInfoRow('Status Karyawan', displayStatus),
                    _buildInfoRow(
                        'Status Akun',
                        (widget.karyawan['is_active'] ?? true)
                            ? 'Aktif'
                            : 'Non-Aktif'),
                    // Centang = karyawan bebas absen dari lokasi mana saja
                    Row(
                      children: [
                        SizedBox(
                          width: 140,
                          child: Text('Absen Bebas',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey[700],
                                  fontWeight: FontWeight.w500)),
                        ),
                        const Text(': '),
                        SizedBox(
                          height: 28,
                          width: 28,
                          child: Checkbox(
                            value: _isFreeLocation,
                            activeColor: Colors.blue[700],
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            onChanged:
                                (_isSavingFreeLocation || !AdminAccess.canEdit)
                                    ? null
                                    : _toggleFreeLocation,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _isFreeLocation
                                ? 'Bebas absen dari lokasi mana saja'
                                : 'Wajib absen di lokasi kerja',
                            style: const TextStyle(
                                fontSize: 11, color: Colors.black54),
                          ),
                        ),
                      ],
                    ),
                    // Mode verifikasi absen (terpisah dari "Absen Bebas")
                    Row(
                      children: [
                        SizedBox(
                          width: 140,
                          child: Text('Mode Absen',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey[700],
                                  fontWeight: FontWeight.w500)),
                        ),
                        const Text(': '),
                        Expanded(
                          child: DropdownButton<String>(
                            value: _attendanceMode,
                            isExpanded: true,
                            isDense: true,
                            style: const TextStyle(
                                fontSize: 12, color: Colors.black87),
                            items: const [
                              DropdownMenuItem(
                                  value: 'face',
                                  child: Text('GPS + Wajah (liveness)')),
                              DropdownMenuItem(
                                  value: 'photo_gps',
                                  child: Text('Foto + GPS (tanpa liveness)')),
                              DropdownMenuItem(
                                  value: 'gps_only',
                                  child: Text('GPS saja (tanpa kamera)')),
                            ],
                            onChanged: (_isSavingMode || !AdminAccess.canEdit)
                                ? null
                                : _changeAttendanceMode,
                          ),
                        ),
                      ],
                    ),
                    if (displayStatus.toLowerCase() == 'kontrak' ||
                        displayStatus.toLowerCase() == 'magang') ...[
                      _buildInfoRow(
                          'No. Kontrak', widget.karyawan['contract_number']),
                      _buildInfoRow('Mulai Periode',
                          _formatDate(widget.karyawan['contract_start'])),
                      _buildInfoRow('Selesai Periode',
                          _formatDate(widget.karyawan['contract_end'])),
                    ],
                    if (displayStatus.toLowerCase() == 'kontrak' &&
                        widget.karyawan['contract_file'] != null &&
                        widget.karyawan['contract_file'].toString().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4.0),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 140,
                              child: Text('Surat Kontrak',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey[700],
                                      fontWeight: FontWeight.w500)),
                            ),
                            const Text(': '),
                            ElevatedButton.icon(
                              onPressed: () => _downloadFile(
                                  widget.karyawan['contract_file']),
                              icon: const Icon(Icons.download, size: 14),
                              label: const Text('Download Dokumen PDF',
                                  style: TextStyle(fontSize: 11)),
                              style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.teal,
                                  foregroundColor: Colors.white,
                                  minimumSize: const Size(0, 30)),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 12),
                    _buildSectionTitle('Informasi Pribadi & Identitas'),
                    _buildInfoRow('Jenis Kelamin', widget.karyawan['gender']),
                    _buildInfoRow('Agama', widget.karyawan['religion']),
                    _buildInfoRow('Tempat, Tgl Lahir',
                        '${widget.karyawan['birth_place'] ?? '-'}, ${_formatDate(widget.karyawan['birth_date'])}'),
                    _buildInfoRow('Nomor KTP', widget.karyawan['ktp_number']),
                    _buildInfoRow('Nomor NPWP', widget.karyawan['npwp_number']),
                    _buildInfoRow('Pendidikan', widget.karyawan['education']),
                    const SizedBox(height: 12),
                    _buildSectionTitle('Alamat & Keluarga (Termasuk Anak)'),
                    _buildInfoRow('Alamat KTP', widget.karyawan['address_ktp']),
                    _buildInfoRow(
                        'Alamat Domisili', widget.karyawan['address_now']),
                    _buildInfoRow(
                        'Status Pernikahan', widget.karyawan['marital_status']),
                    _buildInfoRow(
                        'Nama Pasangan', widget.karyawan['spouse_name']),
                    _buildInfoRow('Tgl Lahir Pasangan',
                        _formatDate(widget.karyawan['spouse_birth_date'])),
                    _buildInfoRow('Data Anak', childrenStr),
                    const SizedBox(height: 12),
                    _buildSectionTitle('Kontak Darurat'),
                    _buildInfoRow('Nama Kontak Darurat',
                        widget.karyawan['emergency_name']),
                    _buildInfoRow('Telp Kontak Darurat',
                        widget.karyawan['emergency_phone']),
                    const SizedBox(height: 12),
                    _buildSectionTitle('Riwayat Kontrak / Perubahan Status'),
                    _isLoadingContracts
                        ? const Center(child: CircularProgressIndicator())
                        : _contractHistory.isEmpty
                            ? Text(
                                displayStatus == 'Tetap'
                                    ? 'Karyawan langsung berstatus Tetap (Tidak ada riwayat kontrak sebelumnya).'
                                    : 'Belum ada riwayat kontrak.',
                                style: TextStyle(
                                    fontSize: 12, color: Colors.grey[600]),
                              )
                            : ListView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: _contractHistory.length,
                                itemBuilder: (context, index) {
                                  final c = _contractHistory[index];
                                  return Card(
                                    margin:
                                        const EdgeInsets.symmetric(vertical: 4),
                                    child: ListTile(
                                      dense: true,
                                      title: Text(
                                          'Periode: ${_formatDate(c['contract_start'])} s/d ${_formatDate(c['contract_end'])}',
                                          style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold)),
                                      trailing: c['contract_file'] != null &&
                                              c['contract_file']
                                                  .toString()
                                                  .isNotEmpty
                                          ? IconButton(
                                              icon: const Icon(Icons.download,
                                                  color: Colors.teal, size: 18),
                                              onPressed: () => _downloadFile(
                                                  c['contract_file']),
                                            )
                                          : const Text('Tanpa Dokumen / Magang',
                                              style: TextStyle(
                                                  fontSize: 10,
                                                  color: Colors.grey)),
                                    ),
                                  );
                                },
                              ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Tutup', style: TextStyle(fontSize: 12)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6.0, top: 6.0),
      child: Text(
        title,
        style: TextStyle(
            fontSize: 13, fontWeight: FontWeight.bold, color: Colors.blue[800]),
      ),
    );
  }

  Widget _buildInfoRow(String label, dynamic value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 140,
            child: Text(label,
                style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey[700],
                    fontWeight: FontWeight.w500)),
          ),
          const Text(': '),
          Expanded(
            child: Text(
                value?.toString().isNotEmpty == true ? value.toString() : '-',
                style: const TextStyle(fontSize: 12, color: Colors.black87)),
          ),
        ],
      ),
    );
  }
}

// ==========================================
// TAB 2: AKTIVITAS (DENGAN POPUP FOTO & LOKASI)
// ==========================================
class AktivitasTab extends StatefulWidget {
  const AktivitasTab({Key? key}) : super(key: key);
  @override
  _AktivitasTabState createState() => _AktivitasTabState();
}

class _AktivitasTabState extends State<AktivitasTab> {
  String _search = "";
  DateTime? _startDate;
  DateTime? _endDate;

  late Future<List<Map<String, dynamic>>> _aktivitasFuture;
  List<Map<String, dynamic>> _employeeList = [];

  @override
  void initState() {
    super.initState();
    _refreshData();
  }

  Future<void> _refreshData() async {
    try {
      final empResponse = await Supabase.instance.client
          .from('employees')
          .select('id, full_name');

      var query = Supabase.instance.client.from('attendance').select();

      if (_startDate != null && _endDate != null) {
        final startStr = DateFormat('yyyy-MM-dd').format(_startDate!);
        final endStr = DateFormat('yyyy-MM-dd').format(_endDate!);
        query = query
            .gte('created_at', '${startStr}T00:00:00')
            .lte('created_at', '${endStr}T23:59:59');
      }

      // Limit 100 baris riwayat
      final attResponse =
          await query.order('created_at', ascending: false).limit(100);

      if (mounted) {
        setState(() {
          _employeeList = List<Map<String, dynamic>>.from(empResponse);
          _aktivitasFuture =
              Future.value(List<Map<String, dynamic>>.from(attResponse));
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _aktivitasFuture = Future.error(e);
        });
      }
    }
  }

  String _getEmployeeName(dynamic id) {
    if (id == null) return "Tanpa Nama";
    final match = _employeeList.firstWhere(
      (emp) => emp['id'].toString() == id.toString(),
      orElse: () => <String, dynamic>{},
    );
    return match['full_name'] ?? "Tanpa Nama";
  }

  // --- FITUR BARU: Menampilkan Popup Detail Kehadiran (Foto & Lokasi) ---
  void _showDetailAktivitas(Map<String, dynamic> item, String namaKaryawan) {
    final photoUrl =
        item['photo_url']; // Pastikan nama kolom di Supabase sesuai
    final lat = item['latitude'];
    final lng = item['longitude'];
    final status = item['status'].toString().toUpperCase();

    final DateTime? createdAt =
        DateTime.tryParse(item['created_at'].toString())?.toLocal();
    final waktu = createdAt != null
        ? DateFormat('dd-MM-yyyy HH:mm').format(createdAt)
        : "-";

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: Text(
            'Detail Kehadiran',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          content: Column(
            mainAxisSize:
                MainAxisSize.min, // Agar tinggi dialog menyesuaikan isi
            children: [
              // Foto Kehadiran
              if (photoUrl != null && photoUrl.toString().isNotEmpty)
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.network(
                    photoUrl.toString(),
                    height: 150, // Ukuran tidak terlalu besar
                    width: 150,
                    fit: BoxFit.cover,
                    errorBuilder: (c, e, s) => const Icon(Icons.broken_image,
                        size: 50, color: Colors.grey),
                  ),
                )
              else
                Container(
                  height: 100,
                  width: 100,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade200,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.person_off,
                      size: 50, color: Colors.grey),
                ),
              const SizedBox(height: 16),

              // Nama & Waktu
              Text(
                namaKaryawan,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              Text(
                "$status • $waktu",
                style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
              ),

              const Divider(height: 20),

              // Lokasi yang bisa diklik ke Maps
              if (lat != null && lng != null)
                InkWell(
                  onTap: () async {
                    final url =
                        'https://www.google.com/maps/search/?api=1&query=$lat,$lng';
                    final uri = Uri.parse(url);
                    if (await canLaunchUrl(uri)) {
                      await launchUrl(uri,
                          mode: LaunchMode.externalApplication);
                    } else {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                              content: Text('Tidak dapat membuka Maps')),
                        );
                      }
                    }
                  },
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        vertical: 8.0, horizontal: 4.0),
                    child: Column(
                      children: [
                        const Icon(Icons.location_on,
                            color: Colors.blue, size: 24),
                        const SizedBox(height: 4),
                        const Text(
                          'Buka di Google Maps',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.blue,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          '$lat, $lng',
                          style:
                              const TextStyle(fontSize: 10, color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                )
              else
                const Text(
                  'Titik lokasi tidak tersedia',
                  style: TextStyle(fontSize: 12, color: Colors.red),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Tutup'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: "Cari nama/status...",
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(vertical: 0),
                  ),
                  onChanged: (v) => setState(() => _search = v),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.date_range, size: 18),
                label: Text(
                  _startDate == null
                      ? "Filter Tgl"
                      : "${DateFormat('dd/MM').format(_startDate!)} - ${DateFormat('dd/MM').format(_endDate!)}",
                  style: const TextStyle(fontSize: 11),
                ),
                style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(5),
                    )),
                onPressed: () async {
                  final picked = await showDateRangePicker(
                    context: context,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2030),
                    initialDateRange: _startDate != null
                        ? DateTimeRange(start: _startDate!, end: _endDate!)
                        : null,
                  );
                  if (picked != null) {
                    setState(() {
                      _startDate = picked.start;
                      _endDate = picked.end;
                    });
                    _refreshData();
                  }
                },
              ),
              if (_startDate != null)
                IconButton(
                  icon: const Icon(Icons.clear, color: Colors.red, size: 20),
                  onPressed: () {
                    setState(() {
                      _startDate = null;
                      _endDate = null;
                    });
                    _refreshData();
                  },
                )
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refreshData,
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _aktivitasFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Text(
                      "Error Supabase: ${snapshot.error}",
                      style: const TextStyle(color: Colors.red),
                    ),
                  );
                }
                if (!snapshot.hasData || snapshot.data!.isEmpty) {
                  return const Center(child: Text("Tidak ada data aktivitas."));
                }

                final list = snapshot.data!.where((e) {
                  final empName = _getEmployeeName(e['employee_id']);
                  final status = e['status'] ?? '';
                  final searchLower = _search.toLowerCase();
                  return empName.toLowerCase().contains(searchLower) ||
                      status.toString().toLowerCase().contains(searchLower);
                }).toList();

                if (list.isEmpty) {
                  return const Center(
                      child: Text("Data aktivitas tidak ditemukan."));
                }

                return ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final item = list[i];
                    final namaKaryawan = _getEmployeeName(item['employee_id']);
                    final status = item['status'].toString().toUpperCase();

                    final DateTime? createdAt = DateTime.tryParse(
                      item['created_at'].toString(),
                    )?.toLocal();

                    final jam = createdAt != null
                        ? DateFormat('HH:mm').format(createdAt)
                        : "-";
                    final tanggal = createdAt != null
                        ? DateFormat('dd/MM/yyyy').format(createdAt)
                        : "-";
                    final isCheckIn = status.contains('IN');

                    return Card(
                      elevation: 0.5,
                      margin: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      child: ListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 0,
                        ),
                        // --- FUNGSI ONTAP DI SINI ---
                        onTap: () => _showDetailAktivitas(item, namaKaryawan),
                        leading: CircleAvatar(
                          radius: 14,
                          backgroundColor: isCheckIn
                              ? Colors.green.shade100
                              : Colors.red.shade100,
                          child: Icon(
                            isCheckIn ? Icons.login : Icons.logout,
                            color: isCheckIn ? Colors.green : Colors.red,
                            size: 16,
                          ),
                        ),
                        title: Text(
                          namaKaryawan,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                        subtitle: Text(
                          "$status  •  $tanggal",
                          style: const TextStyle(fontSize: 11),
                        ),
                        trailing: Text(
                          jam,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

// ==========================================
// TAB 3: PENGAJUAN
// ==========================================
class PengajuanTab extends StatelessWidget {
  const PengajuanTab({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          const TabBar(
            labelColor: Colors.blue,
            labelStyle: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
            tabs: [
              Tab(text: "Cuti/Izin"),
              Tab(text: "Lembur"),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                _RequestListWidget(tableName: 'leave_requests'),
                _RequestListWidget(tableName: 'overtime_requests'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RequestListWidget extends StatefulWidget {
  final String tableName;
  const _RequestListWidget({Key? key, required this.tableName})
      : super(key: key);
  @override
  __RequestListWidgetState createState() => __RequestListWidgetState();
}

class __RequestListWidgetState extends State<_RequestListWidget> {
  late Future<List<Map<String, dynamic>>> _requestFuture;
  List<Map<String, dynamic>> _employeeList = [];
  int? _adminEmployeeId;
  String _searchName = "";

  @override
  void initState() {
    super.initState();
    initializeDateFormatting('id_ID', null);
    _loadAdminAndData();
  }

  Future<void> _loadAdminAndData() async {
    try {
      final currentUser = Supabase.instance.client.auth.currentUser;
      if (currentUser != null) {
        final adminData = await Supabase.instance.client
            .from('employees')
            .select('id')
            .eq('email', currentUser.email!)
            .maybeSingle();
        if (adminData != null) {
          _adminEmployeeId = adminData['id'];
        }
      }
    } catch (e) {
      debugPrint("Gagal mengambil ID admin: $e");
    }
    _refreshData();
  }

  Future<void> _refreshData() async {
    final empResponse =
        await Supabase.instance.client.from('employees').select();

    // --- PERUBAHAN: Tambah limit 100 baris ---
    final reqResponse = await Supabase.instance.client
        .from(widget.tableName)
        .select()
        .order('created_at', ascending: false)
        .limit(100);

    if (mounted) {
      setState(() {
        _employeeList = List<Map<String, dynamic>>.from(empResponse);
        _requestFuture = Future.value(
          List<Map<String, dynamic>>.from(reqResponse),
        );
      });
    }
  }

  // Lampiran pengajuan (mis. surat dokter untuk izin sakit) - sama seperti web dashboard
  bool _isPreviewableImage(String url) {
    final path = (Uri.tryParse(url)?.path ?? url).toLowerCase();
    return !(path.endsWith('.pdf') ||
        path.endsWith('.doc') ||
        path.endsWith('.docx'));
  }

  Future<void> _openAttachment(String url) async {
    final uri = Uri.tryParse(url);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gagal membuka file lampiran.')),
      );
    }
  }

  void _showAttachmentDialog(String url, String empName) {
    final bool isImage = _isPreviewableImage(url);
    final double previewHeight = MediaQuery.of(context).size.height * 0.5;

    showDialog(
      context: context,
      builder: (dialogContext) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Lampiran: $empName',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(dialogContext),
                  ),
                ],
              ),
              const Divider(),
              SizedBox(
                height: previewHeight,
                width: double.infinity,
                child: isImage
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: InteractiveViewer(
                          child: Image.network(
                            url,
                            fit: BoxFit.contain,
                            loadingBuilder: (context, child, progress) {
                              if (progress == null) return child;
                              return const Center(
                                child: CircularProgressIndicator(),
                              );
                            },
                            errorBuilder: (context, error, stackTrace) =>
                                const Center(
                              child: Text(
                                'Gagal memuat pratinjau gambar.',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                        ),
                      )
                    : Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.insert_drive_file,
                                size: 64, color: Colors.grey.shade500),
                            const SizedBox(height: 8),
                            const Text(
                              'Pratinjau tidak tersedia untuk file ini.',
                              style: TextStyle(fontSize: 12),
                            ),
                          ],
                        ),
                      ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  onPressed: () => _openAttachment(url),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text(
                    'Buka / Download',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _getEmployeeName(dynamic identifier) {
    if (identifier == null || identifier.toString().trim().isEmpty) {
      return "Karyawan";
    }
    final match = _employeeList.firstWhere(
      (emp) =>
          emp['id']?.toString() == identifier.toString() ||
          emp['user_id']?.toString() == identifier.toString() ||
          emp['nik']?.toString() == identifier.toString(),
      orElse: () => <String, dynamic>{},
    );
    return match['full_name'] ?? match['name'] ?? "Karyawan";
  }

  Future<void> _updateStatusCuti(int id, String newStatus, String? userId,
      String startDate, String endDate,
      {String? leaveType, List<dynamic>? leaveDates}) async {
    if (AdminAccess.denyIfViewOnly(context)) return;
    try {
      await Supabase.instance.client.from('leave_requests').update({
        'status': newStatus,
        'approved_by': _adminEmployeeId,
      }).eq('id', id);

      // Saldo hanya dipotong untuk Cuti Tahunan, dan hanya hari kerja
      // (Sabtu, Minggu & tanggal merah tidak dihitung)
      if (newStatus == 'approved' &&
          userId != null &&
          leaveType == 'Cuti Tahunan') {
        // Jika dipilih per tanggal, hanya tanggal itu yang dihitung
        final tanggalPilihan = _parseLeaveDates(leaveDates);
        int durasi = tanggalPilihan.isNotEmpty
            ? await _hitungHariCutiDariDaftar(tanggalPilihan)
            : await _hitungHariCutiKerja(
                DateTime.parse(startDate), DateTime.parse(endDate));

        final balanceData = await Supabase.instance.client
            .from('leave_balance')
            .select('*')
            .eq('user_id', userId)
            .maybeSingle();

        if (balanceData == null) {
          await Supabase.instance.client.from('leave_balance').insert({
            'user_id': userId,
            'used_leave': durasi,
            'remaining_leave': 12 - durasi,
          });
        } else {
          int currentUsed = balanceData['used_leave'] ?? 0;
          int currentRemaining = balanceData['remaining_leave'] ?? 0;
          await Supabase.instance.client.from('leave_balance').update({
            'used_leave': currentUsed + durasi,
            'remaining_leave': currentRemaining - durasi,
          }).eq('user_id', userId);
        }
      }

      _refreshData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Berhasil memproses pengajuan cuti!")),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Error: $e"), backgroundColor: Colors.red),
        );
      }
    }
  }

  // Hitung durasi lembur dalam menit (aman untuk lembur yang melewati tengah malam).
  // Jika jam mulai/selesai tidak terbaca, pakai duration_hours sebagai cadangan.
  int _menitLembur(Map<String, dynamic> row) {
    try {
      final String? start = row['start_time']?.toString();
      final String? end = row['end_time']?.toString();
      if (start != null && end != null && start != 'null' && end != 'null') {
        DateTime dtStart = (start.contains('T') || start.contains('-'))
            ? DateTime.parse(start)
            : DateTime.parse('1970-01-01 $start');
        DateTime dtEnd = (end.contains('T') || end.contains('-'))
            ? DateTime.parse(end)
            : DateTime.parse('1970-01-01 $end');
        Duration diff = dtEnd.difference(dtStart);
        if (diff.isNegative) {
          diff = dtEnd.add(const Duration(days: 1)).difference(dtStart);
        }
        return diff.inMinutes;
      }
    } catch (_) {}
    final double jam =
        double.tryParse(row['duration_hours']?.toString() ?? '0') ?? 0.0;
    return (jam * 60).round();
  }

  Future<void> _updateStatusLembur(
      int id, String newStatus, dynamic employeeId, int durasiMenit) async {
    if (AdminAccess.denyIfViewOnly(context)) return;
    try {
      await Supabase.instance.client.from('overtime_requests').update({
        'status': newStatus,
        'approved_by': _adminEmployeeId,
      }).eq('id', id);

      if (newStatus == 'approved' && employeeId != null) {
        final empData = await Supabase.instance.client
            .from('employees')
            .select('total_overtime_hours')
            .eq('id', employeeId)
            .single();
        // Total lama (jam desimal) -> menit, tambah durasi baru, lalu simpan
        // kembali sebagai jam desimal (4 desimal) agar tidak ada selisih pembulatan
        final double currentTotalJam = double.tryParse(
                (empData['total_overtime_hours'] ?? 0).toString()) ??
            0.0;
        final int totalMenitBaru = (currentTotalJam * 60).round() + durasiMenit;
        final double totalJamBaru =
            double.parse((totalMenitBaru / 60.0).toStringAsFixed(4));
        await Supabase.instance.client.from('employees').update(
            {'total_overtime_hours': totalJamBaru}).eq('id', employeeId);
      }

      _refreshData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Pengajuan lembur berhasil diproses!")),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Error: $e"), backgroundColor: Colors.red),
        );
      }
    }
  }

  String _formatTanggalCantik(String? tgl) {
    if (tgl == null || tgl == '-' || tgl == 'null') return '-';
    try {
      String datePart =
          tgl.contains('T') ? tgl.split('T')[0] : tgl.split(' ')[0];
      DateTime dt = DateTime.parse(datePart);
      return DateFormat('dd-MM-yyyy', 'id_ID').format(dt);
    } catch (e) {
      return tgl;
    }
  }

  String _formatJam(String? waktu) {
    if (waktu == null || waktu == '-' || waktu == 'null' || waktu.isEmpty)
      return '-';
    try {
      if (waktu.contains('T')) return waktu.split('T')[1].substring(0, 5);
      if (waktu.contains(' ')) return waktu.split(' ').last.substring(0, 5);
      if (waktu.length >= 5) return waktu.substring(0, 5);
      return waktu;
    } catch (e) {
      return '-';
    }
  }

  String _hitungDurasi(String? start, String? end) {
    if (start == null || end == null || start == 'null' || end == 'null')
      return '';
    try {
      DateTime dtStart = (start.contains('T') || start.contains('-'))
          ? DateTime.parse(start)
          : DateTime.parse('1970-01-01 $start');
      DateTime dtEnd = (end.contains('T') || end.contains('-'))
          ? DateTime.parse(end)
          : DateTime.parse('1970-01-01 $end');

      Duration diff = dtEnd.difference(dtStart);
      if (diff.isNegative) {
        dtEnd = dtEnd.add(const Duration(days: 1));
        diff = dtEnd.difference(dtStart);
      }

      int hours = diff.inHours;
      int minutes = diff.inMinutes.remainder(60);

      if (hours > 0 && minutes > 0) return "($hours Jam $minutes Menit)";
      if (hours > 0) return "($hours Jam)";
      if (minutes > 0) return "($minutes Menit)";
      return "";
    } catch (e) {
      return "";
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(8.0),
          child: TextField(
            decoration: const InputDecoration(
              hintText: "Cari nama karyawan...",
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
              contentPadding: EdgeInsets.symmetric(vertical: 0),
            ),
            onChanged: (v) => setState(() => _searchName = v),
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refreshData,
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _requestFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (!snapshot.hasData || snapshot.data!.isEmpty) {
                  return const Center(child: Text("Tidak ada data pengajuan."));
                }

                final list = snapshot.data!.where((row) {
                  final namaKaryawan = _getEmployeeName(
                    row['employee_id'] ?? row['user_id'] ?? row['id'],
                  ).toLowerCase();
                  return namaKaryawan.contains(_searchName.toLowerCase());
                }).toList();

                if (list.isEmpty) {
                  return const Center(
                      child: Text("Pengajuan tidak ditemukan."));
                }

                return ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final row = list[i];
                    final namaKaryawan = _getEmployeeName(
                      row['employee_id'] ?? row['user_id'] ?? row['id'],
                    );
                    final rawStatus =
                        (row['status'] ?? 'pending').toString().toLowerCase();

                    Color statusColor = Colors.orange;
                    String statusText = "PENDING";
                    if (rawStatus == 'approved' || rawStatus == 'disetujui') {
                      statusColor = Colors.green;
                      statusText = "APPROVED";
                    } else if (rawStatus == 'rejected' ||
                        rawStatus == 'ditolak') {
                      statusColor = Colors.red;
                      statusText = "REJECTED";
                    }

                    String approver = '';
                    if (row['approved_by'] != null) {
                      approver = _getEmployeeName(row['approved_by']);
                    }

                    String infoUtama = "-";
                    String keterangan = "-";

                    if (widget.tableName == 'leave_requests') {
                      final tglPilihan = _parseLeaveDates(row['leave_dates']);
                      final jenisCuti = row['leave_type']?.toString();
                      // Izin Pribadi, Izin Sakit, Dinas Luar & Cuti Khusus:
                      // tanpa "s/d", contoh "28 & 29 Desember 2026"
                      List<DateTime> tglBerurutan = [];
                      if (jenisCuti == 'Izin Pribadi' ||
                          jenisCuti == 'Izin Sakit' ||
                          jenisCuti == 'Dinas Luar' ||
                          jenisCuti ==
                              'Cuti Khusus (Menikah, Kedukaan & Lahiran)') {
                        final st = DateTime.tryParse(
                            row['start_date']?.toString() ?? '');
                        final en = DateTime.tryParse(
                            row['end_date']?.toString() ?? '');
                        if (st != null && en != null) {
                          DateTime cur = DateTime(st.year, st.month, st.day);
                          final akhir = DateTime(en.year, en.month, en.day);
                          while (!cur.isAfter(akhir)) {
                            tglBerurutan.add(cur);
                            cur = DateTime(cur.year, cur.month, cur.day + 1);
                          }
                        }
                      }
                      infoUtama = (row['leave_type'] == 'Cuti Tahunan' &&
                              tglPilihan.isNotEmpty)
                          ? "${row['leave_type']} • ${_formatDaftarTanggalCuti(tglPilihan)}"
                          : tglBerurutan.isNotEmpty
                              ? "${row['leave_type']} • ${_formatDaftarTanggalCuti(tglBerurutan)}"
                              : "${row['leave_type'] ?? 'Cuti'} • ${_formatTanggalCantik(row['start_date'])} s/d ${_formatTanggalCantik(row['end_date'])}";
                      keterangan = "Alasan: ${row['reason'] ?? '-'}";
                    } else {
                      String tgl = _formatTanggalCantik(
                        row['overtime_date'] ?? row['start_time'],
                      );
                      String jamMulai =
                          _formatJam(row['start_time']?.toString());
                      String jamSelesai =
                          _formatJam(row['end_time']?.toString());
                      String durasi = _hitungDurasi(
                        row['start_time']?.toString(),
                        row['end_time']?.toString(),
                      );

                      infoUtama =
                          "Lembur • $tgl \n$jamMulai - $jamSelesai WIB $durasi";
                      keterangan =
                          "Pekerjaan: ${row['reason'] ?? row['description'] ?? '-'}";
                    }

                    return Card(
                      elevation: 0.5,
                      margin: const EdgeInsets.symmetric(
                          vertical: 4, horizontal: 4),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  namaKaryawan,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: statusColor.withOpacity(0.1),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(color: statusColor),
                                  ),
                                  child: Text(
                                    statusText,
                                    style: TextStyle(
                                      color: statusColor,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 9,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              infoUtama,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              keterangan,
                              style: const TextStyle(
                                fontSize: 11,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                            if (widget.tableName == 'leave_requests' &&
                                (row['attachment_url'] ?? '')
                                    .toString()
                                    .trim()
                                    .isNotEmpty) ...[
                              const SizedBox(height: 6),
                              OutlinedButton.icon(
                                onPressed: () => _showAttachmentDialog(
                                  row['attachment_url'].toString().trim(),
                                  namaKaryawan,
                                ),
                                icon: const Icon(Icons.attach_file, size: 14),
                                label: const Text(
                                  'Lihat Lampiran',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.teal.shade800,
                                  side: BorderSide(color: Colors.teal.shade300),
                                  minimumSize: const Size(0, 30),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10),
                                ),
                              ),
                            ],
                            if (rawStatus != 'pending' &&
                                approver.isNotEmpty &&
                                approver != 'Karyawan') ...[
                              const SizedBox(height: 2),
                              Text(
                                "Approved by: $approver",
                                style: TextStyle(
                                    fontSize: 10,
                                    color: Colors.blue.shade800,
                                    fontWeight: FontWeight.bold),
                              ),
                            ],
                            if (rawStatus == 'pending') ...[
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton(
                                      onPressed: !AdminAccess.canEdit
                                          ? null
                                          : () {
                                              if (widget.tableName ==
                                                  'leave_requests') {
                                                _updateStatusCuti(
                                                  row['id'],
                                                  'rejected',
                                                  row['user_id']?.toString(),
                                                  row['start_date'],
                                                  row['end_date'],
                                                  leaveType: row['leave_type']
                                                      ?.toString(),
                                                  leaveDates: row['leave_dates']
                                                      as List?,
                                                );
                                              } else {
                                                _updateStatusLembur(
                                                  row['id'],
                                                  'rejected',
                                                  row['employee_id'],
                                                  _menitLembur(row),
                                                );
                                              }
                                            },
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: Colors.red,
                                        disabledForegroundColor: Colors.grey,
                                        side: BorderSide(
                                            color: AdminAccess.canEdit
                                                ? Colors.red
                                                : Colors.grey.shade400),
                                        minimumSize: const Size(0, 32),
                                        padding: EdgeInsets.zero,
                                      ),
                                      child: const Text(
                                        "Tolak",
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: ElevatedButton(
                                      onPressed: !AdminAccess.canEdit
                                          ? null
                                          : () {
                                              if (widget.tableName ==
                                                  'leave_requests') {
                                                _updateStatusCuti(
                                                  row['id'],
                                                  'approved',
                                                  row['user_id']?.toString(),
                                                  row['start_date'],
                                                  row['end_date'],
                                                  leaveType: row['leave_type']
                                                      ?.toString(),
                                                  leaveDates: row['leave_dates']
                                                      as List?,
                                                );
                                              } else {
                                                _updateStatusLembur(
                                                  row['id'],
                                                  'approved',
                                                  row['employee_id'],
                                                  _menitLembur(row),
                                                );
                                              }
                                            },
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.green,
                                        foregroundColor: Colors.white,
                                        disabledBackgroundColor:
                                            Colors.grey.shade300,
                                        disabledForegroundColor:
                                            Colors.grey.shade600,
                                        minimumSize: const Size(0, 32),
                                        padding: EdgeInsets.zero,
                                      ),
                                      child: const Text(
                                        "Setujui",
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

// ==========================================
// TAB 4: LOKASI
// ==========================================
class LokasiTab extends StatefulWidget {
  const LokasiTab({Key? key}) : super(key: key);
  @override
  _LokasiTabState createState() => _LokasiTabState();
}

class _LokasiTabState extends State<LokasiTab> {
  late Future<List<Map<String, dynamic>>> _lokasiFuture;

  @override
  void initState() {
    super.initState();
    _refreshData();
  }

  Future<void> _refreshData() async {
    setState(() {
      _lokasiFuture = Supabase.instance.client.from('locations').select();
    });
  }

  // --- PERUBAHAN: Fungsi untuk buka Google Maps ---
  Future<void> _openGoogleMaps(double lat, double lng) async {
    final url = 'https://www.google.com/maps/search/?api=1&query=$lat,$lng';
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Tidak dapat membuka Google Maps')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: RefreshIndicator(
        onRefresh: _refreshData,
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _lokasiFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (!snapshot.hasData || snapshot.data!.isEmpty) {
              return const Center(child: Text("Tidak ada data lokasi."));
            }

            final list = snapshot.data!;
            return ListView.builder(
              itemCount: list.length,
              itemBuilder: (c, i) {
                final item = list[i];
                final lat = item['latitude']; // Ambil koordinat
                final lng = item['longitude'];

                return Card(
                  margin: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.location_on, color: Colors.blue),
                    title: Text(
                      item['name'] ?? 'Tanpa Nama',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item['address'] ?? 'Tidak ada alamat',
                          style: const TextStyle(fontSize: 11),
                        ),
                        Text(
                          "Radius: ${item['radius_meter'] ?? 0}m",
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.grey.shade700,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        // --- PERUBAHAN: Tampilkan Lat & Long ---
                        if (lat != null && lng != null)
                          Text(
                            "Lat: $lat, Lng: $lng",
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.blueAccent,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                      ],
                    ),
                    isThreeLine: true,
                    // --- PERUBAHAN: Klik diarahkan ke Maps ---
                    onTap: () {
                      if (lat != null && lng != null) {
                        _openGoogleMaps(double.parse(lat.toString()),
                            double.parse(lng.toString()));
                      }
                    },
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}