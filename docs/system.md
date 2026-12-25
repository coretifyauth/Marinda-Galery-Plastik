# System — Rekap Flow Logic ERP

Satu file ringkas berisi semua aturan bisnis & alur jurnal sistem. Struktur tabel/kolom/RPC/trigger: lihat [schema.md](schema.md) (digenerate dari database). Body fungsi persis: buka **hanya** migration yang disebut di kolom "Definisi terakhir" `schema.md`.

Bisnis: toko/distributor plastik (jual-beli barang, kasir eceran, opsional produksi sederhana). Uang: integer Rupiah/numeric, tidak pernah float.

## 0. Invariant global (berlaku di semua modul)

- Tiap jurnal: total debit = total kredit, minimal 2 baris, hanya ke akun **leaf** (bukan header).
- Dokumen yang sudah tersimpan **tidak diedit/dihapus**. Koreksi = pembatalan (jurnal pembalik bertanggal hari pembatalan) atau dokumen koreksi.
- Periode yang sudah ditutup menolak transaksi bertanggal di dalamnya dari modul mana pun. Tidak ada reopen.
- Tiap transaksi tertelusur ke dokumen sumber (`source` di jurnal). Tiap transaksi wajib punya counterparty (POS pakai fallback "Pelanggan Umum").
- Semua tulis finansial lewat satu RPC Postgres (atomik). RPC modul baru memanggil RPC dasar (`create_journal_entry`, `create_transaction`, dst), bukan insert manual.
- Akun di form transaksi **tidak dipilih bebas**: diambil dari Default Akun (`app_default_account_settings`) atau katalog kategori yang disiapkan admin.
- Jurnal memo Rp0: kalau **seluruh** nilai transaksi barang Rp0 (barang gratis/avg cost 0), jurnal dibuat header tanpa baris. Jurnal manual tetap wajib bernilai.
- Nomor dokumen otomatis `PREFIX-TAHUN-URUTAN`, reset tiap 1 Januari, digenerate saat Simpan (bukan saat form dibuka). AP Bill juga simpan "Nomor Nota Supplier" manual terpisah. Dokumen lama dengan rujukan manual tetap pakai rujukan itu.
- Role: `master` (preset jurnal), `admin`, `accountant`, `viewer`, kasir. RLS di tiap tabel.

## 1. Setup & Chart of Accounts

- Setup awal sekali jalan oleh admin di `/setup` (RPC `complete_onboarding`): isi COA, Default Akun, `app_settings` (identitas perusahaan, PPN, walk-in customer POS), Pelanggan Umum. `app_settings` kosong = setup belum jalan. Migration hanya seed reference data (roles, jenis dokumen).
- 5 kategori: Aset & Beban normal debit; Liabilitas, Ekuitas, Pendapatan normal kredit. Hierarki header → leaf; posting hanya ke leaf.
- Akun kontra (mis. Retur & Potongan Penjualan, Akumulasi Penyusutan) ikut kategori pasangannya tapi normal balance dibalik, konsisten.

## 2. General Ledger

- Jurnal Umum manual hanya lewat **Preset Jurnal** yang dibuat role `master` (akun sudah ditentukan preset, user isi nominal). Preset `draft` boleh dihapus; `active`/`inactive` hanya bisa ditoggle. Tanpa preset = tidak ada jalur jurnal manual.
- Aset tetap/penyusutan tidak punya modul: dicatat manual via preset jurnal.
- **Tutup Buku**: rentang harus mulai persis sehari setelah rentang tertutup terakhir (tanpa gap/overlap). Saldo Pendapatan/Beban dihitung ulang dari jurnal, jurnal penutup ke Laba Ditahan dicatat dulu baru rentang ditandai tertutup. Rentang tanpa aktivitas tetap tertutup tanpa jurnal. Cadence bebas.

## 3. Penjualan & Piutang (AR)

Tabel gabungan AR/AP: `counterparties`, `transactions` (invoice/bill), `payments`, `returns`, `return_credits`, `deposits`, `orders`, `goods_notes`.

- **Pelanggan** punya termin; jatuh tempo di-snapshot saat invoice dibuat. Membership: Nomor Member otomatis (tidak diubah/dipakai ulang) + Username unik (diisi admin). Pelanggan Umum bukan member. Credit hold per pelanggan.
- **Invoice**: Debit Piutang Usaha, Kredit Pendapatan (+ PPN Keluaran + kategori biaya tambahan dari katalog). Invoice barang juga membuat Goods Issue (Debit HPP, Kredit Persediaan pada avg cost). Invoice jasa (financial-only) tanpa barang.
- Jalur penjualan barang: **Sales Order** (komitmen, tanpa jurnal; pengiriman bertahap ≤ sisa pesanan; batal hanya sebelum ada pengiriman) → Jual Barang dari SO; atau **Jual Barang Langsung** tanpa SO. Keduanya membuat invoice AR (tidak wajib lunas di tempat).
- **Pembayaran**: menutup 1 invoice, boleh cicil, overpay ditolak. Status lunas/sebagian diturunkan dari outstanding.
- **Pembatalan invoice**: ditolak kalau ada pembayaran aktif; penerapan DP ikut dibalik.
- **Harga & diskon**: harga dari harga normal satuan jual atau Program (lihat §7). Trade discount dicatat net, tanpa baris jurnal sendiri.
- **Diskon manual SO & Jual Barang Langsung** (0079): nominal Rupiah bulat per dokumen, ditumpuk di atas Program, harus < total setelah Program. Dibagi proporsional ke nilai net baris (sisa pembulatan ke baris terbesar), disimpan terpisah (`order_lines.manual_discount_amount`, `goods_note_lines.manual_discount_amount`) + pembuat dokumen. Admin/akuntan, tanpa batas/alasan. Net, tanpa jurnal sendiri.
  - Pengiriman SO (cara A): bagian baris = manual baris × qty kirim / qty pesan; pengiriman yang menuntaskan baris ambil sisanya. Invoice pengiriman yang dibatalkan mengembalikan bagiannya. Server menghitung ulang (`order_line_manual_discount_share`) dan menolak nilai layar yang beda.
- **Retur**: boleh walau invoice sudah lunas. Nominal otomatis = nilai **net** baris (setelah diskon Program & manual) sebanding qty retur, kalau harga baris tercatat (SO/POS); jual langsung tanpa harga baris tetap diisi manual. Debit Retur & Potongan Penjualan (kontra), Kredit Piutang (sebesar outstanding); stok + HPP dibalik proporsional pakai snapshot HPP asli. Total retur ≤ nilai invoice (financial-only) / qty terjual (full). Kelebihan di atas outstanding → **Saldo Kredit Retur Customer** (liabilitas), hanya bisa diselesaikan lewat refund tunai, tidak memotong invoice lain.
- **Uang Muka (DP)**: Debit Kas, Kredit Uang Muka Penjualan (liabilitas). Diterapkan ke invoice (Debit UM, Kredit Piutang), refund, atau hangus (→ Pendapatan Lain-lain). Total penyelesaian ≤ DP awal.
- **Piutang tak tertagih**: write-off invoice (Debit Beban Kerugian Piutang, Kredit Piutang).
- **Pembulatan pelunasan**: satuan Transfer Rp1, Tunai Rp100. Sistem tidak menaikkan tagihan; selisih ke **Pendapatan** atau **Beban Selisih Pembulatan** (2 akun terpisah). Selalu membaca sisa tagihan saat itu. Sisa receh di bawah satuan boleh ditutup pembayaran Rp0. Potongan yang bukan pembulatan bukan fitur ini.

## 4. Pembelian & Utang (AP)

- **Bill** dan pembayaran selalu berjurnal; jatuh tempo snapshot dari termin supplier. Bayar boleh cicil, overpay ditolak.
- **Tagihan Barang (Kolam)** — "tagihan dulu, barang menyusul": tagihan barang mencatat Debit **Pembelian Belum Diterima** (aset), Kredit Utang (+ PPN Masukan penuh di awal). Nilai barang = "kolam".
  - **Barang Masuk** wajib dari tepat 1 tagihan barang aktif supplier yang sama: Debit Persediaan, Kredit Pembelian Belum Diterima; nilai bersih kumulatif ≤ kolam. Satu tagihan boleh banyak barang masuk (bertahap). Tidak bisa pindah/dibagi ke tagihan lain.
  - Harga per baris wajib sesuai nota. Rp0 hanya untuk barang gratis (potongan harga, bukan pendapatan).
  - **Tagihan barang Rp0** (0078) boleh untuk barang yang memang tidak ditagihkan: jurnal memo, langsung lunas, hanya menampung barang Rp0.
  - Saldo Pembelian Belum Diterima = total sisa kolam tagihan aktif.
  - **Tutup Sisa Barang**: sisa kolam yang sudah dibayar dilepas jadi Uang Muka Pembelian; sisa yang belum dibayar tidak boleh dihilangkan lewat jalur ini. PPN Masukan tidak disesuaikan (batasan, lihat §10).
- **Diskon pembelian**: nominal Rupiah manual (per item → akumulasi ke header, dan per dokumen) di barang masuk; dicatat net.
- **Koreksi Salah Input** (dokumen tidak diedit):
  - Batalkan barang masuk: balik jurnal + stok; ditolak kalau stok kurang atau sudah diretur. Catat ulang dari tagihan yang sama.
  - **Koreksi Barang Masuk**: jurnal lama dibalik, baru dibuat. Selisih qty dianggap masih di stok. Selisih harga: porsi masih di stok → Persediaan & avg cost; porsi sudah terjual → HPP periode berjalan. Wajib alasan; nilai ≤ kolam tersedia (naikkan dulu via Koreksi Tagihan).
  - **Koreksi Tagihan**: naik/turun nilai; turun ≤ barang belum diterima dan ≤ sisa utang.
  - Batalkan pembayaran: ditolak kalau kelebihan retur sudah jadi saldo supplier atau uang sudah dilepas jadi UM.
  - Batalkan Tagihan: ditolak kalau ada retur aktif / penutupan sisa barang / barang masuk aktif. Pembayaran ikut dibatalkan.
  - Batalkan Retur: ditolak kalau Piutang Retur Supplier sudah dicairkan (batalkan pencairan dulu). Retur batal tidak dihitung lagi.
- **Retur ke supplier**: qty retur aktif ≤ qty diterima di bill itu. Mengurangi utang; kelebihan di atas sisa utang → **Piutang Retur Supplier** (aset), dicairkan tunai.
- **Uang Muka ke supplier**: Debit Uang Muka Pembelian (aset). Diterapkan ke bill, refund, atau hangus (→ Beban Kerugian Uang Muka). Total ≤ DP awal; batal bill → penerapan DP dibalik.
- **Kategori campur & PPN**: kategori dari katalog admin; Utang = subtotal + PPN.
- **Pembulatan pelunasan**: sama dengan AR. Bill dicatat sesuai nota termasuk pecahan; pembulatan hanya saat pelunasan.

## 5. Inventory

- **Rata-rata tertimbang** satu-satunya metode. Posisi stok per item: qty (satuan dasar) + avg cost (`inventory_balances`); riwayat di `inventory_movements` (Kartu Stok, hanya cermin, bukan sumber kebenaran).
- Membeli ≠ berbiaya: pembelian masuk Persediaan; biaya muncul sebagai HPP saat terjual. Stok tidak boleh minus (jual/konsumsi ≤ stok).
- **Purchase Order** = komitmen tanpa jurnal, opsional; barang masuk dari PO ≤ sisa pesanan; batal hanya sebelum ada realisasi.
- **Barang gratis**: avg cost boleh Rp0 di mana saja; HPP kecil/0 saat dijual.
- **Produksi**: BOM (resep) → Production Order: konsumsi bahan (avg cost) → Persediaan Barang Jadi. Hanya biaya bahan (tanpa labor/overhead). Snapshot bahan & biaya disimpan.
- **Satu akun persediaan** untuk toko jual-beli: Default Akun bahan baku & barang jadi boleh menunjuk akun yang sama. Perubahan Default Akun tidak retroaktif.
- **Kategori & Brand**: katalog terkontrol opsional, 1 item maks 1 masing-masing, bisa dinonaktifkan; murni metadata.
- **Multi satuan (UoM)**: satuan dasar faktor 1 + satuan jual dengan faktor bulat (tidak wajib kelipatan satu sama lain) dan harga independen. Stok/HPP selalu satuan dasar. Tampilan qty: kombinasi dari satuan terbesar + total dasar dalam kurung, mis. `1 ikat 3 bungkus (234 lembar)`. Nama satuan dasar bisa diganti.
- **Kode scan**: kode barang & kode satuan opsional, unik lintas semua kode. Scan cocokkan kode satuan dulu, lalu kode barang (→ satuan default, fallback satuan dasar). Satuan default wajib punya harga; hanya dipakai scan POS.
- **Stock Opname**: selisih per item dinilai pada avg cost berjalan; kurang → Beban Selisih Persediaan, lebih → Pendapatan Selisih Persediaan (tidak dinetting). Avg cost tidak berubah. Barang tanpa selisih tidak dicatat.
- **Koreksi Satuan** (salah faktor konversi, 0075-0077): dari detail item setelah faktor diubah. Hitung ulang mutasi dokumen yang dicentang (dokumen batal/void diabaikan), jurnal HPP/persediaan bertanggal hari koreksi. Admin saja; ditolak kalau saldo hasil replay negatif atau riwayat tidak cocok; 1 dokumen sekali koreksi.
- **Dashboard Arus Barang**: per periode, qty terjual atau dibeli per item (dikurangi dokumen batal). Retur/produksi/opname tidak dihitung; bukan perubahan stok.

## 6. POS (Kasir)

- 1 transaksi = banyak barang, 2 jurnal: penjualan (Piutang/Pendapatan + HPP) dan pelunasan langsung (Kas untuk tunai, Bank untuk QRIS). Piutang tidak pernah outstanding. Stok real-time.
- Pembeli anonim → Pelanggan Umum. Retur POS belum ada di sistem (manual).
- **Void**: jurnal pembalik, ditolak di periode tertutup.
- **Biaya tambahan** dari katalog (akun dipetakan admin) + **PPN** otomatis kalau kios PKP; PPN dihitung dari total setelah semua diskon.
- **Program** dipilihkan otomatis yang termurah (anonim hanya Program Semua Pelanggan), kasir boleh ganti.
- **Diskon manual kasir**: nominal Rupiah per transaksi, ditumpuk di atas Program, dialokasikan proporsional ke baris (sisa pembulatan ke baris terbesar), disimpan terpisah + kasir pembuatnya. Tanpa batas/alasan/persetujuan. Pagar: harus < total setelah diskon otomatis. Net, tanpa jurnal sendiri.
- **Kembalian & pembulatan**: kasir catat Uang Diterima & Kembalian Diberikan (default dibulatkan ke atas ke satuan tunai). QRIS: tagihan dibulatkan ke bawah Rp1. Kembalian tidak diambil = pendapatan toko (bukan donasi). Nombok ≥ satuan tunai ditolak (pakai diskon manual). Server menghitung ulang; offline dicek saat sinkron.

## 7. Program Harga & Diskon

- **Program**: nama, audiens (Semua Pelanggan / Pelanggan Tertentu via whitelist, tidak bisa diubah setelah dibuat), masa berlaku opsional, arsip.
- Isi: **Daftar Harga** (harga tetap per satuan jual; kalau satu item didaftarkan, semua satuannya wajib diberi harga) dan **Diskon** (persen/nominal per item atau kategori, item boleh bertingkat qty minimal; diskon item mengalahkan kategori kalau syarat terpenuhi).
- Per baris dipilih Program termurah yang berhak, staf boleh ganti. 1 baris = 1 Program, tidak ditumpuk. Harga tetap menentukan harga satuan, diskon dihitung dari situ.
- Berlaku di Sales Order, Jual Barang, POS (barang fisik saja). SO bertahap: syarat dicek ke qty pesanan, diskon dihitung ke qty kirim; Jual Barang dari SO memakai Program baris SO walau sudah kedaluwarsa.
- Snapshot harga/diskon per baris; perubahan Program tidak mengubah nota lama. Net, tidak menyentuh HPP.
- Staf tidak mengetik harga bebas (kecuali diskon manual kasir POS).

## 8. Laporan

- Lapisan baca dari jurnal: Trial Balance → Laba Rugi (rentang) → Neraca (per tanggal; Ekuitas + Laba Ditahan + laba berjalan; kontra dikurangkan) → Arus Kas (operating/investing/financing; saldo akhir dicocokkan ke akun Kas). Jurnal penutup dikecualikan dari Laba Rugi.
- **Dashboard Penjualan & Pembelian** (halaman awal): dari dokumen, bukan jurnal. Penjualan barang saja (invoice ber-goods issue + POS), tanpa PPN & biaya tambahan; pembelian dihitung saat barang diterima; retur di bulan retur dibuat; dokumen batal dikeluarkan.

## 9. Cetak

- Cetak AR Invoice, Purchase Order, Kartu Stok (per item & semua barang). Render dari data live, bukan snapshot. Status batal wajib tampil. Kop surat dari `app_settings`. Harga per item ditampilkan; baris ringkasan relasi bernilai 0 disembunyikan (Terbayar, DP, Retur), Jumlah & Outstanding selalu tampil.

## 10. Batasan yang diketahui (belum dibangun)

- PPN Masukan tagihan barang tidak disesuaikan saat sisa kolam dilepas karena barang batal datang.
- Laba Tahun Berjalan belum dipisah dari Laba Ditahan (tutup buku menumpuk ke satu akun ekuitas).
- Pembatalan masih per dokumen (`cancel_*`/`void_*`), belum ada fungsi reverse generik.
- Koreksi Satuan v1: satu dokumen sekali koreksi, tidak bisa diedit/dihapus.
- Policy RLS SELECT belum dibatasi per role (semua user login bisa baca).
- Stock opname belum menulis mutasi stok penuh di Kartu Stok (cek sebelum mengandalkannya).
- Admin belum bisa assign role user lain dari aplikasi (butuh fungsi `security definer`).
- POS belum menerima retur barang; kebijakannya belum diputuskan owner.
