/** Logika murni pemilihan Program Harga & Diskon -- TANPA akses jaringan, supaya bisa diuji unit.
 * Mirror dari fungsi SQL (supabase/migrations/0072_promotion_programs.sql): promotion_program_is_eligible,
 * resolve_program_discount. Hasil di sini cuma PREVIEW/penentu harga yang dikirim ke RPC; di jalur
 * kasir (create_pos_sale) diskon dihitung ULANG di server.
 * WAJIB tetap mirror apps/pos/src/lib/promotion-programs.ts kalau salah satu diubah.
 * Ref: docs/domain/promotion-programs.md, docs/architecture/promotion-programs-schema.md. */

export type ProgramDiscount = {
  id: string;
  item_id: string | null;
  category_id: string | null;
  discount_type: "PERCENT" | "NOMINAL";
  discount_value: number;
  /** Syarat minimal qty dalam SATUAN DASAR (diisi trigger DB). null = tanpa syarat. */
  min_qty_base: number | null;
};

export type ProgramPrice = { item_unit_id: string; price: number };

export type Program = {
  id: string;
  name: string;
  audience: "ALL" | "SELECTED";
  starts_on: string | null;
  ends_on: string | null;
  archived_at: string | null;
  /** Whitelist (hanya bermakna untuk audience SELECTED). */
  customer_ids: string[];
  prices: ProgramPrice[];
  discounts: ProgramDiscount[];
};

/** 1 baris transaksi, dalam satuan DASAR (sama seperti yang dikirim ke RPC). */
export type ProgramLine = {
  item_id: string;
  category_id: string | null;
  /** Satuan jual yang dipilih user -- dipakai mencari harga tetap Program. null = satuan dasar tanpa baris item_units dikenal. */
  unit_id: string | null;
  /** conversion_factor satuan terpilih (qty satuan dasar per 1 satuan itu). */
  factor: number;
  baseQty: number;
  /** Harga normal per satuan dasar (item_units.price / faktor). */
  basePrice: number;
};

export type ProgramEvaluation = {
  program_id: string;
  program_name: string;
  /** Harga per satuan dasar yang dikirim ke RPC (harga tetap Program / faktor, atau harga normal untuk Program diskon). */
  unitPrice: number;
  /** Diskon (Rupiah) di atas unitPrice -- bisa > 0 juga untuk harga tetap (diskon ditumpuk di atas harga tetap). */
  discountAmount: number;
  /** Nilai baris setelah Program: baseQty x unitPrice - discountAmount. */
  net: number;
  kind: "FIXED_PRICE" | "DISCOUNT";
};

const round2 = (n: number) => Math.round(n * 100) / 100;

/** Program berhak dipakai pelanggan ini pada tanggal ini? `customerId` null = pembeli anonim. */
export function isEligible(program: Program, customerId: string | null, onDate: string): boolean {
  if (program.archived_at) return false;
  if (program.starts_on && program.starts_on > onDate) return false;
  if (program.ends_on && program.ends_on < onDate) return false;
  if (program.audience === "ALL") return true;
  return customerId != null && program.customer_ids.includes(customerId);
}

/** Diskon Program (Rupiah) untuk 1 baris. Mirror resolve_program_discount SQL: aturan barang dengan
 * syarat tertinggi yang terpenuhi menang; kalau tak ada, jatuh ke aturan kategori. `totalQty` = total
 * qty satuan dasar barang ini lintas SEMUA baris (cuma buat cek syarat minimal). */
export function programDiscount(program: Program, line: ProgramLine, totalQty: number, unitPrice: number = line.basePrice): number {
  const amount = line.baseQty * unitPrice;
  const itemRule = program.discounts
    .filter((d) => d.item_id === line.item_id && (d.min_qty_base ?? 0) <= totalQty)
    .sort((a, b) => (b.min_qty_base ?? 0) - (a.min_qty_base ?? 0) || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))[0];
  const rule = itemRule ?? (line.category_id ? program.discounts.find((d) => d.category_id === line.category_id) : undefined);
  if (!rule) return 0;
  const raw = rule.discount_type === "PERCENT" ? (amount * rule.discount_value) / 100 : line.baseQty * rule.discount_value;
  return Math.max(Math.min(round2(raw), amount), 0);
}

/** Dampak 1 Program ke 1 baris. null kalau Program gak mencakup barang/satuan ini atau gak membuat
 * baris lebih murah dari harga normal (supaya gak jadi pilihan yang menyesatkan). */
export function evaluateProgram(program: Program, line: ProgramLine, totalQty: number): ProgramEvaluation | null {
  const gross = line.baseQty * line.basePrice;
  const fixed = line.unit_id ? program.prices.find((p) => p.item_unit_id === line.unit_id) : undefined;
  // Harga tetap (kalau ada) jadi harga satuan; diskon Program (kalau ada) dihitung DI ATAS harga itu.
  const unitPrice = fixed ? fixed.price / line.factor : line.basePrice;
  const discountAmount = programDiscount(program, line, totalQty, unitPrice);
  if (!fixed && discountAmount <= 0) return null;
  const evaluation: ProgramEvaluation = {
    program_id: program.id,
    program_name: program.name,
    unitPrice,
    discountAmount,
    net: line.baseQty * unitPrice - discountAmount,
    kind: fixed ? "FIXED_PRICE" : "DISCOUNT",
  };
  return evaluation.net < gross - 0.0001 ? evaluation : null;
}

/** Pilihan user per baris: undefined = otomatis (termurah), null = sengaja harga normal, string = Program tertentu. */
export type ProgramChoice = string | null | undefined;

export type ResolvedLine = {
  /** Semua Program yang berhak & berdampak untuk baris ini, termurah dulu. */
  candidates: ProgramEvaluation[];
  /** Yang dipakai: pilihan user kalau valid, kalau tidak yang termurah. null = harga normal. */
  chosen: ProgramEvaluation | null;
};

/** Resolusi cart-wide: total qty per barang dihitung dari semua baris (basis syarat minimal), lalu tiap
 * baris dievaluasi terhadap Program yang berhak. Default = Program termurah buat pelanggan. */
export function resolveLinePrograms(
  lines: (ProgramLine | null)[],
  programs: Program[],
  customerId: string | null,
  onDate: string,
  choices: ProgramChoice[] = [],
  thresholdTotals?: Map<string, number>
): ResolvedLine[] {
  const totals = new Map<string, number>();
  for (const l of lines) if (l) totals.set(l.item_id, (totals.get(l.item_id) ?? 0) + l.baseQty);
  const eligible = programs.filter((p) => isEligible(p, customerId, onDate));

  return lines.map((line, i) => {
    if (!line || !line.item_id || !(line.baseQty > 0)) return { candidates: [], chosen: null };
    const total = thresholdTotals?.get(line.item_id) ?? totals.get(line.item_id) ?? line.baseQty;
    const candidates = eligible
      .map((p) => evaluateProgram(p, line, total))
      .filter((e): e is ProgramEvaluation => e !== null)
      .sort((a, b) => a.net - b.net || (a.program_id < b.program_id ? -1 : 1));
    const choice = choices[i];
    let chosen: ProgramEvaluation | null;
    if (choice === null) chosen = null;
    else if (typeof choice === "string") chosen = candidates.find((c) => c.program_id === choice) ?? candidates[0] ?? null;
    else chosen = candidates[0] ?? null;
    return { candidates, chosen };
  });
}
