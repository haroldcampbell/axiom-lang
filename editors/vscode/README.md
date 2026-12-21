# Axiom Language for VS Code

The private Axiom extension provides syntax highlighting, **Format Document**
for the current editor buffer, and saved-source diagnostics in the Problems
panel. It runs with VS Code 1.85 or newer. Formatting, checking, dependency
suggestions and standard-library help use the configured Axiom installation.
Version 0.4.0 needs an Axiom release with `from KEY use` imports (M61).

Formatting snapshots the current buffer to a private sibling file, invokes
`axiom fmt --stdout`, and applies the result only if the document has not
changed while the formatter was running. It does not save the document.

Checking runs after save by default and is also available as **Axiom: Check
Saved Source**. A file in a package checks the whole package with
`axiom check PACKAGE`, including its dependencies. Any other file is checked
on its own. Newer checks supersede older responses, and a check skips
locations in files with unsaved edits.

## Use another package

Type `from ` to see your dependencies and nearby packages, then `use ` or `{`
after the key to see that package's modules. Typing `use ` alone lists the
modules of every nearby package: accepting one writes `from KEY use MODULE`, or
adds the module to the file's existing import from KEY. Accept a package that
isn't a dependency yet, and the extension adds it to `axiom.json`.

If you type the whole line yourself, save the file. The error offers the quick
fix **Add html_views to axiom.json**. When a package has several API views, the
extension asks which one to use.

Undo in the source file doesn't undo the change to `axiom.json`. Run
`axiom pkg fix` to list dependencies that no file uses.

## Standard-library help

With `use std.fs` in the editor, type `fs.` to see its public functions and
types. Type `fs.Open(` for parameter hints. As you move to the second
argument, the hint explains when the file is opened for reading or created
or truncated for writing. **Trigger Suggest** and **Trigger Parameter Hints**
request the same features manually.

Editor help reads the standard-library sources beside the configured
toolchain. It supports source-backed standard modules in trusted local
files, including unsaved edits. In Restricted Mode, syntax highlighting
remains available.

Set `axiom.executable` to a qualified executable path when
the extension should use an installation outside `PATH`. Set
`axiom.checkOnSave` to `false` to keep checking command-only.

## Install privately

If you already have `axiom-language-0.4.0.vsix`, go straight to installation.
To create the VSIX yourself, run this from the `axiom-lang` checkout with
Node.js 22.12 or newer and npm. The first run may download the packaging tool.

```sh
cd editors/vscode
npx --yes @vscode/vsce@4.1.1 package --allow-missing-repository
```

In VS Code, run **Extensions: Install from VSIX...** from the Command Palette
and select `axiom-language-0.4.0.vsix`. With the `code` command on your PATH,
you can also install it from the directory containing the file.

```sh
code --install-extension axiom-language-0.4.0.vsix
```

If the extension cannot find the executable, set its absolute path in
the workspace’s `.vscode/settings.json`. For example

```json
{
  "axiom.executable": "/Users/haroldcampbell/work/ai-experiments/axiom/axiom-lang/release/current/bin/axiom"
}
```

Open an `.ax` file and select Axiom as the language mode if VS Code has not
selected it automatically. From the checkout,
`test/highlighting.ax` has comments, escaped and raw text, a macro, and a
pipeline. Place the cursor on `quote!` and run **Developer: Inspect Editor Tokens
and Scopes** to see `keyword.other.quote.axiom` under `source.axiom`.

Share the VSIX directly with another developer for the same private install.
The extension lives in the Axiom source checkout and is packaged separately
from the native toolchain.

[VS Code instructions for installing a VSIX](https://code.visualstudio.com/docs/configure/extensions/extension-marketplace#_install-from-a-vsix)
