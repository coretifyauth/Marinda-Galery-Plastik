import { z } from "zod";
import { supabase } from "@/lib/supabase/client";
import type { Program } from "./resolve";

/** Ref: docs/domain/promotion-programs.md, docs/architecture/promotion-programs-schema.md. */

const PROGRAM_SELECT =
  "id, name, audience, starts_on, ends_on, archived_at, " +
  "promotion_program_customers(counterparty_id), " +
  "promotion_program_prices(item_unit_id, price), " +
  "promotion_program_discounts(id, item_id, category_id, discount_type, discount_value, min_qty, min_qty_unit_id, min_qty_base)";

type ProgramRow = {
  id: string;
  name: string;
  audience: "ALL" | "SELECTED";
  starts_on: string | null;
  ends_on: string | null;
  archived_at: string | null;
  promotion_program_customers: { counterparty_id: string }[];
  promotion_program_prices: { item_unit_id: string; price: number }[];
  promotion_program_discounts: {
    id: string;
    item_id: string | null;
    category_id: string | null;
    discount_type: "PERCENT" | "NOMINAL";
    discount_value: number;
    min_qty: number | null;
    min_qty_unit_id: string | null;
    min_qty_base: number | null;
  }[];
};

function toProgram(r: ProgramRow): Program {
  return {
    id: r.id,
    name: r.name,
    audience: r.audience,
    starts_on: r.starts_on,
    ends_on: r.ends_on,
    archived_at: r.archived_at,
    customer_ids: r.promotion_program_customers.map((c) => c.counterparty_id),
    prices: r.promotion_program_prices.map((p) => ({ item_unit_id: p.item_unit_id, price: Number(p.price) })),
    discounts: r.promotion_program_discounts.map((d) => ({
      id: d.id,
      item_id: d.item_id,
      category_id: d.category_id,
      discount_type: d.discount_type,
      discount_value: Number(d.discount_value),
      min_qty_base: d.min_qty_base == null ? null : Number(d.min_qty_base),
    })),
  };
}

/** Program yang belum diarsipkan -- dipakai form transaksi baru (kelayakan per tanggal/pelanggan
 * dicek di `isEligible`, bukan di query). */
export async function fetchActivePrograms(): Promise<Program[]> {
  const { data, error } = await supabase.from("promotion_programs").select(PROGRAM_SELECT).is("archived_at", null);
  if (error) throw new Error(error.message);
  return ((data ?? []) as unknown as ProgramRow[]).map(toProgram);
}

/** Program tertentu (termasuk yang sudah diarsipkan/kedaluwarsa) -- dipakai Fulfill SO: Program yang
 * disepakati saat order tetap berlaku walau masa berlakunya habis sebelum barang dikirim. */
export async function fetchProgramsByIds(ids: string[]): Promise<Program[]> {
  if (ids.length === 0) return [];
  const { data, error } = await supabase.from("promotion_programs").select(PROGRAM_SELECT).in("id", ids);
  if (error) throw new Error(error.message);
  return ((data ?? []) as unknown as ProgramRow[]).map(toProgram);
}

export const programHeaderSchema = z
  .object({
    name: z.string().trim().min(1, "Nama Program wajib diisi"),
    audience: z.enum(["ALL", "SELECTED"]),
    starts_on: z.string().optional(),
    ends_on: z.string().optional(),
  })
  .refine((v) => !v.starts_on || !v.ends_on || v.ends_on >= v.starts_on, {
    message: "Tanggal berakhir tidak boleh sebelum tanggal mulai",
    path: ["ends_on"],
  });

export const programDiscountSchema = z
  .object({
    item_id: z.string().uuid().nullable(),
    category_id: z.string().uuid().nullable(),
    discount_type: z.enum(["PERCENT", "NOMINAL"]),
    discount_value: z.coerce.number().positive("Nilai diskon harus lebih dari 0"),
    min_qty: z.coerce.number().positive("Syarat minimal qty harus lebih dari 0").nullable().optional(),
    min_qty_unit_id: z.string().uuid().nullable().optional(),
  })
  .refine((v) => (v.item_id == null) !== (v.category_id == null), { message: "Pilih barang ATAU kategori", path: ["item_id"] })
  .refine((v) => v.discount_type !== "PERCENT" || v.discount_value <= 100, { message: "Persen maksimal 100", path: ["discount_value"] })
  .refine((v) => (v.min_qty == null) === (v.min_qty_unit_id == null), {
    message: "Syarat minimal qty dan satuannya harus diisi bersamaan",
    path: ["min_qty"],
  })
  .refine((v) => v.category_id == null || v.min_qty == null, {
    message: "Syarat minimal qty cuma bisa untuk diskon barang, bukan kategori",
    path: ["min_qty"],
  });

export const programPriceSchema = z.object({
  item_unit_id: z.string().uuid("Pilih satuan"),
  price: z.coerce.number().nonnegative("Harga tidak boleh negatif"),
});

export type ProgramListRow = {
  id: string;
  name: string;
  audience: "ALL" | "SELECTED";
  starts_on: string | null;
  ends_on: string | null;
  archived_at: string | null;
  created_at: string;
  promotion_program_customers: { count: number }[];
  promotion_program_prices: { count: number }[];
  promotion_program_discounts: { count: number }[];
};
