#!/usr/bin/env node
// Offline Forever Quest Tips compiler (reads local QuestieDB_Forever + APR/Routes/Forever + APR enUS locale).
// Usage: node tools/build_quest_tips.mjs [--min-level 45] [--max-level 60]

import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const CHRONO_ROOT = path.resolve(__dirname, "..");
const ADDONS_ROOT = path.resolve(CHRONO_ROOT, "..");
const QUESTIEDB_TOC = path.join(ADDONS_ROOT, "QuestieDB", "QuestieDB_Forever.toc");
const APR_LOCALE_PATH = path.join(ADDONS_ROOT, "APR", "APR-Core", "locales", "enUS.lua");
const APR_FOREVER_ROUTES_DIR = path.join(ADDONS_ROOT, "APR", "Routes", "Forever");
const OUT_PATH = path.join(CHRONO_ROOT, "Data", "QuestTips_Forever.lua");

function parseArgs(argv) {
    let minLevel = 45;
    let maxLevel = 60;
    for (let i = 2; i < argv.length; i++) {
        if (argv[i] === "--min-level" && argv[i + 1]) {
            minLevel = Number(argv[++i]);
        } else if (argv[i] === "--max-level" && argv[i + 1]) {
            maxLevel = Number(argv[++i]);
        }
    }
    return { minLevel, maxLevel };
}

// Minimal RFC 8949 CBOR decoder matching build_forever_graph.mjs
function decodeCBOR(buf) {
    let offset = 0;

    function readUInt(n) {
        let val = 0;
        for (let i = 0; i < n; i++) val = val * 256 + buf[offset++];
        return val;
    }

    function readBigUInt64() {
        const hi = buf.readUInt32BE(offset);
        const lo = buf.readUInt32BE(offset + 4);
        offset += 8;
        const combined = hi * 4294967296 + lo;
        return Number.isSafeInteger(combined) ? combined : Number(BigInt(hi) * 4294967296n + BigInt(lo));
    }

    function readArg(info) {
        if (info < 24) return info;
        if (info === 24) return buf[offset++];
        if (info === 25) return readUInt(2);
        if (info === 26) {
            const v = buf.readUInt32BE(offset);
            offset += 4;
            return v;
        }
        if (info === 27) return readBigUInt64();
        throw new Error(`Unsupported CBOR length info: ${info} at ${offset}`);
    }

    function decodeFloat16(u16) {
        const exp = (u16 & 0x7c00) >> 10;
        const frac = u16 & 0x03ff;
        const sign = (u16 & 0x8000) ? -1 : 1;
        if (exp === 0) return sign * Math.pow(2, -14) * (frac / 1024);
        if (exp === 0x1f) return frac ? NaN : sign * Infinity;
        return sign * Math.pow(2, exp - 15) * (1 + frac / 1024);
    }

    function readValue() {
        const initial = buf[offset++];
        const major = initial >> 5;
        const info = initial & 0x1f;
        if (major === 0) return readArg(info);
        if (major === 1) return -1 - readArg(info);
        if (major === 2 || major === 3) {
            if (info === 31) {
                const chunks = [];
                while (buf[offset] !== 0xff) chunks.push(Buffer.from(readValue()));
                offset++;
                return major === 2 ? Buffer.concat(chunks) : Buffer.concat(chunks).toString("utf8");
            }
            const len = readArg(info);
            const sub = buf.subarray(offset, offset + len);
            offset += len;
            return major === 2 ? sub : sub.toString("utf8");
        }
        if (major === 4) {
            const arr = [];
            if (info === 31) {
                while (buf[offset] !== 0xff) arr.push(readValue());
                offset++;
                return arr;
            }
            const len = readArg(info);
            for (let i = 0; i < len; i++) arr.push(readValue());
            return arr;
        }
        if (major === 5) {
            const obj = {};
            if (info === 31) {
                while (buf[offset] !== 0xff) {
                    const k = readValue();
                    obj[k] = readValue();
                }
                offset++;
                return obj;
            }
            const len = readArg(info);
            for (let i = 0; i < len; i++) {
                const k = readValue();
                obj[k] = readValue();
            }
            return obj;
        }
        if (major === 6) {
            readArg(info);
            return readValue();
        }
        if (major === 7) {
            if (info === 20) return false;
            if (info === 21) return true;
            if (info === 22) return null;
            if (info === 23) return undefined;
            if (info === 24) return buf[offset++];
            if (info === 25) {
                const u16 = buf.readUInt16BE(offset);
                offset += 2;
                return decodeFloat16(u16);
            }
            if (info === 26) {
                const v = buf.readFloatBE(offset);
                offset += 4;
                return v;
            }
            if (info === 27) {
                const v = buf.readDoubleBE(offset);
                offset += 8;
                return v;
            }
        }
        throw new Error(`Unsupported CBOR major=${major} info=${info} at ${offset}`);
    }

    return readValue();
}

function parseTocMetadata(tocPath) {
    const raw = fs.readFileSync(tocPath, "utf8");
    const kv = Object.create(null);
    for (const line of raw.split(/\r?\n/)) {
        if (!line.startsWith("## X-")) continue;
        const sep = line.indexOf(": ", 3);
        if (sep === -1) continue;
        kv[line.slice(3, sep)] = line.slice(sep + 2);
    }

    function getStored(key) {
        const val = kv[key];
        if (!val) return null;
        if (val.charCodeAt(0) !== 126) return val;
        const m = val.match(/^~(\d+)~$/);
        if (!m) return val;
        const parts = Number(m[1]);
        let acc = "";
        for (let i = 1; i <= parts; i++) {
            const p = kv[`${key}-${i}`];
            if (!p) throw new Error(`Missing chunk ${key}-${i}`);
            acc += p;
        }
        return acc;
    }

    function decodeField(key, compressed = false) {
        const stored = getStored(key);
        if (!stored) return null;
        let bytes = Buffer.from(stored, "base64");
        if (compressed) bytes = zlib.inflateSync(bytes);
        return decodeCBOR(bytes);
    }

    return { kv, decodeField };
}

function parseAprLocale(localePath) {
    const map = new Map();
    if (!fs.existsSync(localePath)) return map;
    const raw = fs.readFileSync(localePath, "utf8");
    for (const line of raw.split(/\r?\n/)) {
        const m = line.match(/^\s*L\["([^"]+)"\]\s*=\s*"((?:[^"\\]|\\.)*)"/);
        if (m) {
            const val = m[2].replace(/\\"/g, '"').replace(/\\\\/g, "\\").replace(/\\n/g, " ");
            map.set(m[1], val);
        }
    }
    return map;
}

function walkLuaFiles(dir) {
    const out = [];
    if (!fs.existsSync(dir)) return out;
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
        const p = path.join(dir, entry.name);
        if (entry.isDirectory()) out.push(...walkLuaFiles(p));
        else if (entry.name.endsWith(".lua")) out.push(p);
    }
    return out;
}

function extractBalancedBlock(text, openBraceIdx) {
    let depth = 0;
    let inStr = null;
    for (let i = openBraceIdx; i < text.length; i++) {
        const ch = text[i];
        if (inStr) {
            if (ch === "\\") {
                i++;
            } else if (ch === inStr) {
                inStr = null;
            }
            continue;
        }
        if (ch === '"' || ch === "'") {
            inStr = ch;
            continue;
        }
        if (ch === "-" && text[i + 1] === "-") {
            const nl = text.indexOf("\n", i);
            if (nl === -1) return null;
            i = nl;
            continue;
        }
        if (ch === "{") depth++;
        else if (ch === "}") {
            depth--;
            if (depth === 0) return { block: text.slice(openBraceIdx, i + 1), end: i + 1 };
        }
    }
    return null;
}

const BOILERPLATE_PATTERNS = [
    /^fly to\b/i,
    /^use hearthstone/i,
    /^set hearthstone/i,
    /^take the boat/i,
    /^take the zeppelin/i,
    /^go to\b/i,
    /^run to\b/i,
    /^walk to\b/i,
    /^skip\b/i,
    /^pick up\b/i,
    /^turn in\b/i,
    /^hand in\b/i,
];

function isBoilerplateExtraLine(text) {
    const clean = text.trim().toLowerCase();
    if (!clean || clean.length < 4) return true;
    return BOILERPLATE_PATTERNS.some((re) => re.test(clean));
}

function parseAprForeverRoutes(routesDir, localeMap) {
    const aprTipsByQuest = new Map(); // qid -> { useItems: Set, emotes: Set, extraLines: Set, buyItems: Set, hasGossip: bool }
    function ensureBucket(qid) {
        let b = aprTipsByQuest.get(qid);
        if (!b) {
            b = { useItems: new Set(), emotes: new Set(), extraLines: new Set(), buyItems: new Set(), hasGossip: false };
            aprTipsByQuest.set(qid, b);
        }
        return b;
    }

    for (const file of walkLuaFiles(routesDir)) {
        const text = fs.readFileSync(file, "utf8");
        const stepsMatch = text.match(/\bsteps\s*=\s*\{/);
        if (!stepsMatch) continue;
        const stepsBrace = text.indexOf("{", stepsMatch.index);
        const stepsBlockObj = extractBalancedBlock(text, stepsBrace);
        if (!stepsBlockObj) continue;

        const body = stepsBlockObj.block;
        let idx = 1;
        while (idx < body.length - 1) {
            const ch = body[idx];
            if (ch === "{") {
                const res = extractBalancedBlock(body, idx);
                if (!res) break;
                idx = res.end;
                const step = res.block;

                const qids = new Set();
                for (const keyRe of [
                    /\bPickUp\s*=\s*\{([^}]*)\}/g,
                    /\bDone\s*=\s*\{([^}]*)\}/g,
                    /\bIsQuestOnQuest\s*=\s*(\d+)/g,
                    /\bQpart\s*=\s*\{([\s\S]*?)\}/g,
                ]) {
                    let km;
                    while ((km = keyRe.exec(step)) !== null) {
                        const inner = km[1];
                        if (keyRe.source.includes("Qpart")) {
                            const bracketMatches = inner.matchAll(/\[(\d+)\]/g);
                            for (const bm of bracketMatches) qids.add(Number(bm[1]));
                        } else {
                            for (const nm of inner.matchAll(/\b(\d{2,6})\b/g)) qids.add(Number(nm[1]));
                        }
                    }
                }
                if (qids.size === 0) continue;

                const useItems = [];
                const useRe = /\bUseItem\s*=\s*(\{[^}]*\}|\d+)/g;
                let um;
                while ((um = useRe.exec(step)) !== null) {
                    for (const nm of um[1].matchAll(/\b(\d{2,6})\b/g)) useItems.push(Number(nm[1]));
                }

                const emotes = [];
                const emRe = /\bEmote\s*=\s*"([^"]+)"/g;
                let em;
                while ((em = emRe.exec(step)) !== null) emotes.push(em[1]);

                const extraLines = [];
                const exRe = /\bExtraLineText\s*=\s*(\{[^}]*\}|"[^"]*")/g;
                let exm;
                while ((exm = exRe.exec(step)) !== null) {
                    for (const sm of exm[1].matchAll(/"([^"]+)"/g)) {
                        const rawKey = sm[1];
                        const resolved = localeMap.get(rawKey) || (rawKey.includes(" ") ? rawKey : rawKey.replace(/_/g, " ").toLowerCase());
                        if (!isBoilerplateExtraLine(resolved)) extraLines.push(resolved);
                    }
                }

                const buyItems = [];
                const buyRe = /\bBuyMerchant\s*=\s*\{([^}]*)\}/g;
                let bm;
                while ((bm = buyRe.exec(step)) !== null) {
                    const itemMatch = bm[1].match(/\bitemID\s*=\s*(\d+)|^\s*(\d+)/);
                    if (itemMatch) buyItems.push(Number(itemMatch[1] || itemMatch[2]));
                }

                const hasGossip = /\bGossipOptionIDs\s*=/.test(step);

                if (useItems.length || emotes.length || extraLines.length || buyItems.length || hasGossip) {
                    for (const qid of qids) {
                        const b = ensureBucket(qid);
                        for (const id of useItems) b.useItems.add(id);
                        for (const e of emotes) b.emotes.add(e);
                        for (const l of extraLines) b.extraLines.add(l);
                        for (const bi of buyItems) b.buyItems.add(bi);
                        if (hasGossip) b.hasGossip = true;
                    }
                }
            } else {
                idx++;
            }
        }
    }
    return aprTipsByQuest;
}

const ACTION_KEYWORD_RE = /\b(use|speak|talk|find|cave|inside|tree|parachute|beneath|summit|combine|place|plant|escort|protect|defend|drink|disguise|summon|signal|flare|torch|shrine|altar|crystal|ruins|camp|tower|mine|crater|lake|river|island|bridge|tunnel|ledge|cliff|corpse|chest|crate|vial|jar|key|scroll|book|totem|horn|whistle|yeti|north|south|east|west|foothills|gorge|thicket|sanctuary|barrow|den|underwater|click|scare|locate|search|look for|slain|aboard|behind|enter|climb|interact|drop|drops)\b/i;

function cleanText(raw) {
    if (!raw) return "";
    return String(raw)
        .replace(/\|c[0-9a-fA-F]{8}/g, "")
        .replace(/\|r/g, "")
        .replace(/\$B/gi, " ")
        .replace(/\$N/gi, "<player>")
        .replace(/\$C/gi, "<class>")
        .replace(/\$R/gi, "<race>")
        .replace(/[\r\n\t]+/g, " ")
        .replace(/\s+/g, " ")
        .trim();
}

function truncateTip(str, maxLen = 140) {
    if (str.length <= maxLen) return str;
    const cut = str.slice(0, maxLen - 3);
    const lastSpace = cut.lastIndexOf(" ");
    if (lastSpace >= maxLen * 0.6) return cut.slice(0, lastSpace).trimEnd() + "...";
    return cut.trimEnd() + "...";
}

function escapeLuaStr(s) {
    return s
        .replace(/\\/g, "\\\\")
        .replace(/"/g, '\\"')
        .replace(/\r/g, "")
        .replace(/\n/g, " ");
}

function main() {
    const { minLevel, maxLevel } = parseArgs(process.argv);
    const { kv, decodeField } = parseTocMetadata(QUESTIEDB_TOC);
    const questIds = decodeField("X-Quest-IDS", true);
    if (!Array.isArray(questIds)) throw new Error("Failed to decode X-Quest-IDS");

    const localeMap = parseAprLocale(APR_LOCALE_PATH);
    const aprTipsByQuest = parseAprForeverRoutes(APR_FOREVER_ROUTES_DIR, localeMap);

    const itemCache = new Map();
    const npcCache = new Map();
    const objCache = new Map();

    function getItemInfo(id) {
        if (itemCache.has(id)) return itemCache.get(id);
        const s = decodeField(`X-Item-${id}-S`, false);
        const name = (s && typeof s["1"] === "string" && s["1"]) || null;
        const npcs = kv[`X-Item-${id}-2`] ? decodeField(`X-Item-${id}-2`, false) : null;
        const objs = kv[`X-Item-${id}-3`] ? decodeField(`X-Item-${id}-3`, false) : null;
        const info = { name, npcs: Array.isArray(npcs) ? npcs : [], objs: Array.isArray(objs) ? objs : [] };
        itemCache.set(id, info);
        return info;
    }

    function getNpcName(id) {
        if (npcCache.has(id)) return npcCache.get(id);
        const s = decodeField(`X-Npc-${id}-S`, false);
        const name = (s && typeof s["1"] === "string" && s["1"]) || null;
        npcCache.set(id, name);
        return name;
    }

    function getObjName(id) {
        if (objCache.has(id)) return objCache.get(id);
        const s = decodeField(`X-Object-${id}-S`, false);
        const name = (s && typeof s["1"] === "string" && s["1"]) || null;
        objCache.set(id, name);
        return name;
    }

    const tips = new Map();
    let eligibleCount = 0;

    for (const rawId of questIds) {
        const qid = Number(rawId);
        if (!(qid > 0)) continue;
        const s = decodeField(`X-Quest-${qid}-S`, false);
        if (!s || typeof s !== "object") continue;

        const qMinL = typeof s["4"] === "number" ? s["4"] : 1;
        const qLvl = typeof s["5"] === "number" ? s["5"] : qMinL;
        const effectiveLvl = Math.max(qLvl, qMinL);
        if (effectiveLvl < minLevel || effectiveLvl > maxLevel) continue;
        eligibleCount++;

        const questName = typeof s["1"] === "string" ? s["1"] : "";
        const apr = aprTipsByQuest.get(qid);
        const parts = [];
        const seenLower = new Set();
        function pushPart(p) {
            const c = cleanText(p);
            if (!c || c.length < 3) return;
            const lc = c.toLowerCase();
            for (const prev of seenLower) {
                if (prev.includes(lc) || lc.includes(prev)) return;
            }
            seenLower.add(lc);
            parts.push(c);
        }

        // 1. APR Route Hints (UseItem, Emote, ExtraLineText, BuyMerchant)
        if (apr) {
            for (const e of apr.emotes) pushPart(`Use /${e}`);
            for (const itemId of apr.useItems) {
                const it = getItemInfo(itemId);
                if (it.name) pushPart(`Use [${it.name}] from bags`);
            }
            for (const line of apr.extraLines) pushPart(line);
            for (const itemId of apr.buyItems) {
                const it = getItemInfo(itemId);
                if (it.name) pushPart(`Buy [${it.name}] from vendor`);
            }
        }

        // 2. QuestieDB ExtraObjectives (-29), TriggerEnd (-9), Source/Required Items (s[11], -14, -15)
        const extra29 = decodeField(`X-Quest-${qid}-29`, false);
        if (Array.isArray(extra29)) {
            for (const entry of extra29) {
                if (Array.isArray(entry) && typeof entry[2] === "string") {
                    pushPart(entry[2]);
                }
            }
        }

        const trigger9 = decodeField(`X-Quest-${qid}-9`, false);
        if (Array.isArray(trigger9) && typeof trigger9[0] === "string") {
            pushPart(trigger9[0]);
        }

        const srcItemIds = new Set();
        if (typeof s["11"] === "number" && s["11"] > 0) srcItemIds.add(s["11"]);
        const f14 = decodeField(`X-Quest-${qid}-14`, false);
        if (typeof f14 === "number" && f14 > 0) srcItemIds.add(f14);
        const f15 = decodeField(`X-Quest-${qid}-15`, false);
        if (Array.isArray(f15)) {
            for (const iid of f15) {
                if (typeof iid === "number" && iid > 0) srcItemIds.add(iid);
            }
        }
        for (const iid of srcItemIds) {
            const it = getItemInfo(iid);
            if (it.name) pushPart(`Use [${it.name}]`);
        }

        // 3. Distilled ObjectivesText (-8) & Drop/Object source hints (-10)
        const raw8 = decodeField(`X-Quest-${qid}-8`, false);
        if (Array.isArray(raw8) && raw8.length > 0) {
            const nonEmpty = raw8.map((l) => cleanText(l)).filter(Boolean);
            const joined8 = nonEmpty.join(" — ");
            if (joined8 && ACTION_KEYWORD_RE.test(joined8)) {
                pushPart(joined8);
            }
        }

        const raw10 = decodeField(`X-Quest-${qid}-10`, false);
        if (raw10 && typeof raw10 === "object") {
            const itemsList = Array.isArray(raw10) ? raw10[2] : (raw10["3"] || raw10[3]);
            if (Array.isArray(itemsList)) {
                const sourceLabels = [];
                const sourceSeen = new Set();
                for (const entry of itemsList) {
                    const iid = Array.isArray(entry) ? Number(entry[0]) : Number(entry);
                    if (!(iid > 0)) continue;
                    const it = getItemInfo(iid);
                    if (it.objs.length > 0) {
                        for (const oid of it.objs.slice(0, 2)) {
                            const oname = getObjName(Number(oid));
                            if (oname && (!it.name || !it.name.toLowerCase().includes(oname.toLowerCase()))) {
                                const lbl = `Loot from ${oname}`;
                                if (!sourceSeen.has(lbl)) {
                                    sourceSeen.add(lbl);
                                    sourceLabels.push(lbl);
                                }
                            }
                        }
                    } else if (it.npcs.length > 0 && it.npcs.length <= 4) {
                        const names = [];
                        for (const nid of it.npcs.slice(0, 2)) {
                            const nname = getNpcName(Number(nid));
                            if (nname && (!it.name || !it.name.toLowerCase().includes(nname.toLowerCase()))
                                && (!questName || !questName.toLowerCase().includes(nname.toLowerCase()))) {
                                names.push(nname);
                            }
                        }
                        if (names.length > 0) {
                            const lbl = `Drops from ${names.join(", ")}`;
                            if (!sourceSeen.has(lbl)) {
                                sourceSeen.add(lbl);
                                sourceLabels.push(lbl);
                            }
                        }
                    }
                    if (sourceLabels.length >= 2) break;
                }
                for (const sl of sourceLabels) pushPart(sl);
            }
        }

        if (parts.length === 0 && apr && apr.hasGossip) {
            pushPart("Speak with NPC (select dialogue option)");
        }

        if (parts.length > 0) {
            const combined = truncateTip(parts.join(" | "), 140);
            tips.set(qid, combined);
        }
    }

    const sortedIds = [...tips.keys()].sort((a, b) => a - b);
    const lines = [
        `-- Auto-generated Forever lvl ${minLevel}-${maxLevel} Quest Tips (${sortedIds.length} tips from QuestieDB_Forever + APR).`,
        "local _, CR = ...",
        "CR = CR or _G.ChronoRoute",
        "",
        "CR.QuestTips = CR.QuestTips or {}",
        "local T = {}",
        "CR.QuestTips.forever = T",
        "",
    ];
    for (const qid of sortedIds) {
        lines.push(`T[${qid}] = "${escapeLuaStr(tips.get(qid))}"`);
    }
    lines.push("");

    fs.mkdirSync(path.dirname(OUT_PATH), { recursive: true });
    fs.writeFileSync(OUT_PATH, lines.join("\n"), "utf8");

    console.log(`Compiled ${sortedIds.length} tips out of ${eligibleCount} lvl ${minLevel}-${maxLevel} Forever quests -> ${OUT_PATH}`);
    for (const sampleId of [5086, 5163, 91754, 92094, 92702]) {
        console.log(`  [${sampleId}] = ${tips.get(sampleId) || "(none)"}`);
    }
}

main();
