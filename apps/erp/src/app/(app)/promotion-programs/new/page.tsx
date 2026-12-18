"use client";

import { useEffect, useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import { useMutation } from "@tanstack/react-query";
import { supabase } from "@/lib/supabase/client";
import { programHeaderSchema } from "@/lib/promotion-programs/schema";
import { fetchCounterpartyName } from "@/lib/pickers/search";
import { CounterpartyPicker } from "@/components/pickers/counterparty-picker";
import { Label } from "@/components/ui/label";
import { Input } from "@/components/ui/input";
import { Select } from "@/components/ui/select";
import { Button } from "@/components/ui/button";
import { FormError } from "@/components/ui/form-message";
import { BackLink } from "@/components/ui/back-link";
import { LoadingScreen } from "@/components/ui/loading-screen";

export default function NewPromotionProgramPage() {
  const router = useRouter();
  const [checkingSession, setCheckingSession] = useState(true);
  const [roles, setRoles] = useState<string[]>([]);
  const [name, setName] = useState("");
  const [audience, setAudience] = useState<"ALL" | "SELECTED">("SELECTED");
  const [startsOn, setStartsOn] = useState("");
  const [endsOn, setEndsOn] = useState("");
  const [customers, setCustomers] = useState<{ id: string; name: string }[]>([]);
  const [pickerValue, setPickerValue] = useState("");
  const [formError, setFormError] = useState<string | null>(null);

  useEffect(() => {
    let active = true;
    supabase.auth.getSession().then(async ({ data: { session } }) => {
      if (!session) {
        router.replace("/login");
        return;
      }
      const { data: roleRows } = await supabase.from("app_user_roles").select("role_name").eq("user_id", session.user.id);
      if (!active) return;
      setRoles(((roleRows ?? []) as { role_name: string }[]).map((r) => r.role_name));
      setCheckingSession(false);
    });
    return () => {
      active = false;
    };
  }, [router]);

  const createMutation = useMutation({
    mutationFn: async (input: { name: string; audience: "ALL" | "SELECTED"; starts_on?: string; ends_on?: string }) => {
      const customerIds = input.audience === "SELECTED" ? customers.map((c) => c.id) : [];
      const { data, error } = await supabase
        .from("promotion_programs")
        .insert({
          name: input.name,
          audience: input.audience,
          starts_on: input.starts_on || null,
          ends_on: input.ends_on || null,
        })
        .select("id")
        .single();
      if (error) throw new Error(error.message);
      const newId = (data as { id: string }).id;
      if (customerIds.length > 0) {
        const { error: custErr } = await supabase
          .from("promotion_program_customers")
          .insert(customerIds.map((cid) => ({ program_id: newId, counterparty_id: cid })));
        if (custErr) throw new Error(`Program tersimpan, tapi pelanggan gagal ditambah: ${custErr.message}`);
      }
      return newId;
    },
    onSuccess: (id) => router.push(`/promotion-programs/${id}`),
    onError: (err) => setFormError(err instanceof Error ? err.message : "Gagal menyimpan Program"),
  });

  async function pickCustomer(id: string) {
    setPickerValue("");
    if (!id || customers.some((c) => c.id === id)) return;
    const label = (await fetchCounterpartyName(id)) ?? id;
    setCustomers((prev) => (prev.some((c) => c.id === id) ? prev : [...prev, { id, name: label }]));
  }

  function handleCreate(e: FormEvent) {
    e.preventDefault();
    setFormError(null);
    const parsed = programHeaderSchema.safeParse({ name, audience, starts_on: startsOn || undefined, ends_on: endsOn || undefined });
    if (!parsed.success) {
      setFormError(parsed.error.issues[0]?.message ?? "Input gak valid");
      return;
    }
    createMutation.mutate(parsed.data);
  }

  if (checkingSession) return <LoadingScreen />;
  const canWrite = roles.includes("admin");

  return (
    <div className="flex w-full flex-1 flex-col gap-6">
      <BackLink href="/promotion-programs" label="Kembali ke Program" />
      <div>
        <h1 className="text-xl font-semibold text-black">Tambah Program</h1>
        <p className="text-sm text-slate-500">
          Isi nama, audiens (pilih pelanggan kalau tertentu), dan masa berlaku. Harga tetap dan diskon diisi di halaman detail
          setelah Program disimpan.
        </p>
      </div>

      {!canWrite && (
        <p className="rounded-lg border border-amber-200 bg-amber-50 px-4 py-2.5 text-sm text-amber-700">
          Cuma role admin yang bisa membuat Program — submit di bawah kemungkinan bakal ketolak RLS.
        </p>
      )}

      <form onSubmit={handleCreate} className="grid grid-cols-1 gap-6 lg:grid-cols-3">
        <div className="flex flex-col gap-6 lg:col-span-2">
          <div className="rounded-xl border border-slate-200 bg-white p-6 shadow-sm">
            <div className="flex flex-col gap-5">
              <div className="flex flex-col gap-1.5">
                <Label htmlFor="name">Nama Program</Label>
                <Input id="name" autoFocus placeholder="mis. Reseller Plastik" value={name} onChange={(e) => setName(e.target.value)} />
              </div>
              <div className="flex flex-col gap-1.5">
                <Label htmlFor="audience">Audiens</Label>
                <Select id="audience" value={audience} onChange={(e) => setAudience(e.target.value as "ALL" | "SELECTED")}>
                  <option value="SELECTED">Pelanggan tertentu (whitelist)</option>
                  <option value="ALL">Semua pelanggan (termasuk pembeli anonim di kasir)</option>
                </Select>
                <p className="text-xs text-slate-400">Audiens tidak bisa diubah setelah Program dibuat — buat Program baru kalau perlu beda.</p>
              </div>
              {audience === "SELECTED" && (
                <div className="flex flex-col gap-1.5">
                  <Label>Pelanggan Peserta ({customers.length})</Label>
                  <CounterpartyPicker role="customer" value={pickerValue} onChange={pickCustomer} />
                  <ul className="flex flex-wrap gap-2">
                    {customers.map((c) => (
                      <li key={c.id} className="flex items-center gap-1.5 rounded-full bg-slate-100 px-3 py-1 text-sm">
                        {c.name}
                        <button
                          type="button"
                          aria-label="Hapus"
                          className="text-slate-400 hover:text-red-600"
                          onClick={() => setCustomers((prev) => prev.filter((x) => x.id !== c.id))}
                        >
                          ✕
                        </button>
                      </li>
                    ))}
                  </ul>
                  <p className="text-xs text-slate-400">Bisa juga ditambah/dikurangi nanti di halaman detail.</p>
                </div>
              )}
              <div className="grid grid-cols-1 gap-5 sm:grid-cols-2">
                <div className="flex flex-col gap-1.5">
                  <Label htmlFor="starts_on">Mulai berlaku</Label>
                  <Input id="starts_on" type="date" value={startsOn} onChange={(e) => setStartsOn(e.target.value)} />
                  <p className="text-xs text-slate-400">Opsional — kosong = langsung berlaku.</p>
                </div>
                <div className="flex flex-col gap-1.5">
                  <Label htmlFor="ends_on">Berakhir</Label>
                  <Input id="ends_on" type="date" value={endsOn} onChange={(e) => setEndsOn(e.target.value)} />
                  <p className="text-xs text-slate-400">Opsional — kosong = tanpa batas akhir.</p>
                </div>
              </div>
            </div>
          </div>
        </div>
        <div className="flex flex-col gap-4 lg:sticky lg:top-4 lg:col-span-1 lg:self-start">
          {formError && <FormError>{formError}</FormError>}
          <div className="flex flex-col gap-2">
            <Button type="submit" disabled={createMutation.isPending}>
              {createMutation.isPending ? "Menyimpan..." : "Simpan Program"}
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
