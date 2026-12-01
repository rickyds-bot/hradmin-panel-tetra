import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'web_portal_absen.dart';
import 'web_portal_pengajuan.dart';
import 'web_portal_profil.dart';
import 'web_ruang_meeting_page.dart';

class _NavItem {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  const _NavItem(this.icon, this.selectedIcon, this.label);
}

/// Portal web untuk user biasa (non-admin): Absen, Pengajuan, Booking, Profil.
class WebPortalShell extends StatefulWidget {
  final VoidCallback onLogout;
  const WebPortalShell({super.key, required this.onLogout});

  @override
  State<WebPortalShell> createState() => _WebPortalShellState();
}

class _WebPortalShellState extends State<WebPortalShell> {
  static const List<_NavItem> _items = [
    _NavItem(Icons.fingerprint, Icons.fingerprint, 'Absen'),
    _NavItem(Icons.assignment_outlined, Icons.assignment, 'Pengajuan'),
    _NavItem(Icons.event_available_outlined, Icons.event_available, 'Booking'),
    _NavItem(Icons.person_outline, Icons.person, 'Profile'),
  ];

  late Future<Map<String, dynamic>?> _future;
  Map<String, dynamic>? _user; // data terbaru setelah profil diperbarui
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _future = _loadEmployee();
  }

  Future<Map<String, dynamic>?> _loadEmployee() async {
    final email = Supabase.instance.client.auth.currentUser?.email;
    if (email == null) return null;
    final row = await Supabase.instance.client
        .from('employees')
        .select('*')
        .eq('email', email)
        .maybeSingle();
    return row == null ? null : Map<String, dynamic>.from(row);
  }

  Future<void> _refreshUser() async {
    try {
      final u = await _loadEmployee();
      if (u != null && mounted) setState(() => _user = u);
    } catch (_) {}
  }

  Widget _page(Map<String, dynamic> user) {
    switch (_index) {
      case 0:
        return WebAbsenPage(userData: user);
      case 1:
        return WebPengajuanPage(userData: user);
      case 2:
        return const WebRuangMeetingPage(isAdmin: false);
      default:
        return WebProfilPage(
          userData: user,
          onProfileUpdated: _refreshUser,
          onLogout: widget.onLogout,
        );
    }
  }

  Widget _message(String text, {bool retry = false}) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(text,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: Colors.red)),
              const SizedBox(height: 16),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (retry)
                    ElevatedButton(
                      onPressed: () => setState(() {
                        _user = null;
                        _future = _loadEmployee();
                      }),
                      child: const Text('Coba lagi'),
                    ),
                  if (retry) const SizedBox(width: 12),
                  TextButton(
                      onPressed: widget.onLogout, child: const Text('Logout')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Scaffold(
              body: Center(child: CircularProgressIndicator()));
        }
        if (snap.hasError) {
          return _message('Gagal memuat data karyawan:\n${snap.error}',
              retry: true);
        }
        final user = _user ?? snap.data;
        if (user == null) {
          return _message(
              'Data karyawan untuk akun ini belum ditemukan. Hubungi admin.');
        }
        if (user['is_active'] == false) {
          return _message(
              'Akun Anda non-aktif atau menunggu aktivasi admin. Hubungi admin.');
        }
        return _buildScaffold(user);
      },
    );
  }

  Widget _buildScaffold(Map<String, dynamic> user) {
    final name = (user['full_name'] ?? '').toString();

    final appBar = AppBar(
      backgroundColor: Colors.blue[800],
      foregroundColor: Colors.white,
      elevation: 0,
      title: Text(
        'Portal Tetra  •  ${_items[_index].label}',
        style: GoogleFonts.plusJakartaSans(
            fontSize: 15, fontWeight: FontWeight.bold),
      ),
      actions: [
        if (name.isNotEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(name, style: const TextStyle(fontSize: 13)),
            ),
          ),
        IconButton(
          tooltip: 'Logout',
          icon: const Icon(Icons.logout),
          onPressed: widget.onLogout,
        ),
      ],
    );

    return LayoutBuilder(builder: (context, c) {
      final bool wide = c.maxWidth >= 800;
      if (wide) {
        return Scaffold(
          appBar: appBar,
          body: Row(
            children: [
              NavigationRail(
                selectedIndex: _index,
                onDestinationSelected: (i) => setState(() => _index = i),
                extended: c.maxWidth >= 1100,
                labelType: c.maxWidth >= 1100
                    ? NavigationRailLabelType.none
                    : NavigationRailLabelType.all,
                backgroundColor: Colors.white,
                destinations: _items
                    .map((n) => NavigationRailDestination(
                          icon: Icon(n.icon),
                          selectedIcon: Icon(n.selectedIcon),
                          label: Text(n.label),
                        ))
                    .toList(),
              ),
              const VerticalDivider(width: 1, thickness: 1),
              Expanded(child: _page(user)),
            ],
          ),
        );
      }
      return Scaffold(
        appBar: appBar,
        body: _page(user),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (i) => setState(() => _index = i),
          destinations: _items
              .map((n) => NavigationDestination(
                    icon: Icon(n.icon),
                    selectedIcon: Icon(n.selectedIcon),
                    label: n.label,
                  ))
              .toList(),
        ),
      );
    });
  }
}
