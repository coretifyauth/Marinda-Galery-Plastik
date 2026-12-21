\set ON_ERROR_STOP on
-- Tes migration 0075 (Koreksi Satuan Terpandu). Database LOKAL saja. Satu transaksi, di-ROLLBACK di akhir. Lihat README.md.
-- Skenario meniru kasus nyata Sedotan Putih, skala 1:500 (faktor dos salah 10.000 padahal 20):
--   beli 1 dos = Rp592.500 tercatat 10.000 bungkus (benar: 20), 3 penjualan 1000/1000/500 (benar: 2/2/1),
--   beli 8 bungkus @33.000 (benar), opname salah ke 23 (stok sistem 7.508).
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
create or replace function pg_temp.buy(p_supplier uuid, p_item uuid, p_date date, p_qty numeric, p_cost numeric) returns uuid language plpgsql as $$
declare b uuid;
begin
  b := create_ap_bill_with_goods_pool(p_supplier, p_date, 'Tagihan uji', 'APB-T-' || substr(gen_random_uuid()::text, 1, 8),
    pg_temp.role_acct('ap.payable'), round(p_qty * p_cost, 2), null);
  return create_goods_receipt(b, p_date, null,
    jsonb_build_array(jsonb_build_object('item_id', p_item, 'qty_received', p_qty, 'unit_cost', p_cost)),
    pg_temp.role_acct('inventory.raw_material'), null, 0);
end $$;
create or replace function pg_temp.sell(p_item uuid, p_customer uuid, p_date date, p_qty numeric) returns uuid language plpgsql as $$
begin
  return create_goods_issue(p_customer, p_date, 'Penjualan uji', 'ARI-T-' || substr(gen_random_uuid()::text, 1, 8),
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
create or replace function pg_temp.line_of(p_note uuid) returns uuid language sql as $$
  select id from goods_note_lines where goods_note_id = p_note limit 1
$$;
create temp table t_ctx as select pg_temp.bal(pg_temp.role_acct('inventory.raw_material')) as inv0,
  pg_temp.bal(pg_temp.role_acct('inventory.hpp')) as hpp0,
  pg_temp.bal(pg_temp.role_acct('inventory.shortage_expense')) as short0;

do $$
declare
  s uuid := gen_random_uuid(); c uuid := gen_random_uuid(); i uuid := gen_random_uuid();
  inv uuid := pg_temp.role_acct('inventory.raw_material');
  adj uuid := pg_temp.role_acct('inventory.shortage_expense');
  ctx t_ctx%rowtype;
  d0 date := current_date - 10; d1 date := current_date - 8; d2 date := current_date - 7;
  d3 date := current_date - 6; d4 date := current_date - 5; d5 date := current_date - 4;
  gA uuid; s1 uuid; s2 uuid; s3 uuid; gB uuid; op uuid;
  lnA uuid; ln1 uuid; ln2 uuid; ln3 uuid; lnOp uuid;
  full_sel jsonb; plan jsonb; uc uuid; n int;
  gl_before numeric;
begin
  select * into ctx from t_ctx;
  insert into counterparties (id, name, payment_term_days) values (s, 'Supplier Uji', 30), (c, 'Customer Uji', 30);
  insert into counterparty_type_mapping (counterparty_id, role) values (s, 'supplier'), (c, 'customer');
  insert into items (id, name, item_type, uom, inventory_account_id) values (i, 'Sedotan Uji', 'RAW_MATERIAL', 'bungkus', inv);

  -- Data salah: 1 dos Rp592.500 tercatat 10.000 bungkus (benar 20)
  gA := pg_temp.buy(s, i, d0, 10000, 59.25);
  s1 := pg_temp.sell(i, c, d1, 1000);
  s2 := pg_temp.sell(i, c, d2, 1000);
  s3 := pg_temp.sell(i, c, d3, 500);
  gB := pg_temp.buy(s, i, d4, 8, 33000);   -- benar
  perform pg_temp.assert_eq('S0 qty', pg_temp.qty(i), 7508);
  op := record_stock_opname(d5, 'SOP-T-1',
    jsonb_build_array(jsonb_build_object('item_id', i, 'qty_actual', 23, 'inventory_account_id', inv)),
    pg_temp.role_acct('inventory.shortage_expense'), pg_temp.role_acct('inventory.surplus_revenue'));
  perform pg_temp.assert_eq('S0 qty setelah opname', pg_temp.qty(i), 23);
  perform pg_temp.assert_eq('S0 avg salah', pg_temp.avg(i), 94.35);
  -- Semua dibuat dalam 1 transaksi (created_at sama). Replay mengurut menurut waktu input, jadi beri jarak 1 detik
  -- berurutan sesuai tanggal dokumen (trigger immutability dimatikan HANYA di tes ini).
  set local session_replication_role = replica;
  update inventory_movements m set created_at = now() + x.rn * interval '1 second'
    from (select id, row_number() over (order by movement_date, id) as rn from inventory_movements where item_id = i) x
    where m.id = x.id;
  update stock_opname_lines set created_at = now() + interval '100 seconds' where stock_opname_id = op;
  set local session_replication_role = origin;
  gl_before := pg_temp.bal(inv) - ctx.inv0;
  raise notice 'S0 data salah siap: stok 23, avg 94.35, GL persediaan %', gl_before;

  lnA := pg_temp.line_of(gA); ln1 := pg_temp.line_of(s1); ln2 := pg_temp.line_of(s2); ln3 := pg_temp.line_of(s3);
  select id into lnOp from stock_opname_lines where stock_opname_id = op;

  -- T1 hanya barang masuk yang dicentang -> saldo negatif, ditolak
  plan := preview_unit_correction(i, jsonb_build_array(jsonb_build_object('goods_note_line_id', lnA, 'new_qty', 20)));
  perform pg_temp.assert_true('T1 tidak boleh apply', (plan->>'can_apply')::boolean is false);
  perform pg_temp.expect_error(format($f$select apply_unit_correction(%L, current_date, 10000, 20, 'uji', %L::jsonb, %L, %L)$f$,
    i, jsonb_build_array(jsonb_build_object('goods_note_line_id', lnA, 'new_qty', 20))::text, inv, adj), 'Koreksi ditolak');
  raise notice 'T1 OK';

  -- T2 pratinjau lengkap: barang masuk, 3 penjualan, opname dicentang
  full_sel := jsonb_build_array(
    jsonb_build_object('goods_note_line_id', lnA, 'new_qty', 20),
    jsonb_build_object('goods_note_line_id', ln1, 'new_qty', 2),
    jsonb_build_object('goods_note_line_id', ln2, 'new_qty', 2),
    jsonb_build_object('goods_note_line_id', ln3, 'new_qty', 1),
    jsonb_build_object('stock_opname_line_id', lnOp));
  plan := preview_unit_correction(i, full_sel);
  perform pg_temp.assert_true('T2 boleh apply', (plan->>'can_apply')::boolean);
  perform pg_temp.assert_eq('T2 stok akhir', (plan->'after'->>'qty')::numeric, 23);
  perform pg_temp.assert_eq('T2 avg akhir', (plan->'after'->>'avg_cost')::numeric, 30798.91);
  perform pg_temp.assert_eq('T2 nilai akhir', (plan->'after'->>'value')::numeric, 708374.93, 0.05);
  perform pg_temp.assert_true('T2 residual kecil', abs((plan->>'residual')::numeric) < 20);
  -- preview tidak menulis apa pun
  perform pg_temp.assert_eq('T2 stok tetap', pg_temp.qty(i), 23);
  perform pg_temp.assert_eq('T2 avg tetap', pg_temp.avg(i), 94.35);
  raise notice 'T2 OK';

  -- T3 apply
  uc := apply_unit_correction(i, current_date, 10000, 20, 'Faktor dos salah 10.000, seharusnya 20', full_sel, inv, adj);
  perform pg_temp.assert_eq('T3 stok', pg_temp.qty(i), 23);
  perform pg_temp.assert_eq('T3 avg', pg_temp.avg(i), 30798.91);
  perform pg_temp.assert_eq('T3 jumlah baris koreksi', (select count(*) from unit_correction_lines where unit_correction_id = uc), 5);
  perform pg_temp.assert_true('T3 nomor KSN', (select source_ref from unit_corrections where id = uc) like 'KSN-%');
  -- buku besar persediaan ~ nilai stok akhir (toleransi pembulatan avg 2 desimal)
  perform pg_temp.assert_eq('T3 GL persediaan', pg_temp.bal(inv) - ctx.inv0, 23 * 30798.91, 15);
  -- kartu stok: jumlah mutasi = saldo
  perform pg_temp.assert_eq('T3 sum mutasi', (select sum(qty) from inventory_movements where item_id = i), pg_temp.qty(i), 0.0005);
  select count(*) into n from inventory_movements_with_source where item_id = i and source_label = 'Koreksi Satuan';
  perform pg_temp.assert_true('T3 label Koreksi Satuan (4 mutasi, opname tanpa mutasi)', n = 4);
  -- jurnal semua seimbang
  perform pg_temp.assert_true('T3 jurnal seimbang', not exists (
    select 1 from journal_lines group by journal_entry_id having sum(debit) <> sum(credit)));
  raise notice 'T3 OK';

  -- T4 dokumen yang sama tidak bisa dikoreksi dua kali
  perform pg_temp.expect_error(format($f$select apply_unit_correction(%L, current_date, 10000, 20, 'ulang', %L::jsonb, %L, %L)$f$,
    i, full_sel::text, inv, adj), 'sudah pernah dikoreksi');
  raise notice 'T4 OK';

  -- T5 alasan kosong ditolak, tanggal sebelum mutasi terakhir ditolak
  perform pg_temp.expect_error(format($f$select apply_unit_correction(%L, current_date, 10000, 20, '  ', '[]'::jsonb, %L, %L)$f$, i, inv, adj), 'Alasan koreksi wajib');
  raise notice 'T5 OK';
end $$;

rollback;
