// Fails when a Greek string passed to tr("...") has no entry in a translation file.
// The Greek text is the key, so editing the Greek silently breaks every language;
// this makes that a build error instead. Usage: node scripts/check-translations.mjs
// Strings that are known to be untranslated can go in scripts/translations-baseline.json
// (run with --update-baseline to rewrite it); only NEW missing strings fail.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const src = path.join(root, "Muse/Sources");
const i18n = path.join(root, "Muse/Resources/i18n");
const baselineFile = path.join(root, "scripts/translations-baseline.json");
const greek = /[\u0370-\u03FF\u1F00-\u1FFF]/;

const BS = String.fromCharCode(92); // backslash

// Reads a Swift string literal starting at code[i] === '"'. Returns its runtime text
// (interpolations become "{}", like the template keys) and the index after it.
function readString(code, i) {
  let s = "";
  i++;
  while (i < code.length && code[i] !== '"' && code[i] !== "\n") {
    if (code[i] === BS) {
      const n = code[i + 1];
      if (n === "(") {
        i = skipExpr(code, i + 2) ;
        s += "{}";
        continue;
      }
      s += n === "n" ? "\n" : n === "t" ? "\t" : n;
      i += 2;
      continue;
    }
    s += code[i++];
  }
  return [s, i + 1];
}

// Skips a balanced expression up to its closing ")" (strings inside handled); returns index after it.
function skipExpr(code, i, collect) {
  let depth = 1;
  while (i < code.length && depth > 0) {
    const c = code[i];
    if (c === '"') {
      const [s, j] = readString(code, i);
      if (collect) collect.push(s);
      i = j;
      continue;
    }
    if (c === "(") depth++;
    else if (c === ")") depth--;
    i++;
  }
  return i;
}

// Every tr( ... ) call and the string literals directly inside it (also in ternaries).
function trStrings(code) {
  const out = [];
  const re = /\btr\(/g;
  let m;
  while ((m = re.exec(code))) {
    const found = [];
    skipExpr(code, m.index + m[0].length, found);
    const line = code.slice(0, m.index).split("\n").length;
    for (const s of found) if (greek.test(s)) out.push({ s, line });
  }
  return out;
}

const uses = new Map(); // key -> first "file:line"
for (const f of fs.readdirSync(src).filter((f) => f.endsWith(".swift")).sort()) {
  const code = fs.readFileSync(path.join(src, f), "utf8");
  if (f === "I18n.swift") continue;
  for (const { s, line } of trStrings(code)) if (!uses.has(s)) uses.set(s, `Muse/Sources/${f}:${line}`);
}

const langs = fs.readdirSync(i18n).filter((f) => f.endsWith(".json")).map((f) => f.slice(0, -5)).sort();
const tables = Object.fromEntries(langs.map((l) => [l, JSON.parse(fs.readFileSync(path.join(i18n, `${l}.json`), "utf8"))]));

// Same idea as capture() in I18n.swift: the fixed parts appear in order, first at the start, last at the end.
function matchesTemplate(parts, s) {
  if (!s.startsWith(parts[0]) || !s.endsWith(parts[parts.length - 1])) return false;
  let pos = parts[0].length;
  for (const p of parts.slice(1, -1)) {
    const j = s.indexOf(p, pos);
    if (j < 0) return false;
    pos = j + p.length;
  }
  return pos <= s.length - parts[parts.length - 1].length;
}

function translated(table, key) {
  if (key in table) return true;
  if (!key.includes("{}")) {
    // a literal can still match a {} template key, as tr() does at runtime
    return Object.keys(table).some((k) => k.includes("{}") && matchesTemplate(k.split("{}"), key));
  }
  return false;
}

const missing = {};
for (const l of langs) missing[l] = [...uses.keys()].filter((k) => !translated(tables[l], k)).sort();

if (process.argv.includes("--update-baseline")) {
  fs.writeFileSync(baselineFile, JSON.stringify(missing, null, 2) + "\n");
  console.log(`Baseline written: ${Object.entries(missing).map(([l, v]) => `${l} ${v.length}`).join(", ")}`);
  process.exit(0);
}

const baseline = fs.existsSync(baselineFile) ? JSON.parse(fs.readFileSync(baselineFile, "utf8")) : {};
let failed = 0;
for (const l of langs) {
  const known = new Set(baseline[l] || []);
  for (const k of missing[l].filter((k) => !known.has(k))) {
    console.log(`::error file=${uses.get(k).replace(/:\d+$/, "")},line=${uses.get(k).split(":").pop()}::Missing ${l}.json translation for ${JSON.stringify(k)}`);
    failed++;
  }
}
console.log(`${uses.size} Greek strings in tr(); ${langs.join("/")} checked. ${failed ? failed + " missing" : "All translated (or in the baseline)."}`);
process.exit(failed ? 1 : 0);
