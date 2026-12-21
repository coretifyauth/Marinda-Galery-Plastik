-- 0075 Koreksi Satuan Terpandu.
--
-- Masalah: faktor konversi satuan (item_units.conversion_factor) salah saat transaksi dibuat, mis. 1 dos
-- dianggap 10.000 bungkus padahal 20. Qty transaksi tersimpan dalam satuan DASAR (bungkus) dan tidak
-- menyimpan satuan yang diketik user, jadi sistem tidak bisa menebak dokumen mana yang salah. Dokumen
-- posted tidak boleh diedit. Solusi: user MEMILIH dokumen (barang masuk / barang keluar / stock opname)
-- yang salah, sistem menghitung ulang kartu stok urut tanggal (replay), lalu menulis CATATAN KOREKSI
-- per dokumen (mutasi stok koreksi + jurnal koreksi HPP / pembalik opname) bertanggal periode perbaikan.
--
-- Isi:
--   1. Jenis nomor dokumen KSN.
--   2. Tabel unit_corrections (header) dan unit_correction_lines (per dokumen yang dikoreksi), append-only.
--   3. inventory_movements: sumber ke-6 unit_correction_line_id + view inventory_movements_with_source.
--   4. unit_correction_replay  -- mesin hitung ulang (baca saja).
--      unit_correction_plan    -- validasi + ringkasan + jurnal yang akan dibuat (baca saja).
--      preview_unit_correction -- pembungkus plan untuk UI.
--      apply_unit_correction   -- menulis semuanya atomik.
--
-- Catatan: record_stock_opname tidak menulis inventory_movements (hanya saldo) -- opname dibaca dari tabelnya.
--
-- Batas versi 1 (sengaja): item yang punya mutasi produksi / retur ditolak dengan pesan jelas; item yang
-- pernah dikoreksi satuannya tidak bisa dikoreksi lagi lewat jalur ini.

-- Supabase CLI menjalankan tiap statement TERPISAH -- transaksi harus eksplisit supaya gagal di tengah = batal semua.
begin;

insert into document_number_types (doc_type, prefix, label) values
  ('unit_corrections', 'KSN', 'Koreksi Satuan')
on conflict (doc_type) do nothing;

-- ============================================================================================
-- 1. Tabel
-- ============================================================================================

create table unit_corrections (
  id uuid primary key default gen_random_uuid(),
  source_ref text not null unique,
  item_id uuid not null references items(id),
  correction_date date not null,
  old_factor numeric(14,4) not null check (old_factor > 0),
  new_factor numeric(14,4) not null check (new_factor > 0),
  reason text not null check (length(trim(reason)) > 0),
  before_qty numeric(14,3) not null,
  before_avg_cost numeric(14,2) not null,
  after_qty numeric(14,3) not null,
  after_avg_cost numeric(14,2) not null,
  residual_journal_entry_id uuid references journal_entries(id),
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  check (old_factor <> new_factor)
);

create index unit_corrections_item_id_idx on unit_corrections(item_id);

create trigger unit_corrections_block_edit_delete
  before update or delete on unit_corrections
  for each row execute function block_edit_delete();

create table unit_correction_lines (
  id uuid primary key default gen_random_uuid(),
  unit_correction_id uuid not null references unit_corrections(id),
  item_id uuid not null references items(id),
  goods_note_line_id uuid,
  stock_opname_line_id uuid,
  old_qty numeric(14,3) not null,
  new_qty numeric(14,3) not null,
  qty_delta numeric(14,3) not null,
  hpp_booked numeric(14,2),
  hpp_new numeric(14,2),
  journal_entry_id uuid references journal_entries(id),
  created_at timestamptz not null default now(),

  foreign key (goods_note_line_id, item_id) references goods_note_lines(id, item_id),
  foreign key (stock_opname_line_id, item_id) references stock_opname_lines(id, item_id),
  check (num_nonnulls(goods_note_line_id, stock_opname_line_id) = 1),
  unique (goods_note_line_id),
  unique (stock_opname_line_id),
  unique (id, item_id)
);

create index unit_correction_lines_unit_correction_id_idx on unit_correction_lines(unit_correction_id);

create trigger unit_correction_lines_block_edit_delete
  before update or delete on unit_correction_lines
  for each row execute function block_edit_delete();

alter table unit_corrections enable row level security;
alter table unit_correction_lines enable row level security;

create policy unit_corrections_select on unit_corrections for select using (auth.role() = 'authenticated');
create policy unit_corrections_insert on unit_corrections for insert with check (
  exists (select 1 from app_user_roles ur where ur.user_id = auth.uid() and ur.role_name = 'admin')
);
create policy unit_correction_lines_select on unit_correction_lines for select using (auth.role() = 'authenticated');
create policy unit_correction_lines_insert on unit_correction_lines for insert with check (
  exists (select 1 from app_user_roles ur where ur.user_id = auth.uid() and ur.role_name = 'admin')
);

grant select, insert on unit_corrections to authenticated;
grant select, insert on unit_correction_lines to authenticated;

-- ============================================================================================
-- 2. inventory_movements: sumber ke-6
-- ============================================================================================

alter table inventory_movements add column unit_correction_line_id uuid;
alter table inventory_movements
  add foreign key (unit_correction_line_id, item_id) references unit_correction_lines(id, item_id);

alter table inventory_movements drop constraint inventory_movements_check;
alter table inventory_movements add constraint inventory_movements_check
  check (num_nonnulls(goods_note_line_id, production_order_id, return_line_id, stock_opname_line_id,
                      production_order_line_id, unit_correction_line_id) = 1);

create or replace view inventory_movements_with_source
  with (security_invoker = true) as
select
  im.id,
  im.item_id,
  im.movement_date,
  im.qty,
  im.created_at,
  coalesce(
    case when im.goods_note_line_id is not null and gn.type = 'INBOUND' then
      case when im.qty < 0 then 'Pembatalan Barang Masuk' else 'Pembelian (Terima Barang)' end
    end,
    case when im.goods_note_line_id is not null and gn.type = 'OUTBOUND' and im.qty > 0 then 'Pembatalan Barang Keluar' end,
    case when im.production_order_id is not null then 'Produksi (Hasil)' end,
    case when im.return_line_id is not null and rl.type = 'INBOUND' then 'Retur dari Customer' end,
    case when im.stock_opname_line_id is not null then 'Penyesuaian Stock Opname' end,
    case when im.goods_note_line_id is not null and gn.type = 'OUTBOUND' then 'Penjualan (Kirim Barang)' end,
    case when im.production_order_line_id is not null then 'Produksi (Konsumsi Bahan)' end,
    case when im.return_line_id is not null and rl.type = 'OUTBOUND' then
      case when im.qty > 0 then 'Pembatalan Retur ke Supplier' else 'Retur ke Supplier' end
    end,
    case when im.unit_correction_line_id is not null then 'Koreksi Satuan' end
  ) as source_label,
  coalesce(ap_bill.source_ref, prod_header.source_ref, r.source_ref, so.source_ref, gn.source_ref,
           prod_line_header.source_ref, uc.source_ref) as source_ref
from inventory_movements im
  left join goods_note_lines gnl on gnl.id = im.goods_note_line_id
  left join goods_notes gn on gn.id = gnl.goods_note_id
  left join transactions ap_bill on ap_bill.id = gn.transaction_id and gn.type = 'INBOUND'
  left join production_orders prod_header on prod_header.id = im.production_order_id
  left join return_lines rl on rl.id = im.return_line_id
  left join returns r on r.id = rl.return_id
  left join stock_opname_lines sol on sol.id = im.stock_opname_line_id
  left join stock_opnames so on so.id = sol.stock_opname_id
  left join production_order_lines pol on pol.id = im.production_order_line_id
  left join production_orders prod_line_header on prod_line_header.id = pol.production_order_id
  left join unit_correction_lines ucl on ucl.id = im.unit_correction_line_id
  left join unit_corrections uc on uc.id = ucl.unit_correction_id;

grant select on inventory_movements_with_source to authenticated;

-- ============================================================================================
-- 3. unit_correction_replay -- hitung ulang kartu stok item urut waktu (baca saja)
-- ============================================================================================
-- p_lines: array {"goods_note_line_id":uuid,"new_qty":numeric} atau {"stock_opname_line_id":uuid}.
-- Meniru aritmetika RPC asli: barang masuk menambah NILAI RUPIAH tetap (qty boleh berubah -> harga
-- rata-rata ikut), pembatalan barang masuk mengurangi nilai asli baris, barang keluar / void / opname
-- bergerak pada harga rata-rata berjalan (dibulatkan 2 desimal seperti inventory_balances.avg_cost).
-- Opname yang dicentang dibuang dari replay (selisihnya dianggap tidak pernah ada).
-- URUTAN = waktu input (created_at), bukan tanggal dokumen: saldo & harga rata-rata asli dihitung saat tiap RPC jalan,
-- dokumen bertanggal mundur tetap menghitung pada saldo saat ia diinput. Dalam satu transaksi (created_at sama),
-- pembatalan/pengurangan (qty negatif) lebih dulu dari penambahan, meniru revise_goods_receipt.

create function unit_correction_replay(p_item_id uuid, p_lines jsonb)
returns table (
  r_seq int,
  r_movement_id uuid,
  r_date date,
  r_label text,
  r_ref text,
  r_kind text,
  r_goods_note_line_id uuid,
  r_stock_opname_line_id uuid,
  r_old_qty numeric,
  r_new_qty numeric,
  r_value_effect numeric,
  r_run_qty numeric,
  r_run_avg numeric,
  r_hpp_booked numeric,
  r_negative boolean
)
language plpgsql
stable
security invoker
as $$
declare
  v_gn jsonb := '{}'::jsonb;
  v_op jsonb := '{}'::jsonb;
  e jsonb;
  mv record;
  v_qty numeric := 0;
  v_avg numeric := 0;
  v_seq int := 0;
  v_new numeric;
  v_kind text;
  v_net numeric;
  v_val numeric;
  v_effect numeric;
  v_booked numeric;
begin
  for e in select * from jsonb_array_elements(coalesce(p_lines, '[]'::jsonb))
  loop
    if e ? 'goods_note_line_id' then
      v_gn := v_gn || jsonb_build_object(e->>'goods_note_line_id', (e->>'new_qty')::numeric);
    elsif e ? 'stock_opname_line_id' then
      v_op := v_op || jsonb_build_object(e->>'stock_opname_line_id', true);
    else
      raise exception 'Baris koreksi harus berisi goods_note_line_id atau stock_opname_line_id';
    end if;
  end loop;

  if exists (select 1 from inventory_movements where item_id = p_item_id and stock_opname_line_id is not null) then
    raise exception 'Item ini punya mutasi stok bersumber opname -- bentuk data tak terduga, Koreksi Satuan tidak bisa jalan';
  end if;

  -- record_stock_opname TIDAK menulis inventory_movements (hanya mengubah saldo), jadi opname dibaca langsung
  -- dari stock_opname_lines dan disisipkan ke garis waktu bersama mutasi lain.
  for mv in
    select * from (
      select im.id, im.movement_date as ev_date, im.created_at as ev_created, im.qty,
             im.goods_note_line_id as gnl_id, null::uuid as sol_id,
             im.production_order_id, im.return_line_id, im.production_order_line_id, im.unit_correction_line_id,
             v.source_label, v.source_ref,
             gn.type as gn_type, gnl.qty as line_qty, gnl.unit_cost, gnl.total_cost,
             coalesce(gnl.discount_amount, 0) as discount
      from inventory_movements im
      join inventory_movements_with_source v on v.id = im.id
      left join goods_note_lines gnl on gnl.id = im.goods_note_line_id
      left join goods_notes gn on gn.id = gnl.goods_note_id
      where im.item_id = p_item_id
      union all
      select sol.id, so.opname_date, sol.created_at, sol.qty_actual - sol.qty_system,
             null::uuid, sol.id,
             null::uuid, null::uuid, null::uuid, null::uuid,
             'Penyesuaian Stock Opname', so.source_ref,
             null::text, null::numeric, null::numeric, null::numeric, 0::numeric
      from stock_opname_lines sol
      join stock_opnames so on so.id = sol.stock_opname_id
      where sol.item_id = p_item_id
    ) ev
    order by ev.ev_created, (ev.qty >= 0), ev.id
  loop
    if mv.production_order_id is not null or mv.production_order_line_id is not null or mv.return_line_id is not null then
      raise exception 'Item ini punya mutasi "%" (%) -- Koreksi Satuan belum mendukung produksi/retur', mv.source_label, mv.source_ref;
    end if;
    if mv.unit_correction_line_id is not null then
      raise exception 'Item ini sudah pernah dikoreksi satuannya (%) -- koreksi ulang belum didukung', mv.source_ref;
    end if;

    v_seq := v_seq + 1;
    v_new := mv.qty;
    v_booked := null;

    if mv.gnl_id is not null then
      if mv.gn_type = 'INBOUND' then
        v_kind := case when mv.qty > 0 then 'IN' else 'IN_CANCEL' end;
      else
        v_kind := case when mv.qty < 0 then 'OUT' else 'OUT_VOID' end;
      end if;
      if v_gn ? mv.gnl_id::text then
        if abs(mv.qty) <> mv.line_qty then
          raise exception 'Dokumen % punya mutasi parsial -- belum bisa dikoreksi satuannya', mv.source_ref;
        end if;
        v_new := sign(mv.qty) * (v_gn->>mv.gnl_id::text)::numeric;
      end if;
    else
      v_kind := 'OPNAME';
      if v_op ? mv.sol_id::text then
        v_new := 0;
      end if;
    end if;

    if v_kind in ('IN', 'IN_CANCEL') then
      v_net := round(mv.line_qty * mv.unit_cost, 2) - mv.discount;
      if v_kind = 'IN' then
        v_val := v_qty * v_avg + v_net;
        v_effect := v_net;
      else
        v_val := v_qty * v_avg - v_net;
        if v_val < 0 and v_val >= -(v_qty * 0.005 + 0.01) then
          v_val := 0;
        end if;
        v_val := greatest(v_val, 0);
        v_effect := -v_net;
      end if;
      v_qty := v_qty + v_new;
      if v_qty > 0 then
        v_avg := round(v_val / v_qty, 2);
      end if;
    else
      v_effect := round(v_new * v_avg, 2);
      v_qty := v_qty + v_new;
      if v_kind = 'OUT' then
        v_booked := mv.total_cost;
      end if;
    end if;

    r_seq := v_seq;
    r_movement_id := mv.id;
    r_date := mv.ev_date;
    r_label := mv.source_label;
    r_ref := mv.source_ref;
    r_kind := v_kind;
    r_goods_note_line_id := mv.gnl_id;
    r_stock_opname_line_id := mv.sol_id;
    r_old_qty := mv.qty;
    r_new_qty := v_new;
    r_value_effect := v_effect;
    r_run_qty := v_qty;
    r_run_avg := v_avg;
    r_hpp_booked := v_booked;
    r_negative := v_qty < -0.0005;
    return next;
  end loop;
end;
$$;

grant execute on function unit_correction_replay(uuid, jsonb) to authenticated;

-- ============================================================================================
-- 4. unit_correction_plan -- validasi + ringkasan (baca saja)
-- ============================================================================================

create function unit_correction_plan(p_item_id uuid, p_lines jsonb)
returns jsonb
language plpgsql
stable
security invoker
as $$
declare
  v_bal record;
  v_el jsonb;
  v_rec record;
  v_rows jsonb;
  v_base_qty numeric;
  v_base_avg numeric;
  v_after_qty numeric;
  v_after_avg numeric;
  v_lines jsonb := '[]'::jsonb;
  v_warn jsonb := '[]'::jsonb;
  v_can boolean := true;
  v_sum_effect numeric := 0;
  v_residual numeric;
  v_qty_delta numeric;
  v_hpp_new numeric;
  v_voided boolean;
  v_effect numeric;
  v_hpp_delta numeric;
  v_new_qty numeric;
  v_item_name text;
  v_neg_date date;
  v_count int;
  v_distinct int;
begin
  select name into v_item_name from items where id = p_item_id;
  if v_item_name is null then
    raise exception 'Item % gak ditemukan', p_item_id;
  end if;

  select qty_on_hand, avg_cost into v_bal from inventory_balances where item_id = p_item_id;
  if not found then
    raise exception 'Item "%" belum punya saldo stok', v_item_name;
  end if;

  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then
    raise exception 'Pilih minimal satu dokumen yang mau dikoreksi';
  end if;

  select count(*), count(distinct coalesce(x->>'goods_note_line_id', x->>'stock_opname_line_id'))
    into v_count, v_distinct from jsonb_array_elements(p_lines) x;
  if v_count <> v_distinct then
    raise exception 'Ada dokumen yang dipilih dua kali';
  end if;

  for v_el in select * from jsonb_array_elements(p_lines)
  loop
    if v_el ? 'goods_note_line_id' then
      select gnl.item_id, gnl.qty, gn.type, gn.source_ref, gnl.total_cost
        into v_rec
        from goods_note_lines gnl join goods_notes gn on gn.id = gnl.goods_note_id
        where gnl.id = (v_el->>'goods_note_line_id')::uuid;
      if not found or v_rec.item_id <> p_item_id then
        raise exception 'Baris dokumen % bukan milik item ini', v_el->>'goods_note_line_id';
      end if;
      v_new_qty := (v_el->>'new_qty')::numeric;
      if v_new_qty is null or v_new_qty <= 0 or v_new_qty <> round(v_new_qty, 3) then
        raise exception 'Qty baru dokumen % harus lebih dari 0 dan maksimal 3 desimal', v_rec.source_ref;
      end if;
      if v_new_qty = v_rec.qty then
        raise exception 'Qty baru dokumen % sama dengan qty lama -- hapus centangnya', v_rec.source_ref;
      end if;
      if exists (select 1 from unit_correction_lines where goods_note_line_id = (v_el->>'goods_note_line_id')::uuid) then
        raise exception 'Dokumen % sudah pernah dikoreksi satuannya', v_rec.source_ref;
      end if;
    elsif v_el ? 'stock_opname_line_id' then
      select sol.item_id, so.source_ref into v_rec
        from stock_opname_lines sol join stock_opnames so on so.id = sol.stock_opname_id
        where sol.id = (v_el->>'stock_opname_line_id')::uuid;
      if not found or v_rec.item_id <> p_item_id then
        raise exception 'Baris opname % bukan milik item ini', v_el->>'stock_opname_line_id';
      end if;
      if exists (select 1 from unit_correction_lines where stock_opname_line_id = (v_el->>'stock_opname_line_id')::uuid) then
        raise exception 'Opname % sudah pernah dibalik lewat Koreksi Satuan', v_rec.source_ref;
      end if;
    else
      raise exception 'Baris koreksi harus berisi goods_note_line_id atau stock_opname_line_id';
    end if;
  end loop;

  select coalesce(jsonb_agg(to_jsonb(r) order by r.r_seq), '[]'::jsonb)
    into v_rows from unit_correction_replay(p_item_id, p_lines) r;

  -- pembanding: replay tanpa koreksi harus mengulang saldo sekarang
  select r_run_qty, r_run_avg into v_base_qty, v_base_avg
    from unit_correction_replay(p_item_id, '[]'::jsonb) order by r_seq desc limit 1;
  v_base_qty := coalesce(v_base_qty, 0);
  v_base_avg := coalesce(v_base_avg, 0);
  if abs(v_base_qty - v_bal.qty_on_hand) > 0.0005 then
    v_can := false;
    v_warn := v_warn || to_jsonb(format('Kartu stok (%s) tidak cocok dengan saldo stok (%s) -- koreksi ditolak, periksa dulu mutasinya',
      v_base_qty, v_bal.qty_on_hand));
  elsif abs(v_base_qty * v_base_avg - v_bal.qty_on_hand * v_bal.avg_cost) > greatest(1, v_bal.qty_on_hand * 0.02) then
    v_can := false;
    v_warn := v_warn || to_jsonb(format('Nilai persediaan hasil hitung ulang (%s) beda dari saldo sekarang (%s) -- riwayat item ini tidak bisa ditiru persis, koreksi ditolak',
      round(v_base_qty * v_base_avg, 2), round(v_bal.qty_on_hand * v_bal.avg_cost, 2)));
  end if;

  -- Koreksi Barang Masuk (revise_goods_receipt) menimpa saldo dengan rumus sendiri yang tidak ditiru replay
  if exists (
    select 1 from goods_receipt_revisions rv
    join goods_note_lines g on g.goods_note_id in (rv.old_goods_note_id, rv.new_goods_note_id)
    where g.item_id = p_item_id
  ) then
    v_can := false;
    v_warn := v_warn || to_jsonb('Item ini pernah lewat Koreksi Barang Masuk -- Koreksi Satuan belum mendukung riwayat itu'::text);
  end if;

  select r_run_qty, r_run_avg into v_after_qty, v_after_avg
    from jsonb_to_recordset(v_rows) as x(r_seq int, r_run_qty numeric, r_run_avg numeric)
    order by r_seq desc limit 1;
  v_after_qty := coalesce(v_after_qty, v_bal.qty_on_hand);
  v_after_avg := coalesce(v_after_avg, v_bal.avg_cost);

  select min(x.r_date) into v_neg_date
    from jsonb_to_recordset(v_rows) as x(r_date date, r_negative boolean) where x.r_negative;
  if v_neg_date is not null then
    v_can := false;
    v_warn := v_warn || to_jsonb(format('Saldo stok jadi negatif mulai %s -- ada dokumen yang belum dicentang', v_neg_date));
  end if;

  -- ringkasan per dokumen yang dikoreksi
  for v_el in select * from jsonb_array_elements(p_lines)
  loop
    if v_el ? 'goods_note_line_id' then
      select gnl.qty, gn.type, gn.source_ref, gnl.total_cost into v_rec
        from goods_note_lines gnl join goods_notes gn on gn.id = gnl.goods_note_id
        where gnl.id = (v_el->>'goods_note_line_id')::uuid;

      select coalesce(sum(x.r_new_qty - x.r_old_qty), 0),
             coalesce(sum(case when x.r_kind = 'OUT' then -x.r_value_effect end), 0),
             coalesce(bool_or(x.r_kind = 'OUT_VOID'), false)
        into v_qty_delta, v_hpp_new, v_voided
        from jsonb_to_recordset(v_rows) as x(r_goods_note_line_id uuid, r_kind text, r_new_qty numeric, r_old_qty numeric, r_value_effect numeric)
        where x.r_goods_note_line_id = (v_el->>'goods_note_line_id')::uuid;

      if v_rec.type = 'OUTBOUND' then
        if v_voided then
          v_hpp_delta := 0; -- jurnal HPP-nya sudah dibalik penuh saat dibatalkan; selisih kecil jatuh ke residual
        else
          v_hpp_delta := v_hpp_new - v_rec.total_cost;
        end if;
        v_effect := -v_hpp_delta;
      else
        v_hpp_delta := null;
        v_effect := 0;
      end if;

      v_sum_effect := v_sum_effect + v_effect;
      v_lines := v_lines || jsonb_build_object(
        'kind', case when v_rec.type = 'INBOUND' then 'goods_in' else 'goods_out' end,
        'goods_note_line_id', v_el->>'goods_note_line_id',
        'source_ref', v_rec.source_ref,
        'old_qty', v_rec.qty,
        'new_qty', (v_el->>'new_qty')::numeric,
        'qty_delta', v_qty_delta,
        'stock_effect', v_qty_delta,
        'hpp_booked', case when v_rec.type = 'OUTBOUND' then v_rec.total_cost end,
        'hpp_new', case when v_rec.type = 'OUTBOUND' and not v_voided then v_hpp_new end,
        'hpp_delta', v_hpp_delta,
        'persediaan_effect', v_effect,
        'voided', v_voided);
    else
      select sol.qty_system, sol.qty_actual, sol.unit_cost, so.source_ref into v_rec
        from stock_opname_lines sol join stock_opnames so on so.id = sol.stock_opname_id
        where sol.id = (v_el->>'stock_opname_line_id')::uuid;
      -- membalik opname: mutasi dibalik, jurnal dibalik. Opname rugi (qty turun) -> Persediaan naik.
      v_effect := -(v_rec.qty_actual - v_rec.qty_system) * v_rec.unit_cost;
      v_sum_effect := v_sum_effect + v_effect;
      v_lines := v_lines || jsonb_build_object(
        'kind', 'opname',
        'stock_opname_line_id', v_el->>'stock_opname_line_id',
        'source_ref', v_rec.source_ref,
        'old_qty', v_rec.qty_actual - v_rec.qty_system,
        'new_qty', 0,
        'qty_delta', 0,
        'stock_effect', -(v_rec.qty_actual - v_rec.qty_system),
        'persediaan_effect', round(v_effect, 2));
    end if;
  end loop;

  v_residual := round(v_after_qty * v_after_avg - v_bal.qty_on_hand * v_bal.avg_cost - v_sum_effect, 2);

  return jsonb_build_object(
    'item_id', p_item_id,
    'item_name', v_item_name,
    'can_apply', v_can,
    'warnings', v_warn,
    'before', jsonb_build_object('qty', v_bal.qty_on_hand, 'avg_cost', v_bal.avg_cost,
                                 'value', round(v_bal.qty_on_hand * v_bal.avg_cost, 2)),
    'after', jsonb_build_object('qty', v_after_qty, 'avg_cost', v_after_avg,
                                'value', round(v_after_qty * v_after_avg, 2)),
    'lines', v_lines,
    'rows', v_rows,
    'residual', v_residual
  );
end;
$$;

grant execute on function unit_correction_plan(uuid, jsonb) to authenticated;

create function preview_unit_correction(p_item_id uuid, p_lines jsonb)
returns jsonb
language sql
stable
security invoker
as $$
  select unit_correction_plan(p_item_id, p_lines);
$$;

grant execute on function preview_unit_correction(uuid, jsonb) to authenticated;

-- ============================================================================================
-- 5. apply_unit_correction -- tulis semuanya atomik
-- ============================================================================================

create function apply_unit_correction(
  p_item_id uuid,
  p_correction_date date,
  p_old_factor numeric,
  p_new_factor numeric,
  p_reason text,
  p_lines jsonb,
  p_inventory_account_id uuid,
  p_adjustment_account_id uuid,
  p_max_residual numeric default 100
) returns uuid
language plpgsql
security invoker
as $$
declare
  v_plan jsonb;
  v_el jsonb;
  v_source_ref text;
  v_uc_id uuid := gen_random_uuid();
  v_ucl_id uuid;
  v_residual numeric;
  v_residual_entry uuid;
  v_entry uuid;
  v_hpp_account uuid;
  v_inv_account uuid;
  v_delta numeric;
  v_effect numeric;
  v_before_qty numeric;
  v_before_avg numeric;
  v_after_qty numeric;
  v_after_avg numeric;
  v_sum_delta numeric := 0;
  v_max_date date;
  v_old_entry uuid;
begin
  if not exists (select 1 from app_user_roles ur where ur.user_id = auth.uid() and ur.role_name = 'admin') then
    raise exception 'Cuma admin yang boleh menjalankan Koreksi Satuan';
  end if;
  if p_reason is null or length(trim(p_reason)) = 0 then
    raise exception 'Alasan koreksi wajib diisi';
  end if;
  if p_old_factor is null or p_new_factor is null or p_old_factor <= 0 or p_new_factor <= 0 or p_old_factor = p_new_factor then
    raise exception 'Faktor lama dan baru harus lebih dari 0 dan berbeda';
  end if;

  perform pg_advisory_xact_lock(hashtext('unit_correction:' || p_item_id::text));
  perform assert_period_open(p_correction_date);

  select greatest(
           (select max(movement_date) from inventory_movements where item_id = p_item_id),
           (select max(so.opname_date) from stock_opname_lines sol join stock_opnames so on so.id = sol.stock_opname_id
             where sol.item_id = p_item_id))
    into v_max_date;
  if v_max_date is not null and p_correction_date < v_max_date then
    raise exception 'Tanggal koreksi % lebih awal dari mutasi/opname terakhir item ini (%) -- histori stok jadi janggal',
      p_correction_date, v_max_date;
  end if;
  if p_correction_date > current_date then
    raise exception 'Tanggal koreksi % di masa depan', p_correction_date;
  end if;

  select qty_on_hand, avg_cost into v_before_qty, v_before_avg
    from inventory_balances where item_id = p_item_id for update;

  v_plan := unit_correction_plan(p_item_id, p_lines);
  if not (v_plan->>'can_apply')::boolean then
    raise exception 'Koreksi ditolak: %', v_plan->>'warnings';
  end if;

  v_after_qty := (v_plan->'after'->>'qty')::numeric;
  v_after_avg := (v_plan->'after'->>'avg_cost')::numeric;
  v_residual := (v_plan->>'residual')::numeric;

  if abs(v_residual) > coalesce(p_max_residual, 0) then
    raise exception 'Selisih nilai yang masuk akun penyesuaian (%) melebihi batas yang dikonfirmasi (%) -- periksa pratinjau, dokumen yang dicentang mungkin belum lengkap',
      v_residual, coalesce(p_max_residual, 0);
  end if;

  v_source_ref := generate_document_number('unit_corrections');

  if abs(v_residual) >= 0.01 then
    if p_inventory_account_id is null or p_adjustment_account_id is null then
      raise exception 'Akun Persediaan dan akun penyesuaian wajib diisi (ada selisih nilai % yang harus dijurnal)', v_residual;
    end if;
    v_residual_entry := create_journal_entry(
      p_correction_date, 'Selisih nilai Koreksi Satuan', v_source_ref,
      case when v_residual > 0 then
        jsonb_build_array(
          jsonb_build_object('account_id', p_inventory_account_id, 'debit', v_residual, 'credit', 0),
          jsonb_build_object('account_id', p_adjustment_account_id, 'debit', 0, 'credit', v_residual))
      else
        jsonb_build_array(
          jsonb_build_object('account_id', p_adjustment_account_id, 'debit', -v_residual, 'credit', 0),
          jsonb_build_object('account_id', p_inventory_account_id, 'debit', 0, 'credit', -v_residual))
      end
    );
  end if;

  insert into unit_corrections (
    id, source_ref, item_id, correction_date, old_factor, new_factor, reason,
    before_qty, before_avg_cost, after_qty, after_avg_cost, residual_journal_entry_id, created_by
  ) values (
    v_uc_id, v_source_ref, p_item_id, p_correction_date, p_old_factor, p_new_factor, trim(p_reason),
    v_before_qty, v_before_avg, v_after_qty, v_after_avg, v_residual_entry, auth.uid()
  );

  for v_el in select * from jsonb_array_elements(v_plan->'lines')
  loop
    v_entry := null;
    v_delta := (v_el->>'qty_delta')::numeric;

    if v_el->>'kind' = 'opname' then
      select journal_entry_id into v_old_entry from stock_opname_lines
        where id = (v_el->>'stock_opname_line_id')::uuid;
      v_entry := reverse_journal_entry(v_old_entry, p_correction_date, v_source_ref);
    elsif v_el->>'kind' = 'goods_out' and coalesce((v_el->>'hpp_delta')::numeric, 0) <> 0 then
      v_hpp_account := null;
      v_inv_account := null;
      v_effect := (v_el->>'persediaan_effect')::numeric; -- + = Persediaan naik, HPP turun
      select jl_h.account_id, jl_p.account_id into v_hpp_account, v_inv_account
        from goods_note_lines gnl
        join goods_notes gn on gn.id = gnl.goods_note_id
        join journal_lines jl_h on jl_h.journal_entry_id = gn.journal_entry_id and jl_h.debit > 0
        join journal_lines jl_p on jl_p.journal_entry_id = gn.journal_entry_id and jl_p.credit > 0
        where gnl.id = (v_el->>'goods_note_line_id')::uuid
        limit 1;
      -- nota gratis (jurnal memo tanpa baris) tidak punya akun di jurnalnya -> pakai Default Akun / akun Persediaan item
      v_hpp_account := coalesce(v_hpp_account, (select account_id from app_default_account_settings where role_key = 'inventory.hpp'));
      v_inv_account := coalesce(v_inv_account, (select inventory_account_id from items where id = p_item_id));
      if v_hpp_account is null or v_inv_account is null then
        raise exception 'Akun HPP/Persediaan untuk % tidak ketemu -- cek Pengaturan > Default Akun', v_el->>'source_ref';
      end if;
      v_entry := create_journal_entry(
        p_correction_date, 'Koreksi HPP ' || (v_el->>'source_ref'), v_source_ref,
        case when v_effect > 0 then
          jsonb_build_array(
            jsonb_build_object('account_id', v_inv_account, 'debit', v_effect, 'credit', 0),
            jsonb_build_object('account_id', v_hpp_account, 'debit', 0, 'credit', v_effect))
        else
          jsonb_build_array(
            jsonb_build_object('account_id', v_hpp_account, 'debit', -v_effect, 'credit', 0),
            jsonb_build_object('account_id', v_inv_account, 'debit', 0, 'credit', -v_effect))
        end
      );
    end if;

    insert into unit_correction_lines (
      unit_correction_id, item_id, goods_note_line_id, stock_opname_line_id,
      old_qty, new_qty, qty_delta, hpp_booked, hpp_new, journal_entry_id
    ) values (
      v_uc_id, p_item_id,
      nullif(v_el->>'goods_note_line_id', '')::uuid, nullif(v_el->>'stock_opname_line_id', '')::uuid,
      (v_el->>'old_qty')::numeric, (v_el->>'new_qty')::numeric, v_delta,
      (v_el->>'hpp_booked')::numeric, (v_el->>'hpp_new')::numeric, v_entry
    ) returning id into v_ucl_id;

    -- opname asli tidak punya mutasi stok (record_stock_opname cuma ubah saldo), jadi membaliknya tidak menulis mutasi
    if v_delta <> 0 then
      insert into inventory_movements (item_id, movement_date, qty, unit_correction_line_id)
      values (p_item_id, p_correction_date, v_delta, v_ucl_id);
    end if;
    v_sum_delta := v_sum_delta + (v_el->>'stock_effect')::numeric;
  end loop;

  if abs(v_before_qty + v_sum_delta - v_after_qty) > 0.0005 then
    raise exception 'Hitungan internal tidak konsisten (stok % + koreksi % <> hasil replay %) -- dibatalkan',
      v_before_qty, v_sum_delta, v_after_qty;
  end if;

  update inventory_balances
    set qty_on_hand = v_after_qty, avg_cost = v_after_avg, updated_at = now()
    where item_id = p_item_id;

  return v_uc_id;
end;
$$;

grant execute on function apply_unit_correction(uuid, date, numeric, numeric, text, jsonb, uuid, uuid, numeric) to authenticated;

commit;
