"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { importChoices, importContext, importEdits, missingDependency, packageList } = require("../src/dependencies");

const packages = [
  { name: "html_views", path: "../html-views", package: "a.b/html_views", views: ["1"], modules: ["template"], dependency: "" },
  { name: "store", path: "../store", package: "a.b/store", views: [], modules: ["db", "db.rows"], dependency: "data" },
  { name: "other", path: "../other", package: "a.b/other", views: [], modules: ["template"], dependency: "" }
];
const manifest = { dependencies: { data: { path: "../store" }, other: { package: "x.y/other", release: "1.0.0", api: "1" } } };

test("M61 6121: finds the import position in a from import", () => {
  assert.deepEqual(importContext("from "), { kind: "key", prefix: "" });
  assert.deepEqual(importContext("module main\n  from ht"), { kind: "key", prefix: "ht" });
  assert.deepEqual(importContext("from data use "), { kind: "item", key: "data", prefix: "" });
  assert.deepEqual(importContext("from data use db."), { kind: "item", key: "data", prefix: "db." });
  assert.deepEqual(importContext("from data use { db, "), { kind: "item", key: "data", prefix: "" });
  assert.deepEqual(importContext("from data use {\n\tdb, // rows\n\tdb.r"), { kind: "item", key: "data", prefix: "db.r" });
  assert.deepEqual(importContext("use "), { kind: "module", prefix: "" });
  assert.deepEqual(importContext("use db."), { kind: "module", prefix: "db." });
  for (const line of ["", "use", "use template ", "use template as ", "from data ", "from data use db ", "from data use { db as ",
    "from data use { db }\n", "let from = ", "// from ", "// use ", "return use ", "module main", "use template from "]) {
    assert.equal(importContext(line), undefined, line);
  }
});

test("M61 6121: offers dependencies, then nearby packages", () => {
  assert.deepEqual(importChoices(importContext("use "), packages, manifest), [
    { label: "db", detail: "from data", key: "data", module: "db", add: undefined },
    { label: "db.rows", detail: "from data", key: "data", module: "db.rows", add: undefined },
    { label: "template", detail: "from html_views", key: "html_views", module: "template", add: { key: "html_views", path: "../html-views" } }
  ]);
  // A released dependency's modules aren't known here, so its key stays.
  assert.deepEqual(importChoices(importContext("from "), packages, manifest).map((item) => item.label), ["data", "other", "html_views"]);
  assert.deepEqual(importChoices(importContext("from data use "), packages, manifest).map((item) => item.label), ["db", "db.rows"]);
  assert.deepEqual(importChoices(importContext("from html_views use { "), packages, manifest)[0].add, { key: "html_views", path: "../html-views" });
  assert.deepEqual(importChoices(importContext("from nothing use "), packages, manifest), []);
});

test("M61 6121: accepting a module joins the file's import from its dependency", () => {
  const apply = (source, line, key, module) => {
    const start = source.indexOf(`\n${line}\n`) + 1;
    const result = importEdits(source, start, start + line.length, key, module);
    let text = source.slice(0, start) + result.line + source.slice(start + line.length);
    const shift = result.line.length - line.length;
    for (const edit of [...result.edits].sort((a, b) => b.start - a.start)) {
      const at = (offset) => (offset >= start + line.length ? offset + shift : offset);
      text = text.slice(0, at(edit.start)) + edit.text + text.slice(at(edit.end));
    }
    return text;
  };
  assert.equal(apply("module main\nuse \n", "use ", "data", "db"), "module main\nfrom data use db\n");
  assert.equal(apply("module main\nfrom data use db\nuse \n", "use ", "data", "db.rows"), "module main\nfrom data use { db, db.rows }\n");
  assert.equal(apply("module main\nfrom data use { db }\nuse \n", "use ", "data", "db.rows"), "module main\nfrom data use { db, db.rows }\n");
  assert.equal(apply("module main\nfrom data use {\n\tdb,\n}\nuse x\n", "use x", "data", "db.rows"),
    "module main\nfrom data use {\n\tdb,\n\tdb.rows,\n}\n");
  assert.equal(apply("module main\nuse \nfrom data use db as d\n", "use ", "data", "db.rows"), "module main\nfrom data use { db as d, db.rows }\n");
  assert.equal(apply("module main\nfrom other use db\nuse \n", "use ", "data", "db"), "module main\nfrom other use db\nfrom data use db\n");
});

test("M59 5921: unusable tool output offers nothing", () => {
  assert.deepEqual(packageList("axiom: unknown command"), []);
  assert.deepEqual(packageList('{"schema":2,"packages":[1]}'), []);
  assert.equal(packageList(JSON.stringify({ schema: 1, packages })).length, 3);
});

test("M59 5922: only a missing dependency with a match has a fix", () => {
  const record = { kind: "resolver.missing-dependency", details: { dependency: "html_views", candidates: ["../html-views"] } };
  assert.deepEqual(missingDependency(record), record.details);
  assert.equal(missingDependency({ ...record, details: { dependency: "html_views", candidates: [] } }), undefined);
  assert.equal(missingDependency({ kind: "resolver.missing-module", details: record.details }), undefined);
});
