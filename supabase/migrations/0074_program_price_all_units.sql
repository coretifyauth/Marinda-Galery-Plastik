-- 0074: kalau 1 barang masuk Daftar Harga sebuah Program, SEMUA satuan jual barang itu wajib
-- punya harga di Program tsb (gak boleh cuma sebagian satuan). Dicek di akhir transaksi (deferred),
-- jadi insert/delete banyak baris sekaligus (1 request) tetap bisa lewat selama hasil akhirnya lengkap.
-- Satuan yang ditambahkan ke barang SETELAH harga Program dibuat gak dicek di sini (jatuh ke harga normal).

begin;

create function promotion_program_prices_all_units_check() returns trigger
language plpgsql
as $$
declare
  v_row promotion_program_prices%rowtype;
  v_item_id uuid;
  v_missing text;
begin
  v_row := case when tg_op = 'DELETE' then old else new end;
  select item_id into v_item_id from item_units where id = v_row.item_unit_id;

  -- Barang ini sudah gak punya baris harga sama sekali di Program -> sah (dihapus semua).
  if not exists (
    select 1 from promotion_program_prices p
    join item_units iu on iu.id = p.item_unit_id
    where p.program_id = v_row.program_id and iu.item_id = v_item_id
  ) then
    return null;
  end if;

  select string_agg(iu.unit_label, ', ' order by iu.conversion_factor) into v_missing
  from item_units iu
  where iu.item_id = v_item_id
    and not exists (
      select 1 from promotion_program_prices p
      where p.program_id = v_row.program_id and p.item_unit_id = iu.id
    );

  if v_missing is not null then
    raise exception 'Daftar Harga Program: semua satuan barang harus diberi harga -- satuan % belum punya harga', v_missing;
  end if;
  return null;
end;
$$;

create constraint trigger promotion_program_prices_all_units_trigger
  after insert or delete on promotion_program_prices
  deferrable initially deferred
  for each row execute function promotion_program_prices_all_units_check();

commit;
