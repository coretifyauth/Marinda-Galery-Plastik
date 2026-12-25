import { z } from "zod";

export const soLineSchema = z.object({
  item_id: z.string().uuid("Pilih item"),
  qty_ordered: z.coerce.number().positive("Qty harus lebih dari 0"),
  unit_price: z.coerce.number().positive("Harga harus lebih dari 0"),
  /** Program Harga & Diskon yang dipakai baris ini (snapshot). Harga tetap Program sudah masuk ke unit_price. */
  program_id: z.string().uuid().optional(),
  discount_amount: z.coerce.number().nonnegative().optional(),
  /** Bagian diskon manual SO untuk baris ini (dibagi proporsional dari diskon manual dokumen). */
  manual_discount_amount: z.coerce.number().nonnegative().optional(),
});

export const createSalesOrderSchema = z.object({
  customer_id: z.string().uuid("Pilih customer"),
  so_date: z.string().min(1, "Tanggal wajib diisi"),
  expected_date: z.string().optional(),
  lines: z.array(soLineSchema).min(1, "Minimal 1 baris item"),
});

export type CreateSalesOrderInput = z.infer<typeof createSalesOrderSchema>;

// goods_notes.transactions.status dipakai buat ngabaikan pengiriman yang invoice-nya sudah dibatalkan
// (cancel_ar_invoice) -- qty-nya kebebas lagi, sama kayak recompute_order_status di DB.
export type GoodsNoteLineQty = { qty: number; manual_discount_amount?: number; goods_notes?: { transactions: { status: string } | null } | null };

export function issuedQty(lines: GoodsNoteLineQty[]): number {
  return lines
    .filter((r) => r.goods_notes?.transactions?.status !== "dibatalkan")
    .reduce((sum, r) => sum + r.qty, 0);
}

export type SalesOrderLine = {
  id: string;
  item_id: string;
  qty_ordered: number;
  unit_price: number;
  discount_amount?: number;
  /** Bagian diskon manual SO untuk baris ini (0079). */
  manual_discount_amount?: number;
  /** Program yang dipilih saat SO dibuat (snapshot). */
  promotion_program_id?: string | null;
  items: { name: string; uom: string };
  goods_note_lines: GoodsNoteLineQty[];
};

export type SalesOrder = {
  id: string;
  counterparty_id: string;
  order_date: string;
  expected_date: string | null;
  source_ref: string;
  created_at: string;
  cancelled_at: string | null;
  counterparties: { name: string };
  order_lines: SalesOrderLine[];
};

export type SoStatus = "OPEN" | "PARTIALLY_FULFILLED" | "FULLY_FULFILLED" | "CANCELLED";

export type SalesOrderListRow = {
  id: string;
  counterparty_id: string;
  order_date: string;
  expected_date: string | null;
  source_ref: string;
  created_at: string;
  cancelled_at: string | null;
  status: SoStatus;
  counterparties: { name: string };
  order_lines: {
    id: string;
    item_id: string;
    qty_ordered: number;
    unit_price: number;
    items: { name: string; uom: string };
  }[];
};

/**
 * Status derived: `cancelled_at` menang duluan (state terminal, lihat
 * cancel_order di inventory-schema.md), baru dihitung dari
 * SUM(goods_note_lines.qty) per line vs qty_ordered.
 */
export function soStatus(so: Pick<SalesOrder, "order_lines" | "cancelled_at">): SoStatus {
  if (so.cancelled_at) return "CANCELLED";
  const totals = so.order_lines.map((line) => ({
    ordered: line.qty_ordered,
    issued: issuedQty(line.goods_note_lines),
  }));
  const allIssued = totals.every((t) => t.issued >= t.ordered - 0.0005);
  const noneIssued = totals.every((t) => t.issued <= 0.0005);
  if (allIssued) return "FULLY_FULFILLED";
  if (noneIssued) return "OPEN";
  return "PARTIALLY_FULFILLED";
}

export function lineRemaining(line: Pick<SalesOrderLine, "qty_ordered" | "goods_note_lines">): number {
  const issued = issuedQty(line.goods_note_lines);
  return Math.max(0, line.qty_ordered - issued);
}

/** Qty & diskon manual yang sudah terpakai pengiriman aktif (invoice belum dibatalkan) sebuah baris SO. */
export function issuedManual(lines: GoodsNoteLineQty[]): number {
  return lines
    .filter((r) => r.goods_notes?.transactions?.status !== "dibatalkan")
    .reduce((sum, r) => sum + Number(r.manual_discount_amount ?? 0), 0);
}
