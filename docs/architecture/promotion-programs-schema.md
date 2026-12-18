# Promotion Programs & Membership — Struktur Data

Konsep bisnisnya ada di `docs/domain/promotion-programs.md`. File ini fokus ke struktur datanya.
Detail teknis (SQL persis) ada di `supabase/migrations/0072_promotion_programs.sql`.

Menggantikan `promotion_item_discount_rules` (diskon per barang/kategori) dan
`promotion_bundle_rules` ("Beli N Gratis X") — keduanya di-drop di 0072 tanpa migrasi data
(belum ada yang memakai). Dokumen lama `promotion-item-discount-rules-schema.md` dan
`promotion-bundle-rules-schema.md` dihapus bersamaan dengan pembersihan docs di akhir fitur.

## Keputusan

- **1 Program = 1 header + 3 tabel anak**, bukan 1 tabel aturan datar: 1 Program mencakup banyak
  barang dan banyak kategori, dan whitelist pelanggan dipakai bersama oleh semua barisnya.
- **Daftar Harga (harga tetap per satuan jual) dan Diskon dipisah tabel**, karena bentuknya beda:
  harga tetap menunjuk `item_units` (satuan jual), diskon menunjuk barang ATAU kategori dengan
  syarat qty bertingkat.
- **1 barang di 1 Program boleh punya harga tetap DAN diskon** (migration 0073 mencabut trigger penjaga "ATAU" dari 0072). Harga tetap menentukan harga satuan, diskon dihitung di atas harga itu — `resolve_program_discount` menerima jumlah (qty × harga) dari pemanggil, jadi harga tetap otomatis jadi basis diskon.
- **Daftar Harga: semua satuan satu barang wajib berharga** (migration 0074) — constraint trigger `deferrable initially deferred` pada `promotion_program_prices` (insert/delete) memastikan, untuk tiap (Program, barang) yang punya baris harga, tiap `item_units` barang itu punya baris. Dicek di akhir transaksi supaya insert/hapus banyak baris dalam 1 request tetap lolos. Satuan yang ditambah belakangan gak dicek.
- **1 baris transaksi = 1 Program** (`promotion_program_id` di `order_lines` dan
  `goods_note_lines`). Tidak ada penumpukan Program. Pilihan Program per baris dibuat di aplikasi
  (default: yang paling murah buat pelanggan, bisa diganti user).
- **Membership di `counterparties`** (2 kolom), bukan tabel terpisah: nomor member diisi trigger
  saat pihak mendapat peran `customer` (pemasok murni tidak dapat), dari sequence khusus — bukan
  dari penomoran dokumen karena tidak reset per tahun.
- **Model kepercayaan harga tidak berubah**: RPC tidak menghitung ulang harga (`unit_price`)
  dari `item_units.price` atau daftar harga Program — itu dihitung di aplikasi. Yang dicek server:
  Program yang disebut baris wajib berhak dipakai pelanggan itu pada tanggal transaksi dan
  mencakup barangnya. Khusus jalur POS, **diskon** Program dihitung ULANG di server
  (`create_pos_sale`), seperti diskon lama.

## Peta Data (ERD) — Ringkasan Semua Tabel

| Tabel | Fungsi | Terhubung ke |
|---|---|---|
| `promotion_programs` | Header Program: nama, audiens, masa berlaku, arsip | — |
| `promotion_program_customers` | Whitelist pelanggan (hanya Program `SELECTED`) | `promotion_programs`, `counterparty-schema.md` (`counterparties`) |
| `promotion_program_prices` | Daftar Harga: harga tetap per satuan jual | `promotion_programs`, `items-schema.md` (`item_units`) |
| `promotion_program_discounts` | Diskon % / nominal per barang atau kategori, syarat qty bertingkat | `promotion_programs`, `items-schema.md` (`items`, `item_categories`, `item_units`) |
| `order_lines.promotion_program_id`, `goods_note_lines.promotion_program_id` | Snapshot Program yang dipakai baris | `promotion_programs` |
| `counterparties.member_number`, `counterparties.member_username` | Membership pelanggan | — |

```
counterparties ──< promotion_program_customers >── promotion_programs
                                                       │ 1
                                       ┌───────────────┼───────────────┐
                                       ▼ N             ▼ N
                          promotion_program_prices   promotion_program_discounts
                          (→ item_units)             (→ items XOR item_categories, → item_units)

order_lines / goods_note_lines ──(promotion_program_id, snapshot)──> promotion_programs
```

## Struktur Tabel

**`promotion_programs`**

| Kolom | Isinya | Catatan |
|---|---|---|
| `name` | Nama Program | Wajib, bukan hanya spasi |
| `audience` | `ALL` atau `SELECTED` | `ALL` = semua pelanggan termasuk pembeli anonim kasir; `SELECTED` = hanya whitelist |
| `starts_on`, `ends_on` | Masa berlaku | Opsional; `ends_on >= starts_on` kalau keduanya diisi |
| `archived_at` | Penanda arsip | Program tidak pernah dihapus (baris transaksi menunjuknya) |

**`promotion_program_customers`** — PK `(program_id, counterparty_id)`. Trigger menolak: Program
bukan `SELECTED`, pihak bukan pelanggan, atau pihak adalah Pelanggan Umum (walk-in).

**`promotion_program_prices`** — `(program_id, item_unit_id)` unik, `price >= 0`. Harga tiap
satuan independen.

**`promotion_program_discounts`**

| Kolom | Isinya | Catatan |
|---|---|---|
| `item_id` / `category_id` | Target diskon | Tepat satu terisi |
| `discount_type`, `discount_value` | `PERCENT` (maks 100) atau `NOMINAL` | `NOMINAL` = Rupiah **per satuan dasar** barang |
| `min_qty`, `min_qty_unit_id`, `min_qty_base` | Syarat qty minimal | Hanya level barang; `min_qty_base` diisi trigger (qty × faktor satuan) |

Keunikan: 1 baris per (Program, barang, syarat minimal) — NULL dianggap 0 — dan 1 baris per
(Program, kategori). Bertingkat (≥10 dos, ≥50 dos) boleh.

**Membership di `counterparties`**

| Kolom | Isinya | Catatan |
|---|---|---|
| `member_number` | Nomor member | Otomatis (sequence), unik, tidak bisa diubah (trigger penjaga + flag transaksi-lokal untuk fungsi pengisi), NULL untuk pemasok murni dan Pelanggan Umum (walk-in) |
| `member_username` | Username member | Diisi admin, opsional, unik tanpa peduli huruf besar/kecil |

## Alur Teknis (RPC / Fungsi)

| Proses | Fungsi | Aturan |
|---|---|---|
| Cek Program berhak | `promotion_program_is_eligible(program, pelanggan, tanggal)` | Belum diarsipkan, dalam masa berlaku, audiens `ALL` atau pelanggan di whitelist |
| Cek cakupan barang | `promotion_program_covers_item(program, barang)` | Punya harga tetap di satuan barang itu, atau diskon level barang/kategorinya |
| Validasi baris | `assert_program_usable(program, pelanggan, tanggal, barang)` | Dipanggil `create_order`, `create_goods_issue` (kecuali baris dari Sales Order), `create_pos_sale` |
| Hitung diskon baris | `resolve_program_discount(program, barang, qty, nilai kotor, total qty)` | Aturan barang dengan syarat tertinggi yang terpenuhi menang; kalau tak ada, jatuh ke aturan kategori; hasil dibatasi ≤ nilai kotor |
| Buat Sales Order | `create_order` | Baris membawa `program_id` opsional; hanya untuk arah `SALE` |
| Buat Jual Barang | `create_goods_issue` | Baris membawa `program_id`; baris dari SO tidak divalidasi ulang (harga yang disepakati saat order tetap berlaku) |
| Checkout kasir | `create_pos_sale` | Server menghitung ulang diskon Program per baris; diskon manual kasir ditumpuk di atasnya (tidak berubah dari 0051) |

## Siapa Boleh Apa

| Aksi | Siapa |
|---|---|
| Baca Program, whitelist, daftar harga, diskon | Semua pengguna login (kasir butuh untuk memilih Program) |
| Buat/ubah/arsipkan Program, kelola whitelist/harga/diskon | `admin` |
| Isi `member_username` | Siapa pun yang boleh mengubah data pelanggan |
| Ubah `member_number` | Tidak ada (trigger menolak) |
