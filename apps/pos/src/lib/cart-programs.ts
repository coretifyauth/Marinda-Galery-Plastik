/** Adaptor keranjang POS -> resolusi Program (lib/promotion-programs.ts). MURNI buat tampilan kasir
 * (total/kembalian sebelum checkout), BUKAN otoritatif: diskon yang beneran dijurnal dihitung ULANG
 * server-side di create_pos_sale. Server menerima qty & harga dalam SATUAN DASAR (qty_sold x
 * conversion_factor, unit_price / conversion_factor), jadi resolver dipanggil dengan angka satuan dasar
 * yang sama -- kalau tidak, diskon NOMINAL (Rp per satuan dasar) meleset untuk baris satuan non-dasar. */
import type { CartLine, ItemRow } from "./pos-types";
import {
  resolveLinePrograms,
  type Program,
  type ProgramChoice,
  type ProgramLine,
  type ResolvedLine,
} from "./promotion-programs";

export const cartLineKey = (l: { item_id: string; unit_label: string }) => `${l.item_id}|${l.unit_label}`;

export type CartLineWithProgram = CartLine & {
  resolved: ResolvedLine;
  /** Program yang dipakai baris ini (null = harga normal). */
  programId: string | null;
  /** Harga per satuan dasar yang dikirim ke server (harga tetap Program / faktor, atau harga normal). */
  baseUnitPrice: number;
  /** Nilai baris setelah Program. */
  net: number;
  /** Potongan dari harga normal (diskon Program atau selisih harga tetap) -- dasar angka "Diskon" di ringkasan. */
  savings: number;
};

export function previewCartPrograms(
  cart: CartLine[],
  itemRows: Pick<ItemRow, "id" | "category_id" | "item_units">[],
  programs: Program[],
  customerId: string | null,
  onDate: string,
  choices: Record<string, ProgramChoice>
): CartLineWithProgram[] {
  const rowById = new Map(itemRows.map((r) => [r.id, r]));
  const programLines: ProgramLine[] = cart.map((l) => {
    const row = rowById.get(l.item_id);
    const unit = row?.item_units?.find((u) => u.unit_label === l.unit_label);
    return {
      item_id: l.item_id,
      category_id: row?.category_id ?? null,
      // Cache offline lama belum menyimpan id satuan -> harga tetap Program belum bisa dicocokkan (diskon tetap jalan)
      unit_id: unit?.id ?? null,
      factor: l.conversion_factor,
      baseQty: l.qty_sold * l.conversion_factor,
      basePrice: l.unit_price / l.conversion_factor,
    };
  });
  const resolved = resolveLinePrograms(
    programLines,
    programs,
    customerId,
    onDate,
    cart.map((l) => choices[cartLineKey(l)])
  );
  return cart.map((l, i) => {
    const gross = l.qty_sold * l.unit_price;
    const chosen = resolved[i].chosen;
    const net = chosen ? chosen.net : gross;
    return {
      ...l,
      resolved: resolved[i],
      programId: chosen?.program_id ?? null,
      baseUnitPrice: chosen ? chosen.unitPrice : l.unit_price / l.conversion_factor,
      net,
      savings: Math.max(gross - net, 0),
    };
  });
}
