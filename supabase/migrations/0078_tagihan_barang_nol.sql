-- 0078_tagihan_barang_nol.sql
-- Tagihan Barang boleh bernilai barang Rp0 (docs/domain/accounts-payable.md, submodule "Tagihan Barang Rp0").
-- Kasusnya: supplier mengirim barang yang memang tidak ditagihkan (bonus/gratis) tanpa kiriman berbayar yang bisa
-- ditumpangi. Barang Masuk wajib menempel ke tagihan (0058), jadi barang itu butuh wadah tagihan Rp0. Barangnya sendiri
-- dicatat Rp0 di Barang Masuk (0071, avg_cost boleh 0).
--
-- Yang berubah:
--   1. CHECK transactions.amount > 0 dilonggarkan: tagihan AP (INBOUND) boleh 0. Invoice AR tetap wajib > 0.
--      transaction_lines tetap > 0 -- tagihan Rp0 sama sekali tidak punya baris (tidak ada yang bisa dirinci).
--   2. CHECK ap_bill_goods_pools.amount > 0 jadi >= 0.
--   3. create_ap_bill_with_goods_pool menerima p_goods_amount = 0:
--      - ada biaya tambahan > 0 -> baris Pembelian Belum Diterima dilewati, sisanya lewat create_transaction biasa;
--      - tanpa biaya tambahan   -> tagihan Rp0: jurnal memo (create_journal_entry 0071, semua baris 0 -> header saja),
--        transactions.amount = outstanding = 0 (langsung lunas), tanpa transaction_lines. PPN diabaikan (0% dari 0).
--   4. View ap_bill_goods_pool_status dapat kolom has_active_receipt (ditambah di akhir), dipakai app supaya tagihan
--      kolam Rp0 tetap bisa dipilih di form Barang Masuk sampai barangnya dicatat (sisa kolamnya selalu 0).
-- create_transaction TIDAK diubah: dipakai juga invoice AR dan tagihan langsung yang tetap wajib > 0.
--
-- Supabase CLI menjalankan tiap statement TERPISAH -- transaksi eksplisit supaya gagal di tengah = batal semua.

begin;

-- 1. transactions.amount
alter table transactions drop constraint transactions_amount_check;
alter table transactions add constraint transactions_amount_check check (amount > 0 or (type = 'INBOUND' and amount = 0));

-- 2. ap_bill_goods_pools.amount
alter table ap_bill_goods_pools drop constraint ap_bill_goods_pools_amount_check;
alter table ap_bill_goods_pools add constraint ap_bill_goods_pools_amount_check check (amount >= 0);

-- 3. create_ap_bill_with_goods_pool (0057) -- bagian lain sama persis.
create or replace function create_ap_bill_with_goods_pool(
  p_supplier_id uuid,
  p_bill_date date,
  p_description text,
  p_source_ref text,
  p_payable_account_id uuid,
  p_goods_amount numeric,
  p_extra_debit_lines jsonb default null, -- array of {"account_id":uuid,"amount":numeric} -- biaya tambahan nota
  p_apply_tax boolean default false,
  p_supplier_document_ref text default null
) returns uuid
language plpgsql
security invoker
as $$
declare
  v_pbd_account_id uuid;
  v_lines jsonb := '[]'::jsonb;
  v_line jsonb;
  v_bill_id uuid;
  v_counterparty counterparties%rowtype;
  v_entry_id uuid;
begin
  if p_goods_amount is null or p_goods_amount < 0 then
    raise exception 'Nilai barang tagihan gak boleh negatif';
  end if;
  if p_goods_amount <> round(p_goods_amount, 2) then
    raise exception 'Nilai barang tagihan maksimal 2 desimal';
  end if;

  select account_id into v_pbd_account_id
    from app_default_account_settings where role_key = 'inventory.purchase_not_received';
  if v_pbd_account_id is null then
    raise exception 'Default Akun "Pembelian Belum Diterima" belum diset -- cek Pengaturan > Default Akun';
  end if;

  if p_goods_amount > 0 then
    v_lines := jsonb_build_array(jsonb_build_object('account_id', v_pbd_account_id, 'amount', p_goods_amount));
  end if;
  if p_extra_debit_lines is not null then
    for v_line in select * from jsonb_array_elements(p_extra_debit_lines)
    loop
      v_lines := v_lines || jsonb_build_array(v_line);
    end loop;
  end if;

  if jsonb_array_length(v_lines) > 0 then
    v_bill_id := create_transaction(
      'INBOUND', p_supplier_id, p_bill_date, p_description, p_source_ref,
      v_lines, p_payable_account_id, p_apply_tax, p_supplier_document_ref, 0
    );
  else
    -- Tagihan Rp0: barang tidak ditagihkan sama sekali. Jurnal memo (baris 0 -> header saja, 0071), tanpa
    -- transaction_lines, langsung lunas. Mirror kolom yang diisi create_transaction.
    if p_payable_account_id is null then
      raise exception 'Akun Utang Usaha wajib diisi';
    end if;
    select * into v_counterparty from counterparties where id = p_supplier_id;
    if not found then
      raise exception 'Supplier % gak ditemukan', p_supplier_id;
    end if;

    v_entry_id := create_journal_entry(
      p_bill_date, p_description, p_source_ref,
      jsonb_build_array(
        jsonb_build_object('account_id', p_payable_account_id, 'debit', 0, 'credit', 0),
        jsonb_build_object('account_id', v_pbd_account_id, 'debit', 0, 'credit', 0)
      )
    );

    insert into transactions (
      type, counterparty_id, date, due_date, description, source_ref, amount, outstanding,
      origin, supplier_document_ref, journal_entry_id, discount_amount, created_by
    )
    values (
      'INBOUND', p_supplier_id, p_bill_date,
      p_bill_date + (coalesce(v_counterparty.payment_term_days, 0) || ' days')::interval,
      p_description, p_source_ref, 0, 0,
      'financial_only', p_supplier_document_ref, v_entry_id, 0, auth.uid()
    )
    returning id into v_bill_id;

    perform recompute_transaction_status(v_bill_id); -- outstanding 0 -> 'lunas'
  end if;

  insert into ap_bill_goods_pools (transaction_id, amount, created_by)
  values (v_bill_id, p_goods_amount, auth.uid());

  return v_bill_id;
end;
$$;

-- 4. ap_bill_goods_pool_status (0060) + has_active_receipt di akhir (create or replace view hanya boleh menambah kolom
--    di belakang).
create or replace view ap_bill_goods_pool_status
  with (security_invoker = true) as
select
  p.transaction_id as bill_id,
  t.counterparty_id,
  cp.name as supplier_name,
  t.source_ref as bill_ref,
  t.date as bill_date,
  t.status as bill_status,
  (p.amount + v.adjustment_amount)::numeric(14,2) as pool_amount,
  v.received_value,
  v.released_amount,
  p.amount + v.adjustment_amount - v.received_value - v.released_amount as remaining,
  case when t.status <> 'dibatalkan' and p.amount + v.adjustment_amount - v.received_value - v.released_amount > 0
       then current_date - t.date else null end as open_age_days,
  v.adjustment_amount,
  exists (
    select 1 from goods_notes gn
    where gn.transaction_id = p.transaction_id
      and gn.type = 'INBOUND'
      and gn.journal_entry_id is not null
      and not exists (select 1 from goods_note_cancellations c where c.goods_note_id = gn.id)
  ) as has_active_receipt
from ap_bill_goods_pools p
join transactions t on t.id = p.transaction_id
left join counterparties cp on cp.id = t.counterparty_id
cross join lateral (
  select ap_bill_pool_received_value(p.transaction_id) as received_value,
         ap_bill_pool_released(p.transaction_id) as released_amount,
         ap_bill_adjustments_total(p.transaction_id) as adjustment_amount
) v;

grant select on ap_bill_goods_pool_status to authenticated;

commit;
