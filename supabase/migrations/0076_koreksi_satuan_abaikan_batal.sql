-- 0076 Koreksi Satuan: dokumen yang sudah dibatalkan/di-void diabaikan dari hitung ulang.
--
-- Temuan dari pemakaian di data live: item yang pernah lewat Koreksi Barang Masuk punya rantai nota (lama dibatalkan + baru
-- dibuat). Replay 0075 ikut menghitung nota yang dibatalkan dengan urutan yang tidak sama dengan aslinya, sehingga saldo
-- sempat negatif dan nilainya tidak cocok dengan saldo sekarang -> koreksi ditolak. Dokumen yang dibatalkan secara ekonomi
-- tidak pernah terjadi (mutasi masuk dan pembatalannya saling menghapus), jadi sekarang diabaikan seluruhnya dari hitungan
-- dan tidak bisa/perlu dicentang. Hanya mengganti dua fungsi baca-saja dari 0075 (signature sama).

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

create or replace function unit_correction_plan(p_item_id uuid, p_lines jsonb)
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

  -- Koreksi Barang Masuk (revise_goods_receipt) menimpa saldo dengan rumus sendiri; rantai nota lama/baru-nya diabaikan
  -- replay (dibatalkan). Penjaganya cek nilai di atas: kalau hasil hitung ulang tanpa koreksi tidak cocok dengan saldo, ditolak.
  if exists (
    select 1 from goods_receipt_revisions rv
    join goods_note_lines g on g.goods_note_id in (rv.old_goods_note_id, rv.new_goods_note_id)
    where g.item_id = p_item_id
  ) then
    v_warn := v_warn || to_jsonb('Item ini pernah lewat Koreksi Barang Masuk -- dokumen lama yang dibatalkan diabaikan dari hitungan'::text);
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

commit;
