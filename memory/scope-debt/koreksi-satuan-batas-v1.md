# Koreksi Satuan — Batas Versi 1

**Modul asal:** Inventory (migration `0075`, 2026-12-21). **Status:** Ditunda.

## Yang belum didukung

- Item dengan mutasi produksi atau retur (replay menolak dengan pesan jelas).
- Item yang pernah lewat Koreksi Barang Masuk (rumus saldonya beda dari replay).
- Koreksi ulang item yang sudah pernah dikoreksi satuannya.
- Halaman daftar/detail koreksi (KSN) dan banner "dikoreksi lewat KSN-xxx" di dokumen yang dikoreksi.
- Layar edit faktor satuan di master item beserta peringatan dampak (sekarang faktor hanya bisa ditambah, tidak diubah dari UI).
- HPP penjualan yang tidak dicentang tidak dikoreksi per dokumen; selisihnya masuk jurnal selisih sisa.

## Kapan perlu digarap

Saat kasus nyata muncul. Sudah dibahas dengan owner: layar edit faktor satuan dengan peringatan dampak adalah tahap berikutnya.
