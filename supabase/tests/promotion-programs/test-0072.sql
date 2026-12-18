\set ON_ERROR_STOP on
-- Tes migration 0072 (Program Harga & Diskon + Membership). Database LOKAL saja. Satu transaksi,
-- di-ROLLBACK di akhir. Lihat README.md.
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
create or replace function pg_temp.pbill(p_goods numeric, p_supplier uuid) returns uuid language plpgsql as $$
begin
  return create_ap_bill_with_goods_pool(p_supplier, current_date, 'Tagihan uji', 'APB-T-' || substr(gen_random_uuid()::text, 1, 8),
    pg_temp.role_acct('ap.payable'), p_goods, null);
end $$;
create or replace function pg_temp.stock(p_item uuid, p_supplier uuid, p_qty numeric, p_cost numeric) returns void language plpgsql as $$
declare b uuid;
begin
  b := pg_temp.pbill(p_qty * p_cost, p_supplier);
  perform create_goods_receipt(b, current_date, null,
    jsonb_build_array(jsonb_build_object('item_id', p_item, 'qty_received', p_qty, 'unit_cost', p_cost)),
    pg_temp.role_acct('inventory.raw_material'), null, 0);
end $$;
-- Penjualan POS: 1 baris. p_lines dirakit pemanggil.
create or replace function pg_temp.pos(p_customer uuid, p_lines jsonb) returns uuid language plpgsql as $$
begin
  return create_pos_sale(current_date, 'POS-T-' || substr(gen_random_uuid()::text, 1, 8), p_customer,
    pg_temp.role_acct('inventory.raw_material'), pg_temp.role_acct('ar.revenue'),
    pg_temp.role_acct('inventory.hpp'), pg_temp.role_acct('inventory.raw_material'), p_lines);
end $$;
create or replace function pg_temp.pl(p_item uuid, p_qty numeric, p_price numeric, p_prog uuid default null) returns jsonb language sql as $$
  select jsonb_build_object('item_id', p_item, 'qty_sold', p_qty, 'unit_price', p_price, 'program_id', p_prog)
$$;
create or replace function pg_temp.line_of(p_txn uuid) returns goods_note_lines language sql as $$
  select l.* from goods_note_lines l join goods_notes g on g.id = l.goods_note_id where g.transaction_id = p_txn limit 1
$$;

do $$
declare
  walk uuid;
  s uuid := gen_random_uuid(); sup_only uuid := gen_random_uuid();
  c1 uuid := gen_random_uuid(); c2 uuid := gen_random_uuid(); c3 uuid := gen_random_uuid();
  cat uuid := gen_random_uuid();
  i1 uuid := gen_random_uuid(); i2 uuid := gen_random_uuid(); i3 uuid := gen_random_uuid();
  u1 uuid; u2 uuid; u3 uuid; u3dos uuid;
  inv uuid := pg_temp.role_acct('inventory.raw_material');
  pall uuid; psel uuid; pold uuid; pfut uuid;
  t uuid; ln goods_note_lines; ord uuid; ordline uuid; gi uuid;
  n1 bigint; n2 bigint;
begin
  select walk_in_customer_id into walk from app_settings where id = true;

  -- ===== Membership =====
  insert into counterparties (id, name, payment_term_days) values
    (s, 'Supplier Uji', 30), (sup_only, 'Pemasok Murni', 30), (c1, 'Toko Sinar', 7), (c2, 'Toko Sinar', 7), (c3, 'Reseller Uji', 7);
  insert into counterparty_type_mapping (counterparty_id, role) values
    (s, 'supplier'), (sup_only, 'supplier'), (c1, 'customer'), (c2, 'customer'), (c3, 'customer');
  select member_number into n1 from counterparties where id = c1;
  select member_number into n2 from counterparties where id = c2;
  perform pg_temp.assert_true('M1 pelanggan dapat nomor, beda satu sama lain', n1 is not null and n2 is not null and n1 <> n2);
  perform pg_temp.assert_true('M1 pemasok murni tanpa nomor', (select member_number from counterparties where id = sup_only) is null);
  perform pg_temp.assert_true('M1 Pelanggan Umum tanpa nomor', (select member_number from counterparties where id = walk) is null);
  insert into counterparty_type_mapping (counterparty_id, role) values (s, 'customer');
  perform pg_temp.assert_true('M2 pemasok yang jadi pelanggan dapat nomor', (select member_number from counterparties where id = s) is not null);
  perform pg_temp.expect_error(format('update counterparties set member_number = 999 where id = %L', sup_only), 'gak bisa diubah');
  perform pg_temp.expect_error(format('update counterparties set member_number = 999 where id = %L', c1), 'gak bisa diubah');
  perform pg_temp.expect_error(format('update counterparties set member_number = null where id = %L', c1), 'gak bisa diubah');
  insert into counterparties (name, payment_term_days, member_number) values ('Isi Paksa', 7, 777);
  perform pg_temp.assert_true('M3 insert dengan nomor diabaikan', not exists (select 1 from counterparties where member_number = 777));
  update counterparties set member_username = 'Sinar-Pasar' where id = c1;
  perform pg_temp.expect_error(format('update counterparties set member_username = %L where id = %L', 'sinar-pasar', c2), 'counterparties_member_username_unique');
  update counterparties set member_username = 'sinar-ruko' where id = c2;
  perform pg_temp.expect_error(format('update counterparties set member_username = %L where id = %L', '   ', c3), 'counterparties_member_username_not_blank');
  -- create_counterparty dengan username: atomik, unik, hanya pelanggan
  t := create_counterparty('Via RPC', 'customer', null, 7, 'rpc-user');
  perform pg_temp.assert_true('M4 RPC simpan username', (select member_username from counterparties where id = t) = 'rpc-user');
  perform pg_temp.assert_true('M4 RPC beri nomor', (select member_number from counterparties where id = t) is not null);
  perform pg_temp.expect_error($q$select create_counterparty('Dup', 'customer', null, 7, 'RPC-USER')$q$, 'counterparties_member_username_unique');
  perform pg_temp.assert_true('M4 gagal tidak meninggalkan baris', not exists (select 1 from counterparties where name = 'Dup'));
  perform pg_temp.expect_error($q$select create_counterparty('Sup', 'supplier', null, 7, 'x')$q$, 'cuma untuk pelanggan');
  raise notice 'Membership OK';

  -- ===== Master barang & stok =====
  insert into item_categories (id, name) values (cat, 'Kategori Uji ' || substr(cat::text, 1, 6));
  insert into items (id, name, item_type, uom, inventory_account_id, category_id) values
    (i1, 'Tali Rafia', 'RAW_MATERIAL', 'gulung', inv, null),
    (i2, 'Kantong A', 'RAW_MATERIAL', 'pcs', inv, cat),
    (i3, 'Kantong B', 'RAW_MATERIAL', 'pcs', inv, null);
  insert into item_units (item_id, unit_label, conversion_factor, price, is_base) values
    (i1, 'gulung', 1, 20000, true), (i2, 'pcs', 1, 1000, true), (i3, 'pcs', 1, 1000, true);
  select id into u1 from item_units where item_id = i1 and is_base;
  select id into u2 from item_units where item_id = i2 and is_base;
  select id into u3 from item_units where item_id = i3 and is_base;
  insert into item_units (item_id, unit_label, conversion_factor, price) values (i3, 'dos', 10, 9000) returning id into u3dos;
  perform pg_temp.stock(i1, s, 100, 10000);
  perform pg_temp.stock(i2, s, 100, 500);
  perform pg_temp.stock(i3, s, 100, 500);

  -- ===== Program: guard =====
  insert into promotion_programs (name, audience) values ('Semua', 'ALL') returning id into pall;
  insert into promotion_programs (name, audience) values ('Reseller', 'SELECTED') returning id into psel;
  perform pg_temp.expect_error(format('update promotion_programs set audience = %L where id = %L', 'ALL', psel), 'audiens Program gak bisa diubah');
  perform pg_temp.expect_error(format('insert into promotion_programs (name, audience, starts_on, ends_on) values (%L, %L, %L, %L)', 'X', 'ALL', '2026-02-01', '2026-01-01'), 'promotion_programs_period_order');
  perform pg_temp.expect_error(format('insert into promotion_program_customers (program_id, counterparty_id) values (%L, %L)', pall, c1), 'pelanggan tertentu');
  perform pg_temp.expect_error(format('insert into promotion_program_customers (program_id, counterparty_id) values (%L, %L)', psel, sup_only), 'Hanya pelanggan');
  perform pg_temp.expect_error(format('insert into promotion_program_customers (program_id, counterparty_id) values (%L, %L)', psel, walk), 'Pelanggan Umum');
  insert into promotion_program_customers (program_id, counterparty_id) values (psel, c1);
  raise notice 'G1 guard Program OK';

  -- ===== Harga tetap vs diskon =====
  insert into promotion_program_prices (program_id, item_unit_id, price) values (psel, u1, 18000);
  insert into promotion_program_discounts (program_id, category_id, discount_type, discount_value) values (psel, cat, 'PERCENT', 10);
  -- 0073: 1 barang boleh punya harga tetap DAN diskon di Program yang sama (item-level maupun kategori)
  insert into promotion_programs (name, audience) values ('Both', 'ALL') returning id into pold;
  insert into promotion_program_prices (program_id, item_unit_id, price) values (pold, u1, 18000);
  insert into promotion_program_discounts (program_id, item_id, discount_type, discount_value) values (pold, i1, 'PERCENT', 10);
  insert into promotion_program_discounts (program_id, category_id, discount_type, discount_value) values (pold, cat, 'PERCENT', 5);
  insert into promotion_program_prices (program_id, item_unit_id, price) values (pold, u2, 900);
  perform pg_temp.assert_eq('G2b diskon dihitung di atas harga tetap', resolve_program_discount(pold, i1, 2, 36000, 2), 3600);
  -- 0074: semua satuan barang wajib punya harga di Program yang sama (i3 punya pcs + dos)
  begin
    insert into promotion_program_prices (program_id, item_unit_id, price) values (pold, u3dos, 9000);
    set constraints promotion_program_prices_all_units_trigger immediate;
    raise exception 'harusnya gagal: satuan pcs belum diberi harga';
  exception when others then
    if sqlerrm not like '%semua satuan barang harus diberi harga%' then raise; end if;
  end;
  set constraints promotion_program_prices_all_units_trigger deferred;
  insert into promotion_program_prices (program_id, item_unit_id, price)
    select pold, id, 100 * conversion_factor from item_units where item_id = i3;
  set constraints promotion_program_prices_all_units_trigger immediate;
  set constraints promotion_program_prices_all_units_trigger deferred;
  raise notice 'G2c semua satuan OK';
  delete from promotion_program_prices where program_id = pold;
  delete from promotion_program_discounts where program_id = pold;
  delete from promotion_programs where id = pold;
  perform pg_temp.expect_error(format('insert into promotion_program_discounts (program_id, category_id, discount_type, discount_value) values (%L, %L, %L, 5)', psel, cat, 'PERCENT'), 'promotion_program_discounts_one_per_category');
  perform pg_temp.expect_error(format('insert into promotion_program_prices (program_id, item_unit_id, price) values (%L, %L, 17000)', psel, u1), 'promotion_program_prices_program_id_item_unit_id_key');
  raise notice 'G2 harga vs diskon OK';

  -- ===== Kelayakan =====
  perform pg_temp.assert_true('E1 ALL berhak', promotion_program_is_eligible(pall, c3, current_date));
  perform pg_temp.assert_true('E1 ALL berhak walk-in', promotion_program_is_eligible(pall, walk, current_date));
  perform pg_temp.assert_true('E2 SELECTED peserta', promotion_program_is_eligible(psel, c1, current_date));
  perform pg_temp.assert_true('E2 SELECTED bukan peserta', not promotion_program_is_eligible(psel, c3, current_date));
  perform pg_temp.assert_true('E2 SELECTED walk-in', not promotion_program_is_eligible(psel, walk, current_date));
  insert into promotion_programs (name, audience, starts_on, ends_on) values ('Lama', 'ALL', current_date - 30, current_date - 1) returning id into pold;
  insert into promotion_programs (name, audience, starts_on) values ('Besok', 'ALL', current_date + 1) returning id into pfut;
  perform pg_temp.assert_true('E3 kedaluwarsa', not promotion_program_is_eligible(pold, c1, current_date));
  perform pg_temp.assert_true('E3 belum mulai', not promotion_program_is_eligible(pfut, c1, current_date));
  update promotion_programs set archived_at = now() where id = pall;
  perform pg_temp.assert_true('E4 diarsipkan', not promotion_program_is_eligible(pall, c1, current_date));
  update promotion_programs set archived_at = null where id = pall;
  raise notice 'E kelayakan OK';

  -- ===== Resolver diskon: barang + tier =====
  insert into promotion_program_discounts (program_id, item_id, discount_type, discount_value) values (pall, i3, 'PERCENT', 5);
  insert into promotion_program_discounts (program_id, item_id, discount_type, discount_value, min_qty, min_qty_unit_id) values (pall, i3, 'PERCENT', 10, 2, u3dos);
  perform pg_temp.assert_eq('R1 min_qty_base', (select min_qty_base from promotion_program_discounts where program_id = pall and item_id = i3 and min_qty is not null), 20);
  perform pg_temp.assert_eq('R2 tanpa syarat 5%', resolve_program_discount(pall, i3, 10, 10000, 10), 500);
  perform pg_temp.assert_eq('R3 tier terpenuhi 10%', resolve_program_discount(pall, i3, 20, 20000, 20), 2000);
  perform pg_temp.assert_eq('R4 total lintas baris memenuhi tier', resolve_program_discount(pall, i3, 10, 10000, 25), 1000);
  perform pg_temp.assert_eq('R5 kategori fallback', resolve_program_discount(psel, i2, 2, 2000, 2), 200);
  perform pg_temp.assert_eq('R6 gak tercakup', resolve_program_discount(pall, i1, 2, 40000, 2), 0);
  perform pg_temp.expect_error(format('update item_units set conversion_factor = 12 where id = %L', u3dos), 'dipakai syarat minimal');
  raise notice 'R resolver OK';

  -- ===== POS =====
  t := pg_temp.pos(c1, jsonb_build_array(pg_temp.pl(i1, 2, 18000, psel)));
  ln := pg_temp.line_of(t);
  perform pg_temp.assert_eq('P1 harga tetap total', (select amount from transactions where id = t), 36000);
  perform pg_temp.assert_true('P1 snapshot Program', ln.promotion_program_id = psel);
  perform pg_temp.assert_eq('P1 diskon 0', ln.discount_amount, 0);

  t := pg_temp.pos(c1, jsonb_build_array(pg_temp.pl(i2, 2, 1000, psel)));
  ln := pg_temp.line_of(t);
  perform pg_temp.assert_eq('P2 diskon kategori total', (select amount from transactions where id = t), 1800);
  perform pg_temp.assert_eq('P2 diskon kategori', ln.discount_amount, 200);

  t := pg_temp.pos(null, jsonb_build_array(pg_temp.pl(i3, 20, 1000, pall)));
  perform pg_temp.assert_eq('P3 anonim + Program ALL + tier', (select amount from transactions where id = t), 18000);

  t := pg_temp.pos(null, jsonb_build_array(pg_temp.pl(i3, 3, 1000)));
  perform pg_temp.assert_eq('P4 tanpa Program', (select amount from transactions where id = t), 3000);
  perform pg_temp.assert_true('P4 snapshot kosong', (pg_temp.line_of(t)).promotion_program_id is null);

  perform pg_temp.expect_error(format('select pg_temp.pos(%L, %L::jsonb)', null::uuid, jsonb_build_array(pg_temp.pl(i2, 1, 1000, psel))::text), 'gak berlaku');
  perform pg_temp.expect_error(format('select pg_temp.pos(%L, %L::jsonb)', c3, jsonb_build_array(pg_temp.pl(i2, 1, 1000, psel))::text), 'gak berlaku');
  perform pg_temp.expect_error(format('select pg_temp.pos(%L, %L::jsonb)', c1, jsonb_build_array(pg_temp.pl(i1, 1, 1000, pall))::text), 'gak mencakup');
  perform pg_temp.expect_error(format('select pg_temp.pos(%L, %L::jsonb)', c1, jsonb_build_array(pg_temp.pl(i2, 1, 1000, pold))::text), 'gak berlaku');
  raise notice 'P POS OK';

  -- ===== Sales Order -> Jual Barang =====
  ord := create_order('SALE', c1, current_date, null, 'SO-T-' || substr(gen_random_uuid()::text, 1, 8),
    jsonb_build_array(jsonb_build_object('item_id', i1, 'qty_ordered', 6, 'unit_price', 18000, 'program_id', psel)));
  select id into ordline from order_lines where order_id = ord;
  perform pg_temp.assert_true('S1 order_line simpan Program', (select promotion_program_id from order_lines where id = ordline) = psel);
  perform pg_temp.expect_error(format('select create_order(%L, %L, current_date, null, %L, %L::jsonb)', 'SALE', c3,
    'SO-T-X1', jsonb_build_array(jsonb_build_object('item_id', i1, 'qty_ordered', 1, 'unit_price', 18000, 'program_id', psel))::text), 'gak berlaku');
  perform pg_temp.expect_error(format('select create_order(%L, %L, current_date, null, %L, %L::jsonb)', 'PURCHASE', s,
    'SO-T-X2', jsonb_build_array(jsonb_build_object('item_id', i1, 'qty_ordered', 1, 'unit_price', 18000, 'program_id', psel))::text), 'cuma untuk Sales Order');
  -- pengiriman: payload menyuntik Program lain -> diabaikan, dipakai Program dari baris SO
  gi := create_goods_issue(c1, current_date, 'Kirim SO', 'GI-T-' || substr(gen_random_uuid()::text, 1, 8),
    jsonb_build_array(jsonb_build_object('account_id', pg_temp.role_acct('ar.revenue'), 'amount', 90000)),
    pg_temp.role_acct('ar.receivable'),
    jsonb_build_array(jsonb_build_object('item_id', i1, 'qty_issued', 5, 'order_line_id', ordline, 'program_id', pall)),
    pg_temp.role_acct('inventory.hpp'), inv, false);
  perform pg_temp.assert_true('S2 Program dari baris SO, bukan payload',
    (select promotion_program_id from goods_note_lines where goods_note_id = gi) = psel);
  -- pengiriman dari SO tetap jalan walau Program kedaluwarsa sesudah order
  update promotion_programs set ends_on = current_date - 1, starts_on = current_date - 5 where id = psel;
  gi := create_goods_issue(c1, current_date, 'Kirim SO 2', 'GI-T-' || substr(gen_random_uuid()::text, 1, 8),
    jsonb_build_array(jsonb_build_object('account_id', pg_temp.role_acct('ar.revenue'), 'amount', 18000)),
    pg_temp.role_acct('ar.receivable'),
    jsonb_build_array(jsonb_build_object('item_id', i1, 'qty_issued', 1, 'order_line_id', ordline)),
    pg_temp.role_acct('inventory.hpp'), inv, false);
  perform pg_temp.assert_true('S3 kirim SO setelah Program kedaluwarsa tetap jalan',
    (select promotion_program_id from goods_note_lines where goods_note_id = gi) = psel);
  raise notice 'S Sales Order OK';

  -- ===== Fungsi/tabel lama sudah hilang =====
  perform pg_temp.assert_true('D1 tabel lama hilang',
    to_regclass('promotion_item_discount_rules') is null and to_regclass('promotion_bundle_rules') is null);
  perform pg_temp.assert_true('D2 fungsi lama hilang',
    not exists (select 1 from pg_proc where proname in ('resolve_item_discount', 'resolve_bundle_promo_discounts')));
  perform pg_temp.assert_true('D3 kolom lama hilang',
    not exists (select 1 from information_schema.columns
      where table_name in ('order_lines', 'goods_note_lines') and column_name in ('discount_rule_id', 'bundle_promo_rule_id')));
  raise notice 'D pembersihan OK';
end $$;

rollback;
