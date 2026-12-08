"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vscode = require("vscode");

async function open(uri) {
  const document = await vscode.workspace.openTextDocument(uri);
  await vscode.window.showTextDocument(document);
  return document;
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

  const formatPath = path.join(directRoot, "format.ax");
  const concretePath = path.join(directRoot, "concrete.ax");
  const workspacePath = path.join(packageRoot, "src", "quote.ax");
  const compact = "module main\nfn main()->i32{return 42}\n";
  fs.writeFileSync(formatPath, compact);
  fs.writeFileSync(concretePath,
    "module main\n\nfn main() -> i32 {\n\tvar []i32 values = []i32{1}\n\treturn 0\n}\n");
  fs.writeFileSync(path.join(packageRoot, "axiom.json"), JSON.stringify({
    schema: 1,
    package: "example.axiom/editor",
    release: "1.0.0",
    source: "src",
    dependencies: {},
    apiViews: { "1": ["quote.Quote"] }
  }, null, 2));
  fs.writeFileSync(path.join(packageRoot, "src", "main.ax"),
    "module main\n\nuse quote\n\nfn main() -> i32 {\n    return quote.Quote(40)\n}\n");
  fs.writeFileSync(workspacePath,
    "module quote\n\nfn Quote(amount i32) -> i32 {\n    return Missing(seed())\n}\n\nfn seed() -> i32 {\n    return 2\n}\n");

  const extension = vscode.extensions.getExtension("axiom-language.axiom-language");
  assert.ok(extension, "installed extension was not discovered");
  assert.equal(extension.packageJSON.version, "0.2.0");
  assert.equal(extension.packageJSON.capabilities.untrustedWorkspaces.supported, "limited");
  assert.ok(extension.packageJSON.contributes.grammars.some((item) => item.language === "axiom"));
  const extensionAPI = await extension.activate();

  const configuration = vscode.workspace.getConfiguration("axiom", folder.uri);
  await configuration.update("executable", executable, vscode.ConfigurationTarget.Workspace);
  await configuration.update("checkOnSave", false, vscode.ConfigurationTarget.Workspace);

  const languages = await vscode.languages.getLanguages();
  assert.ok(languages.includes("axiom"), "Axiom language contribution is missing");

  const formatDocument = await open(vscode.Uri.file(formatPath));
  assert.equal(formatDocument.languageId, "axiom");
  assert.equal(vscode.workspace.isTrusted, true, "acceptance workspace is unexpectedly restricted");
  assert.equal(vscode.workspace.getConfiguration("axiom", formatDocument.uri).get("executable"), executable);
  const beforeDisk = fs.readFileSync(formatPath, "utf8");
  const cancellation = { isCancellationRequested: false,
    onCancellationRequested() { return { dispose() {} }; } };
  const directEdits = await extensionAPI.formatDocument(formatDocument, cancellation);
  assert.equal(directEdits.length, 1, "formatter implementation returned no edit");
  const providerEdits = await vscode.commands.executeCommand(
    "vscode.executeFormatDocumentProvider", formatDocument.uri, { tabSize: 4, insertSpaces: true });
  assert.ok(Array.isArray(providerEdits) && providerEdits.length > 0,
    "Format Document provider returned no edit");
  const workspaceEdit = new vscode.WorkspaceEdit();
  workspaceEdit.set(formatDocument.uri, providerEdits);
  assert.equal(await vscode.workspace.applyEdit(workspaceEdit), true, "Format Document edit was not applied");
  assert.notEqual(formatDocument.getText(), compact, "Format Document did not change the buffer");
  assert.equal(fs.readFileSync(formatPath, "utf8"), beforeDisk, "Format Document saved the file");
  assert.equal(formatDocument.isDirty, true, "formatted buffer should remain unsaved");
  await vscode.commands.executeCommand("workbench.action.revertAndCloseActiveEditor");

  const concreteDocument = await open(vscode.Uri.file(concretePath));
  await vscode.commands.executeCommand("axiom.checkSource");
  let diagnostics = vscode.languages.getDiagnostics(concreteDocument.uri);
  assert.equal(diagnostics.length, 1, "direct check did not publish one diagnostic");
  assert.equal(diagnostics[0].code, "AX101");
  assert.match(diagnostics[0].message, /write 'var values \[\]i32 = \.\.\.'/u);
  assert.equal(concreteDocument.getText(diagnostics[0].range), "[]i32 ");
  const editor = vscode.window.activeTextEditor;
  await editor.edit((edit) => edit.insert(new vscode.Position(0, 0), "// unsaved\n"));
  await vscode.commands.executeCommand("axiom.checkSource");
  diagnostics = vscode.languages.getDiagnostics(concreteDocument.uri);
  assert.equal(diagnostics.length, 0, "unsaved source retained stale diagnostics");
  await vscode.commands.executeCommand("workbench.action.revertAndCloseActiveEditor");

  const workspaceDocument = await open(vscode.Uri.file(workspacePath));
  await vscode.commands.executeCommand("axiom.checkSource");
  diagnostics = vscode.languages.getDiagnostics(workspaceDocument.uri);
  assert.equal(diagnostics.length, 1, "workspace inspection did not publish one diagnostic");
  assert.equal(diagnostics[0].code, "AX102");
  assert.equal(workspaceDocument.getText(diagnostics[0].range), "Missing");

  console.log("P016 extension-host acceptance passed: format, direct diagnostics, hint, unsaved clearing, workspace diagnostics, highlighting contribution");
}

module.exports = { run };
