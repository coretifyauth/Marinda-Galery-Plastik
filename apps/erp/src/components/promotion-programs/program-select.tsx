"use client";

import { Select } from "@/components/ui/select";
import type { ProgramChoice, ResolvedLine } from "@/lib/promotion-programs/resolve";

const NORMAL = "__normal__";
const AUTO = "__auto__";

/** Pilihan Program per baris transaksi. Default otomatis = Program termurah buat pelanggan; user boleh
 * ganti ke Program lain atau harga normal. Gak render apa-apa kalau gak ada Program yang berlaku. */
export function ProgramSelect({
  resolved,
  choice,
  onChange,
}: {
  resolved: ResolvedLine;
  choice: ProgramChoice;
  onChange: (choice: ProgramChoice) => void;
}) {
  if (resolved.candidates.length === 0) return null;
  const value = choice === undefined ? AUTO : choice === null ? NORMAL : choice;
  return (
    <div className="flex flex-col gap-0.5">
      <Select
        value={value}
        onChange={(e) => {
          const v = e.target.value;
          onChange(v === AUTO ? undefined : v === NORMAL ? null : v);
        }}
        aria-label="Program harga"
        className="py-1 text-xs"
      >
        <option value={AUTO}>
          Otomatis (termurah){resolved.candidates[0] ? `: ${resolved.candidates[0].program_name}` : ""}
        </option>
        <option value={NORMAL}>Harga normal</option>
        {resolved.candidates.map((c) => (
          <option key={c.program_id} value={c.program_id}>
            {c.program_name} — Rp{Math.round(c.net).toLocaleString("id-ID")}
          </option>
        ))}
      </Select>
      {resolved.chosen && (
        <span className="text-xs text-emerald-600">
          {resolved.chosen.program_name}
          {resolved.chosen.kind === "FIXED_PRICE" ? " (harga khusus" : " (diskon"}
          {resolved.chosen.discountAmount > 0 ? `${resolved.chosen.kind === "FIXED_PRICE" ? " + diskon" : ""} -Rp${resolved.chosen.discountAmount.toLocaleString("id-ID")})` : ")"}
        </span>
      )}
    </div>
  );
}
