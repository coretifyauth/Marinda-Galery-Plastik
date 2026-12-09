-- 0071_barang_masuk_gratis.sql
-- Barang gratis / bonus dari supplier boleh dicatat di barang masuk dengan harga Rp0, dan harga rata-rata (avg_cost)
-- boleh Rp0 di mana saja (docs/domain/inventory.md, submodule "Barang Masuk dari Tagihan" dan "Barang Gratis (Harga Pokok Rp0)").
-- Bonus = potongan harga: dicampur ke rata-rata tertimbang dengan nilai 0. Barang yang seluruh stoknya gratis punya
-- avg_cost 0 dan HPP-nya Rp0 saat dijual.
--
-- Kuncinya satu titik: create_journal_entry. journal_lines menolak baris Rp0 (CHECK debit/kredit > 0), dan pengecekan
-- "minimal 2 baris & seimbang" adalah trigger di journal_lines -- jadi jurnal yang SEMUA barisnya Rp0 sekarang dicatat
-- sebagai header saja (jurnal memo tanpa baris; debit = kredit = 0). Tiap dokumen tetap punya journal_entry_id, sehingga
-- semua jalur pembalik (reverse_journal_entry: batal penjualan, void POS, retur, batal barang masuk, koreksi) jalan apa
-- adanya -- pembalik jurnal kosong juga kosong. Jurnal yang sebagian barisnya Rp0 tetap ditolak seperti sebelumnya.
-- Satu-satunya pemanggil create_journal_entry adalah RPC lain (app memakai create_journal_entry_from_preset, yang
-- sendiri menolak nominal <= 0), jadi jurnal manual tetap gak bisa Rp0.
--
-- Yang berubah:
--   1. CHECK biaya > 0 dilonggarkan jadi >= 0: goods_note_lines (unit_cost barang masuk, total_cost HPP penjualan),
--      production_order_lines.total_cost, return_lines.total_cost; returns.amount boleh 0 khusus retur ke supplier
--      (nilainya = biaya stok yang keluar, Rp0 kalau barangnya gratis).
--   2. create_journal_entry: semua baris Rp0 -> header saja.
--   3. consume_weighted_average: gak lagi menolak avg_cost 0 (penjualan, POS, produksi, retur supplier).
--   4. create_goods_receipt: harga baris, nilai baris, dan total boleh 0.
--   5. cancel_goods_receipt: sisa stok bernilai tepat 0 sah (hanya nilai negatif yang ditolak).
--   6. revise_goods_receipt: idem; akun Persediaan diambil dari Default Akun kalau jurnal lama kosong (barang masuk gratis).
--   7. record_stock_opname: gak lagi menolak avg_cost 0 (selisih bernilai Rp0 -> jurnal memo).
-- Isi fungsi lain sama persis dengan versi live terakhir (0003 / 0058 / 0070); yang berubah hanya bagian di atas.
-- Tidak diubah karena sudah benar untuk nilai 0: create_goods_issue, cancel_ar_invoice, void_pos_transaction, create_ar_return
-- (membagi dengan qty, bukan biaya), create_production_order, create_ap_return, cancel_ap_return, grn_prorate_discount
-- (baris bernilai 0 mendapat bagian diskon 0).
--
-- Supabase CLI menjalankan tiap statement TERPISAH -- transaksi eksplisit supaya gagal di tengah = batal semua.
begin;

-- ============================================================================================
-- 1. Constraint biaya
-- ============================================================================================

alter table goods_note_lines drop constraint goods_note_lines_inbound_cost_positive;
-- goods_note_lines_unit_cost_check (unit_cost >= 0, 0056) tetap menolak harga negatif
alter table goods_note_lines drop constraint goods_note_lines_total_cost_check;
alter table goods_note_lines add constraint goods_note_lines_total_cost_check check (total_cost is null or total_cost >= 0);

alter table production_order_lines drop constraint production_order_lines_total_cost_check;
alter table production_order_lines add constraint production_order_lines_total_cost_check check (total_cost >= 0);

alter table return_lines drop constraint return_lines_total_cost_check;
alter table return_lines add constraint return_lines_total_cost_check check (total_cost >= 0);

alter table returns drop constraint returns_amount_check;
alter table returns add constraint returns_amount_check check (amount > 0 or (type = 'OUTBOUND' and amount = 0));

-- ============================================================================================
-- 2. create_journal_entry (0003)
-- ============================================================================================

create or replace function create_journal_entry(
  p_entry_date date,
  p_description text,
  p_source_ref text,
  p_lines jsonb -- array of {"account_id": uuid, "debit": numeric, "credit": numeric}
) returns uuid
language plpgsql
security invoker
as $$
declare
  v_entry_id uuid;
  v_line jsonb;
begin
  insert into journal_entries (entry_date, description, source_ref, created_by)
  values (p_entry_date, p_description, p_source_ref, auth.uid())
  returning id into v_entry_id;

  -- 0071: semua baris Rp0 (barang gratis, avg_cost 0) -> jurnal memo tanpa baris. Dibandingkan setelah dibulatkan ke
  -- presisi kolom (numeric(14,2)), sama seperti yang akan tersimpan.
  if not exists (
    select 1 from jsonb_array_elements(p_lines) as l
    where round(coalesce((l->>'debit')::numeric, 0), 2) <> 0 or round(coalesce((l->>'credit')::numeric, 0), 2) <> 0
  ) then
    return v_entry_id;
  end if;

  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    insert into journal_lines (journal_entry_id, account_id, debit, credit)
    values (
      v_entry_id,
      (v_line->>'account_id')::uuid,
      coalesce((v_line->>'debit')::numeric, 0),
      coalesce((v_line->>'credit')::numeric, 0)
    );
  end loop;

  return v_entry_id;
end;
$$;

-- ============================================================================================
-- 3. consume_weighted_average (0058)
-- ============================================================================================

-- consume_weighted_average -- satu-satunya jalur konsumsi stok. Menolak kalau stok kurang. avg_cost 0 sah sejak 0071
-- (barang gratis): biayanya Rp0 dan jurnalnya jadi jurnal memo.
create or replace function consume_weighted_average(p_item_id uuid, p_qty_needed numeric) returns numeric
language plpgsql
security invoker
as $$
declare
  v_qty_on_hand numeric;
  v_avg_cost numeric;
  v_item_name text;
begin
  select qty_on_hand, avg_cost into v_qty_on_hand, v_avg_cost
    from inventory_balances where item_id = p_item_id for update;

  if not found or v_qty_on_hand < p_qty_needed then
    select name into v_item_name from items where id = p_item_id;
    raise exception 'Stok Weighted Average item "%" gak cukup (tersedia %, butuh %)',
      coalesce(v_item_name, p_item_id::text), coalesce(v_qty_on_hand, 0), p_qty_needed;
  end if;

  update inventory_balances
    set qty_on_hand = v_qty_on_hand - p_qty_needed,
        updated_at = now()
    where item_id = p_item_id;

  return p_qty_needed * v_avg_cost;
end;
$$;

-- ============================================================================================
-- 4. create_goods_receipt (0058)
-- ============================================================================================

create or replace function create_goods_receipt(
  p_bill_id uuid,
  p_receipt_date date,
  p_delivery_note_ref text,
  p_lines jsonb, -- array of {"order_line_id":uuid|null,"item_id":uuid,"qty_received":numeric,"unit_cost":numeric,"discount_amount":numeric (diskon item, opsional)}
  p_inventory_account_id uuid, -- akun Persediaan yang didebit
  p_order_id uuid default null,
  p_discount_amount numeric default 0 -- diskon header (di atas diskon item), diproratakan ke baris
) returns uuid
language plpgsql
security invoker
as $$
declare
  v_bill transactions%rowtype;
  v_order_supplier uuid;
  v_pbd_account_id uuid;
  v_calc jsonb;
  v_discounts numeric[];
  v_idx int := 0;
  v_line jsonb;
  v_item_id uuid;
  v_qty numeric;
  v_unit_cost numeric;
  v_line_discount numeric;
  v_line_value numeric;
  v_total_value numeric := 0;
  v_remaining numeric;
  v_source_ref text;
  v_entry_id uuid;
  v_note_id uuid;
  v_line_id uuid;
begin
  perform pg_advisory_xact_lock(hashtext('ap_bill_pool:' || p_bill_id::text));

  select * into v_bill from transactions where id = p_bill_id and type = 'INBOUND';
  if not found then
    raise exception 'Tagihan % gak ditemukan', p_bill_id;
  end if;
  if v_bill.status = 'dibatalkan' then
    raise exception 'Tagihan % sudah dibatalkan -- gak bisa dibuat barang masuk', v_bill.source_ref;
  end if;
  if not exists (select 1 from ap_bill_goods_pools where transaction_id = p_bill_id) then
    raise exception 'Tagihan % bukan tagihan barang (gak punya kolam) -- barang masuk cuma bisa dibuat dari tagihan barang', v_bill.source_ref;
  end if;

  if p_order_id is not null then
    select counterparty_id into v_order_supplier from orders where id = p_order_id and direction = 'PURCHASE';
    if not found then
      raise exception 'Order % gak ditemukan atau bukan Purchase Order', p_order_id;
    end if;
    if exists (select 1 from orders where id = p_order_id and cancelled_at is not null) then
      raise exception 'Order % udah dibatalkan — gak bisa dibuat penerimaan barang', p_order_id;
    end if;
    if v_order_supplier is distinct from v_bill.counterparty_id then
      raise exception 'Supplier Purchase Order beda dengan supplier tagihan %', v_bill.source_ref;
    end if;
  end if;

  if p_lines is null or jsonb_array_length(p_lines) = 0 then
    raise exception 'Barang masuk butuh minimal 1 baris item';
  end if;

  perform assert_period_open(p_receipt_date);

  -- Validasi input baris. Nilai jurnal, kolam, dan avg_cost dihitung dari angka yang SAMA dengan yang
  -- tersimpan (qty numeric(14,3), unit_cost numeric(14,2)) -- presisi lebih ditolak, bukan dibulatkan diam-diam.
  v_idx := 0;
  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    v_idx := v_idx + 1;
    if v_line->>'item_id' is null or v_line->>'qty_received' is null or v_line->>'unit_cost' is null then
      raise exception 'Baris ke-% wajib punya item_id, qty_received, dan unit_cost', v_idx;
    end if;
    v_qty := (v_line->>'qty_received')::numeric;
    v_unit_cost := (v_line->>'unit_cost')::numeric;
    if v_qty <= 0 then
      raise exception 'Qty baris ke-% harus lebih dari 0', v_idx;
    end if;
    if v_qty <> round(v_qty, 3) then
      raise exception 'Qty baris ke-% maksimal 3 desimal', v_idx;
    end if;
    -- 0 sah sejak 0071: barang gratis/bonus dari supplier
    if v_unit_cost < 0 then
      raise exception 'Harga baris ke-% gak boleh negatif', v_idx;
    end if;
    if v_unit_cost <> round(v_unit_cost, 2) then
      raise exception 'Harga baris ke-% maksimal 2 desimal', v_idx;
    end if;
  end loop;
  if p_discount_amount is null or p_discount_amount < 0 or p_discount_amount <> round(p_discount_amount, 2) then
    raise exception 'Diskon header harus angka >= 0 dengan maksimal 2 desimal';
  end if;

  -- kunci baris stok berurutan item_id (hindari deadlock antar barang masuk yang urutan itemnya beda)
  perform 1 from inventory_balances
    where item_id in (select (t.value->>'item_id')::uuid from jsonb_array_elements(p_lines) as t(value))
    order by item_id for update;

  select account_id into v_pbd_account_id
    from app_default_account_settings where role_key = 'inventory.purchase_not_received';
  if v_pbd_account_id is null then
    raise exception 'Default Akun "Pembelian Belum Diterima" belum diset -- cek Pengaturan > Default Akun';
  end if;

  select jsonb_agg(
           jsonb_build_object(
             'qty', e->>'qty_received',
             'unit_cost', e->>'unit_cost',
             'discount_amount', coalesce(e->>'discount_amount', '0')
           ) order by ord)
    into v_calc
    from jsonb_array_elements(p_lines) with ordinality as t(e, ord);

  v_discounts := grn_prorate_discount(v_calc, p_discount_amount);

  v_idx := 0;
  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    v_idx := v_idx + 1;
    v_line_value := round((v_line->>'qty_received')::numeric * (v_line->>'unit_cost')::numeric, 2) - v_discounts[v_idx];
    if v_line_value < 0 then
      raise exception 'Nilai bersih baris ke-% gak boleh negatif (setelah diskon)', v_idx;
    end if;
    v_total_value := v_total_value + v_line_value;
  end loop;

  v_remaining := ap_bill_pool_remaining(p_bill_id);
  if v_total_value > v_remaining then
    raise exception 'Nilai barang masuk % melebihi sisa kolam tagihan % (sisa %) -- sisanya harus ditagih lewat tagihan lain',
      v_total_value, v_bill.source_ref, v_remaining;
  end if;

  v_source_ref := generate_document_number('goods_receipts');

  v_entry_id := create_journal_entry(
    p_receipt_date, 'Barang masuk ' || v_source_ref, v_source_ref,
    jsonb_build_array(
      jsonb_build_object('account_id', p_inventory_account_id, 'debit', v_total_value, 'credit', 0),
      jsonb_build_object('account_id', v_pbd_account_id, 'debit', 0, 'credit', v_total_value)
    )
  );

  insert into goods_notes (type, order_id, transaction_id, delivery_note_ref, note_date, created_by,
                           counterparty_id, source_ref, journal_entry_id)
  values ('INBOUND', p_order_id, p_bill_id, p_delivery_note_ref, p_receipt_date, auth.uid(),
          v_bill.counterparty_id, v_source_ref, v_entry_id)
  returning id into v_note_id;

  v_idx := 0;
  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    v_idx := v_idx + 1;
    v_item_id := (v_line->>'item_id')::uuid;
    v_qty := (v_line->>'qty_received')::numeric;
    v_unit_cost := (v_line->>'unit_cost')::numeric;
    v_line_discount := v_discounts[v_idx];

    insert into goods_note_lines (goods_note_id, order_line_id, item_id, qty, unit_cost, discount_amount)
    values (v_note_id, nullif(v_line->>'order_line_id', '')::uuid, v_item_id, v_qty, v_unit_cost, v_line_discount)
    returning id into v_line_id;

    insert into inventory_movements (item_id, movement_date, qty, goods_note_line_id)
    values (v_item_id, p_receipt_date, v_qty, v_line_id);

    -- avg_cost langsung dihitung dari biaya bersih baris (rata-rata tertimbang dengan stok yang ada)
    perform inventory_add_stock(
      v_item_id, v_qty, (round(v_qty * v_unit_cost, 2) - v_line_discount) / v_qty
    );
  end loop;

  return v_note_id;
end;
$$;

-- ============================================================================================
-- 5. cancel_goods_receipt (0070)
-- ============================================================================================

CREATE OR REPLACE FUNCTION public.cancel_goods_receipt(p_goods_note_id uuid, p_entry_date date)
 RETURNS uuid
 LANGUAGE plpgsql
AS $function$
declare
  v_note goods_notes%rowtype;
  v_reversal_id uuid;
  v_item record;
  v_line record;
  v_qty_on_hand numeric;
  v_avg_cost numeric;
  v_pool numeric;
  v_new_pool numeric;
  v_new_value numeric;
  v_item_name text;
begin
  perform pg_advisory_xact_lock(hashtext('goods_receipt:' || p_goods_note_id::text));

  select * into v_note from goods_notes where id = p_goods_note_id and type = 'INBOUND';
  if not found then
    raise exception 'Barang masuk % gak ditemukan', p_goods_note_id;
  end if;
  if exists (select 1 from goods_note_cancellations c where c.goods_note_id = p_goods_note_id) then
    raise exception 'Barang masuk % sudah dibatalkan', v_note.source_ref;
  end if;

  perform pg_advisory_xact_lock(hashtext('ap_bill_pool:' || v_note.transaction_id::text));
  if p_entry_date < v_note.note_date then
    raise exception 'Tanggal pembatalan % lebih awal dari tanggal barang masuk % -- histori stok jadi janggal', p_entry_date, v_note.note_date;
  end if;
  perform assert_period_open(p_entry_date);

  for v_item in
    select item_id, sum(qty) as qty,
           sum(round(qty * unit_cost, 2) - coalesce(discount_amount, 0)) as net_value
    from goods_note_lines where goods_note_id = p_goods_note_id
    group by item_id order by item_id
  loop
    select name into v_item_name from items where id = v_item.item_id;

    if purchase_returned_qty(v_note.transaction_id, v_item.item_id) > 0 then
      raise exception 'Barang masuk % gak bisa dibatalkan: item "%" sudah punya retur di tagihannya -- pakai Koreksi Barang Masuk',
        v_note.source_ref, v_item_name;
    end if;

    select qty_on_hand, avg_cost into v_qty_on_hand, v_avg_cost
      from inventory_balances where item_id = v_item.item_id for update;

    v_pool := coalesce(v_qty_on_hand, 0);
    if not found or v_pool < v_item.qty then
      raise exception 'Barang masuk % gak bisa dibatalkan: stok "%" tinggal %, kurang dari qty diterima % (sebagian sudah terpakai/terjual) -- pakai Koreksi Barang Masuk',
        v_note.source_ref, v_item_name, v_pool, v_item.qty;
    end if;

    v_new_pool := v_pool - v_item.qty;
    v_new_value := v_pool * v_avg_cost - v_item.net_value;
    -- 0071: sisa stok bernilai 0 sah (barang gratis). Minus receh = sisa pembulatan avg_cost 2 desimal -> dianggap 0.
    if v_new_value < 0 and v_new_value >= -(v_pool * 0.005 + 0.01) then
      v_new_value := 0;
    end if;
    if v_new_pool > 0 and v_new_value < 0 then
      raise exception 'Barang masuk % gak bisa dibatalkan: nilai persediaan "%" sisa gak cukup buat dibalik -- pakai Koreksi Barang Masuk',
        v_note.source_ref, v_item_name;
    end if;

    update inventory_balances
      set qty_on_hand = v_qty_on_hand - v_item.qty,
          avg_cost = case when v_new_pool > 0 then v_new_value / v_new_pool else avg_cost end,
          updated_at = now()
      where item_id = v_item.item_id;
  end loop;

  for v_line in select id, item_id, qty from goods_note_lines where goods_note_id = p_goods_note_id
  loop
    insert into inventory_movements (item_id, movement_date, qty, goods_note_line_id)
    values (v_line.item_id, p_entry_date, -v_line.qty, v_line.id);
  end loop;

  v_reversal_id := reverse_journal_entry(v_note.journal_entry_id, p_entry_date, v_note.source_ref || '/BTL');

  insert into goods_note_cancellations (goods_note_id, journal_entry_id, cancelled_by)
  values (p_goods_note_id, v_reversal_id, auth.uid());

  perform recompute_transaction_status(v_note.transaction_id);
  if v_note.order_id is not null then
    perform recompute_order_status(v_note.order_id);
  end if;

  return v_reversal_id;
end;
$function$;

-- ============================================================================================
-- 6. revise_goods_receipt (0070)
-- ============================================================================================

CREATE OR REPLACE FUNCTION public.revise_goods_receipt(p_goods_note_id uuid, p_receipt_date date, p_delivery_note_ref text, p_lines jsonb, p_discount_amount numeric, p_reason text, p_entry_date date)
 RETURNS uuid
 LANGUAGE plpgsql
AS $function$
declare
  v_note goods_notes%rowtype;
  v_inventory_account_id uuid;
  v_hpp_account_id uuid;
  v_new_note_id uuid;
  v_new_source_ref text;
  v_reversal_id uuid;
  v_before jsonb := '{}'::jsonb;
  v_snapshot jsonb;
  v_item record;
  v_line record;
  v_on_hand numeric;
  v_avg numeric;
  v_share numeric;
  v_q0 numeric; v_v0 numeric; v_q1 numeric; v_v1 numeric;
  v_value numeric; v_new_qty numeric; v_new_value numeric; v_delta numeric; v_price_part numeric; v_stock_part numeric;
  v_unit numeric;
  v_item_name text;
  v_cogs numeric := 0;
  v_cogs_entry_id uuid;
  v_claimed numeric;
  v_active_qty numeric;
begin
  perform pg_advisory_xact_lock(hashtext('goods_receipt:' || p_goods_note_id::text));

  select * into v_note from goods_notes where id = p_goods_note_id and type = 'INBOUND';
  if not found then
    raise exception 'Barang masuk % gak ditemukan', p_goods_note_id;
  end if;
  if exists (select 1 from goods_note_cancellations c where c.goods_note_id = p_goods_note_id) then
    raise exception 'Barang masuk % sudah dibatalkan', v_note.source_ref;
  end if;

  perform pg_advisory_xact_lock(hashtext('ap_bill_pool:' || v_note.transaction_id::text));

  if p_reason is null or length(trim(p_reason)) = 0 then
    raise exception 'Alasan koreksi wajib diisi';
  end if;
  if p_lines is null or jsonb_array_length(p_lines) = 0 then
    raise exception 'Koreksi butuh minimal 1 baris barang -- kalau barangnya memang gak ada, pakai Batalkan Barang Masuk';
  end if;
  if p_entry_date < v_note.note_date then
    raise exception 'Tanggal koreksi % lebih awal dari tanggal barang masuk %', p_entry_date, v_note.note_date;
  end if;
  perform assert_period_open(p_entry_date);

  select jl.account_id into v_inventory_account_id
    from journal_lines jl where jl.journal_entry_id = v_note.journal_entry_id and jl.debit > 0 limit 1;
  -- 0071: barang masuk yang seluruhnya gratis punya jurnal memo tanpa baris -> akun Persediaan dari Default Akun
  if v_inventory_account_id is null then
    select account_id into v_inventory_account_id from app_default_account_settings where role_key = 'inventory.raw_material';
  end if;
  if v_inventory_account_id is null then
    raise exception 'Default Akun "inventory.raw_material" belum diset -- cek Pengaturan > Default Akun';
  end if;

  select account_id into v_hpp_account_id from app_default_account_settings where role_key = 'inventory.hpp';
  if v_hpp_account_id is null then
    raise exception 'Default Akun "inventory.hpp" belum diset -- cek Pengaturan > Default Akun';
  end if;

  -- foto stok SEBELUM apa pun diubah (kunci berurutan item_id, hindari deadlock)
  for v_item in
    select item_id from goods_note_lines where goods_note_id = p_goods_note_id
    union
    select (t.value->>'item_id')::uuid from jsonb_array_elements(p_lines) as t(value)
    order by item_id
  loop
    select qty_on_hand, avg_cost into v_on_hand, v_avg from inventory_balances where item_id = v_item.item_id for update;
    v_on_hand := coalesce(v_on_hand, 0);
    v_avg := coalesce(v_avg, 0);
    v_before := v_before || jsonb_build_object(v_item.item_id::text, jsonb_build_object(
      'q', v_on_hand, 'a', v_avg, 's', goods_receipt_stock_share(p_goods_note_id, v_item.item_id, v_on_hand)));
  end loop;

  -- batalkan dokumen lama TANPA sentuh saldo stok: saldo final ditulis di bawah dari foto di atas
  for v_line in select id, item_id, qty from goods_note_lines where goods_note_id = p_goods_note_id
  loop
    insert into inventory_movements (item_id, movement_date, qty, goods_note_line_id)
    values (v_line.item_id, p_entry_date, -v_line.qty, v_line.id);
  end loop;

  v_reversal_id := reverse_journal_entry(v_note.journal_entry_id, p_entry_date, v_note.source_ref || '/BTL');

  insert into goods_note_cancellations (goods_note_id, journal_entry_id, cancelled_by)
  values (p_goods_note_id, v_reversal_id, auth.uid());

  v_new_note_id := create_goods_receipt(
    v_note.transaction_id, p_receipt_date, p_delivery_note_ref, p_lines, v_inventory_account_id,
    v_note.order_id, coalesce(p_discount_amount, 0)
  );

  select source_ref into v_new_source_ref from goods_notes where id = v_new_note_id;

  -- saldo final per item
  for v_item in
    select item_id from goods_note_lines where goods_note_id = p_goods_note_id
    union
    select item_id from goods_note_lines where goods_note_id = v_new_note_id
    order by item_id
  loop
    v_snapshot := v_before -> v_item.item_id::text;
    v_on_hand := (v_snapshot->>'q')::numeric;
    v_avg := (v_snapshot->>'a')::numeric;
    v_share := (v_snapshot->>'s')::numeric;

    select coalesce(sum(qty), 0), coalesce(sum(round(qty * unit_cost, 2) - coalesce(discount_amount, 0)), 0)
      into v_q0, v_v0 from goods_note_lines where goods_note_id = p_goods_note_id and item_id = v_item.item_id;
    select coalesce(sum(qty), 0), coalesce(sum(round(qty * unit_cost, 2) - coalesce(discount_amount, 0)), 0)
      into v_q1, v_v1 from goods_note_lines where goods_note_id = v_new_note_id and item_id = v_item.item_id;

    v_new_qty := v_on_hand + v_q1 - v_q0;
    if v_new_qty < 0 then
      select name into v_item_name from items where id = v_item.item_id;
      raise exception 'Koreksi ditolak: stok "%" tercatat tinggal %, gak cukup dikurangi % -- hitung fisik dulu lewat Stock Opname',
        v_item_name, v_on_hand, v_q0 - v_q1;
    end if;

    v_value := v_on_hand * v_avg;
    v_delta := v_v1 - v_v0;
    if v_q0 > 0 and v_q1 > 0 then
      v_price_part := least(v_q0, v_q1) * (v_v1 / v_q1 - v_v0 / v_q0);
      v_stock_part := (v_delta - v_price_part) + v_share * v_price_part;
    else
      v_stock_part := v_delta;
    end if;
    v_new_value := v_value + v_stock_part;

    if v_new_qty = 0 then
      v_new_value := 0;
    elsif v_new_value < 0 then
      -- harga stok tercampur terlalu jauh: sisa stok dinilai pada harga yang benar, sisanya ke HPP.
      -- 0071: nilai tepat 0 sah (sisa stok barang gratis), jadi hanya minus yang dinilai ulang.
      v_unit := case when v_q1 > 0 then v_v1 / v_q1 else v_avg end;
      v_new_value := v_new_qty * v_unit;
    end if;

    v_cogs := v_cogs + (v_delta - (v_new_value - v_value));

    -- create_goods_receipt sudah menambah stok; ditimpa dengan hasil akhir
    update inventory_balances
      set qty_on_hand = v_new_qty,
          avg_cost = case when v_new_qty > 0 then v_new_value / v_new_qty else v_avg end,
          updated_at = now()
      where item_id = v_item.item_id;

    v_claimed := purchase_returned_qty(v_note.transaction_id, v_item.item_id);
    if v_claimed > 0 then
      select coalesce(sum(gnl.qty), 0) into v_active_qty
        from goods_notes gn join goods_note_lines gnl on gnl.goods_note_id = gn.id
        where gn.transaction_id = v_note.transaction_id and gn.type = 'INBOUND'
          and goods_note_is_active(gn.id) and gnl.item_id = v_item.item_id;
      if v_active_qty < v_claimed then
        select name into v_item_name from items where id = v_item.item_id;
        raise exception 'Koreksi ditolak: "%" sudah diretur %, sedangkan qty diterima setelah koreksi tinggal %',
          v_item_name, v_claimed, v_active_qty;
      end if;
    end if;
  end loop;

  v_cogs := round(v_cogs, 2);
  if v_cogs <> 0 then
    v_cogs_entry_id := create_journal_entry(
      p_entry_date, 'Koreksi HPP dari koreksi barang masuk ' || v_note.source_ref, v_new_source_ref,
      case when v_cogs > 0 then
        jsonb_build_array(
          jsonb_build_object('account_id', v_hpp_account_id, 'debit', v_cogs, 'credit', 0),
          jsonb_build_object('account_id', v_inventory_account_id, 'debit', 0, 'credit', v_cogs)
        )
      else
        jsonb_build_array(
          jsonb_build_object('account_id', v_inventory_account_id, 'debit', -v_cogs, 'credit', 0),
          jsonb_build_object('account_id', v_hpp_account_id, 'debit', 0, 'credit', -v_cogs)
        )
      end
    );
  end if;

  insert into goods_receipt_revisions (old_goods_note_id, new_goods_note_id, reason, cogs_adjustment, cogs_journal_entry_id, created_by)
  values (p_goods_note_id, v_new_note_id, trim(p_reason), v_cogs, v_cogs_entry_id, auth.uid());

  perform recompute_transaction_status(v_note.transaction_id);
  if v_note.order_id is not null then
    perform recompute_order_status(v_note.order_id);
  end if;

  return v_new_note_id;
end;
$function$;

-- ============================================================================================
-- 7. record_stock_opname (0058)
-- ============================================================================================

create or replace function record_stock_opname(
  p_opname_date date,
  p_source_ref text,
  p_lines jsonb, -- array of {"item_id":uuid,"qty_actual":numeric,"inventory_account_id":uuid}
  p_shortage_expense_account_id uuid,
  p_surplus_revenue_account_id uuid
) returns uuid
language plpgsql
security invoker
as $$
declare
  v_opname_id uuid;
  v_line jsonb;
  v_item_id uuid;
  v_qty_actual numeric;
  v_inventory_account_id uuid;
  v_qty_system numeric;
  v_avg_cost numeric;
  v_variance numeric;
  v_value numeric;
  v_entry_id uuid;
  v_any_line boolean := false;
  v_item_name text;
begin
  insert into stock_opnames (opname_date, source_ref, created_by)
  values (p_opname_date, p_source_ref, auth.uid())
  returning id into v_opname_id;

  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    v_item_id := (v_line->>'item_id')::uuid;
    v_qty_actual := (v_line->>'qty_actual')::numeric;
    v_inventory_account_id := (v_line->>'inventory_account_id')::uuid;

    select qty_on_hand, avg_cost into v_qty_system, v_avg_cost
      from inventory_balances where item_id = v_item_id for update;

    if not found then
      raise exception 'Item % gak punya inventory_balances', v_item_id;
    end if;

    v_variance := v_qty_actual - v_qty_system;

    if v_variance = 0 then
      continue;
    end if;

    v_value := abs(v_variance) * v_avg_cost;
    v_any_line := true;

    if v_variance < 0 then
      v_entry_id := create_journal_entry(
        p_opname_date, 'Selisih stok opname (kurang)', p_source_ref,
        jsonb_build_array(
          jsonb_build_object('account_id', p_shortage_expense_account_id, 'debit', v_value, 'credit', 0),
          jsonb_build_object('account_id', v_inventory_account_id, 'debit', 0, 'credit', v_value)
        )
      );
    else
      v_entry_id := create_journal_entry(
        p_opname_date, 'Selisih stok opname (lebih)', p_source_ref,
        jsonb_build_array(
          jsonb_build_object('account_id', v_inventory_account_id, 'debit', v_value, 'credit', 0),
          jsonb_build_object('account_id', p_surplus_revenue_account_id, 'debit', 0, 'credit', v_value)
        )
      );
    end if;

    insert into stock_opname_lines (stock_opname_id, item_id, qty_system, qty_actual, unit_cost, journal_entry_id)
    values (v_opname_id, v_item_id, v_qty_system, v_qty_actual, v_avg_cost, v_entry_id);

    if v_variance < 0 then
      perform consume_weighted_average(v_item_id, -v_variance);
    else
      update inventory_balances
        set qty_on_hand = v_qty_actual, updated_at = now()
        where item_id = v_item_id;
    end if;
  end loop;

  if not v_any_line then
    raise exception 'Gak ada selisih ditemukan di opname ini -- semua item cocok, gak perlu dicatat';
  end if;

  return v_opname_id;
end;
$$;

commit;
