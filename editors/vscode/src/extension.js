"use strict";

const childProcess = require("node:child_process");
const fs = require("node:fs");
const fsp = require("node:fs/promises");
const path = require("node:path");
const crypto = require("node:crypto");
const vscode = require("vscode");
const tooling = require("./tooling");

const outputLimit = 4 * 1024 * 1024;
const checks = new Map();
let outputChannel;

function config(document) {
  return vscode.workspace.getConfiguration("axiom", document.uri);
}

function executable(document) {
  const configured = String(config(document).get("executable", "axiom")).trim();
  return configured || "axiom";
}

function workspaceFolder(document) {
  return vscode.workspace.getWorkspaceFolder(document.uri);
}

function workingDirectory(document) {
  return workspaceFolder(document)?.uri.fsPath || path.dirname(document.uri.fsPath);
}

function trusted(operation, scheme) {
  if (tooling.toolingAllowed(vscode.workspace.isTrusted, scheme)) return true;
  void vscode.window.showWarningMessage(`Axiom ${operation} is disabled in Restricted Mode.`);
  return false;
}

function run(exe, args, options, cancellation) {
  return new Promise((resolve, reject) => {
    const child = childProcess.spawn(exe, args, {
      cwd: options.cwd,
      env: options.env || process.env,
      shell: false,
      stdio: ["ignore", "pipe", "pipe"]
    });
    let stdout = Buffer.alloc(0);
    let stderr = Buffer.alloc(0);
    let finished = false;
    const stop = cancellation?.onCancellationRequested(() => child.kill("SIGTERM"));
    const append = (current, chunk) => {
      if (current.length + chunk.length > outputLimit) {
        child.kill("SIGTERM");
        reject(new Error(`toolchain output exceeded ${outputLimit} bytes`));
        return current;
      }
      return Buffer.concat([current, chunk]);
    };
    child.stdout.on("data", (chunk) => { stdout = append(stdout, chunk); });
    child.stderr.on("data", (chunk) => { stderr = append(stderr, chunk); });
    child.on("error", (error) => {
      if (finished) return;
      finished = true;
      stop?.dispose();
      reject(error);
    });
    child.on("close", (code, signal) => {
      if (finished) return;
      finished = true;
      stop?.dispose();
      resolve({ code: code ?? 2, signal, stdout: stdout.toString("utf8"), stderr: stderr.toString("utf8") });
    });
  });
}

async function formatDocument(document, cancellation) {
  if (!trusted("formatting", document.uri.scheme)) return [];
  const version = document.version;
  const source = document.getText();
  const suffix = crypto.randomBytes(8).toString("hex");
  const scratch = path.join(path.dirname(document.uri.fsPath), `.axiom-format-${process.pid}-${suffix}.ax`);
  try {
    const handle = await fsp.open(scratch, "wx", 0o600);
    try { await handle.writeFile(source, "utf8"); } finally { await handle.close(); }
    const result = await run(executable(document), ["fmt", "--stdout", scratch],
      { cwd: workingDirectory(document) }, cancellation);
    if (!tooling.formatResponseCurrent(cancellation.isCancellationRequested, version, document.version)) return [];
    if (result.code !== 0) throw new Error(result.stderr.trim() || `formatter exited ${result.code}`);
    const end = document.positionAt(source.length);
    return [vscode.TextEdit.replace(new vscode.Range(document.positionAt(0), end), result.stdout)];
  } catch (error) {
    if (!cancellation.isCancellationRequested) {
      outputChannel?.appendLine(`[${new Date().toISOString()}] ${error.stack || error.message}`);
      void vscode.window.showErrorMessage(`Axiom formatting failed: ${error.message}`);
    }
    return [];
  } finally {
    await fsp.rm(scratch, { force: true }).catch(() => undefined);
  }
}

async function findWorkspaceRoute(document) {
  const folder = workspaceFolder(document);
  if (!folder) return { kind: "file", root: path.dirname(document.uri.fsPath) };
  const boundary = path.resolve(folder.uri.fsPath);
  let current = path.dirname(document.uri.fsPath);
  while (current === boundary || current.startsWith(`${boundary}${path.sep}`)) {
    const manifestPath = path.join(current, "axiom.json");
    try {
      const manifest = JSON.parse(await fsp.readFile(manifestPath, "utf8"));
      if (!tooling.isSupportedWorkspaceManifest(manifest)) {
        return { kind: "unsupported", root: current, message: "manifested dependency graphs are not supported by this checker route" };
      }
      const sourceRoot = path.resolve(current, manifest.source);
      const file = path.resolve(document.uri.fsPath);
      if (file === sourceRoot || file.startsWith(`${sourceRoot}${path.sep}`)) {
        return { kind: "workspace", root: current };
      }
    } catch (error) {
      if (error.code !== "ENOENT") {
        return { kind: "unsupported", root: current, message: `cannot read ${manifestPath}: ${error.message}` };
      }
    }
    const parent = path.dirname(current);
    if (parent === current) break;
    current = parent;
  }
  return { kind: "file", root: boundary };
}

function severity(value) {
  if (value === "warning") return vscode.DiagnosticSeverity.Warning;
  if (value === "information" || value === "info") return vscode.DiagnosticSeverity.Information;
  if (value === "hint") return vscode.DiagnosticSeverity.Hint;
  return vscode.DiagnosticSeverity.Error;
}

async function renderDiagnostics(records, route, document) {
  const grouped = new Map();
  for (const record of records) {
    const span = record.primary || record.span;
    if (!span) continue;
    const filePath = tooling.resolveDiagnosticPath(span.path, route.root, document.uri.fsPath);
    let source;
    try { source = await fsp.readFile(filePath, "utf8"); } catch { continue; }
    const offsets = tooling.utf8Range(source, span);
    const uri = vscode.Uri.file(filePath);
    const target = await vscode.workspace.openTextDocument(uri);
    const diagnostic = new vscode.Diagnostic(
      new vscode.Range(target.positionAt(offsets.start), target.positionAt(offsets.end)),
      record.message || "Axiom source error",
      severity(record.severity)
    );
    diagnostic.code = record.code;
    diagnostic.source = "Axiom";
    if (record.kind) diagnostic.tags = [];
    if (Array.isArray(record.hints) && record.hints.length) {
      diagnostic.message += `\n${record.hints.join("\n")}`;
    }
    if (Array.isArray(record.related)) {
      diagnostic.relatedInformation = [];
      for (const related of record.related) {
        if (!related.span) continue;
        const relatedPath = tooling.resolveDiagnosticPath(related.span.path, route.root, filePath);
        let relatedSource;
        try { relatedSource = await fsp.readFile(relatedPath, "utf8"); } catch { continue; }
        const relatedOffsets = tooling.utf8Range(relatedSource, related.span);
        const relatedDocument = await vscode.workspace.openTextDocument(vscode.Uri.file(relatedPath));
        diagnostic.relatedInformation.push(new vscode.DiagnosticRelatedInformation(
          new vscode.Location(relatedDocument.uri, new vscode.Range(
            relatedDocument.positionAt(relatedOffsets.start), relatedDocument.positionAt(relatedOffsets.end))),
          related.message || "related location"
        ));
      }
    }
    const values = grouped.get(uri.toString()) || { uri, diagnostics: [] };
    values.diagnostics.push(diagnostic);
    grouped.set(uri.toString(), values);
  }
  return grouped;
}

async function checkDocument(document, collection, channel, automatic = false) {
  if (document.languageId !== "axiom" || document.uri.scheme !== "file") return;
  if (!trusted("checking", document.uri.scheme)) return;
  if (document.isDirty) {
    collection.delete(document.uri);
    if (!automatic) void vscode.window.showWarningMessage("Save the Axiom file before checking it.");
    return;
  }
  const route = await findWorkspaceRoute(document);
  if (route.kind === "unsupported") {
    collection.delete(document.uri);
    void vscode.window.showErrorMessage(`Axiom check failed: ${route.message}`);
    return;
  }
  const scope = `${route.kind}:${route.root}`;
  const prior = checks.get(scope);
  prior?.controller.abort();
  const controller = new AbortController();
  const generation = (prior?.generation || 0) + 1;
  checks.set(scope, { controller, generation });
  const bytes = await fsp.readFile(document.uri.fsPath);
  const fingerprint = crypto.createHash("sha256").update(bytes).digest("hex");
  const args = route.kind === "workspace"
    ? ["inspect", "--workspace", route.root, "--format", "json"]
    : ["check", document.uri.fsPath];
  const env = route.kind === "file" ? { ...process.env, AXIOM_DIAGNOSTIC_FORMAT: "json-v1" } : process.env;
  try {
    const result = await run(executable(document), args, { cwd: route.root, env }, {
      get isCancellationRequested() { return controller.signal.aborted; },
      onCancellationRequested(listener) {
        controller.signal.addEventListener("abort", listener, { once: true });
        return { dispose() { controller.signal.removeEventListener("abort", listener); } };
      }
    });
    const latest = checks.get(scope);
    const currentBytes = await fsp.readFile(document.uri.fsPath);
    const currentFingerprint = crypto.createHash("sha256").update(currentBytes).digest("hex");
    if (!tooling.checkResponseCurrent({
      aborted: controller.signal.aborted,
      dirty: document.isDirty,
      generation,
      latestGeneration: latest?.generation,
      fingerprint,
      currentFingerprint
    })) return;
    const records = tooling.diagnosticRecords(result.stdout, result.stderr, route.kind);
    if (result.code !== 0 && records.length === 0) {
      throw new Error(result.stderr.trim() || result.stdout.trim() || `toolchain exited ${result.code}`);
    }
    const grouped = await renderDiagnostics(records, route, document);
    const publishedUris = [];
    collection.forEach((uri) => publishedUris.push(uri));
    for (const uri of publishedUris) {
      const file = uri.fsPath;
      if (route.kind === "file" ? file === document.uri.fsPath : file === route.root || file.startsWith(`${route.root}${path.sep}`)) {
        collection.delete(uri);
      }
    }
    for (const { uri, diagnostics } of grouped.values()) collection.set(uri, diagnostics);
  } catch (error) {
    if (!controller.signal.aborted) {
      channel.appendLine(`[${new Date().toISOString()}] ${error.stack || error.message}`);
      channel.show(true);
      void vscode.window.showErrorMessage(`Axiom check failed: ${error.message}`);
    }
  } finally {
    if (checks.get(scope)?.generation === generation) checks.delete(scope);
  }
}

function activate(context) {
  const diagnostics = vscode.languages.createDiagnosticCollection("axiom");
  const channel = vscode.window.createOutputChannel("Axiom");
  outputChannel = channel;
  context.subscriptions.push(diagnostics, channel);
  context.subscriptions.push(vscode.languages.registerDocumentFormattingEditProvider(
    "axiom",
    {
      async provideDocumentFormattingEdits(document, _options, cancellation) {
        return formatDocument(document, cancellation);
      }
    }
  ));
  context.subscriptions.push(vscode.commands.registerCommand("axiom.checkSource", async () => {
    const document = vscode.window.activeTextEditor?.document;
    if (!document) return;
    await checkDocument(document, diagnostics, channel, false);
  }));
  context.subscriptions.push(vscode.workspace.onDidSaveTextDocument(async (document) => {
    if (config(document).get("checkOnSave", true)) await checkDocument(document, diagnostics, channel, true);
  }));
  context.subscriptions.push(vscode.workspace.onDidChangeTextDocument(({ document }) => {
    if (document.languageId === "axiom" && document.isDirty) diagnostics.delete(document.uri);
  }));
  context.subscriptions.push(vscode.workspace.onDidCloseTextDocument((document) => diagnostics.delete(document.uri)));
  return { formatDocument, checkDocument };
}

function deactivate() {
  for (const item of checks.values()) item.controller.abort();
  checks.clear();
  outputChannel = undefined;
}

module.exports = { activate, deactivate, _test: { findWorkspaceRoute, formatDocument } };
