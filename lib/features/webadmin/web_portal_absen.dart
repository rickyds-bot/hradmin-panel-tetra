import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'web_portal_common.dart';

class _LocStatus {
  final bool inRange;
  final String text;
  const _LocStatus(this.inRange, this.text);
}

/// Absen lewat browser: selfie + GPS (atau GPS saja), mengikuti "Mode Absen"
/// yang diatur admin. Mode "GPS + Wajah" hanya tersedia di aplikasi mobile.
class WebAbsenPage extends StatefulWidget {
  final Map<String, dynamic> userData;
  const WebAbsenPage({super.key, required this.userData});

  @override
  State<WebAbsenPage> createState() => _WebAbsenPageState();
}

class _WebAbsenPageState extends State<WebAbsenPage> {
  // Batas maksimal 1 sesi kerja (check-in -> check-out), sama dengan mobile
  static const Duration _maxSessionDuration = Duration(hours: 20);

  dynamic get _empId => widget.userData['id'];

  bool _busy = false;
  bool _loadingGps = true;
  String? _gpsError;
  Position? _pos;
  GoogleMapController? _map;
  MapType _mapType = MapType.normal;

  String _mode = 'face';
  bool _free = false;
  List<Map<String, dynamic>> _locations = [];
  List<Map<String, dynamic>> _history = [];
  bool _loadingHistory = true;

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _loadLocations();
    _loadHistory();
    _getLocation();
  }

  @override
  void dispose() {
    _map?.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- DATA
  Future<void> _loadSettings() async {
    try {
      final d = await Supabase.instance.client
          .from('employees')
          .select('attendance_mode, is_free_location')
          .eq('id', _empId)
          .single();
      if (!mounted) return;
      setState(() {
        _mode = (d['attendance_mode'] ?? 'face').toString();
        _free = d['is_free_location'] == true;
      });
    } catch (_) {}
  }

  Future<void> _loadLocations() async {
    try {
      final rows = await Supabase.instance.client
          .from('locations')
          .select('name, latitude, longitude, radius_meter');
      if (!mounted) return;
      setState(() => _locations = List<Map<String, dynamic>>.from(rows));
    } catch (_) {}
  }

  Future<void> _loadHistory() async {
    try {
      final rows = await Supabase.instance.client
          .from('attendance')
          .select()
          .eq('employee_id', _empId)
          .order('created_at', ascending: false)
          .limit(30);
      if (!mounted) return;
      setState(() {
        _history = List<Map<String, dynamic>>.from(rows);
        _loadingHistory = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingHistory = false);
    }
  }

  Future<void> _getLocation() async {
    setState(() {
      _loadingGps = true;
      _gpsError = null;
    });
    try {
      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        throw 'Izin lokasi ditolak. Izinkan lokasi untuk situs ini di pengaturan browser, lalu klik "Perbarui".';
      }
      final p = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      ).timeout(
        const Duration(seconds: 15),
        onTimeout: () =>
            throw 'Waktu tunggu GPS habis. Coba lagi di area dengan sinyal lebih baik.',
      );
      if (!mounted) return;
      setState(() {
        _pos = p;
        _loadingGps = false;
      });
      _map?.animateCamera(
          CameraUpdate.newLatLng(LatLng(p.latitude, p.longitude)));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _gpsError = e.toString();
        _loadingGps = false;
      });
    }
  }

  _LocStatus? _locStatus() {
    final p = _pos;
    if (p == null || _free || _locations.isEmpty) return null;
    double nearest = double.infinity;
    String nearestName = '-';
    for (final loc in _locations) {
      final lat = double.tryParse(loc['latitude'].toString());
      final lng = double.tryParse(loc['longitude'].toString());
      if (lat == null || lng == null) continue;
      final radius =
          double.tryParse(loc['radius_meter']?.toString() ?? '') ?? 50;
      final d = Geolocator.distanceBetween(p.latitude, p.longitude, lat, lng);
      if (d <= radius) {
        return _LocStatus(true,
            'Dalam radius: ${loc['name'] ?? '-'} (${d.toStringAsFixed(0)} m)');
      }
      if (d < nearest) {
        nearest = d;
        nearestName = (loc['name'] ?? '-').toString();
      }
    }
    if (nearest.isInfinite) return null;
    return _LocStatus(false,
        'Di luar radius. Terdekat: "$nearestName" (${nearest.toStringAsFixed(0)} m)');
  }

  // ------------------------------------------------------------ ABSEN
  Future<bool> _hasPunchToday(String tipe) async {
    final rows = await Supabase.instance.client
        .from('attendance')
        .select('created_at')
        .eq('employee_id', _empId)
        .ilike('status', tipe)
        .order('created_at', ascending: false)
        .limit(5);
    final now = DateTime.now();
    for (final row in rows) {
      if (row['created_at'] == null) continue;
      final t = DateTime.parse(row['created_at'].toString()).toLocal();
      if (t.year == now.year && t.month == now.month && t.day == now.day) {
        return true;
      }
    }
    return false;
  }

  // Validasi urutan absen berdasarkan record TERAKHIR (sesi), sama dengan mobile.
  Future<void> _validateAbsenRule(String tipe) async {
    final last = await Supabase.instance.client
        .from('attendance')
        .select('status, created_at')
        .eq('employee_id', _empId)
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
        throw 'Anda masih tercatat Check-In sejak ${portalFmtDate(lastAt!)} ${portalFmtTime(lastAt)}. Silakan Check-Out terlebih dahulu.';
      }
      if (await _hasPunchToday('check-in')) {
        throw 'Anda sudah melakukan CHECK-IN hari ini. Absen hanya dapat dilakukan 1 kali sehari.';
      }
    } else {
      if (!sessionOpen && await _hasPunchToday('check-out')) {
        throw 'Anda sudah melakukan CHECK-OUT hari ini. Absen hanya dapat dilakukan 1 kali sehari.';
      }
    }
  }

  Future<void> _absen(String tipe) async {
    setState(() => _busy = true);
    try {
      await _validateAbsenRule(tipe);

      final Position currentPos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      ).timeout(
        const Duration(seconds: 15),
        onTimeout: () =>
            throw 'Gagal mendapatkan lokasi GPS. Pastikan izin lokasi aktif untuk situs ini, lalu coba lagi.',
      );

      final empData = await Supabase.instance.client
          .from('employees')
          .select('attendance_mode, is_free_location')
          .eq('id', _empId)
          .single();

      final bool isFreeLocation = empData['is_free_location'] == true;
      final String mode = (empData['attendance_mode'] ?? 'face').toString();

      if (mode == 'face') {
        throw 'Akun Anda diatur wajib verifikasi wajah (liveness) yang hanya tersedia di aplikasi mobile. Silakan absen lewat aplikasi mobile, atau minta admin mengubah Mode Absen Anda.';
      }

      if (!isFreeLocation) {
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
          throw 'Anda di luar radius. Lokasi terdekat: "$nearestName" (${nearestDistance.toStringAsFixed(0)} m).';
        }
      }

      String? photoUrl;
      if (mode == 'photo_gps') {
        final Uint8List? raw = await Navigator.push<Uint8List>(
          context,
          MaterialPageRoute(builder: (_) => const WebSelfiePage()),
        );
        if (raw == null) return;

        final compressed = portalCompressJpg(raw);
        final fileName =
            '${_empId}_${DateTime.now().millisecondsSinceEpoch}.jpg';

        await Supabase.instance.client.storage
            .from('attendance_photos')
            .uploadBinary(
              fileName,
              compressed ?? raw,
              fileOptions: const FileOptions(contentType: 'image/jpeg'),
            );

        photoUrl = Supabase.instance.client.storage
            .from('attendance_photos')
            .getPublicUrl(fileName);
      }

      await Supabase.instance.client.from('attendance').insert({
        'employee_id': _empId,
        'status': tipe,
        'photo_url': photoUrl, // null untuk mode gps_only
        'latitude': currentPos.latitude,
        'longitude': currentPos.longitude,
      });

      await _loadHistory();
      if (!mounted) return;
      portalSnack(
        context,
        mode == 'photo_gps'
            ? 'Berhasil absen dengan foto & lokasi!'
            : 'Berhasil absen dengan lokasi GPS!',
      );
    } catch (e) {
      if (!mounted) return;
      portalSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------------- UI
  String _sapaan() {
    final jam = DateTime.now().hour;
    if (jam >= 4 && jam < 11) return 'Selamat Pagi,';
    if (jam >= 11 && jam < 15) return 'Selamat Siang,';
    if (jam >= 15 && jam < 18) return 'Selamat Sore,';
    return 'Selamat Malam,';
  }

  String get _modeLabel {
    switch (_mode) {
      case 'photo_gps':
        return 'Selfie + GPS';
      case 'gps_only':
        return 'GPS saja';
      default:
        return 'Verifikasi wajah (hanya di aplikasi mobile)';
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            children: [
              _buildHeader(),
              const SizedBox(height: 16),
              LayoutBuilder(builder: (context, c) {
                final bool wide = c.maxWidth >= 860;
                final right = Column(
                  children: [
                    _buildActionCard(),
                    const SizedBox(height: 16),
                    _buildHistoryCard(),
                  ],
                );
                if (wide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 3, child: _buildLocationCard()),
                      const SizedBox(width: 16),
                      Expanded(flex: 2, child: right),
                    ],
                  );
                }
                return Column(
                  children: [
                    right,
                    const SizedBox(height: 16),
                    _buildLocationCard(),
                  ],
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final photo = widget.userData['photo_url']?.toString() ?? '';
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Colors.blue.shade900, Colors.blue.shade500],
        ),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 12,
        spacing: 16,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: Colors.white24,
                backgroundImage:
                    photo.startsWith('http') ? NetworkImage(photo) : null,
                child: photo.startsWith('http')
                    ? null
                    : const Icon(Icons.person, color: Colors.white, size: 28),
              ),
              const SizedBox(width: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_sapaan(),
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 13, color: Colors.white70)),
                  const SizedBox(height: 2),
                  Text(
                    (widget.userData['full_name'] ?? 'User').toString(),
                    style: GoogleFonts.plusJakartaSans(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Colors.white),
                  ),
                ],
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              _LiveClock(
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: Colors.white),
              ),
              const SizedBox(height: 2),
              Text(portalFmtDateLong(DateTime.now()),
                  style: GoogleFonts.plusJakartaSans(
                      fontSize: 12, color: Colors.white70)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLocationCard() {
    final status = _locStatus();
    return PortalCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                  child: portalTitle('Lokasi Anda', icon: Icons.my_location)),
              TextButton.icon(
                onPressed: _loadingGps ? null : _getLocation,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Perbarui', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: 300,
              child: _pos == null
                  ? Container(
                      color: Colors.grey.shade100,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.all(16),
                      child: _loadingGps
                          ? const Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CircularProgressIndicator(),
                                SizedBox(height: 12),
                                Text('Mencari lokasi...',
                                    style: TextStyle(fontSize: 12)),
                              ],
                            )
                          : Text(
                              _gpsError ?? 'Lokasi belum tersedia.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.red),
                            ),
                    )
                  : Stack(
                      children: [
                        GoogleMap(
                          mapType: _mapType,
                          initialCameraPosition: CameraPosition(
                            target: LatLng(_pos!.latitude, _pos!.longitude),
                            zoom: 16,
                          ),
                          markers: {
                            Marker(
                              markerId: const MarkerId('me'),
                              position: LatLng(_pos!.latitude, _pos!.longitude),
                            ),
                          },
                          onMapCreated: (c) => _map = c,
                        ),
                        Positioned(
                          top: 10,
                          right: 10,
                          child: Card(
                            elevation: 2,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8)),
                            child: IconButton(
                              tooltip: _mapType == MapType.normal
                                  ? 'Satelit'
                                  : 'Peta normal',
                              icon: Icon(
                                _mapType == MapType.normal
                                    ? Icons.satellite_alt
                                    : Icons.map_outlined,
                                color: Colors.blue[800],
                              ),
                              onPressed: () => setState(() {
                                _mapType = _mapType == MapType.normal
                                    ? MapType.satellite
                                    : MapType.normal;
                              }),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
          if (_pos != null) ...[
            const SizedBox(height: 10),
            Text(
              'Akurasi lokasi ±${_pos!.accuracy.toStringAsFixed(0)} m'
              '${_pos!.accuracy > 100 ? '  (rendah, biasa terjadi di laptop tanpa GPS)' : ''}',
              style: const TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ],
          if (status != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color:
                    status.inRange ? Colors.green.shade50 : Colors.red.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: status.inRange
                        ? Colors.green.shade200
                        : Colors.red.shade200),
              ),
              child: Row(
                children: [
                  Icon(
                    status.inRange ? Icons.check_circle : Icons.warning_amber,
                    size: 16,
                    color: status.inRange ? Colors.green[700] : Colors.red[700],
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(status.text,
                        style: TextStyle(
                            fontSize: 12,
                            color: status.inRange
                                ? Colors.green[800]
                                : Colors.red[800])),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActionCard() {
    return PortalCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          portalTitle('Absensi', icon: Icons.fingerprint),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _chip(Icons.verified_user_outlined, _modeLabel),
              if (_free) _chip(Icons.public, 'Absen bebas lokasi'),
            ],
          ),
          const SizedBox(height: 14),
          if (_mode == 'face')
            Container(
              padding: const EdgeInsets.all(10),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: Colors.orange.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.orange.shade200),
              ),
              child: Text(
                'Akun Anda wajib verifikasi wajah, yang hanya tersedia di aplikasi mobile. Absen lewat browser aktif setelah admin mengubah Mode Absen Anda.',
                style: TextStyle(fontSize: 12, color: Colors.orange.shade900),
              ),
            ),
          _busy
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(8),
                    child: CircularProgressIndicator(),
                  ),
                )
              : Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => _absen('check-in'),
                        icon: const Icon(Icons.login, size: 18),
                        label: const Text('Check-In',
                            style: TextStyle(fontSize: 13)),
                        style: _btnStyle(Colors.green),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => _absen('check-out'),
                        icon: const Icon(Icons.logout, size: 18),
                        label: const Text('Check-Out',
                            style: TextStyle(fontSize: 13)),
                        style: _btnStyle(Colors.red),
                      ),
                    ),
                  ],
                ),
          const SizedBox(height: 10),
          Text(
            _mode == 'photo_gps'
                ? '*Check-In/Check-Out dilakukan di lokasi kerja (kecuali akun diatur bebas lokasi) dan wajib selfie.'
                : '*Check-In/Check-Out dilakukan di lokasi kerja (kecuali akun diatur bebas lokasi).',
            style: const TextStyle(fontSize: 11, color: Colors.black54),
          ),
        ],
      ),
    );
  }

  ButtonStyle _btnStyle(Color c) => ElevatedButton.styleFrom(
        backgroundColor: c,
        foregroundColor: Colors.white,
        elevation: 0,
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      );

  Widget _chip(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.blue.shade50,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.blue[800]),
          const SizedBox(width: 6),
          Text(text,
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Colors.blue[900])),
        ],
      ),
    );
  }

  Widget _buildHistoryCard() {
    return PortalCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          portalTitle('Riwayat Absensi', icon: Icons.history),
          const SizedBox(height: 8),
          if (_loadingHistory)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_history.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Belum ada riwayat absensi',
                  style: TextStyle(fontSize: 12, color: Colors.black54)),
            )
          else
            ..._history.map((row) {
              final t = DateTime.parse(row['created_at'].toString()).toLocal();
              final isIn = row['status'].toString().toLowerCase() == 'check-in';
              final c = isIn ? Colors.green.shade700 : Colors.red.shade700;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Icon(isIn ? Icons.login : Icons.logout, size: 16, color: c),
                    const SizedBox(width: 10),
                    Text(row['status'].toString().toUpperCase(),
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: c)),
                    const Spacer(),
                    Text(
                        '${kPortalHari[t.weekday - 1]}, ${portalFmtDate(t)}, ${portalFmtTime(t)}',
                        style: const TextStyle(
                            fontSize: 12, color: Colors.black87)),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _LiveClock extends StatefulWidget {
  final TextStyle style;
  const _LiveClock({required this.style});

  @override
  State<_LiveClock> createState() => _LiveClockState();
}

class _LiveClockState extends State<_LiveClock> {
  late final Timer _timer;
  late String _text;

  String _fmt() {
    String p(int n) => n.toString().padLeft(2, '0');
    final n = DateTime.now();
    return '${p(n.hour)}:${p(n.minute)}:${p(n.second)}';
  }

  @override
  void initState() {
    super.initState();
    _text = _fmt();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _text = _fmt());
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(_text, style: widget.style);
}

// =====================================================================
// Halaman ambil selfie (kamera browser). Mengembalikan byte JPEG/PNG.
// =====================================================================
class WebSelfiePage extends StatefulWidget {
  const WebSelfiePage({super.key});

  @override
  State<WebSelfiePage> createState() => _WebSelfiePageState();
}

class _WebSelfiePageState extends State<WebSelfiePage> {
  CameraController? _controller;
  List<CameraDescription> _cams = [];
  int _camIndex = 0;
  String? _error;
  bool _initializing = true;
  bool _switching = false;
  bool _taking = false;
  Uint8List? _captured;

  @override
  void initState() {
    super.initState();
    _init();
  }

  String _explain(Object e) {
    if (e is CameraException) {
      final code = e.code.toLowerCase();
      if (code.contains('denied') ||
          code.contains('notallowed') ||
          code.contains('permission') ||
          code.contains('security')) {
        return 'Izin kamera ditolak. Klik ikon kamera/gembok di address bar browser, pilih "Izinkan" untuk Kamera, lalu muat ulang halaman.';
      }
      if (code.contains('notfound')) {
        return 'Kamera tidak ditemukan pada perangkat ini.';
      }
      if (code.contains('notreadable')) {
        return 'Kamera sedang dipakai aplikasi lain. Tutup aplikasi tersebut lalu coba lagi.';
      }
      if (code.contains('notsupported')) {
        return 'Browser ini tidak mendukung kamera. Gunakan Chrome/Edge/Safari terbaru dan pastikan alamat situs diawali https://.';
      }
      return 'Kamera tidak dapat dibuka: ${e.description ?? e.code}\n'
          'Jika halaman dibuka dari dalam aplikasi lain (WhatsApp, Instagram, dsb), buka lewat Chrome atau Safari.';
    }
    return e.toString();
  }

  Future<void> _init() async {
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) throw 'Kamera tidak ditemukan pada perangkat ini.';
      _cams = cams;
      // Utamakan kamera depan (selfie); webcam laptop biasanya terdeteksi di sini
      int idx =
          cams.indexWhere((c) => c.lensDirection == CameraLensDirection.front);
      if (idx < 0) idx = 0;
      await _openCamera(idx);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _explain(e);
        _initializing = false;
        _switching = false;
      });
    }
  }

  Future<void> _openCamera(int index) async {
    final ctrl = CameraController(
      _cams[index],
      ResolutionPreset.medium,
      enableAudio: false,
    );
    await ctrl.initialize();
    if (!mounted) {
      await ctrl.dispose();
      return;
    }
    setState(() {
      _controller = ctrl;
      _camIndex = index;
      _initializing = false;
      _switching = false;
    });
  }

  // Ganti kamera (depan/belakang di HP, atau webcam eksternal di laptop)
  Future<void> _switchCamera() async {
    if (_cams.length < 2 || _switching || _taking) return;
    final old = _controller;
    setState(() {
      _switching = true;
      _controller = null;
    });
    await old?.dispose();
    try {
      await _openCamera((_camIndex + 1) % _cams.length);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _explain(e);
        _switching = false;
      });
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _capture() async {
    final c = _controller;
    if (c == null || _taking) return;
    setState(() => _taking = true);
    try {
      final f = await c.takePicture();
      final bytes = await f.readAsBytes();
      if (!mounted) return;
      setState(() {
        _captured = bytes;
        _taking = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _taking = false);
      portalSnack(context, 'Gagal mengambil foto: $e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Ambil Foto Absen', style: TextStyle(fontSize: 15)),
        actions: [
          if (_cams.length > 1 && _captured == null && _error == null)
            IconButton(
              tooltip: 'Ganti kamera',
              icon: const Icon(Icons.cameraswitch_outlined),
              onPressed: _switching ? null : _switchCamera,
            ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: _buildBody(),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 13)),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Kembali'),
            ),
          ],
        ),
      );
    }
    if (_initializing || _switching || _controller == null) {
      return const CircularProgressIndicator(color: Colors.white);
    }

    final captured = _captured;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: captured != null
                  ? Image.memory(captured, fit: BoxFit.contain)
                  : AspectRatio(
                      aspectRatio: _controller!.value.aspectRatio,
                      child: CameraPreview(_controller!),
                    ),
            ),
          ),
          const SizedBox(height: 16),
          if (captured == null)
            ElevatedButton.icon(
              onPressed: _taking ? null : _capture,
              icon: const Icon(Icons.camera_alt, size: 18),
              label: const Text('Ambil Foto', style: TextStyle(fontSize: 13)),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: Colors.black87,
                padding:
                    const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24)),
              ),
            )
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                OutlinedButton(
                  onPressed: () => setState(() => _captured = null),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white54),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 14),
                  ),
                  child: const Text('Ulangi', style: TextStyle(fontSize: 13)),
                ),
                const SizedBox(width: 12),
                ElevatedButton(
                  onPressed: () => Navigator.pop(context, captured),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue[700],
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 14),
                  ),
                  child: const Text('Gunakan Foto',
                      style: TextStyle(fontSize: 13)),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
