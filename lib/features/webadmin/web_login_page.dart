import 'dart:async'; // Tambahkan ini untuk menggunakan StreamSubscription
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../auth/register_page.dart';
import 'web_auth_gate.dart';
//import 'package:mobile_absensi/features/core/utils/app_logger.dart';

class WebLoginPage extends StatefulWidget {
  const WebLoginPage({super.key});

  @override
  State<WebLoginPage> createState() => _WebLoginPageState();
}

class _WebLoginPageState extends State<WebLoginPage> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isLoading = false;
  bool _obscurePassword = true;
  bool _registering = false; // abaikan event sesi saat halaman Daftar terbuka

  // Tambahkan variabel untuk memantau status sesi
  late final StreamSubscription<AuthState> _authStateSubscription;

  @override
  void initState() {
    super.initState();

    // Dengarkan status otentikasi saat halaman ini pertama kali dimuat (saat refresh)
    _authStateSubscription =
        Supabase.instance.client.auth.onAuthStateChange.listen((data) {
      if (_registering) return;
      final AuthChangeEvent event = data.event;
      final Session? session = data.session;

      // Jika sistem mendeteksi ada sesi yang masih aktif (dari Local Storage browser)
      if (event == AuthChangeEvent.initialSession ||
          event == AuthChangeEvent.signedIn) {
        if (session != null) {
          if (mounted) {
            // Langsung alihkan ke halaman Dashboard tanpa harus login ulang
            Navigator.of(context).pushReplacement(
              MaterialPageRoute(builder: (context) => const WebAuthGate()),
            );
          }
        }
      }
    });
  }

  @override
  void dispose() {
    // Wajib hentikan pantauan stream saat berpindah halaman agar tidak error
    _authStateSubscription.cancel();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _openRegister() async {
    _registering = true;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (context) => RegisterPage()),
    );
    _registering = false;
    if (!mounted) return;
    // Kalau konfirmasi email nonaktif, user langsung punya sesi setelah daftar
    if (Supabase.instance.client.auth.currentSession != null) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (context) => const WebAuthGate()),
      );
    }
  }

  Future<void> _loginAdmin() async {
    setState(() => _isLoading = true);

    try {
      final response = await Supabase.instance.client.auth.signInWithPassword(
        email: _emailController.text.trim(),
        password: _passwordController.text,
      );

      if (response.user != null) {
        //await AppLogger.log(
        //  activity: 'Admin berhasil login ke sistem',
        //  module: 'Autentikasi Web',
        //);

        if (mounted) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (context) => const WebAuthGate()),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: ${e.toString()}'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color.fromARGB(255, 3, 52, 158),
      body: Center(
        child: SizedBox(
          width: 360,
          child: Card(
            elevation: 3,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Memuat Logo dari folder assets/images/logo_tetra.png
                  Center(
                    child: SizedBox(
                      height: 48,
                      child: Image.asset(
                        'assets/images/logo_tetra.png',
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) {
                          // Fallback jika aset belum terbaca / belum ada
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.blue[900],
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'TETRA',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 2,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  //const SizedBox(height: 14),
                  //const Text(
                  //  '--- Portal Web Tetra ---',
                  //  textAlign: TextAlign.center,
                  //  style: TextStyle(
                  //    fontSize: 14,
                  //    fontWeight: FontWeight.w600,
                  //    color: Colors.grey,
                  //  ),
                  //),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _emailController,
                    style: const TextStyle(fontSize: 13),
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      labelStyle: TextStyle(fontSize: 12),
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.email, size: 18),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _passwordController,
                    obscureText: _obscurePassword,
                    style: const TextStyle(fontSize: 13),
                    onSubmitted: (_) {
                      if (!_isLoading) _loginAdmin();
                    },
                    decoration: InputDecoration(
                      labelText: 'Password',
                      labelStyle: const TextStyle(fontSize: 12),
                      border: const OutlineInputBorder(),
                      prefixIcon: const Icon(Icons.lock, size: 18),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      suffixIcon: IconButton(
                        tooltip: _obscurePassword
                            ? 'Tampilkan password'
                            : 'Sembunyikan password',
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                          size: 18,
                        ),
                        onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      backgroundColor: Colors.blue[800],
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                    onPressed: _isLoading ? null : _loginAdmin,
                    child: _isLoading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        : const Text(
                            'Login',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _isLoading ? null : _openRegister,
                    child: const Text(
                      'Belum punya akun? Daftar Baru',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
