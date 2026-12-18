"use client";

import { Fragment, useEffect, useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import {
  keepPreviousData,
  useMutation,
  useQuery,
  useQueryClient,
} from "@tanstack/react-query";
import { supabase } from "@/lib/supabase/client";
import {
  programDiscountSchema,
  programHeaderSchema,
  programPriceSchema,
} from "@/lib/promotion-programs/schema";
import {
  PROGRAM_DEFAULT_PAGE_SIZE,
  PROGRAM_PAGE_SIZE_OPTIONS,
  fetchProgramCustomers,
  fetchProgramDiscounts,
  fetchProgramPriceItems,
} from "@/lib/promotion-programs/queries";
import { useDebouncedValue } from "@/lib/hooks/use-debounced-value";
import { Pagination } from "@/components/ui/pagination";
import type { ItemUnit } from "@/lib/item-units/schema";
import type { ItemWithUnits } from "@/lib/pickers/search";
import { Label } from "@/components/ui/label";
import { Input } from "@/components/ui/input";
import { Select } from "@/components/ui/select";
import { Button } from "@/components/ui/button";
import { FormError } from "@/components/ui/form-message";
import { BackLink } from "@/components/ui/back-link";
import { Modal } from "@/components/ui/modal";
import { DetailRows } from "@/components/ui/detail-rows";
import { Tabs, type TabDef } from "@/components/ui/tabs";
import { formatCreatedBy } from "@/lib/created-by";
import { LoadingScreen } from "@/components/ui/loading-screen";
import { ItemPicker } from "@/components/pickers/item-picker";
import { CounterpartyPicker } from "@/components/pickers/counterparty-picker";

type Header = {
  id: string;
  name: string;
  audience: "ALL" | "SELECTED";
  starts_on: string | null;
  ends_on: string | null;
  archived_at: string | null;
  created_by: string | null;
  created_at: string;
};
const rp = (n: number) => `Rp${n.toLocaleString("id-ID")}`;

export function PromotionProgramDetailView({ id }: { id: string }) {
  const router = useRouter();
  const qc = useQueryClient();
  const [checkingSession, setCheckingSession] = useState(true);
  const [roles, setRoles] = useState<string[]>([]);
  const [error, setError] = useState<string | null>(null);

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
      setRoles(
        ((roleRows ?? []) as { role_name: string }[]).map((r) => r.role_name),
      );
      setCheckingSession(false);
    });
    return () => {
      active = false;
    };
  }, [router]);

  const key = ["promotion-program", id];
  const headerQ = useQuery({
    queryKey: [...key, "header"],
    enabled: !checkingSession,
    queryFn: async () => {
      const { data, error } = await supabase
        .from("promotion_programs")
        .select(
          "id, name, audience, starts_on, ends_on, archived_at, created_by, created_at",
        )
        .eq("id", id)
        .single();
      if (error) throw new Error(error.message);
      return data as Header;
    },
  });
  const [tab, setTab] = useState<string | null>(null);
  const [pageSize, setPageSize] = useState<number>(PROGRAM_DEFAULT_PAGE_SIZE);
  const [custSearch, setCustSearch] = useState("");
  const [custPage, setCustPage] = useState(0);
  const [priceSearch, setPriceSearch] = useState("");
  const [pricePage, setPricePage] = useState(0);
  const [discPage, setDiscPage] = useState(0);
  const custTerm = useDebouncedValue(custSearch);
  const priceTerm = useDebouncedValue(priceSearch);

  // Jumlah TANPA filter pencarian -- buat badge tab & ringkasan (total di query daftar ikut filter).
  const countsQ = useQuery({
    queryKey: [...key, "counts"],
    enabled: !checkingSession,
    queryFn: async () => {
      const [c, p, d] = await Promise.all([
        fetchProgramCustomers(id, "", 0, 1),
        fetchProgramPriceItems(id, "", 0, 1),
        fetchProgramDiscounts(id, 0, 1),
      ]);
      return { customers: c.total, prices: p.total, discounts: d.total };
    },
  });
  const customersQ = useQuery({
    queryKey: [...key, "customers", custTerm, custPage, pageSize],
    enabled: !checkingSession,
    queryFn: () => fetchProgramCustomers(id, custTerm, custPage, pageSize),
    placeholderData: keepPreviousData,
  });
  const pricesQ = useQuery({
    queryKey: [...key, "prices", priceTerm, pricePage, pageSize],
    enabled: !checkingSession,
    queryFn: () => fetchProgramPriceItems(id, priceTerm, pricePage, pageSize),
    placeholderData: keepPreviousData,
  });
  const discountsQ = useQuery({
    queryKey: [...key, "discounts", discPage, pageSize],
    enabled: !checkingSession,
    queryFn: () => fetchProgramDiscounts(id, discPage, pageSize),
    placeholderData: keepPreviousData,
  });
  const categoriesQ = useQuery({
    queryKey: ["item-categories-active"],
    enabled: !checkingSession,
    queryFn: async () => {
      const { data, error } = await supabase
        .from("item_categories")
        .select("id, name")
        .is("archived_at", null)
        .order("name");
      if (error) throw new Error(error.message);
      return (data ?? []) as { id: string; name: string }[];
    },
  });

  const refresh = () => qc.invalidateQueries({ queryKey: key });
  const run = useMutation({
    mutationFn: async (
      fn: () => PromiseLike<{ error: { message: string } | null }>,
    ) => {
      const { error } = await fn();
      if (error) throw new Error(error.message);
    },
    onSuccess: () => {
      setError(null);
      refresh();
    },
    onError: (err) =>
      setError(err instanceof Error ? err.message : "Gagal menyimpan"),
  });

  // --- header edit
  const [editName, setEditName] = useState<string | null>(null);
  const [editStarts, setEditStarts] = useState<string | null>(null);
  const [editEnds, setEditEnds] = useState<string | null>(null);

  const [modal, setModal] = useState<
    null | "customer" | "price" | "discount" | "header"
  >(null);

  // --- tambah pelanggan
  const [newCustomerId, setNewCustomerId] = useState("");

  // --- tambah harga tetap
  const [priceItemId, setPriceItemId] = useState("");
  const [priceUnits, setPriceUnits] = useState<ItemUnit[]>([]);
  const [priceValues, setPriceValues] = useState<Record<string, string>>({}); // item_unit_id -> harga

  // --- tambah diskon
  const [discTarget, setDiscTarget] = useState<"ITEM" | "CATEGORY">("ITEM");
  const [discItemId, setDiscItemId] = useState("");
  const [discUnits, setDiscUnits] = useState<ItemUnit[]>([]);
  const [discCategoryId, setDiscCategoryId] = useState("");
  const [discType, setDiscType] = useState<"PERCENT" | "NOMINAL">("PERCENT");
  const [discValue, setDiscValue] = useState("");
  const [discMinQty, setDiscMinQty] = useState("");
  const [discMinUnitId, setDiscMinUnitId] = useState("");

  if (checkingSession || headerQ.isLoading) return <LoadingScreen />;
  const header = headerQ.data;
  if (!header)
    return (
      <FormError>
        {(headerQ.error as Error | null)?.message ?? "Program gak ditemukan."}
      </FormError>
    );

  const canWrite = roles.includes("admin");
  const customers = customersQ.data?.rows ?? [];
  const customersTotal = customersQ.data?.total ?? 0;
  const priceItems = pricesQ.data?.rows ?? [];
  const pricesTotal = pricesQ.data?.total ?? 0;
  const discounts = discountsQ.data?.rows ?? [];
  const discountsTotal = discountsQ.data?.total ?? 0;
  // Setelah hapus, halaman bisa jadi kosong (mis. hapus item terakhir di hal. 3) -> mundur ke halaman terakhir.
  const clamp = (set: (fn: (p: number) => number) => void, total: number) =>
    set((p) => Math.max(0, Math.min(p, Math.ceil((total - 1) / pageSize) - 1)));

  function saveHeader(e: FormEvent) {
    e.preventDefault();
    const parsed = programHeaderSchema.safeParse({
      name: editName ?? header!.name,
      audience: header!.audience,
      starts_on: (editStarts ?? header!.starts_on ?? "") || undefined,
      ends_on: (editEnds ?? header!.ends_on ?? "") || undefined,
    });
    if (!parsed.success) {
      setError(parsed.error.issues[0]?.message ?? "Input gak valid");
      return;
    }
    run.mutate(
      () =>
        supabase
          .from("promotion_programs")
          .update({
            name: parsed.data.name,
            starts_on: parsed.data.starts_on || null,
            ends_on: parsed.data.ends_on || null,
          })
          .eq("id", id),
      {
        onSuccess: () => {
          setEditName(null);
          setEditStarts(null);
          setEditEnds(null);
          setModal(null);
        },
      },
    );
  }

  function addCustomer() {
    if (!newCustomerId) return;
    run.mutate(
      () =>
        supabase
          .from("promotion_program_customers")
          .insert({ program_id: id, counterparty_id: newCustomerId }),
      {
        onSuccess: () => {
          setNewCustomerId("");
          setModal(null);
        },
      },
    );
  }

  function addPrice(e: FormEvent) {
    e.preventDefault();
    if (priceUnits.length === 0) {
      setError("Pilih barang dulu");
      return;
    }
    const rows: { item_unit_id: string; price: number }[] = [];
    for (const u of priceUnits) {
      const raw = priceValues[u.id];
      if (raw == null || raw.trim() === "") {
        setError(
          `Harga satuan ${u.unit_label} belum diisi -- semua satuan barang harus diberi harga`,
        );
        return;
      }
      const parsed = programPriceSchema.safeParse({
        item_unit_id: u.id,
        price: raw,
      });
      if (!parsed.success) {
        setError(
          `${u.unit_label}: ${parsed.error.issues[0]?.message ?? "Input gak valid"}`,
        );
        return;
      }
      rows.push(parsed.data);
    }
    run.mutate(
      () =>
        supabase
          .from("promotion_program_prices")
          .insert(rows.map((r) => ({ program_id: id, ...r }))),
      {
        onSuccess: () => {
          setPriceItemId("");
          setPriceUnits([]);
          setPriceValues({});
          setModal(null);
        },
      },
    );
  }

  function addDiscount(e: FormEvent) {
    e.preventDefault();
    const parsed = programDiscountSchema.safeParse({
      item_id: discTarget === "ITEM" ? discItemId || null : null,
      category_id: discTarget === "CATEGORY" ? discCategoryId || null : null,
      discount_type: discType,
      discount_value: discValue,
      min_qty: discTarget === "ITEM" && discMinQty ? discMinQty : null,
      min_qty_unit_id:
        discTarget === "ITEM" && discMinQty ? discMinUnitId || null : null,
    });
    if (!parsed.success) {
      setError(parsed.error.issues[0]?.message ?? "Input gak valid");
      return;
    }
    run.mutate(
      () =>
        supabase
          .from("promotion_program_discounts")
          .insert({ program_id: id, ...parsed.data }),
      {
        onSuccess: () => {
          setDiscItemId("");
          setDiscUnits([]);
          setDiscCategoryId("");
          setDiscValue("");
          setDiscMinQty("");
          setDiscMinUnitId("");
          setModal(null);
        },
      },
    );
  }

  const today = new Date().toISOString().slice(0, 10);
  const statusLabel = header.archived_at
    ? "Diarsipkan"
    : header.starts_on && header.starts_on > today
      ? "Belum mulai"
      : header.ends_on && header.ends_on < today
        ? "Kedaluwarsa"
        : "Aktif";
  const counts = countsQ.data;
  const detailGroups = [
    {
      title: "Informasi Program",
      rows: [
        { label: "Nama", value: header.name },
        {
          label: "Audiens",
          value:
            header.audience === "ALL"
              ? "Semua pelanggan (termasuk pembeli anonim di kasir)"
              : "Pelanggan tertentu (whitelist)",
        },
        {
          label: "Masa Berlaku",
          value:
            header.starts_on || header.ends_on
              ? `${header.starts_on ?? "…"} s/d ${header.ends_on ?? "…"}`
              : "Tanpa batas waktu",
        },
        { label: "Status", value: statusLabel },
        {
          label: "Dibuat oleh",
          value: header.created_at
            ? formatCreatedBy(header.created_by ?? null, header.created_at)
            : "-",
        },
      ],
    },
    {
      title: "Ringkasan",
      rows: [
        {
          label: "Pelanggan Peserta",
          value:
            header.audience === "ALL"
              ? "Semua pelanggan"
              : (counts?.customers ?? "…"),
        },
        { label: "Barang di Daftar Harga", value: counts?.prices ?? "…" },
        { label: "Aturan Diskon", value: counts?.discounts ?? "…" },
      ],
    },
  ];
  const tabs: TabDef[] = [
    ...(header.audience === "SELECTED"
      ? [{ key: "customers", label: "Pelanggan", badge: counts?.customers }]
      : []),
    { key: "prices", label: "Daftar Harga", badge: counts?.prices },
    { key: "discounts", label: "Diskon", badge: counts?.discounts },
  ];
  const activeTab =
    tab ?? (header.audience === "SELECTED" ? "customers" : "prices");
  const changePageSize = (n: number) => {
    setPageSize(n);
    setCustPage(0);
    setPricePage(0);
    setDiscPage(0);
  };
  function openModal(m: "customer" | "price" | "discount" | "header") {
    setError(null);
    if (m === "header") {
      setEditName(null);
      setEditStarts(null);
      setEditEnds(null);
    }
    setModal(m);
  }

  return (
    <div className="flex w-full flex-1 flex-col gap-6">
      <BackLink href="/promotion-programs" label="Kembali ke Program" />
      <div className="flex items-center justify-between">
        <h1 className="text-xl font-semibold text-black">Detail Program</h1>
        {canWrite && (
          <div className="flex gap-2">
            <Button variant="toolbar" onClick={() => openModal("header")}>
              Ubah
            </Button>
            <Button
              variant="toolbar"
              disabled={run.isPending}
              onClick={() =>
                run.mutate(() =>
                  supabase
                    .from("promotion_programs")
                    .update({
                      archived_at: header.archived_at
                        ? null
                        : new Date().toISOString(),
                    })
                    .eq("id", id),
                )
              }
            >
              {header.archived_at ? "Aktifkan" : "Arsipkan"}
            </Button>
          </div>
        )}
      </div>

      {!canWrite && (
        <p className="rounded-lg border border-amber-200 bg-amber-50 px-4 py-2.5 text-sm text-amber-700">
          Cuma role admin yang bisa mengubah Program. Kamu bisa melihat isinya.
        </p>
      )}
      {error && modal === null && <FormError>{error}</FormError>}

      <DetailRows groups={detailGroups} />

      <Tabs tabs={tabs} active={activeTab} onChange={setTab} />

      <p className="-mt-3 text-xs text-slate-400">
        {activeTab === "prices" &&
          "Harga tetap per satuan jual. Satu barang yang didaftarkan wajib diberi harga untuk SEMUA satuan jualnya; barang yang tidak terdaftar memakai harga normal. Barang yang sama boleh juga punya diskon di Program ini — dihitung dari harga tetap."}
        {activeTab === "discounts" &&
          "Diskon persen atau nominal per barang atau kategori. Syarat minimal qty (opsional, hanya per barang) membuat diskon bertingkat: berlaku satu tingkat tertinggi yang terpenuhi, ke seluruh qty baris."}
        {activeTab === "customers" &&
          "Hanya pelanggan di daftar ini yang berhak memakai Program ini."}
      </p>

      {header.audience === "SELECTED" && activeTab === "customers" && (
        <div className="flex flex-col gap-3">
          <div className="flex items-center justify-between gap-3">
            <Input
              className="max-w-sm"
              placeholder="Cari nama, username, atau nomor member..."
              value={custSearch}
              onChange={(e) => {
                setCustSearch(e.target.value);
                setCustPage(0);
              }}
            />
            {canWrite && (
              <Button variant="toolbar" onClick={() => openModal("customer")}>
                + Tambah Pelanggan
              </Button>
            )}
          </div>
          <div className="overflow-x-auto rounded-xl border border-slate-200 bg-white shadow-sm">
            <table className="w-full text-left text-sm">
              <thead>
                <tr className="border-b border-slate-200 bg-slate-50 text-xs font-medium uppercase text-slate-500">
                  <th className="px-4 py-2">Pelanggan</th>
                  <th className="px-4 py-2">No. Member</th>
                  <th className="px-4 py-2">Username</th>
                  <th className="px-4 py-2" />
                </tr>
              </thead>
              <tbody>
                {customers.map((c) => (
                  <tr
                    key={c.counterparty_id}
                    className="border-b border-slate-100 hover:bg-slate-50"
                  >
                    <td className="px-4 py-2">{c.counterparties.name}</td>
                    <td className="px-4 py-2 font-mono text-slate-600">
                      {c.counterparties.member_number != null
                        ? `#${c.counterparties.member_number}`
                        : "-"}
                    </td>
                    <td className="px-4 py-2 text-slate-600">
                      {c.counterparties.member_username ?? "-"}
                    </td>
                    <td className="px-4 py-2 text-right">
                      {canWrite && (
                        <button
                          type="button"
                          className="text-slate-400 hover:text-red-600"
                          onClick={() =>
                            run.mutate(
                              () =>
                                supabase
                                  .from("promotion_program_customers")
                                  .delete()
                                  .eq("program_id", id)
                                  .eq("counterparty_id", c.counterparty_id),
                              {
                                onSuccess: () =>
                                  clamp(setCustPage, customersTotal),
                              },
                            )
                          }
                          aria-label="Keluarkan dari Program"
                        >
                          ✕
                        </button>
                      )}
                    </td>
                  </tr>
                ))}
                {customers.length === 0 && (
                  <tr>
                    <td
                      colSpan={4}
                      className="px-4 py-6 text-center text-slate-400"
                    >
                      Belum ada pelanggan di daftar.
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
            <Pagination
              page={custPage}
              pageSize={pageSize}
              total={customersTotal}
              onPageChange={setCustPage}
              pageSizeOptions={PROGRAM_PAGE_SIZE_OPTIONS}
              onPageSizeChange={changePageSize}
            />
          </div>
        </div>
      )}

      {activeTab === "prices" && (
        <div className="flex flex-col gap-3">
          <div className="flex items-center justify-between gap-3">
            <Input
              className="max-w-sm"
              placeholder="Cari nama barang..."
              value={priceSearch}
              onChange={(e) => {
                setPriceSearch(e.target.value);
                setPricePage(0);
              }}
            />
            {canWrite && (
              <Button variant="toolbar" onClick={() => openModal("price")}>
                + Tambah Barang
              </Button>
            )}
          </div>
          <div className="overflow-x-auto rounded-xl border border-slate-200 bg-white shadow-sm">
            <table className="w-full text-left text-sm">
              <thead>
                <tr className="border-b border-slate-200 bg-slate-50 text-xs font-medium uppercase text-slate-500">
                  <th className="px-4 py-2">Barang</th>
                  <th className="px-4 py-2">Satuan</th>
                  <th className="px-4 py-2 text-right">Harga Normal</th>
                  <th className="px-4 py-2 text-right">Harga Program</th>
                  <th className="px-4 py-2 text-right">Selisih</th>
                  <th className="px-4 py-2" />
                </tr>
              </thead>
              <tbody>
                {priceItems.map((g) => (
                  <Fragment key={g.id}>
                    {g.item_units.map((u, idx) => {
                      const pp = u.promotion_program_prices[0];
                      const normal = u.price != null ? Number(u.price) : null;
                      const diff =
                        normal != null && normal > 0
                          ? ((Number(pp.price) - normal) / normal) * 100
                          : null;
                      const last = idx === g.item_units.length - 1;
                      return (
                        <tr
                          key={u.id}
                          className={
                            last
                              ? "border-b border-slate-200"
                              : "border-b border-slate-50"
                          }
                        >
                          {idx === 0 && (
                            <td
                              rowSpan={g.item_units.length}
                              className="border-r border-slate-100 px-4 py-2 align-top font-medium text-black"
                            >
                              {g.name}
                            </td>
                          )}
                          <td className="px-4 py-2">
                            {u.unit_label}
                            <span className="ml-2 text-xs text-slate-400">
                              isi {Number(u.conversion_factor)}
                            </span>
                          </td>
                          <td className="px-4 py-2 text-right font-mono text-slate-400">
                            {normal != null ? rp(normal) : "-"}
                          </td>
                          <td className="px-4 py-2 text-right font-mono">
                            {rp(Number(pp.price))}
                          </td>
                          <td
                            className={`px-4 py-2 text-right font-mono text-xs ${
                              diff == null || diff === 0
                                ? "text-slate-400"
                                : diff < 0
                                  ? "text-emerald-600"
                                  : "text-amber-600"
                            }`}
                          >
                            {diff == null
                              ? "-"
                              : `${diff > 0 ? "+" : ""}${diff.toFixed(1)}%`}
                          </td>
                          {idx === 0 && (
                            <td
                              rowSpan={g.item_units.length}
                              className="px-4 py-2 text-right align-top"
                            >
                              {canWrite && (
                                <button
                                  type="button"
                                  className="text-slate-400 hover:text-red-600"
                                  aria-label="Hapus barang dari Daftar Harga"
                                  title="Hapus barang ini (semua satuannya) dari Daftar Harga"
                                  onClick={() =>
                                    run.mutate(
                                      () =>
                                        supabase
                                          .from("promotion_program_prices")
                                          .delete()
                                          .in(
                                            "id",
                                            g.item_units.map(
                                              (x) =>
                                                x.promotion_program_prices[0]
                                                  .id,
                                            ),
                                          ),
                                      {
                                        onSuccess: () =>
                                          clamp(setPricePage, pricesTotal),
                                      },
                                    )
                                  }
                                >
                                  ✕
                                </button>
                              )}
                            </td>
                          )}
                        </tr>
                      );
                    })}
                  </Fragment>
                ))}
                {priceItems.length === 0 && (
                  <tr>
                    <td
                      colSpan={6}
                      className="px-4 py-6 text-center text-slate-400"
                    >
                      {priceTerm
                        ? "Tidak ada barang yang cocok."
                        : "Belum ada harga tetap."}
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
            <Pagination
              page={pricePage}
              pageSize={pageSize}
              total={pricesTotal}
              onPageChange={setPricePage}
              pageSizeOptions={PROGRAM_PAGE_SIZE_OPTIONS}
              onPageSizeChange={changePageSize}
            />
          </div>
        </div>
      )}

      {activeTab === "discounts" && (
        <div className="flex flex-col gap-3">
          <div className="flex items-center justify-between gap-3">
            <span />
            {canWrite && (
              <Button variant="toolbar" onClick={() => openModal("discount")}>
                + Tambah Diskon
              </Button>
            )}
          </div>
          <div className="overflow-x-auto rounded-xl border border-slate-200 bg-white shadow-sm">
            <table className="w-full text-left text-sm">
              <thead>
                <tr className="border-b border-slate-200 bg-slate-50 text-xs font-medium uppercase text-slate-500">
                  <th className="px-4 py-2">Berlaku untuk</th>
                  <th className="px-4 py-2">Diskon</th>
                  <th className="px-4 py-2">Syarat minimal</th>
                  <th className="px-4 py-2" />
                </tr>
              </thead>
              <tbody>
                {discounts.map((d) => (
                  <tr
                    key={d.id}
                    className="border-b border-slate-100 hover:bg-slate-50"
                  >
                    <td className="px-4 py-2">
                      {d.items
                        ? d.items.name
                        : `Kategori: ${d.item_categories?.name ?? "-"}`}
                    </td>
                    <td className="px-4 py-2 font-mono">
                      {d.discount_type === "PERCENT"
                        ? `${Number(d.discount_value)}%`
                        : `${rp(Number(d.discount_value))} / ${d.items?.uom ?? "satuan dasar"}`}
                    </td>
                    <td className="px-4 py-2 text-slate-600">
                      {d.min_qty != null
                        ? `≥ ${Number(d.min_qty)} ${d.item_units?.unit_label ?? ""}`
                        : "Tanpa syarat"}
                    </td>
                    <td className="px-4 py-2 text-right">
                      {canWrite && (
                        <button
                          type="button"
                          className="text-slate-400 hover:text-red-600"
                          aria-label="Hapus baris"
                          onClick={() =>
                            run.mutate(
                              () =>
                                supabase
                                  .from("promotion_program_discounts")
                                  .delete()
                                  .eq("id", d.id),
                              {
                                onSuccess: () =>
                                  clamp(setDiscPage, discountsTotal),
                              },
                            )
                          }
                        >
                          ✕
                        </button>
                      )}
                    </td>
                  </tr>
                ))}
                {discounts.length === 0 && (
                  <tr>
                    <td
                      colSpan={4}
                      className="px-4 py-6 text-center text-slate-400"
                    >
                      Belum ada diskon.
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
            <Pagination
              page={discPage}
              pageSize={pageSize}
              total={discountsTotal}
              onPageChange={setDiscPage}
              pageSizeOptions={PROGRAM_PAGE_SIZE_OPTIONS}
              onPageSizeChange={changePageSize}
            />
          </div>
        </div>
      )}

      {canWrite && (
        <>
          <Modal
            open={modal === "header"}
            onClose={() => setModal(null)}
            title="Ubah Program"
          >
            {error && <FormError>{error}</FormError>}
            <form onSubmit={saveHeader} className="flex flex-col gap-4">
              <div className="flex flex-col gap-1.5">
                <Label htmlFor="h_name">Nama</Label>
                <Input
                  id="h_name"
                  value={editName ?? header.name}
                  onChange={(e) => setEditName(e.target.value)}
                />
              </div>
              <div className="grid grid-cols-2 gap-4">
                <div className="flex flex-col gap-1.5">
                  <Label htmlFor="h_start">Mulai</Label>
                  <Input
                    id="h_start"
                    type="date"
                    value={editStarts ?? header.starts_on ?? ""}
                    onChange={(e) => setEditStarts(e.target.value)}
                  />
                </div>
                <div className="flex flex-col gap-1.5">
                  <Label htmlFor="h_end">Berakhir</Label>
                  <Input
                    id="h_end"
                    type="date"
                    value={editEnds ?? header.ends_on ?? ""}
                    onChange={(e) => setEditEnds(e.target.value)}
                  />
                </div>
              </div>
              <p className="text-xs text-slate-400">
                Audiens tidak bisa diubah setelah Program dibuat.
              </p>
              <Button
                type="submit"
                disabled={run.isPending}
                className="self-end"
              >
                Simpan
              </Button>
            </form>
          </Modal>
          <Modal
            open={modal === "customer"}
            onClose={() => setModal(null)}
            title="Tambah Pelanggan Peserta"
          >
            {error && <FormError>{error}</FormError>}
            <div className="flex flex-col gap-4">
              <CounterpartyPicker
                role="customer"
                value={newCustomerId}
                onChange={setNewCustomerId}
              />
              <Button
                type="button"
                disabled={!newCustomerId || run.isPending}
                onClick={addCustomer}
                className="self-end"
              >
                Tambah
              </Button>
            </div>
          </Modal>
          <Modal
            open={modal === "price"}
            onClose={() => setModal(null)}
            title="Tambah Barang ke Daftar Harga"
            maxWidth="max-w-2xl"
          >
            {error && <FormError>{error}</FormError>}
            <form onSubmit={addPrice} className="flex flex-col gap-2">
              <ItemPicker
                value={priceItemId}
                onChange={(v) => {
                  setPriceItemId(v);
                  if (!v) {
                    setPriceUnits([]);
                    setPriceValues({});
                  }
                }}
                onResolve={(it: ItemWithUnits) => {
                  setPriceUnits(
                    [...it.item_units].sort(
                      (a, b) =>
                        Number(a.conversion_factor) -
                        Number(b.conversion_factor),
                    ),
                  );
                  setPriceValues({});
                }}
              />
              {priceUnits.length > 0 && (
                <div className="flex flex-col gap-2 rounded-lg bg-slate-50 p-3">
                  <p className="text-xs text-slate-500">
                    Isi harga untuk semua satuan barang ini:
                  </p>
                  {priceUnits.map((u) => (
                    <div
                      key={u.id}
                      className="grid grid-cols-[1fr_9rem_9rem] items-center gap-2 text-sm"
                    >
                      <span>
                        {u.unit_label}
                        <span className="ml-2 text-xs text-slate-400">
                          isi {Number(u.conversion_factor)}
                        </span>
                      </span>
                      <span className="text-right font-mono text-slate-400">
                        {u.price != null ? rp(Number(u.price)) : "-"}
                      </span>
                      <Input
                        type="number"
                        min="0"
                        step="any"
                        placeholder="Harga Program"
                        value={priceValues[u.id] ?? ""}
                        onChange={(e) =>
                          setPriceValues((prev) => ({
                            ...prev,
                            [u.id]: e.target.value,
                          }))
                        }
                      />
                    </div>
                  ))}
                  <Button
                    type="submit"
                    variant="secondary"
                    disabled={run.isPending}
                    className="self-end"
                  >
                    Tambah Barang
                  </Button>
                </div>
              )}
            </form>
          </Modal>
          <Modal
            open={modal === "discount"}
            onClose={() => setModal(null)}
            title="Tambah Diskon"
            maxWidth="max-w-2xl"
          >
            {error && <FormError>{error}</FormError>}
            <form onSubmit={addDiscount} className="flex flex-col gap-2">
              <div className="grid grid-cols-1 gap-2 sm:grid-cols-[9rem_1fr]">
                <Select
                  value={discTarget}
                  onChange={(e) =>
                    setDiscTarget(e.target.value as "ITEM" | "CATEGORY")
                  }
                  aria-label="Jenis target"
                >
                  <option value="ITEM">Barang</option>
                  <option value="CATEGORY">Kategori</option>
                </Select>
                {discTarget === "ITEM" ? (
                  <ItemPicker
                    value={discItemId}
                    onChange={(v) => {
                      setDiscItemId(v);
                      if (!v) {
                        setDiscUnits([]);
                        setDiscMinUnitId("");
                      }
                    }}
                    onResolve={(it: ItemWithUnits) => {
                      setDiscUnits(it.item_units);
                      setDiscMinUnitId((cur) =>
                        it.item_units.some((u) => u.id === cur)
                          ? cur
                          : ((
                              it.item_units.find((u) => u.is_base) ??
                              it.item_units[0]
                            )?.id ?? ""),
                      );
                    }}
                  />
                ) : (
                  <Select
                    value={discCategoryId}
                    onChange={(e) => setDiscCategoryId(e.target.value)}
                    aria-label="Kategori barang"
                  >
                    <option value="">Pilih kategori...</option>
                    {(categoriesQ.data ?? []).map((c) => (
                      <option key={c.id} value={c.id}>
                        {c.name}
                      </option>
                    ))}
                  </Select>
                )}
              </div>
              <div className="grid grid-cols-1 gap-2 sm:grid-cols-[9rem_9rem_7rem_1fr_auto]">
                <Select
                  value={discType}
                  onChange={(e) =>
                    setDiscType(e.target.value as "PERCENT" | "NOMINAL")
                  }
                  aria-label="Jenis diskon"
                >
                  <option value="PERCENT">Persen (%)</option>
                  <option value="NOMINAL">Nominal (Rp)</option>
                </Select>
                <Input
                  type="number"
                  min="0"
                  step="any"
                  placeholder={
                    discType === "PERCENT" ? "mis. 10" : "Rp per satuan dasar"
                  }
                  value={discValue}
                  onChange={(e) => setDiscValue(e.target.value)}
                />
                <Input
                  type="number"
                  min="0"
                  step="any"
                  placeholder="Min qty"
                  disabled={discTarget !== "ITEM"}
                  value={discMinQty}
                  onChange={(e) => setDiscMinQty(e.target.value)}
                />
                <Select
                  value={discMinUnitId}
                  onChange={(e) => setDiscMinUnitId(e.target.value)}
                  aria-label="Satuan syarat minimal"
                  disabled={discTarget !== "ITEM" || discUnits.length === 0}
                >
                  <option value="">Satuan syarat...</option>
                  {discUnits.map((u) => (
                    <option key={u.id} value={u.id}>
                      {u.unit_label}
                    </option>
                  ))}
                </Select>
                <Button
                  type="submit"
                  variant="secondary"
                  disabled={run.isPending}
                >
                  Tambah
                </Button>
              </div>
            </form>
          </Modal>
        </>
      )}
    </div>
  );
}
