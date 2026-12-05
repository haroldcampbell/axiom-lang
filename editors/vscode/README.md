# Axiom Language for VS Code

P012 adds syntax highlighting for M18 `.ax` source, plus comment toggles,
bracket and quote pairing, and basic brace indentation. It runs with VS Code
1.85 or newer and works before you install the Axiom toolchain. Your VS Code
theme supplies the colors.

## Install privately

If you already have `axiom-language-0.1.0.vsix`, go straight to installation.
To create the VSIX yourself, run this from the `axiom-lang` checkout with
Node.js 22.12 or newer and npm. The first run may download the packaging tool.

```sh
cd editors/vscode
npx --yes @vscode/vsce@4.1.1 package --allow-missing-repository
```

In VS Code, run **Extensions: Install from VSIX...** from the Command Palette
and select `axiom-language-0.1.0.vsix`. With the `code` command on your PATH,
you can also install it from the directory containing the file.

```sh
code --install-extension axiom-language-0.1.0.vsix
```

Open an `.ax` file and look for **Axiom** in the status bar. From the checkout,
`test/highlighting.ax` has comments, escaped and raw text, a macro, and a
pipeline. Place the cursor on `quote!` and run **Developer: Inspect Editor Tokens
and Scopes** to see `keyword.other.quote.axiom` under `source.axiom`.

Share the VSIX directly with another developer for the same private install.
The extension lives in the Axiom source checkout and is packaged separately
from the native toolchain.

[VS Code instructions for installing a VSIX](https://code.visualstudio.com/docs/configure/extensions/extension-marketplace#_install-from-a-vsix)
