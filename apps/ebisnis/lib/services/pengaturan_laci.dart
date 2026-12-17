import 'package:shared_preferences/shared_preferences.dart';

/// Pengaturan Cash Drawer (Windows) & Printer Thermal Bluetooth/TCP (Android Tablet).
/// Disimpan device-level karena merupakan pengaturan fisik perangkat kasir ini.
class PengaturanLaci {
  PengaturanLaci._();
  static final PengaturanLaci instance = PengaturanLaci._();

  static const _kNamaPrinter = 'laci_nama_printer';
  static const _kPinAlternatif = 'laci_pin_alternatif';
  static const _kModePrinterMobile = 'printer_mobile_mode';
  static const _kAlamatBluetooth = 'printer_mobile_bt_address';
  static const _kNamaBluetooth = 'printer_mobile_bt_name';
  static const _kIpPrinterMobile = 'printer_mobile_ip';
  static const _kPortPrinterMobile = 'printer_mobile_port';
  static const _kBukaLaciMobile = 'printer_mobile_buka_laci';

  /// `null`/kosong = ikut printer default Windows (perilaku lama).
  String? namaPrinter;
  bool pinAlternatif = false;

  /// Mode cetak Android/Tablet: `'bluetooth'` (default), `'tcp'` (IP:9100), atau `'sistem'` (PDF/OS).
  String modePrinterMobile = 'bluetooth';
  String alamatBluetooth = '';
  String namaBluetooth = '';
  String ipPrinterMobile = '';
  int portPrinterMobile = 9100;
  bool bukaLaciMobile = false;

  bool get pakaiBluetoothLangsung => modePrinterMobile == 'bluetooth';
  bool get pakaiTcpLangsung =>
      modePrinterMobile == 'tcp' && ipPrinterMobile.trim().isNotEmpty;

  Future<void> muat() async {
    final sp = await SharedPreferences.getInstance();
    namaPrinter = sp.getString(_kNamaPrinter);
    pinAlternatif = sp.getBool(_kPinAlternatif) ?? false;
    modePrinterMobile = sp.getString(_kModePrinterMobile) ?? 'bluetooth';
    alamatBluetooth = sp.getString(_kAlamatBluetooth) ?? '';
    namaBluetooth = sp.getString(_kNamaBluetooth) ?? '';
    ipPrinterMobile = sp.getString(_kIpPrinterMobile) ?? '';
    portPrinterMobile = sp.getInt(_kPortPrinterMobile) ?? 9100;
    bukaLaciMobile = sp.getBool(_kBukaLaciMobile) ?? false;
  }

  Future<void> simpan({
    String? namaPrinter,
    required bool pinAlternatif,
    String? modePrinterMobile,
    String? alamatBluetooth,
    String? namaBluetooth,
    String? ipPrinterMobile,
    int? portPrinterMobile,
    bool? bukaLaciMobile,
  }) async {
    final sp = await SharedPreferences.getInstance();
    if (namaPrinter == null || namaPrinter.trim().isEmpty) {
      await sp.remove(_kNamaPrinter);
    } else {
      await sp.setString(_kNamaPrinter, namaPrinter.trim());
    }
    await sp.setBool(_kPinAlternatif, pinAlternatif);
    this.namaPrinter = namaPrinter;
    this.pinAlternatif = pinAlternatif;

    if (modePrinterMobile != null) {
      await sp.setString(_kModePrinterMobile, modePrinterMobile);
      this.modePrinterMobile = modePrinterMobile;
    }
    if (alamatBluetooth != null) {
      await sp.setString(_kAlamatBluetooth, alamatBluetooth.trim());
      this.alamatBluetooth = alamatBluetooth.trim();
    }
    if (namaBluetooth != null) {
      await sp.setString(_kNamaBluetooth, namaBluetooth.trim());
      this.namaBluetooth = namaBluetooth.trim();
    }
    if (ipPrinterMobile != null) {
      await sp.setString(_kIpPrinterMobile, ipPrinterMobile.trim());
      this.ipPrinterMobile = ipPrinterMobile.trim();
    }
    if (portPrinterMobile != null && portPrinterMobile > 0) {
      await sp.setInt(_kPortPrinterMobile, portPrinterMobile);
      this.portPrinterMobile = portPrinterMobile;
    }
    if (bukaLaciMobile != null) {
      await sp.setBool(_kBukaLaciMobile, bukaLaciMobile);
      this.bukaLaciMobile = bukaLaciMobile;
    }
  }
}
