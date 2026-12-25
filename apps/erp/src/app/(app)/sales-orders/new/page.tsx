"use client";

import { useEffect, useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import { useMutation } from "@tanstack/react-query";
import { supabase } from "@/lib/supabase/client";
import { createSalesOrderSchema, type CreateSalesOrderInput } from "@/lib/sales-orders/schema";
import { generateDocumentNumber } from "@/lib/document-numbers";
import { Label } from "@/components/ui/label";
import { Input } from "@/components/ui/input";
import { Button } from "@/components/ui/button";
import { FormError } from "@/components/ui/form-message";
import { BackLink } from "@/components/ui/back-link";
import { DraftNotice } from "@/components/ui/draft-notice";
import { useFormDraft } from "@/lib/form-draft/use-form-draft";
import { UomPriceQtyInput, type UomPriceEntered, type UomQtyChange } from "@/components/ui/uom-price-qty-input";
import { LoadingScreen } from "@/components/ui/loading-screen";
import { fetchActivePrograms } from "@/lib/promotion-programs/schema";
import { resolveLinePrograms, type Program, type ProgramChoice, type ProgramLine } from "@/lib/promotion-programs/resolve";
import { ProgramSelect } from "@/components/promotion-programs/program-select";
import { todayLocal } from "@/lib/dates";
import { ItemPicker } from "@/components/pickers/item-picker";
import { useItemCache } from "@/lib/pickers/use-item-cache";
import { CounterpartyPicker } from "@/components/pickers/counterparty-picker";
import { allocateManualDiscount, manualDiscountError } from "@/lib/sales/manual-discount";

type LineInput = {
  item_id: string;
  qty_ordered: string;
  unit_price: string;
  entered?: UomPriceEntered;
  /** undefined = otomatis (Program termurah), null = harga normal, string = Program pilihan user. */
  programChoice?: ProgramChoice;
};

function emptyLine(): LineInput {
  return { item_id: "", qty_ordered: "", unit_price: "" };
}

export default function NewSalesOrderPage() {
  const router = useRouter();
  const [checkingSession, setCheckingSession] = useState(true);
  const { items, itemUnits, remember } = useItemCache();
  const [programs, setPrograms] = useState<Program[]>([]);
  const [roles, setRoles] = useState<string[]>([]);

  const [customerId, setCustomerId] = useState("");
  const [soDate, setSoDate] = useState("");
  const [expectedDate, setExpectedDate] = useState("");
  const [lines, setLines] = useState<LineInput[]>([emptyLine()]);
  const [manualDiscount, setManualDiscount] = useState("");
  const [formError, setFormError] = useState<string | null>(null);
  const draft = useFormDraft(
    "sales-orders/new",
    { customerId, soDate, expectedDate, lines, manualDiscount },
    (d) => {
      setCustomerId(d.customerId);
      setSoDate(d.soDate);
      setExpectedDate(d.expectedDate);
      setLines(d.lines);
      setManualDiscount(d.manualDiscount ?? "");
    },
    !checkingSession
  );

  useEffect(() => {
    let active = true;
    supabase.auth.getSession().then(async ({ data: { session } }) => {
      if (!session) {
        router.replace("/login");
        return;
      }
      const { data: roleRows } = await supabase
        .from("app_user_roles")
        .select("role_name")
        .eq("user_id", session.user.id);
      if (!active) return;
      setRoles(((roleRows ?? []) as { role_name: string }[]).map((r) => r.role_name));
      await fetchActivePrograms().then(setPrograms);
      if (active) setCheckingSession(false);
    });
    return () => {
      active = false;
    };
  }, [router]);

  const createMutation = useMutation({
    mutationFn: async (input: CreateSalesOrderInput) => {
      const sourceRef = await generateDocumentNumber("sales_orders");
      const { data, error } = await supabase.rpc("create_order", {
        p_direction: "SALE",
        p_counterparty_id: input.customer_id,
        p_order_date: input.so_date,
        p_expected_date: input.expected_date || null,
        p_source_ref: sourceRef,
        p_lines: input.lines,
      });
      if (error) throw new Error(error.message);
      return data as string;
    },
    onSuccess: (newId) => {
      draft.clear();
      router.push(`/sales-orders/${newId}`);
    },
    onError: (err) => {
      setFormError(err instanceof Error ? err.message : "Gagal menyimpan sales order");
    },
  });

  function updateLine(index: number, patch: Partial<LineInput>) {
    setLines((prev) => prev.map((l, i) => (i === index ? { ...l, ...patch } : l)));
  }

  function updateLineQty(index: number, itemId: string, change: UomQtyChange | null) {
    if (!change) {
      updateLine(index, { qty_ordered: "", unit_price: "" });
      return;
    }
    updateLine(index, { qty_ordered: String(change.baseQty), unit_price: String(change.basePrice) });
  }

  function addLine() {
    setLines((prev) => [...prev, emptyLine()]);
  }

  function removeLine(index: number) {
    setLines((prev) => (prev.length > 1 ? prev.filter((_, i) => i !== index) : prev));
  }

  // Program Harga & Diskon: derived tiap render. Default = Program termurah buat pelanggan; user boleh
  // ganti per baris. qty_ordered/unit_price di state sudah satuan dasar (harga normal).
  const programLines: (ProgramLine | null)[] = lines.map((l) => {
    const baseQty = parseFloat(l.qty_ordered) || 0;
    if (!l.item_id || !(baseQty > 0)) return null;
    const unit = itemUnits.find((u) => u.id === l.entered?.unitId);
    return {
      item_id: l.item_id,
      category_id: items.find((it) => it.id === l.item_id)?.category_id ?? null,
      unit_id: unit?.id ?? null,
      factor: unit?.conversion_factor ?? 1,
      baseQty,
      basePrice: parseFloat(l.unit_price) || 0,
    };
  });
  const resolvedPrograms = resolveLinePrograms(
    programLines,
    programs,
    customerId || null,
    soDate || todayLocal(),
    lines.map((l) => l.programChoice)
  );
  const linesWithBundle = lines.map((l, i) => {
    const chosen = resolvedPrograms[i].chosen;
    const gross = (parseFloat(l.qty_ordered) || 0) * (parseFloat(l.unit_price) || 0);
    const net = chosen ? chosen.net : gross;
    return {
      ...l,
      resolved: resolvedPrograms[i],
      programId: chosen?.program_id ?? null,
      // unit_price yang dikirim: harga tetap Program (per satuan dasar) kalau ada, kalau tidak harga normal
      sendUnitPrice: chosen ? chosen.unitPrice : parseFloat(l.unit_price) || 0,
      combinedDiscount: Math.max(gross - net, 0),
      sendDiscount: chosen?.discountAmount ?? 0,
    };
  });

  const grossValue = lines.reduce(
    (sum, l) => sum + (parseFloat(l.qty_ordered) || 0) * (parseFloat(l.unit_price) || 0),
    0
  );
  const totalDiscount = linesWithBundle.reduce((sum, l) => sum + l.combinedDiscount, 0);
  const totalAfterProgram = grossValue - totalDiscount;
  // Diskon manual (0079): nominal per SO, ditumpuk di atas Program, dibagi ke nilai net tiap baris.
  const manualValue = Number(manualDiscount) || 0;
  const manualError = manualDiscountError(manualValue, totalAfterProgram);
  const manualShares = allocateManualDiscount(
    manualError ? 0 : manualValue,
    linesWithBundle.map((l) => Math.max((parseFloat(l.qty_ordered) || 0) * l.sendUnitPrice - l.sendDiscount, 0))
  );
  const totalValue = totalAfterProgram - (manualError ? 0 : manualValue);

  function handleCreate(e: FormEvent) {
    e.preventDefault();
    setFormError(null);
    if (manualError) {
      setFormError(manualError);
      return;
    }

    const parsed = createSalesOrderSchema.safeParse({
      customer_id: customerId,
      so_date: soDate,
      expected_date: expectedDate || undefined,
      lines: linesWithBundle.map((l, i) => ({
        item_id: l.item_id,
        qty_ordered: l.qty_ordered,
        unit_price: String(l.sendUnitPrice),
        program_id: l.programId ?? undefined,
        discount_amount: l.sendDiscount,
        manual_discount_amount: manualShares[i],
      })),
    });
    if (!parsed.success) {
      setFormError(parsed.error.issues[0]?.message ?? "Input gak valid");
      return;
    }

    createMutation.mutate(parsed.data);
  }

  if (checkingSession) {
    return <LoadingScreen />;
  }

  const canWrite = roles.includes("admin") || roles.includes("accountant");
  // Cuma barang yang punya minimal 1 item_units berharga yang bisa dipesan lewat form ini --
  // harga wajib otomatis dari item_units.price, gak ada lagi jalur input manual (lihat
  // docs/system.md submodule "Satuan Jual & Harga").
  return (
    <div className="flex w-full flex-1 flex-col gap-6">
      <BackLink href="/sales-orders" label="Kembali ke Sales Order" />
      <DraftNotice draft={draft} />

      <div>
        <h1 className="text-xl font-semibold text-black">Buat Sales Order</h1>
        <p className="text-sm text-slate-500">
          Belum ada jurnal apa pun di titik ini — piutang & pendapatan baru diakui nanti pas
          barang beneran dikirim, lewat <span className="font-medium">Barang Keluar</span>{" "}
          (halaman detail sales order ini).
        </p>
      </div>

      {!canWrite && (
        <p className="rounded-lg border border-amber-200 bg-amber-50 px-4 py-2.5 text-sm text-amber-700">
          Kamu belum punya role admin/accountant — submit di bawah kemungkinan bakal ketolak RLS.
        </p>
      )}

      <form onSubmit={handleCreate} className="grid grid-cols-1 gap-6 lg:grid-cols-3">
        <div className="flex flex-col gap-6 lg:col-span-2">
          <div className="rounded-xl border border-slate-200 bg-white p-6 shadow-sm">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
              <div className="flex flex-col gap-1.5">
                <Label htmlFor="customer">Pelanggan</Label>
                <CounterpartyPicker id="customer" role="customer" value={customerId} onChange={setCustomerId} />
              </div>
              <div className="flex flex-col gap-1.5">
                <Label htmlFor="so_date">Tanggal Pesan</Label>
                <Input id="so_date" type="date" value={soDate} onChange={(e) => setSoDate(e.target.value)} />
              </div>
              <div className="flex flex-col gap-1.5">
                <Label htmlFor="expected_date">Butuh Tanggal</Label>
                <Input
                  id="expected_date"
                  type="date"
                  value={expectedDate}
                  onChange={(e) => setExpectedDate(e.target.value)}
                />
              </div>
            </div>
          </div>

          <div className="rounded-xl border border-slate-200 bg-white p-6 shadow-sm">
            <p className="mb-3 text-sm font-medium text-black">Item Pesanan</p>
            <div className="flex flex-col gap-2">
              <div className="grid grid-cols-[1fr_minmax(14rem,auto)_2.5rem] gap-2 text-sm font-medium text-slate-500">
                <span>Item</span>
                <span>Qty & Satuan (harga otomatis)</span>
                <span />
              </div>
              {linesWithBundle.map((line, i) => {
                const unitsForItem = itemUnits.filter((u) => u.item_id === line.item_id && u.price != null);
                return (
                  <div key={i} className="grid grid-cols-[1fr_minmax(14rem,auto)_2.5rem] gap-2">
                    <ItemPicker
                      value={line.item_id}
                      onChange={(id) => updateLine(i, { item_id: id, qty_ordered: "", unit_price: "", entered: undefined, programChoice: undefined })}
                      onResolve={remember}
                      sellableOnly
                    />
                    {line.item_id && unitsForItem.length > 0 ? (
                      <div className="flex flex-col gap-0.5">
                        <UomPriceQtyInput
                          key={line.item_id}
                          units={unitsForItem}
                          initialEntered={line.entered}
                          onEnteredChange={(entered) => setLines((prev) => prev.map((l, idx) => (idx === i ? { ...l, entered } : l)))}
                          onChange={(change) => updateLineQty(i, line.item_id, change)}
                        />
                        <ProgramSelect
                          resolved={line.resolved}
                          choice={line.programChoice}
                          onChange={(programChoice) => updateLine(i, { programChoice })}
                        />
                      </div>
                    ) : (
                      <span className="flex items-center text-xs text-slate-400">
                        {line.item_id ? "Barang ini belum punya harga jual" : "Pilih item dulu"}
                      </span>
                    )}
                    <button
                      type="button"
                      onClick={() => removeLine(i)}
                      disabled={lines.length <= 1}
                      className="text-slate-400 hover:text-red-600 disabled:opacity-30"
                      aria-label="Hapus baris"
                    >
                      ✕
                    </button>
                  </div>
                );
              })}
              <Button type="button" variant="secondary" onClick={addLine} className="w-fit">
                + Tambah item
              </Button>
            </div>
          </div>
        </div>

        <div className="flex flex-col gap-4 lg:sticky lg:top-4 lg:col-span-1 lg:self-start">
          <div className="rounded-xl border border-slate-200 bg-white p-6 shadow-sm">
            <div className="flex items-center justify-between text-sm text-slate-500">
              <span>Subtotal</span>
              <span className="font-mono">Rp{grossValue.toLocaleString("id-ID")}</span>
            </div>
            {totalDiscount > 0 && (
              <div className="flex items-center justify-between text-sm text-emerald-600">
                <span>Diskon</span>
                <span className="font-mono">-Rp{totalDiscount.toLocaleString("id-ID")}</span>
              </div>
            )}
            <div className="mt-3 flex flex-col gap-1.5">
              <Label htmlFor="manual_discount">Diskon Manual (Rp, opsional)</Label>
              <Input
                id="manual_discount"
                type="number"
                min="0"
                step="1"
                placeholder="0"
                value={manualDiscount}
                onChange={(e) => setManualDiscount(e.target.value)}
              />
              {manualError ? (
                <p className="text-xs text-red-600">{manualError}</p>
              ) : (
                <p className="text-xs text-slate-500">
                  Potongan nego per pesanan, di atas diskon Program. Ikut terbagi ke tiap pengiriman sesuai qty yang dikirim.
                </p>
              )}
            </div>
            {!manualError && manualValue > 0 && (
              <div className="mt-2 flex items-center justify-between text-sm text-emerald-600">
                <span>Diskon Manual</span>
                <span className="font-mono">-Rp{manualValue.toLocaleString("id-ID")}</span>
              </div>
            )}
            <p className="mt-2 text-sm text-slate-500">Nilai Pesanan</p>
            <p className="mt-1 font-mono text-2xl text-black">Rp{totalValue.toLocaleString("id-ID")}</p>
          </div>

          {formError && <FormError>{formError}</FormError>}

          <div className="flex flex-col gap-2">
            <Button type="submit" disabled={createMutation.isPending}>
              {createMutation.isPending ? "Menyimpan..." : "Simpan Sales Order"}
            </Button>
            <Button type="button" variant="secondary" onClick={() => router.back()}>
              Batal
            </Button>
          </div>
        </div>
      </form>
    </div>
  );
}
