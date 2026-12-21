"use strict";

const name = "[A-Za-z_][A-Za-z0-9_]*";
const moduleName = `${name}(?:\\.${name})*`;
const keyWord = new RegExp(`(?:^|\\n)[ \\t]*from[ \\t]+(${name})?$`, "u");
const itemWord = new RegExp(`(?:^|\\n)[ \\t]*from[ \\t]+(${name})[ \\t]+use[ \\t]+(${moduleName}\\.?)?$`, "u");
const blockStart = new RegExp(`(?:^|\\n)[ \\t]*from[ \\t]+(${name})[ \\t]+use[ \\t]*\\{([^{}]*)$`, "u");
const blockItem = new RegExp(`(?:^|[\\s,{])(${moduleName}\\.?)?$`, "u");
const useWord = new RegExp(`(?:^|\\n)[ \\t]*use[ \\t]+(${moduleName}\\.?)?$`, "u");

// importContext says what the cursor is completing in an import. before is
// the file's text up to the cursor, so a list in braces can span lines.
//   from KEY            kind "key": a dependency key
//   from KEY use M      kind "item": a module of KEY, also inside { ... }
//   use M               kind "module": a module of any dependency
function importContext(before) {
  const line = before.slice(before.lastIndexOf("\n") + 1);
  if (line.includes("//")) return undefined;
  const key = keyWord.exec(before);
  if (key) return { kind: "key", prefix: key[1] || "" };
  const item = itemWord.exec(before);
  if (item) return { kind: "item", key: item[1], prefix: item[2] || "" };
  const block = blockStart.exec(before);
  if (block) {
    const inside = block[2].replace(/\/\/[^\n]*/gu, "");
    if (/(?:^|[\s,{])as[ \t]+[A-Za-z0-9_]*$/u.test(inside) || /[A-Za-z0-9_.][ \t]+$/u.test(inside)) return undefined;
    const last = blockItem.exec(inside);
    if (last) return { kind: "item", key: block[1], prefix: last[1] || "" };
    return undefined;
  }
  const use = useWord.exec(before);
  if (use) return { kind: "module", prefix: use[1] || "" };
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
  const add = (item, key) => (declared.includes(key) ? undefined : { key, path: item.path });
  if (context.kind === "key") {
    return [
      ...declared.map((key) => ({ label: key, detail: used.find((item) => item.dependency === key)?.path || "dependency", add: undefined })),
      ...addable.map((item) => ({ label: item.name, detail: item.path, add: { key: item.name, path: item.path } }))
    ];
  }
  if (context.kind === "item") {
    const item = used.find((candidate) => candidate.dependency === context.key) ||
      addable.find((candidate) => candidate.name === context.key);
    if (!item) return [];
    return item.modules.map((module) => ({ label: module, detail: item.path, key: context.key, module, add: add(item, context.key) }));
  }
  const choice = (item, key) => item.modules.map((module) =>
    ({ label: module, detail: `from ${key}`, key, module, add: add(item, key) }));
  return [
    ...used.flatMap((item) => choice(item, item.dependency)),
    ...addable.flatMap((item) => choice(item, item.name))
  ];
}

// importGroup finds the file's import from key, outside the given range.
function importGroup(source, key, skipStart, skipEnd) {
  const group = new RegExp(`^[ \\t]*from[ \\t]+${key}[ \\t]+use[ \\t]*(\\{[^{}]*\\}|${moduleName}(?:[ \\t]+as[ \\t]+${name})?)`, "gmu");
  for (let found = group.exec(source); found; found = group.exec(source)) {
    const end = found.index + found[0].length;
    if (end <= skipStart || found.index >= skipEnd) return { start: found.index, end, text: found[0], items: found[1] };
  }
  return undefined;
}

// importEdits turns the use line from lineStart to lineEnd into an import of
// module from key. When the file already imports from key, the line goes and
// the module joins that import; axiom fmt sorts it later.
function importEdits(source, lineStart, lineEnd, key, module) {
  const group = importGroup(source, key, lineStart, lineEnd);
  if (!group) return { line: `from ${key} use ${module}`, edits: [] };
  const lineBreak = source[lineEnd] === "\n" ? 1 : 0;
  let edit;
  if (!group.items.startsWith("{")) {
    const head = group.text.slice(0, group.text.length - group.items.length);
    edit = { start: group.start, end: group.end, text: `${head}{ ${group.items}, ${module} }` };
  } else if (group.items.includes("\n")) {
    const close = group.end - 1;
    const lineOpen = source.lastIndexOf("\n", close - 1) + 1;
    const before = source.slice(lineOpen, close);
    const indent = (source.slice(group.start + group.text.indexOf("{") + 1).match(/\n([ \t]*)\S/u) || [, "\t"])[1];
    if (before.trim() === "") {
      edit = { start: lineOpen, end: lineOpen, text: `${indent}${module},\n` };
    } else {
      const comma = before.trimEnd().endsWith(",") ? "" : ",";
      edit = { start: lineOpen + before.trimEnd().length, end: lineOpen + before.trimEnd().length, text: `${comma}\n${indent}${module},\n` };
    }
  } else {
    const inner = group.items.slice(1, -1).trim().replace(/,$/u, "");
    const open = group.start + group.text.length - group.items.length;
    edit = { start: open, end: group.end, text: inner ? `{ ${inner}, ${module} }` : `{ ${module} }` };
  }
  return { line: "", edits: [edit, { start: lineEnd, end: lineEnd + lineBreak, text: "" }] };
}

// missingDependency returns the fix that a diagnostic record carries.
function missingDependency(record) {
  if (record?.kind !== "resolver.missing-dependency") return undefined;
  const { dependency, candidates } = record.details || {};
  if (typeof dependency !== "string" || !Array.isArray(candidates) || !candidates.length) return undefined;
  return { dependency, candidates };
}

module.exports = { importChoices, importContext, importEdits, missingDependency, packageList };
