package id.zishof.ebisnis

import android.Manifest
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedReader
import java.io.File
import java.io.FileNotFoundException
import java.io.InputStreamReader
import java.util.UUID

class MainActivity: FlutterActivity() {
    private val backupChannel = "id.zishof.ebisnis/persistent_transaction_backup"
    private val biometricChannel = "ais_mobile/biometric_capture"
    private val bluetoothPrinterChannel = "id.zishof.ebisnis/bluetooth_printer"
    private val apkUpdaterChannel = "id.zishof.ebisnis/apk_updater"

    private val reqBluetoothPerm = 4102
    private var pendingBtPermResult: MethodChannel.Result? = null
    private val sppUuid: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, backupChannel)
            .setMethodCallHandler { call, result ->
                val requestedName = call.argument<String>("fileName") ?: "transaksi-pos-backup.jsonl"
                // Setiap product flavor mempunyai applicationId berbeda. Prefix
                // mencegah arsip Al-Bahjah bercampur dengan Apotik/eMedik.
                val fileName = "${applicationContext.packageName}-$requestedName"
                try {
                    when (call.method) {
                        "append" -> {
                            val line = call.argument<String>("line") ?: ""
                            appendPersistentBackup(fileName, line)
                            result.success(null)
                        }
                        "read" -> result.success(readPersistentBackup(fileName))
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("BACKUP_IO", e.message, null)
                }
            }

        // Sensor biometrik bawaan Android (BiometricPrompt) hanya boleh
        // mengautentikasi pemilik perangkat. Sensor tersebut tidak dapat
        // mengekspor template sidik jari member lain untuk dicocokkan di AIS.
        // Channel ini sengaja fail-closed sampai integrator memasang SDK
        // scanner USB/OTG dan/atau face embedding + liveness yang disetujui.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, biometricChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "capabilities" -> result.success(mapOf(
                        "fingerprint" to false,
                        "face" to false,
                        "fingerprint_provider" to null,
                        "face_provider" to null,
                        "reason" to "Scanner biometrik eksternal USB/OTG dan SDK vendor belum dipasang pada build Android ini. BiometricPrompt bawaan tidak digunakan untuk membaca biometrik member lain."
                    ))
                    "captureProbe" -> result.error(
                        "BIOMETRIC_VENDOR_SDK_REQUIRED",
                        "Pasang scanner eksternal USB/OTG beserta SDK vendor, atau provider kamera face-liveness, lalu integrasikan hasil template ke channel ais_mobile/biometric_capture.",
                        mapOf("modality" to call.argument<String>("modality"))
                    )
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, bluetoothPrinterChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "ensurePermissions" -> ensureBluetoothPermissions(result)
                    "openBluetoothSettings" -> {
                        try {
                            val intent = Intent(Settings.ACTION_BLUETOOTH_SETTINGS)
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("BT_SETTINGS_ERR", e.message, null)
                        }
                    }
                    "getPairedDevices" -> {
                        if (!hasBluetoothPermissions()) {
                            result.error(
                                "BT_PERMISSION_DENIED",
                                "Izin Bluetooth belum diberikan. Ketuk tombol Muat / Izinkan Bluetooth terlebih dahulu.",
                                null
                            )
                            return@setMethodCallHandler
                        }
                        val adapter = resolveBluetoothAdapter()
                        if (adapter == null) {
                            result.error("BT_UNAVAILABLE", "Perangkat ini tidak mendukung Bluetooth.", null)
                            return@setMethodCallHandler
                        }
                        if (!adapter.isEnabled) {
                            result.error("BT_DISABLED", "Bluetooth di Tablet sedang tidak aktif. Nyalakan Bluetooth terlebih dahulu.", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val bonded = adapter.bondedDevices ?: emptySet<BluetoothDevice>()
                            val list = bonded.map { dev ->
                                val major = dev.bluetoothClass?.majorDeviceClass ?: 0
                                val isImaging = major == BluetoothClass.Device.Major.IMAGING
                                mapOf(
                                    "name" to (dev.name ?: "Perangkat Bluetooth"),
                                    "address" to (dev.address ?: ""),
                                    "majorClass" to major,
                                    "isImaging" to isImaging
                                )
                            }.sortedWith(
                                compareByDescending<Map<String, Any>> { it["isImaging"] as Boolean }
                                    .thenBy { (it["name"] as String).lowercase() }
                            )
                            result.success(list)
                        } catch (se: SecurityException) {
                            result.error("BT_SECURITY", "Akses perangkat Bluetooth ditolak sistem: ${se.message}", null)
                        } catch (e: Exception) {
                            result.error("BT_LIST_ERR", e.message, null)
                        }
                    }
                    "isBonded" -> {
                        val address = call.argument<String>("address")?.trim() ?: ""
                        if (address.isEmpty()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        if (!hasBluetoothPermissions()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val adapter = resolveBluetoothAdapter()
                        val dev = if (adapter == null) null else try {
                            adapter.getRemoteDevice(address)
                        } catch (_: Exception) { null }
                        if (dev == null) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        result.success(dev.bondState == BluetoothDevice.BOND_BONDED)
                    }
                    "pairDevice" -> {
                        // Memasang (pair/bond) printer dari dalam aplikasi supaya
                        // kasir tidak perlu keluar ke Pengaturan Bluetooth tablet.
                        val address = call.argument<String>("address")?.trim() ?: ""
                        if (address.isEmpty()) {
                            result.error("BT_INVALID_ARGS", "Alamat MAC printer kosong.", null)
                            return@setMethodCallHandler
                        }
                        if (!hasBluetoothPermissions()) {
                            result.error("BT_PERMISSION_DENIED", "Izin Bluetooth belum diberikan.", null)
                            return@setMethodCallHandler
                        }
                        val adapter = resolveBluetoothAdapter()
                        if (adapter == null || !adapter.isEnabled) {
                            result.error("BT_DISABLED", "Bluetooth sedang tidak aktif di Tablet.", null)
                            return@setMethodCallHandler
                        }
                        Thread {
                            try {
                                try { adapter.cancelDiscovery() } catch (_: Exception) {}
                                val device = adapter.getRemoteDevice(address)
                                if (device.bondState == BluetoothDevice.BOND_BONDED) {
                                    runOnUiThread { result.success(true) }
                                    return@Thread
                                }
                                val mulai = try { device.createBond() } catch (_: Exception) { false }
                                var tunggu = 0
                                while (tunggu < 200) {
                                    if (device.bondState == BluetoothDevice.BOND_BONDED) {
                                        runOnUiThread { result.success(true) }
                                        return@Thread
                                    }
                                    if (device.bondState == BluetoothDevice.BOND_NONE && tunggu > 25 && !mulai) break
                                    Thread.sleep(150)
                                    tunggu++
                                }
                                val terpasang = device.bondState == BluetoothDevice.BOND_BONDED
                                if (terpasang) {
                                    runOnUiThread { result.success(true) }
                                } else {
                                    runOnUiThread {
                                        result.error(
                                            "BT_PAIR_FAILED",
                                            "Gagal memasang printer. Pastikan printer menyala dan dekat tablet, lalu coba lagi (atau pasang lewat Pengaturan Bluetooth tablet, biasanya PIN 0000 / 1234).",
                                            null
                                        )
                                    }
                                }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error("BT_PAIR_FAILED", "Gagal memasang printer: ${e.message}", null)
                                }
                            }
                        }.start()
                    }
                    "testConnection" -> {
                        // Uji sambung tanpa mengirim data cetak: memastikan
                        // printer benar-benar bisa dihubungi sebelum kasir
                        // mencetak struk pelanggan.
                        val address = call.argument<String>("address")?.trim() ?: ""
                        if (address.isEmpty()) {
                            result.error("BT_INVALID_ARGS", "Alamat MAC printer kosong.", null)
                            return@setMethodCallHandler
                        }
                        if (!hasBluetoothPermissions()) {
                            result.error("BT_PERMISSION_DENIED", "Izin Bluetooth belum diberikan.", null)
                            return@setMethodCallHandler
                        }
                        val adapter = resolveBluetoothAdapter()
                        if (adapter == null || !adapter.isEnabled) {
                            result.error("BT_DISABLED", "Bluetooth sedang tidak aktif di Tablet.", null)
                            return@setMethodCallHandler
                        }
                        Thread {
                            var socket: BluetoothSocket? = null
                            try {
                                try { adapter.cancelDiscovery() } catch (_: SecurityException) {}
                                val device = adapter.getRemoteDevice(address)
                                if (device.bondState != BluetoothDevice.BOND_BONDED) {
                                    runOnUiThread {
                                        result.error(
                                            "BT_NOT_PAIRED",
                                            "Printer belum terpasang (pair) di tablet ini. Pasang dulu lewat tombol Pasang Printer atau Pengaturan Bluetooth tablet (PIN 0000/1234).",
                                            null
                                        )
                                    }
                                    return@Thread
                                }
                                socket = sambungPrinter(device, 12000)
                                runOnUiThread { result.success(true) }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error("BT_CONNECT_FAILED", pesanGagalSambung(e, address), null)
                                }
                            } finally {
                                try { socket?.close() } catch (_: Exception) {}
                            }
                        }.start()
                    }
                    "printBytes" -> {
                        val address = call.argument<String>("address")?.trim() ?: ""
                        val bytes = call.argument<ByteArray>("bytes")
                        if (address.isEmpty() || bytes == null || bytes.isEmpty()) {
                            result.error("BT_INVALID_ARGS", "Alamat MAC printer atau data cetak kosong.", null)
                            return@setMethodCallHandler
                        }
                        if (!hasBluetoothPermissions()) {
                            result.error("BT_PERMISSION_DENIED", "Izin koneksi Bluetooth belum diberikan.", null)
                            return@setMethodCallHandler
                        }
                        val adapter = resolveBluetoothAdapter()
                        if (adapter == null || !adapter.isEnabled) {
                            result.error("BT_DISABLED", "Bluetooth sedang tidak aktif di Tablet.", null)
                            return@setMethodCallHandler
                        }
                        Thread {
                            var socket: BluetoothSocket? = null
                            try {
                                try { adapter.cancelDiscovery() } catch (_: SecurityException) {}
                                val device = adapter.getRemoteDevice(address)
                                if (device.bondState != BluetoothDevice.BOND_BONDED) {
                                    runOnUiThread {
                                        result.error(
                                            "BT_NOT_PAIRED",
                                            "Printer belum terpasang (pair) di tablet ini. Pasang dulu lewat tombol Pasang Printer atau Pengaturan Bluetooth tablet (PIN biasanya 0000 / 1234).",
                                            null
                                        )
                                    }
                                    return@Thread
                                }
                                socket = sambungPrinter(device, 12000)
                                val out = socket.outputStream
                                var offset = 0
                                val chunkSize = 512
                                while (offset < bytes.size) {
                                    val len = minOf(chunkSize, bytes.size - offset)
                                    out.write(bytes, offset, len)
                                    out.flush()
                                    offset += len
                                    if (offset < bytes.size) {
                                        Thread.sleep(25)
                                    }
                                }
                                // Printer thermal 58mm (mis. RPP02N) punya buffer
                                // kecil; beri jeda sebelum soket ditutup agar sisa
                                // baris terakhir tidak terpotong di tengah jalan.
                                Thread.sleep(650)
                                runOnUiThread { result.success(true) }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error(
                                        "BT_PRINT_FAILED",
                                        pesanGagalSambung(e, address),
                                        null
                                    )
                                }
                            } finally {
                                try { socket?.close() } catch (_: Exception) {}
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, apkUpdaterChannel)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "getCacheUpdateDir" -> {
                            val dir = File(applicationContext.cacheDir, "apk_updates")
                            if (!dir.exists()) dir.mkdirs()
                            result.success(dir.absolutePath)
                        }
                        "canInstallPackages" -> {
                            val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                packageManager.canRequestPackageInstalls()
                            } else {
                                true
                            }
                            result.success(allowed)
                        }
                        "openInstallPermissionSettings" -> {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                val intent = Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:${applicationContext.packageName}")
                                )
                                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                startActivity(intent)
                            }
                            result.success(true)
                        }
                        "installApk" -> {
                            val filePath = call.argument<String>("filePath")?.trim() ?: ""
                            if (filePath.isEmpty()) {
                                result.error("APK_INVALID_PATH", "Lokasi berkas APK kosong.", null)
                                return@setMethodCallHandler
                            }
                            val apkFile = File(filePath)
                            if (!apkFile.exists() || !apkFile.isFile) {
                                result.error("APK_NOT_FOUND", "Berkas APK pembaruan tidak ditemukan.", null)
                                return@setMethodCallHandler
                            }
                            val baseDir = File(applicationContext.cacheDir, "apk_updates").canonicalFile
                            val targetCanonical = apkFile.canonicalFile
                            if (!targetCanonical.path.startsWith(baseDir.path)) {
                                result.error("APK_OUTSIDE_CACHE", "Berkas APK berada di luar direktori cache pembaruan.", null)
                                return@setMethodCallHandler
                            }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                                !packageManager.canRequestPackageInstalls()
                            ) {
                                result.error(
                                    "APK_PERMISSION_REQUIRED",
                                    "Izin pemasangan pembaruan aplikasi belum diaktifkan di pengaturan tablet.",
                                    null
                                )
                                return@setMethodCallHandler
                            }
                            val apkUri: Uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                                Uri.parse("content://${applicationContext.packageName}.apk_updater_provider/${Uri.encode(targetCanonical.name)}")
                            } else {
                                Uri.fromFile(targetCanonical)
                            }
                            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(apkUri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(installIntent)
                            result.success(true)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("APK_UPDATER_ERR", e.message, null)
                }
            }
    }

    private fun resolveBluetoothAdapter(): BluetoothAdapter? {
        val mgr = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        @Suppress("DEPRECATION")
        return mgr?.adapter ?: BluetoothAdapter.getDefaultAdapter()
    }

    /**
     * Membuka soket RFCOMM dengan batas waktu. [BluetoothSocket.connect]
     * Android tidak punya parameter timeout dan bisa menggantung sampai ±12
     * detik bila printer mati; pengawas di bawah ini menutup soket saat batas
     * tercapai sehingga `connect()` melempar IOException dan alur tidak macet.
     */
    private fun cobaSambung(socket: BluetoothSocket, batasMs: Long) {
        var selesai = false
        val pengawas = Thread {
            try {
                Thread.sleep(batasMs)
                if (!selesai) {
                    try { socket.close() } catch (_: Exception) {}
                }
            } catch (_: InterruptedException) {
            }
        }
        pengawas.isDaemon = true
        pengawas.start()
        try {
            socket.connect()
        } finally {
            selesai = true
            pengawas.interrupt()
        }
    }

    /**
     * Sambung ke printer lewat beberapa strategi berurutan:
     * 1) RFCOMM UUID SPP standar (aman), 2) UUID SPP tanpa enkripsi,
     * 3) kanal RFCOMM langsung 1..3 lewat refleksi `createRfcommSocket(int)`.
     *
     * Jalur refleksi dipakai karena printer 58mm murah (mis. **RPP02N**) kerap
     * tidak mendaftarkan SDP record SPP sehingga dua cara pertama gagal dengan
     * "read failed, socket might closed, read ret: -1" walaupun printer sudah
     * terpasang dan menyala -- inilah penyebab keluhan "printer belum tersambung".
     */
    private fun sambungPrinter(device: BluetoothDevice, batasMs: Long): BluetoothSocket {
        val galat = ArrayList<String>()
        val mulai = System.currentTimeMillis()
        fun sisaBatas(): Long = maxOf(2500L, batasMs - (System.currentTimeMillis() - mulai))

        var sock: BluetoothSocket? = null
        try {
            sock = device.createRfcommSocketToServiceRecord(sppUuid)
            cobaSambung(sock, minOf(9000L, sisaBatas()))
            return sock
        } catch (e: Exception) {
            galat.add("SPP-aman=" + (e.message ?: e.javaClass.simpleName))
            try { sock?.close() } catch (_: Exception) {}
        }

        sock = null
        try {
            sock = device.createInsecureRfcommSocketToServiceRecord(sppUuid)
            cobaSambung(sock, minOf(9000L, sisaBatas()))
            return sock
        } catch (e: Exception) {
            galat.add("SPP-tanpa-aman=" + (e.message ?: e.javaClass.simpleName))
            try { sock?.close() } catch (_: Exception) {}
        }

        for (kanal in intArrayOf(1, 2, 3)) {
            if (System.currentTimeMillis() - mulai > batasMs) break
            var s: BluetoothSocket? = null
            try {
                val m = device.javaClass.getMethod(
                    "createRfcommSocket",
                    Int::class.javaPrimitiveType
                )
                s = m.invoke(device, kanal) as BluetoothSocket
                cobaSambung(s, minOf(6000L, sisaBatas()))
                return s
            } catch (e: Exception) {
                galat.add("kanal$kanal=" + (e.message ?: e.javaClass.simpleName))
                try { s?.close() } catch (_: Exception) {}
            }
        }
        throw java.io.IOException("gagal sambung: " + galat.joinToString("; "))
    }

    /** Menerjemahkan kegagalan sambung menjadi kalimat yang bisa ditindaklanjuti kasir. */
    private fun pesanGagalSambung(e: Exception, alamat: String): String {
        val t = (e.message ?: "").lowercase()
        val dasar = "Printer Bluetooth ($alamat) belum bisa dihubungi"
        val tips = when {
            t.contains("permission") || t.contains("security") ->
                "Izin Bluetooth ditolak sistem. Buka Pengaturan Android -> Aplikasi -> DKB -> Izin, lalu izinkan 'Perangkat di sekitar'."
            t.contains("read failed") || t.contains("socket") || t.contains("closed") || t.contains("eof") ->
                "Printer mati, di luar jangkauan, atau sedang terhubung ke perangkat lain. Nyalakan printer (lampu hijau), matikan Bluetooth perangkat lain yang mungkin tersambung ke printer, lalu coba lagi."
            t.contains("timeout") || t.contains("timed out") ->
                "Printer terlalu lama menjawab. Dekatkan printer ke tablet lalu coba lagi."
            else ->
                "Pastikan printer menyala (lampu hijau), sudah dipasang (pair) di tablet ini, dan tidak sedang dipakai perangkat lain."
        }
        return "$dasar. $tips Teknis: ${e.message}"
    }

    /**
     * Izin yang benar-benar diperlukan untuk mencetak & membaca daftar printer
     * yang SUDAH terpasang (paired) di Android 12+ hanyalah BLUETOOTH_CONNECT.
     *
     * [BLUETOOTH_SCAN] sengaja TIDAK diminta di sini: aplikasi tidak memindai
     * perangkat baru (pemindaian dilakukan dari Pengaturan Bluetooth tablet).
     * Dulu SCAN ikut diwajibkan, sehingga bila pengguna menolak dialog
     * "Izinkan mencari perangkat di sekitar" (atau hanya menyetujui CONNECT),
     * semua cetak Bluetooth ditolak dengan pesan "Izin Bluetooth belum
     * diberikan" padahal printer sudah terpasang -- penyebab keluhan
     * "printer belum tersambung" (RPP02N) pada tablet kasir.
     */
    private fun requiredBtPermissions(): Array<String> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            arrayOf(Manifest.permission.BLUETOOTH_CONNECT)
        } else {
            emptyArray()
        }

    private fun hasBluetoothPermissions(): Boolean {
        val perms = requiredBtPermissions()
        if (perms.isEmpty()) return true
        return perms.all {
            checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun ensureBluetoothPermissions(result: MethodChannel.Result) {
        if (hasBluetoothPermissions()) {
            result.success(true)
            return
        }
        if (pendingBtPermResult != null) {
            result.error("BT_PERM_BUSY", "Permintaan izin Bluetooth sedang berlangsung.", null)
            return
        }
        pendingBtPermResult = result
        requestPermissions(requiredBtPermissions(), reqBluetoothPerm)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == reqBluetoothPerm) {
            val callback = pendingBtPermResult
            pendingBtPermResult = null
            val granted = grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            callback?.success(granted)
        }
    }

    private fun backupCollection(): Uri =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            MediaStore.Downloads.EXTERNAL_CONTENT_URI
        } else {
            MediaStore.Files.getContentUri("external")
        }

    private fun findBackup(fileName: String): Uri? {
        val collection = backupCollection()
        val projection = arrayOf(MediaStore.MediaColumns._ID)
        val selection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            "${MediaStore.MediaColumns.DISPLAY_NAME}=? AND ${MediaStore.MediaColumns.RELATIVE_PATH}=?"
        } else {
            "${MediaStore.MediaColumns.DISPLAY_NAME}=?"
        }
        val arguments = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            arrayOf(fileName, "Download/eBisnis/")
        } else {
            arrayOf(fileName)
        }
        contentResolver.query(collection, projection, selection, arguments, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                return Uri.withAppendedPath(collection, cursor.getLong(0).toString())
            }
        }
        return null
    }

    private fun createBackup(fileName: String): Uri {
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
            put(MediaStore.MediaColumns.MIME_TYPE, "application/x-ndjson")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.MediaColumns.RELATIVE_PATH, "Download/eBisnis/")
            }
        }
        return contentResolver.insert(backupCollection(), values)
            ?: throw IllegalStateException("Lokasi backup transaksi tidak tersedia")
    }

    private fun appendPersistentBackup(fileName: String, line: String) {
        val uri = findBackup(fileName) ?: createBackup(fileName)
        contentResolver.openOutputStream(uri, "wa")?.bufferedWriter().use { writer ->
            if (writer == null) throw IllegalStateException("File backup tidak dapat dibuka")
            writer.append(line)
            writer.newLine()
            writer.flush()
        }
    }

    private fun readPersistentBackup(fileName: String): String? {
        val uri = findBackup(fileName) ?: return null
        contentResolver.openInputStream(uri)?.use { input ->
            return BufferedReader(InputStreamReader(input)).readText()
        }
        return null
    }
}

/**
 * ContentProvider ringan & terisolasi khusus untuk menyerahkan berkas `.apk`
 * hasil unduhan terverifikasi SHA-256 di `cacheDir/apk_updates` kepada Package
 * Installer sistem Android (`content://<applicationId>.apk_updater_provider/<nama>.apk`)
 * tanpa ketergantungan library eksternal.
 */
class ApkUpdateFileProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    private fun resolveSafeApkFile(uri: Uri): File {
        val ctx = context ?: throw FileNotFoundException("Context belum siap")
        val fileName = uri.lastPathSegment?.trim() ?: ""
        if (fileName.isEmpty() || fileName.contains("..") || fileName.contains("/") || fileName.contains("\\")) {
            throw FileNotFoundException("Nama berkas APK tidak valid")
        }
        val baseDir = File(ctx.cacheDir, "apk_updates").canonicalFile
        val target = File(baseDir, fileName).canonicalFile
        if (!target.path.startsWith(baseDir.path) || !target.exists() || !target.isFile) {
            throw FileNotFoundException("Berkas APK tidak ditemukan")
        }
        return target
    }

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?
    ): Cursor {
        val file = resolveSafeApkFile(uri)
        val cols = projection ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        val cursor = MatrixCursor(cols, 1)
        val row = cursor.newRow()
        for (col in cols) {
            when (col) {
                OpenableColumns.DISPLAY_NAME -> row.add(file.name)
                OpenableColumns.SIZE -> row.add(file.length())
                else -> row.add(null)
            }
        }
        return cursor
    }

    override fun getType(uri: Uri): String = "application/vnd.android.package-archive"

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        val file = resolveSafeApkFile(uri)
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int = 0
}
