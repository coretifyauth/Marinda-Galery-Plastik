# Stock Opname Tidak Menulis Mutasi Stok

**Modul asal:** Inventory (ditemukan 2026-12-21 saat membangun Koreksi Satuan, migration `0075`). **Status:** Ditunda.

## Kasus

`record_stock_opname` (semua versi sejak `0012`) hanya mengubah `inventory_balances` dan menulis jurnal; ia tidak pernah menulis baris ke `inventory_movements`. Akibatnya opname tidak muncul di Kartu Stok, dan untuk item yang pernah diopname jumlah mutasi tidak sama dengan saldo stok. View `inventory_movements_with_source` punya label "Penyesuaian Stock Opname" yang tidak pernah muncul dari data nyata.

## Kenapa ditunda

Memperbaikinya berarti mengubah `record_stock_opname` untuk menulis mutasi ke depan DAN membuat mutasi susulan (backfill) untuk semua opname lama di data live. `unit_correction_replay` (0075) menolak item yang punya mutasi bersumber opname, jadi perbaikan ini juga harus menyesuaikan Koreksi Satuan.

## Kapan perlu digarap

Sesi terpisah, dengan keputusan owner soal backfill data live.
