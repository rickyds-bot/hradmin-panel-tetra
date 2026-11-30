import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as img;
import 'package:supabase_flutter/supabase_flutter.dart';

// Fungsi & widget bersama untuk Portal Web karyawan (Absen, Pengajuan, Riwayat).

const List<String> kPortalBulan = [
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
  'Desember',
];
const List<String> kPortalHari = [
  'Senin',
  'Selasa',
  'Rabu',
  'Kamis',
  'Jumat',
  'Sabtu',
  'Minggu',
];

String _two(int n) => n.toString().padLeft(2, '0');

String portalYmd(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';
String portalFmtDate(DateTime d) => '${_two(d.day)}-${_two(d.month)}-${d.year}';
String portalFmtTime(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';
String portalFmtTod(TimeOfDay t) => '${_two(t.hour)}:${_two(t.minute)}';
String portalFmtDateLong(DateTime d) =>
    '${kPortalHari[d.weekday - 1]}, ${d.day} ${kPortalBulan[d.month - 1]} ${d.year}';

/// "2026-11-27T08:00:00" / "2026-11-27 08:00" -> "27-11-2026"
String portalTanggal(String? tgl) {
  if (tgl == null || tgl == '-' || tgl == 'null') return '-';
  try {
    final datePart = tgl.contains('T') ? tgl.split('T')[0] : tgl.split(' ')[0];
    return portalFmtDate(DateTime.parse(datePart));
  } catch (_) {
    return tgl;
  }
}

/// Ambil "HH:mm" dari string waktu.
String portalJam(String? waktu) {
  if (waktu == null || waktu == '-' || waktu == 'null' || waktu.isEmpty) {
    return '-';
  }
  try {
    if (waktu.contains('T')) return waktu.split('T')[1].substring(0, 5);
    if (waktu.contains(' ')) return waktu.split(' ').last.substring(0, 5);
    if (waktu.length >= 5) return waktu.substring(0, 5);
    return waktu;
  } catch (_) {
    return '-';
  }
}

/// Contoh: "(2 Jam 30 Menit)"
String portalDurasi(String? start, String? end) {
  if (start == null || end == null || start == 'null' || end == 'null') {
    return '';
  }
  try {
    final DateTime dtStart = (start.contains('T') || start.contains('-'))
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
    final int hours = diff.inHours;
    final int minutes = diff.inMinutes.remainder(60);
    if (hours > 0 && minutes > 0) return '($hours Jam $minutes Menit)';
    if (hours > 0) return '($hours Jam)';
    if (minutes > 0) return '($minutes Menit)';
    return '';
  } catch (_) {
    return '';
  }
}

void portalSnack(BuildContext context, String msg, {bool error = false}) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(msg, style: GoogleFonts.plusJakartaSans(fontSize: 12)),
    backgroundColor: error ? Colors.red : Colors.green,
  ));
}

InputDecoration portalDeco(String label, {IconData? icon}) {
  OutlineInputBorder b(Color c, [double w = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: c, width: w),
      );
  return InputDecoration(
    labelText: label,
    labelStyle: const TextStyle(fontSize: 12),
    filled: true,
    fillColor: Colors.grey.shade50,
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    prefixIcon: icon == null ? null : Icon(icon, size: 18),
    border: b(Colors.grey.shade300),
    enabledBorder: b(Colors.grey.shade300),
    focusedBorder: b(Colors.blue.shade600, 1.4),
  );
}

class PortalCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  const PortalCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: child,
    );
  }
}

Widget portalTitle(String text, {IconData? icon}) {
  return Row(
    children: [
      if (icon != null) ...[
        Icon(icon, size: 18, color: Colors.blue[800]),
        const SizedBox(width: 8),
      ],
      Text(
        text,
        style: GoogleFonts.plusJakartaSans(
            fontSize: 14, fontWeight: FontWeight.bold),
      ),
    ],
  );
}

Widget portalStatusChip(String raw) {
  final s = raw.toLowerCase();
  Color c = Colors.orange;
  String label = 'PENDING';
  if (s == 'approved' || s == 'disetujui') {
    c = Colors.green;
    label = 'APPROVED';
  } else if (s == 'rejected' || s == 'ditolak') {
    c = Colors.red;
    label = 'REJECTED';
  }
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: c.withOpacity(0.1),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: c),
    ),
    child: Text(
      label,
      style: TextStyle(fontSize: 10, color: c, fontWeight: FontWeight.bold),
    ),
  );
}

/// Kompres foto jadi JPEG maks 800px. Mengembalikan null kalau gagal
/// (mis. bukan gambar), supaya pemanggil bisa memakai data asli.
Uint8List? portalCompressJpg(Uint8List bytes,
    {int maxWidth = 800, int quality = 60}) {
  try {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    final resized = decoded.width > maxWidth
        ? img.copyResize(decoded, width: maxWidth)
        : decoded;
    return Uint8List.fromList(img.encodeJpg(resized, quality: quality));
  } catch (_) {
    return null;
  }
}

/// Jumlah hari cuti yang mengurangi saldo: hanya hari kerja (Senin-Jumat) dan
/// bukan tanggal merah (tabel hari_libur). Sama dengan aplikasi mobile.
Future<int> portalHitungHariCutiKerja(DateTime start, DateTime end) async {
  final DateTime first = DateTime(start.year, start.month, start.day);
  final DateTime last = DateTime(end.year, end.month, end.day);

  Set<String> libur = {};
  try {
    final res = await Supabase.instance.client
        .from('hari_libur')
        .select('holiday_date')
        .gte('holiday_date', portalYmd(first))
        .lte('holiday_date', portalYmd(last));
    for (final h in res) {
      final raw = h['holiday_date']?.toString();
      if (raw != null && raw.length >= 10) libur.add(raw.substring(0, 10));
    }
  } catch (_) {
    libur = {};
  }

  int count = 0;
  DateTime cur = first;
  while (!cur.isAfter(last)) {
    final bool akhirPekan =
        cur.weekday == DateTime.saturday || cur.weekday == DateTime.sunday;
    if (!akhirPekan && !libur.contains(portalYmd(cur))) count++;
    cur = DateTime(cur.year, cur.month, cur.day + 1);
  }
  return count;
}

/// Tanggal selesai Cuti Melahirkan: 3 bulan sejak tanggal mulai (tanggal mulai
/// ikut dihitung). Sama dengan aplikasi mobile.
DateTime portalHitungTanggalSelesaiMelahirkan(DateTime start) {
  final int totalBulan = start.year * 12 + (start.month - 1) + 3;
  final int tahun = totalBulan ~/ 12;
  final int bulan = totalBulan % 12 + 1;
  final int hariTerakhir = DateTime(tahun, bulan + 1, 0).day;
  final int hari = start.day < hariTerakhir ? start.day : hariTerakhir;
  return DateTime(tahun, bulan, hari - 1);
}

/// Peta id karyawan -> nama (untuk kolom "Approved by").
Future<Map<int, String>> portalLoadNames(Iterable<dynamic> ids) async {
  final set = <int>{};
  for (final v in ids) {
    final p = int.tryParse(v?.toString() ?? '');
    if (p != null) set.add(p);
  }
  final out = <int, String>{};
  if (set.isEmpty) return out;
  try {
    final rows = await Supabase.instance.client
        .from('employees')
        .select('id, full_name')
        .inFilter('id', set.toList());
    for (final r in rows) {
      final id = int.tryParse(r['id'].toString());
      if (id != null) out[id] = (r['full_name'] ?? '').toString();
    }
  } catch (_) {}
  return out;
}
