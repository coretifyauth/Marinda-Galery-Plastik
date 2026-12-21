"use client";

import { Suspense, useEffect, useMemo, useState } from "react";
import { useParams, useRouter, useSearchParams } from "next/navigation";
import Link from "next/link";
import { useMutation, useQuery } from "@tanstack/react-query";
import { supabase } from "@/lib/supabase/client";
import { Label } from "@/components/ui/label";
import { Input } from "@/components/ui/input";
import { Button } from "@/components/ui/button";
import { FormError } from "@/components/ui/form-message";
import { BackLink } from "@/components/ui/back-link";
import { LoadingScreen } from "@/components/ui/loading-screen";
import type { Item } from "@/lib/items/schema";
import { useConfirm } from "@/components/ui/confirm-dialog";
import { fetchDefaultAccounts, type ResolvedAccount } from "@/lib/default-accounts/schema";
import {
  applyUnitCorrection,
  fetchUnitCorrectionCandidates,
  previewUnitCorrection,
  type UnitCorrectionCandidate,
  type UnitCorrectionLineInput,
  type UnitCorrectionPlan,
} from "@/lib/unit-corrections/queries";

const KIND_LABEL: Record<UnitCorrectionCandidate["kind"], string> = {
  goods_in: "Barang Masuk",
  goods_out: "Barang Keluar",
  opname: "Stock Opname",
};

const nf = new Intl.NumberFormat("id-ID", { maximumFractionDigits: 3 });
const rp = new Intl.NumberFormat("id-ID", { style: "currency", currency: "IDR", minimumFractionDigits: 2 });

type Pick = { checked: boolean; newQty: string };

function today(): string {
  return new Date().toISOString().slice(0, 10);
}

export default function NewUnitCorrectionPage() {
  return (
    <Suspense fallback={<LoadingScreen />}>
      <NewUnitCorrectionForm />
    </Suspense>
  );
}

function NewUnitCorrectionForm() {
  const router = useRouter();
  const params = useSearchParams();
  const confirm = useConfirm();
  const { id: itemId } = useParams<{ id: string }>();
  const [item, setItem] = useState<Item | null>(null);
  const [ready, setReady] = useState(false);
  const [isAdmin, setIsAdmin] = useState(false);
  const [defaults, setDefaults] = useState<Record<string, ResolvedAccount>>({});

  // Dibuka dari detail item: otomatis setelah faktor satuan diubah, atau lewat tombol Koreksi Satuan di baris satuan.
  const [oldFactor, setOldFactor] = useState(params.get("old") ?? "");
  const [newFactor, setNewFactor] = useState(params.get("new") ?? "");
  const [reason, setReason] = useState("");
  const [correctionDate, setCorrectionDate] = useState(today());
  const [picks, setPicks] = useState<Record<string, Pick>>({});
  const [plan, setPlan] = useState<UnitCorrectionPlan | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [doneRef, setDoneRef] = useState<string | null>(null);

  useEffect(() => {
    let active = true;
    supabase.auth.getSession().then(async ({ data: { session } }) => {
      if (!session) {
        router.replace("/login");
        return;
      }
      const { data: roleRows } = await supabase.from("app_user_roles").select("role_name").eq("user_id", session.user.id);
      const accounts = await fetchDefaultAccounts();
      const { data: itemRow } = await supabase
        .from("items")
        .select("id, name, item_type, uom, inventory_account_id, category_id, brand_id, archived_at")
        .eq("id", itemId)
        .single();
      if (!active) return;
      setItem((itemRow as Item | null) ?? null);
      setIsAdmin(((roleRows ?? []) as { role_name: string }[]).some((r) => r.role_name === "admin"));
      setDefaults(accounts);
      setReady(true);
    });
    return () => {
      active = false;
    };
  }, [router, itemId]);

  const oldF = Number(oldFactor);
  const newF = Number(newFactor);
  const factorsOk = oldF > 0 && newF > 0 && oldF !== newF;

  const candidates = useQuery({
    queryKey: ["unit_correction_candidates", itemId],
    queryFn: () => fetchUnitCorrectionCandidates(itemId),
    enabled: !!itemId,
  });

  function suggestedQty(c: UnitCorrectionCandidate): string {
    if (!factorsOk) return "";
    return String(Math.round((c.qty / oldF) * newF * 1000) / 1000);
  }

  function togglePick(c: UnitCorrectionCandidate, checked: boolean) {
    setPlan(null);
    setPicks((prev) => ({ ...prev, [c.id]: { checked, newQty: prev[c.id]?.newQty || suggestedQty(c) } }));
  }

  function setPickQty(c: UnitCorrectionCandidate, newQty: string) {
    setPlan(null);
    setPicks((prev) => ({ ...prev, [c.id]: { checked: prev[c.id]?.checked ?? true, newQty } }));
  }

  const selectedLines = useMemo<UnitCorrectionLineInput[]>(() => {
    const out: UnitCorrectionLineInput[] = [];
    for (const c of candidates.data ?? []) {
      const p = picks[c.id];
      if (!p?.checked) continue;
      if (c.kind === "opname") out.push({ stock_opname_line_id: c.id });
      else out.push({ goods_note_line_id: c.id, new_qty: Number(p.newQty || suggestedQty(c)) });
    }
    return out;
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [candidates.data, picks, oldFactor, newFactor]);

  const previewMutation = useMutation({
    mutationFn: () => previewUnitCorrection(itemId, selectedLines),
    onSuccess: (p) => {
      setError(null);
      setPlan(p);
    },
    onError: (e) => {
      setPlan(null);
      setError(e instanceof Error ? e.message : "Gagal membuat pratinjau");
    },
  });

  const applyMutation = useMutation({
    mutationFn: async () => {
      if (!plan || !item) throw new Error("Buat pratinjau dulu");
      const inventoryAccountId = item.inventory_account_id;
      const adjustmentAccountId = defaults["inventory.shortage_expense"]?.id;
      if (!inventoryAccountId || !adjustmentAccountId) throw new Error("Akun Persediaan/penyesuaian belum diset (Pengaturan > Default Akun)");
      return applyUnitCorrection({
        itemId,
        correctionDate,
        oldFactor: oldF,
        newFactor: newF,
        reason,
        lines: selectedLines,
        inventoryAccountId,
        adjustmentAccountId,
        // batas = selisih yang barusan dilihat user di pratinjau (dibulatkan ke atas)
        maxResidual: Math.ceil(Math.abs(plan.residual)) + 1,
      });
    },
    onSuccess: async () => {
      const { data } = await supabase
        .from("unit_corrections")
        .select("source_ref")
        .eq("item_id", itemId)
        .order("created_at", { ascending: false })
        .limit(1)
        .maybeSingle();
      setDoneRef((data as { source_ref: string } | null)?.source_ref ?? "selesai");
    },
    onError: (e) => setError(e instanceof Error ? e.message : "Gagal menerapkan koreksi"),
  });

  async function handleApply() {
    if (!plan) return;
    setError(null);
    const ok = await confirm({
      title: "Terapkan Koreksi Satuan?",
      message:
        `Stok ${plan.item_name} jadi ${nf.format(plan.after.qty)} dengan nilai ${rp.format(plan.after.value)}. ` +
        `Selisih ${rp.format(plan.residual)} dijurnal ke akun penyesuaian. Koreksi ini tidak bisa diedit atau dihapus.`,
      confirmLabel: "Terapkan",
      danger: true,
    });
    if (ok) applyMutation.mutate();
  }

  if (!ready) return <LoadingScreen />;
  if (!item) return <p className="p-6 text-sm text-red-600">Item tidak ditemukan.</p>;

  if (doneRef) {
    return (
      <div className="flex w-full flex-1 flex-col gap-4">
        <BackLink href={`/items/${itemId}`} label="Kembali ke detail item" />
        <div className="rounded-xl border border-emerald-200 bg-emerald-50 p-6 text-sm text-emerald-800">
          Koreksi satuan tersimpan: <span className="font-mono font-semibold">{doneRef}</span>. Stok dan harga rata-rata
          item sudah diperbarui, jurnal koreksi tercatat bertanggal {correctionDate}.
        </div>
        <Link href={`/items/${itemId}`} className="text-sm text-blue-600 hover:underline">
          Lihat kartu stok item
        </Link>
      </div>
    );
  }

  const canPreview = !!itemId && factorsOk && selectedLines.length > 0 && reason.trim() !== "";

  return (
    <div className="flex w-full flex-1 flex-col gap-6">
      <BackLink href={`/items/${itemId}`} label="Kembali ke detail item" />
      <div>
        <h1 className="text-xl font-semibold text-black">Koreksi Satuan</h1>
        <p className="text-sm text-slate-500">
          Dipakai kalau faktor konversi satuan (mis. 1 dos = 10.000 bungkus, seharusnya 20) salah saat transaksi dibuat. Pilih
          dokumen yang qty-nya ikut salah; sistem menghitung ulang kartu stok, HPP, dan harga rata-rata. Dokumen lama tidak
          diubah — koreksi dicatat sebagai dokumen baru bertanggal koreksi.
        </p>
      </div>

      {params.get("old") && params.get("new") && (
        <p className="rounded-lg border border-blue-200 bg-blue-50 px-4 py-2.5 text-sm text-blue-800">
          Faktor satuan baru disimpan ({params.get("old")} → {params.get("new")}). Qty dokumen lama tidak ikut berubah. Pilih
          dokumen yang diketik dengan faktor lama di bawah, atau{" "}
          <Link href={`/items/${itemId}`} className="font-medium underline">
            lewati dulu
          </Link>{" "}
          (koreksi bisa dibuka lagi dari tombol Koreksi Satuan di baris satuan).
        </p>
      )}

      {!isAdmin && (
        <p className="rounded-lg border border-amber-200 bg-amber-50 px-4 py-2.5 text-sm text-amber-700">
          Hanya admin yang bisa menerapkan koreksi ini. Kamu masih bisa melihat pratinjau.
        </p>
      )}

      <div className="rounded-xl border border-slate-200 bg-white p-6 shadow-sm">
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
          <div className="flex flex-col gap-1.5 lg:col-span-2">
            <Label>Item</Label>
            <p className="rounded-lg bg-slate-50 px-3 py-2 text-sm font-medium text-black">{item?.name}</p>
          </div>
          <div className="flex flex-col gap-1.5">
            <Label htmlFor="old_factor">Faktor lama (satuan dasar per satuan besar)</Label>
            <Input id="old_factor" inputMode="decimal" value={oldFactor} onChange={(e) => { setOldFactor(e.target.value); setPlan(null); }} />
          </div>
          <div className="flex flex-col gap-1.5">
            <Label htmlFor="new_factor">Faktor baru</Label>
            <Input id="new_factor" inputMode="decimal" value={newFactor} onChange={(e) => { setNewFactor(e.target.value); setPlan(null); }} />
          </div>
          <div className="flex flex-col gap-1.5 sm:col-span-2">
            <Label htmlFor="reason">Alasan koreksi</Label>
            <Input id="reason" value={reason} onChange={(e) => setReason(e.target.value)} placeholder="Faktor dos salah input 10.000, seharusnya 20" />
          </div>
          <div className="flex flex-col gap-1.5">
            <Label htmlFor="correction_date">Tanggal koreksi (jurnal)</Label>
            <Input id="correction_date" type="date" value={correctionDate} max={today()} onChange={(e) => setCorrectionDate(e.target.value)} />
          </div>
        </div>
        {item && <p className="mt-3 text-xs text-slate-500">Satuan dasar item: {item.uom}. Semua qty di bawah dalam satuan dasar.</p>}
      </div>

      {itemId && (
        <div className="rounded-xl border border-slate-200 bg-white p-6 shadow-sm">
          <h2 className="mb-1 text-base font-semibold text-black">Pilih dokumen yang salah</h2>
          <p className="mb-3 text-sm text-slate-500">
            Centang dokumen yang qty-nya diketik dengan faktor lama. Qty baru terisi otomatis (qty lama ÷ faktor lama × faktor
            baru) dan bisa diubah. Stock opname yang dicentang akan dibalik.
          </p>
          <p className="mb-3 rounded-lg border border-slate-200 bg-slate-50 px-3 py-2 text-sm text-slate-600">
            Dokumen berlabel <b>dibatalkan</b> (barang masuk dibatalkan atau dikoreksi ulang, penjualan di-void) tidak ikut hitungan
            stok dan harga rata-rata, jadi tidak perlu dan tidak bisa dicentang. Centang hanya dokumen yang masih berlaku dan qty-nya
            diketik dengan faktor lama.
          </p>
          <div className="mb-3 flex flex-wrap gap-2">
            <Button
              type="button"
              variant="secondary"
              disabled={!factorsOk}
              onClick={() => {
                setPlan(null);
                setPicks((prev) => {
                  const next = { ...prev };
                  for (const c of candidates.data ?? []) {
                    if (!c.alreadyCorrected && !c.cancelled) next[c.id] = { checked: true, newQty: prev[c.id]?.newQty || suggestedQty(c) };
                  }
                  return next;
                });
              }}
            >
              Centang semua dokumen
            </Button>
            <Button type="button" variant="secondary" onClick={() => { setPlan(null); setPicks({}); }}>
              Kosongkan centang
            </Button>
            <span className="self-center text-xs text-slate-500">Lepas centang dokumen yang qty-nya sudah benar.</span>
          </div>
          {candidates.isLoading ? (
            <p className="text-sm text-slate-400">Memuat dokumen...</p>
          ) : candidates.error ? (
            <FormError>{(candidates.error as Error).message}</FormError>
          ) : (
            <div className="overflow-x-auto">
              <table className="w-full text-sm">
                <thead>
                  <tr className="text-left text-slate-500">
                    <th className="w-10 py-1" />
                    <th className="py-1">Tanggal</th>
                    <th className="py-1">Jenis</th>
                    <th className="py-1">Referensi</th>
                    <th className="py-1 text-right">Qty tersimpan</th>
                    <th className="py-1 text-right">Qty baru</th>
                  </tr>
                </thead>
                <tbody>
                  {(candidates.data ?? []).map((c) => {
                    const p = picks[c.id];
                    return (
                      <tr key={c.id} className={`border-t border-slate-100 ${c.alreadyCorrected || c.cancelled ? "opacity-40" : ""}`}>
                        <td className="py-1.5">
                          <input
                            type="checkbox"
                            disabled={c.alreadyCorrected || c.cancelled || !factorsOk}
                            checked={!!p?.checked}
                            onChange={(e) => togglePick(c, e.target.checked)}
                            aria-label={`Pilih ${c.ref}`}
                          />
                        </td>
                        <td className="py-1.5 font-mono text-xs">{c.date}</td>
                        <td className="py-1.5">
                          {KIND_LABEL[c.kind]}
                          {c.cancelled && (
                            <span className="ml-1.5 rounded bg-slate-200 px-1.5 py-0.5 text-xs text-slate-600">dibatalkan · tidak ikut hitungan</span>
                          )}
                          {c.alreadyCorrected && " (sudah dikoreksi)"}
                        </td>
                        <td className="py-1.5 font-mono text-xs">{c.ref}</td>
                        <td className="py-1.5 text-right font-mono">{nf.format(c.qty)}</td>
                        <td className="py-1.5 text-right">
                          {c.kind === "opname" ? (
                            <span className="text-xs text-slate-400">dibalik</span>
                          ) : (
                            <Input
                              className="ml-auto w-28 text-right font-mono"
                              inputMode="decimal"
                              disabled={!p?.checked}
                              value={p?.newQty ?? ""}
                              onChange={(e) => setPickQty(c, e.target.value)}
                            />
                          )}
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
              {(candidates.data ?? []).length === 0 && <p className="py-3 text-sm text-slate-400">Item ini belum punya dokumen stok.</p>}
            </div>
          )}
          {!factorsOk && itemId && <p className="mt-2 text-xs text-amber-600">Isi faktor lama dan baru (harus berbeda) dulu supaya dokumen bisa dicentang.</p>}
        </div>
      )}

      {error && <FormError>{error}</FormError>}

      <div className="flex gap-2">
        <Button type="button" variant="secondary" disabled={!canPreview || previewMutation.isPending} onClick={() => previewMutation.mutate()}>
          {previewMutation.isPending ? "Menghitung..." : "Buat Pratinjau"}
        </Button>
      </div>

      {plan && (
        <div className="flex flex-col gap-4 rounded-xl border border-slate-200 bg-white p-6 shadow-sm">
          <h2 className="text-base font-semibold text-black">Pratinjau hasil koreksi — {plan.item_name}</h2>

          {plan.warnings.length > 0 && (
            <ul className="rounded-lg border border-amber-200 bg-amber-50 px-4 py-2.5 text-sm text-amber-800">
              {plan.warnings.map((w) => (
                <li key={w}>{w}</li>
              ))}
            </ul>
          )}

          <div className="grid grid-cols-1 gap-3 text-sm sm:grid-cols-2">
            <div className="rounded-lg bg-slate-50 p-3">
              <div className="text-xs text-slate-500">Sekarang</div>
              <div className="font-mono">Stok {nf.format(plan.before.qty)} · Rata-rata {rp.format(plan.before.avg_cost)}</div>
              <div className="font-mono">Nilai {rp.format(plan.before.value)}</div>
            </div>
            <div className="rounded-lg bg-emerald-50 p-3">
              <div className="text-xs text-emerald-700">Sesudah koreksi</div>
              <div className="font-mono">Stok {nf.format(plan.after.qty)} · Rata-rata {rp.format(plan.after.avg_cost)}</div>
              <div className="font-mono">Nilai {rp.format(plan.after.value)}</div>
            </div>
          </div>

          <div>
            <h3 className="mb-1 text-sm font-semibold text-black">Dokumen yang dikoreksi</h3>
            <table className="w-full text-sm">
              <thead>
                <tr className="text-left text-slate-500">
                  <th className="py-1">Dokumen</th>
                  <th className="py-1 text-right">Qty lama → baru</th>
                  <th className="py-1 text-right">HPP tercatat → hasil hitung</th>
                  <th className="py-1 text-right">Efek ke Persediaan</th>
                </tr>
              </thead>
              <tbody>
                {plan.lines.map((l) => (
                  <tr key={l.source_ref + l.kind + l.old_qty} className="border-t border-slate-100">
                    <td className="py-1.5">
                      <span className="font-mono text-xs">{l.source_ref}</span>{" "}
                      <span className="text-slate-500">({KIND_LABEL[l.kind]})</span>
                    </td>
                    <td className="py-1.5 text-right font-mono">
                      {nf.format(l.old_qty)} → {nf.format(l.new_qty)}
                    </td>
                    <td className="py-1.5 text-right font-mono">
                      {l.kind === "goods_out"
                        ? l.voided
                          ? "dibatalkan (tidak dijurnal)"
                          : `${rp.format(l.hpp_booked ?? 0)} → ${rp.format(l.hpp_new ?? 0)}`
                        : "-"}
                    </td>
                    <td className="py-1.5 text-right font-mono">{rp.format(l.persediaan_effect)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
            <p
              className={`mt-2 rounded-lg px-3 py-2 text-sm ${
                Math.abs(plan.residual) >= 0.01 ? "border border-amber-200 bg-amber-50 text-amber-800" : "bg-slate-50 text-slate-600"
              }`}
            >
              Selisih yang dijurnal ke akun penyesuaian ({defaults["inventory.shortage_expense"]?.name ?? "Selisih Persediaan"}):{" "}
              <span className="font-mono font-semibold">{rp.format(plan.residual)}</span>. Angka ini idealnya kecil (pembulatan). Kalau
              besar, kemungkinan ada dokumen salah yang belum dicentang.
            </p>
          </div>

          <div>
            <h3 className="mb-1 text-sm font-semibold text-black">Kartu stok hasil hitung ulang</h3>
            <div className="max-h-72 overflow-auto">
              <table className="w-full text-sm">
                <thead className="sticky top-0 bg-white">
                  <tr className="text-left text-slate-500">
                    <th className="py-1">Tanggal</th>
                    <th className="py-1">Sumber</th>
                    <th className="py-1">Ref</th>
                    <th className="py-1 text-right">Qty lama → baru</th>
                    <th className="py-1 text-right">Saldo</th>
                    <th className="py-1 text-right">Rata-rata</th>
                  </tr>
                </thead>
                <tbody>
                  {plan.rows.map((r) => (
                    <tr key={r.r_seq} className={`border-t border-slate-100 ${r.r_negative ? "bg-red-50 text-red-700" : ""}`}>
                      <td className="py-1 font-mono text-xs">{r.r_date}</td>
                      <td className="py-1">{r.r_label}</td>
                      <td className="py-1 font-mono text-xs">{r.r_ref}</td>
                      <td className="py-1 text-right font-mono">
                        {r.r_old_qty === r.r_new_qty ? nf.format(r.r_old_qty) : `${nf.format(r.r_old_qty)} → ${nf.format(r.r_new_qty)}`}
                      </td>
                      <td className="py-1 text-right font-mono">{nf.format(r.r_run_qty)}</td>
                      <td className="py-1 text-right font-mono">{rp.format(r.r_run_avg)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </div>

          <div className="flex gap-2">
            <Button type="button" variant="danger" disabled={!plan.can_apply || !isAdmin || applyMutation.isPending} onClick={handleApply}>
              {applyMutation.isPending ? "Menerapkan..." : "Terapkan Koreksi"}
            </Button>
            {!plan.can_apply && <span className="self-center text-sm text-red-600">Koreksi belum bisa diterapkan — lihat peringatan di atas.</span>}
          </div>
        </div>
      )}
    </div>
  );
}
