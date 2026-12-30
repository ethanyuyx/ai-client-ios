import { mkdir, open, readdir, readFile, realpath, stat, writeFile } from "node:fs/promises";
import { createConnection } from "node:net";
import { homedir, tmpdir } from "node:os";
import { basename, dirname, extname, isAbsolute, join, relative, resolve, sep } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { fileURLToPath } from "node:url";

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const MAX_TEXT_BYTES = 2 * 1024 * 1024;
const MAX_TEXT_PREVIEW_BYTES = 512 * 1024;
const MAX_IMAGE_BYTES = 10 * 1024 * 1024;
const MAX_EMBEDDED_ASSET_BYTES = 5 * 1024 * 1024;
const MAX_EMBEDDED_ASSETS = 16;
const MAX_ARTIFACT_ENTRIES = 300;
const MAX_ARTIFACT_DEPTH = 4;
const MAX_TRANSCRIPT_FILE_BYTES = 32 * 1024 * 1024;
const MAX_ENTRY_TEXT_CHARS = 8000;
const MAX_TOOL_OUTPUT_CHARS = 4000;

export function resolveAgyProfileDir(explicitDir) {
  const candidate =
    (typeof explicitDir === "string" && explicitDir.trim()) ||
    process.env.PIER_AGY_APP_HOME?.trim() ||
    join(homedir(), ".gemini", "antigravity");
  return candidate;
}

function makeError(code, message, status = 400) {
  const err = new Error(message);
  err.code = code;
  err.status = status;
  return err;
}

function isValidUuid(value) {
  return typeof value === "string" && UUID_RE.test(value.trim());
}

/**
 * Decode a protobuf text-format double-quoted string literal (handles \n, \t, \", \\, and octal UTF-8 \347\262\227).
 */
export function decodePbtxtString(raw) {
  const bytes = [];
  let i = 0;
  while (i < raw.length) {
    const ch = raw[i];
    if (ch !== "\\") {
      const codePoint = raw.codePointAt(i);
      const charStr = String.fromCodePoint(codePoint);
      for (const b of Buffer.from(charStr, "utf8")) bytes.push(b);
      i += charStr.length;
      continue;
    }
    i += 1;
    if (i >= raw.length) break;
    const esc = raw[i];
    if (esc >= "0" && esc <= "7") {
      let oct = esc;
      if (i + 1 < raw.length && raw[i + 1] >= "0" && raw[i + 1] <= "7") {
        oct += raw[i + 1];
        i += 1;
        if (i + 1 < raw.length && raw[i + 1] >= "0" && raw[i + 1] <= "7") {
          oct += raw[i + 1];
          i += 1;
        }
      }
      bytes.push(parseInt(oct, 8) & 0xff);
      i += 1;
      continue;
    }
    switch (esc) {
      case "n":
        bytes.push(0x0a);
        break;
      case "r":
        bytes.push(0x0d);
        break;
      case "t":
        bytes.push(0x09);
        break;
      case "\\":
        bytes.push(0x5c);
        break;
      case '"':
        bytes.push(0x22);
        break;
      case "'":
        bytes.push(0x27);
        break;
      case "x": {
        const hex = raw.slice(i + 1, i + 3);
        if (/^[0-9a-fA-F]{2}$/.test(hex)) {
          bytes.push(parseInt(hex, 16));
          i += 2;
        }
        break;
      }
      default:
        for (const b of Buffer.from(esc, "utf8")) bytes.push(b);
        break;
    }
    i += 1;
  }
  return Buffer.from(bytes).toString("utf8");
}

/**
 * Parse Antigravity annotations/<id>.pbtxt for title, side_question_cascade_ids and side_question_titles.
 */
export function parsePbtxtAnnotation(content) {
  const result = {
    title: "",
    sideQuestionIds: [],
    sideQuestionTitles: new Map(),
  };
  if (typeof content !== "string" || !content.trim()) return result;

  const titleMatch = /(?:^|\s)title\s*:\s*"((?:\\.|[^"\\])*)"/.exec(content);
  if (titleMatch) {
    result.title = decodePbtxtString(titleMatch[1]).trim();
  }

  const idRe = /(?:^|\s)side_question_cascade_ids\s*:\s*"((?:\\.|[^"\\])*)"/g;
  const seenIds = new Set();
  for (const m of content.matchAll(idRe)) {
    const id = decodePbtxtString(m[1]).trim();
    if (isValidUuid(id) && !seenIds.has(id)) {
      seenIds.add(id);
      result.sideQuestionIds.push(id);
    }
  }

  const mapEntryRe =
    /(?:^|\s)side_question_titles\s*:?\s*\{([^}]*)\}/g;
  for (const m of content.matchAll(mapEntryRe)) {
    const body = m[1];
    const kMatch = /\bkey\s*:\s*"((?:\\.|[^"\\])*)"/.exec(body);
    const vMatch = /\bvalue\s*:\s*"((?:\\.|[^"\\])*)"/.exec(body);
    if (kMatch) {
      const key = decodePbtxtString(kMatch[1]).trim();
      const value = vMatch ? decodePbtxtString(vMatch[1]).trim() : "";
      if (isValidUuid(key)) {
        result.sideQuestionTitles.set(key, value);
        if (!seenIds.has(key)) {
          seenIds.add(key);
          result.sideQuestionIds.push(key);
        }
      }
    }
  }

  return result;
}

async function readAnnotation(profileDir, conversationId) {
  const p = join(profileDir, "annotations", `${conversationId}.pbtxt`);
  try {
    const raw = await readFile(p, "utf8");
    return parsePbtxtAnnotation(raw);
  } catch {
    return { title: "", sideQuestionIds: [], sideQuestionTitles: new Map() };
  }
}

async function findTranscriptFile(profileDir, conversationId) {
  const logsDir = join(profileDir, "brain", conversationId, ".system_generated", "logs");
  for (const filename of ["transcript_full.jsonl", "transcript.jsonl"]) {
    const fullPath = join(logsDir, filename);
    try {
      const info = await stat(fullPath);
      if (info.isFile() && info.size > 0) {
        return { path: fullPath, sizeBytes: info.size, updatedAt: info.mtime.toISOString() };
      }
    } catch {
      // try next
    }
  }
  return null;
}

function normalizeTimestamp(raw) {
  if (raw === null || raw === undefined || raw === "") return undefined;
  if (typeof raw === "number" && Number.isFinite(raw)) {
    const ms = raw > 1e12 ? raw : raw * 1000;
    const d = new Date(ms);
    return Number.isNaN(d.getTime()) ? undefined : d.toISOString();
  }
  const str = String(raw).trim();
  if (!str) return undefined;
  // SQLite datetime strings like "2026-12-28 22:45:17.123 +0000 UTC" or ISO
  const cleaned = str.replace(/\s+UTC$/i, "Z").replace(/^(\d{4}-\d{2}-\d{2})\s+(\d{2}:\d{2}:\d{2})/, "$1T$2");
  const d = new Date(cleaned);
  return Number.isNaN(d.getTime()) ? str : d.toISOString();
}

function clipText(str, maxChars) {
  if (typeof str !== "string") return "";
  if (str.length <= maxChars) return str;
  return `${str.slice(0, maxChars)}\n… (已截断，共 ${str.length} 字符)`;
}

/**
 * Extract clean user prompt text (and any @[Quote] text blocks from <ADDITIONAL_METADATA>)
 * from Antigravity USER_INPUT wrapper tags, converting @[Quote] into standard Markdown `> ...` quotes.
 */
export function extractQuotesFromMetadata(raw) {
  if (typeof raw !== "string") return [];
  const metaMatch = /<ADDITIONAL_METADATA>([\s\S]*?)<\/ADDITIONAL_METADATA>/i.exec(raw);
  if (!metaMatch) return [];
  const meta = metaMatch[1];
  const quotes = [];
  const re = /@\[Quote\] is a \[Text Block\]:\r?\n([\s\S]*?)(?=\r?\n@\[|\r?\nThe user has uploaded |$)/g;
  for (const m of meta.matchAll(re)) {
    const q = (m[1] || "").trim();
    if (q) quotes.push(q);
  }
  return quotes;
}

export function cleanUserInputContent(raw) {
  if (typeof raw !== "string") return "";
  let body = "";
  const reqMatch = /<USER_REQUEST>\s*([\s\S]*?)\s*<\/USER_REQUEST>/i.exec(raw);
  if (reqMatch) {
    body = reqMatch[1].trim();
  } else {
    body = raw
      .replace(/<ADDITIONAL_METADATA>[\s\S]*?<\/ADDITIONAL_METADATA>/gi, "")
      .replace(/<USER_SETTINGS_CHANGE>[\s\S]*?<\/USER_SETTINGS_CHANGE>/gi, "")
      .trim();
  }
  const quotes = extractQuotesFromMetadata(raw);
  if (quotes.length > 0) {
    body = body.replace(/@\[Quote\]\s*/g, "").trim();
    const quoteMd = quotes
      .map((q) =>
        q
          .split(/\r?\n/)
          .map((line) => `> ${line}`)
          .join("\n")
      )
      .join("\n>\n");
    return body ? `${quoteMd}\n\n${body}` : quoteMd;
  }
  return body;
}

function customSideChatsRegistryPath(profileDir) {
  return join(profileDir, "sidecar_data", "ai-pier", "side_chats.json");
}

async function readCustomSideChats(profileDir, parentNativeId) {
  try {
    const raw = await readFile(customSideChatsRegistryPath(profileDir), "utf8");
    const parsed = JSON.parse(raw);
    const list = parsed?.byParent?.[parentNativeId];
    return Array.isArray(list) ? list.filter((item) => item && isValidUuid(item.id)) : [];
  } catch {
    return [];
  }
}

async function appendCustomSideChat(profileDir, parentNativeId, entry) {
  const filePath = customSideChatsRegistryPath(profileDir);
  let data = { version: 1, byParent: {} };
  try {
    const raw = await readFile(filePath, "utf8");
    const parsed = JSON.parse(raw);
    if (parsed && typeof parsed === "object" && parsed.byParent && typeof parsed.byParent === "object") {
      data = parsed;
    }
  } catch {
    // create fresh
  }
  const list = Array.isArray(data.byParent[parentNativeId]) ? data.byParent[parentNativeId] : [];
  if (!list.some((x) => x && x.id === entry.id)) {
    list.unshift(entry);
  }
  data.byParent[parentNativeId] = list;
  await mkdir(dirname(filePath), { recursive: true, mode: 0o700 });
  await writeFile(filePath, JSON.stringify(data, null, 2), { mode: 0o600 });
}

function defaultBridgeSocketCandidates(profileDir) {
  return [
    process.env.PIER_AGY_APP_BRIDGE_SOCKET?.trim(),
    join(profileDir, "sidecar_data", "ai-pier", "data", "bridge.sock"),
    join(profileDir, "sidecar_data", "ai-pier-bridge", "bridge", "data", "bridge.sock"),
  ].filter(Boolean);
}

function sendBridgeUdsRequest(socketPath, payload, timeoutMs = 2000) {
  return new Promise((resolveReq, rejectReq) => {
    const socket = createConnection(socketPath);
    let buffer = "";
    let settled = false;
    const finish = (fn) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      socket.destroy();
      fn();
    };
    const timer = setTimeout(() => {
      finish(() => rejectReq(makeError("bridge_timeout", "Antigravity Sidecar 响应超时。", 504)));
    }, timeoutMs);
    timer.unref();
    socket.once("error", (err) => finish(() => rejectReq(err)));
    socket.once("connect", () => {
      try {
        socket.write(`${JSON.stringify(payload)}\n`);
      } catch (err) {
        finish(() => rejectReq(err));
      }
    });
    socket.setEncoding("utf8");
    socket.on("data", (chunk) => {
      buffer += chunk;
      const nl = buffer.indexOf("\n");
      if (nl < 0) return;
      const line = buffer.slice(0, nl).trim();
      try {
        const parsed = JSON.parse(line);
        finish(() => resolveReq(parsed));
      } catch {
        finish(() => rejectReq(makeError("bridge_invalid_json", "Sidecar 返回无效 JSON。", 502)));
      }
    });
    socket.once("end", () => {
      if (settled) return;
      const line = buffer.trim();
      if (!line) {
        finish(() => rejectReq(makeError("bridge_closed", "Sidecar 提前断开。", 502)));
        return;
      }
      try {
        const parsed = JSON.parse(line);
        finish(() => resolveReq(parsed));
      } catch {
        finish(() => rejectReq(makeError("bridge_invalid_json", "Sidecar 返回无效 JSON。", 502)));
      }
    });
  });
}

export async function probeAgySidecar(profileDir) {
  for (const sock of defaultBridgeSocketCandidates(profileDir)) {
    try {
      const res = await sendBridgeUdsRequest(sock, { op: "health" }, 800);
      if (res && res.ok === true && res.canSend) {
        return { available: true, canSend: true, socketPath: sock };
      }
    } catch {
      // try next candidate
    }
  }
  return {
    available: false,
    canSend: false,
    reason: "需在 Antigravity 中启用 AI Pier Bridge Sidecar 后才可向 Side Chat 发送消息。",
  };
}

function summarizeToolArgs(name, args) {
  if (!args || typeof args !== "object") return "";
  for (const key of ["toolSummary", "CommandLine", "Path", "query", "Prompt", "Role", "Uri", "Message", "focus"]) {
    const v = args[key];
    if (typeof v === "string" && v.trim()) {
      const oneLine = v.trim().replace(/\s+/g, " ");
      return oneLine.length > 140 ? `${oneLine.slice(0, 140)}…` : oneLine;
    }
  }
  try {
    const json = JSON.stringify(args);
    return json.length > 140 ? `${json.slice(0, 140)}…` : json;
  } catch {
    return "";
  }
}

function classifyFile(filePath) {
  const base = basename(filePath);
  const lowerBase = base.toLowerCase();
  const ext = extname(filePath).toLowerCase();
  if (ext === ".md" || ext === ".markdown") {
    return { kind: "markdown", mimeType: "text/markdown" };
  }
  if (ext === ".svg") {
    return { kind: "svg", mimeType: "image/svg+xml" };
  }
  if ([".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp", ".ico", ".tiff", ".tif", ".heic"].includes(ext)) {
    const mimeMap = {
      ".png": "image/png",
      ".jpg": "image/jpeg",
      ".jpeg": "image/jpeg",
      ".webp": "image/webp",
      ".gif": "image/gif",
      ".bmp": "image/bmp",
      ".ico": "image/x-icon",
      ".tiff": "image/tiff",
      ".tif": "image/tiff",
      ".heic": "image/heic",
    };
    return { kind: "image", mimeType: mimeMap[ext] || "application/octet-stream" };
  }
  if (ext === ".pdf") {
    return { kind: "pdf", mimeType: "application/pdf" };
  }
  if (
    [
      ".swift",
      ".ts",
      ".tsx",
      ".js",
      ".jsx",
      ".mjs",
      ".cjs",
      ".py",
      ".go",
      ".rs",
      ".cs",
      ".java",
      ".kt",
      ".rb",
      ".php",
      ".lua",
      ".r",
      ".c",
      ".cpp",
      ".cc",
      ".cxx",
      ".h",
      ".hpp",
      ".m",
      ".mm",
      ".sh",
      ".zsh",
      ".bash",
      ".fish",
      ".sql",
      ".graphql",
      ".gql",
      ".proto",
      ".json",
      ".jsonl",
      ".yaml",
      ".yml",
      ".toml",
      ".ini",
      ".cfg",
      ".conf",
      ".xml",
      ".plist",
      ".html",
      ".htm",
      ".css",
      ".scss",
      ".less",
      ".vue",
      ".svelte",
      ".diff",
      ".patch",
      ".pbtxt",
    ].includes(ext) ||
    ["makefile", "dockerfile", "podfile", "gemfile", "rakefile", "cmakelists.txt"].includes(lowerBase)
  ) {
    return { kind: "code", mimeType: ext === ".json" ? "application/json" : "text/plain" };
  }
  if ([".txt", ".log", ".csv", ".tsv", ".gitignore", ".gitattributes", ".editorconfig"].includes(ext) || lowerBase === "license" || lowerBase === "readme") {
    return { kind: "text", mimeType: "text/plain" };
  }
  return { kind: "binary", mimeType: "application/octet-stream" };
}

function classifyCategory(relPath) {
  const parts = relPath.split("/");
  if (parts[0] === "scratch") return "scratch";
  if (parts[0] === ".user_uploaded") return "uploaded";
  return "artifact";
}

function loadSubagentRows(profileDir, rootNativeId) {
  const dbPath = join(profileDir, "conversation_summaries.db");
  let db;
  try {
    db = new DatabaseSync(dbPath, { readOnly: true });
    const cols = new Set(
      db
        .prepare("PRAGMA table_info(conversation_summaries)")
        .all()
        .map((r) => String(r.name))
    );
    const selectCols = [
      "conversation_id",
      "parent_conversation_id",
      "title",
      "preview",
      "status",
      "nesting_depth",
      "not_fully_idle",
      "COALESCE(killed, 0) AS killed",
      "last_modified_time",
    ];
    if (cols.has("agent_name")) selectCols.push("agent_name");
    if (cols.has("step_count")) selectCols.push("step_count");

    const stmt = db.prepare(
      `SELECT ${selectCols.join(", ")}
         FROM conversation_summaries
        WHERE parent_conversation_id = ?
        ORDER BY last_modified_time DESC`
    );

    const visited = new Set([rootNativeId]);
    const queue = [rootNativeId];
    const collected = [];

    while (queue.length > 0 && collected.length < 100) {
      const parentId = queue.shift();
      const rows = stmt.all(parentId);
      for (const row of rows) {
        const cid = String(row.conversation_id || "").trim();
        if (!cid || visited.has(cid)) continue;
        visited.add(cid);
        collected.push(row);
        if (Number(row.nesting_depth ?? 1) < 8) {
          queue.push(cid);
        }
      }
    }
    return collected;
  } catch {
    return [];
  } finally {
    try {
      db?.close();
    } catch {
      // ignore
    }
  }
}

async function extractSubagentSnippet(transcriptPath) {
  let handle;
  try {
    handle = await open(transcriptPath, "r");
    const buf = Buffer.alloc(6144);
    const { bytesRead } = await handle.read(buf, 0, buf.length, 0);
    const text = buf.subarray(0, bytesRead).toString("utf8");
    for (const line of text.split(/\r?\n/)) {
      const trimmed = line.trim();
      if (!trimmed) continue;
      let obj;
      try {
        obj = JSON.parse(trimmed);
      } catch {
        continue;
      }
      if ((obj.type === "SYSTEM_MESSAGE" || obj.type === "USER_INPUT") && typeof obj.content === "string") {
        let raw = obj.content;
        const contentIdx = raw.indexOf("content=");
        if (contentIdx >= 0) {
          raw = raw.slice(contentIdx + "content=".length);
        }
        let s = raw
          .replace(/^The following is a[\s\S]*?pay attention to\.\s*/i, "")
          .replace(/<[^>]+>/g, " ")
          .replace(/\[[^\]]+\]\s*/g, " ")
          .replace(/\s+/g, " ")
          .trim();
        if (s.length > 0) {
          return s.length > 72 ? `${s.slice(0, 72)}…` : s;
        }
      }
    }
  } catch {
    // ignore
  } finally {
    try {
      await handle?.close();
    } catch {
      // ignore
    }
  }
  return "";
}

async function listArtifacts(profileDir, nativeId) {
  const brainDir = join(profileDir, "brain", nativeId);
  let rootReal;
  try {
    rootReal = await realpath(brainDir);
    const info = await stat(rootReal);
    if (!info.isDirectory()) return [];
  } catch {
    return [];
  }

  const items = [];
  const metaCache = new Map();
  // BFS so top-level artifacts are always collected before large scratch/sandbox subdirectories
  const queue = [{ dir: rootReal, depth: 0 }];

  while (queue.length > 0 && items.length < MAX_ARTIFACT_ENTRIES) {
    const { dir: currentDir, depth } = queue.shift();
    if (depth > MAX_ARTIFACT_DEPTH) continue;

    let entries;
    try {
      entries = await readdir(currentDir, { withFileTypes: true });
    } catch {
      continue;
    }

    for (const entry of entries) {
      if (entry.isFile() && entry.name.endsWith(".metadata.json")) {
        const targetName = entry.name.slice(0, -".metadata.json".length);
        const fullMeta = join(currentDir, entry.name);
        try {
          const parsed = JSON.parse(await readFile(fullMeta, "utf8"));
          metaCache.set(join(currentDir, targetName), {
            summary: typeof parsed.summary === "string" ? parsed.summary.trim() : undefined,
            userFacing: typeof parsed.userFacing === "boolean" ? parsed.userFacing : undefined,
            updatedAt: typeof parsed.updatedAt === "string" ? parsed.updatedAt : undefined,
          });
        } catch {
          // ignore malformed metadata
        }
      }
    }

    const subdirs = [];
    for (const entry of entries) {
      if (items.length >= MAX_ARTIFACT_ENTRIES) break;
      if (entry.name === ".system_generated" || entry.name === ".DS_Store" || entry.name === "browser_sandbox") continue;
      if (entry.name.endsWith(".metadata.json")) continue;

      const fullPath = join(currentDir, entry.name);
      const rel = relative(rootReal, fullPath).split(sep).join("/");
      if (!rel || rel.startsWith("..")) continue;

      if (entry.isDirectory()) {
        subdirs.push(fullPath);
      } else if (entry.isFile()) {
        let info;
        try {
          info = await stat(fullPath);
        } catch {
          continue;
        }
        const { kind, mimeType } = classifyFile(entry.name);
        const category = classifyCategory(rel);
        const meta = metaCache.get(fullPath);
        items.push({
          relPath: rel,
          name: entry.name,
          category,
          kind,
          mimeType,
          sizeBytes: info.size,
          updatedAt: meta?.updatedAt || info.mtime.toISOString(),
          summary: meta?.summary || undefined,
          userFacing: meta?.userFacing ?? (category === "artifact" && kind === "markdown"),
        });
      }
    }

    if (depth + 1 <= MAX_ARTIFACT_DEPTH) {
      for (const sd of subdirs) {
        queue.push({ dir: sd, depth: depth + 1 });
      }
    }
  }

  const categoryOrder = { artifact: 0, scratch: 1, uploaded: 2 };
  items.sort((a, b) => {
    const ca = categoryOrder[a.category] ?? 9;
    const cb = categoryOrder[b.category] ?? 9;
    if (ca !== cb) return ca - cb;
    if (a.userFacing !== b.userFacing) return a.userFacing ? -1 : 1;
    return String(b.updatedAt || "").localeCompare(String(a.updatedAt || ""));
  });

  return items;
}

export async function getAgyOverview(profileDir, nativeId) {
  if (!isValidUuid(nativeId)) {
    throw makeError("invalid_native_id", "无效的 Antigravity 会话 ID。", 400);
  }

  const [annotation, customSideChats] = await Promise.all([
    readAnnotation(profileDir, nativeId),
    readCustomSideChats(profileDir, nativeId),
  ]);

  const mergedSideItems = [];
  const seenSideIds = new Set();
  for (const item of customSideChats) {
    if (!seenSideIds.has(item.id)) {
      seenSideIds.add(item.id);
      mergedSideItems.push({ id: item.id, customTitle: item.title || "" });
    }
  }
  for (const sideId of annotation.sideQuestionIds) {
    if (!seenSideIds.has(sideId)) {
      seenSideIds.add(sideId);
      mergedSideItems.push({ id: sideId, customTitle: annotation.sideQuestionTitles.get(sideId) || "" });
    }
  }

  const sideQuestions = await Promise.all(
    mergedSideItems.map(async ({ id: sideId, customTitle }) => {
      const sideAnn = await readAnnotation(profileDir, sideId);
      const transcript = await findTranscriptFile(profileDir, sideId);
      const title =
        customTitle ||
        sideAnn.title ||
        `Side Chat (${sideId.slice(0, 8)})`;
      return {
        id: sideId,
        title,
        updatedAt: transcript?.updatedAt,
        hasTranscript: Boolean(transcript),
        transcriptBytes: transcript?.sizeBytes ?? 0,
      };
    })
  );

  const rawSubagents = loadSubagentRows(profileDir, nativeId);
  const subagents = await Promise.all(
    rawSubagents.map(async (row) => {
      const childId = String(row.conversation_id).trim();
      const childAnn = await readAnnotation(profileDir, childId);
      const transcript = await findTranscriptFile(profileDir, childId);
      const role = typeof row.agent_name === "string" && row.agent_name.trim() ? row.agent_name.trim() : "subagent";
      let rawTitle = (childAnn.title || String(row.title || "") || String(row.preview || "")).trim();
      if (!rawTitle && transcript?.path) {
        rawTitle = await extractSubagentSnippet(transcript.path);
      }
      const title = rawTitle || `${role} (${childId.slice(0, 8)})`;
      const killed = Number(row.killed ?? 0) !== 0;
      const status = String(row.status || "IDLE");
      const running = !killed && (Number(row.not_fully_idle ?? 0) === 1 || status.includes("RUNNING"));
      return {
        id: childId,
        parentId: String(row.parent_conversation_id || nativeId),
        title,
        role,
        status,
        nestingDepth: Number(row.nesting_depth ?? 1),
        running,
        killed,
        stepCount: row.step_count !== undefined ? Number(row.step_count) : undefined,
        updatedAt: normalizeTimestamp(row.last_modified_time) || transcript?.updatedAt,
        hasTranscript: Boolean(transcript),
        transcriptBytes: transcript?.sizeBytes ?? 0,
      };
    })
  );

  const [artifacts, bridgeStatus] = await Promise.all([
    listArtifacts(profileDir, nativeId),
    probeAgySidecar(profileDir),
  ]);

  return {
    nativeId,
    canSendSideQuestion: bridgeStatus.canSend,
    sidecarReason: bridgeStatus.reason || null,
    sideQuestions,
    subagents,
    artifacts,
    counts: {
      sideQuestions: sideQuestions.length,
      subagents: subagents.length,
      artifacts: artifacts.length,
    },
  };
}

export async function readAgyTranscript(profileDir, parentNativeId, targetId, targetKind, options = {}) {
  if (!isValidUuid(parentNativeId) || !isValidUuid(targetId)) {
    throw makeError("invalid_request", "无效的会话或目标 ID。", 400);
  }

  const overview = await getAgyOverview(profileDir, parentNativeId);
  let resolvedKind = targetKind;
  let metaItem = null;

  if (!resolvedKind || resolvedKind === "side_question") {
    const sq = overview.sideQuestions.find((s) => s.id === targetId);
    if (sq) {
      resolvedKind = "side_question";
      metaItem = sq;
    }
  }
  if (!metaItem && (!resolvedKind || resolvedKind === "subagent")) {
    const sa = overview.subagents.find((s) => s.id === targetId);
    if (sa) {
      resolvedKind = "subagent";
      metaItem = sa;
    }
  }
  if (!metaItem) {
    throw makeError("target_not_found", "目标 Side Question 或 Sub-agent 不属于当前会话。", 404);
  }

  const transcript = await findTranscriptFile(profileDir, targetId);
  if (!transcript) {
    return {
      targetId,
      targetKind: resolvedKind,
      title: metaItem.title,
      role: metaItem.role || (resolvedKind === "side_question" ? "side_question" : "subagent"),
      status: metaItem.status || "IDLE",
      running: Boolean(metaItem.running),
      totalEntries: 0,
      truncated: false,
      entries: [],
    };
  }

  if (transcript.sizeBytes > MAX_TRANSCRIPT_FILE_BYTES) {
    throw makeError("transcript_too_large", "对话日志文件超出读取上限。", 413);
  }

  const limit = Math.max(1, Math.min(Number(options.limit) || 200, 500));
  const rawText = await readFile(transcript.path, "utf8");
  const lines = rawText.split(/\r?\n/);
  const parsedEntries = [];

  for (let idx = 0; idx < lines.length; idx += 1) {
    const line = lines[idx].trim();
    if (!line) continue;
    let obj;
    try {
      obj = JSON.parse(line);
    } catch {
      continue;
    }

    const rowType = String(obj.type || "");
    const stepIndex = typeof obj.step_index === "number" ? obj.step_index : idx;
    const at = typeof obj.created_at === "string" ? obj.created_at : undefined;
    const content = typeof obj.content === "string" ? obj.content : "";
    const thinking = typeof obj.thinking === "string" && obj.thinking.trim() ? obj.thinking : undefined;
    const model = typeof obj.model === "string" && obj.model.trim() ? obj.model : undefined;

    if (rowType === "USER_INPUT") {
      if (content.includes("<SYSTEM_MESSAGE>") && !content.includes("<USER_REQUEST>")) {
        parsedEntries.push({
          id: `step-${stepIndex}-s`,
          stepIndex,
          kind: "system",
          at,
          text: clipText(content, MAX_TOOL_OUTPUT_CHARS),
        });
        continue;
      }
      const cleanedUser = cleanUserInputContent(content);
      if (!cleanedUser) continue;
      parsedEntries.push({
        id: `step-${stepIndex}-u`,
        stepIndex,
        kind: "user",
        at,
        text: clipText(cleanedUser, MAX_ENTRY_TEXT_CHARS),
      });
    } else if (rowType === "PLANNER_RESPONSE") {
      const toolCalls = Array.isArray(obj.tool_calls)
        ? obj.tool_calls.map((tc) => ({
            name: String(tc?.name || "tool"),
            summary: summarizeToolArgs(tc?.name, tc?.args),
          }))
        : [];
      if (!content.trim() && !thinking && toolCalls.length === 0) continue;
      parsedEntries.push({
        id: `step-${stepIndex}-a`,
        stepIndex,
        kind: "assistant",
        at,
        model,
        text: content.trim() ? clipText(content, MAX_ENTRY_TEXT_CHARS) : "",
        thinking: thinking ? clipText(thinking, MAX_ENTRY_TEXT_CHARS) : undefined,
        toolCalls: toolCalls.length > 0 ? toolCalls : undefined,
      });
    } else if (rowType === "GENERIC") {
      if (!content.trim()) continue;
      parsedEntries.push({
        id: `step-${stepIndex}-t`,
        stepIndex,
        kind: "tool_result",
        at,
        text: clipText(content, MAX_TOOL_OUTPUT_CHARS),
      });
    } else if (rowType === "SYSTEM_MESSAGE") {
      if (!content.trim()) continue;
      parsedEntries.push({
        id: `step-${stepIndex}-s`,
        stepIndex,
        kind: "system",
        at,
        text: clipText(content, MAX_TOOL_OUTPUT_CHARS),
      });
    } else if (rowType === "CHECKPOINT") {
      parsedEntries.push({
        id: `step-${stepIndex}-c`,
        stepIndex,
        kind: "checkpoint",
        at,
        text: "上下文压缩检查点",
      });
    }
  }

  const totalEntries = parsedEntries.length;
  const truncated = totalEntries > limit;
  const entries = truncated ? parsedEntries.slice(totalEntries - limit) : parsedEntries;
  const isKilledSubagent = resolvedKind === "subagent" && Boolean(metaItem.killed);
  const bridgeStatus = !isKilledSubagent ? await probeAgySidecar(profileDir) : { canSend: false, reason: "该 Sub-agent 已终止，无法继续发送消息。" };

  return {
    targetId,
    targetKind: resolvedKind,
    title: metaItem.title,
    role: metaItem.role || (resolvedKind === "side_question" ? "side_question" : "subagent"),
    status: metaItem.status || "IDLE",
    running: Boolean(metaItem.running),
    canSend: Boolean(bridgeStatus.canSend),
    sidecarReason: bridgeStatus.reason || null,
    updatedAt: transcript.updatedAt,
    totalEntries,
    truncated,
    entries,
  };
}

export async function sendAgySideQuestionMessage(profileDir, parentNativeId, targetId, text, model) {
  if (!isValidUuid(parentNativeId) || !isValidUuid(targetId)) {
    return {
      ok: false,
      code: "invalid_request",
      message: "无效的会话或目标 ID。",
      status: 400,
    };
  }
  const trimmed = typeof text === "string" ? text.trim() : "";
  if (!trimmed) {
    return {
      ok: false,
      code: "invalid_request",
      message: "消息内容不能为空。",
      status: 400,
    };
  }

  const overview = await getAgyOverview(profileDir, parentNativeId);
  const sq = overview.sideQuestions.find((s) => s.id === targetId);
  const sa = overview.subagents.find((s) => s.id === targetId);
  if (!sq && !sa) {
    return {
      ok: false,
      code: "target_not_found",
      message: "目标 Side Chat 或 Sub-agent 不属于当前会话。",
      status: 404,
    };
  }
  if (sa && sa.killed) {
    return {
      ok: false,
      code: "subagent_killed",
      message: "该 Sub-agent 已结束销毁，无法继续发送消息。",
      status: 409,
    };
  }

  const bridge = await probeAgySidecar(profileDir);
  if (!bridge.canSend || !bridge.socketPath) {
    return {
      ok: false,
      code: "sidecar_unavailable",
      message:
        bridge.reason ||
        "需先在 Antigravity 中启用 AI Pier Bridge Sidecar，才可向 Side Chat / Sub-agent 发送消息。",
      status: 409,
    };
  }

  const payload = {
    op: "send",
    conversationId: targetId,
    text: trimmed,
    ...(typeof model === "string" && model.trim() ? { model: model.trim() } : {}),
  };
  let res;
  try {
    res = await sendBridgeUdsRequest(bridge.socketPath, payload, 35_000);
  } catch (err) {
    return {
      ok: false,
      code: err?.code || "bridge_unreachable",
      message: err?.message || "连接 Antigravity Sidecar 失败。",
      status: err?.status || 502,
    };
  }
  if (!res || res.ok !== true) {
    return {
      ok: false,
      code: res?.code || "side_question_send_failed",
      message: res?.message || "发送消息失败。",
      status: res?.status || 502,
    };
  }
  return {
    ok: true,
    targetId,
    conversationId: res.conversationId || targetId,
  };
}

export async function createAgySideChat(profileDir, parentNativeId, options = {}) {
  if (!isValidUuid(parentNativeId)) {
    return {
      ok: false,
      code: "invalid_request",
      message: "无效的父会话 ID。",
      status: 400,
    };
  }
  const question = typeof options.text === "string" ? options.text.trim() : "";
  const quoted = typeof options.quotedText === "string" ? options.quotedText.trim() : "";
  if (!question && !quoted) {
    return {
      ok: false,
      code: "invalid_request",
      message: "Side Chat 问题内容不能为空。",
      status: 400,
    };
  }

  const bridge = await probeAgySidecar(profileDir);
  if (!bridge.canSend || !bridge.socketPath) {
    return {
      ok: false,
      code: "sidecar_unavailable",
      message:
        bridge.reason ||
        "需先在 Antigravity 中启用 AI Pier Bridge Sidecar，才可创建 Side Chat。",
      status: 409,
    };
  }

  const parentAnn = await readAnnotation(profileDir, parentNativeId);
  const rawTitle = (typeof options.title === "string" && options.title.trim()) ||
    (question || quoted).replace(/\s+/g, " ").slice(0, 36);
  const cleanTitle = rawTitle || "Side Chat";

  let fullPrompt = question;
  if (quoted) {
    const quoteBlock = quoted
      .split(/\r?\n/)
      .map((l) => `> ${l}`)
      .join("\n");
    const parentHint = parentAnn.title ? `（摘自会话「${parentAnn.title}」）` : "";
    fullPrompt = question
      ? `${quoteBlock}\n\n${question}${parentHint ? `\n\n${parentHint}` : ""}`
      : `${quoteBlock}\n\n请解释或分析上述内容。`;
  }

  const payload = {
    op: "create",
    title: cleanTitle,
    text: fullPrompt,
    ...(typeof options.model === "string" && options.model.trim() ? { model: options.model.trim() } : {}),
  };

  let res;
  try {
    res = await sendBridgeUdsRequest(bridge.socketPath, payload, 35_000);
  } catch (err) {
    return {
      ok: false,
      code: err?.code || "bridge_unreachable",
      message: err?.message || "连接 Antigravity Sidecar 失败。",
      status: err?.status || 502,
    };
  }
  if (!res || res.ok !== true || !isValidUuid(res.conversationId)) {
    return {
      ok: false,
      code: res?.code || "side_chat_create_failed",
      message: res?.message || "创建 Side Chat 失败。",
      status: res?.status || 502,
    };
  }

  const newId = res.conversationId.trim();
  await appendCustomSideChat(profileDir, parentNativeId, {
    id: newId,
    title: cleanTitle,
    createdAt: new Date().toISOString(),
  });

  return {
    ok: true,
    targetId: newId,
    conversationId: newId,
    title: cleanTitle,
  };
}

export async function readAgyArtifact(profileDir, nativeId, relPath) {
  if (!isValidUuid(nativeId)) {
    throw makeError("invalid_native_id", "无效的 Antigravity 会话 ID。", 400);
  }
  const cleaned = typeof relPath === "string" ? relPath.trim().replace(/^\/+/, "") : "";
  if (!cleaned || isAbsolute(cleaned) || cleaned.includes("\0")) {
    throw makeError("invalid_path", "文档路径无效。", 400);
  }
  const segments = cleaned.split("/");
  if (segments.some((s) => s === "" || s === "." || s === ".." || s === ".system_generated")) {
    throw makeError("invalid_path", "不允许访问该路径。", 403);
  }

  const brainDir = join(profileDir, "brain", nativeId);
  let rootReal;
  try {
    rootReal = await realpath(brainDir);
  } catch {
    throw makeError("artifact_not_found", "当前会话没有 brain 文档目录。", 404);
  }

  const targetCandidate = join(rootReal, ...segments);
  let targetReal;
  try {
    targetReal = await realpath(targetCandidate);
  } catch {
    throw makeError("artifact_not_found", `未找到文档：${cleaned}`, 404);
  }

  const relCheck = relative(rootReal, targetReal);
  if (!relCheck || relCheck.startsWith("..") || isAbsolute(relCheck)) {
    throw makeError("invalid_path", "路径越界，已拒绝读取。", 403);
  }
  if (relCheck.split(sep).includes(".system_generated")) {
    throw makeError("invalid_path", "不允许访问内部系统目录。", 403);
  }

  const info = await stat(targetReal);
  if (!info.isFile()) {
    throw makeError("not_a_file", "目标不是常规文件。", 400);
  }

  const name = basename(targetReal);
  const { kind, mimeType } = classifyFile(name);
  const category = classifyCategory(cleaned);

  let summary;
  try {
    const metaRaw = JSON.parse(await readFile(`${targetReal}.metadata.json`, "utf8"));
    if (typeof metaRaw.summary === "string" && metaRaw.summary.trim()) {
      summary = metaRaw.summary.trim();
    }
  } catch {
    // no sidecar metadata
  }

  if (kind === "image" || kind === "pdf") {
    if (info.size > MAX_IMAGE_BYTES) {
      throw makeError("artifact_too_large", "文件超过 10 MB 预览限制。", 413);
    }
    const buf = await readFile(targetReal);
    return {
      relPath: cleaned,
      resolvedPath: targetReal,
      dirPath: dirname(targetReal),
      name,
      category,
      kind,
      mimeType,
      encoding: "base64",
      content: buf.toString("base64"),
      sizeBytes: info.size,
      updatedAt: info.mtime.toISOString(),
      summary,
      truncated: false,
    };
  }

  if (kind === "svg") {
    if (info.size > MAX_IMAGE_BYTES) {
      throw makeError("artifact_too_large", "SVG 文件超过 10 MB 预览限制。", 413);
    }
    const text = await readFile(targetReal, "utf8");
    return {
      relPath: cleaned,
      resolvedPath: targetReal,
      dirPath: dirname(targetReal),
      name,
      category,
      kind,
      mimeType,
      encoding: "utf8",
      content: text,
      sizeBytes: info.size,
      updatedAt: info.mtime.toISOString(),
      summary,
      truncated: false,
    };
  }

  if (kind === "markdown" || kind === "code" || kind === "text") {
    const allowedRoots = await computeAllowedRoots(profileDir, null);
    if (info.size <= MAX_TEXT_BYTES) {
      const text = await readFile(targetReal, "utf8");
      const embeddedAssets =
        kind === "markdown" ? await collectMarkdownEmbeddedAssets(text, dirname(targetReal), allowedRoots) : undefined;
      return {
        relPath: cleaned,
        resolvedPath: targetReal,
        dirPath: dirname(targetReal),
        name,
        category,
        kind,
        mimeType,
        encoding: "utf8",
        content: text,
        sizeBytes: info.size,
        updatedAt: info.mtime.toISOString(),
        summary,
        truncated: false,
        embeddedAssets,
      };
    }
    const handle = await open(targetReal, "r");
    try {
      const buf = Buffer.alloc(MAX_TEXT_PREVIEW_BYTES);
      const { bytesRead } = await handle.read(buf, 0, MAX_TEXT_PREVIEW_BYTES, 0);
      const previewText = buf.subarray(0, bytesRead).toString("utf8");
      const embeddedAssets =
        kind === "markdown"
          ? await collectMarkdownEmbeddedAssets(previewText, dirname(targetReal), allowedRoots)
          : undefined;
      return {
        relPath: cleaned,
        resolvedPath: targetReal,
        dirPath: dirname(targetReal),
        name,
        category,
        kind,
        mimeType,
        encoding: "utf8",
        content: previewText,
        sizeBytes: info.size,
        updatedAt: info.mtime.toISOString(),
        summary,
        truncated: true,
        embeddedAssets,
      };
    } finally {
      await handle.close();
    }
  }

  return {
    relPath: cleaned,
    resolvedPath: targetReal,
    dirPath: dirname(targetReal),
    name,
    category,
    kind,
    mimeType,
    encoding: "none",
    content: "",
    sizeBytes: info.size,
    updatedAt: info.mtime.toISOString(),
    summary,
    truncated: false,
  };
}

const BLOCKED_DIR_SEGMENTS = new Set([
  ".ssh",
  ".aws",
  ".gnupg",
  ".kube",
  ".docker",
  "Keychains",
  "Cookies",
]);

const BLOCKED_BASENAMES = new Set([
  ".env",
  ".npmrc",
  ".pypirc",
  ".netrc",
  ".git-credentials",
  "tokens.json",
  "pier.sqlite",
  "pier.sqlite-wal",
  "pier.sqlite-shm",
]);

const BLOCKED_EXTENSIONS = new Set([".pem", ".p8", ".p12", ".pfx", ".key", ".mobileprovision"]);

function isSensitiveFilePath(realFilePath) {
  const parts = realFilePath.split(sep).filter(Boolean);
  for (const part of parts) {
    if (BLOCKED_DIR_SEGMENTS.has(part)) return true;
  }
  const normalized = realFilePath.replace(/\\/g, "/");
  if (normalized.includes("/.local/state/ai-pier/")) return true;

  const base = basename(realFilePath);
  const lower = base.toLowerCase();
  if (BLOCKED_BASENAMES.has(lower)) return true;
  if (lower.startsWith(".env.")) return true;
  if (lower.startsWith("id_rsa") || lower.startsWith("id_ed25519") || lower.startsWith("id_ecdsa")) return true;
  const ext = extname(lower);
  if (BLOCKED_EXTENSIONS.has(ext)) return true;
  return false;
}

function isWithinRoot(targetReal, rootReal) {
  if (!rootReal) return false;
  if (targetReal === rootReal) return true;
  const rel = relative(rootReal, targetReal);
  return Boolean(rel) && !rel.startsWith("..") && !isAbsolute(rel);
}

async function computeAllowedRoots(profileDir, sessionCwd) {
  const candidates = [
    homedir(),
    profileDir,
    sessionCwd,
    tmpdir(),
    "/tmp",
    "/private/tmp",
  ].filter((v) => typeof v === "string" && v.trim().length > 0);

  const roots = [];
  for (const c of candidates) {
    try {
      const r = await realpath(c);
      if (!roots.includes(r)) roots.push(r);
    } catch {
      // ignore non-existent root
    }
  }
  return roots;
}

function normalizeIncomingFileReference(rawInput, { baseDir, sessionCwd, profileDir, nativeId } = {}) {
  let raw = String(rawInput || "").trim();
  if (!raw) {
    throw makeError("invalid_path", "文件路径不能为空。", 400);
  }

  // Strip surrounding angle brackets `<file:///...>` if present
  if (raw.startsWith("<") && raw.endsWith(">")) {
    raw = raw.slice(1, -1).trim();
  }

  if (/^file:\/\//i.test(raw)) {
    // Strip `#L10-L20` fragment and `?query` before converting file URL to filesystem path
    const hashIdx = raw.indexOf("#");
    if (hashIdx >= 0) raw = raw.slice(0, hashIdx);
    const qIdx = raw.indexOf("?");
    if (qIdx >= 0) raw = raw.slice(0, qIdx);
    try {
      return fileURLToPath(raw);
    } catch {
      const stripped = raw.replace(/^file:\/\/(localhost)?/i, "");
      try {
        return decodeURIComponent(stripped);
      } catch {
        return stripped;
      }
    }
  }

  // Strip `#L10-L20` or `?query` on plain POSIX or relative paths
  const hashIdx = raw.indexOf("#");
  if (hashIdx >= 0) raw = raw.slice(0, hashIdx);
  const qIdx = raw.indexOf("?");
  if (qIdx >= 0) raw = raw.slice(0, qIdx);
  try {
    raw = decodeURIComponent(raw);
  } catch {
    // keep raw if already decoded or contains literal %
  }

  // Strip trailing `:line` or `:line:col` if file with suffix doesn't include colon
  raw = raw.replace(/:(\d+)(?::\d+)?$/, "");

  if (raw.startsWith("~/")) {
    return join(homedir(), raw.slice(2));
  }
  if (isAbsolute(raw)) {
    return raw;
  }

  const anchor =
    (typeof baseDir === "string" && baseDir.trim()) ||
    (typeof sessionCwd === "string" && sessionCwd.trim()) ||
    (nativeId && isValidUuid(nativeId) ? join(profileDir, "brain", nativeId) : join(profileDir, "scratch"));
  return resolve(anchor, raw);
}

async function collectMarkdownEmbeddedAssets(markdownText, markdownDir, allowedRoots) {
  if (!markdownText || typeof markdownText !== "string") return undefined;
  const refs = new Set();

  // 1. Standard Markdown images: ![alt](target "optional title") or ![alt](<target>)
  const mdImgRe = /!\[[^\]]*\]\(\s*(?:<([^>\n]+)>|([^)\s\n]+))(?:\s+["'][^"']*["'])?\s*\)/g;
  let m;
  while ((m = mdImgRe.exec(markdownText)) !== null) {
    const ref = (m[1] || m[2] || "").trim();
    if (ref) refs.add(ref);
    if (refs.size >= MAX_EMBEDDED_ASSETS) break;
  }

  // 2. Inline HTML <img src="...">
  if (refs.size < MAX_EMBEDDED_ASSETS) {
    const htmlImgRe = /<img\b[^>]*?\bsrc=["']([^"']+)["'][^>]*>/gi;
    while ((m = htmlImgRe.exec(markdownText)) !== null) {
      const ref = (m[1] || "").trim();
      if (ref) refs.add(ref);
      if (refs.size >= MAX_EMBEDDED_ASSETS) break;
    }
  }

  if (refs.size === 0) return undefined;

  const embedded = {};
  for (const rawRef of refs) {
    if (/^(https?:|data:|blob:)/i.test(rawRef)) continue;
    try {
      const candidate = normalizeIncomingFileReference(rawRef, { baseDir: markdownDir });
      const real = await realpath(candidate);
      if (!allowedRoots.some((r) => isWithinRoot(real, r))) continue;
      if (isSensitiveFilePath(real)) continue;
      const info = await stat(real);
      if (!info.isFile() || info.size > MAX_EMBEDDED_ASSET_BYTES) continue;
      const { kind, mimeType } = classifyFile(real);
      if (kind !== "svg" && kind !== "image") continue;
      const buf = await readFile(real);
      embedded[rawRef] = `data:${mimeType};base64,${buf.toString("base64")}`;
    } catch {
      // skip missing or unreadable embedded image without failing the Markdown document
    }
  }

  return Object.keys(embedded).length > 0 ? embedded : undefined;
}

export async function readSessionFile(profileDir, params = {}) {
  const candidate = normalizeIncomingFileReference(params.path, {
    baseDir: params.baseDir,
    sessionCwd: params.cwd,
    profileDir,
    nativeId: params.nativeId,
  });

  let targetReal;
  try {
    targetReal = await realpath(candidate);
  } catch {
    throw makeError("file_not_found", `未找到文件：${basename(candidate) || candidate}`, 404);
  }

  const allowedRoots = await computeAllowedRoots(profileDir, params.cwd);
  if (!allowedRoots.some((r) => isWithinRoot(targetReal, r))) {
    throw makeError("path_outside_root", "文件路径超出允许访问的工作区范围。", 403);
  }
  if (isSensitiveFilePath(targetReal)) {
    throw makeError("sensitive_file_blocked", "安全策略禁止远程预览凭据或密钥文件。", 403);
  }

  const info = await stat(targetReal);
  if (!info.isFile()) {
    throw makeError("not_a_file", "目标路径是目录而非文件。", 400);
  }

  const name = basename(targetReal);
  let { kind, mimeType } = classifyFile(name);
  const dirPath = dirname(targetReal);

  if (kind === "image" || kind === "pdf") {
    if (info.size > MAX_IMAGE_BYTES) {
      throw makeError("file_too_large", "文件超过 10 MB 预览限制。", 413);
    }
    const buf = await readFile(targetReal);
    return {
      relPath: targetReal,
      resolvedPath: targetReal,
      dirPath,
      name,
      category: "workspace",
      kind,
      mimeType,
      encoding: "base64",
      content: buf.toString("base64"),
      sizeBytes: info.size,
      updatedAt: info.mtime.toISOString(),
      truncated: false,
    };
  }

  if (kind === "svg") {
    if (info.size > MAX_IMAGE_BYTES) {
      throw makeError("file_too_large", "SVG 文件超过 10 MB 预览限制。", 413);
    }
    const text = await readFile(targetReal, "utf8");
    return {
      relPath: targetReal,
      resolvedPath: targetReal,
      dirPath,
      name,
      category: "workspace",
      kind: "svg",
      mimeType: "image/svg+xml",
      encoding: "utf8",
      content: text,
      sizeBytes: info.size,
      updatedAt: info.mtime.toISOString(),
      truncated: false,
    };
  }

  // If extension wasn't recognized, sniff first 4 KB for UTF-8 text (no NUL byte)
  if (kind === "binary" && info.size > 0 && info.size <= MAX_TEXT_BYTES) {
    const handle = await open(targetReal, "r");
    try {
      const sampleLen = Math.min(4096, info.size);
      const sample = Buffer.alloc(sampleLen);
      const { bytesRead } = await handle.read(sample, 0, sampleLen, 0);
      if (!sample.subarray(0, bytesRead).includes(0)) {
        kind = "text";
        mimeType = "text/plain";
      }
    } finally {
      await handle.close();
    }
  }

  if (kind === "markdown" || kind === "code" || kind === "text") {
    if (info.size <= MAX_TEXT_BYTES) {
      const text = await readFile(targetReal, "utf8");
      const embeddedAssets =
        kind === "markdown" ? await collectMarkdownEmbeddedAssets(text, dirPath, allowedRoots) : undefined;
      return {
        relPath: targetReal,
        resolvedPath: targetReal,
        dirPath,
        name,
        category: "workspace",
        kind,
        mimeType,
        encoding: "utf8",
        content: text,
        sizeBytes: info.size,
        updatedAt: info.mtime.toISOString(),
        truncated: false,
        embeddedAssets,
      };
    }

    const handle = await open(targetReal, "r");
    try {
      const buf = Buffer.alloc(MAX_TEXT_PREVIEW_BYTES);
      const { bytesRead } = await handle.read(buf, 0, MAX_TEXT_PREVIEW_BYTES, 0);
      const previewText = buf.subarray(0, bytesRead).toString("utf8");
      const embeddedAssets =
        kind === "markdown" ? await collectMarkdownEmbeddedAssets(previewText, dirPath, allowedRoots) : undefined;
      return {
        relPath: targetReal,
        resolvedPath: targetReal,
        dirPath,
        name,
        category: "workspace",
        kind,
        mimeType,
        encoding: "utf8",
        content: previewText,
        sizeBytes: info.size,
        updatedAt: info.mtime.toISOString(),
        truncated: true,
        embeddedAssets,
      };
    } finally {
      await handle.close();
    }
  }

  return {
    relPath: targetReal,
    resolvedPath: targetReal,
    dirPath,
    name,
    category: "workspace",
    kind,
    mimeType,
    encoding: "none",
    content: "",
    sizeBytes: info.size,
    updatedAt: info.mtime.toISOString(),
    truncated: false,
  };
}
