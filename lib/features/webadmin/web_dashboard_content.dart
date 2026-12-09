import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import 'package:table_calendar/table_calendar.dart';

class WebDashboardContent extends StatefulWidget {
  const WebDashboardContent({super.key});

  @override
  State<WebDashboardContent> createState() => _WebDashboardContentState();
}

class _WebDashboardContentState extends State<WebDashboardContent> {
  bool _isLoading = true;

  // Statistik Utama
  int _totalKaryawan = 0;
  int _totalLakiLaki = 0;
  int _totalPerempuan = 0;
  int _totalTetap = 0;
  int _totalKontrak = 0;
  int _kontrakBerakhir1Bulan = 0; // Kontrak berakhir 0-30 hari ke depan
  int _totalMagang = 0;
  int _totalHadirHariIni = 0;
  int _totalTidakHadirHariIni = 0;
  List<Map<String, dynamic>> _tidakHadirList = [];
  int _totalPendingCuti = 0;
  int _totalPendingLembur = 0;
  // Daftar pengajuan pending (untuk dialog saat kartu diklik)
  List<Map<String, dynamic>> _pendingCutiList = [];
  List<Map<String, dynamic>> _pendingLemburList = [];
  final Map<String, String> _empNameMap = {};

  // Data Grafik (Square Chart Custom)
  List<Map<String, dynamic>> _dotChartData = [];

  // Data Kalender & Hari Libur
  DateTime _focusedDay = DateTime.now();
  DateTime? _selectedDay;
  final Map<String, String> _holidaysMap = {};

  // Variabel untuk Karyawan Kontrak
  List<Map<String, dynamic>> _expiringContracts = [];

  // =========================================================
  // Variabel Khusus Top 10 Karyawan Paling Tepat Waktu
  // =========================================================
  List<Map<String, dynamic>> _topEmployees = [];
  String _topEmployeesPeriod = '';
  DateTime _top10CurrentDate =
      DateTime(DateTime.now().year, DateTime.now().month, 1);
  bool _isLoadingTop10 = false;

  // Top 10 Paling Sering Terlambat (navigasi bulan sendiri)
  List<Map<String, dynamic>> _topLateEmployees = [];
  String _topLatePeriod = '';
  DateTime _topLateCurrentDate =
      DateTime(DateTime.now().year, DateTime.now().month, 1);
  bool _isLoadingTopLate = false;
  List<dynamic> _nonAdminIds = [];

  @override
  void initState() {
    super.initState();
    _selectedDay = _focusedDay;
    _fetchDashboardData();
  }

  Future<void> _fetchDashboardData() async {
    setState(() => _isLoading = true);
    try {
      // 1. Ambil data hari libur dari Supabase
      final holidaysRes = await Supabase.instance.client
          .from('hari_libur')
          .select('holiday_date, description');

      _holidaysMap.clear();
      for (var h in holidaysRes) {
        if (h['holiday_date'] != null) {
          String rawDate = h['holiday_date'].toString();
          String dateKey = rawDate.contains('T')
              ? rawDate.split('T')[0]
              : rawDate.substring(0, 10);

          _holidaysMap[dateKey] = h['description'] ?? 'Libur Nasional';
        }
      }

      // 2. Ambil data karyawan
      final karyawanRes = await Supabase.instance.client.from('employees').select(
          'id, full_name, gender, employee_status, role, contract_number, contract_end, is_active, jabatan_name');

      int l = 0, p = 0, tetap = 0, kontrak = 0, magang = 0;
      int kontrakBerakhir = 0;
      _nonAdminIds.clear();
      _empNameMap.clear();
      List<Map<String, dynamic>> tempExpiring = [];
      final List<Map<String, dynamic>> activeEmps = [];

      final DateTime now = DateTime.now();
      final DateTime todayLocal = DateTime(now.year, now.month, now.day);
      final String todayStr = DateFormat('yyyy-MM-dd').format(todayLocal);

      for (var emp in karyawanRes) {
        final role = (emp['role'] ?? '').toString().trim().toLowerCase();
        if (role == 'admin') continue;

        _nonAdminIds.add(emp['id']);
        _empNameMap[emp['id'].toString()] =
            (emp['full_name'] ?? 'Tanpa Nama').toString();

        // Karyawan non-aktif tidak ikut dihitung sebagai "tidak hadir"
        if (emp['is_active'] != false) {
          activeEmps.add({
            'id': emp['id'],
            'name': emp['full_name'] ?? 'Tanpa Nama',
            'jabatan': (emp['jabatan_name'] ?? '-').toString(),
          });
        }

        final gender = (emp['gender'] ?? '').toString().trim().toLowerCase();
        if (gender == 'l' ||
            gender.contains('laki') ||
            gender == 'male' ||
            gender == 'pria') {
          l++;
        } else if (gender == 'p' ||
            gender.contains('perempuan') ||
            gender == 'female' ||
            gender == 'wanita') {
          p++;
        }

        final empStatus =
            (emp['employee_status'] ?? '').toString().trim().toLowerCase();
        if (empStatus == 'tetap') {
          tetap++;
        } else if (empStatus == 'kontrak') {
          kontrak++;
        } else if (empStatus == 'magang') {
          magang++;
        }

        // Karyawan Kontrak & Magang yang aktif masuk daftar "kontrak akan
        // berakhir": tampil 30 hari sebelum s/d 30 hari sesudah tanggal berakhir.
        if ((empStatus == 'kontrak' || empStatus == 'magang') &&
            emp['is_active'] != false &&
            emp['contract_end'] != null) {
          try {
            DateTime endDate = DateTime.parse(emp['contract_end'].toString());
            DateTime endDay =
                DateTime(endDate.year, endDate.month, endDate.day);
            int diffDays = endDay.difference(todayLocal).inDays;

            if (empStatus == 'kontrak' && diffDays >= 0 && diffDays <= 30) {
              kontrakBerakhir++;
            }

            if (diffDays <= 30 && diffDays >= -30) {
              tempExpiring.add({
                'name': emp['full_name'] ?? 'Tanpa Nama',
                'contract_number': emp['contract_number'] ?? '-',
                'end_date': emp['contract_end'],
                'diff_days': diffDays,
                'status': empStatus == 'magang' ? 'Magang' : 'Kontrak',
              });
            }
          } catch (_) {}
        }
      }

      tempExpiring.sort((a, b) => a['diff_days'].compareTo(b['diff_days']));
      _expiringContracts = tempExpiring;

      _totalKaryawan = _nonAdminIds.length;
      _totalLakiLaki = l;
      _totalPerempuan = p;
      _totalTetap = tetap;
      _totalKontrak = kontrak;
      _kontrakBerakhir1Bulan = kontrakBerakhir;
      _totalMagang = magang;

      // 3. Absen Hari Ini (Check-In) - Disinkronkan dengan logika grafik
      final String startOfTodayUtcStr = todayLocal.toUtc().toIso8601String();
      final absensiRes = await Supabase.instance.client
          .from('attendance')
          .select('employee_id, status, created_at')
          .gte('created_at', startOfTodayUtcStr);

      Set uniqueHadir = {};
      for (var e in absensiRes) {
        final id = e['employee_id'];
        final status = (e['status'] ?? '').toString().toLowerCase();

        if (!_nonAdminIds.contains(id)) continue;
        if (status.contains('out')) continue;

        if (e['created_at'] != null) {
          try {
            DateTime localDate =
                DateTime.parse(e['created_at'].toString()).toLocal();
            String dateStr = DateFormat('yyyy-MM-dd').format(localDate);

            if (dateStr == todayStr) {
              uniqueHadir.add(id);
            }
          } catch (_) {}
        }
      }
      _totalHadirHariIni = uniqueHadir.length;

      // 4. Karyawan yang SEDANG Cuti/Izin Hari Ini (Hanya untuk label daftar "Tidak Hadir")
      final cutiBerlangsungRes = await Supabase.instance.client
          .from('leave_requests')
          .select('employee_id')
          .ilike('status', 'approved')
          .lte('start_date', todayStr)
          .gte('end_date', todayStr);
      final Set cutiIds =
          cutiBerlangsungRes.map((e) => e['employee_id']).toSet();

      // 4.1 Pengajuan Cuti/Izin yang masih PENDING (belum di-approve/reject)
      // Dihitung per karyawan unik, tanpa batasan tanggal pengajuan.
      final pengajuanPendingRes = await Supabase.instance.client
          .from('leave_requests')
          .select()
          .ilike('status', 'pending');

      final List<String> nonAdminStrings =
          _nonAdminIds.map((id) => id.toString()).toList();
      _totalPendingCuti = pengajuanPendingRes
          .map((e) => e['employee_id'].toString())
          .where((id) => nonAdminStrings.contains(id))
          .toSet()
          .length;

      // Daftar pengajuan cuti pending untuk dialog (urut terbaru dulu)
      _pendingCutiList = pengajuanPendingRes
          .where((e) => nonAdminStrings.contains(e['employee_id'].toString()))
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      _pendingCutiList.sort((a, b) => (b['created_at'] ?? '')
          .toString()
          .compareTo((a['created_at'] ?? '').toString()));

      // 4.5 Karyawan aktif yang belum check-in hari ini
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
      _tidakHadirList = tidakHadir;
      _totalTidakHadirHariIni = tidakHadir.length;

      // 5. Lembur Pending (belum di-approve/reject)
      // Dihitung per PENGAJUAN (bukan per karyawan unik), supaya satu karyawan
      // dengan beberapa pengajuan pending tetap terhitung semuanya.
      final lemburRes = await Supabase.instance.client
          .from('overtime_requests')
          .select()
          .ilike('status', 'pending');

      _totalPendingLembur = lemburRes
          .where((e) => nonAdminStrings.contains(e['employee_id'].toString()))
          .length;

      // Daftar pengajuan lembur pending untuk dialog (urut terbaru dulu)
      _pendingLemburList = lemburRes
          .where((e) => nonAdminStrings.contains(e['employee_id'].toString()))
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      _pendingLemburList.sort((a, b) => (b['created_at'] ?? '')
          .toString()
          .compareTo((a['created_at'] ?? '').toString()));

      // 6. Data Grafik Tren Kehadiran
      await _fetchChartData(_nonAdminIds);

      // 7. Ambil Data Top 10 Paling Tepat Waktu
      await _fetchTop10Data();

      // 8. Top 10 Paling Sering Terlambat
      await _fetchTopLateData();
    } catch (e) {
      debugPrint('Error fetching dashboard stats: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // Top 10 dihitung di database (RPC get_top_attendance) supaya tidak kena
  // batas 1000 baris per request milik Supabase.
  Future<List<Map<String, dynamic>>> _rpcTopAttendance(
      DateTime month, String mode) async {
    final res = await Supabase.instance.client.rpc(
      'get_top_attendance',
      params: {
        'p_year': month.year,
        'p_month': month.month,
        'p_mode': mode, // 'ontime' atau 'late'
        'p_top': 10,
        'p_tz': 'Asia/Jakarta',
      },
    );
    return List<Map<String, dynamic>>.from(res as List);
  }

  Future<void> _fetchTop10Data() async {
    setState(() => _isLoadingTop10 = true);
    try {
      final firstDay =
          DateTime(_top10CurrentDate.year, _top10CurrentDate.month, 1);
      _topEmployeesPeriod =
          '${_namaBulanTop[firstDay.month - 1]} ${firstDay.year}';

      final rows = await _rpcTopAttendance(firstDay, 'ontime');
      _topEmployees = rows
          .map<Map<String, dynamic>>((r) => {
                'name': r['full_name'] ?? 'Karyawan',
                'photo': r['photo_url'],
                'count': '${r['jumlah']} Tepat Waktu'
              })
          .toList();
    } catch (e) {
      debugPrint('Error fetching top 10 stats: $e');
    } finally {
      if (mounted) setState(() => _isLoadingTop10 = false);
    }
  }

  static const List<String> _namaBulanTop = [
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

  Future<void> _fetchTopLateData() async {
    setState(() => _isLoadingTopLate = true);
    try {
      final firstDay =
          DateTime(_topLateCurrentDate.year, _topLateCurrentDate.month, 1);
      _topLatePeriod = '${_namaBulanTop[firstDay.month - 1]} ${firstDay.year}';

      final rows = await _rpcTopAttendance(firstDay, 'late');
      _topLateEmployees = rows
          .map<Map<String, dynamic>>((r) => {
                'name': r['full_name'] ?? 'Karyawan',
                'photo': r['photo_url'],
                'count': '${r['jumlah']}x Terlambat'
              })
          .toList();
    } catch (e) {
      debugPrint('Error fetching top late stats: $e');
    } finally {
      if (mounted) setState(() => _isLoadingTopLate = false);
    }
  }

  // Rentang Hari Ditentukan 12 Hari
  static const int _chartDaysRange = 15;

  // Data grafik dihitung di database (RPC get_attendance_trend) supaya tidak
  // kena batas 1000 baris per request milik Supabase.
  Future<void> _fetchChartData(List<dynamic> validIds) async {
    final res = await Supabase.instance.client.rpc(
      'get_attendance_trend',
      params: {'p_days': _chartDaysRange, 'p_tz': 'Asia/Jakarta'},
    );

    // Format Bulan Bahasa Indonesia
    const List<String> bulanIndoSingkat = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'Mei',
      'Jun',
      'Jul',
      'Agt',
      'Sep',
      'Okt',
      'Nov',
      'Des'
    ];

    List<Map<String, dynamic>> tempDotData = [];

    for (final r in (res as List)) {
      final String dateStr = r['day'].toString().substring(0, 10);
      final dateObj = DateTime.parse(dateStr);

      final double countTepat = (r['tepat_waktu'] as num).toDouble();
      final double countTelat = (r['terlambat'] as num).toDouble();
      final double countTotalHadir = countTepat + countTelat;

      bool isWeekend = dateObj.weekday == DateTime.saturday ||
          dateObj.weekday == DateTime.sunday;
      bool isHoliday = _holidaysMap.containsKey(dateStr);

      double countAbsen = 0;
      if (!isWeekend && !isHoliday) {
        countAbsen = (_totalKaryawan - countTotalHadir).toDouble();
        if (countAbsen < 0) countAbsen = 0;
      }

      String tgl = dateObj.day.toString().padLeft(2, '0');
      String bln = bulanIndoSingkat[dateObj.month - 1];

      tempDotData.add({
        'dateLabel': '$tgl $bln',
        'absen': countAbsen,
        'telat': countTelat,
        'tepat': countTepat,
        'hadir': countTotalHadir,
        'total': _totalKaryawan.toDouble(),
      });
    }

    _dotChartData = tempDotData;
  }

  bool _isPublicHoliday(DateTime day) {
    String dateKey = DateFormat('yyyy-MM-dd').format(day);
    return _holidaysMap.containsKey(dateKey);
  }

  String? _getHolidayDescription(DateTime day) {
    String dateKey = DateFormat('yyyy-MM-dd').format(day);
    return _holidaysMap[dateKey];
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24.0),
      child: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Dashboard Overview',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: const Color(0xFF1E293B),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Ringkasan data operasional HR Tetra.',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            color: Colors.grey[600],
                          ),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.refresh),
                      onPressed: _fetchDashboardData,
                      tooltip: 'Refresh Data',
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: BorderSide(color: Colors.grey[200]!),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),

                // Grid Kartu Statistik Utama
                LayoutBuilder(
                  builder: (context, constraints) {
                    double width = (constraints.maxWidth - 36) / 4;
                    if (constraints.maxWidth < 800) {
                      width = (constraints.maxWidth - 12) / 2;
                    }
                    if (constraints.maxWidth < 500) {
                      width = constraints.maxWidth;
                    }

                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        _buildStatCard(
                            'Total Karyawan',
                            _totalKaryawan.toString(),
                            'L: $_totalLakiLaki | P: $_totalPerempuan',
                            Icons.people_outline,
                            Colors.blue,
                            width),
                        _buildStatCard(
                            'Karyawan Tetap',
                            _totalTetap.toString(),
                            'Status: Tetap',
                            Icons.verified_user_outlined,
                            Colors.indigo,
                            width),
                        _buildStatCard(
                            'Karyawan Kontrak',
                            _totalKontrak.toString(),
                            'Kontrak Akan Berakhir: $_kontrakBerakhir1Bulan',
                            Icons.assignment_ind_outlined,
                            Colors.teal,
                            width),
                        _buildStatCard(
                            'Karyawan Magang',
                            _totalMagang.toString(),
                            'Status: Magang',
                            Icons.school_outlined,
                            Colors.brown,
                            width),
                        _buildStatCard(
                            'Hadir Hari Ini',
                            _totalHadirHariIni.toString(),
                            'Tercatat Masuk Sistem',
                            Icons.how_to_reg_outlined,
                            Colors.green,
                            width),
                        _buildStatCard(
                          'Tidak Hadir Hari Ini',
                          _totalTidakHadirHariIni.toString(),
                          'Belum Check-In (klik lihat nama)',
                          Icons.person_off_outlined,
                          Colors.red,
                          width,
                          onTap: _showTidakHadirDialog,
                        ),
                        _buildStatCard(
                            'Cuti/Izin Pending',
                            _totalPendingCuti.toString(),
                            'Menunggu Approval (klik untuk lihat)',
                            Icons.pending_actions_outlined,
                            Colors.orange,
                            width,
                            onTap: _showPendingCutiDialog),
                        _buildStatCard(
                            'Lembur Pending',
                            _totalPendingLembur.toString(),
                            'Menunggu Approval (klik untuk lihat)',
                            Icons.timer_outlined,
                            Colors.purple,
                            width,
                            onTap: _showPendingLemburDialog),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 24),

                // Layout Utama
                LayoutBuilder(
                  builder: (context, constraints) {
                    bool isWide = constraints.maxWidth > 900;

                    Widget chartSection = Container(
                      width: isWide ? null : constraints.maxWidth,
                      height: 400,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.grey[200]!),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: Colors.indigo[50],
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Icon(Icons.bar_chart_rounded,
                                    color: Colors.indigo[600], size: 18),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Grafik Tren Kehadiran',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 14,
                                        color: const Color(0xFF1E293B),
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '$_chartDaysRange Hari Terakhir',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 11,
                                        color: Colors.grey[500],
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              // BAGIAN LEGEND (Bentuk Kotak)
                              Wrap(
                                spacing: 12,
                                runSpacing: 4,
                                alignment: WrapAlignment.end,
                                children: [
                                  // Ubah Tidak Hadir menjadi Ungu (0xFF8B5CF6)
                                  _buildChartLegend(
                                      const Color(0xFFEF4444), 'Tidak Hadir'),
                                  _buildChartLegend(
                                      const Color(0xFFF59E0B), 'Terlambat'),
                                  _buildChartLegend(
                                      const Color(0xFF10B981), 'Tepat Waktu'),
                                  // Ubah Total Hadir menjadi Biru (0xFF3B82F6)
                                  _buildChartLegend(
                                      const Color(0xFF3B82F6), 'Total Hadir'),
                                  _buildChartLegend(
                                      Colors.grey[300]!, 'Total Karyawan'),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),
                          Divider(height: 1, color: Colors.grey[100]),
                          const SizedBox(height: 20),
                          Expanded(child: _buildDotAttendanceChart()),
                        ],
                      ),
                    );

                    Widget calendarSection = Container(
                      width: isWide ? null : constraints.maxWidth,
                      height: 400,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.grey[200]!),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildCalendar(),
                          if (_selectedDay != null &&
                              _getHolidayDescription(_selectedDay!) != null)
                            Padding(
                              padding: const EdgeInsets.all(12.0),
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: Colors.red[50],
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: Colors.red[200]!),
                                ),
                                child: Text(
                                  'Libur: ${_getHolidayDescription(_selectedDay!)}',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.red[800],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );

                    if (isWide) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          chartSection,
                          const SizedBox(height: 16),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: _buildTopEmployeesCard()),
                              const SizedBox(width: 16),
                              Expanded(child: _buildTopLateCard()),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                  flex: 1,
                                  child: _buildExpiringContractsCard()),
                              const SizedBox(width: 16),
                              Expanded(flex: 1, child: calendarSection),
                            ],
                          ),
                        ],
                      );
                    } else {
                      return Column(
                        children: [
                          chartSection,
                          const SizedBox(height: 16),
                          _buildTopEmployeesCard(),
                          const SizedBox(height: 16),
                          _buildTopLateCard(),
                          const SizedBox(height: 16),
                          _buildExpiringContractsCard(),
                          const SizedBox(height: 16),
                          calendarSection,
                        ],
                      );
                    }
                  },
                ),
                const SizedBox(height: 40),
              ],
            ),
    );
  }

  // Helper Komponen Chart Legend dengan Bentuk Kotak
  Widget _buildChartLegend(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 11,
            color: Colors.grey[600],
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  // =========================================================
  // KOMPONEN GRAFIK KOTAK-KOTAK CUSTOM
  // =========================================================
  Widget _buildDotAttendanceChart() {
    if (_dotChartData.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10, right: 8, bottom: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: _dotChartData.map((data) {
          return Tooltip(
            message: '${data['dateLabel']}\n'
                'Tidak Hadir: ${data['absen'].toInt()}\n'
                'Terlambat: ${data['telat'].toInt()}\n'
                'Tepat Waktu: ${data['tepat'].toInt()}\n'
                'Total Hadir: ${data['hadir'].toInt()}\n'
                'Total Karyawan: ${data['total'].toInt()}',
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.blueGrey[900],
              borderRadius: BorderRadius.circular(8),
            ),
            textStyle: GoogleFonts.plusJakartaSans(
              color: Colors.white,
              fontSize: 12,
              height: 1.5,
            ),
            preferBelow: false,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      // Ubah Tidak Hadir (absen) menjadi Ungu
                      _buildSingleDotBar(data['absen'], data['total'],
                          const Color(0xFFEF4444)),
                      const SizedBox(width: 4),
                      _buildSingleDotBar(data['telat'], data['total'],
                          const Color(0xFFF59E0B)),
                      const SizedBox(width: 4),
                      _buildSingleDotBar(data['tepat'], data['total'],
                          const Color(0xFF10B981)),
                      const SizedBox(width: 4),
                      // Ubah Total Hadir (hadir) menjadi Biru
                      _buildSingleDotBar(data['hadir'], data['total'],
                          const Color(0xFF3B82F6)),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  data['dateLabel'],
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 10,
                    color: Colors.grey[500],
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  // Builder untuk satu tiang/kolom kotak
  Widget _buildSingleDotBar(double value, double total, Color activeColor) {
    int maxVerticalDots = 18;
    int actualDots = total > maxVerticalDots ? maxVerticalDots : total.toInt();
    if (actualDots <= 0) actualDots = 1;

    double scale = actualDots / (total <= 0 ? 1 : total);
    int activeDotsCount = (value * scale).round();

    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: List.generate(actualDots, (index) {
        int reverseIndex = actualDots - 1 - index;
        bool isActive = reverseIndex < activeDotsCount;
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 2.5),
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: isActive ? activeColor : Colors.grey[200],
            borderRadius: BorderRadius.circular(2),
          ),
        );
      }),
    );
  }

  Widget _buildCalendar() {
    return TableCalendar(
      firstDay: DateTime.utc(2020, 1, 1),
      lastDay: DateTime.utc(2030, 12, 31),
      focusedDay: _focusedDay,
      rowHeight: 40,
      selectedDayPredicate: (day) => isSameDay(_selectedDay, day),
      onDaySelected: (selectedDay, focusedDay) {
        setState(() {
          _selectedDay = selectedDay;
          _focusedDay = focusedDay;
        });
      },
      calendarFormat: CalendarFormat.month,
      headerStyle: HeaderStyle(
        formatButtonVisible: false,
        titleCentered: true,
        titleTextStyle: GoogleFonts.plusJakartaSans(
          fontSize: 14,
          fontWeight: FontWeight.bold,
          color: Colors.black87,
        ),
      ),
      calendarStyle: CalendarStyle(
        todayDecoration: BoxDecoration(
          color: Colors.orange[300],
          shape: BoxShape.circle,
        ),
        selectedDecoration: const BoxDecoration(
          color: Colors.blue,
          shape: BoxShape.circle,
        ),
        defaultTextStyle: GoogleFonts.plusJakartaSans(fontSize: 12),
        weekendTextStyle: GoogleFonts.plusJakartaSans(
          fontSize: 12,
          color: Colors.red,
          fontWeight: FontWeight.w600,
        ),
        outsideTextStyle: GoogleFonts.plusJakartaSans(
          fontSize: 12,
          color: Colors.grey[400],
        ),
      ),
      daysOfWeekStyle: DaysOfWeekStyle(
        weekdayStyle: GoogleFonts.plusJakartaSans(
          fontSize: 12,
          fontWeight: FontWeight.bold,
          color: Colors.black87,
        ),
        weekendStyle: GoogleFonts.plusJakartaSans(
          fontSize: 12,
          fontWeight: FontWeight.bold,
          color: Colors.red,
        ),
      ),
      calendarBuilders: CalendarBuilders(
        defaultBuilder: (context, day, focusedDay) {
          if (_isPublicHoliday(day)) {
            return Center(
              child: Text(
                '${day.day}',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Colors.red,
                ),
              ),
            );
          }
          return null;
        },
      ),
    );
  }

  // ----------------------------------------------------------------------
  // Dialog daftar pengajuan Cuti/Izin & Lembur yang masih PENDING (hanya lihat)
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
    // contoh "28 Desember 2026" / "28 & 29 Desember 2026" / "28, 29 & 30 Desember 2026"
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
        if (daftar.isNotEmpty) return _formatDaftarTanggalIzin(daftar);
      }
    }
    return '${_fmtTglPendek(row['start_date'])} s/d ${_fmtTglPendek(row['end_date'])}';
  }

  // "28 Desember 2026" / "28 & 29 Desember 2026" / "28, 29 & 30 Desember 2026".
  // Bulan hanya ditulis di tanggal terakhir tiap bulan; lintas tahun -> tahun per bulan.
  String _formatDaftarTanggalIzin(List<DateTime> dates) {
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
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 480,
          height: 420,
          child: items.isEmpty
              ? Center(
                  child: Text(
                    emptyText,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      color: Colors.grey,
                    ),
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
                        backgroundColor: color.withOpacity(0.12),
                        child: Text(
                          '${index + 1}',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11,
                            color: color,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      title: Text(
                        titleOf(row),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        '${subtitleOf(row)}\n${detailOf(row)}',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          color: Colors.grey[600],
                        ),
                      ),
                      isThreeLine: true,
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child:
                Text('Tutup', style: GoogleFonts.plusJakartaSans(fontSize: 12)),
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
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 420,
          height: 400,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                DateFormat('dd-MM-yyyy').format(DateTime.now()),
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  color: Colors.grey[600],
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _tidakHadirList.isEmpty
                    ? Center(
                        child: Text(
                          'Semua karyawan sudah check-in.',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            color: Colors.grey,
                          ),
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
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11,
                                  color: Colors.red[700],
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            title: Text(
                              emp['name'].toString(),
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              emp['jabatan'].toString(),
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11,
                                color: Colors.grey[600],
                              ),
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
                                      style: GoogleFonts.plusJakartaSans(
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
            child:
                Text('Tutup', style: GoogleFonts.plusJakartaSans(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _buildStatCard(
    String title,
    String value,
    String subtitle,
    IconData icon,
    Color color,
    double width, {
    VoidCallback? onTap,
  }) {
    final card = Container(
      width: width > 0 ? width : 200,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
        border: Border.all(color: Colors.grey.shade100),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: color, width: 5.0),
            ),
          ),
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title.toUpperCase(),
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 10,
                        color: Colors.grey[600],
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      value,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: const Color(0xFF1E293B),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        color: Colors.grey[500],
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: color.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: color, size: 20),
              ),
            ],
          ),
        ),
      ),
    );

    if (onTap == null) return card;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: card),
    );
  }

  Widget _buildTopEmployeesCard() {
    return _buildRankCard(
      title: 'Top 10 Paling Tepat Waktu',
      subtitle: 'Batas Masuk 08:30 (Toleransi s/d 08:45)',
      icon: Icons.verified_rounded,
      accent: Colors.indigo,
      employees: _topEmployees,
      period: _topEmployeesPeriod,
      currentMonth: _top10CurrentDate,
      isLoading: _isLoadingTop10,
      emptyText: 'Belum ada data kedisiplinan pada bulan ini.',
      onPrev: () {
        _top10CurrentDate =
            DateTime(_top10CurrentDate.year, _top10CurrentDate.month - 1, 1);
        _fetchTop10Data();
      },
      onNext: () {
        _top10CurrentDate =
            DateTime(_top10CurrentDate.year, _top10CurrentDate.month + 1, 1);
        _fetchTop10Data();
      },
    );
  }

  Widget _buildTopLateCard() {
    return _buildRankCard(
      title: 'Top 10 Paling Sering Terlambat',
      subtitle: 'Check-in setelah 08:45 (hari kerja)',
      icon: Icons.watch_later_rounded,
      accent: Colors.red,
      employees: _topLateEmployees,
      period: _topLatePeriod,
      currentMonth: _topLateCurrentDate,
      isLoading: _isLoadingTopLate,
      emptyText: 'Tidak ada keterlambatan pada bulan ini.',
      onPrev: () {
        _topLateCurrentDate = DateTime(
            _topLateCurrentDate.year, _topLateCurrentDate.month - 1, 1);
        _fetchTopLateData();
      },
      onNext: () {
        _topLateCurrentDate = DateTime(
            _topLateCurrentDate.year, _topLateCurrentDate.month + 1, 1);
        _fetchTopLateData();
      },
    );
  }

  Widget _buildRankCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required MaterialColor accent,
    required List<Map<String, dynamic>> employees,
    required String period,
    required DateTime currentMonth,
    required bool isLoading,
    required String emptyText,
    required VoidCallback onPrev,
    required VoidCallback onNext,
  }) {
    final DateTime now = DateTime.now();
    final bool isCurrentMonth =
        currentMonth.year == now.year && currentMonth.month == now.month;

    return Container(
      width: double.infinity,
      height: 400,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey[200]!),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Icon(icon, color: accent, size: 20),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: Colors.black87,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Row(
                children: [
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    icon: const Icon(Icons.chevron_left, size: 22),
                    onPressed: onPrev,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    period,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: accent[700],
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    icon: Icon(
                      Icons.chevron_right,
                      size: 22,
                      color: isCurrentMonth ? Colors.grey[300] : Colors.black87,
                    ),
                    onPressed: () {
                      if (isCurrentMonth) return;
                      onNext();
                    },
                  ),
                ],
              )
            ],
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11,
              color: Colors.grey[500],
            ),
          ),
          const Divider(height: 20),
          Expanded(
            child: isLoading
                ? const Center(child: CircularProgressIndicator())
                : SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (employees.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 20.0),
                            child: Center(
                              child: Text(
                                emptyText,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 12,
                                  color: Colors.grey,
                                ),
                              ),
                            ),
                          )
                        else
                          ...employees.asMap().entries.map((entry) {
                            final int index = entry.key;
                            final emp = entry.value;
                            final photoUrl = emp['photo'];

                            Color rankColor = Colors.grey[600]!;
                            if (index == 0) rankColor = Colors.amber[700]!;
                            if (index == 1) rankColor = Colors.blueGrey[400]!;
                            if (index == 2) rankColor = Colors.brown[400]!;

                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10.0),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 28,
                                    child: Text(
                                      '#${index + 1}',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                        color: rankColor,
                                      ),
                                    ),
                                  ),
                                  CircleAvatar(
                                    radius: 16,
                                    backgroundColor: accent[50],
                                    backgroundImage: (photoUrl != null &&
                                            photoUrl.toString().isNotEmpty)
                                        ? NetworkImage(photoUrl.toString())
                                        : null,
                                    child: (photoUrl == null ||
                                            photoUrl.toString().isEmpty)
                                        ? Icon(Icons.person,
                                            size: 16, color: accent)
                                        : null,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      emp['name'],
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: const Color(0xFF1E293B),
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: accent[50],
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      emp['count'],
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: accent[700],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildExpiringContractsCard() {
    return Container(
      width: double.infinity,
      height: 400,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey[200]!),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber_rounded,
                  color: Colors.amber[600], size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Kontrak yg Akan Berakhir (Kontrak & Magang)',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.black87,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Tampil 30 hari sebelum s/d 30 hari sesudah berakhir',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11,
              color: Colors.grey[500],
            ),
          ),
          const Divider(height: 20),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_expiringContracts.isEmpty)
                    Text(
                      'Tidak ada kontrak yang akan berakhir dalam 30 hari ke depan atau baru berakhir dalam 30 hari terakhir.',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        color: Colors.grey,
                      ),
                    )
                  else
                    ..._expiringContracts.map((emp) {
                      int diff = emp['diff_days'];
                      String statusText = diff < 0
                          ? 'Lewat ${diff.abs()} hari'
                          : (diff == 0 ? 'Hari ini' : '$diff hari lagi');

                      Color statusColor;
                      Color bgColor;

                      if (diff < 0) {
                        statusColor = Colors.red[700]!;
                        bgColor = Colors.red[50]!;
                      } else if (diff <= 7) {
                        statusColor = Colors.orange[800]!;
                        bgColor = Colors.orange[50]!;
                      } else {
                        statusColor = Colors.amber[800]!;
                        bgColor = Colors.amber[50]!.withOpacity(0.5);
                      }

                      String formattedDate = '-';
                      try {
                        DateTime dt =
                            DateTime.parse(emp['end_date'].toString());
                        formattedDate = DateFormat('yyyy-MM-dd').format(dt);
                      } catch (_) {}

                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: bgColor,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  Flexible(
                                    flex: 3,
                                    child: Text(
                                      emp['status'] == 'Magang'
                                          ? '${emp['name']} (Magang)'
                                          : '${emp['name']}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.black87,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Flexible(
                                    flex: 4,
                                    child: Text(
                                      'No: ${emp['contract_number']}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 11,
                                        color: Colors.grey[600],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '$statusText ($formattedDate)',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: statusColor,
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
