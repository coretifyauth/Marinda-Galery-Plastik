# Koreksi Satuan — Batas Versi 1

**Modul asal:** Inventory (migration `0075`, 2026-12-21). **Status:** Ditunda.

## Yang belum didukung

- Item dengan mutasi produksi atau retur (replay menolak dengan pesan jelas).
- Item yang pernah lewat Koreksi Barang Masuk hanya didukung selama hasil hitung ulang tanpa koreksi cocok dengan saldo sekarang (rumus revisi menimpa saldo dengan cara sendiri; rantai nota yang dibatalkan diabaikan sejak 0076).
- Koreksi ulang item yang sudah pernah dikoreksi satuannya.
- Halaman daftar/detail koreksi (KSN) dan banner "dikoreksi lewat KSN-xxx" di dokumen yang dikoreksi.
- Peringatan dampak yang menampilkan daftar dokumen terdampak saat faktor satuan diubah di master item (sekarang cuma pesan umum + tawaran lanjut ke Koreksi Satuan kalau item punya riwayat stok).
- HPP penjualan yang tidak dicentang tidak dikoreksi per dokumen; selisihnya masuk jurnal selisih sisa.

## Kapan perlu digarap

Saat kasus nyata muncul. Peringatan dampak dengan daftar dokumen di dialog ubah faktor adalah tahap berikutnya.
