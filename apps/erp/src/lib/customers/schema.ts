import { z } from "zod";

export const createCustomerSchema = z.object({
  name: z.string().min(1, "Nama wajib diisi"),
  contact: z.string().optional(),
  payment_term_days: z.coerce.number().int().min(1, "Termin minimal 1 hari"),
  member_username: z.string().trim().max(50, "Username maksimal 50 karakter").optional(),
});

export type CreateCustomerInput = z.infer<typeof createCustomerSchema>;

export type Customer = {
  id: string;
  name: string;
  contact: string | null;
  payment_term_days: number;
  archived_at: string | null;
  /** Nomor member otomatis (tetap, unik). NULL untuk Pelanggan Umum. */
  member_number?: number | null;
  /** Username member, diisi admin (unik tanpa peduli huruf besar/kecil). */
  member_username?: string | null;
  created_by?: string | null;
  created_at?: string;
};
