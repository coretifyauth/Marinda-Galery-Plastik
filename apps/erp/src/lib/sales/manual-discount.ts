// Diskon manual Sales Order / Jual Barang Langsung (0079) -- pola sama dengan diskon manual kasir POS.
// Server (create_order / create_goods_issue) memvalidasi hasil hitungan di sini.

const round2 = (n: number) => Math.round((n + Number.EPSILON) * 100) / 100;

/** Pesan error kalau diskon manual gak sah terhadap total net setelah Program; null kalau sah. */
export function manualDiscountError(manual: number, totalNet: number): string | null {
  if (!manual) return null;
  if (manual < 0) return "Diskon manual gak boleh negatif";
  if (!Number.isInteger(manual)) return "Diskon manual harus Rupiah bulat";
  if (manual >= totalNet) return "Diskon manual harus lebih kecil dari total setelah diskon Program";
  return null;
}

/**
 * Bagi diskon manual proporsional ke nilai net tiap baris (round 2 desimal); sisa pembulatan masuk ke
 * baris net terbesar, jadi jumlahnya PERSIS = manual. Sama dengan alokasi create_pos_sale.
 */
export function allocateManualDiscount(manual: number, lineNets: number[]): number[] {
  const total = lineNets.reduce((s, n) => s + n, 0);
  if (!(manual > 0) || !(total > 0)) return lineNets.map(() => 0);
  const shares = lineNets.map((n) => round2((manual * n) / total));
  let maxIdx = 0;
  lineNets.forEach((n, i) => {
    if (n > lineNets[maxIdx]) maxIdx = i;
  });
  const sum = shares.reduce((s, n) => s + n, 0);
  shares[maxIdx] = round2(shares[maxIdx] + (manual - sum));
  return shares;
}

/**
 * Bagian diskon manual baris SO untuk satu pengiriman (cara A: ikut qty yang dikirim). Pengiriman yang
 * menuntaskan baris mengambil sisa, jadi totalnya pas. Cermin order_line_manual_discount_share di DB.
 * `usedQty`/`usedManual` = jumlah dari pengiriman aktif sebelumnya (invoice belum dibatalkan).
 */
export function shipmentManualShare(
  lineManual: number,
  qtyOrdered: number,
  usedQty: number,
  usedManual: number,
  qty: number
): number {
  if (!lineManual || !(qty > 0)) return 0;
  if (usedQty + qty >= qtyOrdered - 0.0005) return Math.max(round2(lineManual - usedManual), 0);
  return round2((lineManual * qty) / qtyOrdered);
}
