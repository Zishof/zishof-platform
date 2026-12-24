import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('seluruh installer .iss mengaktifkan CloseApplications=force, AppMutex, dan PrepareToInstall anti-file-lock', () {
    final dir = Directory('installer');
    expect(dir.existsSync(), isTrue);

    final expectedExePerIss = <String, String>{
      'albahjah.iss': 'ebisnis_albahjah.exe',
      'nahl.iss': 'ebisnis_nahl.exe',
      'mabda.iss': 'ebisnis_mabda.exe',
      'ebisnis.iss': 'ebisnis.exe',
      'inventory_sales.iss': 'ebisnis_inventory_sales.exe',
      'abchicken.iss': 'dkb.exe',
      'apotik.iss': 'ebisnis_apotik.exe',
      'emedik.iss': 'ebisnis_emedik.exe',
      'frozenfood.iss': 'ebisnis_frozenfood.exe',
      'petra.iss': 'ebisnis_petra.exe',
    };

    for (final entry in expectedExePerIss.entries) {
      final file = File('installer/${entry.key}');
      expect(file.existsSync(), isTrue, reason: 'Berkas ${entry.key} wajib ada');
      final isi = file.readAsStringSync();
      expect(isi, contains('AppMutex=Local\\ZishofPosAppMutex_'),
          reason: '${entry.key} wajib mendaftarkan AppMutex');
      expect(isi, contains('CloseApplications=force'),
          reason: '${entry.key} wajib mengaktifkan CloseApplications=force');
      expect(isi, contains('CloseApplicationsFilter=*.exe,*.dll'),
          reason: '${entry.key} wajib memantau *.exe dan *.dll termasuk camera_windows_plugin.dll');
      expect(isi, contains('function PrepareToInstall(var NeedsRestart: Boolean): String;'),
          reason: '${entry.key} wajib menutup proses aktif pada PrepareToInstall');
      expect(isi, contains('/F /T /IM ${entry.value}'),
          reason: '${entry.key} wajib menghentikan ${entry.value} sebelum ekstraksi file');
    }
  });
}
