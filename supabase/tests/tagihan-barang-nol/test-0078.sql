\set ON_ERROR_STOP on
-- Tes migration 0078 (tagihan barang Rp0 -- barang yang tidak ditagihkan). Database LOKAL saja. Dijalankan dalam satu transaksi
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
  s uuid := gen_random_uuid(); c uuid := gen_random_uuid(); i1 uuid := gen_random_uuid(); i2 uuid := gen_random_uuid();
  inv uuid := pg_temp.role_acct('inventory.raw_material');
  ctx t_ctx%rowtype;
  b uuid; g uuid; rev uuid; t transactions%rowtype; ps ap_bill_goods_pool_status%rowtype;
begin
  select * into ctx from t_ctx;
  insert into counterparties (id, name, payment_term_days) values (s, 'Supplier Uji', 30), (c, 'Customer Uji', 30);
  insert into counterparty_type_mapping (counterparty_id, role) values (s, 'supplier'), (c, 'customer');
  insert into items (id, name, item_type, uom, inventory_account_id) values
    (i1, 'Uji 1', 'RAW_MATERIAL', 'pcs', inv), (i2, 'Uji 2', 'RAW_MATERIAL', 'pcs', inv);

  -- T1 tagihan barang Rp0: jurnal memo, langsung lunas, tanpa baris, kolam 0, tetap bisa dipilih untuk barang masuk
  b := pg_temp.pbill(0, s);
  select * into t from transactions where id = b;
  perform pg_temp.assert_eq('T1 amount', t.amount, 0);
  perform pg_temp.assert_eq('T1 outstanding', t.outstanding, 0);
  perform pg_temp.assert_true('T1 lunas', t.status = 'lunas');
  perform pg_temp.assert_true('T1 jatuh tempo ikut termin', t.due_date = current_date + 30);
  perform pg_temp.assert_eq('T1 jurnal memo', pg_temp.line_count(t.journal_entry_id), 0);
  perform pg_temp.assert_eq('T1 tanpa transaction_lines', (select count(*) from transaction_lines where transaction_id = b), 0);
  select * into ps from ap_bill_goods_pool_status where bill_id = b;
  perform pg_temp.assert_eq('T1 kolam 0', ps.pool_amount, 0);
  perform pg_temp.assert_true('T1 belum ada barang masuk', ps.has_active_receipt = false);
  raise notice 'T1 OK';

  -- T2 barang berharga tidak boleh masuk ke tagihan Rp0 (harus ditagih lewat tagihan lain)
  perform pg_temp.expect_error(format($q$select pg_temp.grnl(%L, jsonb_build_array(pg_temp.ln(%L, 1, 100)))$q$, b, i1), 'melebihi sisa kolam');
  raise notice 'T2 OK';

  -- T3 barang gratis masuk ke tagihan Rp0: stok naik, avg 0, persediaan tidak berubah, kolam tetap 0
  g := pg_temp.grnl(b, jsonb_build_array(pg_temp.ln(i1, 10, 0)));
  perform pg_temp.assert_eq('T3 qty', pg_temp.qty(i1), 10);
  perform pg_temp.assert_eq('T3 avg 0', pg_temp.avg(i1), 0);
  perform pg_temp.assert_eq('T3 persediaan tetap', pg_temp.bal(inv) - ctx.inv0, 0);
  select * into ps from ap_bill_goods_pool_status where bill_id = b;
  perform pg_temp.assert_eq('T3 sisa 0', ps.remaining, 0);
  perform pg_temp.assert_true('T3 sudah ada barang masuk', ps.has_active_receipt);
  raise notice 'T3 OK';

  -- T4 batal: barang masuk dulu, lalu tagihan Rp0 -> dibatalkan, pembalik jurnal memo
  rev := cancel_goods_receipt(g, current_date);
  perform pg_temp.assert_eq('T4 stok kembali', pg_temp.qty(i1), 0);
  perform pg_temp.assert_true('T4 tanpa barang masuk aktif', not (select has_active_receipt from ap_bill_goods_pool_status where bill_id = b));
  rev := cancel_ap_bill(b, current_date, 'JE-0078-T4');
  perform pg_temp.assert_eq('T4 pembalik memo', pg_temp.line_count(rev), 0);
  perform pg_temp.assert_true('T4 dibatalkan', (select status from transactions where id = b) = 'dibatalkan');
  raise notice 'T4 OK';

  -- T5 nilai barang 0 + biaya tambahan: tagihan sebesar biayanya saja, kolam 0, jurnal biasa (Utang vs biaya)
  b := create_ap_bill_with_goods_pool(s, current_date, 'Ongkir barang bonus', 'APB-T-' || substr(gen_random_uuid()::text, 1, 8),
    pg_temp.role_acct('ap.payable'), 0,
    jsonb_build_array(jsonb_build_object('account_id', pg_temp.role_acct('inventory.hpp'), 'amount', 50000)));
  select * into t from transactions where id = b;
  perform pg_temp.assert_eq('T5 amount', t.amount, 50000);
  perform pg_temp.assert_true('T5 belum lunas', t.status = 'belum');
  perform pg_temp.assert_eq('T5 kolam 0', (select pool_amount from ap_bill_goods_pool_status where bill_id = b), 0);
  perform pg_temp.assert_eq('T5 satu baris biaya', (select count(*) from transaction_lines where transaction_id = b), 1);
  perform pg_temp.assert_eq('T5 jurnal 2 baris', pg_temp.line_count(t.journal_entry_id), 2);
  g := pg_temp.grnl(b, jsonb_build_array(pg_temp.ln(i2, 3, 0)));
  perform pg_temp.assert_eq('T5 barang gratis masuk', pg_temp.qty(i2), 3);
  raise notice 'T5 OK';

  -- T6 yang tetap ditolak: nilai barang negatif, baris tagihan biasa Rp0, invoice AR Rp0
  perform pg_temp.expect_error(format($q$select pg_temp.pbill(-1, %L)$q$, s), 'negatif');
  perform pg_temp.expect_error(format($q$select create_transaction('INBOUND', %L, current_date, null, 'X-1',
    jsonb_build_array(jsonb_build_object('account_id', %L, 'amount', 0)), %L)$q$,
    s, pg_temp.role_acct('inventory.hpp'), pg_temp.role_acct('ap.payable')), 'harus > 0');
  perform pg_temp.expect_error(format($q$insert into transactions (type, counterparty_id, date, due_date, source_ref, amount, outstanding, journal_entry_id)
    values ('OUTBOUND', %L, current_date, current_date, 'X-2', 0, 0, %L)$q$,
    c, (select journal_entry_id from transactions where id = b)), 'transactions_amount_check');
  raise notice 'T6 OK';

  -- Invarian akhir
  perform pg_temp.assert_eq('INV saldo Pembelian Belum Diterima = total sisa barang', pg_temp.pbd_gap(), ctx.gap0);
  perform pg_temp.assert_true('INV semua jurnal seimbang', not exists (
    select 1 from journal_lines group by journal_entry_id having sum(debit) <> sum(credit)));
  raise notice 'INVARIAN OK';
end $$;

rollback;
