# Accounts Receivable — Nagih Piutang Termin

## Masalah yang Diselesaikan

General Ledger bisa nyatet piutang timbul (Debit Piutang Usaha) pas jual dengan termin. Tapi itu baru "kejadiannya kecatet" — belum ada mekanisme buat:

- Tau **siapa** yang berutang (identitas customer belum ada datanya sendiri, cuma nempel di catatan bebas transaksi jurnal).
- Tau **kapan jatuh tempo** tiap piutang, dan **berapa termin** yang disepakati per customer.
- Nyatet pelunasan dan tau **piutang mana yang udah/belum lunas**, termasuk kalau pelunasannya nyicil.
- Bikin **aging report** (piutang mana yang udah lewat jatuh tempo) buat nagih.

AR nutup gap ini: nambah lapisan "siapa berutang, berapa, kapan jatuh tempo, udah dibayar berapa" di atas General Ledger yang udah ada.

## Konsep Inti

- **Customer** — master data pelanggan yang berutang dengan termin. Punya termin default (misal net-7, net-14) yang dipakai ngitung jatuh tempo tiap invoice baru. Bukan data transaksional — kalau terminnya berubah, cukup diubah di data yang sama, gak perlu bikin catatan baru; perubahan cuma berlaku ke invoice **baru** ke depan, invoice lama yang jatuh temponya udah ditetapkan gak ikut geser.
- **AR Invoice** — piutang timbul, 1 kejadian "kirim barang, belum dibayar". Tiap invoice bikin 1 jurnal: **Debit Piutang Usaha, Kredit Pendapatan**. Jatuh tempo dihitung sekali saat invoice dibuat (dari termin customer saat itu) dan gak berubah lagi setelahnya, walau termin customer berubah belakangan.
- **AR Payment** — piutang berkurang, kejadian bayar beneran. Selalu nutup **1 invoice spesifik** (gak ada bayar gabungan beberapa invoice sekaligus), boleh **dicicil** (kurang dari sisa tagihan, 1 invoice boleh dibayar berkali-kali dari waktu ke waktu), tapi gak boleh **lebih dari sisa tagihan** (overpay ditolak keras — gak ada kelebihan bayar yang jadi saldo mengambang). Tiap pembayaran bikin 1 jurnal: **Debit Kas/Bank, Kredit Piutang Usaha**, sejumlah yang beneran dibayar.
  - **Kenapa cicil boleh tapi overpay gak boleh**: cicil adalah praktik dagang wajar — customer bayar sebagian, sisanya nanti, tetap taat ke invoice yang sama. Overpay beda soal — kalau dibiarkan, kelebihannya jadi saldo bebas yang bisa dipakai kapan saja ke invoice mana saja, rawan gak jelas pertanggungjawabannya. Makanya: cicil bebas, kelebihan bayar ditolak dari titik pencatatan.
  - Pengecualian sempit: pelunasan dengan sisa tagihan **dibulatkan** (uang riil gak bisa membayar sen/receh) dianggap lunas — lihat submodule "Selisih Pembulatan Pelunasan".
- **Status invoice** (lunas/sebagian/belum) — selalu dihitung ulang dari total pembayaran yang sudah diterima dibanding nilai invoice, bukan status yang disimpan/di-update manual.

### Credit Hold

Tidak ada mekanisme penolakan otomatis untuk invoice baru berdasarkan batas kredit atau keterlambatan piutang customer — customer tidak punya batas kredit maupun toleransi keterlambatan yang disimpan/dicek sistem. Penagihan piutang telat ditangani lewat reminder dan renegosiasi cicilan, dilakukan manual oleh staf, bukan lewat blokir otomatis sistem.

### Diskon & Harga Khusus Penjualan

Diskon penjualan dan harga khusus per pelanggan sekarang dikelola lewat **Program Harga & Diskon** — satu mesin tunggal yang menggantikan "aturan diskon per barang/kategori" dan promo "Beli N Gratis X" (dicabut, belum ada penggantinya). Konsep, aturan, dan skenarionya ada di `docs/domain/promotion-programs.md`.

Yang tetap berlaku di sisi AR: diskon di sini selalu **trade discount** — potongan yang disepakati saat invoice/Sales Order dibuat, tidak pernah punya baris jurnal sendiri (invoice langsung dicatat di nilai net). Cash/settlement discount (misal "2/10 net 30") di luar scope. Staf tidak bisa mengetik harga atau diskon bebas di Sales Order/Jual Barang — harga datang dari harga normal satuan jual atau dari Program yang berhak; satu-satunya pengecualian adalah diskon manual kasir POS (lihat `docs/domain/pos.md`).

### Retur Barang (Credit Note)

Kalkulasi outstanding invoice (`ar_invoice_remaining()`) mengikutsertakan saldo excess retur yang direklasifikasi keluar dari Piutang Usaha, sama seperti di sisi AP.

**Cara Kerja**
- Customer ngembaliin barang yang udah diinvoice — kejadian bisnis nyata (barang beneran balik), bukan koreksi "invoice salah dari awal". Invoice asli gak diubah/dibatalkan sama sekali — retur dicatat sebagai catatan tambahan yang mengurangi sisa tagihan.
- Dua jalur, otomatis terdeteksi dari jenis invoicenya (user gak perlu milih manual):
  - **Financial-only** — invoice yang barangnya gak dilacak stoknya (item yang emang gak diikutin lewat pencatatan stok, atau transaksi lama). Retur cukup 1 jurnal:
    ```
    Debit Retur & Potongan Penjualan
      Kredit Piutang Usaha
    ```
  - **Full (stok + HPP)** — invoice yang barangnya dilacak stok & harga pokoknya (metode Rata-Rata Tertimbang). Retur bikin 2 jurnal sekaligus:
    ```
    Debit Retur & Potongan Penjualan
      Kredit Piutang Usaha

    Debit Persediaan Barang Jadi
      Kredit Harga Pokok Penjualan
    ```
    Nilai HPP yang dibalik pakai harga **snapshot asli** pas barang itu keluar, bukan harga sekarang — biar konsisten sama biaya yang beneran diakui waktu itu. Barang yang balik masuk lagi ke stok yang aktif — **semua barang retur jalur full selalu direstock**, gak ada lagi klasifikasi kondisi (layak jual/rusak) per baris di titik retur ini. Kalau ternyata barang yang balik itu rusak, itu ditangani belakangan lewat penyesuaian Stock Opname terpisah (submodule "Stock Opname" di `docs/domain/inventory.md`) — bukan bagian dari alur retur.
- Kenapa pakai akun kontra "Retur & Potongan Penjualan" (bukan langsung mengurangi Pendapatan Penjualan): biar "penjualan kotor" (nilai invoice asli) tetap keliatan utuh di histori, terpisah dari "berapa yang balik".
- Retur independen dari status bayar invoice — tetap bisa dibuat baik invoice-nya belum dibayar, sebagian, maupun udah lunas penuh.
- **Kalau invoice udah lunas, retur bikin sisa tagihan jadi negatif** — perusahaan "berutang" balik ke customer sejumlah itu. Butuh mekanisme sendiri buat ini, bukan cuma dibiarkan sebagai angka minus: tanpa itu, gak ada cara resmi buat customer mencairkan haknya, padahal secara bisnis dia berhak dapat refund atau ganti barang. Dicatat ke akun liability terpisah "Saldo Kredit Retur Customer" — biar riwayatnya tetap bisa ditelusuri balik ke retur mana yang jadi sumbernya.
- Kelebihan tagihan ini (**Saldo Kredit dari Retur**) terdeteksi otomatis begitu 1 retur bikin sisa tagihan invoice itu turun di bawah nol — bagian yang "kelebihan" (bukan seluruh nominal retur, cuma porsi yang gak ketampung sisa tagihan yang ada) langsung dicairkan jadi saldo resmi lewat jurnal reklasifikasi:
  ```
  Debit Piutang Usaha
    Kredit Saldo Kredit Retur Customer
  ```
- **Cuma SATU cara aktif nyelesaiin saldo ini** — TIDAK BOLEH "dititip"/dipakai motong invoice lain:
  1. **Direfund tunai** — Debit Saldo Kredit Retur Customer, Kredit Kas/Bank.

- Kenapa opsi "dipakai motong invoice lain" gak dibolehkan: sama alasan larangan overpay jadi saldo mengambang di Konsep Inti — gak mau ada saldo yang "ngambang" bisa dipakai kapan aja ke invoice mana aja.
- Sengaja gak ada batas waktu retur (umur invoice vs tanggal retur). Retur diterima/ditolak murni keputusan manual staf di luar sistem.
- Batasan yang tetap dijaga otomatis: retur gak boleh dicatat ke periode akuntansi yang udah ditutup — ini soal integritas pembukuan umum (semua transaksi tunduk aturan ini), bukan aturan khusus retur.
- Retur bukan penukaran barang — retur cuma "barang balik", gak otomatis bikin barang pengganti keluar lagi. Fitur ganti barang garansi sudah dicabut (2026-11-02).

**Aturan Bisnis**
- Total retur (akumulasi) terhadap 1 invoice gak boleh ngelebihin nilai invoice itu (jalur financial-only) atau qty yang beneran terjual (jalur full).
- Retur harus tetap bisa dibuat walau invoice udah lunas/ada pembayaran — beda dari pembatalan invoice biasa yang menolak kalau udah ada pembayaran.
- Retur gak boleh dicatat ke periode yang sudah ditutup.
- Saldo kredit retur cuma boleh diselesaikan lewat refund tunai — gak boleh dipakai motong invoice lain.
- Total yang dicairkan/disettle dari saldo kredit retur gak boleh melebihi nominal saldo yang tersisa.

**Skenario**
- Retur barang, invoice financial-only, belum lunas — sisa tagihan turun langsung dari nominal retur.
- Retur barang, invoice yang stoknya dilacak, udah lunas — 2 jurnal (kontra-revenue + reversal HPP), stok masuk lagi, sisa tagihan jadi negatif (jadi saldo kredit).
- Saldo kredit dari retur, direfund tunai — retur setelah invoice lunas bikin sisa tagihan negatif, excess-nya otomatis dicairkan jadi saldo resmi, lalu direfund tunai (satu-satunya cara aktif menyelesaikan saldo ini sekarang).

**Common Mistakes**
- Retur mereduksi Pendapatan Penjualan langsung (bukan lewat akun kontra) — bikin nilai "penjualan kotor" asli gak keliatan lagi di histori.
- Retur jalur full pakai harga sekarang buat reversal HPP/nilai stok balik (bukan harga snapshot asli) — bikin nilai stok gak konsisten kalau harga produksi udah berubah sejak barang itu keluar.
- Retur ditolak untuk invoice yang udah lunas/ada pembayaran — retur harus tetap bisa jalan, hasilnya boleh aja bikin saldo kredit.
- Bikin aturan baru "gak boleh retur ke periode tertutup" secara khusus — itu udah otomatis berlaku dari aturan umum integritas pembukuan, gak perlu aturan duplikat.
- Excess dari retur negatif dicatat ke akun saldo kredit yang sama dengan kelebihan bayar biasa — harus akun terpisah, beda asal jurnal.
- Excess dari retur dihitung dari seluruh nominal retur (bukan cuma bagian yang ngelebihin sisa tagihan) — bikin dobel hitung kalau sisa tagihannya masih ada sebagian.
- Kasih jalan lagi buat saldo kredit retur "dititip"/dipakai motong invoice lain — keputusan bisnis udah eksplisit cuma refund tunai.
- Nyoba klasifikasi kondisi barang (layak jual/rusak) di titik retur — itu bukan lagi tanggung jawab alur retur, barang rusak ditangani belakangan lewat Stock Opname setelah retur selesai direstock.

### Uang Muka / DP (Deposit)

**Cara Kerja**
- Customer bayar duluan sebelum ada invoice — biasanya buat pesanan/produk custom made-to-order yang belum dikerjain. Beda dari pembayaran biasa: pembayaran biasa selalu mengasumsikan ada tagihan yang mau dilunasin, sementara DP diterima sebelum tagihan itu ada sama sekali.
- Kenapa gak langsung dicatat sebagai pengurang Piutang Usaha kayak pembayaran biasa: karena piutangnya belum ada. Prinsip pengakuan pendapatan bilang pendapatan diakui pas barang/jasa diserahkan, bukan pas duit diterima — jadi DP itu bukan pendapatan, itu **kewajiban** (perusahaan "berutang" barang/jasa atau uang balik ke customer sampai pesanannya jadi). Dicatat ke akun liability "Uang Muka Penjualan".
- Empat kejadian, empat jurnal berbeda:
  1. **DP diterima** — Debit Kas/Bank, Kredit Uang Muka Penjualan. Belum nyentuh Piutang Usaha atau Pendapatan sama sekali.
  2. **DP diterapkan ke invoice** (begitu barang jadi & invoice diterbitkan) — Debit Uang Muka Penjualan, Kredit Piutang Usaha. Reklasifikasi, ngurangin sisa tagihan invoice itu.
  3. **DP hangus** (order dibatalin SEBELUM invoice ada, kebijakan non-refundable — umum dipakai kalau ada biaya yang udah kadung dikeluarkan buat penuhin pesanan custom itu) — Debit Uang Muka Penjualan, Kredit **Pendapatan Lain-lain** (bukan Pendapatan Penjualan — ini bukan hasil jual barang, jadi harus kepisah biar Laba Rugi gak nyampur "penjualan beneran" sama "DP hangus").
  4. **DP direfund tunai** (order dibatalin, tapi kali ini perusahaan yang memutuskan balikin duitnya — kasus khusus, kebijakan defaultnya tetap non-refundable) — Debit Uang Muka Penjualan, Kredit Kas/Bank. Gak ada dampak Laba Rugi sama sekali — murni uang balik ke customer, beda dari hangus yang jadi Pendapatan Lain-lain.
- **Penyelesaian 1 DP boleh campuran** — sebagian barang tetap dikirim (diterapkan ke invoice), sebagian duit dibalikin sebagai itikad baik (refund), sisanya baru dianggap hangus. Ketiga jalur ini sama-sama boleh sebagian-sebagian, asal totalnya gak ngelebihin nilai DP awal.
- **Interaksi sama pembatalan invoice**: kalau invoice yang DP-nya udah diterapkan ternyata perlu dibatalin (misal salah input), pembatalan itu ikut membalikkan jurnal penerapan DP-nya juga — biar DP-nya otomatis balik jadi belum dipakai (siap dipakai ulang/direfund/dihanguskan), bukan nyangkut jadi piutang minus yang gak jelas asalnya.

**Aturan Bisnis**
- DP gak boleh langsung diakui sebagai Pendapatan atau pengurang Piutang Usaha saat diterima — wajib lewat akun kewajiban dulu.
- DP hangus dicatat ke Pendapatan Lain-lain, bukan Pendapatan Penjualan biasa.
- Total penyelesaian DP (diterapkan + refund + hangus) gak boleh melebihi nilai DP awal.
- Kalau invoice yang DP-nya sudah diterapkan dibatalkan, penerapan DP itu wajib ikut dibalik.

**Skenario**
- DP diterima lalu diterapkan penuh ke invoice — 3 jurnal terpisah (terima DP, terbitkan invoice, terapkan DP), sisa tagihan invoice berkurang sejumlah DP.
- DP hangus — order dibatalin sebelum invoice ada, DP jadi Pendapatan Lain-lain, gak ada invoice yang pernah dibuat sama sekali.
- Invoice yang DP-nya udah diterapkan ternyata dibatalin (salah input) — pembatalan otomatis ikut membalikkan penerapan DP, DP balik jadi belum dipakai.

**Common Mistakes**
- Mengakui DP sebagai Pendapatan (atau langsung ngurangin Piutang Usaha) pas diterima — piutangnya belum ada, dan barang/jasanya belum diserahkan.
- DP hangus dicatat ke Pendapatan Penjualan biasa — harus ke Pendapatan Lain-lain, biar gak nyampur sama hasil jualan beneran.
- Batalin invoice yang DP-nya udah diterapkan tanpa ikut membalikkan penerapan DP-nya — Piutang Usaha customer itu bakal nyasar jadi minus, dan DP-nya nyangkut gak jelas statusnya.

### Piutang Tak Tertagih (Bad Debt Write-off)

Tidak ada mekanisme write-off untuk piutang yang beneran gak akan tertagih — piutang tetap tercatat apa adanya sampai dilunasi atau diretur, gak ada jalur khusus buat "menghapusnya" dari pembukuan.

### Kategori Campur & PPN

**Cara Kerja**
- 1 invoice ke customer kadang isinya campuran kategori pendapatan — misal Rp500.000 Pendapatan Penjualan Barang + Rp20.000 Pendapatan Jasa Pengiriman, kalau perusahaan mau memisahkan kedua kategori itu di laporan.
- Admin bisa menyiapkan daftar kategori pendapatan tambahan (misal "Jasa Pengiriman"), dan staf AR bisa menambahkan baris kategori itu saat membuat invoice — nominalnya tetap diinput manual per invoice, gak ada nilai default.
- PPN Keluaran (kalau relevan) dihitung otomatis oleh sistem dari tarif yang diset admin, ditambahkan ke Piutang Usaha (customer ikut berutang pajaknya) — bukan diketik manual.
- Berlaku juga untuk invoice yang lahir dari penjualan barang jadi (Goods Issue) — mekanismenya sama, cuma dipicu dari alur yang berbeda.

**Aturan Bisnis**
- Staf AR tidak memilih akun pembukuan bebas untuk kategori tambahan — hanya dari daftar yang sudah disiapkan admin.

**Skenario**
- Invoice ke sebuah customer berisi Rp500.000 barang + Rp20.000 jasa antar — dicatat sebagai 1 invoice dengan 2 baris kategori pendapatan, Piutang Usaha tetap 1 angka Rp520.000.

**Common Mistakes**
- Memaksa invoice campuran jadi 1 kategori saja — bikin laporan pendapatan per channel jadi gak akurat.
- Membiarkan PPN Keluaran diketik manual di luar invoice — beresiko lupa dicatat atau gak nempel ke dokumen sumber yang benar.

### Selisih Pembulatan Pelunasan

**Cara Kerja**
- Mekanismenya sama persis dengan sisi AP — konsep lengkap (kenapa bill/invoice tetap dicatat dengan pecahan, kenapa yang dicatat selalu uang riil, satuan pembulatan per metode bayar) dijelaskan di `docs/domain/accounts-payable.md` submodule "Selisih Pembulatan Pelunasan", gak didobel di sini.
- Yang beda cuma **arah jurnalnya**, karena di AR kita yang menerima uang. Prinsipnya tetap satu: kalau posisi kita diuntungkan = Pendapatan, kalau dirugikan = Beban.
- Pelanggan membayar kurang (dibulatkan ke bawah, kita merelakan receh) — **Beban**:
  ```
  Debit Kas/Bank [uang yang diterima]          Kredit Piutang Usaha [sisa tagihan]
  Debit Beban Selisih Pembulatan [selisih]
  ```
- Pelanggan membayar lebih (dibulatkan ke atas, misal "kembaliannya gak usah") — **Pendapatan**:
  ```
  Debit Kas/Bank [uang yang diterima]   Kredit Piutang Usaha [sisa tagihan]
                                         Kredit Pendapatan Selisih Pembulatan [selisih]
  ```

**Aturan Bisnis**
- Sistem gak pernah menaikkan tagihan pelanggan. Pembulatan ke atas hanya terjadi kalau pelanggan sendiri yang menyerahkan uang lebih — sesuai prinsip perlindungan konsumen (gak boleh membulatkan ke atas secara sepihak).
- Batas, satuan, dan pengecualian lainnya sama dengan sisi AP.

**Skenario**
- Sisa invoice Rp254.861,70 (setelah cicilan transfer Rp1.000.000), pelanggan bayar tunai Rp254.800 → lunas, Beban Selisih Pembulatan Rp61,70.
- Sisa yang sama, pelanggan bayar tunai Rp254.900 dan merelakan kembalian → lunas, Pendapatan Selisih Pembulatan Rp38,30.
- Bayar tunai Rp254.000 → cicilan biasa, sisa Rp861,70. Bayar tunai Rp255.000 → ditolak (kasih kembalian dulu).

**Common Mistakes**
- Sama dengan sisi AP. Tambahan khusus AR: membulatkan ke atas tagihan pelanggan secara sepihak (misal invoice Rp387.239,60 "ditagih" Rp387.240 tanpa kembalian) — itu bukan keputusan sistem, dan berisiko melanggar perlindungan konsumen.
