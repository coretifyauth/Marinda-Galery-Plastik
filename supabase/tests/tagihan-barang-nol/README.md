# Tes SQL — Tagihan Barang Rp0 (migration 0078)

Skrip psql biasa, dijalankan di **database lokal Docker saja** — jangan pernah diarahkan ke database live.

Dari root repo, setelah `npx supabase migration up --local`:

```
docker exec -i supabase_db_<project_id> psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 < supabase/tests/tagihan-barang-nol/test-0078.sql
```

Seluruh skrip berjalan dalam satu transaksi yang di-`rollback` di akhir.

Cakupan: T1 tagihan Rp0 (jurnal memo, langsung lunas, tanpa baris, kolam 0), T2 barang berharga ditolak masuk ke tagihan Rp0, T3 barang gratis masuk ke tagihan Rp0, T4 batal barang masuk lalu batal tagihan (pembalik memo), T5 nilai barang 0 + biaya tambahan, T6 yang tetap ditolak (nilai negatif, baris tagihan biasa Rp0, invoice AR Rp0), plus invarian saldo Pembelian Belum Diterima dan jurnal seimbang.
