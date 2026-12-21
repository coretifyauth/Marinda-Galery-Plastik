import { supabase } from "@/lib/supabase/client";

// Dokumen kandidat yang bisa dicentang user di Koreksi Satuan. Qty tersimpan dalam satuan DASAR.
export type UnitCorrectionCandidate = {
  kind: "goods_in" | "goods_out" | "opname";
  id: string; // goods_note_lines.id atau stock_opname_lines.id
  date: string;
  ref: string;
  qty: number; // goods: qty dokumen; opname: selisih (fisik - sistem)
  alreadyCorrected: boolean;
  cancelled: boolean; // dokumen sudah dibatalkan/di-void -- tetap ikut hitungan stok dan harga rata-rata
};

type GoodsRow = {
  id: string;
  qty: number;
  goods_notes: {
    type: "INBOUND" | "OUTBOUND";
    note_date: string;
    source_ref: string | null;
    transactions: { source_ref: string | null } | null;
    goods_note_cancellations: unknown;
  };
};

type OpnameRow = {
  id: string;
  qty_system: number;
  qty_actual: number;
  stock_opnames: { opname_date: string; source_ref: string };
};

export async function fetchUnitCorrectionCandidates(itemId: string): Promise<UnitCorrectionCandidate[]> {
  const [goods, opnames, corrected, restored] = await Promise.all([
    supabase
      .from("goods_note_lines")
      .select("id, qty, goods_notes!inner(type, note_date, source_ref, transactions(source_ref), goods_note_cancellations(goods_note_id))")
      .eq("item_id", itemId),
    supabase
      .from("stock_opname_lines")
      .select("id, qty_system, qty_actual, stock_opnames!inner(opname_date, source_ref)")
      .eq("item_id", itemId),
    supabase.from("unit_correction_lines").select("goods_note_line_id, stock_opname_line_id").eq("item_id", itemId),
    // barang keluar yang di-void/dibatalkan = ada mutasi stok MASUK ke baris nota keluarnya
    supabase.from("inventory_movements").select("goods_note_line_id").eq("item_id", itemId).gt("qty", 0).not("goods_note_line_id", "is", null),
  ]);
  if (goods.error) throw new Error(goods.error.message);
  if (opnames.error) throw new Error(opnames.error.message);
  if (corrected.error) throw new Error(corrected.error.message);
  if (restored.error) throw new Error(restored.error.message);

  const restoredLines = new Set(((restored.data ?? []) as { goods_note_line_id: string }[]).map((r) => r.goods_note_line_id));

  const done = new Set<string>();
  for (const c of (corrected.data ?? []) as { goods_note_line_id: string | null; stock_opname_line_id: string | null }[]) {
    if (c.goods_note_line_id) done.add(c.goods_note_line_id);
    if (c.stock_opname_line_id) done.add(c.stock_opname_line_id);
  }

  const result: UnitCorrectionCandidate[] = [];
  for (const row of (goods.data ?? []) as unknown as GoodsRow[]) {
    const inbound = row.goods_notes.type === "INBOUND";
    const c = row.goods_notes.goods_note_cancellations;
    const cancelled = inbound ? (Array.isArray(c) ? c.length > 0 : !!c) : restoredLines.has(row.id);
    result.push({
      kind: inbound ? "goods_in" : "goods_out",
      id: row.id,
      date: row.goods_notes.note_date,
      ref: (inbound ? row.goods_notes.transactions?.source_ref : row.goods_notes.source_ref) ?? "-",
      qty: Number(row.qty),
      alreadyCorrected: done.has(row.id),
      cancelled,
    });
  }
  for (const row of (opnames.data ?? []) as unknown as OpnameRow[]) {
    result.push({
      kind: "opname",
      id: row.id,
      date: row.stock_opnames.opname_date,
      ref: row.stock_opnames.source_ref,
      qty: Number(row.qty_actual) - Number(row.qty_system),
      alreadyCorrected: done.has(row.id),
      cancelled: false,
    });
  }
  return result.sort((a, b) => a.date.localeCompare(b.date) || a.ref.localeCompare(b.ref));
}

export type UnitCorrectionLineInput =
  | { goods_note_line_id: string; new_qty: number }
  | { stock_opname_line_id: string };

export type UnitCorrectionPlan = {
  item_id: string;
  item_name: string;
  can_apply: boolean;
  warnings: string[];
  before: { qty: number; avg_cost: number; value: number };
  after: { qty: number; avg_cost: number; value: number };
  residual: number;
  lines: {
    kind: "goods_in" | "goods_out" | "opname";
    source_ref: string;
    old_qty: number;
    new_qty: number;
    hpp_booked?: number | null;
    hpp_new?: number | null;
    hpp_delta?: number | null;
    persediaan_effect: number;
    voided?: boolean;
  }[];
  rows: {
    r_seq: number;
    r_date: string;
    r_label: string;
    r_ref: string;
    r_kind: string;
    r_old_qty: number;
    r_new_qty: number;
    r_run_qty: number;
    r_run_avg: number;
    r_negative: boolean;
  }[];
};

export async function previewUnitCorrection(itemId: string, lines: UnitCorrectionLineInput[]): Promise<UnitCorrectionPlan> {
  const { data, error } = await supabase.rpc("preview_unit_correction", { p_item_id: itemId, p_lines: lines });
  if (error) throw new Error(error.message);
  return data as UnitCorrectionPlan;
}

export async function applyUnitCorrection(args: {
  itemId: string;
  correctionDate: string;
  oldFactor: number;
  newFactor: number;
  reason: string;
  lines: UnitCorrectionLineInput[];
  inventoryAccountId: string;
  adjustmentAccountId: string;
  maxResidual: number;
}): Promise<string> {
  const { data, error } = await supabase.rpc("apply_unit_correction", {
    p_item_id: args.itemId,
    p_correction_date: args.correctionDate,
    p_old_factor: args.oldFactor,
    p_new_factor: args.newFactor,
    p_reason: args.reason,
    p_lines: args.lines,
    p_inventory_account_id: args.inventoryAccountId,
    p_adjustment_account_id: args.adjustmentAccountId,
    p_max_residual: args.maxResidual,
  });
  if (error) throw new Error(error.message);
  return data as string;
}
