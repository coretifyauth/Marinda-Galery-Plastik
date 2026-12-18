-- 0072_promotion_programs.sql
-- Program Harga & Diskon (harga khusus per pelanggan) + Membership Pelanggan. Menggantikan
-- mekanisme "aturan diskon penjualan" (promotion_item_discount_rules) dan "Beli N Gratis X"
-- (promotion_bundle_rules) -- keduanya dibuang tanpa migrasi (belum ada data yang memakainya,
-- keputusan owner 2026-12-18). Diskon manual kasir POS (0051) TETAP.
-- Ref: docs/domain/promotion-programs.md, docs/architecture/promotion-programs-schema.md.
--
-- Isi:
--   1. Membership: counterparties.member_number (otomatis, urut, tetap) + member_username (admin,
--      unik tanpa peduli huruf besar/kecil). Hanya pelanggan yang diberi nomor.
--   2. Tabel baru: promotion_programs, promotion_program_customers (whitelist),
--      promotion_program_prices (daftar harga per satuan jual), promotion_program_discounts.
--   3. Fungsi baru: promotion_program_is_eligible, assert_program_usable, resolve_program_discount.
--   4. Kolom baris SO/Jual Barang: discount_rule_id + bundle_promo_rule_id diganti
--      promotion_program_id (snapshot Program yang dipakai baris itu).
--   5. Buang fungsi/tabel lama (resolve_item_discount, resolve_bundle_promo_discounts, 2 tabel).
--   6. create_order, create_goods_issue, create_pos_sale ditulis ulang (signature TIDAK berubah --
--      p_lines jsonb sekarang membaca "program_id" opsional per baris, bukan discount_rule_id/
--      bundle_promo_rule_id). create_pos_sale menghitung ulang diskon Program di server.
--
-- Model kepercayaan harga: sama seperti sebelumnya, RPC TIDAK menghitung ulang unit_price dari
-- item_units.price / daftar harga Program (harga net dihitung di lapisan aplikasi). Yang divalidasi
-- server: Program yang disebut baris wajib berhak dipakai pelanggan itu pada tanggal transaksi dan
-- wajib mencakup barang itu. Diskon Program di jalur POS dihitung ULANG server (create_pos_sale).
--
-- Dibungkus begin/commit eksplisit: Supabase CLI menjalankan statement terpisah (autocommit).

begin;

-- 0. Pagar: tolak kalau masih ada baris transaksi yang menunjuk aturan lama ---------------------

do $$
begin
  if exists (select 1 from order_lines where discount_rule_id is not null or bundle_promo_rule_id is not null)
     or exists (select 1 from goods_note_lines where discount_rule_id is not null or bundle_promo_rule_id is not null) then
    raise exception '0072 dibatalkan: masih ada baris order/nota barang yang menunjuk aturan diskon/bundle lama';
  end if;
end $$;

-- 1. Membership pelanggan ----------------------------------------------------------------------

create sequence counterparty_member_number_seq;

alter table counterparties
  add column member_number bigint,
  add column member_username text;

alter table counterparties
  add constraint counterparties_member_number_unique unique (member_number),
  add constraint counterparties_member_username_not_blank
    check (member_username is null or length(btrim(member_username)) > 0);

-- Username unik tanpa peduli huruf besar/kecil
create unique index counterparties_member_username_unique
  on counterparties (lower(btrim(member_username))) where member_username is not null;

comment on column counterparties.member_number is 'Nomor member otomatis (urut, tidak pernah dipakai ulang, tidak bisa diubah). Diisi trigger saat counterparty mendapat peran customer; NULL untuk yang bukan pelanggan (pemasok murni).';
comment on column counterparties.member_username is 'Username member, diisi admin (opsional), unik tanpa peduli huruf besar/kecil. Pembeda untuk pelanggan yang namanya mirip; nomor member tetap identitas yang tidak berubah.';

-- Nomor member tidak boleh diketik / diubah dari client: hanya fungsi di bawah (flag
-- transaksi-lokal app.allow_member_number) yang boleh mengisi atau mencabutnya.
create function counterparties_member_number_guard() returns trigger
language plpgsql
as $$
begin
  if tg_op = 'INSERT' then
    new.member_number := null; -- diisi trigger mapping saat peran customer ditambahkan
  elsif new.member_number is distinct from old.member_number
        and coalesce(current_setting('app.allow_member_number', true), '') <> 'on' then
    raise exception 'Nomor member gak bisa diubah';
  end if;
  return new;
end;
$$;

create trigger counterparties_member_number_guard_trigger
  before insert or update of member_number on counterparties
  for each row execute function counterparties_member_number_guard();

create function counterparty_assign_member_number() returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.role = 'customer' then
    perform set_config('app.allow_member_number', 'on', true);
    update counterparties
      set member_number = nextval('counterparty_member_number_seq')
      where id = new.counterparty_id
        and member_number is null
        -- Pelanggan Umum (pembeli anonim kasir) bukan member
        and id is distinct from (select walk_in_customer_id from app_settings where id = true);
    perform set_config('app.allow_member_number', 'off', true);
  end if;
  return new;
end;
$$;

create trigger counterparty_type_mapping_assign_member_number
  after insert on counterparty_type_mapping
  for each row execute function counterparty_assign_member_number();

-- Pelanggan Umum bisa ditetapkan SETELAH dibuat (onboarding): cabut nomor member kalau sudah
-- terlanjur diberi.
create function app_settings_walk_in_no_member_number() returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.walk_in_customer_id is not null then
    perform set_config('app.allow_member_number', 'on', true);
    update counterparties set member_number = null
      where id = new.walk_in_customer_id and member_number is not null;
    perform set_config('app.allow_member_number', 'off', true);
  end if;
  return new;
end;
$$;

create trigger app_settings_walk_in_no_member_number_trigger
  after insert or update of walk_in_customer_id on app_settings
  for each row execute function app_settings_walk_in_no_member_number();

-- Backfill: pelanggan lama diberi nomor urut berdasarkan waktu dibuat (Pelanggan Umum dikecualikan)
select set_config('app.allow_member_number', 'on', true);
update counterparties c
set member_number = s.rn
from (
  select cp.id, row_number() over (order by cp.created_at, cp.id) as rn
  from counterparties cp
  where exists (select 1 from counterparty_type_mapping m where m.counterparty_id = cp.id and m.role = 'customer')
    and cp.id is distinct from (select walk_in_customer_id from app_settings where id = true)
) s
where c.id = s.id;
select set_config('app.allow_member_number', 'off', true);

select setval('counterparty_member_number_seq', coalesce((select max(member_number) from counterparties), 0) + 1, false);

-- create_counterparty -- tambah p_member_username (trailing, default null) supaya username member
-- tersimpan atomik bersama pembuatan pelanggan (duplikat username menggagalkan seluruh pembuatan).
-- Username cuma untuk pelanggan. Signature berubah -> drop dulu biar gak ada overload nganggur.
drop function create_counterparty(text, text, text, integer);

create function create_counterparty(
  p_name text,
  p_role text,
  p_contact text default null,
  p_payment_term_days integer default 7,
  p_member_username text default null
) returns uuid
language plpgsql
as $$
declare
  v_id uuid;
begin
  if p_role not in ('customer', 'supplier') then
    raise exception 'role harus customer atau supplier, dikasih: %', p_role;
  end if;
  if p_member_username is not null and p_role <> 'customer' then
    raise exception 'Username member cuma untuk pelanggan';
  end if;

  insert into counterparties (name, contact, payment_term_days, member_username)
  values (p_name, p_contact, p_payment_term_days, nullif(btrim(p_member_username), ''))
  returning id into v_id;

  insert into counterparty_type_mapping (counterparty_id, role) values (v_id, p_role);

  return v_id;
end;
$$;

-- 2. Tabel Program -----------------------------------------------------------------------------

create table promotion_programs (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) > 0),
  audience text not null check (audience in ('ALL', 'SELECTED')),
  starts_on date,
  ends_on date,
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by text default (auth.jwt() ->> 'email'),
  constraint promotion_programs_period_order check (starts_on is null or ends_on is null or ends_on >= starts_on)
);

comment on table promotion_programs is 'Program Harga & Diskon: 1 paket kesepakatan harga. audience ALL = berlaku untuk semua pelanggan (termasuk pembeli anonim kasir); SELECTED = hanya pelanggan di promotion_program_customers.';
comment on column promotion_programs.created_by is 'Email snapshot saat insert (bukan FK) -- konvensi master data.';

create trigger promotion_programs_set_updated_at
  before update on promotion_programs
  for each row execute function set_updated_at();

-- Jenis audiens gak boleh diganti setelah Program dibuat (SELECTED -> ALL diam-diam membuka harga
-- khusus ke semua pelanggan) -- buat Program baru.
create function promotion_programs_audience_immutable() returns trigger
language plpgsql
as $$
begin
  if new.audience is distinct from old.audience then
    raise exception 'Jenis audiens Program gak bisa diubah -- buat Program baru';
  end if;
  return new;
end;
$$;

create trigger promotion_programs_audience_immutable_trigger
  before update of audience on promotion_programs
  for each row execute function promotion_programs_audience_immutable();

create table promotion_program_customers (
  program_id uuid not null references promotion_programs(id),
  counterparty_id uuid not null references counterparties(id),
  created_at timestamptz not null default now(),
  primary key (program_id, counterparty_id)
);

create function promotion_program_customers_guard() returns trigger
language plpgsql
as $$
declare
  v_audience text;
  v_walk_in uuid;
begin
  select audience into v_audience from promotion_programs where id = new.program_id;
  if v_audience is distinct from 'SELECTED' then
    raise exception 'Whitelist pelanggan cuma untuk Program berjenis pelanggan tertentu';
  end if;
  if not exists (select 1 from counterparty_type_mapping where counterparty_id = new.counterparty_id and role = 'customer') then
    raise exception 'Hanya pelanggan yang boleh masuk whitelist Program';
  end if;
  select walk_in_customer_id into v_walk_in from app_settings where id = true;
  if new.counterparty_id is not distinct from v_walk_in then
    raise exception 'Pelanggan Umum (pembeli anonim) gak boleh masuk whitelist Program';
  end if;
  return new;
end;
$$;

create trigger promotion_program_customers_guard_trigger
  before insert or update on promotion_program_customers
  for each row execute function promotion_program_customers_guard();

create table promotion_program_prices (
  id uuid primary key default gen_random_uuid(),
  program_id uuid not null references promotion_programs(id),
  item_unit_id uuid not null references item_units(id),
  price numeric(14,2) not null check (price >= 0),
  created_at timestamptz not null default now(),
  unique (program_id, item_unit_id)
);

comment on table promotion_program_prices is 'Daftar Harga Program: harga tetap per SATUAN JUAL (item_units), independen -- gak diturunkan dari satuan lain. Barang/satuan yang gak terdaftar memakai harga normal.';

create table promotion_program_discounts (
  id uuid primary key default gen_random_uuid(),
  program_id uuid not null references promotion_programs(id),
  item_id uuid references items(id),
  category_id uuid references item_categories(id),
  discount_type text not null check (discount_type in ('PERCENT', 'NOMINAL')),
  discount_value numeric(14,2) not null check (discount_value > 0),
  min_qty numeric(14,3) check (min_qty is null or min_qty > 0),
  min_qty_unit_id uuid references item_units(id),
  min_qty_base numeric(14,3),
  created_at timestamptz not null default now(),
  constraint promotion_program_discounts_target_xor check (num_nonnulls(item_id, category_id) = 1),
  constraint promotion_program_discounts_percent_max_100 check (discount_type <> 'PERCENT' or discount_value <= 100),
  constraint promotion_program_discounts_min_qty_item_only check (category_id is null or min_qty is null),
  constraint promotion_program_discounts_min_qty_complete
    check ((min_qty is null) = (min_qty_unit_id is null) and (min_qty is null) = (min_qty_base is null))
);

comment on column promotion_program_discounts.discount_value is 'PERCENT: persentase (maks 100). NOMINAL: Rupiah per unit SATUAN DASAR barang.';
comment on column promotion_program_discounts.min_qty_base is 'min_qty x conversion_factor, DIISI TRIGGER -- nilai yang dibandingkan ke total qty satuan dasar barang itu lintas semua baris transaksi. Cuma aturan level barang.';

-- 1 baris diskon per (Program, barang, nilai syarat minimal) -- NULL dianggap 0 ("tanpa syarat");
-- 1 baris diskon per (Program, kategori). Bertingkat (>=10 dos, >=50 dos) tetap boleh.
create unique index promotion_program_discounts_one_per_item_tier
  on promotion_program_discounts (program_id, item_id, coalesce(min_qty_base, 0))
  where item_id is not null;
create unique index promotion_program_discounts_one_per_category
  on promotion_program_discounts (program_id, category_id)
  where category_id is not null;

create function promotion_program_discounts_fill_min_qty_base() returns trigger
language plpgsql
as $$
declare
  v_unit_item_id uuid;
  v_factor numeric;
begin
  if new.min_qty is not null and new.min_qty_unit_id is not null then
    select item_id, conversion_factor into v_unit_item_id, v_factor
      from item_units where id = new.min_qty_unit_id;
    if v_unit_item_id is distinct from new.item_id then
      raise exception 'Satuan syarat minimal harus milik barang yang dinaungi diskon ini';
    end if;
    new.min_qty_base := new.min_qty * v_factor;
  else
    new.min_qty_base := null;
  end if;
  return new;
end;
$$;

create trigger promotion_program_discounts_fill_min_qty_base_trigger
  before insert or update on promotion_program_discounts
  for each row execute function promotion_program_discounts_fill_min_qty_base();

-- Dalam 1 Program, 1 barang memakai harga tetap ATAU diskon, bukan keduanya.
create function promotion_program_prices_vs_discounts_guard() returns trigger
language plpgsql
as $$
declare
  v_item_id uuid;
begin
  if tg_table_name = 'promotion_program_prices' then
    select item_id into v_item_id from item_units where id = new.item_unit_id;
    if exists (
      select 1 from promotion_program_discounts d
      where d.program_id = new.program_id
        and (d.item_id = v_item_id
             or d.category_id = (select category_id from items where id = v_item_id))
    ) then
      raise exception 'Barang ini sudah punya diskon (barang/kategori) di Program yang sama -- pilih harga tetap ATAU diskon';
    end if;
  else
    if exists (
      select 1 from promotion_program_prices p
      join item_units iu on iu.id = p.item_unit_id
      join items i on i.id = iu.item_id
      where p.program_id = new.program_id
        and (iu.item_id = new.item_id or i.category_id = new.category_id)
    ) then
      raise exception 'Ada barang di sini yang sudah punya harga tetap di Program yang sama -- pilih harga tetap ATAU diskon';
    end if;
  end if;
  return new;
end;
$$;

create trigger promotion_program_prices_vs_discounts_guard_trigger
  before insert or update on promotion_program_prices
  for each row execute function promotion_program_prices_vs_discounts_guard();
create trigger promotion_program_discounts_vs_prices_guard_trigger
  before insert or update on promotion_program_discounts
  for each row execute function promotion_program_prices_vs_discounts_guard();

-- RLS: semua role login boleh baca (kasir butuh); hanya admin yang menulis.
alter table promotion_programs enable row level security;
alter table promotion_program_customers enable row level security;
alter table promotion_program_prices enable row level security;
alter table promotion_program_discounts enable row level security;

create policy promotion_programs_select on promotion_programs for select using (auth.role() = 'authenticated');
create policy promotion_programs_insert on promotion_programs for insert with check (
  exists (select 1 from app_user_roles ur where ur.user_id = auth.uid() and ur.role_name = 'admin')
);
create policy promotion_programs_update on promotion_programs for update using (
  exists (select 1 from app_user_roles ur where ur.user_id = auth.uid() and ur.role_name = 'admin')
);

create policy promotion_program_customers_select on promotion_program_customers for select using (auth.role() = 'authenticated');
create policy promotion_program_customers_insert on promotion_program_customers for insert with check (
  exists (select 1 from app_user_roles ur where ur.user_id = auth.uid() and ur.role_name = 'admin')
);
create policy promotion_program_customers_delete on promotion_program_customers for delete using (
  exists (select 1 from app_user_roles ur where ur.user_id = auth.uid() and ur.role_name = 'admin')
);

create policy promotion_program_prices_select on promotion_program_prices for select using (auth.role() = 'authenticated');
create policy promotion_program_prices_insert on promotion_program_prices for insert with check (
  exists (select 1 from app_user_roles ur where ur.user_id = auth.uid() and ur.role_name = 'admin')
);
create policy promotion_program_prices_update on promotion_program_prices for update using (
  exists (select 1 from app_user_roles ur where ur.user_id = auth.uid() and ur.role_name = 'admin')
);
create policy promotion_program_prices_delete on promotion_program_prices for delete using (
  exists (select 1 from app_user_roles ur where ur.user_id = auth.uid() and ur.role_name = 'admin')
);

create policy promotion_program_discounts_select on promotion_program_discounts for select using (auth.role() = 'authenticated');
create policy promotion_program_discounts_insert on promotion_program_discounts for insert with check (
  exists (select 1 from app_user_roles ur where ur.user_id = auth.uid() and ur.role_name = 'admin')
);
create policy promotion_program_discounts_update on promotion_program_discounts for update using (
  exists (select 1 from app_user_roles ur where ur.user_id = auth.uid() and ur.role_name = 'admin')
);
create policy promotion_program_discounts_delete on promotion_program_discounts for delete using (
  exists (select 1 from app_user_roles ur where ur.user_id = auth.uid() and ur.role_name = 'admin')
);

grant select, insert, update on promotion_programs to authenticated;
grant select, insert, delete on promotion_program_customers to authenticated;
grant select, insert, update, delete on promotion_program_prices to authenticated;
grant select, insert, update, delete on promotion_program_discounts to authenticated;

-- 3. Fungsi resolusi / validasi ----------------------------------------------------------------

-- Program berhak dipakai pelanggan ini pada tanggal ini? (belum diarsipkan, dalam masa berlaku,
-- audiens ALL atau pelanggan ada di whitelist)
create function promotion_program_is_eligible(p_program_id uuid, p_customer_id uuid, p_on date)
returns boolean
language sql
stable
as $$
  select exists (
    select 1 from promotion_programs p
    where p.id = p_program_id
      and p.archived_at is null
      and (p.starts_on is null or p.starts_on <= p_on)
      and (p.ends_on is null or p.ends_on >= p_on)
      and (
        p.audience = 'ALL'
        or exists (
          select 1 from promotion_program_customers c
          where c.program_id = p.id and c.counterparty_id = p_customer_id
        )
      )
  );
$$;

-- Program mencakup barang ini? (punya harga tetap di salah satu satuan barang itu, atau diskon
-- level barang, atau diskon level kategori barang itu)
create function promotion_program_covers_item(p_program_id uuid, p_item_id uuid)
returns boolean
language sql
stable
as $$
  select exists (
    select 1 from promotion_program_prices pr join item_units iu on iu.id = pr.item_unit_id
    where pr.program_id = p_program_id and iu.item_id = p_item_id
  ) or exists (
    select 1 from promotion_program_discounts d
    where d.program_id = p_program_id and d.item_id = p_item_id
  ) or exists (
    select 1 from promotion_program_discounts d join items i on i.category_id = d.category_id
    where d.program_id = p_program_id and i.id = p_item_id
  );
$$;

create function assert_program_usable(p_program_id uuid, p_customer_id uuid, p_on date, p_item_id uuid)
returns void
language plpgsql
stable
as $$
begin
  if not promotion_program_is_eligible(p_program_id, p_customer_id, p_on) then
    raise exception 'Program % gak berlaku untuk pelanggan/tanggal ini (diarsipkan, di luar masa berlaku, atau pelanggan bukan peserta)', p_program_id;
  end if;
  if not promotion_program_covers_item(p_program_id, p_item_id) then
    raise exception 'Program % gak mencakup barang %', p_program_id, p_item_id;
  end if;
end;
$$;

-- Diskon Program untuk 1 baris (nominal Rupiah, 0 kalau gak ada). Aturan sama dengan
-- resolve_item_discount lama (0050) tapi dibatasi ke 1 Program: aturan barang dengan syarat
-- tertinggi yang terpenuhi menang; kalau tak ada yang terpenuhi, jatuh ke aturan kategori.
-- p_qty/p_amount = qty (satuan dasar) & nilai kotor BARIS ini; p_total_qty = total qty satuan
-- dasar barang ini lintas SEMUA baris transaksi (cuma buat cek syarat minimal).
create function resolve_program_discount(
  p_program_id uuid,
  p_item_id uuid,
  p_qty numeric,
  p_amount numeric,
  p_total_qty numeric default null
) returns numeric
language plpgsql
stable
as $$
declare
  v_category_id uuid;
  v_rule promotion_program_discounts%rowtype;
  v_found boolean;
  v_raw numeric;
  v_threshold numeric := coalesce(p_total_qty, p_qty);
begin
  select * into v_rule from promotion_program_discounts
    where program_id = p_program_id
      and item_id = p_item_id
      and coalesce(min_qty_base, 0) <= v_threshold
    order by coalesce(min_qty_base, 0) desc, id
    limit 1;
  v_found := found;

  if not v_found then
    select category_id into v_category_id from items where id = p_item_id;
    if v_category_id is not null then
      select * into v_rule from promotion_program_discounts
        where program_id = p_program_id and category_id = v_category_id
        limit 1;
      v_found := found;
    end if;
  end if;

  if not v_found then
    return 0;
  end if;

  v_raw := case when v_rule.discount_type = 'PERCENT'
    then p_amount * v_rule.discount_value / 100
    else p_qty * v_rule.discount_value
  end;

  return greatest(least(round(v_raw, 2), p_amount), 0);
end;
$$;

grant execute on function promotion_program_is_eligible(uuid, uuid, date) to authenticated;
grant execute on function promotion_program_covers_item(uuid, uuid) to authenticated;
grant execute on function assert_program_usable(uuid, uuid, date, uuid) to authenticated;
grant execute on function resolve_program_discount(uuid, uuid, numeric, numeric, numeric) to authenticated;

-- 4. Faktor konversi satuan yang dipakai syarat minimal diskon gak boleh diubah -----------------

create or replace function item_units_guard_promo_conversion_factor() returns trigger
language plpgsql
as $$
begin
  if (new.conversion_factor is distinct from old.conversion_factor or new.item_id is distinct from old.item_id) and
     exists (select 1 from promotion_program_discounts where min_qty_unit_id = old.id) then
    raise exception 'Satuan % dipakai syarat minimal diskon Program -- faktor konversi/barangnya gak boleh diubah; buat satuan baru', old.unit_label;
  end if;
  if new.item_id is distinct from old.item_id and
     exists (select 1 from promotion_program_prices where item_unit_id = old.id) then
    raise exception 'Satuan % dipakai daftar harga Program -- barangnya gak boleh diubah', old.unit_label;
  end if;
  return new;
end;
$$;

-- 5. Kolom baris order/nota barang -------------------------------------------------------------

alter table order_lines
  drop column discount_rule_id,
  drop column bundle_promo_rule_id,
  add column promotion_program_id uuid references promotion_programs(id);

alter table goods_note_lines
  drop column discount_rule_id,
  drop column bundle_promo_rule_id,
  add column promotion_program_id uuid references promotion_programs(id);

comment on column order_lines.promotion_program_id is 'Program yang dipilih untuk baris ini saat Sales Order dibuat -- snapshot informasional (harga/diskon yang dipakai sudah tersimpan di unit_price/discount_amount).';
comment on column goods_note_lines.promotion_program_id is 'OUTBOUND: Program yang dipakai baris nota ini (snapshot). NULL = harga normal / tanpa Program. Mengubah/mengarsipkan Program gak mengubah baris yang sudah dibuat.';

-- 6. Buang fungsi & tabel lama -----------------------------------------------------------------

drop function resolve_item_discount(uuid, numeric, numeric, numeric);
drop function resolve_bundle_promo_discounts(jsonb);
drop table promotion_item_discount_rules;
drop table promotion_bundle_rules;
drop function promotion_item_discount_rules_fill_min_qty_base();
drop function promotion_bundle_rules_fill_base_qty();

-- 7. create_order -------------------------------------------------------------------------------

create or replace function create_order(
  p_direction text,
  p_counterparty_id uuid,
  p_order_date date,
  p_expected_date date,
  p_source_ref text,
  p_lines jsonb -- array of {"item_id":uuid,"qty_ordered":numeric,"unit_price":numeric,"program_id":uuid|null,"discount_amount":numeric|null}
) returns uuid
language plpgsql
security invoker
as $$
declare
  v_order_id uuid;
  v_line jsonb;
  v_program_id uuid;
begin
  if p_direction not in ('PURCHASE','SALE') then
    raise exception 'p_direction harus PURCHASE atau SALE, dapat %', p_direction;
  end if;

  insert into orders (counterparty_id, direction, order_date, expected_date, source_ref, created_by)
  values (p_counterparty_id, p_direction, p_order_date, p_expected_date, p_source_ref, auth.uid())
  returning id into v_order_id;

  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    v_program_id := nullif(v_line->>'program_id', '')::uuid;
    if v_program_id is not null then
      if p_direction <> 'SALE' then
        raise exception 'Program harga cuma untuk Sales Order';
      end if;
      perform assert_program_usable(v_program_id, p_counterparty_id, p_order_date, (v_line->>'item_id')::uuid);
    end if;

    insert into order_lines (order_id, item_id, qty_ordered, unit_price, promotion_program_id, discount_amount)
    values (
      v_order_id,
      (v_line->>'item_id')::uuid,
      (v_line->>'qty_ordered')::numeric,
      (v_line->>'unit_price')::numeric,
      v_program_id,
      coalesce((v_line->>'discount_amount')::numeric, 0)
    );
  end loop;

  return v_order_id;
end;
$$;

-- 8. create_goods_issue -------------------------------------------------------------------------

create or replace function create_goods_issue(
  p_customer_id uuid,
  p_invoice_date date,
  p_description text,
  p_source_ref text,
  p_credit_lines jsonb,
  p_receivable_account_id uuid,
  p_lines jsonb, -- array of {"item_id":uuid,"qty_issued":numeric,"order_line_id":uuid|null,"unit_price":numeric|null,"program_id":uuid|null,"discount_amount":numeric|null,"manual_discount_amount":numeric|null}
  p_hpp_account_id uuid,
  p_finished_good_account_id uuid,
  p_apply_tax boolean default false
) returns uuid
language plpgsql
security invoker
as $$
declare
  v_issue_id uuid := gen_random_uuid();
  v_invoice_id uuid;
  v_line jsonb;
  v_item_id uuid;
  v_qty numeric;
  v_order_line_id uuid;
  v_unit_price numeric;
  v_program_id uuid;
  v_line_cost numeric;
  v_total_cost numeric := 0;
  v_total_discount numeric := 0;
  v_entry_id uuid;
  v_line_items uuid[] := '{}';
  v_line_qtys numeric[] := '{}';
  v_line_costs numeric[] := '{}';
  v_line_order_lines uuid[] := '{}';
  v_line_unit_prices numeric[] := '{}';
  v_line_program_ids uuid[] := '{}';
  v_line_discount_amounts numeric[] := '{}';
  v_line_manual_discount_amounts numeric[] := '{}';
  v_line_id uuid;
  i int;
begin
  if exists (
    select 1
    from jsonb_array_elements(p_lines) as l
    join order_lines ol on ol.id = nullif(l->>'order_line_id', '')::uuid
    join orders o on o.id = ol.order_id
    where o.cancelled_at is not null
  ) then
    raise exception 'Salah satu baris menunjuk sales order yang udah dibatalkan';
  end if;

  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    -- Baris dari Sales Order: Program DIAMBIL dari baris SO-nya (sudah divalidasi saat SO dibuat),
    -- bukan dari payload, jadi gak bisa disuntik Program lain. Pengiriman belakangan juga gak gagal
    -- cuma karena masa berlaku Program habis di antaranya (harga yang disepakati saat order berlaku).
    if nullif(v_line->>'order_line_id', '') is not null then
      select promotion_program_id into v_program_id from order_lines where id = (v_line->>'order_line_id')::uuid;
    else
      v_program_id := nullif(v_line->>'program_id', '')::uuid;
    end if;
    if v_program_id is not null and nullif(v_line->>'order_line_id', '') is null then
      perform assert_program_usable(v_program_id, p_customer_id, p_invoice_date, (v_line->>'item_id')::uuid);
    end if;
    v_total_discount := v_total_discount
      + coalesce((v_line->>'discount_amount')::numeric, 0)
      + coalesce((v_line->>'manual_discount_amount')::numeric, 0);
  end loop;

  v_invoice_id := create_transaction(
    'OUTBOUND', p_customer_id, p_invoice_date, p_description, p_source_ref,
    p_credit_lines, p_receivable_account_id, p_apply_tax, null, v_total_discount
  );

  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    v_item_id := (v_line->>'item_id')::uuid;
    v_qty := (v_line->>'qty_issued')::numeric;
    v_order_line_id := nullif(v_line->>'order_line_id', '')::uuid;
    v_unit_price := (v_line->>'unit_price')::numeric;

    v_line_cost := consume_weighted_average(v_item_id, v_qty);

    v_line_items := array_append(v_line_items, v_item_id);
    v_line_qtys := array_append(v_line_qtys, v_qty);
    v_line_costs := array_append(v_line_costs, v_line_cost);
    v_line_order_lines := array_append(v_line_order_lines, v_order_line_id);
    v_line_unit_prices := array_append(v_line_unit_prices, v_unit_price);
    if v_order_line_id is not null then
      select promotion_program_id into v_program_id from order_lines where id = v_order_line_id;
    else
      v_program_id := nullif(v_line->>'program_id', '')::uuid;
    end if;
    v_line_program_ids := array_append(v_line_program_ids, v_program_id);
    v_line_discount_amounts := array_append(v_line_discount_amounts, coalesce((v_line->>'discount_amount')::numeric, 0));
    v_line_manual_discount_amounts := array_append(v_line_manual_discount_amounts, coalesce((v_line->>'manual_discount_amount')::numeric, 0));
    v_total_cost := v_total_cost + v_line_cost;
  end loop;

  v_entry_id := create_journal_entry(
    p_invoice_date, 'HPP ' || p_description, p_source_ref,
    jsonb_build_array(
      jsonb_build_object('account_id', p_hpp_account_id, 'debit', v_total_cost, 'credit', 0),
      jsonb_build_object('account_id', p_finished_good_account_id, 'debit', 0, 'credit', v_total_cost)
    )
  );

  insert into goods_notes (id, type, transaction_id, journal_entry_id, source_ref, note_date, created_by)
  values (v_issue_id, 'OUTBOUND', v_invoice_id, v_entry_id, p_source_ref, p_invoice_date, auth.uid());

  for i in 1..array_length(v_line_items, 1) loop
    insert into goods_note_lines (
      goods_note_id, item_id, qty, total_cost, order_line_id, unit_price,
      promotion_program_id, discount_amount, manual_discount_amount
    )
    values (
      v_issue_id, v_line_items[i], v_line_qtys[i], v_line_costs[i], v_line_order_lines[i], v_line_unit_prices[i],
      v_line_program_ids[i], v_line_discount_amounts[i], v_line_manual_discount_amounts[i]
    )
    returning id into v_line_id;

    insert into inventory_movements (item_id, movement_date, qty, goods_note_line_id)
    values (v_line_items[i], p_invoice_date, -v_line_qtys[i], v_line_id);
  end loop;

  return v_issue_id;
end;
$$;

-- 9. create_pos_sale ----------------------------------------------------------------------------
-- Signature SAMA dengan 0054. Bedanya: baris p_lines boleh bawa "program_id"; Program divalidasi
-- (berhak untuk pelanggan & tanggal, mencakup barang) lalu diskonnya dihitung ULANG di server.
-- Harga tetap dari daftar harga Program masuk lewat unit_price yang sudah dihitung kasir (sama
-- seperti harga normal sebelumnya -- RPC gak menghitung ulang harga).

create or replace function create_pos_sale(
  p_sale_date date,
  p_source_ref text,
  p_customer_id uuid,
  p_cash_account_id uuid,
  p_revenue_account_id uuid,
  p_hpp_account_id uuid,
  p_finished_good_account_id uuid,
  p_lines jsonb, -- array of {"item_id":uuid,"qty_sold":numeric,"unit_price":numeric,"program_id":uuid|null}
  p_extra_credit_lines jsonb default '[]'::jsonb,
  p_apply_tax boolean default false,
  p_manual_discount numeric default 0,
  p_payment_method text default null,
  p_cash_tendered numeric default null,
  p_change_given numeric default null
) returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_customer_id uuid;
  v_receivable_account_id uuid;
  v_line jsonb;
  v_qty numeric;
  v_unit_price numeric;
  v_program_id uuid;
  v_gross_amount numeric;
  v_net_amount numeric;
  v_total_amount numeric := 0;
  v_credit_lines jsonb;
  v_issue_lines jsonb := '[]'::jsonb;
  v_goods_issue_id uuid;
  v_transaction_id uuid;
  v_settle_amount numeric;
  v_unit numeric;
  v_cash numeric;
  v_item_totals jsonb := '{}'::jsonb;
  v_line_discount_amount numeric;
  v_line_nets numeric[] := '{}';
  v_manual numeric;
  v_alloc numeric[] := '{}';
  v_alloc_sum numeric := 0;
  v_share numeric;
  v_max_idx int := 1;
  k int;
begin
  if not exists (
    select 1 from app_user_roles ur
    where ur.user_id = auth.uid() and ur.role_name in ('admin', 'cashier')
  ) then
    raise exception 'Gak punya akses buat bikin POS Sale';
  end if;

  if p_lines is null or jsonb_array_length(p_lines) = 0 then
    raise exception 'POS sale wajib punya minimal 1 baris item';
  end if;

  v_manual := coalesce(p_manual_discount, 0);
  if v_manual < 0 then
    raise exception 'Diskon manual gak boleh negatif';
  end if;
  if v_manual <> trunc(v_manual) then
    raise exception 'Diskon manual harus kelipatan Rp1 (diterima: %)', v_manual;
  end if;

  v_customer_id := p_customer_id;
  if v_customer_id is null then
    select walk_in_customer_id into v_customer_id from app_settings where id = true;
    if v_customer_id is null then
      raise exception 'app_settings.walk_in_customer_id belum diset -- hubungi admin';
    end if;
  end if;

  select account_id into v_receivable_account_id
    from app_default_account_settings where role_key = 'ar.receivable';
  if v_receivable_account_id is null then
    raise exception 'app_default_account_settings ar.receivable belum diset -- hubungi admin';
  end if;

  -- total qty (satuan dasar) per barang lintas semua baris -- basis cek syarat minimal diskon.
  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    v_item_totals := jsonb_set(
      v_item_totals,
      array[v_line->>'item_id'],
      to_jsonb(coalesce((v_item_totals->>(v_line->>'item_id'))::numeric, 0) + (v_line->>'qty_sold')::numeric)
    );
  end loop;

  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    v_qty := (v_line ->> 'qty_sold')::numeric;
    v_unit_price := (v_line ->> 'unit_price')::numeric;
    v_program_id := nullif(v_line ->> 'program_id', '')::uuid;

    if v_qty <= 0 then
      raise exception 'qty_sold harus > 0';
    end if;
    if v_unit_price < 0 then
      raise exception 'unit_price gak boleh negatif';
    end if;

    v_gross_amount := v_qty * v_unit_price;

    v_line_discount_amount := 0;
    if v_program_id is not null then
      perform assert_program_usable(v_program_id, v_customer_id, p_sale_date, (v_line->>'item_id')::uuid);
      v_line_discount_amount := least(
        resolve_program_discount(
          v_program_id, (v_line->>'item_id')::uuid, v_qty, v_gross_amount,
          (v_item_totals->>(v_line->>'item_id'))::numeric
        ),
        v_gross_amount
      );
    end if;
    v_net_amount := v_gross_amount - v_line_discount_amount;

    v_total_amount := v_total_amount + v_net_amount;
    v_line_nets := array_append(v_line_nets, v_net_amount);

    v_issue_lines := v_issue_lines || jsonb_build_array(
      jsonb_build_object(
        'item_id', v_line ->> 'item_id',
        'qty_issued', v_qty,
        'order_line_id', null,
        'unit_price', v_unit_price,
        'program_id', v_program_id,
        'discount_amount', v_line_discount_amount,
        'manual_discount_amount', 0
      )
    );
  end loop;

  -- Diskon manual kasir -- ditumpuk DI ATAS diskon Program (basisnya total net). Pagar: harus
  -- < total net (transaction_lines.amount wajib > 0). Dibagi proporsional ke net tiap baris;
  -- sisa pembulatan masuk ke baris net terbesar, jadi jumlah bagian PERSIS = v_manual.
  if v_manual > 0 then
    if v_manual >= v_total_amount then
      raise exception 'Diskon manual (%) harus lebih kecil dari total belanja setelah diskon otomatis (%)',
        v_manual, v_total_amount;
    end if;

    for k in 1..array_length(v_line_nets, 1) loop
      v_share := round(v_manual * v_line_nets[k] / v_total_amount, 2);
      v_alloc := array_append(v_alloc, v_share);
      v_alloc_sum := v_alloc_sum + v_share;
      if v_line_nets[k] > v_line_nets[v_max_idx] then
        v_max_idx := k;
      end if;
    end loop;
    v_alloc[v_max_idx] := v_alloc[v_max_idx] + (v_manual - v_alloc_sum);

    for k in 1..array_length(v_alloc, 1) loop
      if v_alloc[k] < 0 or v_alloc[k] > v_line_nets[k] then
        raise exception 'Alokasi diskon manual melebihi nilai baris ke-% -- kurangi diskon manual', k;
      end if;
      v_issue_lines := jsonb_set(v_issue_lines, array[(k - 1)::text, 'manual_discount_amount'], to_jsonb(v_alloc[k]));
    end loop;

    v_total_amount := v_total_amount - v_manual;
  end if;

  v_credit_lines := jsonb_build_array(
    jsonb_build_object('account_id', p_revenue_account_id, 'amount', v_total_amount)
  );

  if p_extra_credit_lines is not null and jsonb_array_length(p_extra_credit_lines) > 0 then
    for v_line in select * from jsonb_array_elements(p_extra_credit_lines)
    loop
      if (v_line ->> 'amount')::numeric <= 0 then
        raise exception 'Nominal baris biaya tambahan harus > 0';
      end if;
      v_credit_lines := v_credit_lines || jsonb_build_array(
        jsonb_build_object('account_id', v_line ->> 'account_id', 'amount', (v_line ->> 'amount')::numeric)
      );
    end loop;
  end if;

  v_goods_issue_id := create_goods_issue(
    v_customer_id, p_sale_date, 'Penjualan POS', p_source_ref,
    v_credit_lines, v_receivable_account_id,
    v_issue_lines, p_hpp_account_id, p_finished_good_account_id,
    p_apply_tax
  );

  select transaction_id into v_transaction_id from goods_notes where id = v_goods_issue_id;

  select amount into v_settle_amount from transactions where id = v_transaction_id;

  if p_payment_method is null then
    perform _post_payment(
      'OUTBOUND', v_customer_id, p_sale_date, p_source_ref, v_receivable_account_id, v_transaction_id,
      null, p_cash_account_id, v_settle_amount, v_settle_amount
    );
  elsif p_payment_method = 'BANK' then
    if p_cash_tendered is not null or p_change_given is not null then
      raise exception 'Uang diterima & kembalian cuma berlaku untuk metode TUNAI';
    end if;
    v_unit := payment_rounding_unit('BANK');
    if v_unit is null then
      raise exception 'Satuan pembulatan belum diset di app_settings -- hubungi admin';
    end if;
    v_cash := floor(v_settle_amount / v_unit) * v_unit;
    perform _post_payment(
      'OUTBOUND', v_customer_id, p_sale_date, p_source_ref, v_receivable_account_id, v_transaction_id,
      'BANK', null, v_settle_amount, v_cash
    );
  elsif p_payment_method = 'TUNAI' then
    if p_cash_tendered is null or p_change_given is null then
      raise exception 'Uang diterima & kembalian wajib diisi untuk pembayaran tunai';
    end if;
    if p_change_given < 0 or p_change_given > p_cash_tendered then
      raise exception 'Kembalian (%) harus antara 0 dan uang diterima (%)', p_change_given, p_cash_tendered;
    end if;
    v_unit := payment_rounding_unit('TUNAI');
    if v_unit is null then
      raise exception 'Satuan pembulatan belum diset di app_settings -- hubungi admin';
    end if;
    v_cash := p_cash_tendered - p_change_given;
    if v_settle_amount - v_cash >= v_unit then
      raise exception 'Uang kurang Rp% -- melebihi batas pembulatan Rp%, pakai Diskon Manual',
        v_settle_amount - v_cash, v_unit;
    end if;
    perform _post_payment(
      'OUTBOUND', v_customer_id, p_sale_date, p_source_ref, v_receivable_account_id, v_transaction_id,
      'TUNAI', null, v_settle_amount, v_cash, p_cash_tendered, p_change_given
    );
  else
    raise exception 'Metode bayar harus TUNAI atau BANK, dapat %', p_payment_method;
  end if;

  return v_transaction_id;
end;
$$;

commit;
