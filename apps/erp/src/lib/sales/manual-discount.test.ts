import { describe, expect, it } from "vitest";
import { allocateManualDiscount, manualDiscountError, shipmentManualShare } from "./manual-discount";

describe("allocateManualDiscount", () => {
  it("membagi proporsional", () => {
    expect(allocateManualDiscount(4000, [30000, 10000])).toEqual([3000, 1000]);
  });
  it("jumlah bagian persis sama dengan diskon, sisa ke baris terbesar", () => {
    const shares = allocateManualDiscount(100, [1, 1, 1]);
    expect(shares.reduce((s, n) => s + n, 0)).toBeCloseTo(100, 6);
    expect(shares).toEqual([33.34, 33.33, 33.33]);
  });
  it("nol kalau tanpa diskon", () => {
    expect(allocateManualDiscount(0, [5000, 2000])).toEqual([0, 0]);
  });
});

describe("manualDiscountError", () => {
  it("menolak pecahan, negatif, dan >= total", () => {
    expect(manualDiscountError(100.5, 1000)).not.toBeNull();
    expect(manualDiscountError(-1, 1000)).not.toBeNull();
    expect(manualDiscountError(1000, 1000)).not.toBeNull();
    expect(manualDiscountError(999, 1000)).toBeNull();
    expect(manualDiscountError(0, 0)).toBeNull();
  });
});

describe("shipmentManualShare", () => {
  it("sebanding qty kirim", () => {
    expect(shipmentManualShare(3000, 10, 0, 0, 4)).toBe(1200);
  });
  it("pengiriman terakhir mengambil sisa", () => {
    expect(shipmentManualShare(1000, 3, 2, 666.67, 1)).toBe(333.33);
    expect(shipmentManualShare(3000, 10, 4, 1200, 6)).toBe(1800);
  });
});
