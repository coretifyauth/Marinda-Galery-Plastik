import { describe, expect, it, vi } from "vitest";

// Modul Program mengimpor klien Supabase & Dexie (butuh env/browser) -- yang dites di sini cuma
// logika murni, jadi dependensi itu di-stub.
vi.mock("./supabase/client", () => ({ supabase: {} }));
vi.mock("./local-db", () => ({ getKeyValue: vi.fn(), setKeyValue: vi.fn() }));

import { cartLineKey, previewCartPrograms } from "./cart-programs";
import type { CartLine, ItemRow } from "./pos-types";
import type { Program } from "./promotion-programs";

// Barang A: satuan dasar pcs (Rp1.000), bal isi 125 pcs (Rp95.000)
const itemRows: Pick<ItemRow, "id" | "category_id" | "item_units">[] = [
  {
    id: "A",
    category_id: "cat",
    item_units: [
      { id: "A-pcs", unit_label: "pcs", conversion_factor: 1, price: 1000, is_base: true, barcode: null },
      { id: "A-bal", unit_label: "bal", conversion_factor: 125, price: 95000, is_base: false, barcode: null },
    ],
  },
];
const line = (over: Partial<CartLine> = {}): CartLine => ({
  item_id: "A",
  name: "A",
  unit_label: "bal",
  conversion_factor: 125,
  unit_price: 95000,
  qty_sold: 2,
  available: 9999,
  ...over,
});
const prog = (over: Partial<Program> & { id: string }): Program => ({
  name: over.id,
  audience: "ALL",
  starts_on: null,
  ends_on: null,
  archived_at: null,
  customer_ids: [],
  prices: [],
  discounts: [],
  ...over,
});
const TODAY = "2026-12-18";

describe("previewCartPrograms -- satuan non-dasar harus sama dengan hitungan server (satuan dasar)", () => {
  it("diskon NOMINAL Rp100 per pcs: 2 bal (250 pcs) = Rp25.000, bukan Rp200", () => {
    const p = prog({
      id: "nominal",
      discounts: [{ id: "d", item_id: "A", category_id: null, discount_type: "NOMINAL", discount_value: 100, min_qty_base: null }],
    });
    const [l] = previewCartPrograms([line()], itemRows, [p], null, TODAY, {});
    expect(l.savings).toBe(25000);
    expect(l.net).toBe(190000 - 25000);
    expect(l.programId).toBe("nominal");
    expect(l.baseUnitPrice).toBeCloseTo(760, 5); // harga normal per pcs tidak berubah
  });

  it("harga tetap per bal -> baseUnitPrice per pcs, net = qty x harga bal", () => {
    const p = prog({ id: "fixed", prices: [{ item_unit_id: "A-bal", price: 90000 }] });
    const [l] = previewCartPrograms([line()], itemRows, [p], null, TODAY, {});
    expect(l.net).toBe(180000);
    expect(l.savings).toBe(10000);
    expect(l.baseUnitPrice).toBeCloseTo(720, 5);
  });
});

describe("previewCartPrograms -- pemilihan", () => {
  const fixed = prog({ id: "fixed", prices: [{ item_unit_id: "A-bal", price: 90000 }] });
  const vip = prog({ id: "vip", audience: "SELECTED", customer_ids: ["c1"], prices: [{ item_unit_id: "A-bal", price: 80000 }] });

  it("default termurah yang berhak; pembeli anonim tidak melihat Program whitelist", () => {
    expect(previewCartPrograms([line()], itemRows, [fixed, vip], null, TODAY, {})[0].programId).toBe("fixed");
    expect(previewCartPrograms([line()], itemRows, [fixed, vip], "c1", TODAY, {})[0].programId).toBe("vip");
  });

  it("pilihan kasir menimpa; null = harga normal", () => {
    const cart = [line()];
    const key = cartLineKey(cart[0]);
    expect(previewCartPrograms(cart, itemRows, [fixed, vip], "c1", TODAY, { [key]: "fixed" })[0].programId).toBe("fixed");
    const normal = previewCartPrograms(cart, itemRows, [fixed, vip], "c1", TODAY, { [key]: null })[0];
    expect(normal.programId).toBeNull();
    expect(normal.net).toBe(190000);
    expect(normal.savings).toBe(0);
  });

  it("cache offline lama tanpa id satuan: harga tetap diabaikan, tanpa error", () => {
    const old = [
      {
        ...itemRows[0],
        item_units: itemRows[0].item_units!.map((u) => {
          const copy = { ...u };
          delete copy.id;
          return copy;
        }),
      },
    ];
    const [l] = previewCartPrograms([line()], old as never, [fixed], null, TODAY, {});
    expect(l.programId).toBeNull();
    expect(l.net).toBe(190000);
  });
});
