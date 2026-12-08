# Axiom Language for VS Code

The private Axiom extension provides syntax highlighting, **Format Document**
for the current editor buffer, and saved-source diagnostics in the Problems
panel. It runs with VS Code 1.85 or newer. Highlighting works without the
toolchain; formatting and checking use the configured `axiom` executable.

Formatting snapshots the current buffer to a private sibling file, invokes
`axiom fmt --stdout`, and applies the result only if the document has not
changed while the formatter was running. It does not save the document.

Checking runs after save by default and is also available as **Axiom: Check
Saved Source**. A single file uses the direct `axiom check` JSON-v1 route. A
manifested package uses `axiom inspect --workspace` only for the supported
dependency-free local graph (`schema: 1`, `source: "src"`, and empty
`dependencies`). Other dependency graphs are rejected instead of being
partially checked. Newer checks supersede older responses, and byte ranges
from the toolchain are converted to VS Code UTF-16 ranges. A workspace
check skips diagnostic locations in files with unsaved edits.

Toolchain commands are disabled in Restricted Mode. Syntax highlighting
remains available. Set `axiom.executable` to a qualified executable path when
the extension should not use `axiom` from `PATH`; set
`axiom.checkOnSave` to `false` to keep checking command-only.

## Install privately

If you already have `axiom-language-0.2.1.vsix`, go straight to installation.
To create the VSIX yourself, run this from the `axiom-lang` checkout with
Node.js 22.12 or newer and npm. The first run may download the packaging tool.

```sh
cd editors/vscode
npx --yes @vscode/vsce@4.1.1 package --allow-missing-repository
```

In VS Code, run **Extensions: Install from VSIX...** from the Command Palette
and select `axiom-language-0.2.1.vsix`. With the `code` command on your PATH,
you can also install it from the directory containing the file.

```sh
code --install-extension axiom-language-0.2.1.vsix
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
