"use strict";

const name = "[A-Za-z_][A-Za-z0-9_]*";
const moduleName = `${name}(?:\\.${name})*`;
const fromWord = new RegExp(`^[ \\t]*use[ \\t]+(${moduleName})(?:[ \\t]+as[ \\t]+${name})?[ \\t]+from[ \\t]+(${name})?$`, "u");
const moduleWord = new RegExp(`^[ \\t]*use[ \\t]+(${moduleName}\\.?)?$`, "u");

// importContext says what the cursor is completing in a use line. before is
// the line's text up to the cursor.
function importContext(before) {
  const from = fromWord.exec(before);
  if (from) return { kind: "key", module: from[1], prefix: from[2] || "" };
  const module = moduleWord.exec(before);
  if (module) return { kind: "module", prefix: module[1] || "" };
  return undefined;
}

// packageList reads the output of axiom pkg find --json.
function packageList(stdout) {
  try {
    const value = JSON.parse(stdout);
    if (value.schema === 1 && Array.isArray(value.packages)) return value.packages;
  } catch { /* An older toolchain has no pkg find. */ }
  return [];
}

// importChoices lists what can follow the cursor: this package's own
// dependencies first, then packages that accepting would add.
function importChoices(context, packages, manifest) {
  const declared = Object.keys(manifest?.dependencies || {});
  const used = packages.filter((item) => item.dependency);
  const addable = packages.filter((item) => !item.dependency && !declared.includes(item.name));
  if (context.kind === "module") {
    const choice = (item, key, add) => item.modules.map((module) =>
      ({ label: `${module} from ${key}`, detail: item.path, add: add ? { key, path: item.path } : undefined }));
    return [
      ...used.flatMap((item) => choice(item, item.dependency, false)),
      ...addable.flatMap((item) => choice(item, item.name, true))
    ];
  }
  const has = (item) => item.modules.includes(context.module);
  const keys = declared.filter((key) => {
    const item = used.find((candidate) => candidate.dependency === key);
    return !item || has(item);
  });
  return [
    ...keys.map((key) => ({ label: key, detail: used.find((item) => item.dependency === key)?.path || "dependency", add: undefined })),
    ...addable.filter(has).map((item) => ({ label: item.name, detail: item.path, add: { key: item.name, path: item.path } }))
  ];
}

// missingDependency returns the fix that a diagnostic record carries.
function missingDependency(record) {
  if (record?.kind !== "resolver.missing-dependency") return undefined;
  const { dependency, candidates } = record.details || {};
  if (typeof dependency !== "string" || !Array.isArray(candidates) || !candidates.length) return undefined;
  return { dependency, candidates };
}

module.exports = { importChoices, importContext, missingDependency, packageList };
