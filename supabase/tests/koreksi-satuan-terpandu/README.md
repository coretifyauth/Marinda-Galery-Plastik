# Tes SQL — Koreksi Satuan Terpandu (migration 0075)

Skrip psql biasa, dijalankan di **database lokal Docker saja** — jangan pernah diarahkan ke database live.

Dari root repo, setelah `npx supabase migration up`:

```
docker exec -i supabase_db_<project_id> psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 < supabase/tests/koreksi-satuan-terpandu/test-0075.sql
```

Seluruh skrip berjalan dalam satu transaksi yang di-`rollback` di akhir.

Skenario: meniru kasus Sedotan Putih skala 1:500 (faktor dos salah 10.000, seharusnya 20) — beli 1 dos tercatat 10.000 bungkus, tiga penjualan, beli 8 bungkus yang benar, opname salah.

Cakupan: T1 koreksi parsial (hanya barang masuk) ditolak karena saldo negatif, T2 pratinjau tidak menulis apa pun dan menghitung stok/harga rata-rata akhir, T3 apply (stok, harga rata-rata, jurnal seimbang, buku besar ≈ nilai stok, mutasi bersumber Koreksi Satuan), T4 dokumen tidak bisa dikoreksi dua kali, T5 alasan wajib.
