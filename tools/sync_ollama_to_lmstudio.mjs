#!/usr/bin/env node
/**
 * Automatically links Ollama GGUF models into LM Studio's models directory
 * without duplicating disk space (hardlink by default, with automatic
 * cross-drive symlink/copy fallback).
 *
 * Usage:
 *   node tools/sync_ollama_to_lmstudio.mjs
 *   node tools/sync_ollama_to_lmstudio.mjs --dry-run
 *   node tools/sync_ollama_to_lmstudio.mjs --copy
 *   node tools/sync_ollama_to_lmstudio.mjs --filter qwen
 *   node tools/sync_ollama_to_lmstudio.mjs --ollama-dir "D:\ollama\models" --lmstudio-dir "D:\lmstudio\models"
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";

const GGUF_MAGIC = Buffer.from("GGUF", "ascii");

export function sanitizeSegment(value, fallback = "model") {
  const cleaned = String(value || "")
    .trim()
    .replace(/[<>:"/\\|?*\x00-\x1f]/g, "-")
    .replace(/\.+$/g, "")
    .replace(/\s+/g, "-");
  return cleaned || fallback;
}

export function isGgufFile(filePath) {
  let fd = null;
  try {
    fd = fs.openSync(filePath, "r");
    const header = Buffer.alloc(4);
    const bytesRead = fs.readSync(fd, header, 0, 4, 0);
    return bytesRead === 4 && header.equals(GGUF_MAGIC);
  } catch {
    return false;
  } finally {
    if (fd !== null) {
      try {
        fs.closeSync(fd);
      } catch {
        // ignore
      }
    }
  }
}

export function detectOllamaModelsDir(env = process.env, homeDir = os.homedir()) {
  if (env.OLLAMA_MODELS && env.OLLAMA_MODELS.trim()) {
    return path.resolve(env.OLLAMA_MODELS.trim());
  }
  const candidates = [
    path.join(homeDir, ".ollama", "models"),
    "/usr/share/ollama/.ollama/models",
  ];
  for (const dir of candidates) {
    if (fs.existsSync(path.join(dir, "manifests"))) return dir;
  }
  return candidates[0];
}

export function detectLmStudioModelsDir(env = process.env, homeDir = os.homedir()) {
  if (env.LMSTUDIO_MODELS_DIR && env.LMSTUDIO_MODELS_DIR.trim()) {
    return path.resolve(env.LMSTUDIO_MODELS_DIR.trim());
  }

  // Check LM Studio settings.json for custom models folder
  const settingsCandidates = [
    path.join(homeDir, ".lmstudio", "settings.json"),
    path.join(homeDir, ".cache", "lm-studio", "settings.json"),
  ];
  for (const cfgPath of settingsCandidates) {
    if (!fs.existsSync(cfgPath)) continue;
    try {
      const cfg = JSON.parse(fs.readFileSync(cfgPath, "utf8"));
      const configured =
        cfg?.downloadsFolder ||
        cfg?.modelsDirectory ||
        cfg?.modelDirectory ||
        cfg?.paths?.models;
      if (typeof configured === "string" && configured.trim()) {
        return path.resolve(configured.trim());
      }
    } catch {
      // Ignore malformed settings file
    }
  }

  const modernDir = path.join(homeDir, ".lmstudio", "models");
  const legacyDir = path.join(homeDir, ".cache", "lm-studio", "models");
  if (fs.existsSync(modernDir)) return modernDir;
  if (fs.existsSync(legacyDir)) return legacyDir;
  return modernDir;
}

function walkFiles(rootDir) {
  const results = [];
  if (!fs.existsSync(rootDir)) return results;
  const stack = [rootDir];
  while (stack.length > 0) {
    const current = stack.pop();
    let entries = [];
    try {
      entries = fs.readdirSync(current, { withFileTypes: true });
    } catch {
      continue;
    }
    for (const entry of entries) {
      const fullPath = path.join(current, entry.name);
      if (entry.isDirectory()) {
        stack.push(fullPath);
      } else if (entry.isFile()) {
        results.push(fullPath);
      }
    }
  }
  return results.sort();
}

function resolveBlobPath(blobsDir, digest) {
  const d = String(digest || "").trim();
  if (!d) return null;
  const hyphenName = d.replace(/:/g, "-");
  const hyphenPath = path.join(blobsDir, hyphenName);
  if (fs.existsSync(hyphenPath)) return hyphenPath;
  const colonPath = path.join(blobsDir, d);
  if (fs.existsSync(colonPath)) return colonPath;
  return hyphenPath;
}

/**
 * Discovers all Ollama manifests and resolves their GGUF model & optional vision projector blobs.
 */
export function discoverOllamaModels(ollamaModelsDir, { filter = "" } = {}) {
  const manifestsDir = path.join(ollamaModelsDir, "manifests");
  const blobsDir = path.join(ollamaModelsDir, "blobs");
  const manifestFiles = walkFiles(manifestsDir);
  const needle = String(filter || "").trim().toLowerCase();
  const models = [];

  for (const manifestPath of manifestFiles) {
    const relParts = path.relative(manifestsDir, manifestPath).split(path.sep).filter(Boolean);
    if (relParts.length < 3) continue;

    const tag = relParts[relParts.length - 1];
    const modelName = relParts[relParts.length - 2];
    const namespace = relParts[relParts.length - 3];
    const registry = relParts.slice(0, -3).join("/") || "registry.ollama.ai";
    const displayName =
      namespace === "library"
        ? `${modelName}:${tag}`
        : `${namespace}/${modelName}:${tag}`;

    if (needle && !displayName.toLowerCase().includes(needle)) continue;

    let manifest;
    try {
      manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
    } catch {
      continue;
    }

    const layers = Array.isArray(manifest?.layers) ? manifest.layers : [];
    const modelLayer = layers.find((l) => l?.mediaType === "application/vnd.ollama.image.model");
    if (!modelLayer?.digest) continue;

    const projectorLayer = layers.find(
      (l) => l?.mediaType === "application/vnd.ollama.image.projector"
    );

    const blobPath = resolveBlobPath(blobsDir, modelLayer.digest);
    const projectorPath = projectorLayer?.digest
      ? resolveBlobPath(blobsDir, projectorLayer.digest)
      : null;

    models.push({
      registry,
      namespace,
      modelName,
      tag,
      displayName,
      manifestPath,
      blobPath,
      blobDigest: modelLayer.digest,
      sizeBytes: Number(modelLayer.size) || 0,
      projectorPath,
      projectorDigest: projectorLayer?.digest || null,
    });
  }

  return models;
}

/**
 * Computes LM Studio's required 2-level path: `<modelsDir>/Ollama/<ModelFolder>/<file>.gguf`.
 */
export function buildLmStudioTargetPaths(lmStudioModelsDir, modelEntry) {
  const publisherDir = "Ollama";
  const repoSegment =
    modelEntry.namespace === "library"
      ? sanitizeSegment(modelEntry.modelName)
      : sanitizeSegment(`${modelEntry.namespace}__${modelEntry.modelName}`);
  const fileBase = sanitizeSegment(`${modelEntry.modelName}-${modelEntry.tag}`);
  const targetDir = path.join(lmStudioModelsDir, publisherDir, repoSegment);

  return {
    targetDir,
    modelFile: path.join(targetDir, `${fileBase}.gguf`),
    projectorFile: modelEntry.projectorPath
      ? path.join(targetDir, `mmproj-${fileBase}.gguf`)
      : null,
  };
}

function isSameLinkedFile(srcPath, destPath) {
  if (!fs.existsSync(destPath)) return false;
  try {
    const srcStat = fs.statSync(srcPath);
    const destStat = fs.statSync(destPath);
    if (srcStat.dev && destStat.dev && srcStat.ino && destStat.ino) {
      if (srcStat.dev === destStat.dev && srcStat.ino === destStat.ino) return true;
    }
    const lstat = fs.lstatSync(destPath);
    if (lstat.isSymbolicLink()) {
      const resolvedDest = path.resolve(path.dirname(destPath), fs.readlinkSync(destPath));
      if (path.resolve(srcPath) === resolvedDest) return true;
    }
    return false;
  } catch {
    return false;
  }
}

function linkOrCopyFile(srcPath, destPath, { copy = false, dryRun = false } = {}) {
  if (isSameLinkedFile(srcPath, destPath)) {
    return { action: "unchanged", method: "existing" };
  }

  const existed = fs.existsSync(destPath);
  if (dryRun) {
    return {
      action: existed ? "would_update" : "would_link",
      method: copy ? "copy" : "hardlink",
    };
  }

  fs.mkdirSync(path.dirname(destPath), { recursive: true });
  if (existed) {
    fs.rmSync(destPath, { force: true });
  }

  if (copy) {
    fs.copyFileSync(srcPath, destPath);
    return { action: existed ? "updated" : "linked", method: "copy" };
  }

  try {
    fs.linkSync(srcPath, destPath);
    return { action: existed ? "updated" : "linked", method: "hardlink" };
  } catch (err) {
    // Cross-drive (EXDEV) or unsupported filesystem: try symlink, then copy
    try {
      fs.symlinkSync(srcPath, destPath, "file");
      return { action: existed ? "updated" : "linked", method: "symlink" };
    } catch {
      fs.copyFileSync(srcPath, destPath);
      return { action: existed ? "updated" : "linked", method: "copy" };
    }
  }
}

export function syncOllamaToLmStudio({
  ollamaDir = detectOllamaModelsDir(),
  lmStudioDir = detectLmStudioModelsDir(),
  copy = false,
  dryRun = false,
  filter = "",
  log = (msg) => console.log(msg),
} = {}) {
  const discovered = discoverOllamaModels(ollamaDir, { filter });
  const summary = {
    ollamaDir,
    lmStudioDir,
    discovered: discovered.length,
    linked: 0,
    updated: 0,
    unchanged: 0,
    skippedNonGguf: 0,
    skippedMissingBlob: 0,
    projectorsLinked: 0,
    items: [],
  };

  for (const model of discovered) {
    if (!model.blobPath || !fs.existsSync(model.blobPath)) {
      summary.skippedMissingBlob++;
      summary.items.push({ model: model.displayName, status: "missing_blob" });
      log(`[Skip] ${model.displayName}: Blob-Datei fehlt (${model.blobPath})`);
      continue;
    }

    if (!isGgufFile(model.blobPath)) {
      summary.skippedNonGguf++;
      summary.items.push({ model: model.displayName, status: "non_gguf" });
      log(`[Skip] ${model.displayName}: Keine GGUF-Datei (anderes Ollama-Format)`);
      continue;
    }

    const targets = buildLmStudioTargetPaths(lmStudioDir, model);
    const res = linkOrCopyFile(model.blobPath, targets.modelFile, { copy, dryRun });

    if (res.action === "unchanged") summary.unchanged++;
    else if (res.action === "updated" || res.action === "would_update") summary.updated++;
    else summary.linked++;

    let projectorResult = null;
    if (
      model.projectorPath &&
      targets.projectorFile &&
      fs.existsSync(model.projectorPath) &&
      isGgufFile(model.projectorPath)
    ) {
      projectorResult = linkOrCopyFile(model.projectorPath, targets.projectorFile, { copy, dryRun });
      if (projectorResult.action !== "unchanged") {
        summary.projectorsLinked++;
      }
    }

    const sizeGb = (fs.statSync(model.blobPath).size / (1024 ** 3)).toFixed(2);
    log(
      `[${res.action}] ${model.displayName} (${sizeGb} GB, ${res.method}) -> ${targets.modelFile}${
        projectorResult ? ` (+ mmproj: ${projectorResult.action})` : ""
      }`
    );

    summary.items.push({
      model: model.displayName,
      status: res.action,
      method: res.method,
      targetFile: targets.modelFile,
      projectorFile: projectorResult ? targets.projectorFile : null,
    });
  }

  return summary;
}

function parseCliArgs(argv) {
  const opts = { copy: false, dryRun: false, filter: "" };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--copy") opts.copy = true;
    else if (a === "--dry-run") opts.dryRun = true;
    else if (a === "--filter") opts.filter = argv[++i] || "";
    else if (a === "--ollama-dir") opts.ollamaDir = argv[++i];
    else if (a === "--lmstudio-dir") opts.lmStudioDir = argv[++i];
    else if (a === "--help" || a === "-h") opts.help = true;
  }
  return opts;
}

const isDirectRun =
  Boolean(process.argv[1]) &&
  pathToFileURL(path.resolve(process.argv[1])).href.toLowerCase() === import.meta.url.toLowerCase();

if (isDirectRun) {
  const cli = parseCliArgs(process.argv.slice(2));
  if (cli.help) {
    console.log(
      [
        "Sync Ollama GGUF models into LM Studio (0 extra disk space via hardlinks).",
        "",
        "Usage: node tools/sync_ollama_to_lmstudio.mjs [options]",
        "  --dry-run               Preview changes without writing files",
        "  --copy                  Copy files instead of hardlinking",
        "  --filter <text>         Only sync models matching <text> (e.g. qwen)",
        "  --ollama-dir <path>     Override Ollama models folder",
        "  --lmstudio-dir <path>   Override LM Studio models folder",
      ].join("\n")
    );
    process.exit(0);
  }

  const ollamaDir = cli.ollamaDir ? path.resolve(cli.ollamaDir) : detectOllamaModelsDir();
  const lmStudioDir = cli.lmStudioDir ? path.resolve(cli.lmStudioDir) : detectLmStudioModelsDir();

  console.log(`Ollama Models:    ${ollamaDir}`);
  console.log(`LM Studio Models: ${lmStudioDir}`);
  if (cli.dryRun) console.log("Modus:            DRY RUN (es werden keine Dateien angelegt)");
  console.log("");

  if (!fs.existsSync(path.join(ollamaDir, "manifests"))) {
    console.error(
      `Kein Ollama-Manifest-Ordner gefunden unter: ${path.join(ollamaDir, "manifests")}\n` +
        `Tipp: Gib den Pfad manuell mit --ollama-dir "<Pfad>" an oder setze OLLAMA_MODELS.`
    );
    process.exit(1);
  }

  const result = syncOllamaToLmStudio({
    ollamaDir,
    lmStudioDir,
    copy: cli.copy,
    dryRun: cli.dryRun,
    filter: cli.filter,
  });

  console.log("");
  console.log(
    `Fertig! Gefunden: ${result.discovered} | Neu verknuepft: ${result.linked} | Aktualisiert: ${result.updated} | Bereits vorhanden: ${result.unchanged} | Uebersprungen (kein GGUF): ${result.skippedNonGguf}`
  );
  if (result.linked > 0 || result.updated > 0) {
    console.log("Klicke jetzt in LM Studio unter 'My Models' auf Refresh (oder starte LM Studio neu).");
  }
}
