"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs/promises");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { completionContext, signatureContext, moduleMembers, createLibraryIndex } = require("../src/stdlib-help");

const header = "module main\r\nuse std.fs\r\nuse std.cli\r\n";
const context = (query, source) => query(source, source.length);

test("completion uses live imports and replaces just the member", () => {
  const text = header + 'fn main() { cli.Out("😀"); fs.OpZZ }';
  const cursor = text.indexOf("ZZ");
  const result = completionContext(text, cursor);
  assert.equal(result.module, "fs");
  assert.equal(result.prefix, "Op");
  assert.equal(text.slice(result.start, result.end), "OpZZ");
  assert.equal(context(completionContext, header + "fn main() { cli.").module, "cli");
  assert.equal(context(completionContext, "module main\nfn main() { fs."), undefined);
  assert.equal(context(completionContext, "module main\nuse vendor.fs\nfn main() { fs."), undefined);
  assert.equal(context(completionContext, header + "use vendor.fs\nfn main() { fs."), undefined);
});

test("comments and string bodies do not query module members", () => {
  for (const suffix of [
    "// fs.",
    "/* fs.",
    '"fs.',
    String.fromCharCode(96) + "fs.",
    '$"prefix \x24{Nested("}")} fs.',
    "record.fs."
  ]) {
    assert.equal(context(completionContext, header + "fn main() { " + suffix), undefined, suffix);
  }
  assert.equal(context(signatureContext, header + 'fn main() { "fs.Open('), undefined);
  assert.equal(context(completionContext, 'module main\n// use std.fs\nfn main() { fs.'), undefined);
});

test("signature help counts commas within the current argument list", () => {
  const start = header + "fn main() { fs.Open(";
  assert.equal(context(signatureContext, start).argument, 0);
  const nested = start + 'Select("a,b", Box{X: [1, 2]}), ';
  assert.equal(context(signatureContext, nested).argument, 1);
  assert.equal(context(signatureContext, start + "fs.ReadText(").name, "ReadText");
  assert.equal(context(signatureContext, start + '"input.txt", false)'), undefined);
  assert.equal(context(signatureContext, start + '$"a \x24{F("x,y", 2)}", /* , */ ').argument, 1);
});

test("the module index retains public types and complete function signatures", () => {
  const members = moduleMembers(
    "module stdlib.fs\n// fn Hidden() {}\ntype ReadStatus enum { Ok }\n" +
    "fn Open(path text, write bool) -> (int, bool) { let inner = fn() {} }\n" +
    "fn private() {}\nfn WithTemp(callback fn(text, bool) -> bool, values[] byte) -> bool {}\n", "fs");
  assert.deepEqual(members.map((member) => member.name), ["Open", "ReadStatus", "WithTemp"]);
  assert.equal(members[0].label, "Open(path text, write bool) -> (int, bool)");
  assert.equal(members[1].kind, "enum");
  assert.deepEqual(members[2].parameters.map((parameter) => parameter.label),
    ["callback fn(text, bool) -> bool", "values [] byte"]);
  assert.deepEqual(moduleMembers("module stdlib.unrelated\nfn Open() {}", "fs"), []);
});

test("lookup reads the selected distribution, refreshes, and handles unavailable sources", async (t) => {
  const root = await fs.mkdtemp(path.join(os.tmpdir(), "axiom-editor-index-"));
  t.after(() => fs.rm(root, { recursive: true, force: true }));
  const lookup = createLibraryIndex();
  const installed = path.join(root, "installed");
  const bin = path.join(installed, "bin");
  const distribution = path.join(root, "unpacked");
  const installedSource = path.join(installed, "lib", "axiom", "src", "stdlib");
  const unpackedSource = path.join(distribution, "src", "stdlib");
  for (const directory of [bin, path.join(installedSource, "fs"), path.join(unpackedSource, "fs")]) {
    await fs.mkdir(directory, { recursive: true });
  }
  await fs.writeFile(path.join(bin, "axiom"), "never executed", { mode: 0o700 });
  await fs.writeFile(path.join(distribution, "axiom"), "never executed", { mode: 0o700 });
  const installedFS = path.join(installedSource, "fs", "module.ax");
  await fs.writeFile(installedFS, "module stdlib.fs\nfn Open() {}");
  await fs.writeFile(path.join(unpackedSource, "fs", "module.ax"), "module stdlib.fs\nfn Other() {}");
  const alias = path.join(root, "current");
  await fs.symlink(installed, alias);
  assert.equal((await lookup("axiom", root, "fs", path.join(alias, "bin")))[0].name, "Open");
  await fs.writeFile(installedFS, "module stdlib.fs\nfn Updated() {}");
  assert.equal((await lookup(path.join(bin, "axiom"), root, "fs"))[0].name, "Updated");
  await fs.unlink(alias);
  await fs.symlink(distribution, alias);
  assert.equal((await lookup(path.join(alias, "axiom"), root, "fs"))[0].name, "Other");
  assert.deepEqual(await lookup(path.join(alias, "axiom"), root, "enums"), []);
  assert.deepEqual(await lookup(path.join(root, "missing"), root, "fs"), []);
});

test("placeholder scanner agrees with the compiler on M62 case 6225", async () => {
  const { literalEnd } = require("../src/stdlib-help");
  const table = path.join(__dirname, "..", "..", "..", "testdata", "m62-formatted-interpolation", "6225-literals.txt");
  const lines = (await fs.readFile(table, "utf8")).split("\n").filter((line) => line !== "");
  assert.ok(lines.length >= 15);
  for (const line of lines) assert.equal(literalEnd(line, 0), line.length, line);
});
