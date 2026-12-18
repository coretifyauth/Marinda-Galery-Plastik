-- 0073: dalam 1 Program, 1 barang boleh punya harga tetap DAN diskon sekaligus.
-- Menggantikan aturan 0072 "harga tetap ATAU diskon". Harga tetap menentukan harga satuan; diskon
-- Program (barang/kategori, tier qty) dihitung DI ATAS harga tetap itu. Fungsi resolve_program_discount
-- sudah menerima jumlah (qty x harga) dari pemanggil, jadi gak perlu diubah.

begin;

drop trigger promotion_program_prices_vs_discounts_guard_trigger on promotion_program_prices;
drop trigger promotion_program_discounts_vs_prices_guard_trigger on promotion_program_discounts;
drop function promotion_program_prices_vs_discounts_guard();

commit;
