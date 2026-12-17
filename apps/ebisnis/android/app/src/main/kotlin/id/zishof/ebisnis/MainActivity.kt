package id.zishof.ebisnis

import android.Manifest
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedReader
import java.io.InputStreamReader
import java.util.UUID

class MainActivity: FlutterActivity() {
    private val backupChannel = "id.zishof.ebisnis/persistent_transaction_backup"
    private val biometricChannel = "ais_mobile/biometric_capture"
    private val bluetoothPrinterChannel = "id.zishof.ebisnis/bluetooth_printer"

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
                                socket = try {
                                    val s = device.createRfcommSocketToServiceRecord(sppUuid)
                                    s.connect()
                                    s
                                } catch (_: Exception) {
                                    val fallback = device.createInsecureRfcommSocketToServiceRecord(sppUuid)
                                    fallback.connect()
                                    fallback
                                }
                                val out = socket.outputStream
                                var offset = 0
                                val chunkSize = 1024
                                while (offset < bytes.size) {
                                    val len = minOf(chunkSize, bytes.size - offset)
                                    out.write(bytes, offset, len)
                                    out.flush()
                                    offset += len
                                    if (offset < bytes.size) {
                                        Thread.sleep(20)
                                    }
                                }
                                Thread.sleep(180)
                                runOnUiThread { result.success(true) }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error(
                                        "BT_PRINT_FAILED",
                                        "Gagal mengirim data ke printer Bluetooth ($address): ${e.message}",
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
    }

    private fun resolveBluetoothAdapter(): BluetoothAdapter? {
        val mgr = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        @Suppress("DEPRECATION")
        return mgr?.adapter ?: BluetoothAdapter.getDefaultAdapter()
    }

    private fun requiredBtPermissions(): Array<String> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            arrayOf(
                Manifest.permission.BLUETOOTH_CONNECT,
                Manifest.permission.BLUETOOTH_SCAN
            )
        } else {
            emptyArray()
        }

    private fun hasBluetoothPermissions(): Boolean {
        val perms = requiredBtPermissions()
        if (perms.isEmpty()) return true
        return perms.all {
            ContextCompat.checkSelfPermission(this, it) == PackageManager.PERMISSION_GRANTED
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
        ActivityCompat.requestPermissions(this, requiredBtPermissions(), reqBluetoothPerm)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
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
