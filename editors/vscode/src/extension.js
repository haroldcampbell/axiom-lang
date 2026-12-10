"use strict";

const childProcess = require("node:child_process");
const fsp = require("node:fs/promises");
const path = require("node:path");
const crypto = require("node:crypto");
const vscode = require("vscode");
const tooling = require("./tooling");
const stdlibHelp = require("./stdlib-help");

const outputLimit = 4 * 1024 * 1024;
const checks = new Map();
const publishedScopes = new Map();
const documentRequests = new WeakMap();
let requestNumber = 0;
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
  if (cancellation?.isCancellationRequested) return Promise.reject(new Error("toolchain invocation cancelled"));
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
  if (cancellation.isCancellationRequested) return [];
  const version = document.version;
  const source = document.getText();
  const suffix = crypto.randomBytes(8).toString("hex");
  const scratch = path.join(path.dirname(document.uri.fsPath), `.axiom-format-${process.pid}-${suffix}.ax`);
  let created = false;
  try {
    const handle = await fsp.open(scratch, "wx", 0o600);
    created = true;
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
    if (created) await fsp.rm(scratch, { force: true }).catch(() => undefined);
  }
}

function registerStandardLibraryHelp(context) {
  const libraryMembers = stdlibHelp.createLibraryIndex();
  const selector = { language: "axiom", scheme: "file" };
  const allowed = (document, cancellation) =>
    tooling.toolingAllowed(vscode.workspace.isTrusted, document.uri.scheme) &&
    !cancellation.isCancellationRequested &&
    !document.isClosed;

  async function query(document, position, cancellation, findContext) {
    if (!allowed(document, cancellation)) return undefined;
    const version = document.version;
    const current = findContext(document.getText(), document.offsetAt(position));
    if (!current) return undefined;
    const command = executable(document);
    const members = await libraryMembers(command, workingDirectory(document), current.module);
    if (!allowed(document, cancellation) || document.version !== version || executable(document) !== command) {
      return undefined;
    }
    return { current, members };
  }

  context.subscriptions.push(vscode.languages.registerCompletionItemProvider(selector, {
    async provideCompletionItems(document, position, cancellation) {
      const result = await query(document, position, cancellation, stdlibHelp.completionContext);
      if (!result) return undefined;
      const { current, members } = result;
      const range = new vscode.Range(document.positionAt(current.start), document.positionAt(current.end));
      return members.map((member) => {
        const kind = member.kind === "function" ? vscode.CompletionItemKind.Function :
          member.kind === "enum" ? vscode.CompletionItemKind.Enum : vscode.CompletionItemKind.Struct;
        const item = new vscode.CompletionItem(member.name, kind);
        item.range = range;
        if (member.label) item.detail = current.module + "." + member.label;
        if (current.module === "fs") item.documentation = stdlibHelp.filesystemDocs[member.name]?.summary;
        return item;
      });
    }
  }, "."));

  context.subscriptions.push(vscode.languages.registerSignatureHelpProvider(selector, {
    async provideSignatureHelp(document, position, cancellation) {
      const result = await query(document, position, cancellation, stdlibHelp.signatureContext);
      if (!result) return undefined;
      const { current, members } = result;
      const member = members.find((item) => item.kind === "function" && item.name === current.name);
      if (!member) return undefined;
      const docs = current.module === "fs" ? stdlibHelp.filesystemDocs[member.name] : undefined;
      const signature = new vscode.SignatureInformation(current.module + "." + member.label, docs?.summary);
      let start = current.module.length + 1 + member.parameterStart;
      signature.parameters = member.parameters.map((parameter) => {
        const end = start + parameter.label.length;
        const info = new vscode.ParameterInformation([start, end], docs?.[parameter.name]);
        start = end + 2;
        return info;
      });
      const help = new vscode.SignatureHelp();
      help.signatures = [signature];
      help.activeSignature = 0;
      help.activeParameter = Math.max(0, Math.min(current.argument, member.parameters.length - 1));
      return help;
    }
  }, "(", ",", ")"));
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
        return { kind: "workspace", root: current, sourceRoot };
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

function digest(bytes) {
  return crypto.createHash("sha256").update(bytes).digest("hex");
}

async function savedSnapshot(route, document) {
  const files = new Map();
  if (route.kind === "file") {
    const file = document.uri.fsPath;
    files.set(file, digest(await fsp.readFile(file)));
    return files;
  }
  const manifest = path.join(route.root, "axiom.json");
  files.set(manifest, digest(await fsp.readFile(manifest)));
  const directories = [route.sourceRoot];
  while (directories.length) {
    const directory = directories.pop();
    for (const entry of await fsp.readdir(directory, { withFileTypes: true })) {
      const file = path.join(directory, entry.name);
      if (entry.isDirectory()) directories.push(file);
      else if (entry.isFile() && entry.name.endsWith(".ax") && !entry.name.startsWith(".axiom-format-")) {
        files.set(file, digest(await fsp.readFile(file)));
      }
    }
  }
  return files;
}

function severity(value) {
  if (value === "warning") return vscode.DiagnosticSeverity.Warning;
  if (value === "information" || value === "info") return vscode.DiagnosticSeverity.Information;
  if (value === "hint") return vscode.DiagnosticSeverity.Hint;
  return vscode.DiagnosticSeverity.Error;
}

async function diagnosticLocation(span, route, fallback, snapshot) {
  const file = tooling.resolveDiagnosticPath(span.path, route.root, fallback);
  const expected = snapshot.get(file);
  if (!expected) return undefined;
  const bytes = await fsp.readFile(file);
  if (digest(bytes) !== expected) return undefined;
  const target = await vscode.workspace.openTextDocument(vscode.Uri.file(file));
  if (target.isDirty) return undefined;
  const source = bytes.toString("utf8");
  if (target.getText() !== source) return undefined;
  const offsets = tooling.utf8Range(source, span);
  const range = new vscode.Range(target.positionAt(offsets.start), target.positionAt(offsets.end));
  return { document: target, version: target.version, range };
}

function locationCurrent(location) {
  return !location.document.isDirty && location.document.version === location.version;
}

async function renderDiagnostics(records, route, document, snapshot) {
  const grouped = new Map();
  for (const record of records) {
    const span = record.primary || record.span;
    if (!span) continue;
    const primary = await diagnosticLocation(span, route, document.uri.fsPath, snapshot);
    if (!primary) continue;
    const uri = primary.document.uri;
    const diagnostic = new vscode.Diagnostic(
      primary.range,
      record.message || "Axiom source error",
      severity(record.severity)
    );
    diagnostic.code = record.code;
    diagnostic.source = "Axiom";
    if (Array.isArray(record.hints) && record.hints.length) {
      diagnostic.message += `\n${record.hints.join("\n")}`;
    }
    const relatedLocations = [];
    if (Array.isArray(record.related)) {
      for (const related of record.related) {
        if (!related.span) continue;
        const location = await diagnosticLocation(related.span, route, uri.fsPath, snapshot);
        if (location) relatedLocations.push({ location, message: related.message || "related location" });
      }
    }
    const values = grouped.get(uri.toString()) || { uri, entries: [] };
    values.entries.push({ primary, diagnostic, relatedLocations });
    grouped.set(uri.toString(), values);
  }
  return grouped;
}

async function checkDocument(document, collection, channel, automatic = false) {
  if (document.languageId !== "axiom" || document.uri.scheme !== "file") return;
  if (!trusted("checking", document.uri.scheme)) return;
  const request = ++requestNumber;
  documentRequests.set(document, request);
  const version = document.version;
  if (document.isDirty) {
    collection.delete(document.uri);
    if (!automatic) void vscode.window.showWarningMessage("Save the Axiom file before checking it.");
    return;
  }
  const route = await findWorkspaceRoute(document);
  if (documentRequests.get(document) !== request || document.isClosed || document.isDirty || document.version !== version) return;
  if (route.kind === "unsupported") {
    collection.delete(document.uri);
    void vscode.window.showErrorMessage(`Axiom check failed: ${route.message}`);
    return;
  }
  const scope = `${route.kind}:${route.kind === "file" ? document.uri.fsPath : route.root}`;
  const prior = checks.get(scope);
  if (prior?.request > request) return;
  prior?.controller?.abort();
  const controller = new AbortController();
  const check = { controller, request };
  checks.set(scope, check);
  const current = () => checks.get(scope) === check && !controller.signal.aborted &&
    documentRequests.get(document) === request && !document.isClosed && !document.isDirty && document.version === version;
  const args = route.kind === "workspace"
    ? ["inspect", "--workspace", route.root, "--format", "json"]
    : ["check", document.uri.fsPath];
  const env = route.kind === "file" ? { ...process.env, AXIOM_DIAGNOSTIC_FORMAT: "json-v1" } : process.env;
  try {
    const snapshot = await savedSnapshot(route, document);
    if (!current()) return;
    const result = await run(executable(document), args, { cwd: route.root, env }, {
      get isCancellationRequested() { return controller.signal.aborted; },
      onCancellationRequested(listener) {
        controller.signal.addEventListener("abort", listener, { once: true });
        return { dispose() { controller.signal.removeEventListener("abort", listener); } };
      }
    });
    if (!current()) return;
    const records = tooling.diagnosticRecords(result.stdout, result.stderr, route.kind);
    if (result.code !== 0 && records.length === 0) {
      throw new Error(result.stderr.trim() || result.stdout.trim() || `toolchain exited ${result.code}`);
    }
    const grouped = await renderDiagnostics(records, route, document, snapshot);
    const observed = await savedSnapshot(route, document);
    if (!current() || !tooling.sameSnapshot(snapshot, observed)) return;
    collection.forEach((uri) => {
      const key = uri.toString();
      if (publishedScopes.get(key) === scope) {
        collection.delete(uri);
        publishedScopes.delete(key);
      }
    });
    for (const [key, { uri, entries }] of grouped) {
      const diagnostics = [];
      for (const { primary, diagnostic, relatedLocations } of entries) {
        if (!locationCurrent(primary)) continue;
        diagnostic.relatedInformation = relatedLocations.filter(({ location }) => locationCurrent(location))
          .map(({ location, message }) => new vscode.DiagnosticRelatedInformation(
            new vscode.Location(location.document.uri, location.range), message));
        diagnostics.push(diagnostic);
      }
      if (diagnostics.length) {
        collection.set(uri, diagnostics);
        publishedScopes.set(key, scope);
      }
    }
  } catch (error) {
    if (current()) {
      channel.appendLine(`[${new Date().toISOString()}] ${error.stack || error.message}`);
      channel.show(true);
      void vscode.window.showErrorMessage(`Axiom check failed: ${error.message}`);
    }
  } finally {
    if (checks.get(scope) === check) checks.set(scope, { request });
  }
}

function activate(context) {
  const diagnostics = vscode.languages.createDiagnosticCollection("axiom");
  const channel = vscode.window.createOutputChannel("Axiom");
  outputChannel = channel;
  context.subscriptions.push(diagnostics, channel);
  registerStandardLibraryHelp(context);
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
  function clear(document) {
    diagnostics.delete(document.uri);
    publishedScopes.delete(document.uri.toString());
  }
  context.subscriptions.push(vscode.workspace.onDidChangeTextDocument(({ document }) => {
    if (document.languageId === "axiom" && document.isDirty) clear(document);
  }));
  context.subscriptions.push(vscode.workspace.onDidCloseTextDocument((document) => {
    clear(document);
    const scope = `file:${document.uri.fsPath}`;
    checks.get(scope)?.controller?.abort();
    checks.delete(scope);
  }));
  return { formatDocument, checkDocument };
}

function deactivate() {
  for (const item of checks.values()) item.controller?.abort();
  checks.clear();
  publishedScopes.clear();
  outputChannel = undefined;
}

module.exports = { activate, deactivate, _test: { findWorkspaceRoute, formatDocument } };
