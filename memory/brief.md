# Memory Brief

`/memory` = preferensi kode/UI. Aturan bisnis ada di `docs/system.md`, struktur DB di `docs/schema.md`.

## architecture/app/
- `tech-stack-decisions.md` — Supabase (Postgres+Auth+RLS), tanpa Prisma/NextAuth; jurnal tanpa draft/posted workflow.

## preferences/system/
- `state-naming-convention.md` — `archived` (soft-delete) vs `published` (derived, locked).
- `md-file-naming.md` — kebab-case, tanpa prefix nomor.

## preferences/ui/
- `admin-shell-design.md` — sidebar+topbar+breadcrumb, pola halaman detail.
- `form-components.md` — komponen form reusable di `src/components/ui/`.
- `form-drafts.md` — form create pakai `useFormDraft` + `<DraftNotice>`.
- `modal-forms.md` — form create/edit/action pakai `<Modal>`.
- `document-number-display.md` — `source_ref` jadi kolom list + badge di heading detail.
- `list-hide-cancelled-by-default.md` — list default sembunyikan dokumen batal; yang batal ditandai merah.
- `financial-only-vs-full-indicator.md` — badge Financial-Only/Full; tab retur fisik disembunyikan untuk financial-only.
- `journal-preview-panel.md` — akun terkunci via hidden input, ringkasan jurnal di `<JournalPreviewPanel>`.
