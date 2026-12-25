# Schema — struktur database saat ini (auto-generated)

> **Jangan diedit manual.** Dibuat oleh `node scripts/gen-schema-doc.mjs` dari database lokal setelah migration terakhir (`0079_diskon_manual_sales_order.sql`). Lokal = live setelah `db push`. Untuk isi fungsi/view, buka HANYA migration yang tertulis di kolom "Definisi terakhir" — jangan baca folder migrations seluruhnya.

Ringkasan: 58 tabel, 11 view, 150 fungsi. Semua di schema `public`, RLS aktif (kolom "Policy" = jumlah policy).

Notasi kolom: `*` = NOT NULL, `PK`, `→ tabel` = foreign key, `= x` = default.

## Tabel

### accounts · Policy 3

`id*` uuid (PK) · `code*` text · `name*` text · `category*` account_category · `is_contra*` boolean (= false) · `normal_balance` balance_side · `parent_id` uuid (→ accounts) · `archived_at` timestamptz · `created_at*` timestamptz (= now()) · `updated_at*` timestamptz (= now()) · `created_by` text (= (auth.jwt() ->> 'email'))

- UNIQUE: `UNIQUE (code)`
- Trigger: `accounts_no_retroactive_header_trigger` → accounts_no_retroactive_header(), `accounts_published_lock_trigger` → accounts_published_lock(), `accounts_set_updated_at` → set_updated_at()

### ap_bill_adjustments · Policy 2

`id*` uuid (PK) · `transaction_id*` uuid (→ transactions) · `amount*` numeric(14,2) · `adjustment_date*` date · `source_ref*` text · `supplier_document_ref` text · `reason*` text · `journal_entry_id*` uuid (→ journal_entries) · `created_by` uuid (→ users) · `created_at*` timestamptz (= now())

- CHECK: `((amount <> (0)::numeric))`
- CHECK: `((length(TRIM(BOTH FROM reason)) > 0))`
- Trigger: `ap_bill_adjustments_block_edit_delete` → block_edit_delete()

### ap_bill_cancellations · Policy 2

`transaction_id*` uuid (PK, → transactions) · `reason*` text · `cancelled_by` uuid (→ users) · `cancelled_at*` timestamptz (= now())

- CHECK: `((length(TRIM(BOTH FROM reason)) > 0))`
- Trigger: `ap_bill_cancellations_block_edit_delete` → block_edit_delete()

### ap_bill_goods_pools · Policy 2
_Kolam tagihan barang: nilai bagian barang tagihan AP yang menunggu barang masuk. Sisa kolam = amount - nilai bersih barang masuk aktif - pelepasan (view ap_bill_goods_pool_status)._

`transaction_id*` uuid (PK, → transactions) · `amount*` numeric(14,2) · `created_at*` timestamptz (= now()) · `created_by` uuid (→ users)

- CHECK: `((amount >= (0)::numeric))`
- Trigger: `ap_bill_goods_pools_block_edit_delete` → block_edit_delete()

### app_default_account_settings · Policy 2

`id*` uuid (PK) · `role_key*` text · `label*` text · `account_id*` uuid (→ accounts) · `updated_at*` timestamptz (= now()) · `updated_by` uuid (→ users)

- UNIQUE: `UNIQUE (role_key)`

### app_preset_journal_entries · Policy 4

`id*` uuid (PK) · `label*` text · `status*` text (= draft) · `created_by` uuid (→ users) · `created_at*` timestamptz (= now()) · `updated_at*` timestamptz (= now()) · `activated_at` timestamptz

- CHECK: `((status = ANY (ARRAY['draft'::text, 'active'::text, 'inactive'::text])))`
- Trigger: `app_preset_journal_entries_delete_guard_trigger` → app_preset_journal_entries_delete_guard(), `app_preset_journal_entries_set_updated_at` → set_updated_at(), `app_preset_journal_entries_status_guard_trigger` → app_preset_journal_entries_status_guard()

### app_preset_journal_entry_lines · Policy 4

`id*` uuid (PK) · `preset_id*` uuid (→ app_preset_journal_entries) · `account_id*` uuid (→ accounts) · `side*` text · `label` text · `sort_order*` integer

- CHECK: `((side = ANY (ARRAY['debit'::text, 'credit'::text])))`
- UNIQUE: `UNIQUE (preset_id, sort_order)`
- Trigger: `app_preset_journal_entry_lines_draft_only_trigger` → app_preset_journal_entry_lines_draft_only(), `app_preset_journal_entry_lines_leaf_only_trigger` → journal_lines_leaf_only()

### app_roles · Policy 1

`name*` text (PK) · `description` text

### app_settings · Policy 2

`id*` boolean (PK) · `name*` text · `address` text · `npwp` text · `logo_url` text · `is_active*` boolean (= false) · `ppn_rate*` numeric(5,2) (= 11) · `ppn_keluaran_account_id` uuid (→ accounts) · `ppn_masukan_account_id` uuid (→ accounts) · `walk_in_customer_id*` uuid (→ counterparties) · `updated_at*` timestamptz (= now()) · `updated_by` uuid (→ users) · `rounding_unit_cash*` numeric(14,2) (= 100) · `rounding_unit_bank*` numeric(14,2) (= 1)

- CHECK: `(id)`
- CHECK: `((rounding_unit_bank > (0)::numeric))`
- CHECK: `((rounding_unit_cash > (0)::numeric))`
- Trigger: `app_settings_set_updated_at` → set_updated_at(), `app_settings_walk_in_no_member_number_trigger` → app_settings_walk_in_no_member_number()

### app_user_roles · Policy 1

`user_id*` uuid (PK, → users) · `role_name*` text (PK, → app_roles)
- Trigger: `app_user_roles_master_implies_all` → ensure_master_has_all_roles()

### app_user_signup_whitelist · Policy 1

`id*` uuid (PK) · `email*` text · `role_name*` text (→ app_roles) · `created_by*` text (= (auth.jwt() ->> 'email')) · `created_at*` timestamptz (= now()) · `consumed_at` timestamptz

- CHECK: `((email = lower(email)))`
- CHECK: `((role_name <> 'master'::text))`
- UNIQUE: `UNIQUE (email)`

### bill_pool_releases · Policy 2
_Pelepasan sisa kolam tagihan: pembulatan (sisa < satuan pembulatan -> Beban Selisih Pembulatan) atau uang_muka (bagian yang sudah dibayar -> deposits INBOUND)._

`id*` uuid (PK) · `transaction_id*` uuid (→ ap_bill_goods_pools) · `kind*` text · `amount*` numeric(14,2) · `release_date*` date · `source_ref*` text · `journal_entry_id*` uuid (→ journal_entries) · `deposit_id` uuid (→ deposits) · `created_at*` timestamptz (= now()) · `created_by` uuid (→ users)

- CHECK: `((amount > (0)::numeric))`
- CHECK: `(((kind = 'uang_muka'::text) = (deposit_id IS NOT NULL)))`
- CHECK: `((kind = ANY (ARRAY['pembulatan'::text, 'uang_muka'::text])))`
- Trigger: `bill_pool_releases_block_edit_delete` → block_edit_delete()

### bom_headers · Policy 3

`id*` uuid (PK) · `finished_item_id*` uuid (→ items) · `output_qty*` numeric(14,3) · `is_active*` boolean (= true) · `created_at*` timestamptz (= now()) · `updated_at*` timestamptz (= now()) · `created_by` text (= (auth.jwt() ->> 'email'))

- CHECK: `((output_qty > (0)::numeric))`
- Trigger: `bom_headers_set_updated_at` → set_updated_at()

### bom_lines · Policy 4

`id*` uuid (PK) · `bom_header_id*` uuid (→ bom_headers) · `raw_material_item_id*` uuid (→ items) · `qty_per_batch*` numeric(14,3) · `created_at*` timestamptz (= now()) · `created_by` text (= (auth.jwt() ->> 'email'))

- CHECK: `((qty_per_batch > (0)::numeric))`

### charge_categories · Policy 3

`id*` uuid (PK) · `module*` text · `name*` text · `account_id*` uuid (→ accounts) · `archived_at` timestamptz · `created_at*` timestamptz (= now()) · `updated_at*` timestamptz (= now())

- CHECK: `((module = ANY (ARRAY['pos'::text, 'ar'::text, 'ap'::text])))`
- Trigger: `charge_categories_set_updated_at` → set_updated_at()

### counterparties · Policy 3

`id*` uuid (PK) · `name*` text · `contact` text · `payment_term_days*` integer · `archived_at` timestamptz · `created_at*` timestamptz (= now()) · `updated_at*` timestamptz (= now()) · `created_by` text (= (auth.jwt() ->> 'email')) · `member_number` bigint · `member_username` text

- CHECK: `(((member_username IS NULL) OR (length(btrim(member_username)) > 0)))`
- CHECK: `((payment_term_days > 0))`
- UNIQUE: `UNIQUE (member_number)`
- Trigger: `counterparties_member_number_guard_trigger` → counterparties_member_number_guard(), `counterparties_set_updated_at` → set_updated_at()

### counterparty_type_mapping · Policy 2

`id*` uuid (PK) · `counterparty_id*` uuid (→ counterparties) · `role*` text

- CHECK: `((role = ANY (ARRAY['customer'::text, 'supplier'::text])))`
- UNIQUE: `UNIQUE (counterparty_id, role)`
- Trigger: `counterparty_type_mapping_assign_member_number` → counterparty_assign_member_number()

### deposit_applications · Policy 2

`id*` uuid (PK) · `deposit_id*` uuid (→ deposits) · `transaction_id*` uuid (→ transactions) · `amount*` numeric(14,2) · `source_ref*` text · `journal_entry_id*` uuid (→ journal_entries) · `created_by` uuid (→ users) · `created_at*` timestamptz (= now())

- CHECK: `((amount > (0)::numeric))`
- Trigger: `deposit_applications_block_edit_delete` → block_edit_delete(), `deposit_applications_guard_trigger` → deposit_applications_guard(), `deposit_applications_sync_deposit_status_trigger` → deposit_applications_sync_deposit_status()

### deposit_forfeitures · Policy 2

`id*` uuid (PK) · `deposit_id*` uuid (→ deposits) · `amount*` numeric(14,2) · `forfeiture_date*` date · `source_ref*` text · `journal_entry_id*` uuid (→ journal_entries) · `created_by` uuid (→ users) · `created_at*` timestamptz (= now())

- CHECK: `((amount > (0)::numeric))`
- Trigger: `deposit_forfeitures_block_edit_delete` → block_edit_delete(), `deposit_forfeitures_guard_trigger` → deposit_forfeitures_guard(), `deposit_forfeitures_sync_deposit_status_trigger` → deposit_forfeitures_sync_deposit_status()

### deposit_refunds · Policy 2

`id*` uuid (PK) · `deposit_id*` uuid (→ deposits) · `amount*` numeric(14,2) · `refund_date*` date · `source_ref*` text · `journal_entry_id*` uuid (→ journal_entries) · `created_by` uuid (→ users) · `created_at*` timestamptz (= now())

- CHECK: `((amount > (0)::numeric))`
- Trigger: `deposit_refunds_block_edit_delete` → block_edit_delete(), `deposit_refunds_guard_trigger` → deposit_refunds_guard(), `deposit_refunds_sync_deposit_status_trigger` → deposit_refunds_sync_deposit_status()

### deposits · Policy 2

`id*` uuid (PK) · `type*` text · `counterparty_id*` uuid (→ counterparties) · `deposit_date*` date · `source_ref*` text · `amount*` numeric(14,2) · `journal_entry_id*` uuid (→ journal_entries) · `created_by` uuid (→ users) · `created_at*` timestamptz (= now()) · `remaining*` numeric(14,2) · `status*` text (= belum_dipakai)

- CHECK: `((amount > (0)::numeric))`
- CHECK: `((type = ANY (ARRAY['INBOUND'::text, 'OUTBOUND'::text])))`
- Trigger: `deposits_block_edit_delete` → deposits_block_edit_delete_or_sync(), `deposits_counterparty_role_guard_inbound` → counterparty_role_guard(), `deposits_counterparty_role_guard_outbound` → counterparty_role_guard(), `deposits_set_defaults_trigger` → deposits_set_defaults()

### document_number_counters

`doc_type*` text (PK, → document_number_types) · `year*` integer (PK) · `last_number*` integer (= 0)

### document_number_types

`doc_type*` text (PK) · `prefix*` text · `label*` text

- UNIQUE: `UNIQUE (prefix)`

### goods_note_cancellations · Policy 2

`goods_note_id*` uuid (PK, → goods_notes) · `journal_entry_id*` uuid (→ journal_entries) · `cancelled_at*` timestamptz (= now()) · `cancelled_by` uuid (→ users)
- Trigger: `goods_note_cancellations_block_edit_delete` → block_edit_delete()

### goods_note_lines · Policy 2

`id*` uuid (PK) · `goods_note_id*` uuid (→ goods_notes) · `item_id*` uuid (→ items) · `order_line_id` uuid (→ order_lines) · `qty*` numeric(14,3) · `unit_cost` numeric(14,2) · `total_cost` numeric(14,2) · `unit_price` numeric(14,2) · `discount_amount*` numeric(14,2) (= 0) · `manual_discount_amount*` numeric(14,2) (= 0) · `promotion_program_id` uuid (→ promotion_programs)

- CHECK: `((discount_amount >= (0)::numeric))`
- CHECK: `(((unit_cost IS NULL) OR (discount_amount <= ((qty * unit_cost) + 0.005)))) NOT VALID`
- CHECK: `((manual_discount_amount >= (0)::numeric))`
- CHECK: `((qty > (0)::numeric))`
- CHECK: `(((total_cost IS NULL) OR (total_cost >= (0)::numeric)))`
- CHECK: `(((unit_cost IS NULL) OR (unit_cost >= (0)::numeric)))`
- CHECK: `(((unit_price IS NULL) OR (unit_price >= (0)::numeric)))`
- CHECK: `(((unit_price IS NULL) OR (order_line_id IS NULL)))`
- UNIQUE: `UNIQUE (id, item_id)`
- Trigger: `goods_note_lines_1_cost_fields_guard_trigger` → goods_note_lines_cost_fields_guard(), `goods_note_lines_2_order_direction_guard_trigger` → goods_note_lines_order_direction_guard(), `goods_note_lines_3_no_over_fulfill_trigger` → goods_note_lines_no_over_fulfill(), `goods_note_lines_block_edit_delete` → block_edit_delete(), `goods_note_lines_sync_order_status_trigger` → goods_note_lines_sync_order_status(), `goods_note_lines_sync_transaction_status_trigger` → goods_note_lines_sync_transaction_status()

### goods_notes · Policy 2

`id*` uuid (PK) · `type*` text · `order_id` uuid (→ orders) · `transaction_id` uuid (→ transactions) · `journal_entry_id` uuid (→ journal_entries) · `delivery_note_ref` text · `source_ref` text · `note_date*` date · `created_by` uuid (→ users) · `created_at*` timestamptz (= now()) · `counterparty_id` uuid (→ counterparties)

- CHECK: `(((type <> 'INBOUND'::text) OR ((journal_entry_id IS NULL) = (source_ref IS NULL))))`
- CHECK: `(((type <> 'INBOUND'::text) OR (counterparty_id IS NOT NULL)))`
- CHECK: `(((type <> 'OUTBOUND'::text) OR ((transaction_id IS NOT NULL) AND (journal_entry_id IS NOT NULL) AND (source_ref IS NOT NULL))))`
- CHECK: `((type = ANY (ARRAY['INBOUND'::text, 'OUTBOUND'::text])))`
- Trigger: `goods_notes_block_edit_delete` → block_edit_delete(), `goods_notes_inbound_from_bill_guard_trigger` → goods_notes_inbound_from_bill_guard(), `goods_notes_order_direction_guard_trigger` → goods_notes_order_direction_guard(), `goods_notes_sync_transaction_status_trigger` → goods_notes_sync_transaction_status()

### goods_receipt_revisions · Policy 2

`old_goods_note_id*` uuid (PK, → goods_notes) · `new_goods_note_id*` uuid (→ goods_notes) · `reason*` text · `cogs_adjustment*` numeric(14,2) (= 0) · `cogs_journal_entry_id` uuid (→ journal_entries) · `created_by` uuid (→ users) · `created_at*` timestamptz (= now())

- CHECK: `(((cogs_adjustment = (0)::numeric) = (cogs_journal_entry_id IS NULL)))`
- CHECK: `((length(TRIM(BOTH FROM reason)) > 0))`
- UNIQUE: `UNIQUE (new_goods_note_id)`
- Trigger: `goods_receipt_revisions_block_edit_delete` → block_edit_delete()

### inventory_balances · Policy 3

`item_id*` uuid (PK, → items) · `qty_on_hand*` numeric(14,3) (= 0) · `avg_cost*` numeric(14,2) (= 0) · `updated_at*` timestamptz (= now())

- CHECK: `((qty_on_hand >= (0)::numeric))`

### inventory_movements · Policy 2

`id*` uuid (PK) · `item_id*` uuid (→ items) · `movement_date*` date · `qty*` numeric(14,3) · `created_at*` timestamptz (= now()) · `goods_note_line_id` uuid · `production_order_id` uuid · `return_line_id` uuid · `stock_opname_line_id` uuid · `production_order_line_id` uuid · `unit_correction_line_id` uuid

- CHECK: `((num_nonnulls(goods_note_line_id, production_order_id, return_line_id, stock_opname_line_id, production_order_line_id, unit_correction_line_id) = 1))`
- CHECK: `((qty <> (0)::numeric))`
- FK: `FOREIGN KEY (goods_note_line_id, item_id) REFERENCES goods_note_lines(id, item_id)`
- FK: `FOREIGN KEY (production_order_id, item_id) REFERENCES production_orders(id, item_id)`
- FK: `FOREIGN KEY (production_order_line_id, item_id) REFERENCES production_order_lines(id, item_id)`
- FK: `FOREIGN KEY (return_line_id, item_id) REFERENCES return_lines(id, item_id)`
- FK: `FOREIGN KEY (stock_opname_line_id, item_id) REFERENCES stock_opname_lines(id, item_id)`
- FK: `FOREIGN KEY (unit_correction_line_id, item_id) REFERENCES unit_correction_lines(id, item_id)`
- Trigger: `inventory_movements_block_edit_delete` → block_edit_delete()

### item_brands · Policy 3

`id*` uuid (PK) · `name*` text · `archived_at` timestamptz · `created_at*` timestamptz (= now()) · `updated_at*` timestamptz (= now()) · `created_by` text (= (auth.jwt() ->> 'email'))
- Trigger: `item_brands_set_updated_at` → set_updated_at()

### item_categories · Policy 3

`id*` uuid (PK) · `name*` text · `archived_at` timestamptz · `created_at*` timestamptz (= now()) · `updated_at*` timestamptz (= now()) · `created_by` text (= (auth.jwt() ->> 'email'))
- Trigger: `item_categories_set_updated_at` → set_updated_at()

### item_units · Policy 4

`id*` uuid (PK) · `item_id*` uuid (→ items) · `unit_label*` text · `conversion_factor*` numeric(14,4) · `price` numeric(14,2) · `is_base*` boolean (= false) · `barcode` text · `created_at*` timestamptz (= now()) · `updated_at*` timestamptz (= now()) · `created_by` text (= (auth.jwt() ->> 'email')) · `is_default_sale*` boolean (= false)

- CHECK: `(((barcode IS NULL) OR (btrim(barcode) <> ''::text))) NOT VALID`
- CHECK: `(((is_base AND (conversion_factor = (1)::numeric)) OR (NOT is_base)))`
- CHECK: `((conversion_factor > (0)::numeric))`
- CHECK: `((conversion_factor = trunc(conversion_factor)))`
- CHECK: `(((NOT is_default_sale) OR (price IS NOT NULL)))`
- CHECK: `(((price IS NULL) OR (price >= (0)::numeric)))`
- UNIQUE: `UNIQUE (barcode)`
- UNIQUE: `UNIQUE (item_id, unit_label)`
- Trigger: `item_units_clear_default_on_price_null_trigger` → item_units_clear_default_on_price_null(), `item_units_guard_promo_conversion_factor_trigger` → item_units_guard_promo_conversion_factor(), `item_units_scan_code_unique_across_tables` → check_scan_code_unique_across_tables(), `item_units_set_updated_at` → set_updated_at()

### items · Policy 3

`id*` uuid (PK) · `name*` text · `item_type*` text · `uom*` text · `inventory_account_id*` uuid (→ accounts) · `category_id` uuid (→ item_categories) · `brand_id` uuid (→ item_brands) · `archived_at` timestamptz · `created_at*` timestamptz (= now()) · `updated_at*` timestamptz (= now()) · `created_by` text (= (auth.jwt() ->> 'email')) · `barcode` text

- CHECK: `(((barcode IS NULL) OR (btrim(barcode) <> ''::text)))`
- CHECK: `((item_type = ANY (ARRAY['RAW_MATERIAL'::text, 'FINISHED_GOOD'::text])))`
- UNIQUE: `UNIQUE (barcode)`
- Trigger: `items_scan_code_unique_across_tables` → check_scan_code_unique_across_tables(), `items_set_updated_at` → set_updated_at(), `items_sync_base_unit_label_trigger` → items_sync_base_unit_label()

### journal_entries · Policy 2

`id*` uuid (PK) · `entry_date*` date · `description` text · `source_ref*` text · `reverses_entry_id` uuid (→ journal_entries) · `created_by` uuid (→ users) · `created_at*` timestamptz (= now())
- Trigger: `journal_entries_block_edit_delete` → block_edit_delete(), `journal_entries_block_retroactive_into_closed_period_trigger` → journal_entries_block_retroactive_into_closed_period(), `journal_entries_sync_reversal_status_trigger` → journal_entries_sync_reversal_status()

### journal_lines · Policy 2

`id*` uuid (PK) · `journal_entry_id*` uuid (→ journal_entries) · `account_id*` uuid (→ accounts) · `debit*` numeric(14,2) (= 0) · `credit*` numeric(14,2) (= 0)

- CHECK: `((((debit > (0)::numeric) AND (credit = (0)::numeric)) OR ((debit = (0)::numeric) AND (credit > (0)::numeric))))`
- Trigger: `journal_lines_balance_check_trigger` → journal_lines_balance_check(), `journal_lines_block_edit_delete` → block_edit_delete(), `journal_lines_leaf_only_trigger` → journal_lines_leaf_only()

### order_lines · Policy 2

`id*` uuid (PK) · `order_id*` uuid (→ orders) · `item_id*` uuid (→ items) · `qty_ordered*` numeric(14,3) · `unit_price*` numeric(14,2) · `discount_amount*` numeric(14,2) (= 0) · `promotion_program_id` uuid (→ promotion_programs) · `manual_discount_amount*` numeric(14,2) (= 0)

- CHECK: `((discount_amount >= (0)::numeric))`
- CHECK: `((manual_discount_amount >= (0)::numeric))`
- CHECK: `((qty_ordered > (0)::numeric))`
- CHECK: `((unit_price > (0)::numeric))`
- Trigger: `order_lines_block_edit_delete` → block_edit_delete(), `order_lines_sync_order_status_trigger` → order_lines_sync_order_status()

### orders · Policy 3

`id*` uuid (PK) · `counterparty_id*` uuid (→ counterparties) · `direction*` text · `order_date*` date · `expected_date` date · `source_ref*` text · `cancelled_at` timestamptz · `status*` text (= OPEN) · `created_by` uuid (→ users) · `created_at*` timestamptz (= now())

- CHECK: `((direction = ANY (ARRAY['PURCHASE'::text, 'SALE'::text])))`
- Trigger: `orders_block_edit_delete` → orders_block_edit_delete_or_cancel(), `orders_counterparty_direction_guard_trigger` → orders_counterparty_direction_guard(), `orders_sync_status_on_cancel_trigger` → orders_sync_status_on_cancel()

### payment_cancellations · Policy 2

`payment_id*` uuid (PK, → payments) · `journal_entry_id*` uuid (→ journal_entries) · `reason*` text · `money_moved*` boolean · `cancelled_by` uuid (→ users) · `cancelled_at*` timestamptz (= now())

- CHECK: `((length(TRIM(BOTH FROM reason)) > 0))`
- Trigger: `payment_cancellations_block_edit_delete` → block_edit_delete()

### payments · Policy 2

`id*` uuid (PK) · `type*` text · `counterparty_id*` uuid (→ counterparties) · `transaction_id*` uuid (→ transactions) · `payment_date*` date · `amount*` numeric(14,2) · `source_ref*` text · `journal_entry_id*` uuid (→ journal_entries) · `created_by` uuid (→ users) · `created_at*` timestamptz (= now()) · `payment_method` text · `rounding_amount*` numeric(14,2) (= 0) · `cash_tendered` numeric(14,2) · `change_given` numeric(14,2)

- CHECK: `((amount > (0)::numeric))`
- CHECK: `(((cash_tendered IS NULL) = (change_given IS NULL)))`
- CHECK: `(((cash_tendered IS NULL) OR ((NOT (payment_method IS DISTINCT FROM 'TUNAI'::text)) AND (change_given >= (0)::numeric) AND (change_given <= cash_tendered))))`
- CHECK: `((payment_method = ANY (ARRAY['TUNAI'::text, 'BANK'::text])))`
- CHECK: `(((rounding_amount = (0)::numeric) OR (payment_method IS NOT NULL)))`
- CHECK: `((type = ANY (ARRAY['INBOUND'::text, 'OUTBOUND'::text])))`
- Trigger: `payments_block_edit_delete` → block_edit_delete(), `payments_counterparty_role_guard_inbound` → counterparty_role_guard(), `payments_counterparty_role_guard_outbound` → counterparty_role_guard(), `payments_sync_transaction_status_trigger` → payments_sync_transaction_status(), `payments_type_matches_transaction_trigger` → payments_type_matches_transaction()

### period_closings · Policy 2

`id*` uuid (PK) · `start_date*` date · `end_date*` date · `journal_entry_id` uuid (→ journal_entries) · `source_ref*` text · `created_by` uuid (→ users) · `created_at*` timestamptz (= now())

- CHECK: `((end_date >= start_date))`
- Trigger: `period_closings_block_edit_delete` → block_edit_delete()

### production_order_lines · Policy 2

`id*` uuid (PK) · `production_order_id*` uuid (→ production_orders) · `item_id*` uuid (→ items) · `qty_consumed*` numeric(14,3) · `total_cost*` numeric(14,2)

- CHECK: `((qty_consumed > (0)::numeric))`
- CHECK: `((total_cost >= (0)::numeric))`
- UNIQUE: `UNIQUE (id, item_id)`
- Trigger: `production_order_lines_block_edit_delete` → block_edit_delete()

### production_orders · Policy 2

`id*` uuid (PK) · `bom_header_id*` uuid (→ bom_headers) · `item_id*` uuid (→ items) · `qty_produced*` numeric(14,3) · `production_date*` date · `source_ref*` text · `journal_entry_id*` uuid (→ journal_entries) · `created_by` uuid (→ users) · `created_at*` timestamptz (= now())

- CHECK: `((qty_produced > (0)::numeric))`
- UNIQUE: `UNIQUE (id, item_id)`
- Trigger: `production_orders_block_edit_delete` → block_edit_delete()

### promotion_program_customers · Policy 3

`program_id*` uuid (PK, → promotion_programs) · `counterparty_id*` uuid (PK, → counterparties) · `created_at*` timestamptz (= now())
- Trigger: `promotion_program_customers_guard_trigger` → promotion_program_customers_guard()

### promotion_program_discounts · Policy 4

`id*` uuid (PK) · `program_id*` uuid (→ promotion_programs) · `item_id` uuid (→ items) · `category_id` uuid (→ item_categories) · `discount_type*` text · `discount_value*` numeric(14,2) · `min_qty` numeric(14,3) · `min_qty_unit_id` uuid (→ item_units) · `min_qty_base` numeric(14,3) · `created_at*` timestamptz (= now())

- CHECK: `((discount_type = ANY (ARRAY['PERCENT'::text, 'NOMINAL'::text])))`
- CHECK: `((discount_value > (0)::numeric))`
- CHECK: `(((min_qty IS NULL) OR (min_qty > (0)::numeric)))`
- CHECK: `((((min_qty IS NULL) = (min_qty_unit_id IS NULL)) AND ((min_qty IS NULL) = (min_qty_base IS NULL))))`
- CHECK: `(((category_id IS NULL) OR (min_qty IS NULL)))`
- CHECK: `(((discount_type <> 'PERCENT'::text) OR (discount_value <= (100)::numeric)))`
- CHECK: `((num_nonnulls(item_id, category_id) = 1))`
- Trigger: `promotion_program_discounts_fill_min_qty_base_trigger` → promotion_program_discounts_fill_min_qty_base()

### promotion_program_prices · Policy 4
_Daftar Harga Program: harga tetap per SATUAN JUAL (item_units), independen -- gak diturunkan dari satuan lain. Barang/satuan yang gak terdaftar memakai harga normal._

`id*` uuid (PK) · `program_id*` uuid (→ promotion_programs) · `item_unit_id*` uuid (→ item_units) · `price*` numeric(14,2) · `created_at*` timestamptz (= now())

- CHECK: `((price >= (0)::numeric))`
- UNIQUE: `UNIQUE (program_id, item_unit_id)`
- Trigger: `promotion_program_prices_all_units_trigger` → promotion_program_prices_all_units_check()

### promotion_programs · Policy 3
_Program Harga & Diskon: 1 paket kesepakatan harga. audience ALL = berlaku untuk semua pelanggan (termasuk pembeli anonim kasir); SELECTED = hanya pelanggan di promotion_program_customers._

`id*` uuid (PK) · `name*` text · `audience*` text · `starts_on` date · `ends_on` date · `archived_at` timestamptz · `created_at*` timestamptz (= now()) · `updated_at*` timestamptz (= now()) · `created_by` text (= (auth.jwt() ->> 'email'))

- CHECK: `((audience = ANY (ARRAY['ALL'::text, 'SELECTED'::text])))`
- CHECK: `((length(btrim(name)) > 0))`
- CHECK: `(((starts_on IS NULL) OR (ends_on IS NULL) OR (ends_on >= starts_on)))`
- Trigger: `promotion_programs_audience_immutable_trigger` → promotion_programs_audience_immutable(), `promotion_programs_set_updated_at` → set_updated_at()

### return_cancellations · Policy 2

`return_id*` uuid (PK, → returns) · `journal_entry_id*` uuid (→ journal_entries) · `credit_journal_entry_id` uuid (→ journal_entries) · `reason*` text · `cancelled_by` uuid (→ users) · `cancelled_at*` timestamptz (= now())

- CHECK: `((length(TRIM(BOTH FROM reason)) > 0))`
- Trigger: `return_cancellations_block_edit_delete` → block_edit_delete()

### return_credit_refund_cancellations · Policy 2

`refund_id*` uuid (PK, → return_credit_refunds) · `journal_entry_id*` uuid (→ journal_entries) · `reason*` text · `money_moved*` boolean · `cancelled_by` uuid (→ users) · `cancelled_at*` timestamptz (= now())

- CHECK: `((length(TRIM(BOTH FROM reason)) > 0))`
- Trigger: `return_credit_refund_cancellations_block_edit_delete` → block_edit_delete()

### return_credit_refunds · Policy 2

`id*` uuid (PK) · `credit_id*` uuid (→ return_credits) · `amount*` numeric(14,2) · `source_ref*` text · `journal_entry_id*` uuid (→ journal_entries) · `created_by` uuid (→ users) · `created_at*` timestamptz (= now())

- CHECK: `((amount > (0)::numeric))`
- Trigger: `return_credit_refunds_block_edit_delete` → block_edit_delete(), `return_credit_refunds_guard_trigger` → return_credit_refunds_guard()

### return_credits · Policy 2

`id*` uuid (PK) · `type*` text · `counterparty_id*` uuid (→ counterparties) · `return_id*` uuid (→ returns) · `amount*` numeric(14,2) · `journal_entry_id*` uuid (→ journal_entries) · `created_by` uuid (→ users) · `created_at*` timestamptz (= now())

- CHECK: `((amount > (0)::numeric))`
- CHECK: `((type = ANY (ARRAY['INBOUND'::text, 'OUTBOUND'::text])))`
- Trigger: `return_credits_block_edit_delete` → block_edit_delete(), `return_credits_counterparty_role_guard_inbound` → counterparty_role_guard(), `return_credits_counterparty_role_guard_outbound` → counterparty_role_guard(), `return_credits_sync_transaction_status_trigger` → return_credits_sync_transaction_status(), `return_credits_type_matches_credit_note_trigger` → return_credits_type_matches_credit_note()

### return_lines · Policy 2

`id*` uuid (PK) · `type*` text · `return_id*` uuid (→ returns) · `item_id*` uuid (→ items) · `qty_returned*` numeric(14,3) · `total_cost*` numeric(14,2) · `condition*` text (= RESALABLE) · `goods_issue_id` uuid (→ goods_notes) · `hpp_reversal_journal_entry_id` uuid (→ journal_entries)

- CHECK: `((condition = ANY (ARRAY['RESALABLE'::text, 'DAMAGED'::text])))`
- CHECK: `((qty_returned > (0)::numeric))`
- CHECK: `((total_cost >= (0)::numeric))`
- CHECK: `((type = ANY (ARRAY['INBOUND'::text, 'OUTBOUND'::text])))`
- UNIQUE: `UNIQUE (id, item_id)`
- Trigger: `return_lines_block_edit_delete` → block_edit_delete(), `return_lines_no_over_return_inbound_trigger` → return_lines_no_over_return_inbound(), `return_lines_no_over_return_outbound_trigger` → return_lines_no_over_return_outbound()

### returns · Policy 2

`id*` uuid (PK) · `type*` text · `transaction_id*` uuid (→ transactions) · `credit_note_date*` date · `source_ref*` text · `amount*` numeric(14,2) · `journal_entry_id*` uuid (→ journal_entries) · `created_by` uuid (→ users) · `created_at*` timestamptz (= now())

- CHECK: `(((amount > (0)::numeric) OR ((type = 'OUTBOUND'::text) AND (amount = (0)::numeric))))`
- CHECK: `((type = ANY (ARRAY['INBOUND'::text, 'OUTBOUND'::text])))`
- Trigger: `credit_notes_block_edit_delete` → block_edit_delete(), `credit_notes_no_over_return_trigger` → credit_notes_no_over_return(), `credit_notes_sync_transaction_status_trigger` → credit_notes_sync_transaction_status(), `credit_notes_type_matches_transaction_trigger` → credit_notes_type_matches_transaction(), `returns_block_cancelled_transaction_trigger` → returns_block_cancelled_transaction()

### stock_opname_lines · Policy 2

`id*` uuid (PK) · `stock_opname_id*` uuid (→ stock_opnames) · `item_id*` uuid (→ items) · `qty_system*` numeric(14,3) · `qty_actual*` numeric(14,3) · `unit_cost*` numeric(14,2) · `journal_entry_id*` uuid (→ journal_entries) · `created_at*` timestamptz (= now())

- CHECK: `((qty_actual <> qty_system))`
- CHECK: `((qty_actual >= (0)::numeric))`
- CHECK: `((qty_system >= (0)::numeric))`
- CHECK: `((unit_cost >= (0)::numeric))`
- UNIQUE: `UNIQUE (id, item_id)`
- Trigger: `stock_opname_lines_block_edit_delete` → block_edit_delete()

### stock_opnames · Policy 2

`id*` uuid (PK) · `opname_date*` date · `source_ref*` text · `created_by` uuid (→ users) · `created_at*` timestamptz (= now())
- Trigger: `stock_opnames_block_edit_delete` → block_edit_delete()

### transaction_lines · Policy 2

`id*` uuid (PK) · `transaction_id*` uuid (→ transactions) · `account_id*` uuid (→ accounts) · `amount*` numeric(14,2) · `is_tax*` boolean (= false)

- CHECK: `((amount > (0)::numeric))`
- Trigger: `transaction_lines_block_edit_delete` → block_edit_delete()

### transactions · Policy 2

`id*` uuid (PK) · `type*` text · `counterparty_id*` uuid (→ counterparties) · `date*` date · `due_date*` date · `description` text · `source_ref*` text · `amount*` numeric(14,2) · `outstanding*` numeric(14,2) · `returned*` numeric(14,2) (= 0) · `status*` text (= belum) · `origin*` text (= financial_only) · `supplier_document_ref` text · `journal_entry_id*` uuid (→ journal_entries) · `created_by` uuid (→ users) · `created_at*` timestamptz (= now()) · `discount_amount*` numeric(14,2) (= 0)

- CHECK: `(((amount > (0)::numeric) OR ((type = 'INBOUND'::text) AND (amount = (0)::numeric))))`
- CHECK: `((discount_amount >= (0)::numeric))`
- CHECK: `((type = ANY (ARRAY['INBOUND'::text, 'OUTBOUND'::text])))`
- Trigger: `transactions_block_edit_delete` → transactions_block_edit_delete_or_sync(), `transactions_counterparty_role_guard_inbound` → counterparty_role_guard(), `transactions_counterparty_role_guard_outbound` → counterparty_role_guard()

### unit_correction_lines · Policy 2

`id*` uuid (PK) · `unit_correction_id*` uuid (→ unit_corrections) · `item_id*` uuid (→ items) · `goods_note_line_id` uuid · `stock_opname_line_id` uuid · `old_qty*` numeric(14,3) · `new_qty*` numeric(14,3) · `qty_delta*` numeric(14,3) · `hpp_booked` numeric(14,2) · `hpp_new` numeric(14,2) · `journal_entry_id` uuid (→ journal_entries) · `created_at*` timestamptz (= now())

- CHECK: `((num_nonnulls(goods_note_line_id, stock_opname_line_id) = 1))`
- FK: `FOREIGN KEY (goods_note_line_id, item_id) REFERENCES goods_note_lines(id, item_id)`
- FK: `FOREIGN KEY (stock_opname_line_id, item_id) REFERENCES stock_opname_lines(id, item_id)`
- UNIQUE: `UNIQUE (goods_note_line_id)`
- UNIQUE: `UNIQUE (id, item_id)`
- UNIQUE: `UNIQUE (stock_opname_line_id)`
- Trigger: `unit_correction_lines_block_edit_delete` → block_edit_delete()

### unit_corrections · Policy 2

`id*` uuid (PK) · `source_ref*` text · `item_id*` uuid (→ items) · `correction_date*` date · `old_factor*` numeric(14,4) · `new_factor*` numeric(14,4) · `reason*` text · `before_qty*` numeric(14,3) · `before_avg_cost*` numeric(14,2) · `after_qty*` numeric(14,3) · `after_avg_cost*` numeric(14,2) · `residual_journal_entry_id` uuid (→ journal_entries) · `created_by` uuid (→ users) · `created_at*` timestamptz (= now())

- CHECK: `((old_factor <> new_factor))`
- CHECK: `((new_factor > (0)::numeric))`
- CHECK: `((old_factor > (0)::numeric))`
- CHECK: `((length(TRIM(BOTH FROM reason)) > 0))`
- UNIQUE: `UNIQUE (source_ref)`
- Trigger: `unit_corrections_block_edit_delete` → block_edit_delete()

## View

| View | Kolom | Definisi terakhir |
|---|---|---|
| `ap_bill_goods_pool_status` | bill_id, counterparty_id, supplier_name, bill_ref, bill_date, bill_status, pool_amount, received_value, released_amount, remaining, open_age_days, adjustment_amount, has_active_receipt | 0078_tagihan_barang_nol.sql |
| `ap_bills_with_status` | id, supplier_id, bill_date, due_date, description, source_ref, supplier_document_ref, amount, journal_entry_id, created_at, outstanding, status, origin, created_by, has_goods_pool | 0059_goods_receipts_overview.sql |
| `ap_deposits_with_status` | id, supplier_id, deposit_date, source_ref, amount, journal_entry_id, created_at, remaining, status, created_by | 0048_created_by_email_lookup.sql |
| `app_user_emails` | user_id, email | 0048_created_by_email_lookup.sql |
| `ar_deposits_with_status` | id, customer_id, deposit_date, source_ref, amount, journal_entry_id, created_at, remaining, status, created_by | 0048_created_by_email_lookup.sql |
| `ar_invoices_with_status` | id, customer_id, invoice_date, due_date, description, source_ref, amount, journal_entry_id, created_at, outstanding, returned, status, origin, created_by | 0048_created_by_email_lookup.sql |
| `goods_receipts_overview` | id, counterparty_id, supplier_name, note_date, source_ref, delivery_note_ref, order_id, order_ref, bill_id, bill_ref, bill_amount, status, total_value, created_at, created_by | 0070_hapus_logic_data_lama.sql |
| `inventory_movements_with_source` | id, item_id, movement_date, qty, created_at, source_label, source_ref | 0075_koreksi_satuan_terpandu.sql |
| `pos_sales_with_status` | id, sale_date, source_ref, revenue_journal_entry_id, total, status, customer_id, customer_name, cash_account_id, cash_account_code, cash_account_name, payment_method, cash_tendered, change_given, rounding_amount | 0060_koreksi_salah_input.sql |
| `purchase_orders_with_status` | id, counterparty_id, direction, order_date, expected_date, source_ref, created_at, cancelled_at, status | 0014_orders_schema.sql |
| `sales_orders_with_status` | id, counterparty_id, direction, order_date, expected_date, source_ref, created_at, cancelled_at, status | 0014_orders_schema.sql |

## Fungsi / RPC

`SD` = security definer. Panggil dari app via `supabase.rpc(nama, {...})`.

| Fungsi | Argumen → hasil | Definisi terakhir |
|---|---|---|
| `_post_payment` | p_type text, p_counterparty_id uuid, p_payment_date date, p_source_ref text, p_control_account_id uuid, p_transaction_id uuid, p_payment_method text, p_cash_account_id uuid, p_applied_amount numeric, p_cash_amount numeric, p_cash_tendered numeric, p_change_given numeric → uuid | 0054_payment_rounding.sql |
| `accounts_no_retroactive_header` |  → trigger | 0003_journal_entry_schema.sql |
| `accounts_published_lock` |  → trigger | 0064_satukan_akun_persediaan.sql |
| `add_whitelist_entry` SD | p_email text, p_role text → uuid | 0002_coa_schema.sql |
| `adjust_ap_bill` | p_bill_id uuid, p_amount numeric, p_adjustment_date date, p_reason text, p_supplier_document_ref text → uuid | 0060_koreksi_salah_input.sql |
| `ap_bill_adjustments_total` | p_bill_id uuid → numeric | 0060_koreksi_salah_input.sql |
| `ap_bill_cancellation_preview` | p_bill_id uuid → jsonb | 0070_hapus_logic_data_lama.sql |
| `ap_bill_pool_paid` | p_bill_id uuid → numeric | 0060_koreksi_salah_input.sql |
| `ap_bill_pool_received_value` | p_bill_id uuid → numeric | 0058_hapus_alur_barang_masuk_tanpa_tagihan.sql |
| `ap_bill_pool_released` | p_bill_id uuid, p_kind text → numeric | 0057_tagihan_dulu_barang_menyusul.sql |
| `ap_bill_pool_remaining` | p_bill_id uuid → numeric | 0060_koreksi_salah_input.sql |
| `ap_bill_remaining` | p_bill_id uuid → numeric | 0061_batalkan_retur_supplier.sql |
| `app_preset_journal_entries_delete_guard` |  → trigger | 0032_preset_journal_entries_schema.sql |
| `app_preset_journal_entries_status_guard` |  → trigger | 0032_preset_journal_entries_schema.sql |
| `app_preset_journal_entry_lines_draft_only` |  → trigger | 0032_preset_journal_entries_schema.sql |
| `app_settings_walk_in_no_member_number` SD |  → trigger | 0072_promotion_programs.sql |
| `apply_deposit` | p_deposit_id uuid, p_transaction_id uuid, p_amount numeric, p_entry_date date, p_source_ref text, p_deposit_account_id uuid, p_control_account_id uuid → uuid | 0017_deposits_schema.sql |
| `apply_unit_correction` | p_item_id uuid, p_correction_date date, p_old_factor numeric, p_new_factor numeric, p_reason text, p_lines jsonb, p_inventory_account_id uuid, p_adjustment_account_id uuid, p_max_residual numeric → uuid | 0075_koreksi_satuan_terpandu.sql |
| `ar_invoice_remaining` | p_invoice_id uuid → numeric | 0060_koreksi_salah_input.sql |
| `assert_period_open` | p_date date → void | 0056_goods_received_not_invoiced.sql |
| `assert_program_usable` | p_program_id uuid, p_customer_id uuid, p_on date, p_item_id uuid → void | 0072_promotion_programs.sql |
| `before_user_created_hook` SD | event jsonb → jsonb | 0002_coa_schema.sql |
| `block_edit_delete` |  → trigger | 0001_extensions_and_shared_functions.sql |
| `bootstrap_default_accounts` SD |  → void | 0057_tagihan_dulu_barang_menyusul.sql |
| `bootstrap_default_accounts_base` SD |  → void | 0070_hapus_logic_data_lama.sql |
| `cancel_ap_bill` | p_bill_id uuid, p_entry_date date, p_source_ref text → uuid | 0070_hapus_logic_data_lama.sql |
| `cancel_ap_bill_cascade` | p_bill_id uuid, p_entry_date date, p_reason text, p_money_moved boolean → uuid | 0060_koreksi_salah_input.sql |
| `cancel_ap_return` | p_return_id uuid, p_entry_date date, p_reason text → uuid | 0062_batalkan_pencairan_saldo_retur.sql |
| `cancel_ar_invoice` | p_invoice_id uuid, p_entry_date date, p_source_ref text → uuid | 0070_hapus_logic_data_lama.sql |
| `cancel_goods_receipt` | p_goods_note_id uuid, p_entry_date date → uuid | 0071_barang_masuk_gratis.sql |
| `cancel_order` | p_order_id uuid → void | 0056_goods_received_not_invoiced.sql |
| `cancel_payment` | p_payment_id uuid, p_entry_date date, p_reason text, p_money_moved boolean → uuid | 0061_batalkan_retur_supplier.sql |
| `cancel_return_credit_refund` | p_refund_id uuid, p_entry_date date, p_reason text, p_money_moved boolean → uuid | 0062_batalkan_pencairan_saldo_retur.sql |
| `check_scan_code_unique_across_tables` |  → trigger | 0049_item_scan_code_and_default_sale_unit.sql |
| `clear_item_default_sale_unit` SD | p_item_id uuid → void | 0049_item_scan_code_and_default_sale_unit.sql |
| `close_period` | p_start_date date, p_end_date date, p_retained_earnings_account_id uuid, p_source_ref text → uuid | 0025_financial_reports_schema.sql |
| `complete_onboarding` SD | p_company_name text, p_company_address text, p_npwp text, p_logo_url text, p_ppn_active boolean, p_ppn_rate numeric → void | 0033_onboarding_bootstrap.sql |
| `consume_weighted_average` | p_item_id uuid, p_qty_needed numeric → numeric | 0071_barang_masuk_gratis.sql |
| `counterparties_member_number_guard` |  → trigger | 0072_promotion_programs.sql |
| `counterparty_assign_member_number` SD |  → trigger | 0072_promotion_programs.sql |
| `counterparty_role_guard` |  → trigger | 0004_counterparty_schema.sql |
| `create_account` | p_name text, p_category account_category, p_parent_id uuid, p_is_contra boolean → accounts | 0033_onboarding_bootstrap.sql |
| `create_ap_bill_with_goods_pool` | p_supplier_id uuid, p_bill_date date, p_description text, p_source_ref text, p_payable_account_id uuid, p_goods_amount numeric, p_extra_debit_lines jsonb, p_apply_tax boolean, p_supplier_document_ref text → uuid | 0078_tagihan_barang_nol.sql |
| `create_ap_return` | p_bill_id uuid, p_credit_note_date date, p_source_ref text, p_amount numeric, p_payable_account_id uuid, p_credit_account_id uuid, p_lines jsonb, p_return_credit_asset_account_id uuid → uuid | 0060_koreksi_salah_input.sql |
| `create_ar_return` | p_invoice_id uuid, p_credit_note_date date, p_source_ref text, p_amount numeric, p_contra_revenue_account_id uuid, p_receivable_account_id uuid, p_lines jsonb, p_hpp_account_id uuid, p_finished_good_account_id uuid, p_return_credit_liability_account_id uuid → uuid | 0056_goods_received_not_invoiced.sql |
| `create_counterparty` | p_name text, p_role text, p_contact text, p_payment_term_days integer, p_member_username text → uuid | 0072_promotion_programs.sql |
| `create_deposit` | p_type text, p_counterparty_id uuid, p_deposit_date date, p_source_ref text, p_amount numeric, p_cash_account_id uuid, p_deposit_account_id uuid → uuid | 0017_deposits_schema.sql |
| `create_goods_issue` | p_customer_id uuid, p_invoice_date date, p_description text, p_source_ref text, p_credit_lines jsonb, p_receivable_account_id uuid, p_lines jsonb, p_hpp_account_id uuid, p_finished_good_account_id uuid, p_apply_tax boolean → uuid | 0079_diskon_manual_sales_order.sql |
| `create_goods_receipt` | p_bill_id uuid, p_receipt_date date, p_delivery_note_ref text, p_lines jsonb, p_inventory_account_id uuid, p_order_id uuid, p_discount_amount numeric → uuid | 0071_barang_masuk_gratis.sql |
| `create_journal_entry` | p_entry_date date, p_description text, p_source_ref text, p_lines jsonb → uuid | 0071_barang_masuk_gratis.sql |
| `create_journal_entry_from_preset` | p_preset_id uuid, p_entry_date date, p_description text, p_source_ref text, p_line_amounts jsonb → uuid | 0032_preset_journal_entries_schema.sql |
| `create_order` | p_direction text, p_counterparty_id uuid, p_order_date date, p_expected_date date, p_source_ref text, p_lines jsonb → uuid | 0079_diskon_manual_sales_order.sql |
| `create_pos_sale` SD | p_sale_date date, p_source_ref text, p_customer_id uuid, p_cash_account_id uuid, p_revenue_account_id uuid, p_hpp_account_id uuid, p_finished_good_account_id uuid, p_lines jsonb, p_extra_credit_lines jsonb, p_apply_tax boolean, p_manual_discount numeric, p_payment_method text, p_cash_tendered numeric, p_change_given numeric → uuid | 0072_promotion_programs.sql |
| `create_production_order` | p_bom_header_id uuid, p_qty_produced numeric, p_production_date date, p_source_ref text, p_finished_good_debit_account_id uuid, p_raw_material_credit_account_id uuid → uuid | 0058_hapus_alur_barang_masuk_tanpa_tagihan.sql |
| `create_transaction` | p_type text, p_counterparty_id uuid, p_date date, p_description text, p_source_ref text, p_lines jsonb, p_control_account_id uuid, p_apply_tax boolean, p_supplier_document_ref text, p_discount_amount numeric → uuid | 0045_item_discount_rules_schema.sql |
| `credit_notes_no_over_return` |  → trigger | 0061_batalkan_retur_supplier.sql |
| `credit_notes_sync_transaction_status` |  → trigger | 0019_returns_schema.sql |
| `credit_notes_type_matches_transaction` |  → trigger | 0019_returns_schema.sql |
| `delete_account` SD | p_account_id uuid → text | 0003_journal_entry_schema.sql |
| `delete_counterparty` SD | p_counterparty_id uuid → text | 0004_counterparty_schema.sql |
| `delete_item` SD | p_item_id uuid → text | 0005_items_schema.sql |
| `deposit_applications_guard` |  → trigger | 0017_deposits_schema.sql |
| `deposit_applications_sync_deposit_status` |  → trigger | 0017_deposits_schema.sql |
| `deposit_forfeitures_guard` |  → trigger | 0017_deposits_schema.sql |
| `deposit_forfeitures_sync_deposit_status` |  → trigger | 0017_deposits_schema.sql |
| `deposit_refunds_guard` |  → trigger | 0017_deposits_schema.sql |
| `deposit_refunds_sync_deposit_status` |  → trigger | 0017_deposits_schema.sql |
| `deposit_remaining` | p_deposit_id uuid → numeric | 0017_deposits_schema.sql |
| `deposits_block_edit_delete_or_sync` |  → trigger | 0017_deposits_schema.sql |
| `deposits_set_defaults` |  → trigger | 0017_deposits_schema.sql |
| `ensure_master_has_all_roles` SD |  → trigger | 0002_coa_schema.sql |
| `forfeit_deposit` | p_deposit_id uuid, p_amount numeric, p_forfeiture_date date, p_source_ref text, p_deposit_account_id uuid, p_offset_account_id uuid → uuid | 0017_deposits_schema.sql |
| `generate_document_number` SD | p_doc_type text → text | 0007_document_numbering_schema.sql |
| `generate_item_barcode` SD | p_item_id uuid → text | 0049_item_scan_code_and_default_sale_unit.sql |
| `generate_item_unit_barcode` SD | p_unit_id uuid → text | 0005_items_schema.sql |
| `goods_note_is_active` | p_goods_note_id uuid → boolean | 0070_hapus_logic_data_lama.sql |
| `goods_note_lines_cost_fields_guard` |  → trigger | 0018_goods_notes_schema.sql |
| `goods_note_lines_no_over_fulfill` |  → trigger | 0056_goods_received_not_invoiced.sql |
| `goods_note_lines_order_direction_guard` |  → trigger | 0018_goods_notes_schema.sql |
| `goods_note_lines_sync_order_status` |  → trigger | 0018_goods_notes_schema.sql |
| `goods_note_lines_sync_transaction_status` |  → trigger | 0018_goods_notes_schema.sql |
| `goods_notes_inbound_from_bill_guard` |  → trigger | 0070_hapus_logic_data_lama.sql |
| `goods_notes_order_direction_guard` |  → trigger | 0018_goods_notes_schema.sql |
| `goods_notes_sync_transaction_status` |  → trigger | 0018_goods_notes_schema.sql |
| `goods_receipt_stock_share` | p_goods_note_id uuid, p_item_id uuid, p_qty_on_hand numeric → numeric | 0060_koreksi_salah_input.sql |
| `grn_prorate_discount` | p_lines jsonb, p_header_discount numeric → numeric[] | 0056_goods_received_not_invoiced.sql |
| `handle_new_user_role_assignment` SD |  → trigger | 0002_coa_schema.sql |
| `inventory_add_stock` | p_item_id uuid, p_qty numeric, p_unit_cost numeric → void | 0058_hapus_alur_barang_masuk_tanpa_tagihan.sql |
| `inventory_restore_stock` | p_item_id uuid, p_qty numeric, p_unit_cost numeric → void | 0058_hapus_alur_barang_masuk_tanpa_tagihan.sql |
| `item_units_clear_default_on_price_null` |  → trigger | 0049_item_scan_code_and_default_sale_unit.sql |
| `item_units_guard_promo_conversion_factor` |  → trigger | 0072_promotion_programs.sql |
| `items_sync_base_unit_label` |  → trigger | 0068_sync_base_unit_label.sql |
| `journal_entries_block_retroactive_into_closed_period` |  → trigger | 0025_financial_reports_schema.sql |
| `journal_entries_sync_reversal_status` SD |  → trigger | 0024_pos_schema.sql |
| `journal_lines_balance_check` |  → trigger | 0003_journal_entry_schema.sql |
| `journal_lines_leaf_only` |  → trigger | 0003_journal_entry_schema.sql |
| `list_app_users` SD |  → TABLE(user_id uuid, email text, roles text[], user_created_at timestamptz) | 0002_coa_schema.sql |
| `order_line_manual_discount_share` | p_order_line_id uuid, p_qty numeric → numeric | 0079_diskon_manual_sales_order.sql |
| `order_lines_sync_order_status` |  → trigger | 0014_orders_schema.sql |
| `orders_block_edit_delete_or_cancel` |  → trigger | 0014_orders_schema.sql |
| `orders_counterparty_direction_guard` |  → trigger | 0014_orders_schema.sql |
| `orders_sync_status_on_cancel` |  → trigger | 0014_orders_schema.sql |
| `payment_rounding_unit` | p_payment_method text → numeric | 0054_payment_rounding.sql |
| `payments_sync_transaction_status` |  → trigger | 0016_payments_schema.sql |
| `payments_type_matches_transaction` |  → trigger | 0016_payments_schema.sql |
| `preview_unit_correction` | p_item_id uuid, p_lines jsonb → jsonb | 0075_koreksi_satuan_terpandu.sql |
| `promotion_program_covers_item` | p_program_id uuid, p_item_id uuid → boolean | 0072_promotion_programs.sql |
| `promotion_program_customers_guard` |  → trigger | 0072_promotion_programs.sql |
| `promotion_program_discounts_fill_min_qty_base` |  → trigger | 0072_promotion_programs.sql |
| `promotion_program_is_eligible` | p_program_id uuid, p_customer_id uuid, p_on date → boolean | 0072_promotion_programs.sql |
| `promotion_program_prices_all_units_check` |  → trigger | 0074_program_price_all_units.sql |
| `promotion_programs_audience_immutable` |  → trigger | 0072_promotion_programs.sql |
| `purchase_returned_qty` | p_bill_id uuid, p_item_id uuid → numeric | 0070_hapus_logic_data_lama.sql |
| `recompute_deposit_status` SD | p_deposit_id uuid → void | 0017_deposits_schema.sql |
| `recompute_order_status` SD | p_order_id uuid → void | 0056_goods_received_not_invoiced.sql |
| `recompute_transaction_status` SD | p_transaction_id uuid → void | 0070_hapus_logic_data_lama.sql |
| `record_payment` | p_type text, p_counterparty_id uuid, p_payment_date date, p_amount numeric, p_source_ref text, p_payment_method text, p_control_account_id uuid, p_transaction_id uuid → uuid | 0054_payment_rounding.sql |
| `record_stock_opname` | p_opname_date date, p_source_ref text, p_lines jsonb, p_shortage_expense_account_id uuid, p_surplus_revenue_account_id uuid → uuid | 0071_barang_masuk_gratis.sql |
| `refund_deposit` | p_deposit_id uuid, p_amount numeric, p_refund_date date, p_source_ref text, p_deposit_account_id uuid, p_cash_account_id uuid → uuid | 0017_deposits_schema.sql |
| `refund_return_credit` | p_credit_id uuid, p_amount numeric, p_entry_date date, p_source_ref text, p_return_credit_account_id uuid, p_cash_account_id uuid → uuid | 0061_batalkan_retur_supplier.sql |
| `release_ap_bill_pool` | p_bill_id uuid, p_kind text, p_amount numeric, p_release_date date, p_source_ref text → uuid | 0057_tagihan_dulu_barang_menyusul.sql |
| `remove_whitelist_entry` SD | p_whitelist_id uuid → void | 0002_coa_schema.sql |
| `report_account_balances_between` | p_start_date date, p_end_date date, p_exclude_entry_ids uuid[] → TABLE(account_id uuid, debit numeric, credit numeric) | 0042_report_account_balances_rpc.sql |
| `report_account_balances_up_to` | p_as_of date → TABLE(account_id uuid, debit numeric, credit numeric) | 0042_report_account_balances_rpc.sql |
| `report_account_ledger_opening_balance` | p_account_id uuid, p_as_of date, p_before_offset integer → TABLE(debit numeric, credit numeric) | 0044_report_account_ledger_opening_balance_rpc.sql |
| `report_cash_flow_investing_financing` | p_start_date date, p_end_date date → TABLE(investing numeric, financing numeric) | 0043_report_cash_flow_investing_financing_rpc.sql |
| `report_item_flow` | p_from date, p_to date → TABLE(item_id uuid, item_name text, uom text, item_type text, opening numeric, current_qty numeric, breakdown jsonb) | 0067_report_item_flow.sql |
| `report_item_movement_opening_balance` | p_item_id uuid, p_as_of date, p_before_offset integer → numeric | 0023_inventory_ledger_schema.sql |
| `report_sales_purchase_monthly` | p_from date, p_to date → TABLE(month date, sales_goods numeric, discount numeric, sales_return numeric, hpp numeric, hpp_returned numeric, purchases numeric, purchase_return numeric) | 0066_report_sales_purchase_monthly.sql |
| `resolve_program_discount` | p_program_id uuid, p_item_id uuid, p_qty numeric, p_amount numeric, p_total_qty numeric → numeric | 0072_promotion_programs.sql |
| `return_credit_refund_is_active` | p_refund_id uuid → boolean | 0062_batalkan_pencairan_saldo_retur.sql |
| `return_credit_refunds_guard` |  → trigger | 0020_return_credits_schema.sql |
| `return_credit_remaining` | p_credit_id uuid → numeric | 0062_batalkan_pencairan_saldo_retur.sql |
| `return_credits_sync_transaction_status` |  → trigger | 0020_return_credits_schema.sql |
| `return_credits_type_matches_credit_note` |  → trigger | 0020_return_credits_schema.sql |
| `return_is_active` | p_return_id uuid → boolean | 0061_batalkan_retur_supplier.sql |
| `return_lines_no_over_return_inbound` |  → trigger | 0019_returns_schema.sql |
| `return_lines_no_over_return_outbound` |  → trigger | 0057_tagihan_dulu_barang_menyusul.sql |
| `returns_block_cancelled_transaction` |  → trigger | 0052_cancel_goods_receipt.sql |
| `reverse_journal_entry` | p_original_entry_id uuid, p_entry_date date, p_source_ref text → uuid | 0003_journal_entry_schema.sql |
| `revise_goods_receipt` | p_goods_note_id uuid, p_receipt_date date, p_delivery_note_ref text, p_lines jsonb, p_discount_amount numeric, p_reason text, p_entry_date date → uuid | 0071_barang_masuk_gratis.sql |
| `sales_returned_qty` | p_invoice_id uuid, p_item_id uuid → numeric | 0070_hapus_logic_data_lama.sql |
| `set_item_default_sale_unit` SD | p_unit_id uuid → void | 0049_item_scan_code_and_default_sale_unit.sql |
| `set_updated_at` |  → trigger | 0001_extensions_and_shared_functions.sql |
| `set_user_roles` SD | p_user_id uuid, p_roles text[] → void | 0002_coa_schema.sql |
| `transaction_active_payments` | p_transaction_id uuid, p_type text → numeric | 0060_koreksi_salah_input.sql |
| `transactions_block_edit_delete_or_sync` |  → trigger | 0034_fix_transactions_immutable_trigger.sql |
| `unit_correction_plan` | p_item_id uuid, p_lines jsonb → jsonb | 0076_koreksi_satuan_abaikan_batal.sql |
| `unit_correction_replay` | p_item_id uuid, p_lines jsonb → TABLE(r_seq integer, r_movement_id uuid, r_date date, r_label text, r_ref text, r_kind text, r_goods_note_line_id uuid, r_stock_opname_line_id uuid, r_old_qty numeric, r_new_qty numeric, r_value_effect numeric, r_run_qty numeric, r_run_avg numeric, r_hpp_booked numeric, r_negative boolean) | 0077_koreksi_satuan_urutan_rantai_koreksi.sql |
| `void_pos_transaction` | p_transaction_id uuid, p_entry_date date, p_source_ref text → uuid | 0060_koreksi_salah_input.sql |
