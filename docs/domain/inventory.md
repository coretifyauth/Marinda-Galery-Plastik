# Inventory & COGS — Dari Bahan Baku Jadi Harga Pokok Penjualan

## Masalah yang Diselesaikan

Sampai fase AP, sistem udah bisa nyatet "beli bahan baku Rp500.000, belum bayar" (Debit Persediaan, Kredit Utang Usaha) dan "jual barang Rp800.000, belum dibayar" (Debit Piutang, Kredit Pendapatan). Tapi ada satu angka penting yang belum pernah dihitung: **berapa modal yang keluar buat menghasilkan barang yang terjual itu** — Harga Pokok Penjualan (HPP), atau *Cost of Goods Sold* (COGS).

Tanpa HPP, Laporan Laba Rugi bohong. Kelihatan pendapatan besar, padahal margin sebenarnya tipis (atau malah rugi), karena biaya bahan baku yang beneran kepakai belum dikurangkan dengan benar. Modul Inventory nutup gap ini: melacak barang secara fisik (qty & harga per satuan) dari saat diterima, diproses jadi barang jadi, sampai terjual — supaya HPP bisa dihitung akurat.

## Konsep Inti

- **Barang (Item)** — unit yang dilacak sistem, dua jenis: **bahan baku** (dipakai buat produksi) dan **barang jadi** (yang akhirnya dijual ke customer). Semua barang, tanpa kecuali, pakai metode hitung biaya yang sama — Rata-Rata Tertimbang (lihat di bawah). Tiap barang punya **1 satuan dasar** (kg, pcs, dst) — dipakai buat semua pelacakan stok/biaya (pembelian, produksi, posisi stok). Satuan jual ke customer boleh beda dari satuan dasar ini (lihat submodule "Satuan Jual & Harga" di bawah).
- **Posisi stok per barang** — qty yang tersedia sekarang (di satuan dasar), plus harga rata-rata per satuan. Ini semacam "buku besar fisik" yang dipakai bareng-bareng oleh tiga alur di modul ini: beli (nambah), produksi (nambah barang jadi, ngurangin bahan baku), dan jual (ngurangin barang jadi). Diperbarui tiap kali ada barang masuk (harga rata-rata berubah) atau keluar (qty berkurang, harga rata-rata tetap). Bisa juga disesuaikan langsung ke hasil hitung fisik gudang lewat Stock Opname (lihat submodule di bawah).

**Membeli ≠ Berbiaya**

Ini sering disalahpahami: **membeli bahan baku bukan biaya (expense).** Itu cuma **tukar bentuk aset** — kas/utang berubah jadi Persediaan (aset juga). Baru pas barang itu (dalam bentuk jadi) **benar-benar terjual**, nilainya "keluar" dari Neraca (aset) masuk ke Laporan Laba Rugi (biaya) sebagai HPP.

Ini konsekuensi langsung dari **matching principle** (sudah disinggung di `general-ledger.md`): biaya diakui **bersamaan** dengan pendapatan yang dihasilkannya, bukan pas kas/utang bergerak.

Contoh alur nilai (generik):

| Tahap | Kejadian | Sisi Neraca (Aset) | Sisi Laba Rugi |
|---|---|---|---|
| 1 | Beli bahan baku, belum bayar | Persediaan Bahan Baku naik | — |
| 2 | Bahan baku diproses jadi barang jadi | Pindah dari Persediaan Bahan Baku ke Persediaan Barang Jadi | — |
| 3 | Barang jadi terjual | Persediaan Barang Jadi turun | **HPP muncul**, dicocokkan ke Pendapatan penjualan yang sama |

Nilai Rp yang sama mengalir dari tahap 1 sampai 3 — gak pernah "hilang", cuma pindah kolom, sampai akhirnya keluar sebagai biaya pas barangnya laku.

**Kenapa Butuh Metode Costing**

Masalahnya: harga bahan baku gak selalu sama tiap kali beli. Kalau perusahaan beli bahan yang sama di harga berbeda-beda (batch pertama Rp10.000/unit, batch kedua Rp11.000/unit karena harga naik), pertanyaannya: **pas bahan itu dipakai, harga mana yang dianggap "keluar"?**

Dua metode umum:

- **FIFO (First In, First Out)** — asumsi barang yang masuk duluan, dipakai/dijual duluan. Butuh **tracking per-batch (lot)**: tiap penerimaan barang jadi 1 "lapisan" tersendiri dengan harga masing-masing, dan pas ada pemakaian, sistem "ambil" dari lapisan tertua dulu sampai habis, baru lanjut ke lapisan berikutnya. Contoh: beli 50 unit @ Rp10.000 (Lot A), lalu 50 unit @ Rp11.000 (Lot B). Pakai 60 unit → ambil 50 dari Lot A (Rp500.000) + 10 dari Lot B (Rp110.000) = **Rp610.000** total biaya. Sisa: 40 unit di Lot B (Rp440.000). Lot punya 2 sisi yang gampang keketuker: sisi "lahir" (lot baru terbentuk — dari pembelian, atau dari hasil produksi) dan sisi "dikonsumsi" (qty dari lot yang sudah ada dipakai/dikurangi — jadi input produksi, atau keluar karena terjual). Kata "produksi" bisa muncul di kedua sisi sekaligus untuk 1 kejadian produksi yang sama: bahan baku **dikonsumsi**, barang jadi **lahir** — dua arah berlawanan, dua item berbeda, tapi dipicu 1 kejadian yang sama.
- **Rata-Rata Tertimbang (Weighted Average)** — asumsi semua batch yang belum kepakai diratakan jadi **1 angka biaya per unit**, dihitung ulang tiap ada penerimaan baru. Gak perlu tau lagi batch mana harganya berapa — begitu barang baru masuk, harga lama dan baru langsung "dicampur". Contoh: 50 unit @ Rp10.000 + 50 unit @ Rp11.000 → rata-rata = (500.000+550.000) ÷ 100 = **Rp10.500/unit**. Pakai 60 unit → 60 × Rp10.500 = **Rp630.000**.

FIFO **mengingat riwayat per-batch** (butuh struktur data berlapis — banyak baris aktif sekaligus per barang). Rata-Rata Tertimbang **sengaja melupakan riwayat** dan cuma menyimpan 1 angka gabungan (cukup 1 baris per barang, di-update terus-menerus) — kalau ada sistem yang ngaku pakai Rata-Rata Tertimbang tapi tetap nyimpen riwayat per-batch, itu ambigu, karena justru "melupakan riwayat" itu ciri khasnya. Konsekuensinya: FIFO lebih presisi kalau harga sering naik-turun tajam tapi query/struktur datanya lebih kompleks; Rata-Rata Tertimbang lebih sederhana tapi "meratakan" fluktuasi harga — kurang presisi kalau lonjakan harga signifikan & sering. Beda hasil HPP di atas (Rp610.000 vs Rp630.000) kelihatan kecil di contoh ini, tapi bisa signifikan kalau harga bahan baku fluktuatif terus-menerus dan volume transaksi besar.

**Metode yang Dipakai: Rata-Rata Tertimbang, Satu-Satunya**

Rata-Rata Tertimbang adalah satu-satunya metode costing yang dipakai sistem — berlaku buat semua barang tanpa kecuali, termasuk yang harganya fluktuatif. Alasannya: rata-rata berjalan tetap merefleksikan perubahan harga (kenaikan/penurunan langsung kebawa ke harga rata-rata pas penerimaan baru), cuma gak sepresisi FIFO di level per-batch — trade-off yang diterima demi struktur data & logika yang jauh lebih sederhana, dianggap sepadan buat skala bisnis ini. Pembelian bahan baku sendiri selalu nambah Persediaan (aset) — gak pernah langsung dicatat sebagai Beban, apa pun metode costing-nya.

### Purchase Order & Sales Order (Order) & Penerimaan Barang (3-Way Matching)

**Purchase Order dan Sales Order dipahami sebagai 1 konsep yang sama: "Order", cuma beda arah (beli vs jual).** Strukturnya kembar (sama-sama cuma komitmen, sama-sama opsional, sama-sama bisa dibatalkan sebelum ada realisasi fisik) — konsisten dengan pemasok & customer yang juga dipahami sebagai 1 konsep yang sama (lihat modul Piutang/Utang: "pihak" yang bisa berperan pemasok dan/atau customer). Halaman/formulir di aplikasi **tetap 2 terpisah** (Purchase Order punya halamannya sendiri, Sales Order juga) — ini keputusan tampilan, bukan cerminan bahwa keduanya 2 konsep berbeda di baliknya.

**Purchase Order opsional** — mirip pola di sisi penjualan, penerimaan barang juga bisa dicatat **langsung tanpa Purchase Order** — cocok buat kasus beli dadakan (misal belanja langsung di toko, gak lewat proses pemesanan formal).

**Cara Kerja**
- Sebelum barang fisik berpindah tangan, biasanya ada tahap **komitmen** — sebuah Order: perusahaan memesan barang ke supplier (**Purchase Order/PO**) atau customer memesan barang dari perusahaan (**Sales Order/SO**), mencatat apa yang dipesan, berapa qty, dan harga yang disepakati. Order **belum mengubah apapun di General Ledger** — ini baru rencana/janji, belum kejadian akuntansi (belum ada pertukaran aset/liability, dan buat SO: belum ada piutang/pendapatan yang diakui, karena kewajiban baru dianggap terpenuhi pas kendali barang beneran berpindah, bukan pas dokumen dicetak). Tahap ini **opsional buat kedua arah** — bisa dilewati buat transaksi yang gak direncanakan (beli dadakan, atau jual spontan ke customer kios).
- Begitu barang fisik sampai (sisi beli), dicatat **Goods Receipt Note (GRN)** — bukti penerimaan riil, isinya qty & harga yang **benar-benar** diterima. Kalau GRN ini berasal dari PO, qty & harga bisa dicocokkan ke PO (bisa beda dari yang dipesan). Kalau GRN dibuat langsung tanpa PO, supplier dipilih manual saat itu juga, dan item/qty/harga diketik manual sepenuhnya. Di sisi jual, pemenuhan Order (Goods Issue) **bisa dicicil** — tiap kali sebagian barang dikirim, itu jadi 1 Goods Issue + 1 invoice tersendiri (bukan nunggu semua qty di SO terkirim baru invoice terbit sekali); piutang & pendapatan diakui persis sebesar barang yang beneran udah berpindah, gak lebih gak kurang.
- **3-way matching** (sisi beli) adalah praktik mencocokkan **3 dokumen**: PO (apa yang dipesan), GRN (apa yang diterima), dan Bill/Invoice dari supplier (apa yang ditagih) — berlaku kalau memang ada PO. Tujuannya mencegah: diterima kurang dari yang ditagih, harga beda dari kesepakatan, dan ditagih tanpa barang pernah diterima sama sekali.
- PO/GRN/Bill (atau SO/Goods Issue/Invoice) bisa terjadi di **waktu yang berbeda-beda**. Di sisi beli, **tagihan dibuat dulu, barang masuk menyusul bertahap** dan tiap barang masuk dibuat dari satu tagihan tertentu — lihat submodule "Barang Masuk dari Tagihan" di bawah.
- **Kenapa penerimaan barang (GRN) dan pengiriman barang (Goods Issue) TETAP 2 alur yang beda, walau Order-nya sekarang 1 konsep** — konsekuensi akuntansinya beneran beda: sisi beli cuma nambah Persediaan lawan Pembelian Belum Diterima, karena utangnya sudah dicatat lebih dulu di tagihan (1 jurnal), sisi jual bikin 2 jurnal sekaligus (Piutang/Pendapatan DAN HPP/Persediaan, titik HPP diakui — lihat submodule "Penjualan & Pengakuan HPP" di bawah). Menyatukan "komitmen"-nya masuk akal karena isinya beneran kembar (item, qty, harga, belum ada jurnal), tapi menyatukan "realisasinya" gak masuk akal karena efek pembukuannya beda total.

**Aturan Bisnis**
- Order (baik PO maupun SO) tidak boleh dianggap kejadian akuntansi — gak ada jurnal apa pun sampai barangnya beneran berpindah tangan (GRN buat beli, Goods Issue buat jual).
- Penerimaan barang yang berasal dari Purchase Order tidak boleh melebihi jumlah yang masih tersisa dari yang dipesan (per barang); pengiriman barang yang berasal dari Sales Order juga gak boleh melebihi qty yang dipesan di baris itu. Transaksi langsung tanpa Order (dari kedua sisi) gak punya batas pembanding ini sama sekali.
- Pembelian bahan baku selalu masuk Persediaan (aset), tidak pernah langsung jadi Beban.
- Penerimaan barang langsung (tanpa PO) wajib menyebutkan supplier secara manual — gak ada jalan lain buat tahu siapa yang ditagih.
- Order boleh **dibatalkan** selama belum ada realisasi fisik sama sekali terhadapnya — begitu sudah ada 1 GRN (buat PO) atau 1 Goods Issue (buat SO), Order itu gak bisa dibatalkan lagi (koreksi cukup bikin Order baru). Karena Order memang tidak pernah punya jurnal, membatalkannya juga tidak memunculkan jurnal pembalik apa pun — murni status akhir yang gak bisa diubah lagi.
- Order sama sekali tidak wajib buat kedua arah — transaksi tanpa tahap pemesanan (beli dadakan/jual spontan) tetap sah dan tidak perlu melalui Order.

**Skenario**
- Pesan bahan baku lewat PO, barang datang persis sesuai pesanan — Persediaan naik, harga rata-rata diperbarui, Utang Usaha muncul dari tagihan yang menyertai.
- Pesan bahan baku lagi, tapi harga saat diterima ternyata beda dari yang disepakati di PO — dicatat apa adanya (selisih harga informasional, gak diblokir), cuma qty yang dijaga ketat supaya gak melebihi pesanan.
- Belanja bahan baku dadakan di toko, gak sempat/gak perlu bikin PO dulu — buat tagihan barang dulu (supplier dipilih manual), lalu catat penerimaan barang dari tagihan itu dengan item/qty/harga diketik langsung. Utang Usaha muncul saat tagihannya dibuat, Persediaan naik saat barangnya dicatat masuk (lihat submodule "Barang Masuk dari Tagihan"), persis sama seperti jalur PO.
- Customer pesan 200 unit buat acara tertentu, stok gudang saat dipesan cuma 80 — Sales Order dibuat duluan tanpa jurnal apa pun. Produksi menambah stok belakangan. Barang dikirim 2 tahap (120 lalu 80) — masing-masing tahap memunculkan invoice terpisah, sampai total terkirim sama dengan yang dipesan.
- Customer kios beli langsung barang yang tersedia — tetap lewat jalur biasa (Goods Issue tanpa Sales Order).

**Common Mistakes**
- Menganggap Order (PO maupun SO) sebagai kejadian akuntansi (bikin jurnal) — Order cuma komitmen, jurnal baru muncul pas barang beneran berpindah tangan.
- Mencatat pembelian bahan baku langsung sebagai Beban/HPP — padahal itu masih aset sampai barangnya terjual.
- Menganggap Purchase Order masih wajib buat semua penerimaan barang — sekarang opsional, penerimaan langsung tanpa PO valid buat kasus beli dadakan.
- Menunda invoice sampai seluruh Sales Order terpenuhi — seharusnya tiap pengiriman langsung memunculkan invoice sendiri, sesuai barang yang benar-benar sudah berpindah saat itu.
- Memaksa semua penjualan melalui Sales Order dulu — Sales Order hanya relevan untuk pesanan yang direncanakan, bukan transaksi spontan.
- Menganggap Purchase Order dan Sales Order masih 2 hal yang beda secara mendasar — sekarang cuma beda arah dari 1 konsep Order yang sama; formulir/halamannya tetap kelihatan terpisah di aplikasi, tapi itu keputusan tampilan doang.

### Barang Masuk dari Tagihan (Tagihan Dulu, Barang Menyusul)

**Masalahnya:** barang masuk adalah kejadian fisik, tapi tiap barang harus tertelusur ke tagihan yang membayarnya — gak boleh "tercecer" di sembarang tagihan — dan harga pokok (HPP) harus pasti sejak hari pertama barang ada. Submodule ini memasangkan keduanya: **tagihan barang dibuat dulu** (lihat "Tagihan Dulu, Barang Menyusul" di `docs/domain/accounts-payable.md`), lalu barang yang datang dicatat sebagai barang masuk yang dibuat dari tagihan itu. Cakupan: penerimaan langsung tanpa Purchase Order dan jalur PO sama-sama begitu.

**Cara Kerja**
- **Barang masuk selalu dibuat dari tepat satu tagihan barang.** Supplier ikut dari tagihan; user mengisi nomor surat jalan, item, qty, dan **harga per item sesuai nota** (plus diskon). Stok fisik langsung bertambah dan barang bisa dijual. Gak ada barang masuk tanpa nota, gak ada harga perkiraan.
- Jurnalnya: Debit **Persediaan**, Kredit **Pembelian Belum Diterima** (akun aset yang di-debit saat tagihan barang dibuat). Nilai barang masuk mengurangi kolam tagihan.
- **Harga rata-rata (avg cost) langsung dihitung** (rata-rata tertimbang) dari biaya bersih barang masuk itu, termasuk untuk item yang baru pertama kali masuk. Jadi gak ada stok yang "harganya belum diketahui", gak ada stok yang "belum ditagih", dan gak ada koreksi HPP lintas periode. Avg cost Rp0 hanya berarti satu hal: barangnya memang gratis (lihat "Barang Gratis (Harga Pokok Rp0)").
- **Satu tagihan boleh punya banyak barang masuk** (kiriman bertahap). Daftar barang masuk menampilkan tagihan asalnya, daftar tagihan menampilkan sisa kolam dan umurnya, supaya gak ada nota yang barangnya lupa dicatat.
- **Gak ada revisi harga.** Salah item, qty, atau harga: batalkan barang masuknya lalu catat ulang dari tagihan yang sama (kolam otomatis kembali).
- **Pembatalan barang masuk** membalik jurnal (Debit Pembelian Belum Diterima, Kredit Persediaan) dan mengurangi stok; ditolak kalau stok item itu gak cukup lagi atau barang masuknya sudah diretur.
- **Diskon pembelian** diisi di barang masuk, di dua level: per item (alat bantu di layar yang otomatis terakumulasi ke diskon header) dan per dokumen. Diskon header gak boleh lebih kecil dari jumlah diskon item; selisih lebihnya dianggap diskon dokumen dan dibagi ke baris sebanding nilai. Diskon dihitung langsung ke biaya bersih item, jadi avg cost mencerminkan diskon yang sebenarnya.

**Aturan Bisnis**
- Barang masuk wajib dibuat dari satu tagihan barang aktif milik supplier yang sama; jumlah nilai bersihnya gak boleh melebihi kolam tagihan itu.
- Harga tiap baris wajib diisi sesuai nota. Harga **Rp0 boleh, khusus barang gratis/bonus dari supplier** yang di nota memang tertulis Rp0 — bukan untuk harga yang belum diketahui (harga "perkiraan" tetap gak ada).
- Barang gratis diperlakukan sebagai **potongan harga** — detailnya di submodule "Barang Gratis (Harga Pokok Rp0)" di bawah. Barang masuk yang isinya cuma barang gratis juga boleh; jurnalnya jadi jurnal memo Rp0.
- Barang masuk gak bisa dipindah ke tagihan lain dan gak bisa dibagi ke dua tagihan; kiriman yang ditagih dua nota dicatat sebagai dua barang masuk.
- Barang masuk yang sudah ada tidak diedit; koreksi lewat pembatalan.
- Saldo akun Pembelian Belum Diterima = total sisa kolam semua tagihan barang aktif; saldo yang menggantung berarti ada barang yang belum datang atau sisa yang belum ditutup.

**Skenario**
- Item baru, tagihan Rp1.000.000 untuk 100 pcs. Hari ke-2 datang 60 pcs @Rp10.000 → Persediaan naik Rp600.000, kolam sisa Rp400.000, avg cost langsung Rp10.000, 60 pcs bisa dijual hari itu juga.
- Hari ke-6 datang 40 pcs sisanya → kolam nol, avg cost tetap Rp10.000.
- Salah ketik qty di barang masuk pertama, ketahuan besoknya, stok belum bergerak → batalkan barang masuk (kolam kembali Rp1.000.000), catat ulang yang benar.
- Supplier hanya mengirim 80 pcs, sisanya batal → sisa kolam Rp200.000 ditutup lewat Uang Muka (kalau sudah dibayar), Koreksi Tagihan (kalau belum), atau Selisih Pembulatan (kalau receh).
- Beli 10 dus @Rp100.000, bonus 2 dus (stok awal 0) → dicatat 2 baris: 10 dus @Rp100.000 dan 2 dus @Rp0. Persediaan naik Rp1.000.000, kolam berkurang Rp1.000.000, stok 12 dus, harga rata-rata Rp83.333/dus.

**Common Mistakes**
- Mengira barang masuk bisa dicatat dulu sebelum notanya ada — gak bisa; kalau nominal belum pasti, buat tagihan dari nominal perkiraan lalu koreksi lewat Koreksi Tagihan.
- Menagih satu kiriman ke dua nota dengan satu barang masuk — harus dua barang masuk, masing-masing dari satu nota.
- Menganggap diskon item di layar tersimpan sebagai master data — itu alat bantu hitung; yang tersimpan diskon per baris pada barang masuk.
- Mengisi Rp0 karena harganya belum tahu — Rp0 hanya untuk barang yang memang gratis; harga yang belum pasti dicatat setelah notanya ada.

### Barang Gratis (Harga Pokok Rp0)

**Masalahnya:** supplier kadang memberi barang tanpa bayar — bonus "beli 10 gratis 1", sampel, atau hadiah promosi. Barang itu nyata di gudang dan bisa dijual, tapi biaya perolehannya memang Rp0. Sistem harus bisa mencatat, menjual, menghitung, dan mengembalikannya seperti barang lain.

**Cara Kerja**
- Barang gratis dicatat di barang masuk dengan harga **Rp0** sesuai nota. Secara akuntansi ini **potongan harga pembelian**, bukan pendapatan: gak ada laba yang diakui saat barang datang.
- Rata-rata tertimbang mencampurnya dengan nilai Rp0. Kalau barang itu juga punya stok berbayar, harga rata-ratanya turun. Kalau seluruh stoknya gratis, harga rata-ratanya **Rp0**.
- Saat dijual, HPP-nya ikut rata-rata: HPP kecil (atau Rp0), jadi laba kotornya besar. Di situlah untung dari bonus baru terasa — pas barangnya laku, bukan pas datang.
- Transaksi yang nilainya Rp0 (barang masuk yang isinya cuma barang gratis, penjualan / produksi / retur / selisih opname barang yang harga rata-ratanya Rp0) tetap dicatat lengkap: stok, Kartu Stok, dokumen, dan **jurnal memo Rp0** — jurnal bernomor yang tercatat di buku besar tanpa baris debit/kredit. Jadi tiap transaksi tetap tertelusur ke jurnalnya, dan pembatalannya membuat jurnal memo pembalik.

**Aturan Bisnis**
- Rp0 hanya untuk barang yang memang gratis menurut nota/surat jalan supplier. Harga yang belum diketahui bukan Rp0 — barangnya dicatat setelah notanya ada.
- Harga negatif gak pernah boleh.
- Jurnal memo Rp0 cuma muncul kalau **seluruh** nilai transaksinya Rp0. Transaksi yang sebagian barisnya bernilai tetap dijurnal biasa sebesar nilainya.
- Jurnal manual tetap wajib bernilai — jurnal memo hanya dibuat otomatis oleh transaksi barang.

**Skenario**
- Beli 10 dus @Rp100.000 + bonus 2 dus @Rp0, stok awal 0 → stok 12 dus, harga rata-rata Rp83.333/dus, Persediaan Rp1.000.000. Jual 12 dus → HPP Rp1.000.000.
- Stok masih 5 dus @Rp100.000, besoknya datang 1 dus bonus sendirian → barang masuk bernilai Rp0 dengan jurnal memo, stok 6 dus, harga rata-rata Rp83.333/dus, Persediaan tetap Rp500.000.
- Barang baru, datang 20 pcs sampel gratis → stok 20 pcs, harga rata-rata Rp0. Jual 5 pcs @Rp3.000 → pendapatan Rp15.000, HPP Rp0 (jurnal memo), laba kotor Rp15.000.
- Stock opname barang yang harga rata-ratanya Rp0 kurang 2 pcs → stok turun 2, selisihnya Rp0 (jurnal memo).
- Barang gratis itu kemudian dibeli dengan harga Rp2.000/pcs: stok 15 pcs @Rp0 + 10 pcs @Rp2.000 → harga rata-rata Rp800/pcs.

**Common Mistakes**
- Mencatat barang bonus sebagai pendapatan saat datang — bonus adalah potongan harga pembelian, untungnya diakui saat barangnya terjual.
- Mengisi Rp0 karena harganya belum tahu — HPP barang itu jadi salah sampai dikoreksi.
- Menganggap jurnal memo Rp0 sebagai error — itu tanda transaksinya tercatat walau nilainya nol.

### Koreksi Barang Masuk

Membatalkan barang masuk butuh seluruh qty-nya masih di stok. Kalau sebagian sudah terjual, pembatalan ditolak, padahal yang salah mungkin cuma selisih kecil. Koreksi Barang Masuk menyelesaikan kasus ini: pengguna mengisi barang, qty, dan harga yang benar, lalu dokumen lama dibatalkan dan dokumen baru dibuat dalam satu langkah.

**Cara Kerja**
- Jurnal lama dibalik dan jurnal baru dibuat seperti barang masuk biasa, jadi barang yang belum diterima dari tagihan ikut menyesuaikan.
- **Selisih qty** dianggap masih di stok, karena barang yang gak pernah ada gak mungkin sudah terjual. Stok dan Persediaan berubah sebesar selisih itu.
- **Selisih harga** dibagi dua. Bagian yang masih di stok mengubah Persediaan dan harga rata-rata. Bagian yang sudah terjual masuk HPP periode berjalan: harga naik jadi Debit HPP, Kredit Persediaan; harga turun sebaliknya. Periode lama gak diubah.
- Porsi yang sudah terjual dihitung dari mutasi keluar sejak barang masuk itu dicatat. Dalam Rata-Rata Tertimbang, tiap kali barang keluar, nilai di dalam stok ikut keluar secara proporsional.

**Aturan Bisnis**
- Koreksi biasa ini hanya untuk barang masuk dari Tagihan Barang yang masih aktif.
- Wajib ada alasan, dan nilai barunya gak boleh melebihi nilai barang tagihan yang tersedia. Kalau nota memang lebih besar, naikkan dulu lewat Koreksi Tagihan.
- Qty baru gak boleh lebih kecil dari yang sudah diretur di tagihan itu, dan stok tercatat harus cukup untuk dikurangi sebesar selisihnya.
- Harga koreksi boleh Rp0 untuk barang yang ternyata gratis; stok yang tersisa boleh bernilai Rp0.

**Skenario**
- Tercatat 100 pcs @Rp10.000, yang benar 80, 30 sudah terjual → stok 70 jadi 50, harga rata-rata tetap Rp10.000, HPP gak berubah, Rp200.000 kembali ke barang yang belum diterima.
- Stok 10 @Rp1.000, masuk 10 dengan harga salah ketik Rp10.000 (rata-rata jadi Rp5.500), 5 terjual → setelah koreksi stok 15 @Rp1.000, dan HPP turun Rp22.500 di periode berjalan.
- Salah pilih barang → koreksi ke barang yang benar: stok barang yang salah turun, stok barang yang benar naik.

**Common Mistakes**
- Mengira angka HPP pasti tepat kalau harga stok lain jauh berbeda dan sudah ada penjualan: pembagiannya perkiraan, karena Rata-Rata Tertimbang gak melacak batch. Total jurnal tetap seimbang dan nilai stok tetap cocok dengan buku besar.
- Mengoreksi harga tanpa cek nota: harga jauh dari rata-rata stok memang diberi peringatan, tapi tetap bisa disimpan karena harga supplier bisa berubah.

### Produksi (Bill of Materials & Production Order)

**Cara Kerja**
- Kalau bisnisnya mengolah bahan baku jadi barang jadi (bukan cuma jual-beli barang yang sama persis), perlu ada **resep (Bill of Materials/BOM)** yang mendefinisikan: berapa banyak tiap bahan baku dibutuhkan buat menghasilkan sejumlah barang jadi tertentu. Contoh generik: 1 batch produksi = 5kg Bahan A + 1kg Bahan B → menghasilkan 50 unit Barang Jadi. Resep boleh direvisi kapan saja — revisi ini **tidak mengubah histori produksi yang sudah terjadi**, karena tiap produksi menyimpan salinan angkanya sendiri, bukan mengacu ulang ke resep tiap kali dibaca.
- Pas ada **Production Order** (kejadian produksi beneran), sistem: (1) **konsumsi** bahan baku sesuai resep (dikali berapa batch yang dijalankan) — nilai konsumsi dihitung dari harga rata-rata tertimbang saat itu; (2) **hasilkan** barang jadi sejumlah output resep, dengan nilai/biaya = total biaya bahan baku yang dikonsumsi.
- Ini tetap **tukar aset ke aset** (Persediaan Bahan Baku → Persediaan Barang Jadi) — belum jadi HPP, karena barang jadi belum tentu langsung terjual. Jurnalnya:
  ```
  Debit Persediaan Barang Jadi
    Kredit Persediaan Bahan Baku
  ```
- **Catatan scope:** perhitungan biaya produksi di atas cuma mencakup **biaya bahan baku**. Biaya tenaga kerja langsung & overhead pabrik (listrik produksi, penyusutan mesin produksi, dst) adalah komponen HPP yang sebenarnya juga wajib masuk secara prinsip akuntansi biaya penuh (*full absorption costing*), tapi butuh mekanisme alokasi terpisah — di luar cakupan modul ini untuk saat ini.

**Aturan Bisnis**
- Konsumsi bahan baku tidak boleh melebihi qty yang tersedia di stok.
- Tiap produksi harus tertelusur ke resep (BOM) yang dipakai, dan menyimpan salinan angka bahan baku & biaya yang benar-benar dipakai saat itu — bukan mengacu ulang ke resep.

**Skenario**
- Jalankan 1 batch resep — bahan baku berkurang sesuai takaran (dikali jumlah batch), harga rata-rata bahan baku tidak berubah karena konsumsi (cuma qty yang turun), barang jadi bertambah dengan biaya per unit = total biaya bahan yang dikonsumsi dibagi qty yang dihasilkan.

**Common Mistakes**
- Menganggap produksi (bahan baku → barang jadi) sebagai HPP — itu masih pemindahan antar-aset, HPP baru muncul pas barang jadi itu terjual.

### Penjualan & Pengakuan HPP (Goods Issue)

**Cara Kerja**
- Kebalikan dari penerimaan barang: pas barang jadi **keluar** dari gudang karena terjual, dicatat **Goods Issue** — qty barang jadi yang keluar, dan **biaya pokoknya** (dihitung dari harga rata-rata tertimbang barang jadi itu). Dibuat **bersamaan** dengan invoice penjualan (beda dengan sisi beli, di mana barang masuk dan tagihan sekarang bisa terpisah waktunya). Inilah titik di mana HPP akhirnya **diakui** — dua jurnal jalan bersamaan:
  ```
  Debit  Piutang Usaha / Kas          [harga jual]
  Kredit Pendapatan Penjualan                    [harga jual]

  Debit  Harga Pokok Penjualan (HPP)  [biaya pokok]
  Kredit Persediaan Barang Jadi                  [biaya pokok]
  ```
- Selisih antara harga jual dan HPP = **laba kotor** transaksi itu.
- Sisi jual sekarang **juga** punya tahap komitmen sebelum Goods Issue (Sales Order) — sekarang 1 konsep yang sama dengan Purchase Order (Order, cuma beda arah), lihat submodule "Purchase Order & Sales Order (Order) & Penerimaan Barang" di atas. Tahap ini **opsional**, karena penjualan punya 2 pola sekaligus (spontan dan terencana), gak kayak pembelian yang selalu direncanakan.
- **Catatan lintas modul (retur):** kalau barang yang terjual lewat Goods Issue ini diretur customer, sistem membalik sebagian stok+HPP secara proporsional, pakai harga pokok **snapshot asli** pas barang itu keluar (bukan harga sekarang) — detail penuh ada di dokumentasi Piutang Usaha (Retur Barang/Credit Note). Barang yang diretur diklasifikasi kondisinya per baris: **masih layak jual** (balik jadi stok normal) atau **rusak** (gak balik jadi stok, diakui sebagai Beban Kerugian Barang Rusak) — jadi barang rusak gak pernah lagi "seolah-olah" jadi stok bernilai.

**Aturan Bisnis**
- Pengurangan stok barang jadi (Goods Issue) tidak boleh melebihi qty yang tersedia.
- Goods Issue harus tertelusur ke invoice penjualan yang dibuat bersamaan.

**Skenario**
- Jual sejumlah barang jadi — HPP diakui dari harga rata-rata tertimbang barang jadi itu saat transaksi terjadi, laba kotor = harga jual dikurangi HPP.

**Common Mistakes**
- Menghitung HPP berdasarkan **kapan utang ke supplier dibayar**, bukan berdasarkan **kapan barangnya terjual** — dua hal yang sama sekali gak berhubungan. HPP baru diakui persis di titik Goods Issue ini, gak lebih cepat dan gak lebih lambat.

### Satu Akun Persediaan untuk Toko Jual-Beli

**Cara Kerja**
- Sistem membedakan dua akun persediaan: **Persediaan Bahan Baku** (tempat barang masuk saat dibeli) dan **Persediaan Barang Jadi** (tempat biaya pokok dikurangi saat barang terjual). Pembagian ini cocok untuk usaha yang memproduksi: bahan baku dibeli, diproduksi, lalu barang jadi dijual.
- Untuk toko yang **murni jual-beli**, barang yang dibeli adalah barang yang sama yang dijual. Kalau dua akun itu dipakai apa adanya, barang masuk lewat akun pertama dan keluar lewat akun kedua: akun pertama kelihatan kelebihan, akun kedua bersaldo **minus**, padahal jumlah keduanya benar.
- Aturan akuntansinya: **barang keluar dari akun yang sama dengan tempat barang itu masuk.** Karena itu toko jual-beli memakai **satu akun persediaan** (mis. "Persediaan Barang Dagang") untuk pembelian maupun penjualan. Caranya lewat pengaturan Default Akun: peran persediaan untuk pembelian dan peran persediaan untuk penjualan diarahkan ke akun yang sama.
- Kasir (POS) mengikuti pengaturan yang sama dengan penjualan lewat halaman ERP, jadi semua jalur penjualan mengurangi akun persediaan yang sama.

**Aturan Bisnis**
- Dua peran Default Akun boleh menunjuk ke akun yang sama; sistem tidak melarangnya.
- Perubahan Default Akun tidak mengoreksi transaksi lama. Saldo minus yang sudah terlanjur terbentuk dipindahkan dengan **satu jurnal reklasifikasi** (Debit akun yang minus, Kredit akun yang kelebihan, sebesar saldo minusnya).
- Jumlah kedua akun persediaan tidak berubah oleh perbaikan ini; yang berubah hanya pembagiannya. HPP, laba rugi, dan total aset tetap sama.

**Skenario**
- Beli 100 pcs Rp10.000 lalu jual 40 pcs: sebelum perbaikan, Bahan Baku Rp1.000.000 dan Barang Jadi minus Rp400.000. Sesudah perbaikan, satu akun Rp600.000.

**Common Mistakes**
- Mengira laporan laba rugi ikut salah karena saldo minus. HPP-nya benar; yang janggal hanya pembagian aset.
- Memperbaiki saldo minus dengan mengedit HPP atau mengubah jurnal lama. Cukup jurnal reklasifikasi, jurnal lama tidak disentuh.
- Lupa bahwa kasir (POS) dulu menulis akun Barang Jadi langsung di programnya, tidak membaca Default Akun, sehingga mengubah Default Akun saja tidak cukup sebelum POS diperbarui.

### Kategori & Brand Barang

**Cara Kerja**
- Seiring katalog barang bertambah banyak, staff butuh cara ngelompokin & nyari barang cepat — bukan cuma scroll manual di 1 tabel panjang. 2 atribut deskriptif ditambahkan ke barang: **Kategori** (pengelompokan jenis barang, mis. "Alat Makan"/"Perlengkapan Dapur") dan **Brand** (merek/pemasok lini produk, mis. "Lion Star"/"Maspion").
- Keduanya **katalog terkontrol** (dipilih dari daftar tetap, bukan teks bebas) — pola yang sama persis kayak katalog kategori biaya tambahan yang udah ada di AR/AP/POS (`charge_categories`): daftar dikelola sendiri (nambah/nonaktifkan), barang tinggal pilih dari situ. Ini nyegah variasi tulisan yang beda-beda buat 1 hal yang sama ("Lion Star" vs "lion star" vs "LionStar") — kalau teks bebas, filter/pengelompokan jadi gak akurat karena string-nya gak persis sama.
- **Opsional, independen satu sama lain** — barang boleh gak punya kategori, gak punya brand, salah satu, atau keduanya. Barang lama (sebelum fitur ini) otomatis gak punya keduanya, gak perlu di-backfill paksa.
- **1 barang → maksimal 1 kategori, 1 brand** (bukan multi-kategori/tag) — cukup buat kebutuhan pengelompokan simpel, bukan sistem tagging.
- Murni metadata deskriptif — sama sekali gak menyentuh perhitungan stok/HPP/jurnal, gak ada RPC baru.

**Aturan Bisnis**
- Kategori dan brand masing-masing dikelola sebagai katalog independen (bisa dinonaktifkan tanpa dihapus, pola sama katalog lain) — barang yang udah kepilih ke kategori/brand yang dinonaktifkan tetap nunjukin nilainya (snapshot, gak ilang), cuma gak muncul lagi di pilihan buat barang baru.
- Menonaktifkan kategori atau brand gak mempengaruhi barang yang udah pernah dikaitkan ke situ.

**Skenario**
- Piring Plastik & Gelas Plastik dikategorikan "Alat Makan", brand "Maspion" (dari CV Sumber Plastik) — gampang difilter bareng pas nyari.
- Ember Plastik 10L dikategorikan "Perlengkapan Rumah Tangga", brand "Lion Star" (dari PT Plastindo Jaya).

**Common Mistakes**
- Bikin kategori/brand jadi teks bebas per barang (bukan katalog terkontrol) — variasi penulisan bikin filter/pengelompokan gak akurat.
- Mewajibkan tiap barang harus punya kategori/brand — barang lama & barang yang emang gak jelas mereknya (curah/racikan sendiri) harus tetap bisa disimpan tanpa keduanya.

### Satuan Jual & Harga (Multi Unit of Measure)

**Cara Kerja**
- Barang bisa dijual ke customer dalam **satuan yang beda dari satuan dasarnya**. Contoh: sebuah barang satuan dasarnya "pcs" (dipakai buat pelacakan stok), tapi bisa dijual per pcs ATAU per lusin (isi 12) — dua pilihan satuan jual, masing-masing punya harga sendiri.
- Tiap barang boleh (opsional) dikasih 1 atau lebih "satuan jual" — masing-masing punya **faktor konversi** ke satuan dasar (berapa satuan dasar = 1 satuan jual ini) dan **harga jual per satuan jual itu**. Satuan dasar sendiri juga terhitung sebagai "satuan jual" (faktor konversi 1) — jadi kalau barang cuma dijual dalam 1 satuan aja (kasus paling umum), cukup 1 baris data: satuan dasar + harganya.
- **Sisi stok/HPP SELALU dihitung di satuan dasar** — begitu customer pilih "beli 2 lusin", sistem otomatis konversi jadi qty satuan dasar (2 × 12 = 24 buah) SEBELUM ngurangin stok/ngitung HPP. Barang besar/kecil kemasannya, `avg_cost` dan posisi stok gak pernah "ngerti" satuan jual — cuma ngerti satuan dasar.
- **Harga per satuan jual itu independen, BUKAN hasil kali otomatis dari harga satuan dasar.** Harga per lusin biasanya dikasih diskon grosir (misal Rp22.000/lusin, bukan 12 × Rp2.000 = Rp24.000) — itu keputusan bisnis yang diisi manual per satuan jual, bukan dihitung sistem.
- Cuma relevan buat transaksi yang melibatkan barang fisik — invoice financial-only (jasa, atau barang yang gak dilacak stok) gak pernah nyentuh satuan tambahan sama sekali, karena emang gak ada referensi ke barang di situ.
- **Tiga pola input yang beda, tergantung internal vs jual vs beli:**
  - **Internal** (qty produksi, hasil hitung fisik/Stock Opname): input qty bisa **campuran beberapa satuan sekaligus** dalam 1 baris (misal sebagian dus penuh, sebagian pack lepas, sebagian pcs satuan) — tiap satuan yang berlaku buat barang itu muncul sebagai kolom isian sendiri, sistem jumlahkan otomatis ke qty satuan dasar. Cocok di sini karena gak ada harga sama sekali yang perlu diurus — cuma soal konversi qty.
  - **Jual** (Sales Order, Jual Barang/Goods Issue): user pilih **1 satuan** dari satuan-satuan yang punya harga jual, lalu isi qty — harga otomatis muncul dari harga satuan itu, **gak ada input harga manual sama sekali**. Barang yang belum punya satuan berharga gak bisa dipilih buat dijual sampai adminnya isi dulu harganya. Pola ini konsisten dengan pemilihan satuan yang dipakai di aplikasi kasir (POS).
  - **Beli** (Purchase Order, Terima Barang): user pilih **1 satuan** juga (dropdown SEMUA satuan barang itu, gak difilter yang punya harga jual), lalu isi qty **dan** harga beli MANUAL untuk satuan itu. Beda dari sisi jual: harga beli gak pernah otomatis, karena harga jual ke customer (yang tersimpan di data satuan barang) gak ada hubungannya sama harga beli dari supplier — sistem ini gak nyimpen "harga beli referensi" terpisah. Kalau 1 kali terima barang campur kemasan dengan harga beda per satuan, dipecah jadi beberapa baris (1 baris = 1 satuan).

**Aturan Bisnis**
- **Nama satuan dasar bisa diganti** lewat Edit Item. Nama di daftar satuan jual (baris satuan dasar) ikut berubah otomatis; kalau nama barunya sudah dipakai satuan jual lain milik barang itu, perubahan ditolak. Penggantian nama tidak mengonversi apa pun: stok dan dokumen tersimpan sebagai angka di satuan dasar, hanya labelnya yang berganti.
- **Format tampil qty di seluruh aplikasi**: jumlah selalu ditampilkan dalam kombinasi satuan dari yang terbesar, diikuti total satuan dasar dalam kurung, misalnya `1 ikat 3 bungkus (234 lembar)`. Bagian yang nol tidak ditampilkan. Kalau jumlahnya lebih kecil dari satuan terkecil di atas satuan dasar (atau barang hanya punya satuan dasar), tampil biasa tanpa kurung, misalnya `7 lembar`. Ini hanya tampilan: stok dan perhitungan tetap di satuan dasar.
- Tiap barang maksimal punya 1 "satuan dasar" (faktor konversi wajib 1) — sisanya boleh berapa pun satuan tambahan.
- Qty yang beneran dikonsumsi/ditambah ke stok SELALU di satuan dasar, gak peduli kombinasi/pilihan satuan apa yang dipakai user pas input.
- Harga tiap satuan independen — gak wajib proporsional ke harga satuan dasar. Nominal invoice/pesanan **otomatis diturunkan** dari harga satuan yang dipilih di sisi jual; nominal PO/Terima Barang tetap ketik manual (gak ada harga beli referensi tersimpan).
- Faktor konversi tiap satuan harus bilangan bulat (gak boleh pecahan), tapi antar satuan 1 barang **tidak wajib kelipatan satu sama lain** — mis. lembar=1, bungkus=100, pack=1000, sak=19.200 boleh walau sak bukan kelipatan pack (ikut kemasan nyata di gudang). Layar posisi stok/kartu barang tetap menampilkan angka gabungan ("1 sak, 8 bungkus") dengan mengambil satuan terbesar dulu lalu sisanya ke satuan lebih kecil; hasilnya selalu tepat, hanya kombinasi satuannya bisa kurang ringkas kalau faktornya gak nested.

**Skenario**
- Barang dijual pakai satuan jual bukan satuan dasar (misal 1 lusin) — user pilih "lusin" di layar Sales Order/Goods Issue, harga otomatis muncul dari harga satuan itu (bisa beda dari harga satuan dasar × faktor konversi, biasanya diskon grosir), qty & harga dikonversi ke satuan dasar sebelum dicatat.
- Barang dibeli dalam satuan "dus" (bukan pcs lepasan) — user pilih "dus" di layar Purchase Order, isi qty & harga beli per dus sendiri (gak ada auto-fill), dikonversi ke satuan dasar sebelum dicatat.
- Barang punya 3 satuan: pcs (dasar), pack (isi 12), box (isi 144). User hitung barang ini (Stock Opname/qty produksi) dengan campuran 2 pcs + 2 pack + 0 box dalam 1 baris — sistem jumlahkan otomatis jadi 26 pcs (2×1 + 2×12 + 0×144) sebelum dicatat ke stok, user gak perlu hitung sendiri atau pura-pura semuanya 1 satuan.

**Common Mistakes**
- Nyimpen qty transaksi di satuan JUAL/BELI (misal "2", maksudnya 2 lusin) tanpa dikonversi ke satuan dasar — stok kelihatan cuma berkurang/bertambah dikit padahal fisiknya jauh lebih banyak, HPP juga keitung jauh lebih kecil dari seharusnya.
- Menghitung harga per satuan jual sebagai hasil kali otomatis dari harga satuan dasar (misal harga lusin dipaksa = 12 × harga per buah) — mengabaikan diskon grosir yang biasanya memang beda dari harga eceran. Harga tiap satuan diisi manual sekali di data master barang, bukan dihitung ulang tiap transaksi.
- Pakai pola "isi qty campur beberapa satuan sekaligus" di layar jual/beli (Sales Order/Goods Issue/Purchase Order) — itu cocoknya buat internal doang. Jual butuh pilih 1 satuan biar harga bisa otomatis muncul; beli butuh pilih 1 satuan biar harganya jelas per baris (bisa beda-beda per satuan).
- Nyoba samain harga beli dari supplier dengan harga jual ke customer yang tersimpan di data satuan barang — dua hal yang gak berhubungan, harga beli PO/Terima Barang selalu ketik manual.

### Kode Scan Barang (Barcode/QR per Barang & per Satuan Jual)

**Cara Kerja**
- Kasir toko fisik butuh cara cepat identifikasi barang pas checkout — scan kode di kemasan, bukan cari manual satu-satu dari katalog. Ada **2 level kode scan**, keduanya opsional dan bisa dipakai bareng:
  - **Kode barang** (1 kode per barang) — buat barang tanpa label pabrik per kemasan (kasus umum toko plastik: ikat/bal/dus dikemas sendiri). Admin cukup cetak **1 label** per barang, bukan 1 label per satuan. Scan kode ini masuk keranjang dalam **satuan jual default** barang itu (lihat di bawah), dan kasir bisa ganti satuannya lewat dropdown di baris keranjang tanpa scan ulang.
  - **Kode satuan** (1 kode per satuan jual) — buat barang pabrikan yang kemasannya memang sudah punya label sendiri-sendiri (dus beda kode dari pcs). Scan kode ini langsung masuk keranjang dalam satuan persis itu, tanpa lewat satuan default. Kode satuan **tidak lagi dibuat lewat tombol generate di halaman barang** (barang tanpa label pabrik cukup pakai kode barang, supaya admin tidak perlu cetak label per satuan); kode satuan yang sudah ada tetap tampil, bisa dicetak ulang, dan tetap bekerja saat scan.
- **Satuan jual default**: tiap barang punya 1 satuan jual yang ditandai sebagai default scan kode barang. Kalau admin belum menandai, otomatis **satuan dasar**, jadi barang lama tetap jalan tanpa diisi ulang. Satuan default **wajib salah satu satuan yang punya harga jual** (satuan tanpa harga memang gak bisa dijual).
- Saat scan, sistem cocokkan teks kode ke kode satuan dulu (hasilnya satuan persis), baru ke kode barang (hasilnya satuan default).
- Kode bisa dari 2 sumber, dan sistem memperlakukan keduanya **sama persis** — cuma teks yang dicocokkan pas scan, gak peduli asal-usulnya:
  - **Barcode pabrik** — barang bermerek yang udah ada label EAN-13/UPC dari produsen, tinggal discan & disimpan apa adanya pas input satuan jual itu.
  - **Kode internal** — buat barang yang gak punya label pabrik (barang curah, racikan sendiri, atau produk lokal kecil yang emang gak pernah didaftarin ke standar barcode resmi). Sistem sediakan tombol generate kode urutan internal (format `SKU-TAHUN-00001`, sama polanya kayak nomor dokumen lain di sistem ini) + render QR siap-print langsung dari halaman barang, tanpa perlu aplikasi/alat cetak label terpisah.
- Gak ada validasi format ketat (EAN-13/UPC checksum dst) — kolomnya nerima teks apa aja, karena kode QR yang digenerate sendiri emang gak wajib ikutin standar retail resmi.
- Gak wajib diisi — barang/satuan yang gak pernah discan (dijual manual, ditimbang, atau dipilih dari katalog POS) boleh dibiarkan kosong selamanya, gak ada dampak ke bagian modul lain.

**Aturan Bisnis**
- Kode scan harus unik lintas **SEMUA kode, baik kode barang maupun kode satuan** (gak boleh 2 barang/satuan beda punya kode yang sama, dan kode barang gak boleh sama dengan kode satuan manapun) — kalau bentrok, scan jadi ambigu dan bisa keliru nge-charge harga barang lain.
- Kode barang dan kode satuan gak wajib diisi, dan gak ada aturan "kalau 1 satuan barang X punya kode, semua satuan barang X juga harus punya" — independen per baris. Barang yang pakai kode barang boleh sekaligus punya kode satuan untuk sebagian kemasannya.
- Satuan jual default harus salah satu satuan jual milik barang itu sendiri, dan harus punya harga jual. Kalau harga satuan default dikosongkan/dihapus, default balik ke satuan dasar.
- Satuan jual default cuma dipakai di **scan kode barang di kasir (POS)**. Klik barang dari katalog POS dan form Sales Order/Jual Barang gak berubah dari cara kerjanya sekarang.
- Di keranjang kasir, tiap kombinasi (barang, satuan) satu baris — pembeli boleh beli 1 dus + 3 pcs barang yang sama sebagai 2 baris. Kalau kasir mengganti satuan sebuah baris jadi satuan yang sudah ada barisnya untuk barang yang sama, kedua baris digabung (qty dijumlahkan). **Stok dicek gabungan semua baris barang yang sama, di satuan dasar** (bukan per baris), jadi 100 pcs + 1 bal (125 pcs) ditolak langsung kalau stok total cuma 150 pcs, tanpa nunggu kasir klik bayar.
- Kode scan murni identitas lookup, sama sekali gak menyentuh perhitungan stok/HPP/jurnal — mengubah atau menghapus kode gak berdampak retroaktif ke transaksi yang udah pernah pakai satuan itu (transaksi udah menyimpan qty & harga hasil resolusinya sendiri, gak balik nunjuk ke kode).

**Skenario**
- Piring Plastik dijual 3 satuan: pcs, lusin, pack isi 6. Toko Makmur Jaya cuma bikinin kode buat "pack isi 6" (paling sering dijual retail & discan) — pcs dan lusin dibiarkan tanpa kode, tetap dijual manual lewat katalog seperti biasa.
- Ember Plastik 10L gak ada barcode dari PT Plastindo Jaya (pabrik plastik lokal kecil). Pak Herman generate kode internal dari sistem, cetak label QR-nya, tempel ke rak/kemasan ember — Mbak Rina discan kode itu di kasir buat checkout cepat.
- Kantong Plastik A dijual per pcs, ikat (isi 5), bal (isi 125), dos (isi 1250), semuanya kemasan sendiri tanpa barcode pabrik. Pak Herman cukup bikin **1 kode barang** dan set satuan jual default = ikat. Kasir scan kode itu sekali: masuk keranjang "Kantong Plastik A — 1 ikat". Pelanggan ternyata beli 2 bal: kasir ganti dropdown ke bal dan qty ke 2 (harga ikut harga bal), stok terpotong 2 × 125 = 250 pcs.
- Stok Kantong Plastik B tinggal 3.000 pcs. Kasir scan lalu ganti ke 3 dos (3 × 1.250 = 3.750 pcs) — ditolak langsung di layar kasir karena melebihi stok, tanpa nunggu server menolak pas bayar.

**Common Mistakes**
- Cuma nyediain kode di level barang tanpa satuan default yang jelas — scan gak tau satuan mana yang harus dimasukkan ke keranjang. Makanya kode barang selalu dipasangkan dengan satuan jual default (otomatis satuan dasar kalau belum diset).
- Cuma nyediain kode per satuan jual buat barang yang kemasannya dikemas sendiri — admin dipaksa cetak dan tempel 1 label per satuan per barang (barang 4 satuan = 4 label), dan salah tempel label berarti salah harga. Kode per satuan paling cocok buat barang pabrikan yang labelnya memang sudah ada dari produsen.
- Mengira harga ikut dari kodenya — yang menentukan harga adalah satuan yang terpilih di keranjang, bukan kode yang discan.
- Mewajibkan format ketat (EAN-13/UPC numerik + checksum) buat semua kode — menolak kode generate-sendiri (apalagi QR yang bisa encode teks bebas) yang emang gak dirancang ikutin standar itu.

### Stock Opname (Penyesuaian Stok Fisik)

**Cara Kerja**
- Semua transaksi stok yang udah dibahas (beli, produksi, jual, retur, write-off) itu **tercatat lewat kejadian yang jelas**. Tapi ada 1 sumber selisih yang gak pernah lewat transaksi apa pun: susut alami, salah catat lama, atau kehilangan tanpa penjelasan pasti. Stock Opname = proses hitung fisik stok gudang secara berkala, dibandingkan ke posisi stok yang tercatat di sistem, lalu **sistem disesuaikan mengikuti hasil hitung fisik** — karena fisiknya itu kebenaran, bukan sebaliknya.
- Beda mendasar dari retur/write-off: opname **gak menempel ke 1 transaksi tertentu**. Dokumen sumbernya justru **hasil hitung fisik itu sendiri** (kapan dihitung, siapa yang hitung), bukan nunjuk ke invoice/bill/credit note manapun.
- Selisih bisa 2 arah, masing-masing diakui ke akun **terpisah** (bukan digabung/netting) — biar laporan tetap nunjukin rincian per item, bukan cuma hasil akhir gabungan:
  - **Kurang** (fisik < sistem) — kerugian, diakui sebagai beban:
    ```
    Debit Beban Selisih Persediaan
      Kredit Persediaan (Bahan Baku/Barang Jadi, sesuai jenis barangnya)
    ```
  - **Lebih** (fisik > sistem) — biasanya ada penerimaan/kejadian lama yang kelewat dicatat, diakui sebagai pendapatan:
    ```
    Debit Persediaan (Bahan Baku/Barang Jadi, sesuai jenis barangnya)
      Kredit Pendapatan Selisih Persediaan
    ```
- Nilai selisih dihitung dari **harga rata-rata berjalan barang itu saat opname terjadi** (bukan harga historis) — konsisten sama cara Rata-Rata Tertimbang bekerja di modul ini (gak nyimpen asal-usul per batch).
- 1 sesi opname boleh mencakup banyak barang sekaligus (misal hitung fisik seluruh gudang hari yang sama) — tiap barang punya arah selisihnya sendiri-sendiri, gak di-*netting* jadi 1 angka gabungan sebelum dijurnal. Barang yang hasil hitungnya **PAS** (gak ada selisih) gak menghasilkan catatan apa pun — gak ada yang perlu disesuaikan.
- Cuma qty yang disesuaikan — harga rata-rata berjalan barang itu **tidak berubah** (opname soal jumlah fisik, bukan soal harga per unit).

**Aturan Bisnis**
- Selisih kurang dan lebih diakui ke akun terpisah (Beban vs Pendapatan Selisih Persediaan), gak digabung jadi 1 angka bersih.
- Nilai selisih dihitung dari harga rata-rata berjalan barang itu saat opname, bukan harga historis.
- Barang tanpa selisih (hasil hitung fisik = catatan sistem) gak menghasilkan pencatatan apa pun.
- Opname gak boleh dicatat ke periode akuntansi yang udah ditutup — soal integritas pembukuan umum, bukan aturan khusus opname.

**Skenario**
- Opname 1 sesi, banyak barang sekaligus — sebagian barang selisih kurang (jadi beban), sebagian selisih lebih (jadi pendapatan), sebagian pas (gak ada catatan) — masing-masing diproses independen sesuai arahnya sendiri.

**Common Mistakes**
- Menggabungkan (netting) semua selisih dalam 1 sesi opname jadi 1 angka bersih sebelum dijurnal — kehilangan rincian per barang, gak bisa lagi lihat "barang apa yang sebenarnya hilang" vs "barang apa yang ternyata lebih".
- Memakai harga historis (harga pas barang itu pertama masuk) buat menghitung nilai selisih — harusnya harga rata-rata berjalan yang berlaku SAAT opname terjadi.
- Mencatat opname lewat jalur transaksi yang udah ada (retur, write-off, goods issue) — opname gak punya "lawan transaksi" (customer/supplier) sama sekali, butuh jalur sendiri.

### Koreksi Satuan (Salah Faktor Konversi)

**Cara Kerja:** Qty tiap transaksi stok tersimpan dalam satuan dasar (mis. bungkus), bukan satuan yang diketik user. Kalau faktor satuan besar salah (mis. 1 dos dianggap 10.000 bungkus padahal 20), semua dokumen yang diketik dalam satuan itu membawa qty yang salah, dan mengganti faktor di master item tidak memperbaiki dokumen lama. Sistem tidak bisa menebak dokumen mana yang diketik dengan satuan besar, jadi user yang mencentang barang masuk, barang keluar, dan stock opname yang salah. Sistem lalu menghitung ulang kartu stok urut waktu input: qty yang benar per dokumen, harga rata-rata yang benar di tiap titik, dan HPP yang benar untuk tiap penjualan. Dokumen lama tidak diedit; koreksi dicatat sebagai dokumen baru bertanggal hari koreksi, berisi selisih qty, jurnal koreksi HPP per penjualan, pembalikan jurnal opname yang dicentang, dan satu jurnal selisih sisa (idealnya hanya pembulatan) ke akun penyesuaian persediaan. Nilai rupiah barang masuk tidak berubah, hanya qty dan harga per unit.

**Aturan Bisnis:**
- Hanya admin yang boleh menerapkan koreksi; pratinjau terbuka untuk semua.
- Koreksi bertanggal hari koreksi, bukan tanggal dokumen asli, jadi laba rugi bulan-bulan lama tidak berubah; seluruh koreksi nilai jatuh di periode berjalan.
- Stock opname yang dibuat untuk "menambal" qty yang salah wajib dicentang bersama dokumennya, kalau tidak stok hasil koreksi dihitung dua kali dan jadi negatif.
- Dokumen yang sudah dibatalkan (barang masuk dibatalkan atau dikoreksi ulang, penjualan di-void) secara ekonomi tidak pernah terjadi, jadi diabaikan dari hitung ulang dan tidak perlu dikoreksi.
- Koreksi ditolak kalau saldo stok hasil hitung ulang negatif di titik mana pun, atau kalau hasil hitung ulang tanpa koreksi tidak cocok dengan saldo sekarang (riwayat tidak bisa ditiru), punya mutasi produksi/retur, atau pernah dikoreksi satuannya.
- Satu dokumen hanya bisa dikoreksi satuannya sekali, dan koreksi tidak bisa diedit atau dihapus.

**Skenario:**
- Sedotan 1 dos = 20 bungkus tercatat 10.000: pembelian 1 dos tercatat 10.000 bungkus, penjualan tercatat 500 kali lipat, opname memaksa stok ke hitungan fisik dan membuang nilai persediaan yang sebenarnya benar sebagai selisih stok. Setelah koreksi: qty tiap dokumen kembali wajar, harga rata-rata naik ke harga sebenarnya, opname salah dibalik, dan nilai persediaan kembali ke nilai pembelian yang belum terjual.

**Common Mistakes:**
- Mengira opname bisa membetulkan salah satuan: opname menilai selisih dengan harga rata-rata yang sudah salah, sehingga nilai persediaan yang benar ikut dibuang jadi beban.
- Hanya mencentang barang masuk, lupa penjualan dan opname: saldo jadi negatif dan koreksi ditolak.
- Selisih sisa di pratinjau besar tapi tetap diterapkan: biasanya ada dokumen salah yang belum dicentang.

### Kartu Stok / Riwayat Mutasi per Item

**Cara Kerja**
- Semua submodule di atas (beli, produksi, jual, retur, write-off, opname) masing-masing sudah nyatet transaksinya sendiri-sendiri. Tapi posisi stok yang ditampilkan ke user cuma nunjukin **saldo akhir** — persis rekening bank yang cuma nunjukin "Saldo: Rp 5.000.000" tanpa daftar transaksi apa pun. Kalau saldo suatu barang kelihatan gak sesuai ekspektasi, gak ada cara langsung menjawab "kenapa segini" tanpa buka manual satu-satu ke setiap jenis transaksi yang mungkin menyentuh barang itu.
- Kartu Stok menutup ini — klik 1 barang, lihat **riwayat kronologis** semua kejadian yang menggerakkan qty barang itu (tanggal, jenis kejadian, dokumen sumbernya, qty masuk/keluar, saldo berjalan setelah baris itu) — persis buku tabungan: tiap baris nunjukin transaksi + saldo setelahnya, bukan cuma angka akhir.
- Ini murni **lapisan riwayat/audit trail** di atas posisi stok yang sudah ada — bukan cara baru menghitung qty/HPP. Posisi stok (qty & harga rata-rata berjalan) dihitung dan disimpan independen dari fitur ini.
- Tiap baris riwayat tertelusur balik ke dokumen sumber aslinya (invoice penjualan, bukti terima barang, production order, dst) — konsisten sama prinsip semua transaksi harus tertelusur ke dokumen sumber.
- Kartu Stok bisa **dicetak** (tombol "Cetak Kartu Stok" di tab Kartu Stok halaman detail barang; bisa disimpan jadi PDF lewat dialog cetak browser). Cetakan selalu menunjukkan **posisi stok saat ini**: seluruh riwayat dari awal sampai hari ini, tanpa cetak mundur ke tanggal lampau, lengkap dengan tanggal & jam cetak. Harga yang tampil di cetakan cuma **harga jual per satuan** (sesuai satuan jual yang diatur di barang); harga pokok (HPP/rata-rata) sengaja tidak dicetak supaya lembar ini aman dibagikan ke pihak luar.
- Ada juga cetakan **Kartu Stok Semua Barang** dari halaman Stock Position: satu daftar berisi tiap barang, stok saat ini, dan harga jual per satuan (tanpa HPP/nilai persediaan), lengkap tanggal & jam cetak. Isinya mengikuti filter yang sedang aktif di layar (default: hanya barang yang ada stok) dan mencakup semua halaman, bukan hanya halaman yang tampil. Ini daftar posisi stok, bukan riwayat mutasi — riwayat tetap per barang.

**Aturan Bisnis**
- Kartu Stok gak pernah jadi sumber kebenaran baru buat qty atau HPP — cuma cerminan dari transaksi yang udah tercatat di modul lain. Kalau suatu saat ada perbedaan antara jumlah riwayat dan saldo akhir yang tercatat, saldo akhir yang dianggap benar — riwayatnya yang harus diperbaiki, bukan sebaliknya.
- Riwayat mencakup SEMUA jenis kejadian yang bisa menggerakkan stok barang, bukan cuma jalur transaksi inti (beli/produksi/jual) — termasuk juga retur (dari customer maupun ke supplier), barang rusak yang ditulis-jadi-beban, penggantian garansi, dan penyesuaian hasil hitung fisik.

**Skenario**
- Pemilik curiga stok Tepung Terigu turun drastis padahal gak inget ada penjualan besar bulan ini — buka Kartu Stok barang itu, lihat baris demi baris: sekian kilo masuk dari pembelian, sekian kilo keluar buat produksi, ada penyesuaian opname karena selisih hitung fisik — penyebabnya ketahuan tanpa perlu buka satu-satu halaman transaksi yang berbeda-beda.

**Common Mistakes**
- Menganggap Kartu Stok sebagai sumber kebenaran baru buat saldo stok — posisi stok (qty & harga rata-rata berjalan) yang sudah ada tetap yang utama, Kartu Stok cuma riwayat pendukung yang menjelaskan bagaimana angka itu terbentuk.

### Dashboard Arus Barang

**Cara Kerja**
- Kartu Stok menjawab "kenapa stok **satu** barang segini". Dashboard Arus Barang menjawab untuk **semua barang sekaligus** dalam satu periode: **barang apa yang terjual** dan **barang apa yang dibeli**, masing-masing berapa banyak. Hanya dua hal itu yang dilacak.
- Murni lapisan baca di atas riwayat mutasi yang sama dengan Kartu Stok. Tidak ada pencatatan baru, dan saldo stok tidak dihitung ulang.
- Periode dipilih bebas. Pengguna memilih **Barang Keluar (Terjual)**, yang menjadi pilihan awal, atau **Barang Masuk (Dibeli)**. Tabel berisi barang dan qty-nya.
  ```
  Terjual = Penjualan (invoice dan POS) - penjualan yang dibatalkan
  Dibeli  = Barang diterima dari supplier - penerimaan yang dibatalkan
  ```
- Retur (dari customer maupun ke supplier), produksi, dan selisih opname **tidak dihitung**. Semuanya tetap terlihat di Kartu Stok barang itu.
- **Hanya barang yang punya penjualan atau pembelian di periode yang tampil.**
- **Qty tampil dalam kombinasi satuan** (format baku di seluruh aplikasi, lihat submodule "Satuan Jual & Harga"). Semua satuan barang dipakai, dan daftar satuannya ditampilkan sebagai chip di bawah nama barang. Nama barang menaut ke Kartu Stoknya.

**Aturan Bisnis**
- Dokumen yang dibatalkan bukan penjualan atau pembelian, jadi qty-nya dikurangkan dari angka terjual atau dibeli.
- Karena hanya dua jenis kejadian yang dihitung, angka di sini **bukan** perubahan stok. Saldo awal + masuk − keluar tidak sama dengan saldo akhir, dan dashboard ini memang tidak menampilkan saldo.
- Qty antarbarang tidak dijumlahkan karena satuannya bisa berbeda. Konversi satuan hanya tampilan; stok tetap di satuan dasar.

**Skenario**
- Tepung: terima dari supplier 300, penerimaan 50 dibatalkan, jual 120, penjualan 20 dibatalkan, dipakai produksi 200, opname -10. Dibeli = 250, Terjual = 100. Produksi dan opname tidak muncul di sini.
- Barang tanpa penjualan selama periode: tidak muncul di daftar Barang Keluar.

**Common Mistakes**
- Mengira angka Terjual atau Dibeli sama dengan perubahan stok. Retur, produksi, dan opname ikut mengubah stok tetapi tidak dihitung di sini.
- Menjumlahkan qty barang berbeda satuan menjadi satu angka.
