# Tes SQL — Program Harga & Diskon + Membership (migration 0072)

Skrip psql biasa, dijalankan di **database lokal Docker saja** — jangan pernah diarahkan ke database live.

Dari root repo, setelah `npx supabase migration up`:

```
docker exec -i supabase_db_<project_id> psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 < supabase/tests/promotion-programs/test-0072.sql
```

Seluruh skrip berjalan dalam satu transaksi yang di-`rollback` di akhir.

Cakupan: Membership (nomor otomatis, pemasok murni dan Pelanggan Umum tanpa nomor, nomor tidak bisa diubah/diketik, username unik tanpa peduli huruf besar/kecil), guard Program (audiens tak bisa diganti, whitelist hanya pelanggan non-walk-in dan hanya Program SELECTED), harga tetap vs diskon (termasuk diskon kategori), kelayakan (ALL/SELECTED/kedaluwarsa/belum mulai/arsip), resolver diskon (tanpa syarat, tier, total lintas baris, fallback kategori, tak tercakup), checkout POS (harga tetap, diskon kategori, anonim + Program ALL + tier, tanpa Program, penolakan), Sales Order → Jual Barang (Program diambil dari baris SO, tetap jalan setelah Program kedaluwarsa), serta tabel/fungsi/kolom lama sudah hilang.

Catatan: backfill nomor member untuk pelanggan yang SUDAH ada belum teruji oleh skrip ini (DB lokal kosong saat migration diterapkan) — cek manual di live setelah push.
