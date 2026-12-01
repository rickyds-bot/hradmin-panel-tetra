import 'package:flutter/material.dart';
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class UpdateService {
  static Future<void> checkForUpdate(BuildContext context) async {
    try {
      final info = await PackageInfo.fromPlatform();
      final currentBuild = int.parse(info.buildNumber);

      final row = await Supabase.instance.client
          .from('app_versions')
          .select()
          .eq('platform', 'android')
          .eq('is_active', true)
          .order('build_number', ascending: false)
          .limit(1)
          .maybeSingle();

      if (row == null || row['build_number'] <= currentBuild) return;

      final force = currentBuild < (row['min_build_number'] as int);

      if (!context.mounted) return;
      showDialog(
        context: context,
        barrierDismissible: !force,
        builder: (_) => AlertDialog(
          title: Text('Update ${row['version_name']} tersedia'),
          content: Text(row['release_notes'] ?? ''),
          actions: [
            if (!force)
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Nanti'),
              ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                OtaUpdate()
                    .execute(row['apk_url'], destinationFilename: 'absensi.apk')
                    .listen((_) {});
              },
              child: const Text('Update sekarang'),
            ),
          ],
        ),
      );
    } catch (_) {
      // abaikan jika offline / gagal cek
    }
  }
}
