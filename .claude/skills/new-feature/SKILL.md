---
name: new-feature
description: Alur kerja cepat membangun fitur/modul baru di custom-erp — cek dampak dari docs/system.md + docs/schema.md, lalu schema -> API -> UI, tanpa sesi tanya-jawab bisnis. Gunakan saat diminta membangun fitur baru (bukan bugfix kecil).
---

# New Feature

Tidak ada gerbang tanya/ajar bisnis (keputusan owner 2026-12-25). Langsung kerja.

1. **Konteks hemat token**: baca bagian relevan `docs/system.md` dan `docs/schema.md`. Buka hanya migration yang disebut kolom "Definisi terakhir" untuk fungsi yang akan diubah/di-reuse. Jangan baca seluruh `supabase/migrations/`.
2. **Keputusan bisnis ambigu**: pilih default paling masuk akal secara akuntansi (konsisten dengan pola modul yang mirip, mis. POS ↔ Sales Order), tulis 1–3 bullet asumsi di jawaban, lanjut.
3. **Dampak**: RPC dasar yang di-reuse (`create_journal_entry`, `create_transaction`, dst), Core Invariant (balance, periode tertutup, traceability, uang non-float), RLS.
4. **Schema → API → UI**:
   - Migration baru `supabase/migrations/NNNN_<nama>.sql`, dibungkus `begin; … commit;`. Jangan edit migration yang sudah diapply.
   - Tes SQL di `supabase/tests/<fitur>/`, jalankan ke DB lokal Docker. Review lewat agent `schema-reviewer` sebelum push.
   - `node scripts/gen-schema-doc.mjs` → `docs/schema.md` terbarui.
   - API/RPC call, lalu UI. tsc + eslint + vitest file yang disentuh.
5. **Dokumentasi**: update bullet terkait di `docs/system.md` (ringkas). Yang sengaja ditunda → bullet di `docs/system.md` §10; yang sudah dibangun → hapus bullet-nya.
6. Push migration ke live / commit hanya setelah user setuju.
