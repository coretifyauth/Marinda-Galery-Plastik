# Program Harga & Diskon (Promotion Programs)

## Masalah yang Diselesaikan

Sebelumnya toko cuma punya **satu harga per barang per satuan jual**, dan satu mekanisme diskon yang berlaku buat siapa saja ("aturan diskon" per barang atau per kategori). Dua hal gak bisa dilakukan:

- Pelanggan tertentu (reseller, langganan, pelanggan kontrak) gak bisa dapat **harga yang memang beda** dari harga umum.
- Satu aturan diskon cuma bisa nempel ke 1 barang atau 1 kategori — kalau 1 kesepakatan mencakup banyak barang dan banyak kategori, admin harus bikin aturan satu-satu.

**Program** menyelesaikan keduanya dengan **satu mesin tunggal** yang menggantikan mekanisme "aturan diskon penjualan" lama. Satu Program = satu kesepakatan harga: siapa yang berhak (semua pelanggan, atau hanya pelanggan tertentu), barang/kategori apa yang tercakup, dan harganya (harga tetap atau potongan).

Program ini sengaja berbasis **harga**, bukan kuantitas barang: promo "Beli N Gratis X" (barang hadiah) **dicabut dari project** (keputusan owner), nanti dibangun ulang kalau memang dibutuhkan.

## Konsep Inti

- **Program** — satu paket kesepakatan harga dengan nama yang dikasih admin (misal "Reseller Plastik", "Promo Akhir Tahun"). Isinya dua jenis baris: *daftar harga* dan *diskon*.
- **Daftar Harga (Price List)** — harga tetap **per satuan jual** barang, sama persis polanya dengan harga satuan jual di data barang (misal Tali Rafia per gulung Rp18.000, Kantong Plastik per lusin Rp22.000), tapi hanya berlaku buat pembeli yang berhak atas Program itu. Barang yang gak masuk daftar tetap pakai harga normal.
- **Diskon** — potongan persen atau nominal Rupiah untuk 1 barang atau 1 kategori barang, boleh dengan syarat qty minimal bertingkat (aturan ini dipindahkan dari mekanisme diskon lama, lihat submodule Diskon).
- **Audiens Program** — ada dua jenis: **Semua Pelanggan** (jalan otomatis buat siapa saja, termasuk pembeli anonim di kasir) atau **Pelanggan Tertentu** (whitelist yang dipilih admin; hanya pelanggan di daftar itu yang berhak).
- **Cakupan fleksibel** — 1 Program boleh mencakup **banyak barang dan banyak kategori** sekaligus, dengan harga/diskon yang beda-beda per barang atau kategori di dalamnya.
- **Membership Pelanggan** — setiap pelanggan punya **Nomor Member** (otomatis dari sistem) dan **Username Member** (diisi admin), supaya pelanggan yang namanya mirip tetap bisa dibedakan dan gampang dicari saat memilih pelanggan.

## Submodule

### Membership Pelanggan

**Cara Kerja**
- Setiap pelanggan baru otomatis mendapat **Nomor Member** urut dari sistem. Nomor ini gak diketik manual, gak bisa diubah, dan gak pernah dipakai ulang — identitas pasti pelanggan itu.
- Saat admin membuat pelanggan baru, admin mengisi **Username Member** seperti pengisian data pelanggan biasa. Username dipakai untuk membedakan pelanggan yang namanya mirip.
- Di Sales Order, Jual Barang, dan kasir POS, pelanggan bisa dicari lewat nama, username, atau nomor member.
- Pelanggan yang sudah ada sebelum fitur ini dibangun otomatis diberi nomor member; username-nya kosong sampai admin mengisinya.

**Aturan Bisnis**
- Hanya **pelanggan** yang punya membership. Pemasok tidak mendapat nomor member maupun username.
- Username harus **unik** antar pelanggan, tapi boleh diubah admin kapan saja (nomor member tetap sebagai identitas yang gak berubah).
- "Pelanggan Umum" (pembeli anonim di kasir) bukan member: tidak diberi nomor member dan tidak boleh masuk whitelist Program mana pun.

**Skenario**
- Ada dua pelanggan bernama "Toko Sinar". Satu username-nya "sinar-pasar", satunya "sinar-ruko"; nomor member keduanya beda otomatis. Admin dan kasir gak salah pilih lagi.

**Common Mistakes**
- Mengira nomor member boleh diedit atau didaur ulang kalau pelanggan berhenti — nomor selalu tetap milik pelanggan itu.
- Memasukkan Pelanggan Umum ke whitelist: semua pembeli anonim jadi kena harga khusus.

### Program Harga Khusus

**Cara Kerja**
- Admin membuat Program: kasih nama, tentukan audiens (Semua Pelanggan atau Pelanggan Tertentu + pilih pelanggan di whitelist), tentukan masa berlaku (opsional), lalu isi baris-barisnya (daftar harga dan/atau diskon).
- Saat staf memilih pelanggan di Sales Order, Jual Barang, atau kasir, sistem mencari semua Program yang berhak dipakai pelanggan itu **dan** mencakup barang di tiap baris.
- Untuk tiap baris barang, sistem **langsung memilihkan Program yang hasilnya paling murah buat pelanggan**. Staf boleh **mengganti** ke Program lain yang berhak untuk barang itu. Pilihan dilakukan **per baris barang** — baris Tali Rafia boleh memakai Program A, baris Kantong Plastik memakai Program B, di nota yang sama.
- **Tidak pernah ditumpuk**: satu baris barang = satu Program. Kalau Program memberi harga tetap, itu yang dipakai; kalau diskon, potongan dihitung dari harga normal satuan itu.
- Pembeli anonim di kasir (tanpa pelanggan terpilih) hanya bisa memakai Program berjenis Semua Pelanggan.
- Berlaku di semua jalur penjualan barang fisik: Sales Order, Jual Barang, dan kasir POS.

**Aturan Bisnis**
- Staf gak bisa mengetik harga atau diskon bebas — harga datang dari harga normal atau dari salah satu Program yang berhak. Satu pengecualian tetap: **diskon manual kasir di POS** tetap ada (nego di kios), dicatat terpisah dari Program.
- Satu baris barang hanya memakai satu Program; gak ada penumpukan Program, juga gak ada penumpukan dengan diskon qty (diskon qty bagian dari Program yang sama).
- Program punya **masa berlaku opsional** (tanggal mulai dan berakhir) yang ditentukan admin; di luar masa berlaku, Program gak muncul sebagai pilihan. Admin juga bisa mengarsipkan Program kapan saja.
- Harga dan diskon yang dipakai disimpan permanen per baris saat nota dibuat (snapshot): mengubah, mengarsipkan, atau mengganti whitelist Program **gak pernah mengubah nota yang sudah dibuat**.
- Harga akhir tidak boleh negatif; diskon nominal tidak boleh melebihi harga satuan.
- Harga khusus tidak menghasilkan baris jurnal sendiri — invoice langsung dicatat di nilai bersih, sama seperti trade discount sebelumnya. Harga pokok (HPP) tidak terpengaruh sama sekali.
- Hanya berlaku untuk invoice yang punya baris barang fisik; invoice jasa (financial-only) tidak kena Program.

**Skenario**
- Program "Reseller Plastik" (whitelist: Toko Bu Sari, Warung Pak Joko): kategori Kantong Plastik diskon 10%, Tali Rafia harga tetap Rp18.000/gulung (normal Rp20.000). Bu Sari beli 5 dos Kantong Plastik @Rp900.000: Rp4.500.000 dipotong 10% = Rp4.050.000. Beli 10 gulung Tali Rafia: 10 × 18.000 = Rp180.000. Pembeli umum bayar harga normal untuk keduanya.
- Bu Sari juga masuk Program "Promo Akhir Tahun" (untuk semua pelanggan, Tali Rafia diskon 10% = Rp18.000 — hasilnya sama) dan Program "Kontrak Bu Sari" (Tali Rafia Rp17.000). Di baris Tali Rafia sistem memilihkan "Kontrak Bu Sari" karena paling murah; kasir boleh menggantinya ke Program lain.
- Pembeli anonim di kasir beli Tali Rafia: hanya Program Semua Pelanggan yang muncul; Program "Reseller Plastik" tidak muncul.
- Admin mengganti harga Tali Rafia di Program dari Rp18.000 jadi Rp19.000 minggu depan. Nota yang dibuat minggu ini tetap Rp18.000 per gulung.

**Common Mistakes**
- Mengira perubahan Program otomatis memperbaiki nota lama — gak boleh; nota lama tetap sesuai harga saat transaksi.
- Membiarkan Program tanpa masa berlaku padahal itu harga kontrak musiman — admin harus ingat mematikannya manual.
- Memasang dua Program pada barang yang sama dengan maksud harganya "ditumpuk" — sistem hanya memakai satu per baris.

### Daftar Harga (Price List)

**Cara Kerja**
- Di dalam Program, admin menambahkan baris harga: pilih barang, pilih **satuan jual** barang itu, isi harga tetap untuk satuan itu. Satu barang boleh punya harga tetap di beberapa satuan jual (misal pcs dan lusin).
- Sama seperti harga normal di data barang, harga tiap satuan **independen** — gak dihitung otomatis dari satuan lain.
- Saat staf memilih satuan jual di baris transaksi, harga yang muncul adalah harga satuan itu dari Program terpilih (kalau Program punya harga tetap untuk satuan itu); kalau Program gak punya harga untuk satuan itu, harga normal satuan tersebut yang dipakai.

**Aturan Bisnis**
- Daftar harga **cuma memuat barang yang dikecualikan**, bukan seluruh katalog. Barang yang gak ada di daftar memakai harga normal.
- Hanya satuan jual yang sudah ada di data barang yang bisa diberi harga di Program.
- Satu satuan jual hanya boleh punya satu baris harga di dalam satu Program (tapi boleh muncul di beberapa Program berbeda).
- Daftar harga tidak punya syarat qty minimal — kalau butuh harga yang turun menurut qty, pakai baris Diskon bertingkat.

**Skenario**
- Program kontrak: Kantong Plastik A per lusin Rp22.000 dan per dos Rp900.000 (normal Rp26.000 dan Rp950.000). Pelanggan kontrak beli 2 dos + 3 lusin: harga dos dan lusin masing-masing dari Program.

**Common Mistakes**
- Mengira harga lusin = 12 × harga pcs di Program — harga tiap satuan diisi sendiri-sendiri.

### Diskon (di dalam Program)

**Cara Kerja**
- Diskon di Program mewarisi semua aturan Diskon Penjualan yang lama: nilainya persen atau nominal Rupiah, menempel ke 1 barang atau 1 kategori, dengan syarat qty minimal bertingkat untuk level barang (misal ≥10 dos 5%, ≥50 dos 8%, selalu tingkat tertinggi yang terpenuhi, tidak ditumpuk). Syarat dibandingkan ke total qty barang itu di seluruh baris transaksi dalam satuan dasar; begitu terpenuhi, diskon berlaku ke **seluruh** qty baris.
- Bedanya: 1 Program boleh punya **banyak** baris diskon (banyak barang, banyak kategori), dan semuanya ikut audiens Program itu.
- Kalau dalam 1 Program sebuah barang cocok ke diskon level barang **dan** diskon level kategori, diskon barang yang menang selama syaratnya terpenuhi; kalau belum, jatuh ke diskon kategori.
- Sales Order yang dikirim bertahap: syarat dicek ke total qty yang dipesan di SO, diskon dihitung ke qty yang dikirim di tiap pengiriman (sama seperti perilaku diskon lama).

**Aturan Bisnis**
- Dalam 1 Program, tiap barang cuma boleh punya 1 baris diskon untuk tiap nilai syarat minimal (termasuk "tanpa syarat"); tiap kategori 1 baris diskon tanpa syarat.
- Aturan kategori tidak punya syarat minimal (satuan seperti "dos" milik tiap barang).
- Satu barang di satu Program boleh punya baris Daftar Harga **dan** baris Diskon sekaligus (termasuk diskon level kategori yang menaungi barang itu). Harga tetap menentukan harga satuan; diskon dihitung **di atas** harga tetap itu (mis. harga tetap Rp18.000/pak, diskon 10% untuk pembelian ≥ 10 pak → Rp16.200/pak). Kalau barang cuma punya diskon, diskon dihitung dari harga normal. (Sebelum migration 0073, keduanya saling mengecualikan.)
- Kalau satu barang didaftarkan di Daftar Harga, **semua satuan jualnya wajib diberi harga** di Program itu (gak boleh cuma sebagian, mis. hanya "dos" tanpa "pcs"). Form menampilkan semua satuan sekaligus; menghapus barang dari Daftar Harga menghapus semua satuannya. Satuan yang baru ditambahkan ke barang setelah Program dibuat belum punya harga Program (memakai harga normal) sampai admin mendaftarkan ulang barangnya.
- Jenis audiens Program (semua pelanggan atau pelanggan tertentu) tidak bisa diubah setelah Program dibuat; kalau perlu beda, buat Program baru.
- Baris Jual Barang yang berasal dari Sales Order memakai Program yang sudah tercatat di baris SO-nya, dan tetap berlaku walau masa berlaku Program habis sebelum barang dikirim.

**Skenario**
- Program "Grosir": Kantong Plastik A ≥10 dos 5%, ≥50 dos 8%; kategori Tali & Pengikat 3% tanpa syarat. Pelanggan whitelist beli 55 dos Kantong Plastik A: kena 8% untuk semua 55 dos.

**Common Mistakes**
- Mengira diskon qty ditumpuk dengan harga tetap Program lain — satu baris satu Program.

### Pensiun Fitur Lama

- **Diskon Penjualan (aturan diskon lama)** digantikan oleh Program. Belum ada data yang memakainya, jadi aturan lama dibuang tanpa migrasi.
- **Promo "Beli N Gratis X"** dicabut dari project; belum ada penggantinya. Dukungan harga pokok Rp0 untuk barang gratis tetap ada (terpakai di barang masuk dan transaksi stok), hanya mekanisme promonya yang dihapus.
- **Diskon manual kasir POS** tetap ada, terpisah dari Program.
