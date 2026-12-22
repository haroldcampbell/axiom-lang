"use strict";

const fs = require("node:fs/promises");
const { X_OK } = require("node:fs").constants;
const path = require("node:path");

const sourceLimit = 1024 * 1024;
const identifier = /^[A-Za-z_][A-Za-z0-9_]*$/;
const publicName = /^[A-Z][A-Za-z0-9_]*$/;
const closers = { "(": ")", "[": "]", "{": "}" };

function blockCommentEnd(source, start) {
  const end = source.indexOf("*/", start + 2);
  return end < 0 ? -1 : end + 2;
}

function literalEnd(source, start, nesting = 0) {
  if (nesting > 256) return -1;
  const interpolated = source[start] === "$";
  const quote = source[start + Number(interpolated)];
  let at = start + 1 + Number(interpolated);
  while (at < source.length) {
    if (source[at] === quote) return at + 1;
    if (quote !== String.fromCharCode(96) && source[at] === "\\") {
      at += 2;
      continue;
    }
    if (interpolated && source[at] === "$" && source[at + 1] === "{") {
      at = placeholderEnd(source, at + 2, nesting + 1);
      if (at < 0) return -1;
      continue;
    }
    at++;
  }
  return -1;
}

function literalStart(source, at) {
  return source[at] === '"' || source[at] === "'" ||
    source.charCodeAt(at) === 96 || source.startsWith('$"', at);
}

// placeholderEnd mirrors the compiler's scanPlaceholder (M62-FMT-02): the
// first ':' outside brackets, literals and comments starts a format spec,
// in which only {name} nests and quotes, '/' and '$' are plain.
function placeholderEnd(source, start, nesting) {
  let braces = 1;
  let inner = 0;
  for (let at = start; at < source.length;) {
    if (source.startsWith("//", at)) return -1;
    if (source.startsWith("/*", at)) {
      at = blockCommentEnd(source, at);
      if (at < 0) return -1;
      continue;
    }
    if (literalStart(source, at)) {
      at = literalEnd(source, at, nesting);
      if (at < 0) return -1;
      continue;
    }
    if (source[at] === ":" && braces === 1 && inner === 0) return specEnd(source, at + 1);
    if (source[at] === "(" || source[at] === "[") inner++;
    if ((source[at] === ")" || source[at] === "]") && inner > 0) inner--;
    if (source[at] === "{") braces++;
    if (source[at] === "}") {
      braces--;
      if (braces === 0) return at + 1;
    }
    at++;
  }
  return -1;
}

function specEnd(source, start) {
  for (let at = start; at < source.length; at++) {
    if (source[at] === "\n" || source[at] === "\r") return -1;
    if (source[at] === "}") return at + 1;
    if (source[at] === "{") {
      const close = source.indexOf("}", at + 1);
      if (close < 0) return -1;
      at = close;
    }
  }
  return -1;
}

function tokenize(source) {
  const tokens = [];
  const word = /[A-Za-z_][A-Za-z0-9_]*/y;
  for (let at = 0; at < source.length;) {
    const start = at;
    const ch = source[at];
    if (/\s/.test(ch)) {
      at++;
      continue;
    }
    if (source.startsWith("//", at)) {
      at = source.indexOf("\n", at + 2);
      if (at < 0) return { tokens, inTrivia: true };
      continue;
    }
    if (source.startsWith("/*", at)) {
      at = blockCommentEnd(source, at);
      if (at < 0) return { tokens, inTrivia: true };
      continue;
    }
    if (literalStart(source, at)) {
      at = literalEnd(source, at);
      if (at < 0) return { tokens, inTrivia: true };
      tokens.push({ value: "<literal>", start, end: at });
      continue;
    }
    word.lastIndex = at;
    const value = word.exec(source)?.[0] ?? (source.startsWith("->", at) ? "->" : ch);
    at += value.length;
    tokens.push({ value, start, end: at });
  }
  return { tokens, inTrivia: false };
}

function importedModules(tokens) {
  const imports = new Map();
  let at = 0;
  while (["module", "use", ";"].includes(tokens[at]?.value)) {
    const kind = tokens[at++].value;
    if (kind === ";") continue;
    const parts = [];
    if (!identifier.test(tokens[at]?.value ?? "")) break;
    parts.push(tokens[at++].value);
    while (tokens[at]?.value === "." && identifier.test(tokens[at + 1]?.value ?? "")) {
      at++;
      parts.push(tokens[at++].value);
    }
    if (kind === "use") {
      const qualifier = parts.at(-1);
      const isStandard = parts[0] === "std" && parts.length === 2;
      imports.set(qualifier, !imports.has(qualifier) && isStandard ? qualifier : undefined);
    }
  }
  return imports;
}

function qualifiedMember(tokens, dot, imports) {
  const qualifier = tokens[dot - 1]?.value;
  if (tokens[dot]?.value !== "." || tokens[dot - 2]?.value === ".") return undefined;
  return imports.get(qualifier);
}

function completionContext(source, offset) {
  const { tokens, inTrivia } = tokenize(source.slice(0, offset));
  if (inTrivia || !tokens.length || tokens.at(-1).end !== offset) return undefined;
  const last = tokens.at(-1);
  const prefix = identifier.test(last.value) ? last.value : "";
  const dot = tokens.length - (prefix ? 2 : 1);
  const module = qualifiedMember(tokens, dot, importedModules(tokens));
  if (!module) return undefined;
  const suffix = /^[A-Za-z0-9_]*/.exec(source.slice(offset))[0];
  return { module, prefix, start: offset - prefix.length, end: offset + suffix.length };
}

function signatureContext(source, offset) {
  const { tokens, inTrivia } = tokenize(source.slice(0, offset));
  if (inTrivia) return undefined;
  const imports = importedModules(tokens);
  const stack = [];
  for (let at = 0; at < tokens.length; at++) {
    const { value } = tokens[at];
    if (Object.hasOwn(closers, value)) {
      const name = tokens[at - 1]?.value;
      const module = value === "(" && publicName.test(name ?? "")
        ? qualifiedMember(tokens, at - 2, imports)
        : undefined;
      stack.push({ close: closers[value], module, name, argument: 0 });
    } else if (value === stack.at(-1)?.close) {
      stack.pop();
    } else if (value === "," && stack.at(-1)?.module) {
      stack.at(-1).argument++;
    }
  }
  return stack.findLast((frame) => frame.module);
}

function declarationEnd(tokens, start, endToken, limit = tokens.length) {
  const stack = [];
  for (let at = start; at < limit; at++) {
    const { value } = tokens[at];
    if (!stack.length && value === endToken) return at;
    if (value === "<") stack.push(">");
    else if (value === stack.at(-1)) stack.pop();
    else if (value === "(" || value === "[") stack.push(closers[value]);
  }
  return -1;
}

function signatureParameters(tokens, start, end, source) {
  const parameters = [];
  while (start < end) {
    const separator = declarationEnd(tokens, start, ",", end);
    const next = separator < 0 ? end : separator;
    const name = tokens[start].value;
    const type = source.slice(tokens[start].end, tokens[next - 1].end);
    parameters.push({ name, label: [name, type.trim().replace(/\s+/g, " ")].join(" ") });
    start = next + 1;
  }
  return parameters;
}

function moduleMembers(source, module) {
  const { tokens } = tokenize(source);
  // The library's own files say module stdlib.NAME.
  if (tokens[0]?.value !== "module" || tokens.slice(1, 4).map(({ value }) => value).join("") !== `stdlib.${module}`) return [];
  const items = [];
  let braces = 0;
  for (let at = 2; at < tokens.length; at++) {
    const { value } = tokens[at];
    if (value === "{") braces++;
    if (value === "}") braces--;
    if (braces !== 0) continue;
    const name = tokens[at + 1]?.value;
    if (!publicName.test(name ?? "")) continue;
    if (value === "type") {
      items.push({ kind: tokens[at + 2]?.value ?? "type", name });
      continue;
    }
    if (value !== "fn") continue;
    let opening = at + 2;
    if (tokens[opening]?.value === "<") {
      const close = declarationEnd(tokens, opening + 1, ">");
      if (close < 0) continue;
      opening = close + 1;
    }
    if (tokens[opening]?.value !== "(") continue;
    const closing = declarationEnd(tokens, opening + 1, ")");
    if (closing < 0) continue;
    const body = declarationEnd(tokens, closing + 1, "{");
    if (body < 0) continue;
    const parameters = signatureParameters(tokens, opening + 1, closing, source);
    const typeParameters = source.slice(tokens[at + 1].end, tokens[opening].start).trim();
    const result = source.slice(tokens[closing].end, tokens[body].start).trim().replace(/\s+/g, " ");
    const header = name + typeParameters + "(";
    const label = header + parameters.map((parameter) => parameter.label).join(", ") + ")" +
      (result ? " " + result : "");
    items.push({ kind: "function", name, label, parameters, parameterStart: header.length });
    at = body - 1;
  }
  return items.sort((left, right) => left.name.localeCompare(right.name, "en"));
}

const filesystemDocs = {
  Open: {
    summary: "Open a file and return its handle and a success flag. On failure, returns 0 and false.",
    path: "Path to the file, relative to the program’s working directory or absolute.",
    write: "Use false to read. Use true to create a file or truncate an existing file for writing."
  },
  Close: {
    summary: "Close the file and consume its handle. Returns whether closing succeeded.",
    handle: "Handle returned by a successful fs.Open call."
  },
  ReadText: {
    summary: "Read a whole regular file and validate UTF-8. Failures return empty text and a ReadStatus.",
    path: "Path to the regular file.",
    limit: "Maximum input size in bytes, from 0 through 1 MiB inclusive."
  },
  ReadBytes: {
    summary: "Read a whole regular file as raw bytes. Failures return an empty slice and a ReadStatus.",
    path: "Path to the regular file.",
    limit: "Maximum input size in bytes, from 0 through 1 MiB inclusive."
  }
};

async function resolveExecutable(configured, cwd, searchPath) {
  const candidates = /[\\/]/.test(configured)
    ? [path.resolve(cwd, configured)]
    : searchPath.split(path.delimiter).map((directory) => path.resolve(cwd, directory, configured));
  for (const candidate of candidates) {
    try {
      const file = await fs.realpath(candidate);
      if (!(await fs.stat(file)).isFile()) continue;
      await fs.access(file, X_OK);
      return file;
    } catch {
      // Continue PATH lookup when an executable is unavailable.
    }
  }
  return undefined;
}

function createLibraryIndex() {
  const cache = new Map();
  return async function members(configured, cwd, module, searchPath = process.env.PATH ?? "") {
    if (!identifier.test(module)) return [];
    const executable = await resolveExecutable(configured, cwd, searchPath);
    if (!executable) return [];
    const directory = path.dirname(executable);
    const roots = [path.join(directory, "src", "stdlib"), path.resolve(directory, "../lib/axiom/src/stdlib")];
    for (const root of roots) {
      const file = path.join(root, module, "module.ax");
      try {
        const stat = await fs.stat(file);
        if (!stat.isFile() || stat.size > sourceLimit) return [];
        const stamp = [stat.dev, stat.ino, stat.size, stat.mtimeMs, stat.ctimeMs].join(":");
        const cached = cache.get(file);
        if (cached?.stamp === stamp) return cached.items;
        const items = moduleMembers(await fs.readFile(file, "utf8"), module);
        if (cache.size >= 64) cache.delete(cache.keys().next().value);
        cache.set(file, { stamp, items });
        return items;
      } catch (error) {
        if (error.code !== "ENOENT") return [];
      }
    }
    return [];
  };
}

module.exports = { literalEnd, completionContext, signatureContext, moduleMembers, filesystemDocs, createLibraryIndex };
