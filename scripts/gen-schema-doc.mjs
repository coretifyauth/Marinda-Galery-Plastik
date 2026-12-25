// Generate docs/schema.md -- peta struktur objek database saat ini (tabel, kolom, FK, CHECK, view, fungsi), diambil
// langsung dari database LOKAL (Docker) yang sudah `supabase migration up`. Karena lokal = live setelah push, file ini
// mewakili skema live tanpa perlu membaca file migration satu per satu.
//
// Jalankan dari root repo:  node scripts/gen-schema-doc.mjs
// Wajib dijalankan ulang setiap kali ada migration baru (lalu commit docs/schema.md bersama migration-nya).
import { execFileSync } from "node:child_process";
import { readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const root = process.cwd();
const projectId = /project_id\s*=\s*"([^"]+)"/.exec(readFileSync(join(root, "supabase/config.toml"), "utf8"))[1];
const container = `supabase_db_${projectId}`;

function q(sql) {
  const out = execFileSync("docker", ["exec", "-i", container, "psql", "-U", "postgres", "-d", "postgres", "-X", "-q", "-At"], {
    input: `select coalesce(json_agg(t), '[]') from (${sql}) t;`,
    encoding: "utf8",
    maxBuffer: 64 * 1024 * 1024,
  });
  return JSON.parse(out.trim());
}

const tables = q(`
  select c.relname as name, obj_description(c.oid) as comment,
         (select count(*) from pg_policy p where p.polrelid = c.oid) as policies
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'r' order by c.relname`);

const columns = q(`
  select c.table_name, c.column_name, c.ordinal_position,
         case when c.data_type = 'USER-DEFINED' then c.udt_name
              when c.data_type = 'numeric' and c.numeric_precision is not null then 'numeric(' || c.numeric_precision || ',' || c.numeric_scale || ')'
              when c.data_type = 'ARRAY' then c.udt_name
              else c.data_type end as type,
         c.is_nullable = 'NO' as not_null, c.column_default as dflt
  from information_schema.columns c
  join pg_class k on k.relname = c.table_name and k.relkind = 'r'
  join pg_namespace n on n.oid = k.relnamespace and n.nspname = 'public'
  where c.table_schema = 'public' order by c.table_name, c.ordinal_position`);

const constraints = q(`
  select rel.relname as table_name, con.conname as name, con.contype as type,
         pg_get_constraintdef(con.oid) as def,
         (select string_agg(a.attname, ',' order by a.attnum) from pg_attribute a
           where a.attrelid = con.conrelid and a.attnum = any(con.conkey)) as cols,
         frel.relname as ref_table
  from pg_constraint con
  join pg_class rel on rel.oid = con.conrelid
  join pg_namespace n on n.oid = rel.relnamespace
  left join pg_class frel on frel.oid = con.confrelid
  where n.nspname = 'public' and con.contype in ('p','f','u','c')
  order by rel.relname, con.contype, con.conname`);

const views = q(`
  select c.relname as name, c.relkind = 'm' as materialized,
         (select string_agg(a.attname, ', ' order by a.attnum) from pg_attribute a
           where a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped) as cols
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('v','m') order by c.relname`);

const functions = q(`
  select p.proname as name, pg_get_function_identity_arguments(p.oid) as args,
         pg_get_function_result(p.oid) as result, p.prosecdef as secdef
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  left join pg_depend d on d.objid = p.oid and d.deptype = 'e'
  where n.nspname = 'public' and d.objid is null and p.prokind = 'f'
  order by p.proname, args`);

const triggers = q(`
  select c.relname as table_name, t.tgname as name, p.proname as fn
  from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace
  join pg_proc p on p.oid = t.tgfoid
  where n.nspname = 'public' and not t.tgisinternal order by c.relname, t.tgname`);

// Migration terakhir yang (re)definisi tiap fungsi/view -- satu-satunya file yang perlu dibuka untuk melihat isinya.
const migDir = join(root, "supabase/migrations");
const migFiles = readdirSync(migDir).filter((f) => f.endsWith(".sql")).sort();
const migText = migFiles.map((f) => [f, readFileSync(join(migDir, f), "utf8").toLowerCase()]);
function latestMigration(kind, name) {
  const re = new RegExp(`create\\s+(or\\s+replace\\s+)?${kind}\\s+(public\\.)?${name}\\b`);
  let found = null;
  for (const [f, text] of migText) if (re.test(text)) found = f;
  return found;
}

const by = (arr, key) => arr.reduce((m, r) => ((m[r[key]] ??= []).push(r), m), {});
const colsBy = by(columns, "table_name");
const conBy = by(constraints, "table_name");
const trgBy = by(triggers, "table_name");

const shortDefault = (d) => {
  if (d == null) return "";
  if (d.startsWith("nextval(")) return "serial";
  return d.replace(/::[a-z ]+(\[\])?/g, "").replace(/^'(.*)'$/, "$1").slice(0, 40);
};
const shortType = (t) =>
  t
    .replaceAll("timestamp with time zone", "timestamptz")
    .replaceAll("timestamp without time zone", "timestamp")
    .replaceAll("character varying", "varchar");
const esc = (s) => String(s ?? "").replace(/\|/g, "\\|").replace(/\n/g, " ");

const lines = [];
lines.push("# Schema — struktur database saat ini (auto-generated)");
lines.push("");
lines.push(
  `> **Jangan diedit manual.** Dibuat oleh \`node scripts/gen-schema-doc.mjs\` dari database lokal setelah migration terakhir (\`${migFiles.at(-1)}\`). Lokal = live setelah \`db push\`. Untuk isi fungsi/view, buka HANYA migration yang tertulis di kolom "Definisi terakhir" — jangan baca folder migrations seluruhnya.`
);
lines.push("");
lines.push(`Ringkasan: ${tables.length} tabel, ${views.length} view, ${functions.length} fungsi. Semua di schema \`public\`, RLS aktif (kolom "Policy" = jumlah policy).`);
lines.push("");
lines.push("Notasi kolom: `*` = NOT NULL, `PK`, `→ tabel` = foreign key, `= x` = default.");
lines.push("");
lines.push("## Tabel");
lines.push("");

for (const t of tables) {
  const cons = conBy[t.name] ?? [];
  const pk = new Set((cons.find((c) => c.type === "p")?.cols ?? "").split(","));
  const fk = {};
  for (const c of cons.filter((c) => c.type === "f")) if (!c.cols.includes(",")) fk[c.cols] = c.ref_table;
  lines.push(`### ${t.name}${t.policies ? ` · Policy ${t.policies}` : ""}`);
  if (t.comment) lines.push(`_${esc(t.comment)}_`);
  lines.push("");
  const cols = (colsBy[t.name] ?? []).map((c) => {
    const tags = [];
    if (pk.has(c.column_name)) tags.push("PK");
    if (fk[c.column_name]) tags.push(`→ ${fk[c.column_name]}`);
    const d = shortDefault(c.dflt);
    if (d && !pk.has(c.column_name)) tags.push(`= ${d}`);
    return `\`${c.column_name}${c.not_null ? "*" : ""}\` ${shortType(c.type)}${tags.length ? ` (${tags.join(", ")})` : ""}`;
  });
  lines.push(cols.join(" · "));
  const extra = cons.filter((c) => c.type === "c" || c.type === "u" || (c.type === "f" && c.cols.includes(",")));
  if (extra.length) {
    lines.push("");
    for (const c of extra) {
      const label = c.type === "c" ? "CHECK" : c.type === "u" ? "UNIQUE" : "FK";
      lines.push(`- ${label}: \`${esc(c.def.replace(/^CHECK /, ""))}\``);
    }
  }
  const trg = trgBy[t.name];
  if (trg) lines.push(`- Trigger: ${trg.map((x) => `\`${x.name}\` → ${x.fn}()`).join(", ")}`);
  lines.push("");
}

lines.push("## View");
lines.push("");
lines.push("| View | Kolom | Definisi terakhir |");
lines.push("|---|---|---|");
for (const v of views) {
  lines.push(`| \`${v.name}\`${v.materialized ? " (materialized)" : ""} | ${esc(v.cols)} | ${latestMigration(v.materialized ? "materialized\\s+view" : "view", v.name) ?? "-"} |`);
}
lines.push("");
lines.push("## Fungsi / RPC");
lines.push("");
lines.push("`SD` = security definer. Panggil dari app via `supabase.rpc(nama, {...})`.");
lines.push("");
lines.push("| Fungsi | Argumen → hasil | Definisi terakhir |");
lines.push("|---|---|---|");
for (const f of functions) {
  lines.push(`| \`${f.name}\`${f.secdef ? " SD" : ""} | ${esc(shortType(f.args))} → ${esc(shortType(f.result))} | ${latestMigration("function", f.name) ?? "-"} |`);
}
lines.push("");

writeFileSync(join(root, "docs/schema.md"), lines.join("\n"), "utf8");
console.log(`docs/schema.md: ${tables.length} tabel, ${views.length} view, ${functions.length} fungsi`);
