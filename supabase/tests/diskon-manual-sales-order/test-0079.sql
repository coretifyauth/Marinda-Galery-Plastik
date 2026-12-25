\set ON_ERROR_STOP on
-- Tes migration 0079 (diskon manual Sales Order & Jual Barang Langsung). Database LOKAL saja.
-- Satu transaksi yang di-ROLLBACK di akhir, jadi data lokal gak berubah.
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
create or replace function pg_temp.so_line(p_item uuid, p_qty numeric, p_price numeric, p_manual numeric) returns jsonb language sql as $$
  select jsonb_build_object('item_id', p_item, 'qty_ordered', p_qty, 'unit_price', p_price, 'manual_discount_amount', p_manual)
$$;
-- Kirim 1 baris SO. Nilai invoice = qty x harga - diskon manual (seperti layar).
create or replace function pg_temp.ship(p_customer uuid, p_ol uuid, p_item uuid, p_qty numeric, p_price numeric, p_manual numeric) returns uuid language plpgsql as $$
declare g uuid;
begin
  g := create_goods_issue(p_customer, current_date, 'Kirim uji', 'ARI-T-' || substr(gen_random_uuid()::text, 1, 8),
    jsonb_build_array(jsonb_build_object('account_id', pg_temp.role_acct('ar.revenue'), 'amount', p_qty * p_price - p_manual)),
    pg_temp.role_acct('ar.receivable'),
    jsonb_build_array(jsonb_build_object('item_id', p_item, 'qty_issued', p_qty, 'order_line_id', p_ol, 'manual_discount_amount', p_manual)),
    pg_temp.role_acct('inventory.hpp'), pg_temp.role_acct('inventory.finished_good'), false);
  return (select transaction_id from goods_notes where id = g);
end $$;

do $$
declare
  c uuid := gen_random_uuid(); i1 uuid := gen_random_uuid(); i2 uuid := gen_random_uuid();
  inv uuid := pg_temp.role_acct('inventory.finished_good');
  so uuid; ol1 uuid; ol2 uuid; t1 uuid; t2 uuid; t3 uuid; t4 uuid; g uuid;
begin
  insert into counterparties (id, name, payment_term_days) values (c, 'Customer Uji', 30);
  insert into counterparty_type_mapping (counterparty_id, role) values (c, 'customer'), (c, 'supplier');
  insert into items (id, name, item_type, uom, inventory_account_id) values
    (i1, 'Uji 1', 'FINISHED_GOOD', 'pcs', inv), (i2, 'Uji 2', 'FINISHED_GOOD', 'pcs', inv);
  insert into inventory_balances (item_id, qty_on_hand, avg_cost) values (i1, 100, 1000), (i2, 100, 500)
    on conflict (item_id) do update set qty_on_hand = excluded.qty_on_hand, avg_cost = excluded.avg_cost;

  -- T1 SO dengan diskon manual Rp4.000 dibagi proporsional (30.000 : 10.000 -> 3.000 : 1.000)
  so := create_order('SALE', c, current_date, null, 'SO-T-1',
    jsonb_build_array(pg_temp.so_line(i1, 10, 3000, 3000), pg_temp.so_line(i2, 5, 2000, 1000)));
  select id into ol1 from order_lines where order_id = so and item_id = i1;
  select id into ol2 from order_lines where order_id = so and item_id = i2;
  perform pg_temp.assert_eq('T1 manual baris 1', (select manual_discount_amount from order_lines where id = ol1), 3000);
  perform pg_temp.assert_eq('T1 manual baris 2', (select manual_discount_amount from order_lines where id = ol2), 1000);
  raise notice 'T1 OK';

  -- T2 pagar: >= nilai pesanan, pecahan rupiah, baris melebihi nilainya, Purchase Order
  perform pg_temp.expect_error(format($q$select create_order('SALE', %L, current_date, null, 'SO-T-2',
    jsonb_build_array(pg_temp.so_line(%L, 1, 1000, 1000)))$q$, c, i1), 'harus lebih kecil');
  perform pg_temp.expect_error(format($q$select create_order('SALE', %L, current_date, null, 'SO-T-2',
    jsonb_build_array(pg_temp.so_line(%L, 1, 1000, 100.5)))$q$, c, i1), 'kelipatan Rp1');
  perform pg_temp.expect_error(format($q$select create_order('SALE', %L, current_date, null, 'SO-T-2',
    jsonb_build_array(pg_temp.so_line(%L, 1, 1000, 1500), pg_temp.so_line(%L, 1, 5000, 0)))$q$, c, i1, i2), 'melebihi nilai baris');
  perform pg_temp.expect_error(format($q$select create_order('PURCHASE', %L, current_date, null, 'PO-T-2',
    jsonb_build_array(pg_temp.so_line(%L, 1, 1000, 100)))$q$, c, i1), 'cuma untuk Sales Order');
  raise notice 'T2 OK';

  -- T3 kirim 4 dari 10: bagian = 3.000 x 4/10 = 1.200, invoice net 10.800, diskon tercatat
  t1 := pg_temp.ship(c, ol1, i1, 4, 3000, 1200);
  perform pg_temp.assert_eq('T3 invoice net', (select amount from transactions where id = t1), 10800);
  perform pg_temp.assert_eq('T3 diskon invoice', (select discount_amount from transactions where id = t1), 1200);
  raise notice 'T3 OK';

  -- T4 nilai dari layar yang tidak cocok ditolak
  perform pg_temp.expect_error(format($q$select pg_temp.ship(%L, %L, %L, 3, 3000, 0)$q$, c, ol1, i1), 'tidak cocok');
  raise notice 'T4 OK';

  -- T5 kirim 3 (900), lalu invoice-nya dibatalkan -> diskonnya kembali; kirim sisa 6 ambil SISA 1.800
  t2 := pg_temp.ship(c, ol1, i1, 3, 3000, 900);
  perform cancel_ar_invoice(t2, current_date, 'JE-0079-T5');
  perform pg_temp.assert_eq('T5 share setelah batal', order_line_manual_discount_share(ol1, 6), 1800);
  t3 := pg_temp.ship(c, ol1, i1, 6, 3000, 1800);
  perform pg_temp.assert_eq('T5 total manual aktif = manual baris',
    (select sum(gnl.manual_discount_amount) from goods_note_lines gnl
      where gnl.order_line_id = ol1 and goods_note_is_active(gnl.goods_note_id)), 3000);
  raise notice 'T5 OK';

  -- T6 kirim baris 2 sekaligus penuh: ambil seluruh 1.000
  t4 := pg_temp.ship(c, ol2, i2, 5, 2000, 1000);
  perform pg_temp.assert_eq('T6 invoice net', (select amount from transactions where id = t4), 9000);
  raise notice 'T6 OK';

  -- T7 Jual Barang Langsung: manual per baris tersimpan; melebihi nilai baris ditolak
  g := create_goods_issue(c, current_date, 'Langsung uji', 'ARI-T-7',
    jsonb_build_array(jsonb_build_object('account_id', pg_temp.role_acct('ar.revenue'), 'amount', 5500)),
    pg_temp.role_acct('ar.receivable'),
    jsonb_build_array(jsonb_build_object('item_id', i1, 'qty_issued', 2, 'unit_price', 3000, 'manual_discount_amount', 500)),
    pg_temp.role_acct('inventory.hpp'), inv, false);
  perform pg_temp.assert_eq('T7 manual tersimpan', (select manual_discount_amount from goods_note_lines where goods_note_id = g), 500);
  perform pg_temp.expect_error(format($q$select create_goods_issue(%L, current_date, 'x', 'ARI-T-7b',
    jsonb_build_array(jsonb_build_object('account_id', pg_temp.role_acct('ar.revenue'), 'amount', 1)),
    pg_temp.role_acct('ar.receivable'),
    jsonb_build_array(jsonb_build_object('item_id', %L, 'qty_issued', 1, 'unit_price', 3000, 'manual_discount_amount', 3500)),
    pg_temp.role_acct('inventory.hpp'), %L, false)$q$, c, i1, inv), 'melebihi nilai baris');
  raise notice 'T7 OK';

  -- INVARIAN: semua jurnal seimbang
  perform pg_temp.assert_eq('INVARIAN jurnal seimbang',
    (select count(*) from (select journal_entry_id from journal_lines group by 1 having sum(debit) <> sum(credit)) x), 0);
  raise notice 'INVARIAN OK';
end $$;

rollback;
