"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { importChoices, importContext, missingDependency, packageList } = require("../src/dependencies");

const packages = [
  { name: "html_views", path: "../html-views", package: "a.b/html_views", views: ["1"], modules: ["template"], dependency: "" },
  { name: "store", path: "../store", package: "a.b/store", views: [], modules: ["db", "db.rows"], dependency: "data" },
  { name: "other", path: "../other", package: "a.b/other", views: [], modules: ["template"], dependency: "" }
];
const manifest = { dependencies: { data: { path: "../store" }, other: { package: "x.y/other", release: "1.0.0", api: "1" } } };

test("M59 5921: finds the import position in a use line", () => {
  assert.deepEqual(importContext("use template from "), { kind: "key", module: "template", prefix: "" });
  assert.deepEqual(importContext("  use db.rows as r from ht"), { kind: "key", module: "db.rows", prefix: "ht" });
  assert.deepEqual(importContext("use "), { kind: "module", prefix: "" });
  assert.deepEqual(importContext("use db."), { kind: "module", prefix: "db." });
  for (const line of ["", "use", "use template ", "use template fr", "use template as ", "use template from key ",
    "let from = ", "// use template from ", "return use ", "module main"]) {
    assert.equal(importContext(line), undefined, line);
  }
});

test("M59 5921: offers dependencies, then nearby packages", () => {
  assert.deepEqual(importChoices(importContext("use "), packages, manifest), [
    { label: "db from data", detail: "../store", add: undefined },
    { label: "db.rows from data", detail: "../store", add: undefined },
    { label: "template from html_views", detail: "../html-views", add: { key: "html_views", path: "../html-views" } }
  ]);
  // A released dependency's modules aren't known here, so its key stays.
  assert.deepEqual(importChoices(importContext("use template from "), packages, manifest).map((item) => item.label), ["other", "html_views"]);
  assert.deepEqual(importChoices(importContext("use db from "), packages, manifest).map((item) => item.label), ["data", "other"]);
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
