import { z } from "zod";
import { chargeLineSchema } from "@/lib/charge-lines/schema";

export const giLineSchema = z.object({
  item_id: z.string().uuid("Pilih barang jadi"),
  qty_issued: z.coerce.number().positive("Qty harus lebih dari 0"),
  order_line_id: z.string().uuid().optional(),
  unit_price: z.coerce.number().nonnegative().optional(),
  /** Program Harga & Diskon yang dipakai baris ini (snapshot). Baris dari Sales Order memakai Program di baris SO-nya. */
  program_id: z.string().uuid().optional(),
  discount_amount: z.coerce.number().nonnegative().optional(),
  /** Bagian diskon manual (0079): SO = ikut qty kirim, jual langsung = dibagi proporsional. */
  manual_discount_amount: z.coerce.number().nonnegative().optional(),
});

export const createGoodsIssueSchema = z.object({
  customer_id: z.string().uuid("Pilih customer"),
  invoice_date: z.string().min(1, "Tanggal wajib diisi"),
  description: z.string().optional(),
  credit_lines: z.array(chargeLineSchema).min(1, "Minimal 1 baris kredit"),
  receivable_account_id: z.string().uuid("Pilih akun Piutang Usaha"),
  hpp_account_id: z.string().uuid("Pilih akun HPP"),
  finished_good_account_id: z.string().uuid("Pilih akun Persediaan Barang Jadi"),
  lines: z.array(giLineSchema).min(1, "Minimal 1 baris item"),
  apply_tax: z.boolean().default(false),
  discount_amount: z.coerce.number().nonnegative().default(0),
});

export type CreateGoodsIssueInput = z.infer<typeof createGoodsIssueSchema>;

export type GoodsIssue = {
  id: string;
  transaction_id: string;
  journal_entry_id: string;
  order_id: string | null;
  /** Sales Order asal, kalau ada (kosong = dijual langsung). */
  order: { source_ref: string } | null;
  note_date: string;
  source_ref: string;
  created_at: string;
  created_by: string | null;
  ar_invoices: {
    source_ref: string;
    amount: number;
    status: string;
    counterparties: { name: string };
    transaction_lines: { account_id: string; amount: number; is_tax: boolean }[];
  };
  goods_note_lines: {
    id: string;
    item_id: string;
    qty: number;
    total_cost: number;
    order_line_id: string | null;
    items: { name: string; uom: string; item_units: { unit_label: string; conversion_factor: number }[] };
  }[];
};
