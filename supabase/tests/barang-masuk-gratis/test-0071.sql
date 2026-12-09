\set ON_ERROR_STOP on
-- Tes migration 0071 (barang gratis, harga pokok Rp0, jurnal memo). Database LOKAL saja. Dijalankan dalam satu transaksi
-- yang di-ROLLBACK di akhir, jadi data lokal gak berubah. Lihat README.md.
begin;
select set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111111","role":"authenticated","email":"tester@example.com"}', true);

insert into app_user_signup_whitelist (email, role_name) values ('tester@example.com', 'admin') on conflict do nothing;
insert into auth.users (id, email, aud, role) values ('11111111-1111-1111-1111-111111111111', 'tester@example.com', 'authenticated', 'authenticated') on conflict do nothing;
insert into app_user_roles (user_id, role_name) values ('11111111-1111-1111-1111-111111111111', 'admin') on conflict do nothing;
do $$ begin
  if not exists (select 1 from app_settings) then
    perform bootstrap_default_accounts();
    perform complete_onboarding('Toko Uji');
  end if;
end $$;

create or replace function pg_temp.assert_eq(p_label text, p_actual numeric, p_expected numeric, p_tol numeric default 0.01) returns void language plpgsql as $$
begin
  if p_actual is null or abs(p_actual - p_expected) > p_tol then
    raise exception 'ASSERT GAGAL [%]: actual=% expected=%', p_label, p_actual, p_expected;
  end if;
end $$;
create or replace function pg_temp.assert_true(p_label text, p_cond boolean) returns void language plpgsql as $$
begin
  if p_cond is not true then raise exception 'ASSERT GAGAL [%]', p_label; end if;
end $$;
create or replace function pg_temp.expect_error(p_sql text, p_contains text) returns void language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    if position(p_contains in sqlerrm) = 0 then
      raise exception 'Error beda dari yang diharapkan: [%] (harusnya mengandung "%")', sqlerrm, p_contains;
    end if;
    return;
  end;
  raise exception 'Seharusnya error "%" tapi berhasil: %', p_contains, p_sql;
end $$;
create or replace function pg_temp.role_acct(p_role text) returns uuid language sql as $$
  select account_id from app_default_account_settings where role_key = p_role
$$;
create or replace function pg_temp.bal(p_account uuid) returns numeric language sql as $$
  select coalesce(sum(debit - credit), 0) from journal_lines where account_id = p_account
$$;
create or replace function pg_temp.pbill(p_goods numeric, p_supplier uuid) returns uuid language plpgsql as $$
begin
  return create_ap_bill_with_goods_pool(p_supplier, current_date, 'Tagihan uji', 'APB-T-' || substr(gen_random_uuid()::text, 1, 8),
    pg_temp.role_acct('ap.payable'), p_goods, null);
end $$;
create or replace function pg_temp.ln(p_item uuid, p_qty numeric, p_cost numeric) returns jsonb language sql as $$
  select jsonb_build_object('item_id', p_item, 'qty_received', p_qty, 'unit_cost', p_cost)
$$;
create or replace function pg_temp.grnl(p_bill uuid, p_lines jsonb, p_disc numeric default 0) returns uuid language plpgsql as $$
begin
  return create_goods_receipt(p_bill, current_date, null, p_lines, pg_temp.role_acct('inventory.raw_material'), null, p_disc);
end $$;
create or replace function pg_temp.sell(p_item uuid, p_customer uuid, p_qty numeric) returns uuid language plpgsql as $$
begin
  return create_goods_issue(p_customer, current_date, 'Penjualan uji', 'ARI-T-' || substr(gen_random_uuid()::text, 1, 8),
    jsonb_build_array(jsonb_build_object('account_id', pg_temp.role_acct('ar.revenue'), 'amount', p_qty * 3000)),
    pg_temp.role_acct('ar.receivable'),
    jsonb_build_array(jsonb_build_object('item_id', p_item, 'qty_issued', p_qty, 'unit_price', 3000)),
    pg_temp.role_acct('inventory.hpp'), pg_temp.role_acct('inventory.raw_material'), false);
end $$;
create or replace function pg_temp.avg(p_item uuid) returns numeric language sql as $$
  select avg_cost from inventory_balances where item_id = p_item
$$;
create or replace function pg_temp.qty(p_item uuid) returns numeric language sql as $$
  select qty_on_hand from inventory_balances where item_id = p_item
$$;
create or replace function pg_temp.line_count(p_entry uuid) returns bigint language sql as $$
  select count(*) from journal_lines where journal_entry_id = p_entry
$$;
create or replace function pg_temp.pbd_gap() returns numeric language sql as $$
  select pg_temp.bal(pg_temp.role_acct('inventory.purchase_not_received'))
       - coalesce((select sum(remaining) from ap_bill_goods_pool_status where bill_status <> 'dibatalkan'), 0)
$$;
create temp table t_ctx as select pg_temp.pbd_gap() as gap0,
  pg_temp.bal(pg_temp.role_acct('inventory.raw_material')) as inv0,
  pg_temp.bal(pg_temp.role_acct('inventory.hpp')) as hpp0;

do $$
declare
  s uuid := gen_random_uuid(); c uuid := gen_random_uuid();
  i1 uuid := gen_random_uuid(); i2 uuid := gen_random_uuid(); i3 uuid := gen_random_uuid();
  i4 uuid := gen_random_uuid(); i5 uuid := gen_random_uuid();
  inv uuid := pg_temp.role_acct('inventory.raw_material');
  hpp uuid := pg_temp.role_acct('inventory.hpp');
  ctx t_ctx%rowtype;
  b uuid; g uuid; g2 uuid; issue uuid; inv_id uuid; je uuid; rev uuid; op uuid;
begin
  select * into ctx from t_ctx;
  insert into counterparties (id, name, payment_term_days) values (s, 'Supplier Uji', 30), (c, 'Customer Uji', 30);
  insert into counterparty_type_mapping (counterparty_id, role) values (s, 'supplier'), (c, 'customer');
  insert into items (id, name, item_type, uom, inventory_account_id) values
    (i1, 'Uji 1', 'RAW_MATERIAL', 'pcs', inv), (i2, 'Uji 2', 'RAW_MATERIAL', 'pcs', inv),
    (i3, 'Uji 3', 'RAW_MATERIAL', 'pcs', inv), (i4, 'Uji 4', 'RAW_MATERIAL', 'pcs', inv),
    (i5, 'Uji 5', 'RAW_MATERIAL', 'pcs', inv);

  -- T1 beli 10 @100.000 + bonus 2 @0 di dokumen yang sama, stok awal 0 -> rata-rata 83.333,33; jurnal biasa
  b := pg_temp.pbill(1000000, s);
  g := pg_temp.grnl(b, jsonb_build_array(pg_temp.ln(i1, 10, 100000), pg_temp.ln(i1, 2, 0)));
  perform pg_temp.assert_eq('T1 qty', pg_temp.qty(i1), 12);
  perform pg_temp.assert_eq('T1 avg', pg_temp.avg(i1), 83333.33);
  perform pg_temp.assert_eq('T1 persediaan', pg_temp.bal(inv) - ctx.inv0, 1000000);
  perform pg_temp.assert_eq('T1 kolam habis', ap_bill_pool_remaining(b), 0);
  perform pg_temp.assert_eq('T1 jurnal 2 baris', pg_temp.line_count((select journal_entry_id from goods_notes where id = g)), 2);
  raise notice 'T1 OK';

  -- T2 bonus datang sendirian (dokumen seluruhnya gratis) untuk barang yang masih punya stok -> jurnal memo tanpa baris
  g := pg_temp.grnl(b, jsonb_build_array(pg_temp.ln(i1, 1, 0)));
  je := (select journal_entry_id from goods_notes where id = g);
  perform pg_temp.assert_true('T2 punya jurnal', je is not null);
  perform pg_temp.assert_eq('T2 jurnal memo', pg_temp.line_count(je), 0);
  perform pg_temp.assert_eq('T2 qty', pg_temp.qty(i1), 13);
  perform pg_temp.assert_eq('T2 avg', pg_temp.avg(i1), 76923.08);
  perform pg_temp.assert_eq('T2 persediaan tetap', pg_temp.bal(inv) - ctx.inv0, 1000000);
  -- batalkan: pembalik jurnal memo juga memo, stok & avg kembali
  rev := cancel_goods_receipt(g, current_date);
  perform pg_temp.assert_eq('T2 pembalik memo', pg_temp.line_count(rev), 0);
  perform pg_temp.assert_eq('T2 batal qty', pg_temp.qty(i1), 12);
  perform pg_temp.assert_eq('T2 batal avg', pg_temp.avg(i1), 83333.33, 0.02);
  raise notice 'T2 OK';

  -- T3 barang baru seluruhnya gratis -> avg 0, dijual: HPP Rp0 (jurnal memo), pendapatan tetap tercatat; lalu dibatalkan
  b := pg_temp.pbill(1000000, s);
  g := pg_temp.grnl(b, jsonb_build_array(pg_temp.ln(i2, 20, 0)));
  perform pg_temp.assert_eq('T3 avg 0', pg_temp.avg(i2), 0);
  issue := pg_temp.sell(i2, c, 5);
  perform pg_temp.assert_eq('T3 stok', pg_temp.qty(i2), 15);
  perform pg_temp.assert_eq('T3 HPP memo', pg_temp.line_count((select journal_entry_id from goods_notes where id = issue)), 0);
  perform pg_temp.assert_eq('T3 HPP total_cost 0', (select total_cost from goods_note_lines where goods_note_id = issue), 0);
  perform pg_temp.assert_eq('T3 HPP gak bergerak', pg_temp.bal(hpp) - ctx.hpp0, 0);
  inv_id := (select transaction_id from goods_notes where id = issue);
  perform cancel_ar_invoice(inv_id, current_date, 'JE-T3');
  perform pg_temp.assert_eq('T3 batal stok', pg_temp.qty(i2), 20);
  raise notice 'T3 OK';

  -- T4 stock opname barang ber-avg 0: kurang dan lebih -> selisih Rp0, jurnal memo
  op := record_stock_opname(current_date, 'SOP-T-1',
    jsonb_build_array(jsonb_build_object('item_id', i2, 'qty_actual', 18, 'inventory_account_id', inv)),
    pg_temp.role_acct('inventory.shortage_expense'), pg_temp.role_acct('inventory.surplus_revenue'));
  perform pg_temp.assert_eq('T4 kurang qty', pg_temp.qty(i2), 18);
  perform pg_temp.assert_eq('T4 kurang memo', pg_temp.line_count((select journal_entry_id from stock_opname_lines where stock_opname_id = op)), 0);
  op := record_stock_opname(current_date, 'SOP-T-2',
    jsonb_build_array(jsonb_build_object('item_id', i2, 'qty_actual', 19, 'inventory_account_id', inv)),
    pg_temp.role_acct('inventory.shortage_expense'), pg_temp.role_acct('inventory.surplus_revenue'));
  perform pg_temp.assert_eq('T4 lebih qty', pg_temp.qty(i2), 19);
  raise notice 'T4 OK';

  -- T5 barang gratis lalu dibeli: 15 @0 + 10 @2.000 -> 800
  b := pg_temp.pbill(1000000, s);
  g := pg_temp.grnl(b, jsonb_build_array(pg_temp.ln(i3, 15, 0)));
  g := pg_temp.grnl(b, jsonb_build_array(pg_temp.ln(i3, 10, 2000)));
  perform pg_temp.assert_eq('T5 avg', pg_temp.avg(i3), 800);
  raise notice 'T5 OK';

  -- T6 harga negatif tetap ditolak; jurnal yang sebagian barisnya 0 tetap ditolak
  perform pg_temp.expect_error(format($q$select pg_temp.grnl(%L, %L::jsonb)$q$, b,
    jsonb_build_array(pg_temp.ln(i3, 1, -1))), 'negatif');
  perform pg_temp.expect_error(format($q$select create_journal_entry(current_date, 'x', 'JE-T6', %L::jsonb)$q$,
    jsonb_build_array(
      jsonb_build_object('account_id', inv, 'debit', 100, 'credit', 0),
      jsonb_build_object('account_id', hpp, 'debit', 0, 'credit', 100),
      jsonb_build_object('account_id', hpp, 'debit', 0, 'credit', 0))), 'check');
  raise notice 'T6 OK';

  -- T7 diskon header dengan baris gratis di posisi terakhir: seluruh diskon jatuh ke baris berbayar
  b := pg_temp.pbill(1000000, s);
  g := pg_temp.grnl(b, jsonb_build_array(pg_temp.ln(i4, 10, 1000), pg_temp.ln(i4, 1, 0)), 500);
  perform pg_temp.assert_eq('T7 diskon baris gratis', (select discount_amount from goods_note_lines where goods_note_id = g and unit_cost = 0), 0);
  perform pg_temp.assert_eq('T7 diskon baris berbayar', (select discount_amount from goods_note_lines where goods_note_id = g and unit_cost > 0), 500);
  raise notice 'T7 OK';

  -- T8 koreksi: barang masuk berbayar ternyata gratis (stok masih utuh) -> avg 0, Persediaan kembali
  b := pg_temp.pbill(1000000, s);
  g := pg_temp.grnl(b, jsonb_build_array(pg_temp.ln(i5, 5, 1000)));
  g2 := revise_goods_receipt(g, current_date, null, jsonb_build_array(pg_temp.ln(i5, 5, 0)), 0, 'Ternyata bonus', current_date);
  perform pg_temp.assert_eq('T8 qty', pg_temp.qty(i5), 5);
  perform pg_temp.assert_eq('T8 avg 0', pg_temp.avg(i5), 0);
  perform pg_temp.assert_eq('T8 kolam kembali', ap_bill_pool_remaining(b), 1000000);
  -- koreksi lagi dokumen yang jurnalnya memo (akun Persediaan dari Default Akun) kembali berbayar
  g := revise_goods_receipt(g2, current_date, null, jsonb_build_array(pg_temp.ln(i5, 5, 1000)), 0, 'Salah, berbayar', current_date);
  perform pg_temp.assert_eq('T8 avg kembali', pg_temp.avg(i5), 1000);
  perform pg_temp.assert_eq('T8 kolam terpakai', ap_bill_pool_remaining(b), 995000);
  raise notice 'T8 OK';

  -- Invarian akhir
  perform pg_temp.assert_eq('INV saldo Pembelian Belum Diterima = total sisa barang', pg_temp.pbd_gap(), ctx.gap0);
  perform pg_temp.assert_true('INV semua jurnal seimbang', not exists (
    select 1 from journal_lines group by journal_entry_id having sum(debit) <> sum(credit)));
  perform pg_temp.assert_true('INV avg_cost gak negatif', not exists (select 1 from inventory_balances where avg_cost < 0));
  raise notice 'INVARIAN OK';
end $$;

rollback;
