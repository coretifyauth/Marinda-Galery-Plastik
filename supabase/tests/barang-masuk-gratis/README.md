# Tes SQL — Barang Gratis / Harga Pokok Rp0 (migration 0071)

Skrip psql biasa, dijalankan di **database lokal Docker saja** — jangan pernah diarahkan ke database live.

Dari root repo, setelah `npx supabase migration up --local`:

```
docker exec -i supabase_db_<project_id> psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 < supabase/tests/barang-masuk-gratis/test-0071.sql
```

Seluruh skrip berjalan dalam satu transaksi yang di-`rollback` di akhir.

Cakupan: T1 bonus di dokumen yang sama, T2 bonus sendirian (jurnal memo) + pembatalannya, T3 barang baru seluruhnya gratis dijual (HPP memo) + batal invoice, T4 stock opname barang ber-avg 0, T5 gratis lalu dibeli, T6 harga negatif dan jurnal sebagian-nol tetap ditolak, T7 diskon header dengan baris gratis terakhir, T8 koreksi berbayar → gratis → berbayar, plus invarian saldo Pembelian Belum Diterima dan jurnal seimbang.
