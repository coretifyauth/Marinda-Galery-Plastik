"use client";

import { useEffect, useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import { supabase } from "@/lib/supabase/client";
import { createGoodsIssueSchema } from "@/lib/goods-issues/schema";
import { UomPriceQtyInput, type UomPriceEntered, type UomQtyChange } from "@/components/ui/uom-price-qty-input";
import { fetchActivePrograms } from "@/lib/promotion-programs/schema";
import { resolveLinePrograms, type Program, type ProgramChoice, type ProgramLine } from "@/lib/promotion-programs/resolve";
import { ProgramSelect } from "@/components/promotion-programs/program-select";
import { todayLocal } from "@/lib/dates";
import { fetchTaxSettings, resolvedPpnKeluaran, type TaxSettings } from "@/lib/tax-settings/schema";
import {
  resolveChargeLines,
  resolveChargeLineLegs,
  type ChargeLineInput,
  type ChargeCategoryWithAccount,
} from "@/lib/charge-lines/schema";
import { generateDocumentNumber } from "@/lib/document-numbers";
import { Label } from "@/components/ui/label";
import { Input } from "@/components/ui/input";
import { Button } from "@/components/ui/button";
import { FormError } from "@/components/ui/form-message";
import { BackLink } from "@/components/ui/back-link";
import { DraftNotice } from "@/components/ui/draft-notice";
import { useFormDraft } from "@/lib/form-draft/use-form-draft";
import { ChargeLinesEditor } from "@/components/ui/charge-lines-editor";
import { LockedAccountField } from "@/components/ui/locked-account-field";
import { JournalPreviewPanel } from "@/components/ui/journal-preview-panel";
import { fetchDefaultAccounts, type ResolvedAccount } from "@/lib/default-accounts/schema";
import { LoadingScreen } from "@/components/ui/loading-screen";
import { ItemPicker } from "@/components/pickers/item-picker";
import { useItemCache } from "@/lib/pickers/use-item-cache";
import { CounterpartyPicker } from "@/components/pickers/counterparty-picker";
import { allocateManualDiscount, manualDiscountError } from "@/lib/sales/manual-discount";

type LineInput = {
  item_id: string;
  qty: string;
  amount: number;
  baseQty: number;
  entered?: UomPriceEntered;
  /** undefined = otomatis (Program termurah), null = harga normal, string = Program pilihan user. */
  programChoice?: ProgramChoice;
};

function emptyLine(): LineInput {
  return { item_id: "", qty: "", amount: 0, baseQty: 0 };
}

export default function NewGoodsIssuePage() {
  const router = useRouter();
  const [checkingSession, setCheckingSession] = useState(true);
  const { items, itemUnits, remember } = useItemCache();
  const [programs, setPrograms] = useState<Program[]>([]);

  const [customerId, setCustomerId] = useState("");
  const [invoiceDate, setInvoiceDate] = useState("");
  const [description, setDescription] = useState("");
  const [defaultAccounts, setDefaultAccounts] = useState<Record<string, ResolvedAccount>>({});
  const [lines, setLines] = useState<LineInput[]>([emptyLine()]);
  const [manualDiscount, setManualDiscount] = useState("");
  const [extraLines, setExtraLines] = useState<ChargeLineInput[]>([]);
  const [chargeTypes, setChargeTypes] = useState<ChargeCategoryWithAccount[]>([]);
  const [taxSettings, setTaxSettings] = useState<TaxSettings | null>(null);
  const [applyTax, setApplyTax] = useState(false);
  const [formError, setFormError] = useState<string | null>(null);
  const draft = useFormDraft(
    "goods-issues/new",
    { customerId, invoiceDate, description, lines, extraLines, applyTax, manualDiscount },
    (d) => {
      setCustomerId(d.customerId);
      setInvoiceDate(d.invoiceDate);
      setDescription(d.description);
      setLines(d.lines);
      setExtraLines(d.extraLines);
      setApplyTax(d.applyTax);
      setManualDiscount(d.manualDiscount ?? "");
    },
    !checkingSession
  );
  const [submitting, setSubmitting] = useState(false);

  useEffect(() => {
    let active = true;
    supabase.auth.getSession().then(async ({ data: { session } }) => {
      if (!session) {
        router.replace("/login");
        return;
      }
      await Promise.all([
        fetchDefaultAccounts().then(setDefaultAccounts),
        supabase
          .from("charge_categories")
          .select("id, name, account_id, archived_at, accounts(code, name)")
          .eq("module", "ar")
          .order("name")
          .then(({ data }) => setChargeTypes((data ?? []) as unknown as ChargeCategoryWithAccount[])),
        fetchTaxSettings().then(setTaxSettings),
        fetchActivePrograms().then(setPrograms),
      ]);
      if (active) setCheckingSession(false);
    });
    return () => {
      active = false;
    };
  }, [router]);

  function updateLineItem(index: number, itemId: string) {
    setLines((prev) => prev.map((l, i) => (i === index ? { ...emptyLine(), item_id: itemId } : l)));
  }

  function updateLineQty(index: number, itemId: string, change: UomQtyChange | null) {
    setLines((prev) =>
      prev.map((l, i) => {
        if (i !== index) return l;
        if (!change) return { ...l, qty: "", amount: 0, baseQty: 0 };
        return { ...l, qty: String(change.baseQty), amount: change.amount, baseQty: change.baseQty };
      })
    );
  }

  function addLine() {
    setLines((prev) => [...prev, emptyLine()]);
  }

  function removeLine(index: number) {
    setLines((prev) => (prev.length > 1 ? prev.filter((_, i) => i !== index) : prev));
  }

  // Program Harga & Diskon: derived tiap render. Default = Program termurah buat pelanggan; user boleh
  // ganti per baris. amount/baseQty di state = harga normal satuan terpilih.
  const programLines: (ProgramLine | null)[] = lines.map((l) => {
    if (!l.item_id || !(l.baseQty > 0)) return null;
    const unit = itemUnits.find((u) => u.id === l.entered?.unitId);
    return {
      item_id: l.item_id,
      category_id: items.find((it) => it.id === l.item_id)?.category_id ?? null,
      unit_id: unit?.id ?? null,
      factor: unit?.conversion_factor ?? 1,
      baseQty: l.baseQty,
      basePrice: l.amount / l.baseQty,
    };
  });
  const resolvedPrograms = resolveLinePrograms(
    programLines,
    programs,
    customerId || null,
    invoiceDate || todayLocal(),
    lines.map((l) => l.programChoice)
  );
  const linesWithBundle = lines.map((l, i) => {
    const chosen = resolvedPrograms[i].chosen;
    return {
      ...l,
      resolved: resolvedPrograms[i],
      programId: chosen?.program_id ?? null,
      combinedDiscount: chosen ? Math.max(l.amount - chosen.net, 0) : 0,
      sendDiscount: chosen?.discountAmount ?? 0,
    };
  });

  const grossAmount = lines.reduce((sum, l) => sum + l.amount, 0);
  const totalDiscount = linesWithBundle.reduce((sum, l) => sum + l.combinedDiscount, 0);
  const totalAfterProgram = grossAmount - totalDiscount;
  // Diskon manual (0079): nominal per penjualan, di atas Program, dibagi proporsional ke nilai net baris.
  const manualValue = Number(manualDiscount) || 0;
  const manualError = manualDiscountError(manualValue, totalAfterProgram);
  const manualShares = allocateManualDiscount(
    manualError ? 0 : manualValue,
    linesWithBundle.map((l) => Math.max(l.amount - l.combinedDiscount, 0))
  );
  const totalAmount = totalAfterProgram - (manualError ? 0 : manualValue);

  async function handleCreate(e: FormEvent) {
    e.preventDefault();
    setFormError(null);
    if (manualError) {
      setFormError(manualError);
      return;
    }

    const activeLines = linesWithBundle
      .map((l, i) => ({ ...l, manualShare: manualShares[i] }))
      .filter((l) => l.item_id.trim() !== "" && l.qty.trim() !== "");
    const convertedLines = activeLines.map((l) => ({
      item_id: l.item_id,
      qty_issued: Number(l.qty),
      program_id: l.programId ?? undefined,
      // harga tetap Program masuk lewat nilai invoice (credit_lines, sudah net); yang dicatat di baris
      // hanya diskon persen/nominal Program -- harga tetap = diskon 0.
      discount_amount: l.sendDiscount,
      manual_discount_amount: l.manualShare,
    }));

    const creditLines = [
      { account_id: defaultAccounts["ar.revenue"]?.id ?? "", amount: totalAmount },
      ...resolveChargeLines(extraLines, chargeTypes),
    ];

    const parsed = createGoodsIssueSchema.safeParse({
      customer_id: customerId,
      invoice_date: invoiceDate,
      description,
      credit_lines: creditLines,
      receivable_account_id: defaultAccounts["ar.receivable"]?.id ?? "",
      hpp_account_id: defaultAccounts["inventory.hpp"]?.id ?? "",
      finished_good_account_id: defaultAccounts["inventory.finished_good"]?.id ?? "",
      lines: convertedLines,
      apply_tax: applyTax,
    });
    if (!parsed.success) {
      setFormError(parsed.error.issues[0]?.message ?? "Input gak valid");
      return;
    }

    setSubmitting(true);
    const sourceRef = await generateDocumentNumber("ar_invoices").catch((err) => {
      setFormError(err instanceof Error ? err.message : "Gagal generate nomor dokumen");
      return null;
    });
    if (!sourceRef) {
      setSubmitting(false);
      return;
    }
    const { error } = await supabase.rpc("create_goods_issue", {
      p_customer_id: parsed.data.customer_id,
      p_invoice_date: parsed.data.invoice_date,
      p_description: parsed.data.description || null,
      p_source_ref: sourceRef,
      p_credit_lines: parsed.data.credit_lines,
      p_receivable_account_id: parsed.data.receivable_account_id,
      p_lines: parsed.data.lines,
      p_hpp_account_id: parsed.data.hpp_account_id,
      p_finished_good_account_id: parsed.data.finished_good_account_id,
      p_apply_tax: parsed.data.apply_tax,
    });
    setSubmitting(false);
    if (error) {
      setFormError(error.message);
      return;
    }
    draft.clear();
    router.push("/goods-issues");
  }

  if (checkingSession) {
    return <LoadingScreen />;
  }

  return (
    <div className="flex w-full flex-1 flex-col gap-6">
      <BackLink href="/goods-issues" label="Kembali ke Barang Keluar" />
      <DraftNotice draft={draft} />

      <div>
        <h1 className="text-xl font-semibold text-black">Jual Barang Jadi Langsung</h1>
        <p className="text-sm text-slate-500">
          Invoice + Barang Keluar tanpa Sales Order — buat penjualan spontan/tanpa pesanan sebelumnya. Kalau
          barang ini dipesan lewat Sales Order, kirim/penuhi dari halaman detail SO-nya.
        </p>
      </div>

      <form onSubmit={handleCreate} className="grid grid-cols-1 gap-6 lg:grid-cols-3">
        <div className="flex flex-col gap-6 lg:col-span-2">
          <div className="rounded-xl border border-slate-200 bg-white p-6 shadow-sm">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
              <div className="flex flex-col gap-1.5">
                <Label htmlFor="customer">Pelanggan</Label>
                <CounterpartyPicker id="customer" role="customer" value={customerId} onChange={setCustomerId} />
              </div>
              <div className="flex flex-col gap-1.5">
                <Label htmlFor="invoice_date">Tanggal</Label>
                <Input
                  id="invoice_date"
                  type="date"
                  value={invoiceDate}
                  onChange={(e) => setInvoiceDate(e.target.value)}
                />
              </div>
              <div className="flex flex-col gap-1.5 sm:col-span-2">
                <Label htmlFor="description">Deskripsi</Label>
                <Input
                  id="description"
                  placeholder="mis. Jual barang ke Toko Kelontong Sumber Rejeki"
                  value={description}
                  onChange={(e) => setDescription(e.target.value)}
                />
              </div>
              <LockedAccountField htmlFor="receivable_account" resolved={defaultAccounts["ar.receivable"]} />
              <LockedAccountField htmlFor="revenue_account" resolved={defaultAccounts["ar.revenue"]} />
              <LockedAccountField htmlFor="hpp_account" resolved={defaultAccounts["inventory.hpp"]} />
              <LockedAccountField
                htmlFor="finished_good_account"
                resolved={defaultAccounts["inventory.finished_good"]}
              />
            </div>
          </div>

          <div className="rounded-xl border border-slate-200 bg-white p-6 shadow-sm">
            <p className="mb-3 text-sm font-medium text-black">Barang Jadi Keluar</p>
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
                      onChange={(id) => updateLineItem(i, id)}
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
                          onChange={(programChoice) => setLines((prev) => prev.map((l, idx) => (idx === i ? { ...l, programChoice } : l)))}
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

          <div className="rounded-xl border border-slate-200 bg-white p-6 shadow-sm">
            <ChargeLinesEditor
              label="Kategori Pendapatan Tambahan (opsional — mis. jasa antar)"
              lines={extraLines}
              chargeTypes={chargeTypes}
              onChange={setExtraLines}
            />

            {taxSettings?.is_active && (
              <label className="mt-4 flex w-fit items-center gap-2 text-sm text-slate-700">
                <input type="checkbox" checked={applyTax} onChange={(e) => setApplyTax(e.target.checked)} />
                Kena PPN Keluaran ({taxSettings.ppn_rate}%, dihitung otomatis dari subtotal)
              </label>
            )}
          </div>
        </div>

        <div className="flex flex-col gap-4 lg:sticky lg:top-4 lg:col-span-1 lg:self-start">
          <JournalPreviewPanel
            groups={[
              [
                { label: "Akun Piutang Usaha (debit)", resolved: defaultAccounts["ar.receivable"], side: "debit" },
                { label: "Akun Pendapatan (kredit)", resolved: defaultAccounts["ar.revenue"], side: "credit" },
                ...resolveChargeLineLegs(extraLines, chargeTypes, "credit"),
                applyTax && {
                  label: "Akun PPN Keluaran (kredit)",
                  resolved: resolvedPpnKeluaran(taxSettings),
                  side: "credit",
                },
              ],
              [
                { label: "Akun HPP (debit, jurnal kedua)", resolved: defaultAccounts["inventory.hpp"], side: "debit" },
                {
                  label: "Akun Persediaan Barang Jadi (kredit, jurnal kedua)",
                  resolved: defaultAccounts["inventory.finished_good"],
                  side: "credit",
                },
              ],
            ]}
          />

          <div className="rounded-xl border border-slate-200 bg-white p-6 shadow-sm">
            <div className="flex items-center justify-between text-sm text-slate-500">
              <span>Subtotal</span>
              <span className="font-mono">Rp{grossAmount.toLocaleString("id-ID")}</span>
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
                <p className="text-xs text-slate-500">Potongan nego per penjualan, di atas diskon Program.</p>
              )}
            </div>
            {!manualError && manualValue > 0 && (
              <div className="mt-2 flex items-center justify-between text-sm text-emerald-600">
                <span>Diskon Manual</span>
                <span className="font-mono">-Rp{manualValue.toLocaleString("id-ID")}</span>
              </div>
            )}
            <p className="mt-2 text-sm text-slate-500">Jumlah Pendapatan</p>
            <p className="mt-1 font-mono text-2xl text-black">Rp{totalAmount.toLocaleString("id-ID")}</p>
          </div>

          {formError && <FormError>{formError}</FormError>}

          <div className="flex flex-col gap-2">
            <Button type="submit" disabled={submitting}>
              {submitting ? "Menyimpan..." : "Simpan Penjualan"}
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
