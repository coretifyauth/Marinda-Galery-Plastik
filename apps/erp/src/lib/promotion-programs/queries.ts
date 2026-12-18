import { supabase } from "@/lib/supabase/client";

// Daftar di halaman detail Program dipaginasi & dicari di server -- Daftar Harga bisa ribuan baris
// (barang x satuan) dan PostgREST memotong diam-diam di max_rows 1000 kalau diambil sekaligus.
export const PROGRAM_PAGE_SIZE_OPTIONS = [10, 25, 50, 100] as const;
export const PROGRAM_DEFAULT_PAGE_SIZE = 10;

export type PriceItemGroup = {
  id: string;
  name: string;
  item_units: {
    id: string;
    unit_label: string;
    conversion_factor: number;
    price: number | null;
    promotion_program_prices: { id: string; price: number }[];
  }[];
};

// Dipaginasi PER BARANG (bukan per baris harga), jadi semua satuan 1 barang selalu 1 halaman.
export async function fetchProgramPriceItems(
  programId: string,
  search: string,
  page: number,
  pageSize: number,
) {
  let q = supabase
    .from("items")
    .select(
      "id, name, item_units!inner(id, unit_label, conversion_factor, price, promotion_program_prices!inner(id, price, program_id))",
      { count: "exact" },
    )
    .eq("item_units.promotion_program_prices.program_id", programId)
    .order("name")
    .range(page * pageSize, page * pageSize + pageSize - 1);
  const term = search.trim();
  if (term) q = q.ilike("name", `%${term}%`);
  const { data, error, count } = await q;
  if (error) throw new Error(error.message);
  const rows = ((data ?? []) as unknown as PriceItemGroup[]).map((g) => ({
    ...g,
    item_units: [...g.item_units].sort(
      (a, b) => Number(a.conversion_factor) - Number(b.conversion_factor),
    ),
  }));
  return { rows, total: count ?? 0 };
}

export type ProgramCustomerRow = {
  counterparty_id: string;
  counterparties: {
    name: string;
    member_number: number | null;
    member_username: string | null;
  };
};

export async function fetchProgramCustomers(
  programId: string,
  search: string,
  page: number,
  pageSize: number,
) {
  let q = supabase
    .from("promotion_program_customers")
    .select(
      "counterparty_id, counterparties!inner(name, member_number, member_username)",
      { count: "exact" },
    )
    .eq("program_id", programId)
    .order("name", { referencedTable: "counterparties" })
    .range(page * pageSize, page * pageSize + pageSize - 1);
  const term = search.trim();
  if (term) {
    const numeric = /^#?\d+$/.test(term) ? term.replace("#", "") : null;
    q = q.or(
      `name.ilike.%${term}%,member_username.ilike.%${term}%${numeric ? `,member_number.eq.${numeric}` : ""}`,
      {
        referencedTable: "counterparties",
      },
    );
  }
  const { data, error, count } = await q;
  if (error) throw new Error(error.message);
  return {
    rows: (data ?? []) as unknown as ProgramCustomerRow[],
    total: count ?? 0,
  };
}

export type ProgramDiscountRow = {
  id: string;
  discount_type: "PERCENT" | "NOMINAL";
  discount_value: number;
  min_qty: number | null;
  items: { name: string; uom: string } | null;
  item_categories: { name: string } | null;
  item_units: { unit_label: string } | null;
};

export async function fetchProgramDiscounts(
  programId: string,
  page: number,
  pageSize: number,
) {
  const { data, error, count } = await supabase
    .from("promotion_program_discounts")
    .select(
      "id, discount_type, discount_value, min_qty, items(name, uom), item_categories(name), item_units(unit_label)",
      { count: "exact" },
    )
    .eq("program_id", programId)
    .order("created_at")
    .order("id")
    .range(page * pageSize, page * pageSize + pageSize - 1);
  if (error) throw new Error(error.message);
  return {
    rows: (data ?? []) as unknown as ProgramDiscountRow[],
    total: count ?? 0,
  };
}
