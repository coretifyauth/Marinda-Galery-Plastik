-- 0079 Diskon Manual di Sales Order & Jual Barang Langsung
--
-- Pola sama dengan diskon manual kasir POS: nominal Rupiah per dokumen, ditumpuk di atas Program,
-- dibagi proporsional ke nilai net tiap baris (dihitung di layar), dicatat net tanpa jurnal sendiri,
-- tersimpan terpisah di kolom manual_discount_amount (+ siapa pembuatnya lewat created_by dokumen).
--
-- * order_lines.manual_discount_amount: bagian diskon manual SO per baris (snapshot saat SO dibuat).
-- * Pengiriman SO (cara A): diskon manual ikut qty yang DIKIRIM. Bagian per pengiriman =
--   round(manual_baris x qty_kirim / qty_pesan, 2); pengiriman yang menuntaskan baris mengambil
--   SISA (manual_baris - yang sudah terpakai pengiriman aktif), jadi totalnya pas. Pengiriman yang
--   invoice-nya dibatalkan tidak dihitung, diskonnya kembali tersedia.
-- * create_goods_issue memvalidasi nilai dari layar terhadap hitungan server (toleransi Rp0,01).
-- * Jual Barang Langsung: manual_discount_amount per baris dari layar; tidak boleh melebihi nilai
--   baris kalau harga barisnya tercatat. Total invoice tetap wajib > 0 (dijaga create_transaction).

begin;

alter table order_lines
  add column if not exists manual_discount_amount numeric(14,2) not null default 0;

alter table order_lines
  drop constraint if exists order_lines_manual_discount_amount_check;
alter table order_lines
  add constraint order_lines_manual_discount_amount_check check (manual_discount_amount >= 0);

comment on column order_lines.manual_discount_amount is
  'Bagian diskon manual Sales Order untuk baris ini (Rupiah, snapshot). Diturunkan ke pengiriman sebanding qty kirim.';

-- create_order ----------------------------------------------------------------------------------

create or replace function create_order(
  p_direction text,
  p_counterparty_id uuid,
  p_order_date date,
  p_expected_date date,
  p_source_ref text,
  p_lines jsonb -- array of {"item_id","qty_ordered","unit_price","program_id"|null,"discount_amount"|null,"manual_discount_amount"|null}
) returns uuid
language plpgsql
security invoker
as $$
declare
  v_order_id uuid;
  v_line jsonb;
  v_program_id uuid;
  v_qty numeric;
  v_price numeric;
  v_discount numeric;
  v_manual numeric;
  v_line_net numeric;
  v_total_net numeric := 0;
  v_total_manual numeric := 0;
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

    v_qty := (v_line->>'qty_ordered')::numeric;
    v_price := (v_line->>'unit_price')::numeric;
    v_discount := coalesce((v_line->>'discount_amount')::numeric, 0);
    v_manual := coalesce((v_line->>'manual_discount_amount')::numeric, 0);

    if v_manual <> 0 and p_direction <> 'SALE' then
      raise exception 'Diskon manual cuma untuk Sales Order';
    end if;
    if v_manual < 0 then
      raise exception 'Diskon manual gak boleh negatif';
    end if;

    v_line_net := v_qty * v_price - v_discount;
    if v_manual > v_line_net + 0.01 then
      raise exception 'Bagian diskon manual (%) melebihi nilai baris (%)', v_manual, v_line_net;
    end if;
    v_total_net := v_total_net + v_line_net;
    v_total_manual := v_total_manual + v_manual;

    insert into order_lines (order_id, item_id, qty_ordered, unit_price, promotion_program_id, discount_amount, manual_discount_amount)
    values (v_order_id, (v_line->>'item_id')::uuid, v_qty, v_price, v_program_id, v_discount, v_manual);
  end loop;

  if v_total_manual > 0 then
    if v_total_manual <> trunc(v_total_manual) then
      raise exception 'Diskon manual harus kelipatan Rp1 (diterima: %)', v_total_manual;
    end if;
    if v_total_manual >= v_total_net then
      raise exception 'Diskon manual (%) harus lebih kecil dari nilai pesanan setelah diskon Program (%)',
        v_total_manual, v_total_net;
    end if;
  end if;

  return v_order_id;
end;
$$;

-- Bagian diskon manual SO untuk satu pengiriman (dihitung SEBELUM baris pengiriman ini di-insert).
create or replace function order_line_manual_discount_share(p_order_line_id uuid, p_qty numeric)
returns numeric
language sql stable
as $$
  with ol as (
    select qty_ordered, manual_discount_amount from order_lines where id = p_order_line_id
  ), used as (
    select coalesce(sum(gnl.qty), 0) as qty, coalesce(sum(gnl.manual_discount_amount), 0) as manual
    from goods_note_lines gnl
    where gnl.order_line_id = p_order_line_id
      and goods_note_is_active(gnl.goods_note_id)
  )
  select case
    when ol.manual_discount_amount = 0 then 0
    when used.qty + p_qty >= ol.qty_ordered - 0.0005 then greatest(ol.manual_discount_amount - used.manual, 0)
    else round(ol.manual_discount_amount * p_qty / ol.qty_ordered, 2)
  end
  from ol, used
$$;

grant execute on function order_line_manual_discount_share(uuid, numeric) to authenticated;

-- create_goods_issue ----------------------------------------------------------------------------
-- Sama persis 0072 kecuali validasi diskon manual (blok "Diskon manual").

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
  v_manual numeric;
  v_expected numeric;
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

  if exists (
    select nullif(l->>'order_line_id', '')
    from jsonb_array_elements(p_lines) as l
    where nullif(l->>'order_line_id', '') is not null
    group by 1 having count(*) > 1
  ) then
    raise exception 'Satu baris sales order cuma boleh muncul sekali per pengiriman';
  end if;

  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    if nullif(v_line->>'order_line_id', '') is not null then
      select promotion_program_id into v_program_id from order_lines where id = (v_line->>'order_line_id')::uuid;
    else
      v_program_id := nullif(v_line->>'program_id', '')::uuid;
    end if;
    if v_program_id is not null and nullif(v_line->>'order_line_id', '') is null then
      perform assert_program_usable(v_program_id, p_customer_id, p_invoice_date, (v_line->>'item_id')::uuid);
    end if;

    -- Diskon manual
    v_manual := coalesce((v_line->>'manual_discount_amount')::numeric, 0);
    if v_manual < 0 then
      raise exception 'Diskon manual gak boleh negatif';
    end if;
    if nullif(v_line->>'order_line_id', '') is not null then
      v_expected := order_line_manual_discount_share((v_line->>'order_line_id')::uuid, (v_line->>'qty_issued')::numeric);
      if abs(v_manual - v_expected) > 0.01 then
        raise exception 'Diskon manual baris sales order tidak cocok (layar %, seharusnya %) -- muat ulang halaman',
          v_manual, v_expected;
      end if;
    elsif nullif(v_line->>'unit_price', '') is not null
      and v_manual > (v_line->>'qty_issued')::numeric * (v_line->>'unit_price')::numeric
                     - coalesce((v_line->>'discount_amount')::numeric, 0) + 0.01 then
      raise exception 'Bagian diskon manual (%) melebihi nilai baris', v_manual;
    end if;

    v_total_discount := v_total_discount
      + coalesce((v_line->>'discount_amount')::numeric, 0)
      + v_manual;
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

commit;
