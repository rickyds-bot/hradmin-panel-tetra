//import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:pdf/widgets.dart' as pw;
import 'dart:typed_data';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:intl/intl.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:permission_handler/permission_handler.dart';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'dart:io';
import 'dart:ui' show ImageFilter;
import 'package:camera/camera.dart';
import 'kamera_absen_page.dart';
import 'kamera_foto_page.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'notification_services.dart';
import 'register_face_page.dart';
//import 'package:mobile_absensi/features/core/utils/app_logger.dart';
import 'package:flutter_html/flutter_html.dart' hide Marker;

// ============================================================================
// --- GAYA FORM PENGAJUAN (DISAMAKAN DENGAN PORTAL WEB) ---
// ============================================================================
InputDecoration _formDeco(String label) {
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
    border: b(Colors.grey.shade300),
    enabledBorder: b(Colors.grey.shade300),
    focusedBorder: b(Colors.blue.shade600, 1.4),
  );
}

ButtonStyle _formOutlinedStyle({
  Color? borderColor,
  double minWidth = double.infinity,
}) =>
    OutlinedButton.styleFrom(
      minimumSize: Size(minWidth, 46),
      textStyle: const TextStyle(fontSize: 13),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      side: borderColor != null ? BorderSide(color: borderColor) : null,
    );

Widget _formTitle(String text, IconData icon) => Row(
      children: [
        Icon(icon, size: 18, color: Colors.blue.shade800),
        const SizedBox(width: 8),
        Text(text,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
      ],
    );

// ============================================================================
// --- 1. CLASS UTAMA (KARYAWAN PAGE DENGAN GOJEK STYLE BOTTOM NAV) ---
// ============================================================================
// Tinggi menu bawah (floating) & ruang kosong yang perlu disisakan di bawah
// konten scroll agar baris terakhir tidak tertutup menu.
const double _kTinggiMenuBawah = 58;

double _ruangMenuBawah(BuildContext context) {
  final inset = MediaQuery.of(context).viewPadding.bottom;
  // bar + margin bawah (min 8 / inset sistem) + padding 4 + jarak aman 16
  return _kTinggiMenuBawah + 4 + (inset > 8 ? inset : 8) + 16;
}

class KaryawanPage extends StatefulWidget {
  @override
  _KaryawanPageState createState() => _KaryawanPageState();
}

class _KaryawanPageState extends State<KaryawanPage>
    with WidgetsBindingObserver {
  Map<String, dynamic>? userData;
  bool isLoading = true;
  int _currentMenuIndex = 0;

  bool _skipMorningNotif = false;
  bool _skipEveningNotif = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    initializeDateFormatting('id_ID', null);
    _initProcess();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);

    if (state == AppLifecycleState.resumed &&
        userData != null &&
        userData!['id'] != null) {
      NotificationService().recheckExactAlarmPermissionAndReschedule(
        skipMorning: _skipMorningNotif,
        skipEvening: _skipEveningNotif,
      );
    }
  }

  Future<void> _initProcess() async {
    await _fetchUserData();

    if (userData != null && userData!['id'] != null) {
      try {
        final notifService = NotificationService();
        await notifService.initialize();

        final nowLocal = DateTime.now();
        final startToday =
            DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
        final startTomorrow = startToday.add(const Duration(days: 1));
        final absensiToday = await Supabase.instance.client
            .from('attendance')
            .select('status, created_at')
            .eq('employee_id', userData!['id'])
            .gte('created_at', startToday.toUtc().toIso8601String())
            .lt('created_at', startTomorrow.toUtc().toIso8601String())
            .order('created_at', ascending: true);

        bool hasCheckIn = absensiToday
            .any((e) => e['status'].toString().toLowerCase() == 'check-in');
        // Pengingat sore dilewati hanya jika record terakhir hari ini adalah
        // check-out (check-out lewat tengah malam tidak ikut dihitung).
        bool hasCheckOut = absensiToday.isNotEmpty &&
            absensiToday.last['status'].toString().toLowerCase() == 'check-out';

        // Simpan supaya bisa dipakai ulang di didChangeAppLifecycleState.
        _skipMorningNotif = hasCheckIn;
        _skipEveningNotif = hasCheckOut;

        await notifService.setupAbsensiNotifications(
          skipMorning: hasCheckIn,
          skipEvening: hasCheckOut,
        );
        await notifService.setupFCMToken(userData!['id']);
      } catch (e) {
        debugPrint("Peringatan: Gagal setup Notifikasi: $e");
      }
    }

    if (mounted) setState(() => isLoading = false);
  }

  Future<void> _fetchUserData() async {
    final currentUser = Supabase.instance.client.auth.currentUser;
    if (currentUser == null) return;

    try {
      // 1. Ambil data karyawan utama terlebih dahulu
      final response = await Supabase.instance.client
          .from('employees')
          .select('*')
          .eq('email', currentUser.email!)
          .single();

      // 2. Wajib: Buat salinan (copy) dari response agar bisa ditambahkan data baru
      final Map<String, dynamic> data = Map<String, dynamic>.from(response);

      // 3. Tarik data relasi secara BERSAMAAN (Paralel) menggunakan Future.wait
      // Ini jauh lebih cepat daripada menunggu satu-satu (sekuensial)
      final results = await Future.wait([
        Supabase.instance.client
            .from('departments')
            .select('name')
            .eq('id', data['department_id'] ?? 0)
            .maybeSingle(),
        Supabase.instance.client
            .from('positions')
            .select('name')
            .eq('id', data['position_id'] ?? 0)
            .maybeSingle(),
        Supabase.instance.client
            .from('locations')
            .select('name')
            .eq('id', data['location_id'] ?? 0)
            .maybeSingle(),
      ]);

      // 4. Masukkan hasil tarikan paralel ke dalam map
      data['dept_name'] = results[0]?['name'] ?? '-';
      data['pos_name'] = results[1]?['name'] ?? '-';
      data['loc_name'] = results[2]?['name'] ?? '-';

      if (mounted) {
        setState(() {
          userData = data;
        });
      }
    } catch (e) {
      debugPrint("Error fetching data: $e");
    }
  }

  // =========================================================================
  // --- WIDGET CUSTOM BOTTOM NAV BAR (FLOATING GLASS / TRANSPARENT) ---
  // =========================================================================
  Widget _buildGlassBottomNav(
      List<Map<String, dynamic>> items, int currentIndex) {
    const double barHeight = _kTinggiMenuBawah;
    const double radius = 34;
    const double tebalTepi = 1.5;
    final int count = items.length;
    final Color activeColor = Colors.blue.shade900;
    final Color inactiveColor = const Color(0xFF5F6368);

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        child: DecoratedBox(
          // Bayangan di luar ClipRRect agar tidak terpotong
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.16),
                blurRadius: 30,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: BackdropFilter(
              // Blur ringan (isi di belakang masih terbaca) + saturasi warna naik
              filter: ImageFilter.compose(
                outer: const ColorFilter.matrix(<double>[
                  1.30, -0.15, -0.02, 0, 0, //
                  -0.05, 1.20, -0.02, 0, 0, //
                  -0.05, -0.15, 1.35, 0, 0, //
                  0, 0, 0, 1, 0,
                ]),
                inner: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
              ),
              child: Container(
                height: barHeight,
                padding: const EdgeInsets.all(tebalTepi),
                // Tepi kaca: kilau terang di kiri-atas & kanan-bawah
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.white.withValues(alpha: 1.0),
                      Colors.white.withValues(alpha: 0.28),
                      Colors.white.withValues(alpha: 0.28),
                      Colors.white.withValues(alpha: 0.85),
                    ],
                    stops: const [0.0, 0.30, 0.70, 1.0],
                  ),
                ),
                child: Container(
                  // Isi kaca hampir bening, tebal tepi dibuat lewat border dalam
                  foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(radius - tebalTepi),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.22),
                      width: 3,
                    ),
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(radius - tebalTepi),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.white.withValues(alpha: 0.34),
                        Colors.white.withValues(alpha: 0.10),
                      ],
                    ),
                  ),
                  child: Stack(
                    children: [
                      // --- INDIKATOR TAB AKTIF (lensa kaca) ---
                      AnimatedAlign(
                        duration: const Duration(milliseconds: 320),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment(
                          count <= 1
                              ? 0
                              : -1 + (2 * currentIndex / (count - 1)),
                          0,
                        ),
                        child: FractionallySizedBox(
                          widthFactor: 1 / count,
                          heightFactor: 1,
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(radius - 6),
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    const Color(0xFFE6EEF9)
                                        .withValues(alpha: 0.80),
                                    const Color(0xFFCBD8EA)
                                        .withValues(alpha: 0.55),
                                  ],
                                ),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.95),
                                  width: 0.5,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.10),
                                    blurRadius: 12,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      // --- ITEM TAB ---
                      Row(
                        children: List.generate(count, (index) {
                          final bool isSelected = index == currentIndex;
                          final item = items[index];
                          return Expanded(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(radius),
                              splashColor: Colors.transparent,
                              highlightColor: Colors.transparent,
                              onTap: () =>
                                  setState(() => _currentMenuIndex = index),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    item['icon'],
                                    size: 24,
                                    color: isSelected
                                        ? activeColor
                                        : inactiveColor,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    item['label'],
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: isSelected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: isSelected
                                          ? activeColor
                                          : inactiveColor,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (userData == null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.error_outline, size: 80, color: Colors.red),
                const SizedBox(height: 20),
                const Text(
                  "Gagal Memuat Profil Karyawan",
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                const Text(
                  "Akun Anda belum terdaftar di data karyawan atau telah dihapus.",
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey),
                ),
                const SizedBox(height: 30),
                ElevatedButton.icon(
                  icon: const Icon(Icons.logout),
                  label: const Text("Logout / Reset Sesi"),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () async {
                    await Supabase.instance.client.auth.signOut();
                    if (!mounted) return;
                    Navigator.pushReplacementNamed(context, '/login');
                  },
                ),
              ],
            ),
          ),
        ),
      );
    }

    final String userRole =
        (userData!['pos_name'] ?? '').toString().toLowerCase();
    final bool isApprover = (userRole.contains('supervisor') ||
        userRole.contains('manager') ||
        userRole.contains('admin'));

    final List<Widget> activePages = [];
    final List<Map<String, dynamic>> activeNavItems = [];
    final List<String> activeTitles = [];

    activePages.add(AbsensiKaryawanTab(userData: userData!));
    activeNavItems.add({
      'icon': Icons.dashboard_rounded,
      'label': "Beranda",
    });
    activeTitles.add("HRIS Tetra");

    activePages.add(CutiKaryawanTab(userData: userData!));
    activeNavItems.add({
      'icon': Icons.calendar_month_rounded,
      'label': "Cuti/Izin",
    });
    activeTitles.add("Pengajuan Cuti/Izin");

    if (isApprover) {
      activePages.add(
        ManagerApprovalTab(
          managerId: userData!['id'],
          departmentId: userData!['department_id'],
          managerRole: userRole,
        ),
      );
      activeNavItems.add({
        'icon': Icons.fact_check_rounded,
        'label': "Approval",
      });
      activeTitles.add("Approval");
    } else {
      activePages.add(LemburKaryawanTab(userData: userData!));
      activeNavItems.add({
        'icon': Icons.more_time_rounded,
        'label': "Lembur",
      });
      activeTitles.add("Pengajuan Lembur");
    }

    activePages.add(
      ProfilKaryawanTab(
        userData: userData!,
        onProfileUpdated: () => _fetchUserData(),
      ),
    );
    activeNavItems.add({
      'icon': Icons.person_rounded,
      'label': "Profile",
    });
    activeTitles.add("Profil Karyawan");

    int safeIndex = _currentMenuIndex;
    if (safeIndex >= activePages.length) {
      safeIndex = activePages.length - 1;
    }

    return Scaffold(
      backgroundColor: Colors.grey.shade100,
      extendBody: true, // konten tampil di belakang bar transparan
      // --- UPDATE: Menghilangkan AppBar untuk Beranda DAN Profil ---
      appBar: (safeIndex == 0 || safeIndex == activePages.length - 1)
          ? null
          : AppBar(
              title: Text(
                activeTitles[safeIndex],
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1,
                  fontSize: 16,
                ),
              ),
              elevation: 0,
              backgroundColor: Colors.blue.shade900,
              foregroundColor: Colors.white,
            ),
      body: activePages[safeIndex],
      bottomNavigationBar: _buildGlassBottomNav(activeNavItems, safeIndex),
    );
  }
}

// ============================================================================
// --- 2. TAB BERANDA / ABSENSI ---
// ============================================================================
class AbsensiKaryawanTab extends StatefulWidget {
  final Map<String, dynamic> userData;
  AbsensiKaryawanTab({required this.userData});

  @override
  _AbsensiKaryawanTabState createState() => _AbsensiKaryawanTabState();
}

class _AbsensiKaryawanTabState extends State<AbsensiKaryawanTab> {
  String? userUuid;
  int get userId => widget.userData['id'] ?? 0;
  bool _isLoading = false;
  String _timeString = "";
  late Timer _timer;

  GoogleMapController? _mapController;
  Position? _currentPosition;
  final Set<Marker> _markers = {};
  bool _isLoadingMap = true;

  // --- PERUBAHAN: Menambahkan variabel tipe peta (Default: Satellite) ---
  MapType _currentMapType = MapType.normal;

  late Future<List<Map<String, dynamic>>> _historyFuture;

  @override
  void initState() {
    super.initState();
    userUuid = Supabase.instance.client.auth.currentUser?.id;
    _timeString = DateFormat('HH:mm:ss').format(DateTime.now());
    _timer = Timer.periodic(
      const Duration(seconds: 1),
      (Timer t) => _updateTime(),
    );
    _getCurrentLocation();
    _checkNewAnnouncements();
    _refreshHistory();
  }

  void _refreshHistory() {
    _historyFuture = Supabase.instance.client
        .from('attendance')
        .select()
        .eq('employee_id', userId)
        .order('created_at', ascending: false)
        .limit(30);

    if (mounted) setState(() {});
  }

  void _updateTime() {
    if (mounted)
      setState(
        () => _timeString = DateFormat('HH:mm:ss').format(DateTime.now()),
      );
  }

  Future<void> _checkNewAnnouncements() async {
    try {
      final data = await Supabase.instance.client
          .from('announcements')
          .select('id')
          .eq('is_active', true)
          .order('created_at', ascending: false)
          .limit(1);

      if (mounted && data.isNotEmpty) {
        int latestId = data[0]['id'];
        SharedPreferences prefs = await SharedPreferences.getInstance();
        int? lastSeenId = prefs.getInt('last_seen_announcement_id');

        if (lastSeenId != latestId) {
          setState(() {
            _hasNewInfo = true;
          });
        } else {
          setState(() {
            _hasNewInfo = false;
          });
        }
      }
    } catch (e) {
      debugPrint("Gagal cek pengumuman: $e");
    }
  }

  Future<void> _animateCameraTo(Position pos) async {
    if (_mapController == null) return;
    try {
      await _mapController!.animateCamera(
        CameraUpdate.newLatLng(LatLng(pos.latitude, pos.longitude)),
      );
    } catch (e) {
      debugPrint("Gagal animasi kamera map: $e");
    }
  }

  Future<void> _getCurrentLocation() async {
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) throw 'GPS tidak aktif.';

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      Position? lastPosition = await Geolocator.getLastKnownPosition();
      if (lastPosition != null && mounted) {
        setState(() {
          _currentPosition = lastPosition;
          _markers.add(
            Marker(
              markerId: const MarkerId('me'),
              position: LatLng(lastPosition.latitude, lastPosition.longitude),
            ),
          );
          _isLoadingMap = false;
        });
        _animateCameraTo(lastPosition);
      }

      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.medium,
      ).timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          if (lastPosition != null) return lastPosition;
          throw 'Waktu tunggu GPS habis. Coba lagi di area dengan sinyal lebih baik.';
        },
      );

      if (mounted) {
        setState(() {
          _currentPosition = position;
          _markers.clear();
          _markers.add(
            Marker(
              markerId: const MarkerId('me'),
              position: LatLng(position.latitude, position.longitude),
            ),
          );
          _isLoadingMap = false;
        });
        _animateCameraTo(position);
      }
    } catch (e) {
      debugPrint("Gagal ambil lokasi: $e");
      if (mounted) setState(() => _isLoadingMap = false);
    }
  }

  // Batas maksimal 1 sesi kerja (check-in -> check-out)
  static const Duration _maxSessionDuration = Duration(hours: 20);

  // Apakah sudah ada absen [tipe] pada tanggal kalender hari ini (waktu lokal)
  Future<bool> _hasPunchToday(String tipe) async {
    final rows = await Supabase.instance.client
        .from('attendance')
        .select('created_at')
        .eq('employee_id', userId)
        .ilike('status', tipe)
        .order('created_at', ascending: false)
        .limit(5);

    final now = DateTime.now();
    for (var row in rows) {
      if (row['created_at'] == null) continue;
      final t = DateTime.parse(row['created_at'].toString()).toLocal();
      if (t.year == now.year && t.month == now.month && t.day == now.day) {
        return true;
      }
    }
    return false;
  }

  // Validasi urutan absen berdasarkan record TERAKHIR (sesi), bukan tanggal.
  Future<void> _validateAbsenRule(String tipe) async {
    final last = await Supabase.instance.client
        .from('attendance')
        .select('status, created_at')
        .eq('employee_id', userId)
        .order('created_at', ascending: false)
        .limit(1)
        .maybeSingle();

    bool sessionOpen = false;
    DateTime? lastAt;
    if (last != null && last['created_at'] != null) {
      lastAt = DateTime.parse(last['created_at'].toString()).toLocal();
      final bool lastIsIn =
          !last['status'].toString().toLowerCase().contains('out');
      sessionOpen =
          lastIsIn && DateTime.now().difference(lastAt) <= _maxSessionDuration;
    }

    if (tipe == 'check-in') {
      if (sessionOpen) {
        throw 'Anda masih tercatat Check-In sejak ${DateFormat('dd-MM-yyyy HH:mm').format(lastAt!)}. Silakan Check-Out terlebih dahulu.';
      }
      if (await _hasPunchToday('check-in')) {
        throw 'Anda sudah melakukan CHECK-IN hari ini. Absen hanya dapat dilakukan 1 kali sehari.';
      }
    } else {
      // Check-out: boleh jika ada sesi yang masih terbuka (termasuk lewat
      // tengah malam). Tanpa sesi terbuka, tetap 1x per hari seperti sebelumnya.
      if (!sessionOpen && await _hasPunchToday('check-out')) {
        throw 'Anda sudah melakukan CHECK-OUT hari ini. Absen hanya dapat dilakukan 1 kali sehari.';
      }
    }
  }

  Future<void> _absen(BuildContext context, String tipe) async {
    setState(() => _isLoading = true);
    try {
      // Aturan absen berbasis sesi (check-in -> check-out), bukan tanggal kalender,
      // supaya check-out lewat tengah malam tidak mengunci check-out hari berikutnya.
      await _validateAbsenRule(tipe);

      Position currentPos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      ).timeout(
        const Duration(seconds: 15),
        onTimeout: () =>
            throw 'Gagal mendapatkan lokasi GPS. Pastikan GPS aktif dan sinyal cukup, lalu coba lagi.',
      );

      final empData = await Supabase.instance.client
          .from('employees')
          .select(
              'location_id, face_embedding, is_face_registered, is_free_location, attendance_mode')
          .eq('id', userId)
          .single();

      final bool isFreeLocation = empData['is_free_location'] == true;

      // Mode verifikasi absen (diatur admin): 'face' (default), 'photo_gps', 'gps_only'
      final String mode = (empData['attendance_mode'] ?? 'face').toString();
      final bool needCamera = mode != 'gps_only';
      final bool needFace = mode == 'face';

      if (needCamera) {
        final cameraStatus = await Permission.camera.request();
        if (!cameraStatus.isGranted) {
          throw 'Izin kamera diperlukan untuk absensi.';
        }
      }

      List<double> registeredFace = [];
      if (needFace) {
        if (empData['is_face_registered'] != true ||
            empData['face_embedding'] == null) {
          throw 'Anda belum mendaftarkan wajah. Silakan ke menu Profil untuk mendaftar.';
        }
        try {
          final decoded = jsonDecode(empData['face_embedding'].toString());
          registeredFace = List<double>.from(decoded);
        } catch (e) {
          throw 'Data wajah korup. Silakan update data wajah di menu Profil.';
        }
      }

      if (!isFreeLocation) {
        // Multi lokasi: karyawan boleh absen di SALAH SATU lokasi yang sudah
        // ditentukan di Web Dashboard (menu Lokasi), selama masuk radiusnya.
        final locList = await Supabase.instance.client
            .from('locations')
            .select('name, latitude, longitude, radius_meter');

        if (locList.isEmpty) {
          throw 'Lokasi absen belum diatur. Hubungi admin.';
        }

        bool inRange = false;
        double nearestDistance = double.infinity;
        String nearestName = '-';

        for (final loc in locList) {
          final double? lat = double.tryParse(loc['latitude'].toString());
          final double? lng = double.tryParse(loc['longitude'].toString());
          if (lat == null || lng == null) continue;

          final double radius =
              double.tryParse(loc['radius_meter']?.toString() ?? '') ?? 50;

          final double distance = Geolocator.distanceBetween(
            currentPos.latitude,
            currentPos.longitude,
            lat,
            lng,
          );

          if (distance <= radius) {
            inRange = true;
            break;
          }
          if (distance < nearestDistance) {
            nearestDistance = distance;
            nearestName = (loc['name'] ?? '-').toString();
          }
        }

        if (!inRange) {
          if (nearestDistance.isInfinite) {
            throw 'Data koordinat lokasi tidak valid. Hubungi admin.';
          }
          throw 'Anda di luar radius. Lokasi terdekat: "$nearestName" (${nearestDistance.toStringAsFixed(0)}m).';
        }
      }

      String? photoUrl;
      String? photoPath;

      if (needCamera) {
        final cameras = await availableCameras();
        final frontCamera = cameras.firstWhere(
          (cam) => cam.lensDirection == CameraLensDirection.front,
          orElse: () => cameras.first,
        );

        photoPath = await Navigator.push<String>(
          context,
          MaterialPageRoute(
            builder: (context) => needFace
                ? KameraAbsenPage(
                    camera: frontCamera,
                    registeredEmbedding: registeredFace,
                  )
                : KameraFotoPage(camera: frontCamera),
          ),
        );

        if (photoPath == null) return;

        final file = File(photoPath);
        final fileName =
            '${userId}_${DateTime.now().millisecondsSinceEpoch}.jpg';

        final compressedFile = await FlutterImageCompress.compressWithFile(
          file.absolute.path,
          minWidth: 800,
          minHeight: 800,
          quality: 40,
        );
        if (compressedFile == null) {
          throw 'Gagal memproses foto. Silakan coba lagi.';
        }

        await Supabase.instance.client.storage
            .from('attendance_photos')
            .uploadBinary(fileName, compressedFile);

        photoUrl = Supabase.instance.client.storage
            .from('attendance_photos')
            .getPublicUrl(fileName);

        await file.delete();
      }

      await Supabase.instance.client.from('attendance').insert({
        'employee_id': userId,
        'status': tipe,
        'photo_url': photoUrl, // null untuk mode gps_only
        'latitude': currentPos.latitude,
        'longitude': currentPos.longitude,
      });

      _refreshHistory();

      try {
        if (tipe == 'check-in') {
          await NotificationService().onCheckIn();
        } else if (tipe == 'check-out') {
          await NotificationService().onCheckOut();
        }
      } catch (e) {
        debugPrint("Info: Gagal menjalankan notifikasi lokal: $e");
      }

      if (!mounted) return;
      final String successMsg = mode == 'face'
          ? "Berhasil absen dengan verifikasi wajah!"
          : mode == 'photo_gps'
              ? "Berhasil absen dengan foto & lokasi!"
              : "Berhasil absen dengan lokasi GPS!";
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(successMsg), backgroundColor: Colors.green),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString()), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _timer.cancel();
    _mapController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Container(
          height: 420,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.blue.shade900,
                Colors.blue.shade400,
                Colors.grey.shade100,
              ],
              stops: const [0.0, 0.45, 1.0],
            ),
          ),
        ),
        Column(
          children: [
            _buildHeader(),
            _buildQuickMetrics(),
            _buildMapSection(),
            _buildActionButtons(),
            _buildHistoryList(),
          ],
        ),
      ],
    );
  }

  String _dapatkanSapaan() {
    final int jam = DateTime.now().hour;
    if (jam >= 4 && jam < 11) {
      return "Selamat Pagi,";
    } else if (jam >= 11 && jam < 15) {
      return "Selamat Siang,";
    } else if (jam >= 15 && jam < 18) {
      return "Selamat Sore,";
    } else {
      return "Selamat Malam,";
    }
  }

  bool _hasNewInfo = false;

  Widget _buildHeader() => Container(
        padding: EdgeInsets.fromLTRB(
          20,
          MediaQuery.of(context).padding.top + 15,
          20,
          25,
        ),
        child: Row(
          children: [
            CircleAvatar(
              key: ValueKey(widget.userData['photo_url']),
              radius: 32,
              backgroundColor: Colors.white24,
              backgroundImage: widget.userData['photo_url'] != null
                  ? NetworkImage(widget.userData['photo_url'])
                  : null,
              child: widget.userData['photo_url'] == null
                  ? const Icon(Icons.person, size: 32, color: Colors.white)
                  : null,
            ),
            const SizedBox(width: 15),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _dapatkanSapaan(),
                  style: const TextStyle(color: Colors.white70, fontSize: 15),
                ),
                const SizedBox(height: 2),
                Text(
                  widget.userData['full_name'] ?? 'User',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                  ),
                ),
              ],
            ),
            const Spacer(),
            Stack(
              alignment: Alignment.center,
              children: [
                IconButton(
                  icon: const Icon(
                    Icons.notifications_none_rounded,
                    color: Colors.white,
                    size: 28,
                  ),
                  onPressed: () async {
                    setState(() => _hasNewInfo = false);
                    try {
                      final data = await Supabase.instance.client
                          .from('announcements')
                          .select('id')
                          .eq('is_active', true)
                          .order('created_at', ascending: false)
                          .limit(1);

                      if (data.isNotEmpty) {
                        SharedPreferences prefs =
                            await SharedPreferences.getInstance();
                        await prefs.setInt(
                          'last_seen_announcement_id',
                          data[0]['id'],
                        );
                      }
                    } catch (e) {
                      debugPrint("Gagal simpan status baca: $e");
                    }

                    if (!mounted) return;

                    Navigator.push(
                      context,
                      PageRouteBuilder(
                        pageBuilder: (context, animation, secondaryAnimation) =>
                            const PengumumanPage(),
                        transitionsBuilder:
                            (context, animation, secondaryAnimation, child) {
                          const begin = Offset(1.0, 0.0);
                          const end = Offset.zero;
                          const curve = Curves.easeInOut;
                          var tween = Tween(begin: begin, end: end)
                              .chain(CurveTween(curve: curve));
                          return SlideTransition(
                            position: animation.drive(tween),
                            child: child,
                          );
                        },
                      ),
                    ).then((_) {
                      _checkNewAnnouncements();
                    });
                  },
                ),
                if (_hasNewInfo)
                  Positioned(
                    right: 10,
                    top: 10,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: Colors.red,
                        shape: BoxShape.circle,
                        border:
                            Border.all(color: Colors.blue.shade900, width: 1.5),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      );

  // Label status di beranda: "Aktif - Tetap" / "Aktif - Kontrak"
  // (diambil dari kolom employees.employee_status)
  String _statusLabel() {
    final raw = (widget.userData['employee_status'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    if (raw.isEmpty) return 'Aktif';
    final jenis = raw[0].toUpperCase() + raw.substring(1);
    return 'Aktif - $jenis';
  }

  Widget _buildQuickMetrics() => Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            _metricCard("Status", _statusLabel(), Icons.verified, Colors.green),
            const SizedBox(width: 10),
            _metricCard(
                "Waktu", _timeString, Icons.timer, Colors.blue.shade900),
          ],
        ),
      );

  Widget _metricCard(String t, String v, IconData i, Color c) => Expanded(
        child: Card(
          elevation: 6,
          shadowColor: Colors.black.withValues(alpha: 0.3),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Row(
              children: [
                Icon(i, color: c),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t,
                          style: TextStyle(fontSize: 10, color: Colors.grey)),
                      // FittedBox: teks panjang (mis. "Aktif - Kontrak")
                      // mengecil otomatis, tidak overflow
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(v,
                            style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  // --- PERUBAHAN: Penambahan mapType dan Tombol Toggle Tampilan Peta ---
  Widget _buildMapSection() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: SizedBox(
          height: 200,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(15),
            child: _isLoadingMap
                ? const Center(child: CircularProgressIndicator())
                : Stack(
                    children: [
                      GoogleMap(
                        mapType:
                            _currentMapType, // Pengaturan jenis peta (Satellite / Normal)
                        initialCameraPosition: CameraPosition(
                          target: LatLng(
                            _currentPosition?.latitude ?? -6.2,
                            _currentPosition?.longitude ?? 106.8,
                          ),
                          zoom: 16,
                        ),
                        markers: _markers,
                        onMapCreated: (controller) {
                          _mapController = controller;
                          if (_currentPosition != null) {
                            _animateCameraTo(_currentPosition!);
                          }
                        },
                      ),
                      Positioned(
                        top: 10,
                        right: 10,
                        child: FloatingActionButton.small(
                          heroTag: "btn_map_type",
                          backgroundColor: Colors.white,
                          child: Icon(
                            _currentMapType == MapType.satellite
                                ? Icons.map
                                : Icons.satellite,
                            color: Colors.blue.shade900,
                          ),
                          onPressed: () {
                            setState(() {
                              _currentMapType =
                                  _currentMapType == MapType.satellite
                                      ? MapType.normal
                                      : MapType.satellite;
                            });
                          },
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      );

  Widget _buildActionButtons() => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Text(
                "*Check-In/Check-Out dilakukan di lokasi kerja (kecuali akun diatur bebas lokasi) & wajib verifikasi wajah.",
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.black,
                ),
                textAlign: TextAlign.center,
              ),
            ),
            _isLoading
                ? const Center(child: CircularProgressIndicator())
                : Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () => _absen(context, 'check-in'),
                          icon: const Icon(Icons.login),
                          label: const Text("Check-In"),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.green,
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () => _absen(context, 'check-out'),
                          icon: const Icon(Icons.logout),
                          label: const Text("Check-Out"),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.red,
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
          ],
        ),
      );

  Widget _buildHistoryList() {
    if (userUuid == null)
      return const Expanded(child: Center(child: CircularProgressIndicator()));
    return Expanded(
      child: FutureBuilder<List<Map<String, dynamic>>>(
        future: _historyFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting)
            return const Center(child: CircularProgressIndicator());

          if (snapshot.hasError)
            return Center(child: Text("Error: ${snapshot.error}"));

          if (!snapshot.hasData || snapshot.data!.isEmpty)
            return const Center(child: Text("Belum ada riwayat absensi"));

          return ListView.builder(
            padding: EdgeInsets.fromLTRB(16, 16, 16, _ruangMenuBawah(context)),
            itemCount: snapshot.data!.length,
            itemBuilder: (context, i) {
              final row = snapshot.data![i];
              final localTime = DateTime.parse(row['created_at']).toLocal();
              final formattedTime = DateFormat(
                'EEEE, dd-MM-yyyy, HH:mm',
                'id_ID',
              ).format(localTime);
              final isCheckIn =
                  row['status'].toString().toLowerCase() == 'check-in';

              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        row['status'].toString().toUpperCase(),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: isCheckIn
                              ? Colors.green.shade700
                              : Colors.red.shade700,
                        ),
                      ),
                      Text(
                        formattedTime,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.black87,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

// ============================================================================
// --- 3. TAB PENGAJUAN CUTI / IZIN KARYAWAN ---
// ============================================================================
// Hitung jumlah hari cuti yang mengurangi saldo: hanya hari kerja (Senin-Jumat)
// dan bukan hari libur nasional (tabel hari_libur). Sabtu, Minggu, dan tanggal
// merah tidak mengurangi saldo.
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

// Ambil daftar tanggal hari libur nasional (yyyy-MM-dd) pada rentang tertentu.
Future<Set<String>> _ambilHariLibur(DateTime start, DateTime end) async {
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

// Hitung saldo cuti dari DAFTAR tanggal yang dipilih satu per satu.
// Hanya tanggal yang jatuh di hari kerja (Senin-Jumat) dan bukan tanggal merah
// yang mengurangi saldo. Tanggal di antara pilihan TIDAK ikut dihitung.
Future<int> _hitungHariCutiDariDaftar(List<DateTime> dates) async {
  if (dates.isEmpty) return 0;
  final sorted = [...dates]..sort();
  final libur = await _ambilHariLibur(sorted.first, sorted.last);
  final unik = <String>{};
  for (final d in sorted) {
    final key = DateFormat('yyyy-MM-dd').format(d);
    final akhirPekan =
        d.weekday == DateTime.saturday || d.weekday == DateTime.sunday;
    if (!akhirPekan && !libur.contains(key)) unik.add(key);
  }
  return unik.length;
}

// Baca tanggal cuti dari satu baris leave_requests.
// Jika kolom leave_dates ada & terisi -> pakai daftar itu (pilih per tanggal).
// Jika kosong (data lama) -> kembali ke rentang start_date s/d end_date.
List<DateTime> _tanggalCutiDariRow(Map<String, dynamic> row) {
  final raw = row['leave_dates'];
  if (raw is List && raw.isNotEmpty) {
    final out = <DateTime>[];
    for (final e in raw) {
      final t = e?.toString() ?? '';
      if (t.length >= 10) {
        final d = DateTime.tryParse(t.substring(0, 10));
        if (d != null) out.add(DateTime(d.year, d.month, d.day));
      }
    }
    if (out.isNotEmpty) {
      out.sort();
      return out;
    }
  }
  final s = DateTime.tryParse(row['start_date']?.toString() ?? '');
  final e = DateTime.tryParse(row['end_date']?.toString() ?? '');
  if (s == null || e == null) return [];
  final out = <DateTime>[];
  DateTime cur = DateTime(s.year, s.month, s.day);
  final last = DateTime(e.year, e.month, e.day);
  while (!cur.isAfter(last)) {
    out.add(cur);
    cur = DateTime(cur.year, cur.month, cur.day + 1);
  }
  return out;
}

// Format tampilan: "31 Desember & 4 Januari 2027" / "31 Des, 4 Jan & 5 Jan".
// Tahun hanya ditulis sekali di akhir bila semua tanggal satu tahun, dan
// ditulis per tanggal bila lintas tahun.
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

// Jenis yang catatan tanggalnya memakai format "N hari <tanggal>" (tanpa "s/d").
bool _pakaiFormatJumlahHari(String? jenis) {
  return jenis == 'Izin Pribadi' ||
      jenis == 'Izin Sakit' ||
      jenis == 'Dinas Luar' ||
      jenis == 'Cuti Khusus (Menikah, Kedukaan & Lahiran)';
}

// Format rentang berurutan: "1 hari 28 Desember 2026",
// "2 hari 28 & 29 Desember 2026", "3 hari 28, 29 & 30 Desember 2026".
String _formatRentangJumlahHari(DateTime start, DateTime end,
    {bool denganJumlah = true}) {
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

// Teks tanggal untuk riwayat pengajuan (karyawan & approval).
String _teksTanggalPengajuan(
    Map<String, dynamic> row, String Function(String?) formatTanggal) {
  final jenis = row['leave_type']?.toString();
  if (jenis == 'Cuti Tahunan' &&
      row['leave_dates'] is List &&
      (row['leave_dates'] as List).isNotEmpty) {
    return _formatDaftarTanggalCuti(_tanggalCutiDariRow(row));
  }
  if (_pakaiFormatJumlahHari(jenis)) {
    final st = DateTime.tryParse(row['start_date']?.toString() ?? '');
    final en = DateTime.tryParse(row['end_date']?.toString() ?? '');
    if (st != null && en != null) {
      return _formatRentangJumlahHari(st, en, denganJumlah: false);
    }
  }
  return "${formatTanggal(row['start_date']?.toString())} s/d ${formatTanggal(row['end_date']?.toString())}";
}

// Mode popup kalender cuti (layout sama untuk semua jenis cuti):
//  banyak  : Cuti Tahunan   -> pilih tanggal satu per satu (Sabtu/Minggu/tgl merah dikunci)
//  satu    : Cuti Melahirkan -> pilih tanggal mulai, tanggal selesai otomatis 3 bulan
//  rentang : Cuti Khusus     -> ketuk tanggal mulai lalu tanggal selesai
enum _ModePilihTanggal { banyak, satu, rentang, tunggal }
// tunggal : Lembur -> pilih satu tanggal saja (tanpa tanggal selesai otomatis)

// Hasil: banyak -> semua tanggal terpilih (urut); satu -> [mulai];
// rentang -> [mulai, selesai].
Future<List<DateTime>?> _showPilihTanggalCuti(
  BuildContext context, {
  required DateTime firstDate,
  required DateTime lastDate,
  required List<DateTime> initial,
  _ModePilihTanggal mode = _ModePilihTanggal.banyak,
  String judul = 'Pilih Tanggal Cuti',
}) async {
  final libur = await _ambilHariLibur(firstDate, lastDate);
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
  final Set<String> _dipilih = {}; // mode banyak
  DateTime? _awal; // mode satu & rentang
  DateTime? _akhir; // mode rentang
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
    // Hanya Cuti Tahunan yang mengunci Sabtu/Minggu & tanggal merah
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
    final fmt = DateFormat('d MMMM yyyy', 'id_ID');
    switch (widget.mode) {
      case _ModePilihTanggal.banyak:
        final l = _hasil();
        return l == null
            ? 'Belum ada tanggal dipilih'
            : '${l.length} hari dipilih: ${_formatDaftarTanggalCuti(l)}';
      case _ModePilihTanggal.tunggal:
        if (_awal == null) return 'Belum ada tanggal dipilih';
        return 'Lembur ${fmt.format(_awal!)}';
      case _ModePilihTanggal.satu:
        if (_awal == null) return 'Belum ada tanggal mulai dipilih';
        return 'Mulai ${fmt.format(_awal!)}\nSelesai ${fmt.format(_hitungTanggalSelesaiMelahirkan(_awal!))}';
      case _ModePilihTanggal.rentang:
        if (_awal == null) return 'Belum ada tanggal dipilih';
        if (_akhir == null) {
          return 'Mulai ${fmt.format(_awal!)} - ketuk tanggal selesai';
        }
        return _formatRentangJumlahHari(_awal!, _akhir!);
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
    final offset =
        DateTime(_bulan.year, _bulan.month, 1).weekday - 1; // Senin=0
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
      cells.add(GestureDetector(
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
                    child: Text(DateFormat('MMMM yyyy', 'id_ID').format(_bulan),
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

// Tanggal selesai Cuti Melahirkan: tepat 3 bulan sejak tanggal mulai (tanggal mulai
// ikut dihitung), mis. mulai 1 Jan -> selesai 31 Mar. Jika tanggal tujuan tidak ada
// di bulan tersebut (mis. 30 Feb), dipakai hari terakhir bulan itu sebagai acuan.
DateTime _hitungTanggalSelesaiMelahirkan(DateTime start) {
  final int totalBulan = start.year * 12 + (start.month - 1) + 3;
  final int tahun = totalBulan ~/ 12;
  final int bulan = totalBulan % 12 + 1;
  final int hariTerakhir = DateTime(tahun, bulan + 1, 0).day;
  final int hari = start.day < hariTerakhir ? start.day : hariTerakhir;
  return DateTime(tahun, bulan, hari - 1);
}

class CutiKaryawanTab extends StatefulWidget {
  final Map<String, dynamic> userData;
  const CutiKaryawanTab({Key? key, required this.userData}) : super(key: key);

  @override
  _CutiKaryawanTabState createState() => _CutiKaryawanTabState();
}

class _CutiKaryawanTabState extends State<CutiKaryawanTab> {
  final GlobalKey<_RiwayatCutiListState> _riwayatKey = GlobalKey();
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

  @override
  void initState() {
    super.initState();
    _fetchRemainingLeave();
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

      if (mounted && data != null) {
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);

        if (data['next_reset_date'] != null) {
          final DateTime nextReset = DateTime.parse(
            data['next_reset_date'].toString(),
          );

          if (today.isAfter(nextReset) || today.isAtSameMomentAs(nextReset)) {
            final DateTime newResetDate = DateTime(
              nextReset.year + 1,
              nextReset.month,
              nextReset.day,
            );

            await Supabase.instance.client.from('leave_balance').update({
              'total_leave': 12,
              'used_leave': 0,
              'remaining_leave': 12,
              'next_reset_date': DateFormat('yyyy-MM-dd').format(newResetDate),
            }).eq('user_id', userUuid);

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
      }
    } catch (e) {
      debugPrint("Error loading leave balance: $e");
    }
  }

  Future<void> _pickLampiran() async {
    await showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext bc) {
        return SafeArea(
          child: Wrap(
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.all(16.0),
                child: Text('Pilih Sumber Foto',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
              ListTile(
                leading: const Icon(Icons.photo_camera, color: Colors.blue),
                title: const Text('Ambil dari Kamera'),
                onTap: () async {
                  Navigator.of(context).pop();
                  final XFile? file = await ImagePicker()
                      .pickImage(source: ImageSource.camera, imageQuality: 70);
                  if (file != null) setState(() => _lampiran = file);
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_library, color: Colors.blue),
                title: const Text('Ambil dari Galeri'),
                onTap: () async {
                  Navigator.of(context).pop();
                  final XFile? file = await ImagePicker()
                      .pickImage(source: ImageSource.gallery, imageQuality: 70);
                  if (file != null) setState(() => _lampiran = file);
                },
              ),
              const SizedBox(height: 10),
            ],
          ),
        );
      },
    );
  }

  Future<void> _ajukanCuti(BuildContext context) async {
    final userUuid = Supabase.instance.client.auth.currentUser?.id;
    if (userUuid == null) return;
    final bool tahunanDipilih =
        _mode == 'Cuti' && _selectedLeaveType == 'Cuti Tahunan';
    if (_selectedLeaveType == null ||
        (tahunanDipilih ? _selectedDates.isEmpty : _dateRange == null) ||
        _reasonCtrl.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Mohon lengkapi semua data!")),
      );
      return;
    }

    if (_selectedLeaveType == 'Izin Sakit' && _lampiran == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text("Surat Dokter wajib dilampirkan untuk Izin Sakit!"),
            backgroundColor: Colors.red),
      );
      return;
    }

    if (_mode == 'Cuti' && _selectedLeaveType == 'Cuti Tahunan') {
      DateTime today = DateTime(
          DateTime.now().year, DateTime.now().month, DateTime.now().day);
      final DateTime awalCuti = ([..._selectedDates]..sort()).first;
      DateTime startDate =
          DateTime(awalCuti.year, awalCuti.month, awalCuti.day);

      if (startDate.difference(today).inDays < 7) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  "Pengajuan Cuti Tahunan wajib minimal 7 hari sebelumnya!"),
              backgroundColor: Colors.red),
        );
        return;
      }
    }

    final bool pilihPerTanggal =
        _mode == 'Cuti' && _selectedLeaveType == 'Cuti Tahunan';
    final List<DateTime> tanggalDipilih = [..._selectedDates]..sort();
    if (pilihPerTanggal && tanggalDipilih.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Mohon pilih tanggal cuti!")),
      );
      return;
    }

    DateTime startDateToSave =
        pilihPerTanggal ? tanggalDipilih.first : _dateRange!.start;
    DateTime endDateToSave =
        pilihPerTanggal ? tanggalDipilih.last : _dateRange!.end;
    // Durasi saldo = hanya tanggal yang dipilih & jatuh di hari kerja
    // (Sabtu, Minggu & tanggal merah tidak dihitung)
    final int duration = pilihPerTanggal
        ? await _hitungHariCutiDariDaftar(tanggalDipilih)
        : await _hitungHariCutiKerja(startDateToSave, endDateToSave);

    if (_selectedLeaveType == 'Cuti Tahunan' && duration == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
                "Tanggal yang dipilih hanya Sabtu/Minggu/tanggal merah. Pilih minimal satu hari kerja."),
            backgroundColor: Colors.red),
      );
      return;
    }

    // HANYA CEK SALDO UNTUK CUTI TAHUNAN
    if (_selectedLeaveType == 'Cuti Tahunan' && duration > _remainingLeave) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text("Durasi cuti melebihi sisa saldo cuti tahunan!"),
            backgroundColor: Colors.red),
      );
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      String? attachmentUrl;
      if (_lampiran != null) {
        final bytes = await _lampiran!.readAsBytes();
        final fileExt = _lampiran!.name.split('.').last;
        final fileName =
            '${widget.userData['id']}_${DateTime.now().millisecondsSinceEpoch}.$fileExt';

        final compressedBytes = await FlutterImageCompress.compressWithFile(
            _lampiran!.path,
            minWidth: 800,
            minHeight: 800,
            quality: 50);

        if (compressedBytes != null) {
          await Supabase.instance.client.storage
              .from('medical_document')
              .uploadBinary(fileName, compressedBytes);
        } else {
          await Supabase.instance.client.storage
              .from('medical_document')
              .uploadBinary(fileName, bytes);
        }
        attachmentUrl = Supabase.instance.client.storage
            .from('medical_document')
            .getPublicUrl(fileName);
      }

      await Supabase.instance.client.from('leave_requests').insert({
        'user_id': userUuid,
        'employee_id': widget.userData['id'],
        'leave_type': _selectedLeaveType,
        'start_date': DateFormat('yyyy-MM-dd').format(startDateToSave),
        'end_date': DateFormat('yyyy-MM-dd').format(endDateToSave),
        'reason': _reasonCtrl.text,
        'attachment_url': attachmentUrl,
        'status': 'pending',
        if (pilihPerTanggal)
          'leave_dates': tanggalDipilih
              .map((d) => DateFormat('yyyy-MM-dd').format(d))
              .toList(),
      });

      _riwayatKey.currentState?._loadData();
      _reasonCtrl.clear();
      setState(() {
        _dateRange = null;
        _selectedDates = [];
        _lampiran = null;
        _selectedLeaveType = null;
      });
      _fetchRemainingLeave();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content:
                  Text("Pengajuan berhasil dikirim & Atasan telah diberitahu!"),
              backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Gagal: $e"), backgroundColor: Colors.red),
        );
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<String> opsiCuti = [
      'Cuti Tahunan',
      'Cuti Melahirkan',
      'Cuti Khusus (Menikah, Kedukaan & Lahiran)'
    ];
    final List<String> opsiIzin = ['Izin Pribadi', 'Izin Sakit', 'Dinas Luar'];
    final List<String> currentOptions = _mode == 'Cuti' ? opsiCuti : opsiIzin;

    return Stack(
      children: [
        Container(
          height: 420,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.blue.shade900,
                Colors.blue.shade400,
                Colors.grey.shade100
              ],
              stops: const [0.0, 0.45, 1.0],
            ),
          ),
        ),
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Card(
                color: Colors.teal.shade50,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: Colors.teal.shade200),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.info_outline, color: Colors.teal),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text("Jumlah Cuti Tahunan",
                                style: TextStyle(fontSize: 13)),
                          ),
                          Text("$_remainingLeave Hari",
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15,
                                  color: Colors.teal)),
                        ],
                      ),
                      if (_nextResetDate != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                              "Sisa cuti reset pada: ${DateFormat('dd-MM-yyyy').format(_nextResetDate!)}",
                              style: const TextStyle(
                                  fontSize: 11,
                                  color: Colors.teal,
                                  fontWeight: FontWeight.bold),
                              textAlign: TextAlign.center),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Card(
                color: Colors.white,
                surfaceTintColor: Colors.transparent,
                elevation: 3,
                shadowColor: Colors.black.withValues(alpha: 0.15),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: Colors.grey.shade200),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _formTitle("Form Pengajuan", Icons.edit_calendar),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<String>(
                          style: ButtonStyle(
                            textStyle: WidgetStateProperty.all(
                                const TextStyle(fontSize: 13)),
                          ),
                          segments: const [
                            ButtonSegment(value: 'Cuti', label: Text('Cuti')),
                            ButtonSegment(
                                value: 'Izin', label: Text('Izin / Sakit')),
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
                        style: const TextStyle(
                            fontSize: 13, color: Colors.black87),
                        decoration: _formDeco(
                            _mode == 'Cuti' ? "Jenis Cuti" : "Kategori Izin"),
                        items: currentOptions
                            .map((type) => DropdownMenuItem(
                                value: type,
                                child: Text(type,
                                    style: const TextStyle(fontSize: 13))))
                            .toList(),
                        onChanged: (val) => setState(() {
                          if (val != _selectedLeaveType) {
                            _dateRange = null;
                            _selectedDates = [];
                          }
                          _selectedLeaveType = val;
                        }),
                      ),
                      const SizedBox(height: 14),
                      if (_selectedLeaveType == 'Izin Sakit') ...[
                        OutlinedButton.icon(
                          onPressed: _pickLampiran,
                          icon: Icon(
                            _lampiran == null
                                ? Icons.upload_file
                                : Icons.check_circle,
                            color:
                                _lampiran == null ? Colors.blue : Colors.green,
                          ),
                          label: Text(_lampiran == null
                              ? "Unggah Surat Dokter (Wajib)"
                              : "Surat Dokter Dilampirkan"),
                          style: _formOutlinedStyle(
                              borderColor: _lampiran == null
                                  ? Colors.blue
                                  : Colors.green),
                        ),
                        const SizedBox(height: 15),
                      ],
                      OutlinedButton.icon(
                        onPressed: () async {
                          if (_selectedLeaveType == null) {
                            ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                    content: Text(
                                        "Pilih jenis cuti/izin terlebih dahulu!")));
                            return;
                          }

                          DateTime firstAllowedDate = DateTime.now();
                          if (_mode == 'Cuti' &&
                              _selectedLeaveType == 'Cuti Tahunan') {
                            firstAllowedDate =
                                DateTime.now().add(const Duration(days: 7));
                          } else if (_mode == 'Izin') {
                            firstAllowedDate = DateTime.now()
                                .subtract(const Duration(days: 14));
                          }

                          // CUTI TAHUNAN: pilih tanggal satu per satu
                          if (_mode == 'Cuti' &&
                              _selectedLeaveType == 'Cuti Tahunan') {
                            final hasil = await _showPilihTanggalCuti(
                              context,
                              firstDate: DateTime(firstAllowedDate.year,
                                  firstAllowedDate.month, firstAllowedDate.day),
                              lastDate:
                                  DateTime.now().add(const Duration(days: 365)),
                              initial: _selectedDates,
                            );
                            if (hasil != null) {
                              setState(() {
                                _selectedDates = hasil;
                                _dateRange = DateTimeRange(
                                    start: hasil.first, end: hasil.last);
                              });
                            }
                          } else
                          // LOGIKA OTOMATIS 3 BULAN UNTUK MELAHIRKAN
                          if (_selectedLeaveType == 'Cuti Melahirkan') {
                            final hasil = await _showPilihTanggalCuti(
                              context,
                              firstDate: DateTime(firstAllowedDate.year,
                                  firstAllowedDate.month, firstAllowedDate.day),
                              lastDate:
                                  DateTime.now().add(const Duration(days: 365)),
                              initial:
                                  _dateRange == null ? [] : [_dateRange!.start],
                              mode: _ModePilihTanggal.satu,
                              judul: 'Pilih Tanggal Mulai Cuti Melahirkan',
                            );
                            if (hasil != null) {
                              setState(() {
                                _dateRange = DateTimeRange(
                                    start: hasil.first,
                                    end: _hitungTanggalSelesaiMelahirkan(
                                        hasil.first));
                              });
                            }
                          } else if (_mode == 'Cuti' &&
                              _selectedLeaveType ==
                                  'Cuti Khusus (Menikah, Kedukaan & Lahiran)') {
                            final hasil = await _showPilihTanggalCuti(
                              context,
                              firstDate: DateTime(firstAllowedDate.year,
                                  firstAllowedDate.month, firstAllowedDate.day),
                              lastDate:
                                  DateTime.now().add(const Duration(days: 365)),
                              initial: _dateRange == null
                                  ? []
                                  : [_dateRange!.start, _dateRange!.end],
                              mode: _ModePilihTanggal.rentang,
                              judul: 'Pilih Rentang Tanggal Cuti Khusus',
                            );
                            if (hasil != null) {
                              setState(() => _dateRange = DateTimeRange(
                                  start: hasil.first, end: hasil.last));
                            }
                          } else {
                            // IZIN (Pribadi, Sakit, Dinas Luar): rentang tanggal,
                            // popup kalender sama dengan jenis cuti lainnya
                            final hasil = await _showPilihTanggalCuti(
                              context,
                              firstDate: DateTime(firstAllowedDate.year,
                                  firstAllowedDate.month, firstAllowedDate.day),
                              lastDate:
                                  DateTime.now().add(const Duration(days: 365)),
                              initial: _dateRange == null
                                  ? []
                                  : [_dateRange!.start, _dateRange!.end],
                              mode: _ModePilihTanggal.rentang,
                              judul: 'Pilih Rentang Tanggal Izin',
                            );
                            if (hasil != null) {
                              setState(() => _dateRange = DateTimeRange(
                                  start: hasil.first, end: hasil.last));
                            }
                          }
                        },
                        icon: const Icon(Icons.calendar_today, size: 18),
                        label: Text(
                          (_mode == 'Cuti' &&
                                  _selectedLeaveType == 'Cuti Tahunan')
                              ? (_selectedDates.isEmpty
                                  ? "Pilih Tanggal Cuti"
                                  : _formatDaftarTanggalCuti(_selectedDates))
                              : _dateRange == null
                                  ? (_selectedLeaveType == 'Cuti Melahirkan'
                                      ? "Pilih Tanggal Mulai"
                                      : "Pilih Rentang Tanggal")
                                  : _pakaiFormatJumlahHari(_selectedLeaveType)
                                      ? _formatRentangJumlahHari(
                                          _dateRange!.start, _dateRange!.end)
                                      : "${DateFormat('dd-MM-yyyy').format(_dateRange!.start)} s/d ${DateFormat('dd-MM-yyyy').format(_dateRange!.end)}",
                        ),
                        style: _formOutlinedStyle(),
                      ),
                      if (_mode == 'Cuti' &&
                          _selectedLeaveType == 'Cuti Tahunan')
                        const Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Center(
                            child: Text(
                                "*Pengajuan cuti tahunan minimal 7 hari sebelumnya",
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.red,
                                    fontWeight: FontWeight.bold)),
                          ),
                        ),
                      const SizedBox(height: 15),
                      TextField(
                        controller: _reasonCtrl,
                        style: const TextStyle(fontSize: 13),
                        decoration: _formDeco("Keterangan / Alasan"),
                        maxLines: 1,
                      ),
                      const SizedBox(height: 15),
                      SizedBox(
                        width: double.infinity,
                        child: _isSubmitting
                            ? const Center(child: CircularProgressIndicator())
                            : ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.teal.shade700,
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 14),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10)),
                                ),
                                onPressed: () => _ajukanCuti(context),
                                child: const Text("Kirim Pengajuan",
                                    style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold)),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: RiwayatCutiList(
                key: _riwayatKey,
                userId: Supabase.instance.client.auth.currentUser!.id,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class RiwayatCutiList extends StatefulWidget {
  final String userId;
  const RiwayatCutiList({Key? key, required this.userId}) : super(key: key);
  @override
  _RiwayatCutiListState createState() => _RiwayatCutiListState();
}

class _RiwayatCutiListState extends State<RiwayatCutiList> {
  List<Map<String, dynamic>> _riwayatList = [];
  Map<int, String> _approverNames = {};
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  String _formatTanggalCantik(String? tgl) {
    if (tgl == null || tgl == '-' || tgl == 'null') return '-';
    try {
      String datePart =
          tgl.contains('T') ? tgl.split('T')[0] : tgl.split(' ')[0];
      return DateFormat('dd-MM-yyyy').format(DateTime.parse(datePart));
    } catch (e) {
      return tgl;
    }
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final data = await Supabase.instance.client
          .from('leave_requests')
          .select('*')
          .eq('user_id', widget.userId)
          .order('created_at', ascending: false)
          .limit(30);

      Set<int> approverIds = {};
      for (var row in data) {
        if (row['approved_by'] != null) {
          int? parsedId = int.tryParse(row['approved_by'].toString());
          if (parsedId != null) approverIds.add(parsedId);
        }
      }

      Map<int, String> tempNames = {};
      if (approverIds.isNotEmpty) {
        final approvers = await Supabase.instance.client
            .from('employees')
            .select('id, full_name');
        for (var a in approvers) {
          int empId = int.parse(a['id'].toString());
          if (approverIds.contains(empId))
            tempNames[empId] = a['full_name'].toString();
        }
      }

      if (mounted)
        setState(() {
          _riwayatList = List<Map<String, dynamic>>.from(data);
          _approverNames = tempNames;
          _isLoading = false;
        });
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    if (_riwayatList.isEmpty)
      return const Center(child: Text("Belum ada riwayat cuti"));

    return ListView.builder(
      padding: EdgeInsets.fromLTRB(16, 8, 16, _ruangMenuBawah(context)),
      itemCount: _riwayatList.length,
      itemBuilder: (context, index) {
        final row = _riwayatList[index];
        final status = (row['status'] ?? 'PENDING').toString().toUpperCase();

        Color statusColor = Colors.orange;
        if (status == 'APPROVED' || status == 'DISETUJUI')
          statusColor = Colors.green;
        if (status == 'REJECTED' || status == 'DITOLAK')
          statusColor = Colors.red;

        String approver = '';
        if (row['approved_by'] != null) {
          int? appId = int.tryParse(row['approved_by'].toString());
          if (appId != null) approver = _approverNames[appId] ?? '';
        }

        return Card(
          margin: const EdgeInsets.only(bottom: 9),
          child: ListTile(
            dense: true,
            title: Text(row['leave_type']?.toString() ?? 'Cuti',
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 4),
                Text(_teksTanggalPengajuan(row, _formatTanggalCantik),
                    style: const TextStyle(
                        fontSize: 11, fontWeight: FontWeight.bold)),
                const SizedBox(height: 2),
                Text("Alasan: ${row['reason'] ?? '-'}",
                    style: const TextStyle(
                        fontSize: 11, fontStyle: FontStyle.italic)),
                if (status != 'PENDING' && approver.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text("Approved By: $approver",
                      style: TextStyle(
                          fontSize: 10,
                          color: Colors.blue.shade800,
                          fontWeight: FontWeight.bold)),
                ],
              ],
            ),
            trailing: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: statusColor)),
              child: Text(status,
                  style: TextStyle(
                      fontSize: 9,
                      color: statusColor,
                      fontWeight: FontWeight.bold)),
            ),
          ),
        );
      },
    );
  }
}

// ============================================================================
// --- TAB PENGAJUAN LEMBUR KARYAWAN ---
// ============================================================================
class LemburKaryawanTab extends StatefulWidget {
  final Map<String, dynamic> userData;
  const LemburKaryawanTab({Key? key, required this.userData}) : super(key: key);

  @override
  _LemburKaryawanTabState createState() => _LemburKaryawanTabState();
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

class _LemburKaryawanTabState extends State<LemburKaryawanTab> {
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

  Key _riwayatKey = UniqueKey();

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
      builder: (context, child) {
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
          child: child!,
        );
      },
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
            color: terpilih ? warna.withValues(alpha: 0.08) : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: terpilih ? warna : Colors.grey.shade300,
              width: terpilih ? 1.8 : 1,
            ),
            boxShadow: terpilih
                ? [
                    BoxShadow(
                      color: warna.withValues(alpha: 0.15),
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
                  color: warna.withValues(alpha: 0.12),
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
                    color: warna.withValues(alpha: 0.12),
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
              _startTime == null
                  ? "Jam Mulai"
                  : "${_startTime!.hour.toString().padLeft(2, '0')}:${_startTime!.minute.toString().padLeft(2, '0')}",
            ),
            style: _formOutlinedStyle(minWidth: 0),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _pickTime(isStart: false),
            icon: const Icon(Icons.access_time_filled, size: 18),
            label: Text(
              _endTime == null
                  ? "Jam Selesai"
                  : "${_endTime!.hour.toString().padLeft(2, '0')}:${_endTime!.minute.toString().padLeft(2, '0')}",
            ),
            style: _formOutlinedStyle(minWidth: 0),
          ),
        ),
      ],
    );
  }

  Future<void> _ajukanLembur(BuildContext context) async {
    if (_selectedDate == null ||
        _startTime == null ||
        _endTime == null ||
        _reasonCtrl.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Mohon lengkapi semua data lembur!")),
      );
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      DateTime startDateTime = DateTime(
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

      int durationInMinutes = endDateTime.difference(startDateTime).inMinutes;
      double durationInHours = durationInMinutes / 60.0;

      // Aturan: minimal lembur 60 menit (semua jabatan kecuali Security)
      final String jabatanUser = (widget.userData['jabatan_name'] ?? '')
          .toString()
          .trim()
          .toLowerCase();
      const List<String> jabatanTanpaAturan = ['security'];
      if (!jabatanTanpaAturan.contains(jabatanUser) && durationInMinutes < 60) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text("Minimal lembur adalah 60 menit."),
              backgroundColor: Colors.red,
            ),
          );
        }
        return;
      }

      // Cegah pengajuan ganda: 1 tanggal lembur hanya boleh 1 pengajuan
      // (pengajuan yang ditolak boleh diajukan ulang)
      final String tglStr = DateFormat('yyyy-MM-dd').format(_selectedDate!);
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
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                  "Lembur tanggal ${DateFormat('dd-MM-yyyy').format(_selectedDate!)} sudah pernah diajukan (status: $stLama). Satu tanggal hanya bisa 1 pengajuan."),
              backgroundColor: Colors.red,
            ),
          );
        }
        return;
      }

      // 1. Simpan pengajuan lembur ke database
      await Supabase.instance.client.from('overtime_requests').insert({
        'user_id': Supabase.instance.client.auth.currentUser!.id,
        'employee_id': widget.userData['id'],
        'start_time': startDateTime.toIso8601String(),
        'end_time': endDateTime.toIso8601String(),
        'duration_hours': durationInHours,
        'reason': _reasonCtrl.text,
        'status': 'pending',
        'notes': null,
      });

      // --- PENGIRIMAN NOTIFIKASI KINI DITANGANI OLEH SUPABASE EDGE FUNCTION ---
      // (Kode pencarian token dan role atasan dihilangkan dari sisi klien/Flutter)

      _reasonCtrl.clear();
      setState(() {
        _selectedDate = null;
        _startTime = null;
        _endTime = null;
        _resetOpsiLembur();
        _riwayatKey = UniqueKey();
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                "Pengajuan Lembur berhasil dikirim & Atasan telah diberitahu!"),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Gagal: $e"), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Container(
          height: 420,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.blue.shade900,
                Colors.blue.shade400,
                Colors.grey.shade100,
              ],
              stops: const [0.0, 0.45, 1.0],
            ),
          ),
        ),
        Column(
          children: [
            // --- FORM PENGAJUAN LEMBUR ---
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Card(
                color: Colors.white,
                surfaceTintColor: Colors.transparent,
                elevation: 3,
                shadowColor: Colors.black.withValues(alpha: 0.15),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: Colors.grey.shade200),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _formTitle("Form Pengajuan Lembur", Icons.more_time),
                      const SizedBox(height: 14),
                      OutlinedButton.icon(
                        onPressed: _pickDate,
                        icon: const Icon(Icons.calendar_today, size: 18),
                        label: Text(
                          _selectedDate == null
                              ? "Pilih Tanggal Mulai Lembur"
                              : DateFormat('dd-MM-yyyy').format(_selectedDate!),
                        ),
                        style: _formOutlinedStyle(),
                      ),
                      const SizedBox(height: 12),
                      _buildBagianJamLembur(),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _reasonCtrl,
                        style: const TextStyle(fontSize: 13),
                        decoration: _formDeco("Detail Pekerjaan Lembur"),
                        maxLines: 2,
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        "*Minimal lembur 60 menit. Satu tanggal hanya bisa 1 pengajuan.",
                        style: TextStyle(fontSize: 11, color: Colors.black54),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: _isSubmitting
                            ? const Center(child: CircularProgressIndicator())
                            : ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.blue.shade800,
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 14),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10)),
                                ),
                                onPressed: () => _ajukanLembur(context),
                                child: const Text(
                                  "Kirim Pengajuan Lembur",
                                  style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold),
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 5),

            // --- RIWAYAT LEMBUR & FITUR LAPORAN ---
            Expanded(
              child: RiwayatLemburList(
                key: _riwayatKey,
                userId: Supabase.instance.client.auth.currentUser!.id,
                userData: widget.userData, // Pass userData untuk nama di PDF
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ============================================================================
// --- KOMPONEN RIWAYAT LEMBUR (DENGAN EXPORT PDF & KOLOM APPROVED BY) ---
// ============================================================================
class RiwayatLemburList extends StatefulWidget {
  final String userId;
  final Map<String, dynamic> userData; // Digunakan untuk nama di PDF

  const RiwayatLemburList({
    Key? key,
    required this.userId,
    required this.userData,
  }) : super(key: key);

  @override
  _RiwayatLemburListState createState() => _RiwayatLemburListState();
}

class _RiwayatLemburListState extends State<RiwayatLemburList> {
  List<Map<String, dynamic>> _riwayatList = [];
  Map<int, String> _approverNames = {};
  bool _isLoading = true;
  bool _isExporting = false; // Indikator loading saat memproses PDF

  // State untuk filter tanggal (Hanya untuk PDF)
  DateTime _startDate = DateTime(DateTime.now().year, DateTime.now().month, 1);
  DateTime _endDate = DateTime.now();

  @override
  void initState() {
    super.initState();
    _loadData(); // Load 15 data terbaru untuk UI
  }

  String _formatTanggalCantik(String? tgl) {
    if (tgl == null || tgl == '-' || tgl == 'null') return '-';
    try {
      String datePart =
          tgl.contains('T') ? tgl.split('T')[0] : tgl.split(' ')[0];
      DateTime dt = DateTime.parse(datePart);
      return DateFormat('dd-MM-yyyy').format(dt);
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

  // ===================== ATURAN LEMBUR =====================
  // Berlaku untuk semua jabatan kecuali CS & Security.
  static const List<String> _jabatanTanpaAturanLembur = ['security', 'cs'];
  static const int _minLemburMenit = 60; // minimal lembur
  static const int _intervalIstirahatMenit = 240; // tiap 4 jam lembur
  static const int _potonganIstirahatMenit = 30; // dikurangi 30 menit istirahat
  // Hari biasa: lembur kurang dari 4 jam maksimal dihitung 3 jam 30 menit
  // (mis. 3 jam 44 menit tetap dihitung 3 jam 30 menit)
  static const int _batasHitungMenit = 210;

  String get _jabatanUser =>
      (widget.userData['jabatan_name'] ?? '').toString().trim().toLowerCase();

  bool get _aturanLemburBerlaku =>
      !_jabatanTanpaAturanLembur.contains(_jabatanUser);

  // Tanggal hari libur nasional (yyyy-MM-dd) pada periode PDF
  Set<String> _holidayDates = {};

  Future<void> _loadHolidays() async {
    try {
      final res = await Supabase.instance.client
          .from('hari_libur')
          .select('holiday_date')
          .gte('holiday_date', DateFormat('yyyy-MM-dd').format(_startDate))
          .lte('holiday_date', DateFormat('yyyy-MM-dd').format(_endDate));
      final Set<String> dates = {};
      for (var h in res) {
        final raw = h['holiday_date']?.toString();
        if (raw == null || raw.length < 10) continue;
        dates.add(raw.substring(0, 10));
      }
      _holidayDates = dates;
    } catch (e) {
      _holidayDates = {};
    }
  }

  // Hari libur = Sabtu/Minggu atau hari libur nasional, berdasarkan tanggal start_time.
  // Lembur di hari libur tidak kena potongan istirahat & terlambat.
  bool _isHariLibur(String? start) {
    if (start == null || start == 'null' || start.isEmpty) return false;
    try {
      final String datePart =
          start.contains('T') ? start.split('T')[0] : start.split(' ')[0];
      final DateTime d = DateTime.parse(datePart);
      if (d.weekday == DateTime.saturday || d.weekday == DateTime.sunday) {
        return true;
      }
      return _holidayDates.contains(datePart);
    } catch (_) {
      return false;
    }
  }

  // Total menit terlambat hari biasa pada periode PDF.
  // Rumus sama dengan laporan absensi: dihitung dari batas toleransi 15 menit
  // (driver 08:15, lainnya 08:45); Sabtu/Minggu tidak dihitung.
  Future<int> _hitungMenitTerlambat() async {
    final from = DateTime(_startDate.year, _startDate.month, _startDate.day);
    final to =
        DateTime(_endDate.year, _endDate.month, _endDate.day, 23, 59, 59);
    final rows = await Supabase.instance.client
        .from('attendance')
        .select('status, created_at')
        .eq('employee_id', widget.userData['id'])
        .gte('created_at', from.toUtc().toIso8601String())
        .lte('created_at', to.toUtc().toIso8601String())
        .order('created_at', ascending: true);

    // Driver & OB masuk 08:00 (batas terlambat 08:15); lainnya 08:30 (batas 08:45)
    final bool isDriver = const ['driver', 'ob'].contains(_jabatanUser);
    final Map<String, DateTime> firstIn = {}; // check-in pertama per tanggal
    for (var r in rows) {
      final st = (r['status'] ?? '').toString().toLowerCase();
      final bool isOut =
          st.contains('out') || st.contains('pulang') || st.contains('keluar');
      final bool isIn = !isOut &&
          (st.contains('in') || st.contains('masuk') || st.contains('hadir'));
      if (!isIn) continue;
      final dt =
          DateTime.tryParse(r['created_at']?.toString() ?? '')?.toLocal();
      if (dt == null) continue;
      final key = DateFormat('yyyy-MM-dd').format(dt);
      final existing = firstIn[key];
      if (existing == null || dt.isBefore(existing)) firstIn[key] = dt;
    }

    int seconds = 0;
    firstIn.forEach((dateKey, checkIn) {
      // Sabtu/Minggu & hari libur nasional tidak dihitung terlambat
      if (checkIn.weekday == DateTime.saturday ||
          checkIn.weekday == DateTime.sunday ||
          _holidayDates.contains(dateKey)) {
        return;
      }
      final limit = DateTime(
          checkIn.year, checkIn.month, checkIn.day, 8, isDriver ? 15 : 45);
      if (checkIn.isAfter(limit)) {
        seconds += checkIn.difference(limit).inSeconds;
      }
    });
    return seconds ~/ 60;
  }

  // Nama hari (Senin, Selasa, ...) dari tanggal pada start_time
  String _namaHari(String? start) {
    if (start == null || start == 'null' || start.isEmpty) return '-';
    try {
      final String datePart =
          start.contains('T') ? start.split('T')[0] : start.split(' ')[0];
      return DateFormat('EEEE', 'id_ID').format(DateTime.parse(datePart));
    } catch (_) {
      return '-';
    }
  }

  // Isi kolom Notes: catatan HR/admin + catatan otomatis perhitungan lembur
  String _gabungNotes(dynamic hrNotes, String? autoNote) {
    final parts = <String>[];
    final hr = (hrNotes ?? '').toString().trim();
    if (hr.isNotEmpty && hr != 'null') parts.add(hr);
    if (autoNote != null) parts.add(autoNote);
    return parts.isEmpty ? '-' : parts.join(' | ');
  }

  // Hitung durasi lembur dalam menit (aman untuk lembur yang melewati tengah malam)
  int? _hitungMenit(String? start, String? end) {
    if (start == null || end == null || start == 'null' || end == 'null') {
      return null;
    }
    try {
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
    } catch (e) {
      return null;
    }
  }

  // Ubah total menit menjadi teks, contoh: 150 -> "2 Jam 30 Menit"
  String _formatMenit(int totalMenit) {
    final int jam = totalMenit ~/ 60;
    final int menit = totalMenit % 60;
    if (jam == 0 && menit == 0) return '0 Menit';
    if (jam == 0) return '$menit Menit';
    if (menit == 0) return '$jam Jam';
    return '$jam Jam $menit Menit';
  }

  // Fungsi asli: Hanya untuk menampilkan 15 riwayat terbaru di UI
  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final data = await Supabase.instance.client
          .from('overtime_requests')
          .select('*')
          .eq('user_id', widget.userId)
          .order('created_at', ascending: false)
          .limit(30);

      Set<int> approverIds = {};
      for (var row in data) {
        if (row['approved_by'] != null) {
          int? parsedId = int.tryParse(row['approved_by'].toString());
          if (parsedId != null) approverIds.add(parsedId);
        }
      }

      Map<int, String> tempNames = {};
      if (approverIds.isNotEmpty) {
        final approvers = await Supabase.instance.client
            .from('employees')
            .select('id, full_name');

        for (var a in approvers) {
          int empId = int.parse(a['id'].toString());
          if (approverIds.contains(empId)) {
            tempNames[empId] = a['full_name'].toString();
          }
        }
      }

      if (mounted) {
        setState(() {
          _riwayatList = List<Map<String, dynamic>>.from(data);
          _approverNames = tempNames;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint("Error load riwayat: $e");
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // --- FUNGSI EXPORT PDF (Tarik Data Sesuai Tanggal Khusus Untuk PDF) ---
  Future<void> _exportToPDF() async {
    setState(() => _isExporting = true);

    try {
      // 1. Tarik data dari database sesuai rentang tanggal yang dipilih
      final startStr = DateFormat('yyyy-MM-dd').format(_startDate);
      final endStr = DateFormat('yyyy-MM-dd').format(_endDate);

      final dataLaporan = await Supabase.instance.client
          .from('overtime_requests')
          .select('*')
          .eq('user_id', widget.userId)
          .gte('start_time', '${startStr}T00:00:00')
          .lte('start_time', '${endStr}T23:59:59')
          .order('start_time', ascending: true);

      if (dataLaporan.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text(
                    "Tidak ada data lembur pada rentang tanggal tersebut.")),
          );
        }
        setState(() => _isExporting = false);
        return;
      }

      // 2. Tarik nama approver khusus untuk data PDF ini
      Set<int> approverIds = {};
      for (var row in dataLaporan) {
        if (row['approved_by'] != null) {
          int? parsedId = int.tryParse(row['approved_by'].toString());
          if (parsedId != null) approverIds.add(parsedId);
        }
      }

      Map<int, String> namaApproverPdf = {};
      if (approverIds.isNotEmpty) {
        final approvers = await Supabase.instance.client
            .from('employees')
            .select('id, full_name');

        for (var a in approvers) {
          int empId = int.parse(a['id'].toString());
          if (approverIds.contains(empId)) {
            namaApproverPdf[empId] = a['full_name'].toString();
          }
        }
      }

      // 3. Buat file PDF
      final pdf = pw.Document();

      // Durasi tiap pengajuan (menit): dari jam mulai & selesai; jika gagal pakai duration_hours
      final List<int> menitList = dataLaporan.map<int>((item) {
        return _hitungMenit(item['start_time'], item['end_time']) ??
            ((double.tryParse(item['duration_hours']?.toString() ?? '0') ??
                        0.0) *
                    60)
                .round();
      }).toList();

      // Terapkan aturan lembur (hanya pengajuan approved yang dihitung)
      await _loadHolidays();
      final bool berlaku = _aturanLemburBerlaku;
      int rawWeekday = 0; // total hari biasa (approved) sebelum potongan
      int weekdayCounted = 0;
      int weekendCounted = 0;
      int belowMinCount = 0;
      int belowMinMenit = 0;
      int breakCount = 0;
      int breakMenit = 0;
      int capCount = 0;
      int capMenit = 0;
      int pendingCount = 0;
      int pendingMenit = 0;
      int rejectedCount = 0;
      int rejectedMenit = 0;
      final List<String?> catatanBaris =
          []; // catatan otomatis per baris (kolom Notes)

      for (int i = 0; i < dataLaporan.length; i++) {
        final int menit = menitList[i];
        final bool akhirPekan =
            _isHariLibur(dataLaporan[i]['start_time']?.toString());
        final String status = (dataLaporan[i]['status'] ?? 'pending')
            .toString()
            .trim()
            .toLowerCase();
        final bool approved = status == 'approved' || status == 'disetujui';
        final bool rejected = status == 'rejected' || status == 'ditolak';
        String? note;

        // Pengajuan yang belum approved / ditolak tidak ikut dihitung
        if (!approved) {
          if (rejected) {
            rejectedCount++;
            rejectedMenit += menit;
            note = 'Ditolak, tidak dihitung';
          } else {
            pendingCount++;
            pendingMenit += menit;
            note = 'Menunggu approval, belum dihitung';
          }
          catatanBaris.add(note);
          continue;
        }

        if (!akhirPekan) rawWeekday += menit;
        int counted = menit;
        if (berlaku) {
          if (menit < _minLemburMenit) {
            // Lembur di bawah minimal tidak dihitung
            belowMinCount++;
            belowMinMenit += menit;
            counted = 0;
            note = 'Kurang dari $_minLemburMenit menit, tidak dihitung';
          } else if (!akhirPekan) {
            // Hari biasa: lembur kurang dari 4 jam maksimal dihitung 3 jam 30 menit;
            // mulai 4 jam, tiap kelipatan 4 jam dikurangi 30 menit istirahat
            final int blok = menit ~/ _intervalIstirahatMenit;
            breakCount += blok;
            breakMenit += blok * _potonganIstirahatMenit;
            if (blok == 0) {
              counted = menit > _batasHitungMenit ? _batasHitungMenit : menit;
              final int kelebihan = menit - counted;
              if (kelebihan > 0) {
                capCount++;
                capMenit += kelebihan;
                note =
                    'Lebih dari ${_formatMenit(_batasHitungMenit)}, dihitung ${_formatMenit(_batasHitungMenit)}';
              }
            } else {
              counted = menit - (blok * _potonganIstirahatMenit);
            }
          }
        }
        catatanBaris.add(note);
        if (akhirPekan) {
          weekendCounted += counted;
        } else {
          weekdayCounted += counted;
        }
      }

      // Menit terlambat mengurangi total lembur hari biasa (tidak kurang dari 0)
      int lateRaw = 0;
      int lateApplied = 0;
      if (berlaku && weekdayCounted > 0) {
        lateRaw = await _hitungMenitTerlambat();
        lateApplied = lateRaw < weekdayCounted ? lateRaw : weekdayCounted;
      }
      final int totalHariBiasa = weekdayCounted - lateApplied;
      final int totalHariLibur = weekendCounted;

      // Catatan potongan di bawah laporan
      final List<String> catatan = [];
      if (rawWeekday != totalHariBiasa) {
        catatan.add(
            'Total lembur (hari biasa) sebelum potongan: ${_formatMenit(rawWeekday)}');
      }
      if (belowMinCount > 0) {
        catatan.add(
            'Lembur kurang dari $_minLemburMenit menit tidak dihitung: $belowMinCount pengajuan (${_formatMenit(belowMinMenit)})');
      }
      if (breakCount > 0) {
        catatan.add(
            'Potongan istirahat (hari biasa): $breakCount x $_potonganIstirahatMenit menit = ${_formatMenit(breakMenit)}');
      }
      if (capCount > 0) {
        catatan.add(
            'Batas hitung ${_formatMenit(_batasHitungMenit)} untuk lembur kurang dari 4 jam (hari biasa): $capCount pengajuan, kelebihan ${_formatMenit(capMenit)} tidak dihitung');
      }
      if (lateRaw > 0) {
        var t = 'Potongan terlambat (hari biasa): ${_formatMenit(lateApplied)}';
        if (lateRaw > lateApplied) {
          t +=
              ' (total terlambat ${_formatMenit(lateRaw)}, sisanya tidak dapat dikurangkan)';
        }
        catatan.add(t);
      }
      if (pendingCount > 0) {
        catatan.add(
            'Belum approved (belum dihitung): $pendingCount pengajuan (${_formatMenit(pendingMenit)})');
      }
      if (rejectedCount > 0) {
        catatan.add(
            'Ditolak (tidak dihitung): $rejectedCount pengajuan (${_formatMenit(rejectedMenit)})');
      }

      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          margin: const pw.EdgeInsets.all(24),
          build: (pw.Context context) {
            return [
              pw.Header(
                level: 0,
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('Laporan Pekerjaan Lembur',
                            style: pw.TextStyle(
                                fontSize: 13, fontWeight: pw.FontWeight.bold)),
                        pw.SizedBox(height: 2),
                        pw.Text(
                            'Karyawan: ${widget.userData['full_name'] ?? '-'}',
                            style: pw.TextStyle(
                                fontSize: 11, fontWeight: pw.FontWeight.bold)),
                        pw.Text(
                            'Periode: ${DateFormat('dd MMM yyyy').format(_startDate)} s/d ${DateFormat('dd MMM yyyy').format(_endDate)}',
                            style: const pw.TextStyle(fontSize: 10)),
                      ],
                    ),
                  ],
                ),
              ),
              pw.SizedBox(height: 10),
              pw.Table.fromTextArray(
                headers: [
                  'No',
                  'Hari',
                  'Tanggal',
                  'Nama Karyawan',
                  'Pekerjaan Lembur',
                  'Jam Mulai',
                  'Jam Selesai',
                  'Total Jam',
                  'Status',
                  'Approved By',
                  'Notes'
                ],
                data: List<List<String>>.generate(dataLaporan.length, (index) {
                  final item = dataLaporan[index];
                  final int menitLembur = menitList[index];

                  String appName = '-';
                  if (item['approved_by'] != null) {
                    int? aId = int.tryParse(item['approved_by'].toString());
                    if (aId != null && namaApproverPdf.containsKey(aId)) {
                      appName = namaApproverPdf[aId]!;
                    }
                  }

                  return [
                    '${index + 1}',
                    _namaHari(item['start_time']?.toString()),
                    _formatTanggalCantik(item['start_time']),
                    (widget.userData['full_name'] ?? '-').toString(),
                    (item['reason'] ?? item['description'] ?? '-').toString(),
                    _formatJam(item['start_time']),
                    _formatJam(item['end_time']),
                    _formatMenit(menitLembur),
                    (item['status'] ?? 'Pending').toString(),
                    appName,
                    _gabungNotes(item['notes'], catatanBaris[index]),
                  ];
                }),
                headerStyle: pw.TextStyle(
                    fontWeight: pw.FontWeight.bold,
                    fontSize: 9,
                    color: PdfColors.white),
                headerDecoration:
                    const pw.BoxDecoration(color: PdfColors.blue800),
                cellStyle: const pw.TextStyle(fontSize: 8),
                cellAlignment: pw.Alignment.centerLeft,
                columnWidths: {
                  0: const pw.FixedColumnWidth(25),
                  1: const pw.FixedColumnWidth(45),
                  2: const pw.FixedColumnWidth(60),
                  3: const pw.FlexColumnWidth(1.2),
                  4: const pw.FlexColumnWidth(1.5),
                  5: const pw.FixedColumnWidth(50),
                  6: const pw.FixedColumnWidth(50),
                  7: const pw.FixedColumnWidth(60),
                  8: const pw.FixedColumnWidth(55),
                  9: const pw.FlexColumnWidth(1),
                  10: const pw.FlexColumnWidth(1.2),
                },
              ),
              pw.SizedBox(height: 11),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.end,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Container(
                        padding: const pw.EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration:
                            const pw.BoxDecoration(color: PdfColors.grey200),
                        child: pw.Text(
                          'Total Jam Lembur: ${_formatMenit(totalHariBiasa)}',
                          style: pw.TextStyle(
                              fontSize: 10, fontWeight: pw.FontWeight.bold),
                        ),
                      ),
                      pw.SizedBox(height: 4),
                      pw.Container(
                        padding: const pw.EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration:
                            const pw.BoxDecoration(color: PdfColors.grey200),
                        child: pw.Text(
                          'Total Jam Lembur (Hari Libur): ${_formatMenit(totalHariLibur)}',
                          style: pw.TextStyle(
                              fontSize: 10, fontWeight: pw.FontWeight.bold),
                        ),
                      ),
                      if (catatan.isNotEmpty) ...[
                        pw.SizedBox(height: 8),
                        pw.Text('Catatan:',
                            style: pw.TextStyle(
                                fontSize: 9, fontWeight: pw.FontWeight.bold)),
                        ...catatan.map((line) => pw.Text(line,
                            style: const pw.TextStyle(fontSize: 9))),
                      ],
                    ],
                  ),
                ],
              ),
            ];
          },
        ),
      );

      // 4. Print / Bagikan PDF
      String empName =
          (widget.userData['full_name'] ?? 'karyawan').replaceAll(' ', '_');
      String dateStartStr = DateFormat('ddMMyy').format(_startDate);
      String dateEndStr = DateFormat('ddMMyy').format(_endDate);
      String fileName = 'Lembur_${empName}_${dateStartStr}_${dateEndStr}.pdf';

      await Printing.sharePdf(bytes: await pdf.save(), filename: fileName);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text("Gagal ekspor PDF: $e"),
              backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // --- SISIPAN BARIS FILTER & TOMBOL UNDUH PDF ---
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.date_range, size: 18),
                  label: Text(
                    "${DateFormat('dd/MM/yy').format(_startDate)} - ${DateFormat('dd/MM/yy').format(_endDate)}",
                    style: const TextStyle(fontSize: 12),
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () async {
                    final hasil = await _showPilihTanggalCuti(
                      context,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2030),
                      initial: [_startDate, _endDate],
                      mode: _ModePilihTanggal.rentang,
                      judul: 'Pilih Periode Laporan Lembur',
                    );
                    if (hasil != null) {
                      setState(() {
                        _startDate = hasil.first;
                        _endDate = hasil.last;
                      });
                      // Tidak memanggil _loadData() di sini agar UI riwayat tetap utuh!
                    }
                  },
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                icon: _isExporting
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            color: Colors.white, strokeWidth: 2))
                    : const Icon(Icons.picture_as_pdf, size: 18),
                label: const Text("Unduh", style: TextStyle(fontSize: 12)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red.shade700,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: _isExporting ? null : _exportToPDF,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        // --- DAFTAR RIWAYAT ASLI (TETAP MENAMPILKAN DEFAULT 15 DATA) ---
        Expanded(
          child: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : _riwayatList.isEmpty
                  ? const Center(child: Text("Belum ada riwayat lembur"))
                  : ListView.builder(
                      padding: EdgeInsets.fromLTRB(
                          16, 8, 16, _ruangMenuBawah(context)),
                      itemCount: _riwayatList.length,
                      itemBuilder: (context, index) {
                        final row = _riwayatList[index];
                        final status = (row['status'] ?? 'PENDING')
                            .toString()
                            .toUpperCase();

                        Color statusColor = Colors.orange;
                        if (status == 'APPROVED' || status == 'DISETUJUI')
                          statusColor = Colors.green;
                        if (status == 'REJECTED' || status == 'DITOLAK')
                          statusColor = Colors.red;

                        String approver = '';
                        if (row['approved_by'] != null) {
                          int? appId =
                              int.tryParse(row['approved_by'].toString());
                          if (appId != null)
                            approver = _approverNames[appId] ?? '';
                        }

                        String jamMulai =
                            _formatJam(row['start_time']?.toString());
                        String jamSelesai =
                            _formatJam(row['end_time']?.toString());
                        String durasi = _hitungDurasi(
                            row['start_time']?.toString(),
                            row['end_time']?.toString());

                        return Card(
                          margin: const EdgeInsets.only(bottom: 9),
                          child: ListTile(
                            dense: true,
                            title: const Text("Lembur",
                                style: TextStyle(
                                    fontSize: 13, fontWeight: FontWeight.bold)),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const SizedBox(height: 4),
                                Text(
                                    "${_formatTanggalCantik(row['overtime_date'] ?? row['start_time'])} \n$jamMulai - $jamSelesai WIB $durasi",
                                    style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold)),
                                const SizedBox(height: 2),
                                Text(
                                    "Pekerjaan: ${row['reason'] ?? row['description'] ?? '-'}",
                                    style: const TextStyle(
                                        fontSize: 11,
                                        fontStyle: FontStyle.italic)),
                                if (status != 'PENDING' &&
                                    approver.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text("Approved by: $approver",
                                      style: TextStyle(
                                          fontSize: 10,
                                          color: Colors.blue.shade800,
                                          fontWeight: FontWeight.bold)),
                                ],
                              ],
                            ),
                            trailing: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                  color: statusColor.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: statusColor)),
                              child: Text(status,
                                  style: TextStyle(
                                      fontSize: 9,
                                      color: statusColor,
                                      fontWeight: FontWeight.bold)),
                            ),
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}

// ============================================================================
// --- TAB MANAGER APPROVAL ---
// ============================================================================
class ManagerApprovalTab extends StatefulWidget {
  final int managerId;
  final int departmentId;
  final String managerRole;

  const ManagerApprovalTab({
    Key? key,
    required this.managerId,
    required this.departmentId,
    required this.managerRole,
  }) : super(key: key);

  @override
  _ManagerApprovalTabState createState() => _ManagerApprovalTabState();
}

class _ManagerApprovalTabState extends State<ManagerApprovalTab> {
  int _tabAktif = 0; // 0 = Approval Cuti, 1 = Approval Lembur

  String _formatTanggalCantik(String? tgl) {
    if (tgl == null || tgl == '-' || tgl == 'null') return '-';
    try {
      String datePart =
          tgl.contains('T') ? tgl.split('T')[0] : tgl.split(' ')[0];
      DateTime dt = DateTime.parse(datePart);
      return DateFormat('dd-MM-yyyy').format(dt);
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

  Future<List<Map<String, dynamic>>> _fetchDataCuti() async {
    // 1. Ambil semua pegawai di departemen yang sama
    final empData = await Supabase.instance.client
        .from('employees')
        .select('id, full_name, position_id')
        .eq('department_id', widget.departmentId);

    final posData =
        await Supabase.instance.client.from('positions').select('id, name');

    Map<int, String> posMap = {};
    for (var p in posData) posMap[p['id']] = p['name'].toString().toLowerCase();

    String myRole = widget.managerRole.toLowerCase();
    Map<String, String> validEmpMap = {};

    for (var e in empData) {
      String empIdStr = e['id'].toString();
      if (empIdStr == widget.managerId.toString())
        continue; // Jangan masukkan diri sendiri

      String targetRole = posMap[e['position_id']] ?? '';
      bool isTargetAdmin = targetRole.contains('admin');
      bool isTargetManager = targetRole.contains('manager');
      bool isTargetSupervisor = targetRole.contains('supervisor');

      // --- PENERAPAN RULE HIERARKI ---
      if (myRole.contains('admin')) {
        // Admin bisa melihat semua staff, supervisor, dan manager di departemen ini
        validEmpMap[empIdStr] = e['full_name'].toString();
      } else if (myRole.contains('manager')) {
        // Manager HANYA boleh melihat Supervisor dan Staff (bukan sesama manager/admin)
        if (!isTargetAdmin && !isTargetManager) {
          validEmpMap[empIdStr] = e['full_name'].toString();
        }
      } else if (myRole.contains('supervisor')) {
        // Supervisor HANYA boleh melihat Staff (bukan supervisor, manager, atau admin)
        if (!isTargetAdmin && !isTargetManager && !isTargetSupervisor) {
          validEmpMap[empIdStr] = e['full_name'].toString();
        }
      }
    }

    final reqData = await Supabase.instance.client
        .from('leave_requests')
        .select('*')
        .order('created_at', ascending: false);

    List<Map<String, dynamic>> finalData = [];
    for (var req in reqData) {
      String empId = req['employee_id'].toString();
      // Pastikan pengajuan berasal dari pegawai yang valid sesuai hierarki & departemen
      if (validEmpMap.containsKey(empId)) {
        var row = Map<String, dynamic>.from(req);
        row['full_name'] = validEmpMap[empId];
        finalData.add(row);
      }
    }
    return finalData;
  }

  Future<List<Map<String, dynamic>>> _fetchDataLembur() async {
    final empData = await Supabase.instance.client
        .from('employees')
        .select('id, full_name, position_id')
        .eq('department_id', widget.departmentId);

    final posData =
        await Supabase.instance.client.from('positions').select('id, name');

    Map<int, String> posMap = {};
    for (var p in posData) posMap[p['id']] = p['name'].toString().toLowerCase();

    String myRole = widget.managerRole.toLowerCase();
    Map<String, String> validEmpMap = {};

    for (var e in empData) {
      String empIdStr = e['id'].toString();
      if (empIdStr == widget.managerId.toString()) continue;

      String targetRole = posMap[e['position_id']] ?? '';
      bool isTargetAdmin = targetRole.contains('admin');
      bool isTargetManager = targetRole.contains('manager');
      bool isTargetSupervisor = targetRole.contains('supervisor');

      // --- PENERAPAN RULE HIERARKI ---
      if (myRole.contains('admin')) {
        validEmpMap[empIdStr] = e['full_name'].toString();
      } else if (myRole.contains('manager')) {
        if (!isTargetAdmin && !isTargetManager) {
          validEmpMap[empIdStr] = e['full_name'].toString();
        }
      } else if (myRole.contains('supervisor')) {
        if (!isTargetAdmin && !isTargetManager && !isTargetSupervisor) {
          validEmpMap[empIdStr] = e['full_name'].toString();
        }
      }
    }

    final reqData = await Supabase.instance.client
        .from('overtime_requests')
        .select('*')
        .order('created_at', ascending: false);

    List<Map<String, dynamic>> finalData = [];
    for (var req in reqData) {
      String empId = req['employee_id'].toString();
      if (validEmpMap.containsKey(empId)) {
        var row = Map<String, dynamic>.from(req);
        row['full_name'] = validEmpMap[empId];
        finalData.add(row);
      }
    }
    return finalData;
  }

  Future<void> _updateStatusCuti(int id, String newStatus, String leaveType,
      String? userId, String startDate, String endDate,
      [Map<String, dynamic>? row]) async {
    try {
      await Supabase.instance.client.from('leave_requests').update(
          {'status': newStatus, 'approved_by': widget.managerId}).eq('id', id);

      if (newStatus == 'approved' && userId != null) {
        // --- HANYA POTONG SALDO JIKA CUTI TAHUNAN ---
        if (leaveType == 'Cuti Tahunan') {
          // Sabtu, Minggu & tanggal merah tidak mengurangi saldo.
          // Jika pengajuan dipilih per tanggal, hanya tanggal itu yang dihitung.
          int durasi;
          if (row != null &&
              row['leave_dates'] is List &&
              (row['leave_dates'] as List).isNotEmpty) {
            durasi = await _hitungHariCutiDariDaftar(_tanggalCutiDariRow(row));
          } else {
            durasi = await _hitungHariCutiKerja(
                DateTime.parse(startDate), DateTime.parse(endDate));
          }

          final balanceData = await Supabase.instance.client
              .from('leave_balance')
              .select('*')
              .eq('user_id', userId)
              .maybeSingle();

          if (balanceData == null) {
            await Supabase.instance.client.from('leave_balance').insert({
              'user_id': userId,
              'used_leave': durasi,
              'remaining_leave': 12 - durasi
            });
          } else {
            int currentUsed = balanceData['used_leave'] ?? 0;
            int currentRemaining = balanceData['remaining_leave'] ?? 0;
            await Supabase.instance.client.from('leave_balance').update({
              'used_leave': currentUsed + durasi,
              'remaining_leave': currentRemaining - durasi
            }).eq('user_id', userId);
          }
        }
      }
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Berhasil memproses pengajuan!")));
    } catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text("Error: $e")));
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
    try {
      await Supabase.instance.client.from('overtime_requests').update(
          {'status': newStatus, 'approved_by': widget.managerId}).eq('id', id);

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
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Lembur berhasil diproses!")));
    } catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text("Error: ${e.toString()}")));
    }
  }

  Widget _buildDaftarPersetujuanCuti() {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _fetchDataCuti(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting)
          return const Center(child: CircularProgressIndicator());
        if (!snapshot.hasData || snapshot.data!.isEmpty)
          return const Center(child: Text("Tidak ada pengajuan cuti."));

        final list = snapshot.data!.take(30).toList();
        return ListView.builder(
          padding: EdgeInsets.fromLTRB(16, 8, 16, _ruangMenuBawah(context)),
          itemCount: list.length,
          itemBuilder: (context, index) {
            final row = list[index];
            final empName = row['full_name'] ?? 'Karyawan';
            final rawStatus =
                (row['status'] ?? 'pending').toString().toLowerCase();

            Color statusColor = Colors.orange;
            String statusText = "PENDING";
            if (rawStatus == 'approved' || rawStatus == 'disetujui') {
              statusColor = Colors.green;
              statusText = "APPROVED";
            } else if (rawStatus == 'rejected' || rawStatus == 'ditolak') {
              statusColor = Colors.red;
              statusText = "REJECTED";
            }

            return Card(
              color: Colors.grey.shade50,
              elevation: 0,
              margin: const EdgeInsets.only(bottom: 10),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(15),
                  side: BorderSide(color: Colors.grey.shade300, width: 1)),
              child: ListTile(
                dense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                title: Text("$empName • ${row['leave_type'] ?? 'Cuti'}",
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.bold)),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 6),
                    Text(_teksTanggalPengajuan(row, _formatTanggalCantik),
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.black87)),
                    const SizedBox(height: 2),
                    Text("Alasan: ${row['reason'] ?? '-'}",
                        style: const TextStyle(
                            fontSize: 12,
                            fontStyle: FontStyle.italic,
                            color: Colors.black54)),
                    if (rawStatus == 'pending') ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                              child: OutlinedButton(
                                  onPressed: () => _updateStatusCuti(
                                      row['id'],
                                      'rejected',
                                      row['leave_type'],
                                      row['user_id']?.toString(),
                                      row['start_date'],
                                      row['end_date'],
                                      row),
                                  style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.red,
                                      side: const BorderSide(color: Colors.red),
                                      minimumSize: const Size(0, 32),
                                      padding: EdgeInsets.zero),
                                  child: const Text("Tolak",
                                      style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold)))),
                          const SizedBox(width: 10),
                          Expanded(
                              child: ElevatedButton(
                                  onPressed: () => _updateStatusCuti(
                                      row['id'],
                                      'approved',
                                      row['leave_type'],
                                      row['user_id']?.toString(),
                                      row['start_date'],
                                      row['end_date'],
                                      row),
                                  style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.green,
                                      foregroundColor: Colors.white,
                                      minimumSize: const Size(0, 32),
                                      padding: EdgeInsets.zero),
                                  child: const Text("Setujui",
                                      style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold)))),
                        ],
                      ),
                    ],
                  ],
                ),
                trailing: rawStatus == 'pending'
                    ? null
                    : Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                            color: statusColor.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: statusColor, width: 1.2)),
                        child: Text(statusText,
                            style: TextStyle(
                                fontSize: 10,
                                color: statusColor,
                                fontWeight: FontWeight.bold))),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildDaftarPersetujuanLembur() {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _fetchDataLembur(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting)
          return const Center(child: CircularProgressIndicator());
        if (!snapshot.hasData || snapshot.data!.isEmpty)
          return const Center(child: Text("Tidak ada pengajuan lembur."));

        final listLembur = snapshot.data!.take(15).toList();
        return ListView.builder(
          padding: EdgeInsets.fromLTRB(16, 8, 16, _ruangMenuBawah(context)),
          itemCount: listLembur.length,
          itemBuilder: (context, index) {
            final row = listLembur[index];
            final empName = row['full_name'] ?? 'Karyawan';
            final rawStatus =
                (row['status'] ?? 'pending').toString().toLowerCase();

            Color statusColor = Colors.orange;
            String statusText = "PENDING";
            if (rawStatus == 'approved' || rawStatus == 'disetujui') {
              statusColor = Colors.green;
              statusText = "APPROVED";
            } else if (rawStatus == 'rejected' || rawStatus == 'ditolak') {
              statusColor = Colors.red;
              statusText = "REJECTED";
            }

            String jamMulai = _formatJam(row['start_time']?.toString());
            String jamSelesai = _formatJam(row['end_time']?.toString());
            String durasi = _hitungDurasi(
                row['start_time']?.toString(), row['end_time']?.toString());

            return Card(
              color: Colors.grey.shade50,
              elevation: 0,
              margin: const EdgeInsets.only(bottom: 10),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(15),
                  side: BorderSide(color: Colors.grey.shade300, width: 1)),
              child: ListTile(
                dense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                title: Text("$empName • Lembur",
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.bold)),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 6),
                    Text(
                        "${_formatTanggalCantik(row['overtime_date'] ?? row['start_time'])} \n$jamMulai - $jamSelesai WIB $durasi",
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.black87)),
                    const SizedBox(height: 2),
                    Text(
                        "Pekerjaan: ${row['reason'] ?? row['description'] ?? '-'}",
                        style: const TextStyle(
                            fontSize: 12,
                            fontStyle: FontStyle.italic,
                            color: Colors.black54)),
                    if (rawStatus == 'pending') ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                              child: OutlinedButton(
                                  onPressed: () => _updateStatusLembur(
                                      row['id'],
                                      'rejected',
                                      row['employee_id'],
                                      _menitLembur(row)),
                                  style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.red,
                                      side: const BorderSide(color: Colors.red),
                                      minimumSize: const Size(0, 32),
                                      padding: EdgeInsets.zero),
                                  child: const Text("Tolak",
                                      style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold)))),
                          const SizedBox(width: 10),
                          Expanded(
                              child: ElevatedButton(
                                  onPressed: () => _updateStatusLembur(
                                      row['id'],
                                      'approved',
                                      row['employee_id'],
                                      _menitLembur(row)),
                                  style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.green,
                                      foregroundColor: Colors.white,
                                      minimumSize: const Size(0, 32),
                                      padding: EdgeInsets.zero),
                                  child: const Text("Setujui",
                                      style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold)))),
                        ],
                      ),
                    ],
                  ],
                ),
                trailing: rawStatus == 'pending'
                    ? null
                    : Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                            color: statusColor.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: statusColor, width: 1.2)),
                        child: Text(statusText,
                            style: TextStyle(
                                fontSize: 10,
                                color: statusColor,
                                fontWeight: FontWeight.bold))),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Container(
          height: 420,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.blue.shade900,
                Colors.blue.shade400,
                Colors.grey.shade100,
              ],
              stops: const [0.0, 0.45, 1.0],
            ),
          ),
        ),
        Column(
          children: [
            // --- HEADER PILIHAN (senada dengan form Pengajuan Cuti/Izin & Lembur) ---
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Card(
                color: Colors.white,
                surfaceTintColor: Colors.transparent,
                elevation: 3,
                shadowColor: Colors.black.withValues(alpha: 0.15),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: Colors.grey.shade200),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _formTitle("Daftar Persetujuan", Icons.fact_check),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<int>(
                          showSelectedIcon: false,
                          style: ButtonStyle(
                            textStyle: WidgetStateProperty.all(
                                const TextStyle(fontSize: 13)),
                          ),
                          segments: const [
                            ButtonSegment(
                              value: 0,
                              icon: Icon(Icons.calendar_month, size: 18),
                              label: Text('Approval Cuti'),
                            ),
                            ButtonSegment(
                              value: 1,
                              icon: Icon(Icons.more_time, size: 18),
                              label: Text('Approval Lembur'),
                            ),
                          ],
                          selected: {_tabAktif},
                          onSelectionChanged: (v) =>
                              setState(() => _tabAktif = v.first),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: IndexedStack(
                index: _tabAktif,
                children: [
                  _buildDaftarPersetujuanCuti(),
                  _buildDaftarPersetujuanLembur(),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ============================================================================
// --- TAB 3: PROFIL KARYAWAN ---
// ============================================================================
class ProfilKaryawanTab extends StatefulWidget {
  final Map<String, dynamic> userData;
  final VoidCallback onProfileUpdated;

  const ProfilKaryawanTab({
    Key? key,
    required this.userData,
    required this.onProfileUpdated,
  }) : super(key: key);

  @override
  _ProfilKaryawanTabState createState() => _ProfilKaryawanTabState();
}

class ChildInputData {
  final TextEditingController nameCtrl = TextEditingController();
  DateTime? birthDate;
}

class _ProfilKaryawanTabState extends State<ProfilKaryawanTab> {
  bool _isEditing = false;

  DateTime? _birthDate;
  DateTime? _spouseBirthDate;
  final _nameCtrl = TextEditingController();
  final _birthPlaceCtrl = TextEditingController();
  final _ktpCtrl = TextEditingController();
  final _npwpCtrl = TextEditingController();
  final _addrKtpCtrl = TextEditingController();
  final _addrNowCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _spouseCtrl = TextEditingController();
  final _spouseBirthCtrl = TextEditingController();
  final _emerNameCtrl = TextEditingController();
  final _emerPhoneCtrl = TextEditingController();

  List<ChildInputData> _childrenInputs = [];
  String? _selectedReligion;
  String? _selectedEducation;
  String? _selectedGender;
  String _selectedStatus = 'Single';
  bool _isSaving = false;

  String? _profileImageUrl;
  bool _isUploadingPhoto = false;

  String _appVersion = ''; // versi aplikasi (dari pubspec.yaml)

  Future<void> _loadAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() => _appVersion = info.version); // tanpa build number
    } catch (_) {}
  }

  DateTime? _parseDateAman(String? dateStr) {
    if (dateStr == null || dateStr.trim().isEmpty || dateStr == 'null')
      return null;
    try {
      if (dateStr.contains('-')) {
        var parts = dateStr.split('-');
        if (parts.length == 3) {
          if (parts[2].length == 4) {
            return DateTime(
              int.parse(parts[2]),
              int.parse(parts[1]),
              int.parse(parts[0]),
            );
          } else if (parts[0].length == 4) {
            return DateTime(
              int.parse(parts[0]),
              int.parse(parts[1]),
              int.parse(parts[2]),
            );
          }
        }
      }
      return DateTime.tryParse(dateStr);
    } catch (e) {
      debugPrint("Gagal parse tanggal: $dateStr");
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _loadDataToForm();
    _loadAppVersion();
  }

  @override
  void didUpdateWidget(ProfilKaryawanTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.userData != oldWidget.userData) {
      _loadDataToForm();
    }
  }

  void _loadDataToForm() {
    _nameCtrl.text = widget.userData['full_name'] ?? '';
    _birthPlaceCtrl.text = widget.userData['birth_place'] ?? '';
    _religionCtrl_init();
    _genderCtrl_init();

    final edu = widget.userData['education'];
    if (['SMA/SMK', 'D3', 'S1', 'S2', 'S3'].contains(edu)) {
      _selectedEducation = edu;
    } else {
      _selectedEducation = null;
    }

    _ktpCtrl.text = widget.userData['ktp_number'] ?? '';
    _npwpCtrl.text = widget.userData['npwp_number'] ?? '';
    _addrKtpCtrl.text = widget.userData['address_ktp'] ?? '';
    _addrNowCtrl.text = widget.userData['address_now'] ?? '';
    _phoneCtrl.text = widget.userData['phone'] ?? '';
    _spouseCtrl.text = widget.userData['spouse_name'] ?? '';
    _spouseBirthCtrl.text = widget.userData['spouse_birth_date'] ?? '';
    _emerNameCtrl.text = widget.userData['emergency_name'] ?? '';
    _emerPhoneCtrl.text = widget.userData['emergency_phone'] ?? '';
    _selectedStatus = widget.userData['marital_status'] ?? 'Single';

    _profileImageUrl = widget.userData['photo_url'];

    _birthDate = _parseDateAman(widget.userData['birth_date']?.toString());
    _spouseBirthDate = _parseDateAman(
      widget.userData['spouse_birth_date']?.toString(),
    );

    _childrenInputs.clear();
    final rawChildren = widget.userData['children_data'];

    if (rawChildren != null && rawChildren.toString() != 'null') {
      try {
        List<dynamic> childrenList = [];
        if (rawChildren is List) {
          childrenList = rawChildren;
        } else if (rawChildren is String) {
          childrenList = jsonDecode(rawChildren);
        }

        for (var child in childrenList) {
          if (child is Map) {
            final ci = ChildInputData();
            ci.nameCtrl.text = child['name']?.toString() ?? '';
            ci.birthDate = _parseDateAman(child['birth_date']?.toString());

            _childrenInputs.add(ci);
          }
        }
      } catch (e) {
        debugPrint("Gagal load data anak: $e");
      }
    }

    if (mounted) setState(() {});
  }

  void _religionCtrl_init() {
    final rel = widget.userData['religion'];
    if ([
      'Islam',
      'Kristen Protestan',
      'Kristen Katolik',
      'Hindu',
      'Budha',
    ].contains(rel)) {
      _selectedReligion = rel;
    }
  }

  void _genderCtrl_init() {
    final gender = widget.userData['gender'];
    if (['Laki-laki', 'Perempuan'].contains(gender)) {
      _selectedGender = gender;
    } else {
      _selectedGender = null;
    }
  }

  Future<DateTime?> _pickDate(DateTime? initialDate) async {
    return await showDatePicker(
      context: context,
      initialDate: initialDate ?? DateTime(1990),
      firstDate: DateTime(1940),
      lastDate: DateTime.now(),
    );
  }

  /// Hapus foto lama dari bucket profile_photos berdasarkan URL-nya.
  /// Kalau gagal, hanya dicatat di log, tidak mengganggu proses upload.
  Future<void> _hapusFotoLama(String? oldUrl) async {
    if (oldUrl == null || oldUrl.isEmpty) return;

    try {
      final uri = Uri.parse(oldUrl);
      final segments = uri.pathSegments; // query "?v=..." otomatis terbuang
      final idx = segments.indexOf('profile_photos');
      if (idx == -1 || idx == segments.length - 1) return;

      final oldFileName = segments.sublist(idx + 1).join('/');

      await Supabase.instance.client.storage
          .from('profile_photos')
          .remove([oldFileName]);
    } catch (e) {
      debugPrint("Peringatan: gagal hapus foto lama: $e");
    }
  }

  Future<void> _uploadFotoProfil() async {
    final ImagePicker picker = ImagePicker();
    final XFile? image = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 512,
      maxHeight: 512,
    );

    if (image == null) return;

    setState(() => _isUploadingPhoto = true);

    try {
      // Simpan URL foto lama sebelum diganti
      final String? oldPhotoUrl =
          _profileImageUrl ?? widget.userData['photo_url'];

      Uint8List? bytes = await FlutterImageCompress.compressWithFile(
        image.path,
        minWidth: 800,
        minHeight: 800,
        quality: 70,
        format: CompressFormat.jpeg,
      );

      String fileExt = 'jpg';
      String contentType = 'image/jpeg';

      if (bytes == null) {
        bytes = await image.readAsBytes();
        fileExt = image.name.split('.').last.toLowerCase();
        contentType = image.mimeType ?? 'image/$fileExt';
      }

      final fileName =
          'profil_${widget.userData['id']}_${DateTime.now().millisecondsSinceEpoch}.$fileExt';

      await Supabase.instance.client.storage
          .from('profile_photos')
          .uploadBinary(
            fileName,
            bytes,
            fileOptions: FileOptions(contentType: contentType),
          );

      final imageUrl = Supabase.instance.client.storage
              .from('profile_photos')
              .getPublicUrl(fileName) +
          "?v=${DateTime.now().millisecondsSinceEpoch}";

      await Supabase.instance.client
          .from('employees')
          .update({'photo_url': imageUrl}).eq('id', widget.userData['id']);

      // Hapus foto lama SETELAH database berhasil diupdate
      await _hapusFotoLama(oldPhotoUrl);

      if (!mounted) return;
      setState(() => _profileImageUrl = imageUrl);

      widget.onProfileUpdated();

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Foto profil berhasil diperbarui!"),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("Gagal upload: $e"),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) setState(() => _isUploadingPhoto = false);
    }
  }

  Future<void> _simpanProfil() async {
    setState(() => _isSaving = true);
    try {
      List<Map<String, dynamic>> childrenJson = _childrenInputs
          .map(
            (c) => {
              'name': c.nameCtrl.text,
              'birth_date': c.birthDate != null
                  ? DateFormat('yyyy-MM-dd').format(c.birthDate!)
                  : null,
            },
          )
          .toList();

      await Supabase.instance.client.from('employees').update({
        'full_name': _nameCtrl.text,
        'birth_place': _birthPlaceCtrl.text,
        'birth_date': _birthDate != null
            ? DateFormat('yyyy-MM-dd').format(_birthDate!)
            : null,
        'gender': _selectedGender,
        'religion': _selectedReligion,
        'marital_status': _selectedStatus,
        'ktp_number': _ktpCtrl.text,
        'npwp_number': _npwpCtrl.text,
        'address_ktp': _addrKtpCtrl.text,
        'address_now': _addrNowCtrl.text,
        'phone': _phoneCtrl.text,
        'education': _selectedEducation,
        'spouse_name': _spouseCtrl.text,
        'spouse_birth_date': _spouseBirthDate != null
            ? DateFormat('yyyy-MM-dd').format(_spouseBirthDate!)
            : null,
        'children_data': childrenJson,
        'emergency_name': _emerNameCtrl.text,
        'emergency_phone': _emerPhoneCtrl.text,
      }).eq('id', widget.userData['id']);

      setState(() {
        _isEditing = false;
      });

      widget.onProfileUpdated();

      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Profil berhasil diperbarui!"),
            backgroundColor: Colors.green,
          ),
        );
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Error: $e"), backgroundColor: Colors.red),
        );
    } finally {
      setState(() => _isSaving = false);
    }
  }

  void _showChangePasswordDialog() {
    final newPassCtrl = TextEditingController();
    final confirmPassCtrl = TextEditingController();
    bool isUpdating = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15),
              ),
              title: const Row(
                children: [
                  Icon(Icons.lock_reset, color: Colors.blue),
                  SizedBox(width: 10),
                  Text("Ubah Password"),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: newPassCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: "Password Baru",
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 15),
                  TextField(
                    controller: confirmPassCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: "Konfirmasi Password Baru",
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: isUpdating ? null : () => Navigator.pop(context),
                  child: const Text(
                    "Batal",
                    style: TextStyle(color: Colors.grey),
                  ),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue.shade800,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: isUpdating
                      ? null
                      : () async {
                          final pass = newPassCtrl.text;
                          final conf = confirmPassCtrl.text;

                          if (pass.isEmpty || conf.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text("Password tidak boleh kosong!"),
                              ),
                            );
                            return;
                          }
                          if (pass != conf) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text("Password baru tidak cocok!"),
                              ),
                            );
                            return;
                          }
                          if (pass.length < 6) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text("Password minimal 6 karakter!"),
                              ),
                            );
                            return;
                          }

                          setDialogState(() => isUpdating = true);
                          try {
                            await Supabase.instance.client.auth.updateUser(
                              UserAttributes(password: pass),
                            );

                            if (mounted) {
                              Navigator.pop(context);
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text("Password berhasil diubah!"),
                                  backgroundColor: Colors.green,
                                ),
                              );
                            }
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text("Gagal mengubah password: $e"),
                                  backgroundColor: Colors.red,
                                ),
                              );
                            }
                          } finally {
                            if (mounted)
                              setDialogState(() => isUpdating = false);
                          }
                        },
                  child: isUpdating
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        )
                      : const Text("Simpan"),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // --- UPDATE: Mengubah struktur dari SingleChildScrollView -> Stack > Column ---
  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Container(
          height: 420,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                const Color(0xFF0D47A1),
                const Color(0xFF1E88E5),
                Colors.grey.shade100,
              ],
              stops: const [0.0, 0.45, 1.0],
            ),
          ),
        ),
        Column(
          children: [
            Container(
              padding: EdgeInsets.fromLTRB(
                20,
                MediaQuery.of(context).padding.top + 15,
                20,
                15,
              ),
              alignment: Alignment.centerLeft,
              child: const Text(
                "Profil Karyawan",
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  letterSpacing: 1,
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                child: Padding(
                  padding:
                      EdgeInsets.fromLTRB(16, 8, 16, _ruangMenuBawah(context)),
                  child: Column(
                    children: [
                      Card(
                        elevation: 10,
                        shadowColor: Colors.black.withValues(alpha: 0.3),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(20.0),
                          child: Column(
                            children: [
                              Stack(
                                alignment: Alignment.bottomRight,
                                children: [
                                  CircleAvatar(
                                    key: ValueKey(_profileImageUrl),
                                    radius: 50,
                                    backgroundColor: Colors.grey.shade300,
                                    backgroundImage: _profileImageUrl != null
                                        ? NetworkImage(_profileImageUrl!)
                                        : null,
                                    child: _profileImageUrl == null
                                        ? const Icon(
                                            Icons.person,
                                            size: 38,
                                            color: Colors.white,
                                          )
                                        : null,
                                  ),
                                  if (_isUploadingPhoto)
                                    const Positioned.fill(
                                      child: CircularProgressIndicator(),
                                    ),
                                  Positioned(
                                    bottom: 0,
                                    right: 0,
                                    child: GestureDetector(
                                      onTap: _isUploadingPhoto
                                          ? null
                                          : _uploadFotoProfil,
                                      child: Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: const BoxDecoration(
                                          color: Colors.blue,
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.camera_alt,
                                          color: Colors.white,
                                          size: 20,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 15),
                              Text(
                                _isEditing
                                    ? "Mode Edit Profil"
                                    : (widget.userData['full_name'] ?? '-'),
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                  color: _isEditing
                                      ? Colors.orange.shade800
                                      : Colors.black,
                                ),
                              ),
                              if (!_isEditing)
                                Text(
                                  widget.userData['nik'] ?? '-',
                                  style: const TextStyle(
                                    color: Colors.grey,
                                    fontSize: 15,
                                  ),
                                ),
                              const Divider(height: 30, thickness: 1),
                              Builder(
                                builder: (context) {
                                  String divisi = widget.userData['dept_name']
                                          ?.toString() ??
                                      '-';
                                  String jabatan = widget
                                          .userData['jabatan_name']
                                          ?.toString() ??
                                      '-';

                                  String rawJoinDate = widget
                                          .userData['join_date']
                                          ?.toString() ??
                                      '';
                                  String joinDateFormatted = "-";

                                  if (rawJoinDate.isNotEmpty &&
                                      rawJoinDate != 'null') {
                                    try {
                                      String datePart =
                                          rawJoinDate.contains('T')
                                              ? rawJoinDate.split('T')[0]
                                              : rawJoinDate.split(' ')[0];
                                      DateTime dt = DateTime.parse(datePart);
                                      joinDateFormatted =
                                          DateFormat('dd MMM yyyy', 'id_ID')
                                              .format(dt);
                                    } catch (e) {
                                      joinDateFormatted = rawJoinDate;
                                    }
                                  }

                                  return Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 8.0,
                                    ),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceEvenly,
                                      children: [
                                        Expanded(
                                          child: Column(
                                            children: [
                                              Text(
                                                "Divisi",
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: Colors.grey.shade500,
                                                  fontWeight: FontWeight.w500,
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                divisi,
                                                textAlign: TextAlign.center,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: Colors.grey.shade800,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Container(
                                          height: 25,
                                          width: 1,
                                          color: Colors.grey.shade300,
                                        ),
                                        Expanded(
                                          child: Column(
                                            children: [
                                              Text(
                                                "Jabatan",
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: Colors.grey.shade500,
                                                  fontWeight: FontWeight.w500,
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                jabatan,
                                                textAlign: TextAlign.center,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: Colors.grey.shade800,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Container(
                                          height: 25,
                                          width: 1,
                                          color: Colors.grey.shade300,
                                        ),
                                        Expanded(
                                          child: Column(
                                            children: [
                                              Text(
                                                "Join Date",
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: Colors.grey.shade500,
                                                  fontWeight: FontWeight.w500,
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                joinDateFormatted,
                                                textAlign: TextAlign.center,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: Colors.grey.shade800,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Card(
                        elevation: 2,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: Column(
                          children: [
                            ExpansionTile(
                              leading: const Icon(
                                Icons.person_outline,
                                color: Colors.blue,
                              ),
                              title: const Text(
                                "Data Diri",
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              maintainState: true,
                              childrenPadding: const EdgeInsets.all(16),
                              children: [
                                _buildField("Nama Lengkap", _nameCtrl),
                                _buildField("Tempat Lahir", _birthPlaceCtrl),
                                _buildDatePickerField(
                                  "Tanggal Lahir",
                                  _birthDate,
                                  () async {
                                    final picked = await _pickDate(_birthDate);
                                    if (picked != null)
                                      setState(() => _birthDate = picked);
                                  },
                                ),
                                _buildDropdown(
                                  "Jenis Kelamin",
                                  _selectedGender,
                                  ['Laki-laki', 'Perempuan'],
                                  (val) =>
                                      setState(() => _selectedGender = val),
                                ),
                                _buildDropdown(
                                  "Agama",
                                  _selectedReligion,
                                  [
                                    'Islam',
                                    'Kristen Protestan',
                                    'Kristen Katolik',
                                    'Hindu',
                                    'Budha',
                                    'Konghucu',
                                    'Lainnya',
                                  ],
                                  (val) =>
                                      setState(() => _selectedReligion = val),
                                ),
                                _buildField("Nomor KTP", _ktpCtrl),
                                _buildField("Nomor NPWP", _npwpCtrl),
                                _buildField(
                                  "Alamat Sesuai KTP",
                                  _addrKtpCtrl,
                                  maxLines: 2,
                                ),
                                _buildField(
                                  "Alamat Domisili",
                                  _addrNowCtrl,
                                  maxLines: 2,
                                ),
                                _buildField("Nomor HP", _phoneCtrl),
                                _buildDropdown(
                                  "Pendidikan Terakhir",
                                  _selectedEducation,
                                  ['SMA/SMK', 'D3', 'S1', 'S2', 'S3'],
                                  (val) =>
                                      setState(() => _selectedEducation = val),
                                ),
                              ],
                            ),
                            const Divider(height: 1),
                            ExpansionTile(
                              leading: const Icon(
                                Icons.family_restroom,
                                color: Colors.blue,
                              ),
                              title: const Text(
                                "Data Keluarga",
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              maintainState: true,
                              childrenPadding: const EdgeInsets.all(16),
                              children: [
                                _buildDropdown(
                                  "Status Pernikahan",
                                  _selectedStatus,
                                  ['Single', 'Menikah', 'Janda/Duda'],
                                  (val) =>
                                      setState(() => _selectedStatus = val!),
                                ),
                                if (_selectedStatus != 'Single') ...[
                                  _buildField("Nama Suami/Istri", _spouseCtrl),
                                  _buildDatePickerField(
                                    "Tanggal Lahir Suami/Istri",
                                    _spouseBirthDate,
                                    () async {
                                      final picked = await _pickDate(
                                        _spouseBirthDate,
                                      );
                                      if (picked != null)
                                        setState(
                                            () => _spouseBirthDate = picked);
                                    },
                                  ),
                                ],
                                const Divider(),
                                const Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    "Data Anak",
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                if (!_isEditing && _childrenInputs.isEmpty)
                                  const Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      "- Tidak ada data anak -",
                                      style: TextStyle(
                                        color: Colors.grey,
                                        fontStyle: FontStyle.italic,
                                      ),
                                    ),
                                  ),
                                ...List.generate(_childrenInputs.length,
                                    (index) {
                                  return Card(
                                    color: Colors.grey.shade50,
                                    margin: const EdgeInsets.only(bottom: 10),
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                        children: [
                                          Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.spaceBetween,
                                            children: [
                                              Text(
                                                "Anak ke-${index + 1}",
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  color: Colors.blue,
                                                ),
                                              ),
                                              if (_isEditing)
                                                InkWell(
                                                  onTap: () => setState(
                                                    () => _childrenInputs
                                                        .removeAt(
                                                      index,
                                                    ),
                                                  ),
                                                  child: const Icon(
                                                    Icons.remove_circle,
                                                    color: Colors.red,
                                                    size: 20,
                                                  ),
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 10),
                                          _buildField(
                                            "Nama Anak",
                                            _childrenInputs[index].nameCtrl,
                                          ),
                                          _buildDatePickerField(
                                            "Tanggal Lahir",
                                            _childrenInputs[index].birthDate,
                                            () async {
                                              final picked = await _pickDate(
                                                _childrenInputs[index]
                                                    .birthDate,
                                              );
                                              if (picked != null)
                                                setState(
                                                  () => _childrenInputs[index]
                                                      .birthDate = picked,
                                                );
                                            },
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                }),
                                if (_isEditing && _childrenInputs.length < 5)
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: TextButton.icon(
                                      icon:
                                          const Icon(Icons.add_circle_outline),
                                      label: const Text("Tambah Data Anak"),
                                      onPressed: () => setState(
                                        () => _childrenInputs
                                            .add(ChildInputData()),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            ExpansionTile(
                              leading: const Icon(
                                Icons.contact_emergency_outlined,
                                color: Colors.blue,
                              ),
                              title: const Text(
                                "Kontak Darurat",
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              childrenPadding: const EdgeInsets.all(16),
                              children: [
                                _buildField("Nama Kontak", _emerNameCtrl),
                                _buildField("Nomor HP", _emerPhoneCtrl),
                              ],
                            ),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              child: _buildActionButtons(),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      if (!_isEditing)
                        Builder(builder: (context) {
                          bool isFaceRegistered =
                              widget.userData['is_face_registered'] == true;

                          return Card(
                            elevation: 1,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(15),
                            ),
                            child: ListTile(
                              leading: Icon(
                                isFaceRegistered
                                    ? Icons.face_retouching_natural
                                    : Icons.face,
                                color: isFaceRegistered
                                    ? Colors.green
                                    : Colors.orange,
                              ),
                              title: Text(
                                isFaceRegistered
                                    ? "Update Data Wajah"
                                    : "Daftarkan Wajah (Wajib)",
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: isFaceRegistered
                                      ? Colors.green
                                      : Colors.orange.shade900,
                                ),
                              ),
                              subtitle: isFaceRegistered
                                  ? const Text("Data wajah sudah tersimpan",
                                      style: TextStyle(
                                          fontSize: 10, color: Colors.grey))
                                  : const Text(
                                      "Daftarkan wajah untuk keperluan absensi",
                                      style: TextStyle(
                                          fontSize: 10, color: Colors.red)),
                              trailing: const Icon(Icons.chevron_right,
                                  color: Colors.grey),
                              onTap: () async {
                                var cameraStatus =
                                    await Permission.camera.request();
                                if (!cameraStatus.isGranted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                          content:
                                              Text('Izin kamera diperlukan!')));
                                  return;
                                }

                                final cameras = await availableCameras();
                                final frontCamera = cameras.firstWhere(
                                  (cam) =>
                                      cam.lensDirection ==
                                      CameraLensDirection.front,
                                  orElse: () => cameras.first,
                                );

                                final bool? isRegistered = await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) =>
                                        RegisterFacePage(camera: frontCamera),
                                  ),
                                );

                                if (isRegistered == true) {
                                  setState(() {});
                                  widget.onProfileUpdated();
                                }
                              },
                            ),
                          );
                        }),
                      if (!_isEditing) const SizedBox(height: 10),
                      if (!_isEditing)
                        Card(
                          elevation: 1,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: ListTile(
                            leading: const Icon(
                              Icons.lock_outline,
                              color: Colors.red,
                            ),
                            title: const Text(
                              "Ubah Password",
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: Colors.red,
                              ),
                            ),
                            trailing: const Icon(
                              Icons.chevron_right,
                              color: Colors.grey,
                            ),
                            onTap: () {
                              _showChangePasswordDialog();
                            },
                          ),
                        ),
                      if (!_isEditing) const SizedBox(height: 10),
                      if (!_isEditing)
                        Card(
                          elevation: 1,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: ListTile(
                            leading:
                                const Icon(Icons.logout, color: Colors.red),
                            title: const Text(
                              "Logout",
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: Colors.red,
                              ),
                            ),
                            trailing: const Icon(
                              Icons.chevron_right,
                              color: Colors.grey,
                            ),
                            onTap: () {
                              showDialog(
                                context: context,
                                builder: (BuildContext dialogContext) {
                                  return AlertDialog(
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(15),
                                    ),
                                    title: const Row(
                                      children: [
                                        Icon(
                                          Icons.warning_amber_rounded,
                                          color: Colors.orange,
                                          size: 28,
                                        ),
                                        SizedBox(width: 10),
                                        Text("Konfirmasi"),
                                      ],
                                    ),
                                    content: const Text(
                                      "Apakah Anda yakin ingin keluar dari aplikasi?",
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () {
                                          Navigator.pop(dialogContext);
                                        },
                                        child: const Text(
                                          "Batal",
                                          style: TextStyle(
                                            color: Colors.grey,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      ElevatedButton(
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: Colors.red,
                                          foregroundColor: Colors.white,
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                        ),
                                        onPressed: () async {
                                          Navigator.pop(dialogContext);

                                          // Bersihkan fcm_token saat logout agar tidak bertabrakan
                                          try {
                                            await Supabase.instance.client
                                                .from('employees')
                                                .update({'fcm_token': null}).eq(
                                                    'id',
                                                    widget.userData['id']);
                                          } catch (e) {
                                            debugPrint("Gagal reset token: $e");
                                          }

                                          await Supabase.instance.client.auth
                                              .signOut();
                                          if (mounted) {
                                            Navigator.pushReplacementNamed(
                                              context,
                                              '/login',
                                            );
                                          }
                                        },
                                        child: const Text("Ya, Keluar"),
                                      ),
                                    ],
                                  );
                                },
                              );
                            },
                          ),
                        ),
                      if (_appVersion.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Center(
                          child: Text(
                            'Versi $_appVersion',
                            style: TextStyle(
                                fontSize: 11, color: Colors.grey.shade500),
                          ),
                        ),
                      ],
                      const SizedBox(height: 30),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildField(
    String label,
    TextEditingController controller, {
    int maxLines = 1,
  }) {
    if (!_isEditing) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 2,
              child: Text(
                label,
                style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
              ),
            ),
            Expanded(
              flex: 3,
              child: Text(
                controller.text.isEmpty ? '-' : controller.text,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 12,
          ),
        ),
      ),
    );
  }

  Widget _buildDropdown(
    String label,
    String? value,
    List<String> items,
    Function(String?) onChanged,
  ) {
    if (!_isEditing) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 2,
              child: Text(
                label,
                style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
              ),
            ),
            Expanded(
              flex: 3,
              child: Text(
                value ?? '-',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DropdownButtonFormField<String>(
        value: value,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        items: items
            .map((e) => DropdownMenuItem(value: e, child: Text(e)))
            .toList(),
        onChanged: onChanged,
      ),
    );
  }

  Widget _buildDatePickerField(
    String label,
    DateTime? date,
    VoidCallback onTap,
  ) {
    String dateStr = date != null ? DateFormat('dd-MM-yyyy').format(date) : "-";
    if (!_isEditing) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 2,
              child: Text(
                label,
                style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
              ),
            ),
            Expanded(
              flex: 3,
              child: Text(
                dateStr,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: onTap,
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 12,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(date != null ? dateStr : "Pilih Tanggal"),
              const Icon(Icons.calendar_today, size: 20, color: Colors.grey),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActionButtons() {
    return Padding(
      padding: const EdgeInsets.only(top: 15, bottom: 20),
      child: _isEditing
          ? Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      side: const BorderSide(color: Colors.red),
                      foregroundColor: Colors.red,
                    ),
                    onPressed: () {
                      setState(() => _isEditing = false);
                      _loadDataToForm();
                    },
                    child: const Text("Batal"),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green.shade700,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: _isSaving ? null : _simpanProfil,
                    child: _isSaving
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        : const Text(
                            "Simpan Perubahan",
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                  ),
                ),
              ],
            )
          : SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                icon: const Icon(Icons.edit),
                label: const Text(
                  "Update Data Profil",
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue.shade800,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: () {
                  setState(() => _isEditing = true);
                },
              ),
            ),
    );
  }
}

// ============================================================================
// --- HALAMAN PENGUMUMAN (NOTIFIKASI) ---
// ============================================================================
class PengumumanPage extends StatefulWidget {
  const PengumumanPage({Key? key}) : super(key: key);

  @override
  _PengumumanPageState createState() => _PengumumanPageState();
}

class _PengumumanPageState extends State<PengumumanPage> {
  Future<void> _deleteAnnouncement(int id) async {
    try {
      await Supabase.instance.client
          .from('announcements')
          .delete()
          .eq('id', id);

      Navigator.pop(context);
      setState(() {});

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Pengumuman berhasil dihapus"),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("Gagal menghapus: $e"),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  void _showDetailBottomSheet(Map<String, dynamic> item) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
          ),
          child: Container(
            padding: const EdgeInsets.all(24),
            constraints: BoxConstraints(
              minHeight: MediaQuery.of(context).size.height * 0.3,
              maxHeight: MediaQuery.of(context).size.height * 0.7,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 50,
                    height: 5,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  item['title'] ?? 'Tanpa Judul',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  item['created_at'] != null
                      ? DateFormat(
                          'dd-MM-yyyy, HH:mm',
                        ).format(DateTime.parse(item['created_at']).toLocal())
                      : '',
                  style: const TextStyle(color: Colors.grey, fontSize: 12),
                ),
                const Divider(height: 30),
                Expanded(
                  child: SingleChildScrollView(
                    child: Html(
                      // Mengubah \n menjadi <br> agar enter/baris baru terbaca
                      data: (item['content'] ?? 'Tidak ada deskripsi')
                          .replaceAll('\n', '<br>'),
                      style: {
                        "body": Style(
                          fontSize: FontSize(15.0),
                          lineHeight: LineHeight(1.5),
                          margin: Margins.zero,
                          padding: HtmlPaddings.zero,
                        ),
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.delete_outline),
                    label: const Text("Hapus Pemberitahuan"),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red.shade100,
                      foregroundColor: Colors.red.shade900,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                    ),
                    onPressed: () {
                      _deleteAnnouncement(item['id']);
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Pemberitahuan"),
        backgroundColor: Colors.blue.shade900,
        foregroundColor: Colors.white,
      ),
      body: FutureBuilder(
        future: Supabase.instance.client
            .from('announcements')
            .select()
            .eq('is_active', true)
            .order('created_at', ascending: false),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text("Error: ${snapshot.error}"));
          }
          if (!snapshot.hasData || (snapshot.data as List).isEmpty) {
            return const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.notifications_off_outlined,
                    size: 80,
                    color: Colors.grey,
                  ),
                  SizedBox(height: 16),
                  Text(
                    "Belum ada pemberitahuan.",
                    style: TextStyle(color: Colors.grey, fontSize: 16),
                  ),
                ],
              ),
            );
          }

          final list = snapshot.data as List;
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: list.length,
            separatorBuilder: (context, index) => const Divider(),
            itemBuilder: (context, i) {
              final item = list[i];

              // Membersihkan semua tag HTML (<...>) hanya untuk preview list
              String rawContent = item['content'] ?? '';
              String plainTextPreview =
                  rawContent.replaceAll(RegExp(r'<[^>]*>|&[^;]+;'), '');

              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: Colors.blue.shade50,
                  child: Icon(Icons.campaign, color: Colors.blue.shade900),
                ),
                title: Text(
                  item['title'] ?? 'Tanpa Judul',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  plainTextPreview, // Gunakan teks yang sudah dibersihkan
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => _showDetailBottomSheet(item),
              );
            },
          );
        },
      ),
    );
  }
}
