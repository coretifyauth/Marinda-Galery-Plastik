import { describe, expect, it } from "vitest";
import { evaluateProgram, isEligible, programDiscount, resolveLinePrograms, type Program, type ProgramLine } from "./resolve";

const base: Omit<Program, "id" | "name"> = {
  audience: "ALL",
  starts_on: null,
  ends_on: null,
  archived_at: null,
  customer_ids: [],
  prices: [],
  discounts: [],
};
const prog = (over: Partial<Program> & { id: string }): Program => ({ name: over.id, ...base, ...over });

// 1 dos = 10 pcs; harga normal dos Rp9.000 -> Rp900/pcs
const line = (over: Partial<ProgramLine> = {}): ProgramLine => ({
  item_id: "i1",
  category_id: "c1",
  unit_id: "u-dos",
  factor: 10,
  baseQty: 20,
  basePrice: 900,
  ...over,
});

describe("isEligible", () => {
  it("ALL berlaku untuk semua termasuk anonim", () => {
    expect(isEligible(prog({ id: "a" }), null, "2026-12-18")).toBe(true);
  });
  it("SELECTED hanya whitelist, anonim tidak", () => {
    const p = prog({ id: "a", audience: "SELECTED", customer_ids: ["c1"] });
    expect(isEligible(p, "c1", "2026-12-18")).toBe(true);
    expect(isEligible(p, "c2", "2026-12-18")).toBe(false);
    expect(isEligible(p, null, "2026-12-18")).toBe(false);
  });
  it("masa berlaku & arsip", () => {
    expect(isEligible(prog({ id: "a", starts_on: "2026-12-19" }), null, "2026-12-18")).toBe(false);
    expect(isEligible(prog({ id: "a", ends_on: "2026-12-17" }), null, "2026-12-18")).toBe(false);
    expect(isEligible(prog({ id: "a", ends_on: "2026-12-18" }), null, "2026-12-18")).toBe(true);
    expect(isEligible(prog({ id: "a", archived_at: "2026-12-01T00:00:00Z" }), null, "2026-12-18")).toBe(false);
  });
});

describe("programDiscount (mirror resolve_program_discount)", () => {
  const discounts = [
    { id: "d0", item_id: "i1", category_id: null, discount_type: "PERCENT" as const, discount_value: 5, min_qty_base: null },
    { id: "d1", item_id: "i1", category_id: null, discount_type: "PERCENT" as const, discount_value: 10, min_qty_base: 20 },
    { id: "d2", item_id: null, category_id: "c1", discount_type: "NOMINAL" as const, discount_value: 50, min_qty_base: null },
  ];
  const p = prog({ id: "p", discounts });
  it("tanpa syarat vs tier tertinggi yang terpenuhi", () => {
    expect(programDiscount(p, line({ baseQty: 10 }), 10)).toBe(450); // 5% dari 9.000
    expect(programDiscount(p, line({ baseQty: 20 }), 20)).toBe(1800); // 10% dari 18.000
    expect(programDiscount(p, line({ baseQty: 10 }), 25)).toBe(900); // total lintas baris memenuhi tier
  });
  it("jatuh ke kategori (NOMINAL per satuan dasar) kalau tak ada aturan barang", () => {
    expect(programDiscount(p, line({ item_id: "i2" }), 20)).toBe(1000); // 20 pcs x 50
  });
  it("tak tercakup = 0, dan diskon dibatasi nilai kotor", () => {
    expect(programDiscount(p, line({ item_id: "i2", category_id: "cX" }), 20)).toBe(0);
    const big = prog({ id: "b", discounts: [{ ...discounts[2], discount_value: 5000 }] });
    expect(programDiscount(big, line(), 20)).toBe(18000);
  });
});

describe("evaluateProgram", () => {
  it("harga tetap per satuan jual -> unitPrice per satuan dasar", () => {
    const p = prog({ id: "p", prices: [{ item_unit_id: "u-dos", price: 8000 }] });
    const e = evaluateProgram(p, line(), 20)!;
    expect(e.kind).toBe("FIXED_PRICE");
    expect(e.unitPrice).toBe(800);
    expect(e.net).toBe(16000);
  });
  it("harga tetap di satuan lain dari yang dipilih -> tidak berdampak", () => {
    const p = prog({ id: "p", prices: [{ item_unit_id: "u-pcs", price: 800 }] });
    expect(evaluateProgram(p, line(), 20)).toBeNull();
  });
  it("harga tetap yang justru lebih mahal dari normal tidak ditawarkan", () => {
    const p = prog({ id: "p", prices: [{ item_unit_id: "u-dos", price: 9500 }] });
    expect(evaluateProgram(p, line(), 20)).toBeNull();
  });
});

describe("resolveLinePrograms", () => {
  const fixed = prog({ id: "fixed", prices: [{ item_unit_id: "u-dos", price: 8500 }] }); // net 17.000
  const pct = prog({
    id: "pct",
    discounts: [{ id: "d", item_id: "i1", category_id: null, discount_type: "PERCENT", discount_value: 10, min_qty_base: null }],
  }); // net 16.200
  const vip = prog({
    id: "vip",
    audience: "SELECTED",
    customer_ids: ["cust"],
    prices: [{ item_unit_id: "u-dos", price: 7000 }], // net 14.000
  });

  it("default termurah, hanya Program yang berhak", () => {
    const [r1] = resolveLinePrograms([line()], [fixed, pct, vip], "other", "2026-12-18");
    expect(r1.chosen?.program_id).toBe("pct");
    expect(r1.candidates.map((c) => c.program_id)).toEqual(["pct", "fixed"]);
    const [r2] = resolveLinePrograms([line()], [fixed, pct, vip], "cust", "2026-12-18");
    expect(r2.chosen?.program_id).toBe("vip");
  });
  it("pilihan user menimpa; null = harga normal; pilihan tak valid jatuh ke termurah", () => {
    const L = [line()];
    expect(resolveLinePrograms(L, [fixed, pct], null, "2026-12-18", ["fixed"])[0].chosen?.program_id).toBe("fixed");
    expect(resolveLinePrograms(L, [fixed, pct], null, "2026-12-18", [null])[0].chosen).toBeNull();
    expect(resolveLinePrograms(L, [fixed, pct], null, "2026-12-18", ["vip"])[0].chosen?.program_id).toBe("pct");
  });
  it("total qty lintas baris memenuhi syarat tier", () => {
    const tier = prog({
      id: "tier",
      discounts: [{ id: "d", item_id: "i1", category_id: null, discount_type: "PERCENT", discount_value: 10, min_qty_base: 30 }],
    });
    const lines = [line({ baseQty: 10 }), line({ baseQty: 20 })];
    const res = resolveLinePrograms(lines, [tier], null, "2026-12-18");
    expect(res[0].chosen?.discountAmount).toBe(900);
    expect(res[1].chosen?.discountAmount).toBe(1800);
    expect(resolveLinePrograms([line({ baseQty: 10 })], [tier], null, "2026-12-18")[0].chosen).toBeNull();
  });
  it("baris kosong tidak error", () => {
    expect(resolveLinePrograms([null, line({ baseQty: 0 })], [pct], null, "2026-12-18")).toEqual([
      { candidates: [], chosen: null },
      { candidates: [], chosen: null },
    ]);
  });
});

describe("harga tetap + diskon di Program yang sama", () => {
  it("diskon dihitung di atas harga tetap", () => {
    // harga tetap dos Rp8.500 (=Rp850/pcs) x 20 pcs = 17.000, diskon 10% = 1.700 -> net 15.300
    const p = prog({
      id: "both",
      prices: [{ item_unit_id: "u-dos", price: 8500 }],
      discounts: [{ id: "d1", item_id: "i1", category_id: null, discount_type: "PERCENT", discount_value: 10, min_qty_base: null }],
    });
    const e = evaluateProgram(p, line(), 20)!;
    expect(e.kind).toBe("FIXED_PRICE");
    expect(e.unitPrice).toBe(850);
    expect(e.discountAmount).toBe(1700);
    expect(e.net).toBe(15300);
  });
});
