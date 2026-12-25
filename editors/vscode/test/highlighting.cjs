const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const path = require("node:path");
const { Registry, INITIAL } = require("vscode-textmate");
const oniguruma = require("vscode-oniguruma");

const extension = path.join(__dirname, "..");
const readJSON = (name) => JSON.parse(readFileSync(path.join(extension, name), "utf8"));

async function main() {
  const manifest = readJSON("package.json");
  const [language] = manifest.contributes.languages;
  const [contribution] = manifest.contributes.grammars;
  assert.equal(language.id, "axiom");
  assert.deepEqual(language.extensions, [".ax"]);
  assert.equal(contribution.language, language.id);
  assert.deepEqual(readJSON(language.configuration).comments, {
    lineComment: "//",
    blockComment: ["/*", "*/"]
  });

  await oniguruma.loadWASM(readFileSync(require.resolve("vscode-oniguruma/release/onig.wasm")));
  const registry = new Registry({
    onigLib: Promise.resolve({
      createOnigScanner: oniguruma.createOnigScanner,
      createOnigString: oniguruma.createOnigString
    }),
    loadGrammar: async () => readJSON(contribution.path)
  });
  const grammar = await registry.loadGrammar(contribution.scopeName);
  assert.equal(contribution.scopeName, "source.axiom");
  const lines = [
    ...readFileSync(path.join(__dirname, "highlighting.ax"), "utf8").split("\n"),
    "type Scope enum<text> {}",
    'type Reports enum<authority.Scope> { Write: "reports.write" }',
    "fn write(values mut []i32) { values[0] = 42 }",
    "fn forward(values mut []i32) {",
    "  let callback fn(mut []i32) = write",
    "  callback(mut values)",
    "}"
  ];
  let state = INITIAL;
  const tokens = lines.map((line) => {
    const result = grammar.tokenizeLine(line, state);
    state = result.ruleStack;
    return result.tokens;
  });

  function check(lineStart, fragment, expected) {
    const lineIndex = lines.findIndex((line) => line.trimStart().startsWith(lineStart));
    assert.ok(lineIndex >= 0, lineStart);
    const start = lines[lineIndex].indexOf(fragment);
    assert.ok(start >= 0, fragment);
    for (let offset = start; offset < start + fragment.length; offset += 1) {
      const token = tokens[lineIndex].find(({ startIndex, endIndex }) =>
        startIndex <= offset && offset < endIndex
      );
      assert.equal(token?.scopes[0], contribution.scopeName);
      assert.equal(token?.scopes.at(-1), expected, `${lineStart}: ${fragment} at ${offset}`);
    }
  }

  check("type Scope", "enum", "storage.type.axiom");
  check("type Reports", "authority.Scope", "entity.name.type.axiom");
  check("module", "main", "entity.name.namespace.axiom");
  check("use", "std.syntax", "entity.name.namespace.axiom");
  check("from data", "from", "keyword.other.module.axiom");
  check("from data", "data", "entity.name.namespace.axiom");
  check("from data", "use", "keyword.other.module.axiom");
  check("from data", "db.rows", "entity.name.namespace.axiom");
  check("from data", "as", "keyword.other.module.axiom");
  check("from data", "store", "entity.name.namespace.axiom");
  check("from auth", "from", "keyword.other.module.axiom");
  check("from auth", "auth", "entity.name.namespace.axiom");
  check("from auth", "use", "keyword.other.module.axiom");
  check("from auth", "{", "punctuation.section.block.begin.axiom");
  check("web,", "web", "entity.name.namespace.axiom");
  check("web,", ",", "punctuation.separator.axiom");
  check("web,", "// tokens", "comment.line.double-slash.axiom");
  check("client.linux", "client.linux", "entity.name.namespace.axiom");
  check("client.linux", "as", "keyword.other.module.axiom");
  check("client.linux", "native", "entity.name.namespace.axiom");
  check("}", "}", "punctuation.section.block.end.axiom");
  check("let from", "from", "source.axiom");
  check("let as", "as", "source.axiom");
  check("let as", "from", "source.axiom");
  check("/*", "Nested-looking /* delimiters end here", "comment.block.axiom");
  check("/*", "Score", "entity.name.type.axiom");
  check("/*", "42", "constant.numeric.integer.axiom");
  check("//", '"not text"', "comment.line.double-slash.axiom");
  check("macro", "Twice", "entity.name.function.axiom");
  check("macro", "i32", "support.type.primitive.axiom");
  check("return quote", "quote!", "keyword.other.quote.axiom");
  check("return quote", "splice", "support.function.splice.axiom");
  check("fn main", "main", "entity.name.function.axiom");
  check("let return_value", "return_value", "source.axiom");
  check("let return_value", "quote!", "string.quoted.double.axiom");
  check("let return_value", '\\"', "constant.character.escape.axiom");
  check("let return_value", "/* delimiter */", "string.quoted.double.axiom");
  check("let raw", "// literal", "string.quoted.other.raw.axiom");
  check("line two", "\\n /* literal */", "string.quoted.other.raw.axiom");
  check("let marker", "\\x41", "constant.character.escape.axiom");
  check("let quote", "quote", "source.axiom");
  check("let quote", "true", "constant.language.axiom");
  check("if quote", "len", "support.function.builtin.axiom");
  check("return Twice!", "Twice!", "entity.name.function.macro.axiom");
  check("return Twice!", "|>", "keyword.operator.axiom");
  check("let mask", "0xff_ff", "constant.numeric.integer.axiom");
  check("fn total", "...", "keyword.operator.axiom");
  check("fn total", "i32", "support.type.primitive.axiom");
  check("let each", "...", "keyword.operator.axiom");
  check("return len([] i32", "...", "keyword.operator.axiom");
  check("fn write", "mut", "storage.modifier.axiom");
  check("let callback", "mut", "storage.modifier.axiom");
  check("callback(mut", "mut", "storage.modifier.axiom");
  check("let shown", "mask ", "string.interpolated.axiom");
  check("let shown", "${", "punctuation.section.embedded.begin.axiom");
  check("let shown", ":#010x", "constant.other.placeholder.axiom");
  check("let shown", "len", "support.function.builtin.axiom");
  check("let shown", ":4", "constant.other.placeholder.axiom");
  check("let shown", '"<3', "constant.other.placeholder.axiom");
  check("let shown", "width", "variable.other.axiom");
  console.log("47 highlighting checks passed");
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
