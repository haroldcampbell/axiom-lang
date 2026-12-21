"use strict";

const childProcess = require("node:child_process");
const fsp = require("node:fs/promises");
const path = require("node:path");
const crypto = require("node:crypto");
const vscode = require("vscode");
const tooling = require("./tooling");
const stdlibHelp = require("./stdlib-help");
const dependencies = require("./dependencies");

const outputLimit = 4 * 1024 * 1024;
const checks = new Map();
const publishedScopes = new Map();
const documentRequests = new WeakMap();
// Fixes for published diagnostics, by document. VS Code gives a code action
// provider copies of diagnostics, without fields of ours.
const missingDependencies = new Map();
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
    const result = await run(executable(document), ["fmt", "--stdout", scratch, "--as", document.uri.fsPath],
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
      if (typeof manifest?.source !== "string") {
        return { kind: "unsupported", root: current, message: `${manifestPath} has no source folder` };
      }
      const sourceRoot = path.resolve(current, manifest.source);
      const file = path.resolve(document.uri.fsPath);
      if (file === sourceRoot || file.startsWith(`${sourceRoot}${path.sep}`)) {
        return { kind: "package", root: current, sourceRoot, manifest };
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

// openedPath spells a file as the workspace does. The toolchain reports real
// paths, and a folder may be open through a symlink.
async function openedPath(file, root) {
  const realFile = await fsp.realpath(file);
  const folders = (vscode.workspace.workspaceFolders || []).map((folder) => folder.uri.fsPath);
  for (const folder of [root, ...folders]) {
    const relative = path.relative(await fsp.realpath(folder), realFile);
    if (relative !== ".." && !relative.startsWith(`..${path.sep}`) && !path.isAbsolute(relative)) return path.join(folder, relative);
  }
  return file;
}

async function diagnosticLocation(span, route, fallback, snapshot) {
  const file = await openedPath(tooling.resolveDiagnosticPath(span.path, route.root, fallback), route.root);
  // An error can be in a dependency's folder, which the snapshot leaves out.
  if (!snapshot.has(file) && route.kind === "package") snapshot.set(file, digest(await fsp.readFile(file)));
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

async function renderDiagnostics(records, route, document, checked) {
  const snapshot = new Map(checked);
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
    const hints = Array.isArray(record.hints) ? record.hints.filter((hint) => !diagnostic.message.includes(hint)) : [];
    if (hints.length) diagnostic.message += `\n${hints.join("\n")}`;
    const missing = route.kind === "package" ? dependencies.missingDependency(record) : undefined;
    const fix = missing ? { ...missing, root: route.root, range: primary.range } : undefined;
    const relatedLocations = [];
    if (Array.isArray(record.related)) {
      for (const related of record.related) {
        if (!related.span) continue;
        const location = await diagnosticLocation(related.span, route, uri.fsPath, snapshot);
        if (location) relatedLocations.push({ location, message: related.message || "related location" });
      }
    }
    const values = grouped.get(uri.toString()) || { uri, entries: [] };
    values.entries.push({ primary, diagnostic, relatedLocations, fix });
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
  const args = ["check", route.kind === "package" ? route.root : document.uri.fsPath];
  const env = { ...process.env, AXIOM_DIAGNOSTIC_FORMAT: "json-v1" };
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
    const records = tooling.diagnosticRecords(result.stderr);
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
        missingDependencies.delete(key);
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
        missingDependencies.set(key, entries.flatMap(({ fix }) => fix ? [fix] : []));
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

// addDependency records one package in axiom.json. The command line tool owns
// the edit, so the editor and the terminal write the same entry.
async function addDependency(root, key, target, document, recheck) {
  if (!trusted("package editing", "file")) return false;
  const manifestPath = path.join(root, "axiom.json");
  if (vscode.workspace.textDocuments.some((item) => item.isDirty && item.uri.fsPath === manifestPath)) {
    void vscode.window.showWarningMessage(`Save ${manifestPath}, then add ${key} again.`);
    return false;
  }
  try {
    const options = { cwd: root };
    const found = await run(executable(document), ["pkg", "find", root, "--json"], options);
    const views = dependencies.packageList(found.stdout).find((item) => item.path === target)?.views || [];
    const args = ["pkg", "add", key, target, "--workspace", root];
    if (views.length > 1) {
      const view = await vscode.window.showQuickPick(views, { title: `API view of ${key}` });
      if (!view) return false;
      args.push("--api", view);
    }
    const result = await run(executable(document), args, options);
    if (result.code !== 0) throw new Error(result.stderr.trim() || `toolchain exited ${result.code}`);
    vscode.window.setStatusBarMessage(`Axiom: added ${key} to axiom.json`, 5000);
    await recheck(document);
    return true;
  } catch (error) {
    void vscode.window.showErrorMessage(`Axiom could not add ${key}: ${error.message}`);
    return false;
  }
}

function registerDependencies(context, recheck) {
  const selector = { language: "axiom", scheme: "file" };
  context.subscriptions.push(vscode.commands.registerCommand("axiom.addDependency",
    (root, key, target, document) => addDependency(root, key, target, document, recheck)));

  context.subscriptions.push(vscode.languages.registerCompletionItemProvider(selector, {
    async provideCompletionItems(document, position, cancellation) {
      if (!tooling.toolingAllowed(vscode.workspace.isTrusted, document.uri.scheme)) return undefined;
      const before = document.getText(new vscode.Range(new vscode.Position(0, 0), position));
      const current = dependencies.importContext(before);
      if (!current) return undefined;
      const route = await findWorkspaceRoute(document);
      if (route.kind !== "package" || cancellation.isCancellationRequested) return undefined;
      let packages = [];
      try {
        const result = await run(executable(document), ["pkg", "find", route.root, "--json"], { cwd: route.root }, cancellation);
        packages = dependencies.packageList(result.stdout);
      } catch { /* The package's own dependency keys are still useful. */ }
      if (cancellation.isCancellationRequested) return undefined;
      const range = new vscode.Range(position.translate(0, -current.prefix.length), position);
      const line = document.lineAt(position.line);
      const source = document.getText();
      return dependencies.importChoices(current, packages, route.manifest).map((choice, index) => {
        const item = new vscode.CompletionItem({ label: choice.label, description: choice.detail }, vscode.CompletionItemKind.Module);
        item.insertText = choice.label;
        item.range = range;
        item.sortText = String(index).padStart(5, "0");
        if (current.kind === "module") {
          // use MODULE becomes from KEY use MODULE, or joins the file's
          // import from KEY.
          const result = dependencies.importEdits(source, document.offsetAt(line.range.start), document.offsetAt(line.range.end), choice.key, choice.module);
          item.range = line.range;
          item.filterText = line.text.slice(0, position.character - current.prefix.length) + choice.module;
          item.insertText = result.line;
          item.additionalTextEdits = result.edits.map((edit) =>
            vscode.TextEdit.replace(new vscode.Range(document.positionAt(edit.start), document.positionAt(edit.end)), edit.text));
        }
        if (choice.add) {
          item.detail = "Adds the package to axiom.json";
          item.command = {
            command: "axiom.addDependency",
            title: "Add to axiom.json",
            arguments: [route.root, choice.add.key, choice.add.path, document]
          };
        }
        return item;
      });
    }
  }, " ", "{", ","));

  context.subscriptions.push(vscode.languages.registerCodeActionsProvider(selector, {
    provideCodeActions(document, range) {
      return (missingDependencies.get(document.uri.toString()) || [])
        .filter((fix) => fix.range.intersection(range))
        .flatMap(({ dependency, candidates, root }) => candidates.map((target) => {
          const title = `Add ${dependency} to axiom.json` + (candidates.length > 1 ? ` from ${target}` : "");
          const action = new vscode.CodeAction(title, vscode.CodeActionKind.QuickFix);
          action.isPreferred = candidates.length === 1;
          action.command = { command: "axiom.addDependency", title, arguments: [root, dependency, target, document] };
          return action;
        }));
    }
  }, { providedCodeActionKinds: [vscode.CodeActionKind.QuickFix] }));
}

function activate(context) {
  const diagnostics = vscode.languages.createDiagnosticCollection("axiom");
  const channel = vscode.window.createOutputChannel("Axiom");
  outputChannel = channel;
  context.subscriptions.push(diagnostics, channel);
  registerStandardLibraryHelp(context);
  registerDependencies(context, async (document) => {
    if (!document.isDirty) await checkDocument(document, diagnostics, channel, true);
  });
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
    missingDependencies.delete(document.uri.toString());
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
  missingDependencies.clear();
  outputChannel = undefined;
}

module.exports = { activate, deactivate, _test: { findWorkspaceRoute, formatDocument } };
