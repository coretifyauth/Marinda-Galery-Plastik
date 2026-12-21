-- 0077 Koreksi Satuan: nota hasil Koreksi Barang Masuk memakai waktu nota aslinya di replay.
--
-- Temuan dari pemakaian di data live (setelah 0076): nota pengganti (dibuat belakangan saat Koreksi Barang Masuk, tapi
-- bertanggal nota asli) jatuh setelah semua penjualan di urutan waktu input, sehingga penjualan dihitung saat stok 0
-- (saldo negatif, HPP 0). Nota di rantai koreksi sekarang mewarisi created_at nota PERTAMA di rantainya. Hanya mengganti
-- satu fungsi baca-saja dari 0075/0076 (signature sama).

begin;

create or replace function unit_correction_replay(p_item_id uuid, p_lines jsonb)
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
  v_ignored uuid[];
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

  -- Dokumen yang sudah dibatalkan (barang masuk) atau di-void (barang keluar) secara ekonomi tidak pernah terjadi:
  -- mutasi masuk dan pembatalannya saling menghapus. Keduanya diabaikan seluruhnya supaya tidak mengotori harga rata-rata
  -- (termasuk rantai Koreksi Barang Masuk: nota lama dibatalkan + nota baru dibuat).
  select coalesce(array_agg(x.id), '{}'::uuid[]) into v_ignored from (
    select gnl.id from goods_note_lines gnl
      join goods_notes gn on gn.id = gnl.goods_note_id
      join goods_note_cancellations c on c.goods_note_id = gn.id
      where gnl.item_id = p_item_id and gn.type = 'INBOUND'
    union
    select gnl.id from goods_note_lines gnl
      join goods_notes gn on gn.id = gnl.goods_note_id
      where gnl.item_id = p_item_id and gn.type = 'OUTBOUND'
        and exists (select 1 from inventory_movements im where im.goods_note_line_id = gnl.id and im.qty > 0)
  ) x;

  -- record_stock_opname TIDAK menulis inventory_movements (hanya mengubah saldo), jadi opname dibaca langsung
  -- dari stock_opname_lines dan disisipkan ke garis waktu bersama mutasi lain.
  -- Waktu efektif nota hasil Koreksi Barang Masuk = waktu nota ASLI di awal rantai (nota baru menggantikan nota lama
  -- sejak saat itu, bukan sejak ia dibuat). Tanpa ini nota pengganti jatuh setelah semua penjualan -> saldo negatif palsu.
  for mv in
    with recursive chain(note_id, root_created) as (
      -- akar rantai = nota asli yang pernah dikoreksi; waktunya = waktu MUTASI masuknya (sama dengan yang dipakai replay)
      select gn.id,
             (select min(im2.created_at) from inventory_movements im2
                join goods_note_lines l2 on l2.id = im2.goods_note_line_id
                where l2.goods_note_id = gn.id and im2.qty > 0)
        from goods_notes gn
        where gn.type = 'INBOUND'
          and not exists (select 1 from goods_receipt_revisions r where r.new_goods_note_id = gn.id)
          and exists (select 1 from goods_receipt_revisions r where r.old_goods_note_id = gn.id)
          and exists (select 1 from goods_note_lines l where l.goods_note_id = gn.id and l.item_id = p_item_id)
      union all
      select r.new_goods_note_id, c.root_created
        from chain c join goods_receipt_revisions r on r.old_goods_note_id = c.note_id
    )
    select * from (
      select im.id, im.movement_date as ev_date, coalesce(ch.root_created, im.created_at) as ev_created, im.qty,
             im.goods_note_line_id as gnl_id, null::uuid as sol_id,
             im.production_order_id, im.return_line_id, im.production_order_line_id, im.unit_correction_line_id,
             v.source_label, v.source_ref,
             gn.type as gn_type, gnl.qty as line_qty, gnl.unit_cost, gnl.total_cost,
             coalesce(gnl.discount_amount, 0) as discount
      from inventory_movements im
      join inventory_movements_with_source v on v.id = im.id
      left join goods_note_lines gnl on gnl.id = im.goods_note_line_id
      left join goods_notes gn on gn.id = gnl.goods_note_id
      left join chain ch on ch.note_id = gn.id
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

    if mv.gnl_id is not null and mv.gnl_id = any(v_ignored) then
      if v_gn ? mv.gnl_id::text then
        raise exception 'Dokumen % sudah dibatalkan -- tidak ikut hitungan stok, jadi tidak perlu dikoreksi', mv.source_ref;
      end if;
      v_kind := 'IGNORED';
      v_effect := 0;
    elsif v_kind in ('IN', 'IN_CANCEL') then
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

commit;
