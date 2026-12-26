/// Menyiapkan payload finalisasi agar ID draft tidak disalahartikan server
/// sebagai ID header pembayaran yang sudah ada, sekaligus menjamin seluruh
/// bukti verifikasi member (`biometric_fingerprint_event_id`,
/// `biometric_face_event_id`, `pin_verification_event_id`) ikut menyatu ke
/// payload finalisasi `bayar`.
Map<String, dynamic> payloadBayarAman(
  Map<String, dynamic> payload, {
  required bool melanjutkanDraft,
  Map<String, int>? buktiVerifikasi,
}) {
  final hasil = Map<String, dynamic>.from(payload);
  if (melanjutkanDraft) {
    // Pada action `bayar`, `id` adalah ID PembelianAnggotaKoperasi. ID draft
    // dikirim lewat `draftPembelianAnggotaKoperasi` dan aliasnya. Mengirim ID
    // draft sebagai `id` melewati pencarian idempotensi berdasarkan kode nota,
    // sehingga retry draft yang sudah pernah tercatat bisa memotong saldo lagi.
    hasil.remove('id');
  }
  if (buktiVerifikasi != null && buktiVerifikasi.isNotEmpty) {
    hasil.addAll(buktiVerifikasi);
  }
  return hasil;
}
