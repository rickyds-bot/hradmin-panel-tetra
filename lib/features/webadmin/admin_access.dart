import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/material.dart';

/// Hak akses admin web dashboard.
///
/// Akun di [viewOnlyEmails] hanya boleh melihat data & export laporan.
/// Semua tombol edit/update/hapus/approve di-grey (disabled), dan fungsi
/// penyimpanannya juga diblokir lewat [denyIfViewOnly].
/// Akun admin lain (mis. admin1@tetra.co.id) punya akses penuh.
class AdminAccess {
  /// Email admin yang HANYA BISA VIEW & EXPORT.
  static const List<String> viewOnlyEmails = [
    'admin@tetra.co.id',
  ];

  static String? get _email =>
      Supabase.instance.client.auth.currentUser?.email?.trim().toLowerCase();

  /// true = boleh edit / update / hapus / approve.
  /// Jika sesi tidak ada, otomatis false (aman).
  static bool get canEdit {
    final email = _email;
    if (email == null || email.isEmpty) return false;
    return !viewOnlyEmails.contains(email);
  }

  static bool get isViewOnly => !canEdit;

  /// Panggil di awal fungsi yang mengubah data.
  /// Return true (dan tampilkan pesan) jika user tidak punya akses edit.
  static bool denyIfViewOnly(BuildContext context) {
    if (canEdit) return false;
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Akun ini hanya memiliki akses lihat & export.'),
          backgroundColor: Colors.orange,
        ),
      );
    }
    return true;
  }
}
