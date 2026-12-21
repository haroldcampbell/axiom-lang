"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const vscode = require("vscode");

async function open(uri) {
  const document = await vscode.workspace.openTextDocument(uri);
  await vscode.window.showTextDocument(document);
  return document;
}

async function waitFor(predicate, message) {
  const deadline = Date.now() + 10_000;
  while (!predicate()) {
    assert.ok(Date.now() < deadline, message);
    await new Promise((resolve) => setTimeout(resolve, 15));
  }
}

async function replaceBuffer(document, source) {
  const editor = await vscode.window.showTextDocument(document);
  const range = new vscode.Range(document.positionAt(0), document.positionAt(document.getText().length));
  assert.equal(await editor.edit((edit) => edit.replace(range, source)), true);
}

async function completion(document, offset, trigger = ".") {
  return vscode.commands.executeCommand("vscode.executeCompletionItemProvider",
    document.uri, document.positionAt(offset), trigger);
}

async function signature(document, trigger = "(") {
  const source = document.getText();
  return vscode.commands.executeCommand("vscode.executeSignatureHelpProvider",
    document.uri, document.positionAt(source.lastIndexOf("\r\n}")), trigger);
}

async function verifyStandardLibraryHelp(root, config, executable) {
  const sourcePath = path.join(root, "editor-help.ax");
  const saved = "module main\r\nfn main() -> i32 { return 0 }\r\n";
  fs.writeFileSync(sourcePath, saved);
  const document = await open(vscode.Uri.file(sourcePath));
  await config.update("executable", executable, vscode.ConfigurationTarget.Workspace);
  const header = "module main\r\nuse std.fs\r\nuse std.cli\r\nfn main() -> i32 {\r\n";
  const show = (body) => replaceBuffer(document, header + body + "\r\n}\r\n");
  await show('\tcli.Out("😀"); fs.');
  assert.equal(document.isDirty, true);
  let items = await completion(document, document.getText().indexOf("fs.") + 3);
  for (const label of ["Close", "Open", "ReadBytes", "ReadStatus", "ReadText"]) {
    assert.ok(items.items.some((item) => item.label === label), label + " completion is missing");
  }
  const openItem = items.items.find((item) => item.label === "Open");
  assert.equal(openItem.detail, "fs.Open(path text, write bool) -> (int, bool)");

  await show('\tcli.Out("😀"); fs.OpTail');
  items = await completion(document, document.getText().indexOf("Tail"), undefined);
  const item = items.items.find((entry) => entry.label === "Open");
  const range = item.range instanceof vscode.Range ? item.range : item.range.replacing;
  assert.equal(document.getText(range), "OpTail");
  const edit = new vscode.WorkspaceEdit();
  edit.replace(document.uri, range, String(item.insertText ?? item.label));
  assert.equal(await vscode.workspace.applyEdit(edit), true);
  assert.match(document.getText(), /fs\.Open\r\n/);

  await show("\tfs.Open(");
  let help = await signature(document);
  assert.equal(help.signatures[0].label, "fs.Open(path text, write bool) -> (int, bool)");
  assert.equal(help.activeParameter, 0);
  await show('\tfs.Open(choose("a,b", getName()), ');
  help = await signature(document, ",");
  assert.equal(help.activeParameter, 1);
  assert.match(String(help.signatures[0].parameters[1].documentation), /truncate/);
  const [start, end] = help.signatures[0].parameters[1].label;
  assert.equal(help.signatures[0].label.slice(start, end), "write bool");

  await show("\tcli.");
  items = await completion(document, document.getText().indexOf("cli.") + 4);
  assert.ok(items.items.some((entry) => entry.label === "Out"));
  await show("\t// fs.");
  items = await completion(document, document.getText().indexOf("fs.") + 3);
  assert.equal(items?.items.some((entry) => entry.label === "Open") ?? false, false);
  await replaceBuffer(document, document.getText().replace("use std.fs\r\n", "").replace("// fs.", "fs."));
  items = await completion(document, document.getText().indexOf("fs.") + 3);
  assert.equal(items?.items.some((entry) => entry.label === "Open") ?? false, false);
  assert.equal(fs.readFileSync(sourcePath, "utf8"), saved);
  await vscode.commands.executeCommand("workbench.action.revertAndCloseActiveEditor");
  console.log("P016 standard-library completion and signature help passed");
}

// M59 case 5922: an undeclared package is found, added and used without
// leaving the source file.
async function verifyDependencies(root, manifestPath, previous) {
  const library = path.join(root, "html-views");
  fs.mkdirSync(path.join(library, "src", "template"), { recursive: true });
  fs.writeFileSync(path.join(library, "axiom.json"), JSON.stringify({
    schema: 1, package: "example.axiom/html_views", release: "1.0.0", source: "src", dependencies: {},
    apiViews: { "1": ["template.Answer"] }
  }));
  const libraryFile = path.join(library, "src", "template", "module.ax");
  const librarySource = "module template\n\nfn Answer() -> i32 { return 1}\n\nfn Other() -> i32 { return 2}\n";
  fs.writeFileSync(libraryFile, librarySource);

  const app = path.dirname(manifestPath);
  const file = path.join(app, "src", "views", "module.ax");
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const source = "module views\nfrom html_views use template\n\nfn Show() -> i32 { return template.Answer()}\n";
  fs.writeFileSync(file, "module views\n");
  const editing = await open(vscode.Uri.file(file));
  const before = fs.readFileSync(manifestPath, "utf8");

  await replaceBuffer(editing, "module views\nfrom \n");
  let items = (await completion(editing, editing.getText().length - 1, " ")).items;
  let item = items.find((entry) => (entry.label.label || entry.label) === "html_views");
  assert.ok(item, "a nearby package was not offered after from");
  assert.equal(item.command.command, "axiom.addDependency");
  await replaceBuffer(editing, "module views\nuse \n");
  items = (await completion(editing, editing.getText().length - 1, " ")).items;
  item = items.find((entry) => (entry.label.label || entry.label) === "template");
  assert.ok(item, "exported modules were not offered after use");
  assert.equal(item.insertText, "from html_views use template");
  await replaceBuffer(editing, "module views\nfrom html_views use { \n");
  items = (await completion(editing, editing.getText().length - 1, " ")).items;
  assert.ok(items.some((entry) => (entry.label.label || entry.label) === "template"), "exported modules were not offered in braces");
  assert.equal(fs.readFileSync(manifestPath, "utf8"), before, "completion changed axiom.json");

  await replaceBuffer(editing, source);
  assert.equal(await editing.save(), true);
  await vscode.commands.executeCommand("axiom.checkSource");
  const [diagnostic] = vscode.languages.getDiagnostics(editing.uri);
  assert.match(diagnostic.message, /no dependency "html_views" in axiom\.json/u);
  assert.equal(diagnostic.message.split("found ../html-views").length, 2, "the hint is repeated");
  assert.equal(editing.getText(diagnostic.range), "html_views");
  const actions = await vscode.commands.executeCommand("vscode.executeCodeActionProvider", editing.uri, diagnostic.range);
  const action = actions.find((entry) => entry.title === "Add html_views to axiom.json");
  assert.ok(action, "the missing dependency has no quick fix");
  await vscode.commands.executeCommand(action.command.command, ...action.command.arguments);
  assert.deepEqual(JSON.parse(fs.readFileSync(manifestPath, "utf8")).dependencies, { html_views: { path: "../html-views" } });
  await waitFor(() => vscode.languages.getDiagnostics(editing.uri).length === 0, "the error stayed after the quick fix");

  // Formatting and completion work with the dependency in place.
  await replaceBuffer(editing, source.replace("from html_views", "from   html_views"));
  const edits = await vscode.commands.executeCommand("vscode.executeFormatDocumentProvider", editing.uri, { tabSize: 4, insertSpaces: true });
  assert.ok(edits?.length > 0, "a file that uses a dependency was not formatted");
  await replaceBuffer(editing, "module views\nfrom \n");
  items = (await completion(editing, editing.getText().length - 1, " ")).items;
  item = items.find((entry) => (entry.label.label || entry.label) === "html_views");
  assert.equal(item.command, undefined, "an existing dependency would be added again");

  // An error in the dependency's own source is shown there.
  await replaceBuffer(editing, source);
  assert.equal(await editing.save(), true);
  fs.writeFileSync(libraryFile, librarySource.replace("return 1", "return nope()"));
  await vscode.commands.executeCommand("axiom.checkSource");
  assert.equal(vscode.languages.getDiagnostics(vscode.Uri.file(libraryFile)).length, 1, "a dependency's error was dropped");
  fs.writeFileSync(libraryFile, librarySource);
  await vscode.commands.executeCommand("axiom.checkSource");
  assert.equal(vscode.languages.getDiagnostics(vscode.Uri.file(libraryFile)).length, 0);

  await vscode.commands.executeCommand("workbench.action.closeActiveEditor");
  fs.rmSync(path.dirname(file), { recursive: true });
  fs.rmSync(library, { recursive: true });
  await vscode.window.showTextDocument(previous);
  console.log("M59 dependency completion, quick fix, checking and formatting passed");
}

async function run() {
  const executable = process.env.AXIOM_PINNED_EXECUTABLE;
  assert.ok(executable && path.isAbsolute(executable), "AXIOM_PINNED_EXECUTABLE must be absolute");
  const folder = vscode.workspace.workspaceFolders?.[0];
  assert.ok(folder, "acceptance workspace is missing");
  const root = folder.uri.fsPath;
  const directRoot = path.join(root, "direct");
  const packageRoot = path.join(root, "package");
  fs.mkdirSync(directRoot, { recursive: true });
  fs.mkdirSync(path.join(packageRoot, "src"), { recursive: true });

  const formatPath = path.join(packageRoot, "src", "main.ax");
  const concretePath = path.join(directRoot, "concrete.ax");
  const workspacePath = path.join(packageRoot, "src", "quote", "module.ax");
  fs.mkdirSync(path.dirname(workspacePath), { recursive: true });
  const saved = "module main\n\nuse quote\n\nfn main() -> i32 {\n    return quote.Quote(40)\n}\n";
  const compact = "module main\nuse quote\nfn main()->i32{return quote.Quote(41)}\n";
  const directSource = "module main\r\n\r\n// 😀\r\nfn main() -> i32 {\r\n\tvar []i32 values = []i32{1}\r\n\treturn 0\r\n}\r\n";
  fs.writeFileSync(formatPath, saved);
  fs.writeFileSync(concretePath,
    directSource);
  fs.writeFileSync(path.join(packageRoot, "axiom.json"), JSON.stringify({
    schema: 1,
    package: "example.axiom/editor",
    release: "1.0.0",
    source: "src",
    dependencies: {},
    apiViews: { "1": ["quote.Quote"] }
  }, null, 2));
  const brokenQuote = "module quote\n\nfn Quote(amount i32) -> i32 {\n    return Missing(seed())\n}\n\nfn seed() -> i32 {\n    return 2\n}\n";
  const fixedQuote = brokenQuote.replace("Missing(seed())", "amount + seed()");
  fs.writeFileSync(workspacePath, fixedQuote);

  const extension = vscode.extensions.getExtension("axiom-language.axiom-language");
  assert.ok(extension, "installed extension was not discovered");
  assert.equal(extension.packageJSON.version, "0.3.0");
  assert.equal(extension.packageJSON.capabilities.untrustedWorkspaces.supported, "limited");
  assert.ok(extension.packageJSON.contributes.grammars.some((item) => item.language === "axiom"));
  const extensionAPI = await extension.activate();
  const restricted = process.env.AXIOM_TEST_RESTRICTED === "1";
  const controlDir = process.env.AXIOM_TEST_PROBE_DIR;
  const control = (name) => path.join(controlDir, name);
  const noScratch = () => assert.ok(fs.readdirSync(path.dirname(formatPath))
    .every((name) => !name.startsWith(".axiom-format-")), "formatter left scratch source behind");

  assert.equal(vscode.workspace.isTrusted, !restricted);
  if (restricted) {
    const document = await open(vscode.Uri.file(formatPath));
    assert.equal(document.languageId, "axiom");
    const edits = await vscode.commands.executeCommand(
      "vscode.executeFormatDocumentProvider", document.uri, { tabSize: 4, insertSpaces: true });
    assert.equal(edits?.length ?? 0, 0);
    await vscode.commands.executeCommand("axiom.checkSource");
    assert.equal(vscode.languages.getDiagnostics(document.uri).length, 0);
    await replaceBuffer(document, "module main\r\nuse std.fs\r\nfn main() -> i32 {\r\n\tfs.\r\n}\r\n");
    const completionResult = await completion(document, document.getText().indexOf("fs.") + 3);
    assert.equal(completionResult?.items.some((item) => item.label === "Open") ?? false, false);
    await replaceBuffer(document, document.getText().replace("fs.", "fs.Open("));
    assert.equal((await signature(document))?.signatures.length ?? 0, 0);
    await replaceBuffer(document, "module main\nuse \n");
    assert.equal((await completion(document, "module main\nuse ".length, " "))?.items.some((item) => item.command) ?? false, false);
    assert.equal(fs.existsSync(control("launches")), false, "Restricted Mode spawned the toolchain");
    noScratch();
    console.log("P016 Restricted Mode acceptance passed");
    return;
  }

  const configuration = vscode.workspace.getConfiguration("axiom", folder.uri);
  const probe = process.env.AXIOM_TEST_PROBE;
  await configuration.update("checkOnSave", false, vscode.ConfigurationTarget.Workspace);
  await verifyStandardLibraryHelp(directRoot, configuration, executable);
  await configuration.update("executable", probe, vscode.ConfigurationTarget.Workspace);

  const languages = await vscode.languages.getLanguages();
  assert.ok(languages.includes("axiom"), "Axiom language contribution is missing");

  const formatDocument = await open(vscode.Uri.file(formatPath));
  assert.equal(formatDocument.languageId, "axiom");
  assert.equal(vscode.workspace.isTrusted, true, "acceptance workspace is unexpectedly restricted");
  assert.equal(vscode.workspace.getConfiguration("axiom", formatDocument.uri).get("executable"), probe);
  const beforeDisk = fs.readFileSync(formatPath, "utf8");
  await replaceBuffer(formatDocument, compact);
  assert.equal(formatDocument.isDirty, true);
  const stockPath = path.join(path.dirname(formatPath), ".stock-format.ax");
  fs.writeFileSync(stockPath, compact);
  const stock = spawnSync(executable, ["fmt", "--stdout", stockPath], { cwd: root, encoding: "utf8" });
  fs.unlinkSync(stockPath);
  assert.equal(stock.status, 0, stock.stderr);
  const providerEdits = await vscode.commands.executeCommand(
    "vscode.executeFormatDocumentProvider", formatDocument.uri, { tabSize: 4, insertSpaces: true });
  assert.ok(Array.isArray(providerEdits) && providerEdits.length > 0,
    "Format Document provider returned no edit");
  const workspaceEdit = new vscode.WorkspaceEdit();
  workspaceEdit.set(formatDocument.uri, providerEdits);
  assert.equal(await vscode.workspace.applyEdit(workspaceEdit), true, "Format Document edit was not applied");
  assert.notEqual(formatDocument.getText(), compact, "Format Document did not change the buffer");
  assert.equal(formatDocument.getText(), stock.stdout);
  assert.equal(fs.readFileSync(formatPath, "utf8"), beforeDisk, "Format Document saved the file");
  assert.equal(formatDocument.isDirty, true, "formatted buffer should remain unsaved");
  noScratch();

  for (const tag of ["cancel-format", "stale-format"]) {
    await replaceBuffer(formatDocument, compact);
    fs.writeFileSync(control("hold"), tag);
    const cancellation = new vscode.CancellationTokenSource();
    const pending = extensionAPI.formatDocument(formatDocument, cancellation.token);
    await waitFor(() => fs.existsSync(control(`${tag}.ready`)), `${tag} never reached the running formatter`);
    if (tag === "cancel-format") {
      cancellation.cancel();
      await waitFor(() => fs.existsSync(control(`${tag}.cancelled`)), "formatter did not receive SIGTERM");
    } else {
      await replaceBuffer(formatDocument, compact.replace("41", "42"));
      fs.writeFileSync(control(`${tag}.release`), "");
    }
    assert.deepEqual(await pending, [], `${tag} returned a stale edit`);
    noScratch();
    cancellation.dispose();
  }

  await vscode.commands.executeCommand("workbench.action.revertAndCloseActiveEditor");

  const concreteDocument = await open(vscode.Uri.file(concretePath));
  await vscode.commands.executeCommand("axiom.checkSource");
  let diagnostics = vscode.languages.getDiagnostics(concreteDocument.uri);
  assert.equal(diagnostics.length, 1, "direct check did not publish one diagnostic");
  assert.equal(diagnostics[0].code, "AX101");
  assert.match(diagnostics[0].message, /write 'var values \[\]i32 = \.\.\.'/u);
  assert.equal(concreteDocument.getText(diagnostics[0].range), "[]i32 ");
  assert.equal(diagnostics[0].range.start.line, 4);
  const editor = vscode.window.activeTextEditor;
  await editor.edit((edit) => edit.insert(new vscode.Position(0, 0), "// unsaved\n"));
  await vscode.commands.executeCommand("axiom.checkSource");
  diagnostics = vscode.languages.getDiagnostics(concreteDocument.uri);
  assert.equal(diagnostics.length, 0, "unsaved source retained stale diagnostics");
  await replaceBuffer(concreteDocument, directSource.replace("var []i32 values", "var values []i32"));
  assert.equal(await concreteDocument.save(), true);
  await vscode.commands.executeCommand("axiom.checkSource");
  assert.equal(vscode.languages.getDiagnostics(concreteDocument.uri).length, 0);

  const workspaceDocument = await open(vscode.Uri.file(workspacePath));
  await replaceBuffer(workspaceDocument, brokenQuote);
  assert.equal(await workspaceDocument.save(), true);
  await vscode.commands.executeCommand("axiom.checkSource");
  diagnostics = vscode.languages.getDiagnostics(workspaceDocument.uri);
  assert.equal(diagnostics.length, 1, "workspace inspection did not publish one diagnostic");
  assert.equal(diagnostics[0].code, "AX102");
  assert.equal(workspaceDocument.getText(diagnostics[0].range), "Missing");

  await replaceBuffer(workspaceDocument, fixedQuote);
  const main = await open(vscode.Uri.file(formatPath));
  await vscode.commands.executeCommand("axiom.checkSource");
  assert.equal(vscode.languages.getDiagnostics(workspaceDocument.uri).length, 0,
    "saved-source diagnostic republished into dirty sibling");

  fs.writeFileSync(control("hold"), "stale-check");
  const older = vscode.commands.executeCommand("axiom.checkSource");
  await waitFor(() => fs.existsSync(control("stale-check.ready")), "old workspace check never ran");
  assert.equal(await workspaceDocument.save(), true);
  await vscode.window.showTextDocument(main);
  await vscode.commands.executeCommand("axiom.checkSource");
  await waitFor(() => fs.existsSync(control("stale-check.cancelled")), "new check did not cancel old check");
  fs.writeFileSync(control("stale-check.release"), "");
  await older;
  assert.equal(vscode.languages.getDiagnostics(workspaceDocument.uri).length, 0,
    "superseded workspace diagnostic replaced the current result");
  assert.deepEqual(fs.readdirSync(packageRoot).sort(), ["axiom.json", "src"]);

  const peer = vscode.workspace.workspaceFolders?.[1];
  assert.ok(peer, "acceptance requires a second workspace folder");
  const peerFile = path.join(peer.uri.fsPath, "other.ax");
  fs.writeFileSync(peerFile, directSource);
  const peerDocument = await open(vscode.Uri.file(peerFile));
  await vscode.commands.executeCommand("axiom.checkSource");
  assert.equal(vscode.languages.getDiagnostics(peerDocument.uri).length, 1);
  await vscode.window.showTextDocument(main);
  await vscode.commands.executeCommand("axiom.checkSource");
  assert.equal(vscode.languages.getDiagnostics(peerDocument.uri).length, 1,
    "package check cleared another workspace folder's diagnostics");

  const manifestPath = path.join(packageRoot, "axiom.json");
  const manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
  await verifyDependencies(root, manifestPath, main);
  fs.writeFileSync(manifestPath, JSON.stringify(manifest));
  const launchLog = fs.readFileSync(control("launches"), "utf8");

  await configuration.update("checkOnSave", true, vscode.ConfigurationTarget.Workspace);
  await replaceBuffer(peerDocument, directSource.replace("var []i32 values", "var values []i32"));
  assert.equal(await peerDocument.save(), true);
  await waitFor(() => fs.readFileSync(control("launches"), "utf8").length > launchLog.length,
    "saved source did not trigger the checker");
  await replaceBuffer(peerDocument, directSource);
  assert.equal(await peerDocument.save(), true);
  await waitFor(() => vscode.languages.getDiagnostics(peerDocument.uri).length === 1,
    "check on save did not publish the new diagnostic");

  await configuration.update("executable", path.join(controlDir, "missing-axiom"), vscode.ConfigurationTarget.Workspace);
  await replaceBuffer(main, compact);
  const failedEdits = await vscode.commands.executeCommand(
    "vscode.executeFormatDocumentProvider", main.uri, { tabSize: 4, insertSpaces: true });
  assert.equal(failedEdits?.length ?? 0, 0, "missing toolchain returned formatting edits");
  assert.equal(main.getText(), compact);
  noScratch();
  console.log("P016 trusted VSIX acceptance passed: dirty package formatting, cancellation, stale responses, Unicode/CRLF, M37 hint, workspace isolation, check on save and dirty sibling");
}

module.exports = { run };
