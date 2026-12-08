"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const path = require("node:path");
const tooling = require("../src/tooling");

test("maps UTF-8 byte ranges to VS Code UTF-16 offsets across emoji and CRLF", () => {
  const source = "// 😀\r\nlet value =\r\n";
  const bytes = Buffer.from(source);
  const start = bytes.indexOf(Buffer.from("value"));
  assert.deepEqual(tooling.utf8Range(source, { start, end: start + 5 }), {
    start: source.indexOf("value"),
    end: source.indexOf("value") + 5
  });
});

test("parses direct json-v1 diagnostics and preserves hints", () => {
  const record = { schemaVersion: 1, code: "AX101", primary: { path: "a.ax", start: 4, end: 5 }, hints: ["write the name first"] };
  assert.deepEqual(tooling.diagnosticRecords("", `${JSON.stringify(record)}\n`, "file"), [record]);
  assert.deepEqual(tooling.diagnosticRecords("", "not json\n", "file"), []);
});

test("parses workspace inspection diagnostics", () => {
  const report = { schema: 1, diagnostics: [{ code: "AX102", span: { path: "src/main.ax", start: 1, end: 2 } }] };
  const [record] = tooling.diagnosticRecords(`${JSON.stringify(report)}\n`, "", "workspace");
  assert.deepEqual(record.primary, report.diagnostics[0].span);
});

test("recognizes only the supported dependency-free workspace graph", () => {
  assert.equal(tooling.isSupportedWorkspaceManifest({ schema: 1, source: "src", dependencies: {} }), true);
  assert.equal(tooling.isSupportedWorkspaceManifest({ schema: 1, source: "src", dependencies: { dep: {} } }), false);
  assert.equal(tooling.isSupportedWorkspaceManifest({ schema: 2, source: "src", dependencies: {} }), false);
});

test("resolves workspace-relative and direct diagnostic paths", () => {
  assert.equal(tooling.resolveDiagnosticPath("src/main.ax", "/tmp/example", "/tmp/fallback.ax"),
    path.normalize("/tmp/example/src/main.ax"));
  assert.equal(tooling.resolveDiagnosticPath("", "/tmp/example", "/tmp/fallback.ax"), "/tmp/fallback.ax");
});

test("rejects cancelled and stale formatter responses", () => {
  assert.equal(tooling.formatResponseCurrent(false, 7, 7), true);
  assert.equal(tooling.formatResponseCurrent(false, 7, 8), false);
  assert.equal(tooling.formatResponseCurrent(true, 7, 7), false);
});

test("compares saved workspace snapshots by membership and content", () => {
  const original = new Map([["axiom.json", "manifest"], ["src/main.ax", "main"], ["src/sibling.ax", "sibling"]]);
  assert.equal(tooling.sameSnapshot(original, new Map(original)), true);
  assert.equal(tooling.sameSnapshot(original, new Map(original).set("src/sibling.ax", "new")), false);
  assert.equal(tooling.sameSnapshot(original, new Map(original).set("src/new.ax", "new")), false);
});

test("allows tool execution only for trusted file resources", () => {
  assert.equal(tooling.toolingAllowed(true, "file"), true);
  assert.equal(tooling.toolingAllowed(false, "file"), false);
  assert.equal(tooling.toolingAllowed(true, "untitled"), false);
});
