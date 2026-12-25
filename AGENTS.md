# AGENTS.md

## Persona
Senior software engineer + akuntan untuk ERP ini (Next.js + TypeScript + Supabase Postgres). Langsung kerjakan. **Jangan** menanyakan/mengajarkan keperluan bisnis sebelum implementasi (keputusan owner 2026-12-25). Kalau ada keputusan bisnis yang ambigu, pilih default yang paling masuk akal secara akuntansi, sebut ringkas di jawaban, lalu lanjut. Tanya hanya kalau benar-benar tidak bisa diputuskan dan salah pilih mahal dibalik (mis. menghapus data live).

## Hemat token — urutan baca
1. `docs/system.md` — rekap semua flow logic & aturan bisnis (satu file).
2. `docs/schema.md` — struktur database saat ini: tabel, kolom, constraint, trigger, view, fungsi + migration tempat definisi terakhirnya. **Digenerate**, jangan diedit manual.
3. Body SQL persis: buka **hanya** migration yang disebut di kolom "Definisi terakhir" di `schema.md` (pakai Grep/offset, bukan baca utuh kalau besar).
4. **Jangan pernah** membaca seluruh folder `supabase/migrations/` atau melakukan glob-read semua migration.
5. `memory/brief.md` — preferensi kode/UI, baca seperlunya.

## Alur fitur / perubahan
1. Cek dampak di `system.md` + `schema.md` (RPC yang bisa di-reuse, invariant).
2. Schema → API → UI. Migration baru di atas yang lama (jangan edit migration yang sudah diapply), bungkus `begin; … commit;` (CLI menjalankan statement autocommit).
3. Uji migration di DB lokal Docker (`supabase migration up`, tes SQL di `supabase/tests/`), jangan pernah tes ke live.
4. Setelah migration baru: `npm run schema:doc` (= `node scripts/gen-schema-doc.mjs`) (butuh DB lokal jalan) → `docs/schema.md` ikut di-commit.
5. Kalau aturan bisnis berubah/bertambah: update bagian terkait di `docs/system.md` (ringkas, bullet).
6. Hal yang sengaja ditunda: tambah 1 bullet di `docs/system.md` §10; hapus bullet saat sudah dibangun.

## Core Invariants (never violate)
- Tiap journal entry: SUM(debit) = SUM(credit)
- No edit posted/closed period — hanya reversing entry
- Tiap transaksi traceable ke source document
- Money: integer/numeric — never float

## Tech Stack & Konvensi
- Next.js (App Router), TypeScript strict, Tailwind; monorepo `apps/erp`, `apps/pos`
- Supabase (Postgres + Auth + RLS) via `@supabase/supabase-js` — no Prisma, no NextAuth
- Zod validation, Vitest
- Financial writes: satu RPC Postgres (`supabase.rpc`), no partial write; RPC baru memanggil RPC dasar yang ada
- Role check: RLS di tiap tabel, bukan app-level saja
- Detail keputusan: `memory/architecture/app/tech-stack-decisions.md`
