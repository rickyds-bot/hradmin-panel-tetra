import 'dart:math' show cos, asin, sqrt;
import 'package:flutter/material.dart';
import 'sticky_header_table.dart';
import 'admin_access.dart';
import 'package:flutter/gestures.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:url_launcher/url_launcher.dart'; // Import package ini

class WebAbsensiPage extends StatefulWidget {
  const WebAbsensiPage({super.key});

  @override
  State<WebAbsensiPage> createState() => _WebAbsensiPageState();
}

class _WebAbsensiPageState extends State<WebAbsensiPage> {
  List<dynamic> _absensiList = [];
  List<dynamic> _filteredList = [];
  bool _isLoading = true;

  // Map untuk menyimpan data cuti/izin karyawan yang di-approve
  final Map<int, List<Map<String, DateTime>>> _approvedLeaves = {};

  // Info shift security per record absen (id -> tanggal shift, jenis shift, dst)
  final Map<dynamic, Map<String, dynamic>> _secShiftInfo = {};

  // Map untuk menyimpan data hari libur nasional
  final Map<String, String> _holidaysMap = {};

  final TextEditingController _searchNameCtrl = TextEditingController();
  final TextEditingController _searchLocCtrl = TextEditingController();
  DateTime? _selectedDateFilter;

  // Data lokasi kantor (untuk mencocokkan koordinat absen -> Nama Lokasi)
  List<Map<String, dynamic>> _locations = [];

  int _rowsPerPage = 50;
  final List<int> _pageOptions = [50, 100, 200];

  // Scroll controllers
  final ScrollController _horizontalScroll = ScrollController();
  final ScrollController _verticalScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _fetchAbsensiData();
  }

  @override
  void dispose() {
    _searchNameCtrl.dispose();
    _searchLocCtrl.dispose();
    _horizontalScroll.dispose();
    _verticalScroll.dispose();
    super.dispose();
  }

  Future<void> _fetchAbsensiData() async {
    setState(() => _isLoading = true);
    try {
      // 1. Ambil data absen
      final absensiResponse = await Supabase.instance.client
          .from('attendance')
          .select()
          .order('created_at', ascending: false);

      // 2. Ambil data karyawan
      final employeesResponse = await Supabase.instance.client
          .from('employees')
          .select('id, full_name, jabatan_name, is_free_location');

      // 2.5 Ambil data lokasi kantor
      final locResponse =
          await Supabase.instance.client.from('locations').select();
      _locations = List<Map<String, dynamic>>.from(locResponse);

      final Map<dynamic, String> employeeMap = {};
      final Map<dynamic, String> jabatanMap = {};
      final Map<dynamic, bool> freeLocMap = {};
      for (var emp in employeesResponse) {
        employeeMap[emp['id']] = emp['full_name'] ?? '-';
        jabatanMap[emp['id']] = (emp['jabatan_name'] ?? '').toString();
        freeLocMap[emp['id']] = emp['is_free_location'] == true;
      }

      // 3. Ambil data cuti/izin (hanya yang berstatus approved)
      final leaveResponse = await Supabase.instance.client
          .from('leave_requests')
          .select('employee_id, start_date, end_date')
          .eq('status', 'approved');

      _approvedLeaves.clear();
      for (var l in leaveResponse) {
        int? eId = int.tryParse(l['employee_id']?.toString() ?? '');
        if (eId != null && l['start_date'] != null && l['end_date'] != null) {
          try {
            DateTime s = DateTime.parse(l['start_date']);
            DateTime e = DateTime.parse(l['end_date']);
            _approvedLeaves
                .putIfAbsent(eId, () => [])
                .add({'start': s, 'end': e});
          } catch (_) {}
        }
      }

      // 3.5 Ambil data hari libur nasional dari Supabase
      final holidaysResponse = await Supabase.instance.client
          .from('hari_libur')
          .select('holiday_date, description');

      _holidaysMap.clear();
      for (var h in holidaysResponse) {
        if (h['holiday_date'] != null) {
          _holidaysMap[h['holiday_date'].toString()] =
              h['description'] ?? 'Libur Nasional';
        }
      }

      // 4. Merge data
      final List<dynamic> mergedData = absensiResponse.map((item) {
        final empId = item['employee_id'];
        final bool isFreeLocation = freeLocMap[empId] ?? false;
        return {
          ...item,
          'location_name': isFreeLocation
              ? 'Absen Bebas'
              : _matchLocationName(item['latitude'], item['longitude']),
          'employees': {
            'full_name': employeeMap[empId] ?? 'Karyawan Tidak Ditemukan',
            'jabatan_name': jabatanMap[empId] ?? '',
          },
        };
      }).toList();

      _absensiList = mergedData;
      _buildSecurityShifts();
      _applyLocalFilter();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Gagal mengambil data absensi: $e',
              style: GoogleFonts.plusJakartaSans(fontSize: 12),
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  double _calculateDistance(
      double lat1, double lon1, double lat2, double lon2) {
    const p = 0.017453292519943295;
    final c = cos;
    final a = 0.5 -
        c((lat2 - lat1) * p) / 2 +
        c(lat1 * p) * c(lat2 * p) * (1 - c((lon2 - lon1) * p)) / 2;
    return 1000 * 12742 * asin(sqrt(a));
  }

  // Cocokkan koordinat absen dengan tabel locations (berdasarkan radius_meter)
  String _matchLocationName(dynamic latVal, dynamic lonVal) {
    if (latVal == null || lonVal == null || _locations.isEmpty) return '-';

    double? lat = double.tryParse(latVal.toString());
    double? lon = double.tryParse(lonVal.toString());
    if (lat == null || lon == null) return '-';

    for (var loc in _locations) {
      double? locLat = double.tryParse(loc['latitude']?.toString() ?? '');
      double? locLon = double.tryParse(loc['longitude']?.toString() ?? '');
      int radius =
          int.tryParse(loc['radius_meter']?.toString() ?? '100') ?? 100;

      if (locLat != null && locLon != null) {
        double distance = _calculateDistance(lat, lon, locLat, locLon);
        if (distance <= radius) {
          return loc['name']?.toString() ?? 'Lokasi Kantor';
        }
      }
    }
    return 'Luar Area Kantor';
  }

  // Security: shift pagi 07:00-17:00 atau shift malam 17:00-07:00 (hari berikutnya)
  bool _isSecurityItem(dynamic item) {
    final jabatan = (item['employees']?['jabatan_name'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    return jabatan == 'security';
  }

  // Jabatan dengan jam kerja 08:00-17:00: driver, OB, CS
  bool _isDriverItem(dynamic item) {
    final jabatan = (item['employees']?['jabatan_name'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    return const ['driver', 'ob', 'cs'].contains(jabatan);
  }

  // Tanggal shift: untuk security, absen sebelum jam 12:00 dihitung
  // sebagai bagian dari shift hari sebelumnya (check-out pagi).
  DateTime _shiftDate(DateTime dt, bool isSecurity) {
    final d = DateTime(dt.year, dt.month, dt.day);
    if (isSecurity && dt.hour < 12) {
      return d.subtract(const Duration(days: 1));
    }
    return d;
  }

  // Jenis absen berdasarkan status: 'in' (check-in), 'out' (check-out), atau null
  String? _punchKind(dynamic item) {
    final st = (item['status'] ?? '').toString().toLowerCase();
    if (st.contains('out') || st.contains('pulang') || st.contains('keluar')) {
      return 'out';
    }
    if (st.contains('in') || st.contains('masuk') || st.contains('hadir')) {
      return 'in';
    }
    return null;
  }

  // Security punya 2 shift: pagi 07:00-17:00 dan malam 17:00-07:00.
  // Absen dikelompokkan per shift: check-in memulai shift, check-out
  // berikutnya menutupnya. Tanggal shift = tanggal check-in.
  void _buildSecurityShifts() {
    _secShiftInfo.clear();
    final Map<dynamic, List<dynamic>> byEmp = {};
    for (var item in _absensiList) {
      if (item['created_at'] == null) continue;
      byEmp.putIfAbsent(item['employee_id'], () => []).add(item);
    }

    byEmp.forEach((empId, list) {
      // Aturan khusus security (check-out pagi tanpa check-in = sisa shift
      // malam kemarin) hanya berlaku untuk security.
      final bool isSec = _isSecurityItem(list.first);
      list.sort((x, y) => DateTime.parse(x['created_at'])
          .compareTo(DateTime.parse(y['created_at'])));

      List<dynamic> current = [];
      bool currentHasIn = false;

      void finalizeShift() {
        if (current.isEmpty) return;
        final firstDt = DateTime.parse(current.first['created_at']).toLocal();
        bool hasOut = false;
        DateTime? outDt;
        for (var p in current.skip(currentHasIn ? 1 : 0)) {
          hasOut = true;
          outDt = DateTime.parse(p['created_at']).toLocal();
        }
        DateTime shiftDay = DateTime(firstDt.year, firstDt.month, firstDt.day);
        String shift;
        if (currentHasIn) {
          shift = firstDt.hour < 12 ? 'day' : 'night';
        } else {
          // check-out tanpa check-in: pagi = sisa shift malam, sore = shift pagi
          shift = isSec && firstDt.hour < 12 ? 'night' : 'day';
          if (isSec && firstDt.hour < 12) {
            shiftDay = shiftDay.subtract(const Duration(days: 1));
          }
        }
        for (var p in current) {
          _secShiftInfo[p['id']] = {
            'date': shiftDay,
            'shift': shift,
            'hasIn': currentHasIn,
            'hasOut': hasOut,
            'outDt': outDt,
          };
        }
        current = [];
        currentHasIn = false;
      }

      for (var p in list) {
        final dt = DateTime.parse(p['created_at']).toLocal();
        final kind = _punchKind(p) ?? (current.isEmpty ? 'in' : 'out');
        if (kind == 'in') {
          finalizeShift();
          current = [p];
          currentHasIn = true;
        } else {
          if (currentHasIn &&
              dt
                      .difference(
                          DateTime.parse(current.first['created_at']).toLocal())
                      .inHours <=
                  20) {
            current.add(p);
            finalizeShift();
          } else {
            finalizeShift();
            current = [p];
            currentHasIn = false;
            finalizeShift();
          }
        }
      }
      finalizeShift();
    });
  }

  // Tanggal shift sebuah record absen (security: berdasarkan pasangan shift)
  DateTime _rowShiftDay(dynamic item, DateTime dt, bool isSecurity) {
    final info = _secShiftInfo[item['id']];
    if (info != null) return info['date'] as DateTime;
    return _shiftDate(dt, isSecurity);
  }

  void _applyLocalFilter() {
    List<dynamic> temp = List.from(_absensiList);

    if (_searchNameCtrl.text.trim().isNotEmpty) {
      final search = _searchNameCtrl.text.trim().toLowerCase();
      temp = temp.where((item) {
        final empName =
            (item['employees']?['full_name'] ?? '').toString().toLowerCase();
        return empName.contains(search);
      }).toList();
    }

    if (_searchLocCtrl.text.trim().isNotEmpty) {
      final searchLoc = _searchLocCtrl.text.trim().toLowerCase();
      temp = temp.where((item) {
        final locName = (item['location_name'] ?? '').toString().toLowerCase();
        return locName.contains(searchLoc);
      }).toList();
    }

    if (_selectedDateFilter != null) {
      temp = temp.where((item) {
        if (item['created_at'] == null) return false;
        try {
          DateTime itemDate = DateTime.parse(item['created_at']).toLocal();
          itemDate = _rowShiftDay(item, itemDate, _isSecurityItem(item));
          return itemDate.year == _selectedDateFilter!.year &&
              itemDate.month == _selectedDateFilter!.month &&
              itemDate.day == _selectedDateFilter!.day;
        } catch (_) {
          return false;
        }
      }).toList();
    }

    setState(() {
      _filteredList = temp;
    });
  }

  // Edit manual absensi oleh admin (wajib isi alasan koreksi)
  Future<void> _editAbsensi(Map<String, dynamic> item) async {
    if (AdminAccess.denyIfViewOnly(context)) return;
    final empName = item['employees']?['full_name'] ?? 'Karyawan';
    DateTime dt = DateTime.parse(item['created_at']).toLocal();

    // Ambil teks status asli dari data (menjaga huruf besar/kecil sesuai DB)
    String? findStatus(String kind) {
      for (var a in _absensiList) {
        if (_punchKind(a) == kind) return a['status'].toString();
      }
      return null;
    }

    final inValue = findStatus('in') ?? 'Check-in';
    final outValue = findStatus('out') ?? 'Check-out';
    String status = _punchKind(item) == 'out' ? outValue : inValue;
    final noteCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(
            'Edit Absen - $empName',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: status,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: [inValue, outValue]
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) => setD(() => status = v!),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  icon: const Icon(Icons.schedule, size: 16),
                  label: Text(DateFormat('dd-MM-yyyy HH:mm').format(dt)),
                  onPressed: () async {
                    final d = await showDatePicker(
                      context: ctx,
                      initialDate: dt,
                      firstDate: DateTime(2024),
                      lastDate: DateTime.now().add(const Duration(days: 1)),
                    );
                    if (d == null) return;
                    final t = await showTimePicker(
                      context: ctx,
                      initialTime: TimeOfDay.fromDateTime(dt),
                    );
                    if (t == null) return;
                    setD(() => dt =
                        DateTime(d.year, d.month, d.day, t.hour, t.minute));
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: noteCtrl,
                  onChanged: (_) => setD(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Alasan koreksi (wajib)',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Batal'),
            ),
            ElevatedButton(
              onPressed: noteCtrl.text.trim().isEmpty
                  ? null
                  : () => Navigator.of(ctx).pop(true),
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );

    if (ok != true) return;
    final reason = noteCtrl.text.trim();
    try {
      final client = Supabase.instance.client;
      await client.from('attendance').update({
        'status': status,
        'created_at': dt.toUtc().toIso8601String(),
        'edit_note': reason,
        'edited_at': DateTime.now().toUtc().toIso8601String(),
        'edited_by': client.auth.currentUser?.id,
      }).eq('id', item['id']);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Data absensi berhasil diperbarui'),
            backgroundColor: Colors.green,
          ),
        );
      }
      await _fetchAbsensiData();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal memperbarui: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _deleteAbsensi(Map<String, dynamic> item) async {
    if (AdminAccess.denyIfViewOnly(context)) return;
    final empName = item['employees']?['full_name'] ?? 'Karyawan';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          'Konfirmasi Hapus',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'Yakin ingin menghapus data absensi $empName ini?',
          style: GoogleFonts.plusJakartaSans(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        await Supabase.instance.client
            .from('attendance')
            .delete()
            .eq('id', item['id']);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Data absensi berhasil dihapus'),
              backgroundColor: Colors.green,
            ),
          );
          _fetchAbsensiData();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Gagal menghapus: $e'),
              backgroundColor: Colors.red,
            ),
          );
        }
      }
    }
  }

  Future<void> _pickFilterDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDateFilter ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null) {
      setState(() => _selectedDateFilter = picked);
      _applyLocalFilter();
    }
  }

  void _clearFilter() {
    setState(() {
      _searchNameCtrl.clear();
      _searchLocCtrl.clear();
      _selectedDateFilter = null;
    });
    _applyLocalFilter();
  }

  String _formatTanggalWaktu(String? dateStr) {
    if (dateStr == null || dateStr.isEmpty) return '-';
    try {
      final dt = DateTime.parse(dateStr).toLocal();
      return DateFormat('dd-MM-yyyy HH:mm:ss').format(dt);
    } catch (_) {
      return dateStr;
    }
  }

  Color _getStatusColor(String? status) {
    if (status == null) return Colors.grey;
    final s = status.toLowerCase();
    if (s.contains('out') || s.contains('pulang') || s.contains('keluar')) {
      return Colors.red;
    } else if (s.contains('in') || s.contains('masuk') || s.contains('hadir')) {
      return Colors.green;
    }
    return Colors.orange;
  }

  void _showMapPopup(dynamic lat, dynamic lng, String empName) {
    final double parsedLat =
        lat != null ? double.parse(lat.toString()) : -6.200000;
    final double parsedLng =
        lng != null ? double.parse(lng.toString()) : 106.816666;

    MapType currentMapType = MapType.normal;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setStateModal) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            'Lokasi Absen: $empName',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.blue[50],
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.blue[100]!),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.location_on,
                        color: Colors.blueAccent,
                        size: 24,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Latitude : $parsedLat',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Colors.black87,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Longitude: $parsedLng',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Colors.black87,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Peta Lokasi Absen:',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Colors.grey[800],
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  height: 300,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey[300]!),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Stack(
                      children: [
                        GoogleMap(
                          mapType: currentMapType,
                          initialCameraPosition: CameraPosition(
                            target: LatLng(parsedLat, parsedLng),
                            zoom: 16,
                          ),
                          markers: {
                            Marker(
                              markerId: const MarkerId('attendance_location'),
                              position: LatLng(parsedLat, parsedLng),
                              infoWindow: InfoWindow(
                                title: empName,
                                snippet: 'Lat: $parsedLat, Lng: $parsedLng',
                              ),
                            ),
                          },
                          zoomControlsEnabled: true,
                          myLocationButtonEnabled: false,
                        ),
                        // Tombol Toggle View (Normal / Satelit)
                        Positioned(
                          top: 10,
                          right: 10,
                          child: Card(
                            elevation: 2,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: IconButton(
                              tooltip: currentMapType == MapType.normal
                                  ? 'Beralih ke Satelit'
                                  : 'Beralih ke Peta Normal',
                              icon: Icon(
                                currentMapType == MapType.normal
                                    ? Icons.satellite_alt
                                    : Icons.map_outlined,
                                color: Colors.blue[800],
                              ),
                              onPressed: () {
                                setStateModal(() {
                                  currentMapType =
                                      currentMapType == MapType.normal
                                          ? MapType.satellite
                                          : MapType.normal;
                                });
                              },
                            ),
                          ),
                        ),
                        // Tombol Buka Map menggunakan url_launcher
                        Positioned(
                          bottom: 16,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: Colors.black87,
                                elevation: 4,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(24),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                              ),
                              icon: const Icon(Icons.map_outlined,
                                  size: 20, color: Colors.blueAccent),
                              label: Text(
                                'Buka Map',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              onPressed: () async {
                                final Uri url = Uri.parse(
                                    'https://www.google.com/maps/search/?api=1&query=$parsedLat,$parsedLng');
                                if (!await launchUrl(url)) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                          content: Text(
                                              'Tidak dapat membuka Google Maps')),
                                    );
                                  }
                                }
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue[800],
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(context),
              child: const Text('Tutup'),
            ),
          ],
        ),
      ),
    );
  }

  void _showImageDialog(String imageUrl, String empName) {
    showDialog(
      context: context,
      builder: (context) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Container(
          padding: const EdgeInsets.all(24),
          constraints: const BoxConstraints(maxWidth: 450, maxHeight: 550),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Foto Absen: $empName',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const Divider(),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.network(
                    imageUrl,
                    fit: BoxFit.contain,
                    errorBuilder: (c, e, s) =>
                        const Text('Gagal memuat gambar.'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Data Absensi Karyawan',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFF1E293B),
                ),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue[50],
                  foregroundColor: Colors.blue[900],
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                ),
                onPressed: _fetchAbsensiData,
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(
                  'Refresh Data',
                  style: GoogleFonts.plusJakartaSans(fontSize: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: SizedBox(
                  height: 42,
                  child: TextField(
                    controller: _searchNameCtrl,
                    style: GoogleFonts.plusJakartaSans(fontSize: 12),
                    decoration: InputDecoration(
                      hintText: 'Cari nama karyawan...',
                      hintStyle: GoogleFonts.plusJakartaSans(fontSize: 12),
                      prefixIcon: const Icon(Icons.search, size: 18),
                      filled: true,
                      fillColor: Colors.white,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 0,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide: BorderSide(color: Colors.grey[300]!),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide: BorderSide(color: Colors.grey[300]!),
                      ),
                    ),
                    onChanged: (val) => _applyLocalFilter(),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: SizedBox(
                  height: 42,
                  child: TextField(
                    controller: _searchLocCtrl,
                    style: GoogleFonts.plusJakartaSans(fontSize: 12),
                    decoration: InputDecoration(
                      hintText: 'Cari nama lokasi...',
                      hintStyle: GoogleFonts.plusJakartaSans(fontSize: 12),
                      prefixIcon: const Icon(Icons.location_on, size: 18),
                      filled: true,
                      fillColor: Colors.white,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 0,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide: BorderSide(color: Colors.grey[300]!),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide: BorderSide(color: Colors.grey[300]!),
                      ),
                    ),
                    onChanged: (val) => _applyLocalFilter(),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 1,
                child: SizedBox(
                  height: 42,
                  child: OutlinedButton.icon(
                    onPressed: _pickFilterDate,
                    icon: const Icon(Icons.calendar_month, size: 16),
                    label: Text(
                      _selectedDateFilter == null
                          ? 'Pilih Tanggal'
                          : DateFormat('dd-MM-yyyy')
                              .format(_selectedDateFilter!),
                      style: GoogleFonts.plusJakartaSans(fontSize: 12),
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black87,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6),
                      ),
                      side: BorderSide(color: Colors.grey[300]!),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Tooltip(
                message: 'Reset Filter',
                child: SizedBox(
                  height: 42,
                  width: 42,
                  child: OutlinedButton(
                    onPressed: _clearFilter,
                    style: OutlinedButton.styleFrom(
                      padding: EdgeInsets.zero,
                      backgroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6),
                      ),
                      side: BorderSide(color: Colors.grey[300]!),
                    ),
                    child: const Icon(
                      Icons.refresh,
                      color: Colors.grey,
                      size: 18,
                    ),
                  ),
                ),
              ),
              const Spacer(),
              SizedBox(
                height: 42,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.grey[300]!),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Tampilkan:',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          color: Colors.black54,
                        ),
                      ),
                      const SizedBox(width: 8),
                      DropdownButton<int>(
                        value: _rowsPerPage,
                        underline: const SizedBox(),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          color: Colors.black87,
                        ),
                        items: _pageOptions.map((int value) {
                          return DropdownMenuItem<int>(
                            value: value,
                            child: Text(
                              '$value',
                              style: GoogleFonts.plusJakartaSans(fontSize: 12),
                            ),
                          );
                        }).toList(),
                        onChanged: (int? newValue) {
                          if (newValue != null) {
                            setState(() => _rowsPerPage = newValue);
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Card(
              elevation: 0,
              color: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: Colors.grey[200]!),
              ),
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _filteredList.isEmpty
                      ? Center(
                          child: Text(
                            'Data absensi tidak ditemukan.',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              color: Colors.grey[600],
                            ),
                          ),
                        )
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            return ScrollConfiguration(
                              behavior:
                                  ScrollConfiguration.of(context).copyWith(
                                dragDevices: {
                                  PointerDeviceKind.touch,
                                  PointerDeviceKind.mouse,
                                  PointerDeviceKind.trackpad,
                                },
                              ),
                              child: Scrollbar(
                                controller: _horizontalScroll,
                                thumbVisibility: true,
                                trackVisibility: true,
                                child: SingleChildScrollView(
                                  controller: _horizontalScroll,
                                  scrollDirection: Axis.horizontal,
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      minWidth: constraints.maxWidth,
                                    ),
                                    child: Scrollbar(
                                      controller: _verticalScroll,
                                      thumbVisibility: true,
                                      child: StickyHeaderTable(
                                        controller: _verticalScroll,
                                        table: DataTable(
                                          showCheckboxColumn: false,
                                          headingRowColor:
                                              WidgetStateProperty.all(
                                            Colors.grey[50],
                                          ),
                                          dataRowMaxHeight: 48,
                                          headingTextStyle:
                                              GoogleFonts.plusJakartaSans(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.black87,
                                          ),
                                          dataTextStyle:
                                              GoogleFonts.plusJakartaSans(
                                            fontSize: 12,
                                            color: Colors.black87,
                                          ),
                                          columns: const [
                                            DataColumn(label: Text('No')),
                                            DataColumn(
                                                label: Text('Waktu Absen')),
                                            DataColumn(
                                                label: Text('Nama Karyawan')),
                                            DataColumn(label: Text('Status')),
                                            DataColumn(
                                                label: Text('Bukti Foto')),
                                            DataColumn(label: Text('Lokasi')),
                                            DataColumn(
                                                label: Text('Nama Lokasi')),
                                            DataColumn(
                                                label: Text('Aktifitas')),
                                            DataColumn(label: Text('Notes')),
                                            DataColumn(label: Text('Action')),
                                          ],
                                          rows: List<DataRow>.generate(
                                            _filteredList.length > _rowsPerPage
                                                ? _rowsPerPage
                                                : _filteredList.length,
                                            (index) {
                                              final item = _filteredList[index];

                                              final int? empId = int.tryParse(
                                                  item['employee_id']
                                                          ?.toString() ??
                                                      '');
                                              final String empName =
                                                  item['employees']
                                                          ?['full_name'] ??
                                                      'ID: $empId';
                                              final String rawStatus =
                                                  (item['status'] ?? 'Hadir')
                                                      .toString();
                                              final statusColor =
                                                  _getStatusColor(rawStatus);

                                              final lat = item['latitude'];
                                              final lng = item['longitude'];

                                              DateTime? attDate;
                                              if (item['created_at'] != null) {
                                                attDate = DateTime.tryParse(
                                                        item['created_at'])
                                                    ?.toLocal();
                                              }

                                              final bool isSecurity =
                                                  _isSecurityItem(item);
                                              final bool isDriver =
                                                  _isDriverItem(item);
                                              String aktifitas = 'Bekerja';
                                              String notes =
                                                  (item['notes'] ?? '')
                                                      .toString();

                                              if (attDate != null) {
                                                bool isLeave = false;
                                                final DateTime shiftDay =
                                                    _rowShiftDay(item, attDate,
                                                        isSecurity);
                                                // Security: shift malam (17:00-07:00) atau pagi (07:00-17:00)
                                                final bool isNightShift =
                                                    isSecurity &&
                                                        (_secShiftInfo[item[
                                                                        'id']]?[
                                                                    'shift'] ??
                                                                'night') ==
                                                            'night';
                                                // Sabtu/Minggu (non-security) = Lembur, tidak dihitung terlambat
                                                final bool skipLate =
                                                    !isSecurity &&
                                                        (shiftDay.weekday ==
                                                                DateTime
                                                                    .saturday ||
                                                            shiftDay.weekday ==
                                                                DateTime
                                                                    .sunday);

                                                if (empId != null &&
                                                    _approvedLeaves
                                                        .containsKey(empId)) {
                                                  DateTime dateOnly = shiftDay;
                                                  for (var range
                                                      in _approvedLeaves[
                                                          empId]!) {
                                                    DateTime s = DateTime(
                                                        range['start']!.year,
                                                        range['start']!.month,
                                                        range['start']!.day);
                                                    DateTime e = DateTime(
                                                        range['end']!.year,
                                                        range['end']!.month,
                                                        range['end']!.day);

                                                    if ((dateOnly
                                                                .isAtSameMomentAs(
                                                                    s) ||
                                                            dateOnly
                                                                .isAfter(s)) &&
                                                        (dateOnly
                                                                .isAtSameMomentAs(
                                                                    e) ||
                                                            dateOnly
                                                                .isBefore(e))) {
                                                      isLeave = true;
                                                      break;
                                                    }
                                                  }
                                                }

                                                // --- Cek Hari Libur ---
                                                String dateKey =
                                                    DateFormat('yyyy-MM-dd')
                                                        .format(shiftDay);
                                                bool isPublicHoliday =
                                                    _holidaysMap
                                                        .containsKey(dateKey);
                                                String publicHolidayName =
                                                    isPublicHoliday
                                                        ? _holidaysMap[dateKey]!
                                                        : '-';

                                                if (isLeave) {
                                                  notes = 'Cuti/Izin';
                                                } else if (isPublicHoliday) {
                                                  notes =
                                                      'Masuk di Hari Libur ($publicHolidayName)';
                                                } else {
                                                  bool isCheckIn = rawStatus
                                                          .toLowerCase()
                                                          .contains('in') ||
                                                      rawStatus
                                                          .toLowerCase()
                                                          .contains('masuk');

                                                  if (isCheckIn) {
                                                    // Security malam masuk 17:00 (batas 17:15) / pagi 07:00 (batas 07:15), driver 08:15 (masuk 08:00 + toleransi 15 menit), lainnya 08:45
                                                    DateTime limitTime =
                                                        isSecurity
                                                            ? DateTime(
                                                                shiftDay.year,
                                                                shiftDay.month,
                                                                shiftDay.day,
                                                                isNightShift
                                                                    ? 17
                                                                    : 7,
                                                                15,
                                                                0)
                                                            : DateTime(
                                                                attDate.year,
                                                                attDate.month,
                                                                attDate.day,
                                                                8,
                                                                isDriver
                                                                    ? 15
                                                                    : 45,
                                                                0);

                                                    if (!skipLate &&
                                                        attDate.isAfter(
                                                            limitTime)) {
                                                      notes = 'Terlambat';
                                                    }
                                                  }
                                                }

                                                // Sabtu/Minggu (non-security): hilangkan notes 'Terlambat'
                                                // (termasuk yang tersimpan dari database)
                                                if (skipLate &&
                                                    notes.toLowerCase() ==
                                                        'terlambat') {
                                                  notes = '';
                                                }

                                                bool hasCheckIn = false;
                                                bool hasCheckOut = false;
                                                DateTime? actualCheckOutDt;
                                                DateTime dateOnly = shiftDay;

                                                for (var a in _absensiList) {
                                                  if (a['employee_id'] ==
                                                          empId &&
                                                      a['created_at'] != null) {
                                                    DateTime d = DateTime.parse(
                                                            a['created_at'])
                                                        .toLocal();
                                                    final DateTime dShift =
                                                        _rowShiftDay(
                                                            a, d, isSecurity);
                                                    if (dShift.year ==
                                                            dateOnly.year &&
                                                        dShift.month ==
                                                            dateOnly.month &&
                                                        dShift.day ==
                                                            dateOnly.day) {
                                                      String st =
                                                          (a['status'] ?? '')
                                                              .toString()
                                                              .toLowerCase();
                                                      if (st.contains('in') ||
                                                          st.contains(
                                                              'masuk')) {
                                                        hasCheckIn = true;
                                                      }
                                                      if (st.contains('out') ||
                                                          st.contains(
                                                              'pulang')) {
                                                        hasCheckOut = true;
                                                        actualCheckOutDt = d;
                                                      }
                                                    }
                                                  }
                                                }

                                                if (hasCheckIn && hasCheckOut) {
                                                  if (actualCheckOutDt !=
                                                      null) {
                                                    // Security malam pulang 07:00 (hari berikutnya) / pagi 17:00, driver 17:00, lainnya 17:30
                                                    DateTime earlyLimit =
                                                        isSecurity
                                                            ? (isNightShift
                                                                ? DateTime(
                                                                    dateOnly
                                                                        .year,
                                                                    dateOnly
                                                                        .month,
                                                                    dateOnly.day +
                                                                        1,
                                                                    7,
                                                                    0,
                                                                    0)
                                                                : DateTime(
                                                                    dateOnly
                                                                        .year,
                                                                    dateOnly
                                                                        .month,
                                                                    dateOnly
                                                                        .day,
                                                                    17,
                                                                    0,
                                                                    0))
                                                            : DateTime(
                                                                dateOnly.year,
                                                                dateOnly.month,
                                                                dateOnly.day,
                                                                17,
                                                                isDriver
                                                                    ? 0
                                                                    : 30,
                                                                0);
                                                    if (actualCheckOutDt
                                                        .isBefore(earlyLimit)) {
                                                      aktifitas =
                                                          'Check-out lbh awal';
                                                    } else {
                                                      aktifitas = 'Bekerja';
                                                    }
                                                  } else {
                                                    aktifitas = 'Bekerja';
                                                  }
                                                } else if (hasCheckIn &&
                                                    !hasCheckOut) {
                                                  aktifitas = 'Belum Checkout';
                                                } else {
                                                  aktifitas = 'Hanya Checkout';
                                                }

                                                // Security: aktifitas dikosongkan (kerja setiap hari).
                                                // Lainnya: Lembur jika absen (check-in & check-out)
                                                // di hari Sabtu/Minggu.
                                                if (isSecurity) {
                                                  aktifitas = '';
                                                } else if (hasCheckIn &&
                                                    hasCheckOut &&
                                                    (shiftDay.weekday ==
                                                            DateTime.saturday ||
                                                        shiftDay.weekday ==
                                                            DateTime.sunday)) {
                                                  aktifitas = 'Lembur';
                                                }
                                              }

                                              final String editNote =
                                                  (item['edit_note'] ?? '')
                                                      .toString()
                                                      .trim();
                                              if (editNote.isNotEmpty) {
                                                final base = (notes.isEmpty ||
                                                        notes == 'null')
                                                    ? ''
                                                    : '$notes • ';
                                                notes =
                                                    '${base}Diedit: $editNote';
                                              }

                                              if (notes.isEmpty ||
                                                  notes == 'null') notes = '-';

                                              Color noteColor = Colors.black87;
                                              if (notes.toLowerCase() ==
                                                  'terlambat') {
                                                noteColor = Colors.red;
                                              } else if (notes.toLowerCase() ==
                                                  'cuti/izin') {
                                                noteColor = Colors.green;
                                              } else if (notes
                                                  .toLowerCase()
                                                  .contains('hari libur')) {
                                                noteColor = Colors.orange[800]!;
                                              }

                                              Color aktifitasColor =
                                                  Colors.orange[800]!;
                                              if (aktifitas == 'Bekerja') {
                                                aktifitasColor =
                                                    Colors.green[700]!;
                                              } else if (aktifitas ==
                                                  'Check-out lbh awal') {
                                                aktifitasColor =
                                                    Colors.blue[700]!;
                                              } else if (aktifitas ==
                                                  'Lembur') {
                                                aktifitasColor =
                                                    Colors.purple[700]!;
                                              }

                                              return DataRow(
                                                cells: [
                                                  DataCell(
                                                      Text('${index + 1}')),
                                                  DataCell(
                                                    Text(
                                                      _formatTanggalWaktu(
                                                          item['created_at']),
                                                    ),
                                                  ),
                                                  DataCell(
                                                    Text(
                                                      empName,
                                                      style: const TextStyle(
                                                        fontWeight:
                                                            FontWeight.bold,
                                                      ),
                                                    ),
                                                  ),
                                                  DataCell(
                                                    Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                        horizontal: 8,
                                                        vertical: 2,
                                                      ),
                                                      decoration: BoxDecoration(
                                                        color: statusColor
                                                            .withOpacity(0.1),
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(4),
                                                      ),
                                                      child: Text(
                                                        rawStatus.toUpperCase(),
                                                        style: TextStyle(
                                                          color: statusColor,
                                                          fontSize: 10,
                                                          fontWeight:
                                                              FontWeight.bold,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                  DataCell(
                                                    item['photo_url'] != null &&
                                                            item['photo_url']
                                                                .toString()
                                                                .isNotEmpty
                                                        ? ElevatedButton.icon(
                                                            icon: const Icon(
                                                              Icons.image,
                                                              size: 12,
                                                            ),
                                                            label: const Text(
                                                              'Foto',
                                                              style: TextStyle(
                                                                  fontSize: 11),
                                                            ),
                                                            style:
                                                                ElevatedButton
                                                                    .styleFrom(
                                                              padding:
                                                                  const EdgeInsets
                                                                      .symmetric(
                                                                horizontal: 8,
                                                                vertical: 2,
                                                              ),
                                                            ),
                                                            onPressed: () =>
                                                                _showImageDialog(
                                                              item['photo_url'],
                                                              empName,
                                                            ),
                                                          )
                                                        : const Text('-'),
                                                  ),
                                                  DataCell(
                                                    (lat != null && lng != null)
                                                        ? IconButton(
                                                            icon: const Icon(
                                                              Icons
                                                                  .map_outlined,
                                                              color: Colors
                                                                  .blueAccent,
                                                              size: 20,
                                                            ),
                                                            tooltip:
                                                                'Lihat Peta Lokasi',
                                                            padding:
                                                                EdgeInsets.zero,
                                                            constraints:
                                                                const BoxConstraints(),
                                                            onPressed: () =>
                                                                _showMapPopup(
                                                              lat,
                                                              lng,
                                                              empName,
                                                            ),
                                                          )
                                                        : const Text('-'),
                                                  ),
                                                  DataCell(
                                                    Text(
                                                        item['location_name'] ??
                                                            '-'),
                                                  ),
                                                  DataCell(
                                                    Text(
                                                      aktifitas,
                                                      style: TextStyle(
                                                        color: aktifitasColor,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                      ),
                                                    ),
                                                  ),
                                                  DataCell(
                                                    Text(
                                                      notes,
                                                      style: TextStyle(
                                                        color: noteColor,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                      ),
                                                    ),
                                                  ),
                                                  DataCell(
                                                    Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        IconButton(
                                                          icon: Icon(
                                                            Icons.edit_outlined,
                                                            color: AdminAccess
                                                                    .canEdit
                                                                ? Colors
                                                                    .blueAccent
                                                                : Colors.grey,
                                                            size: 18,
                                                          ),
                                                          tooltip: AdminAccess
                                                                  .canEdit
                                                              ? 'Edit'
                                                              : 'Hanya lihat (tanpa akses edit)',
                                                          onPressed: AdminAccess
                                                                  .canEdit
                                                              ? () =>
                                                                  _editAbsensi(
                                                                      item)
                                                              : null,
                                                        ),
                                                        IconButton(
                                                          icon: Icon(
                                                            Icons
                                                                .delete_outline,
                                                            color: AdminAccess
                                                                    .canEdit
                                                                ? Colors.red
                                                                : Colors.grey,
                                                            size: 18,
                                                          ),
                                                          tooltip: AdminAccess
                                                                  .canEdit
                                                              ? 'Hapus'
                                                              : 'Hanya lihat (tanpa akses hapus)',
                                                          onPressed: AdminAccess
                                                                  .canEdit
                                                              ? () =>
                                                                  _deleteAbsensi(
                                                                      item)
                                                              : null,
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ],
                                              );
                                            },
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ),
        ],
      ),
    );
  }
}
