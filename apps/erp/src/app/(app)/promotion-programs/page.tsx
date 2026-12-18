"use client";

import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { useQuery } from "@tanstack/react-query";
import { supabase } from "@/lib/supabase/client";
import type { ProgramListRow } from "@/lib/promotion-programs/schema";
import { Button } from "@/components/ui/button";
import { FormError } from "@/components/ui/form-message";
import { LoadingScreen, InlineSpinner } from "@/components/ui/loading-screen";
import { todayLocal } from "@/lib/dates";

function statusOf(p: ProgramListRow, today: string): { label: string; className: string } {
  if (p.archived_at) return { label: "Diarsipkan", className: "bg-slate-100 text-slate-600" };
  if (p.starts_on && p.starts_on > today) return { label: "Belum mulai", className: "bg-amber-50 text-amber-700" };
  if (p.ends_on && p.ends_on < today) return { label: "Berakhir", className: "bg-slate-100 text-slate-600" };
  return { label: "Aktif", className: "bg-emerald-50 text-emerald-700" };
}

export default function PromotionProgramsPage() {
  const router = useRouter();
  const [checkingSession, setCheckingSession] = useState(true);
  const [roles, setRoles] = useState<string[]>([]);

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

  const query = useQuery({
    queryKey: ["promotion-programs"],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("promotion_programs")
        .select(
          "id, name, audience, starts_on, ends_on, archived_at, created_at, promotion_program_customers(count), promotion_program_prices(count), promotion_program_discounts(count)"
        )
        .order("created_at", { ascending: false });
      if (error) throw new Error(error.message);
      return (data ?? []) as unknown as ProgramListRow[];
    },
    enabled: !checkingSession,
    staleTime: 15_000,
  });

  if (checkingSession) return <LoadingScreen />;

  const canWrite = roles.includes("admin");
  const today = todayLocal();
  const rows = query.data ?? [];

  return (
    <div className="flex w-full flex-1 flex-col gap-6">
      <div>
        <h1 className="text-xl font-semibold text-black">Program Harga & Diskon</h1>
        <p className="text-sm text-slate-500">
          Harga khusus dan diskon per pelanggan. Tiap Program punya audiens (semua pelanggan atau pelanggan tertentu),
          daftar harga tetap per satuan jual, dan diskon per barang/kategori. Di transaksi, sistem memilihkan Program
          termurah untuk pelanggan; staf boleh menggantinya per baris.
        </p>
      </div>

      {query.error && <FormError>{(query.error as Error).message}</FormError>}

      <div className="overflow-x-auto rounded-xl border border-slate-200 bg-white shadow-sm">
        <div className="flex items-center justify-between border-b border-slate-100 px-4 py-2">
          <div className="flex items-center gap-2">
            <span className="text-sm font-medium text-black">Program</span>
            <span className="rounded-full bg-slate-100 px-1.5 py-0.5 text-xs text-slate-500">{rows.length}</span>
          </div>
          <div className="flex items-center gap-1.5">
            <Button variant="toolbar" onClick={() => query.refetch()}>
              Muat Ulang
            </Button>
            {canWrite && (
              <Button variant="toolbar-primary" onClick={() => router.push("/promotion-programs/new")}>
                + Tambah
              </Button>
            )}
          </div>
        </div>
        <table className="w-full text-left text-sm">
          <thead>
            <tr className="border-b border-slate-200 bg-slate-50 text-xs font-medium uppercase text-slate-500">
              <th className="px-4 py-2">Nama</th>
              <th className="px-4 py-2">Audiens</th>
              <th className="px-4 py-2">Masa Berlaku</th>
              <th className="px-4 py-2 text-right">Harga Tetap</th>
              <th className="px-4 py-2 text-right">Diskon</th>
              <th className="px-4 py-2">Status</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((p) => {
              const st = statusOf(p, today);
              return (
                <tr
                  key={p.id}
                  className="cursor-pointer border-b border-slate-100 hover:bg-slate-50"
                  onClick={() => router.push(`/promotion-programs/${p.id}`)}
                >
                  <td className="px-4 py-2 font-medium text-black">{p.name}</td>
                  <td className="px-4 py-2">
                    {p.audience === "ALL" ? "Semua pelanggan" : `Pelanggan tertentu (${p.promotion_program_customers[0]?.count ?? 0})`}
                  </td>
                  <td className="px-4 py-2 text-slate-600">
                    {p.starts_on || p.ends_on ? `${p.starts_on ?? "…"} s/d ${p.ends_on ?? "…"}` : "Tanpa batas"}
                  </td>
                  <td className="px-4 py-2 text-right font-mono">{p.promotion_program_prices[0]?.count ?? 0}</td>
                  <td className="px-4 py-2 text-right font-mono">{p.promotion_program_discounts[0]?.count ?? 0}</td>
                  <td className="px-4 py-2">
                    <span className={`rounded-full px-2 py-0.5 text-xs ${st.className}`}>{st.label}</span>
                  </td>
                </tr>
              );
            })}
            {rows.length === 0 && (
              <tr>
                <td colSpan={6} className="px-4 py-6 text-center text-slate-400">
                  {query.isLoading ? <InlineSpinner /> : "Belum ada Program."}
                </td>
              </tr>
            )}
          </tbody>
        </table>
      </div>
    </div>
  );
}
