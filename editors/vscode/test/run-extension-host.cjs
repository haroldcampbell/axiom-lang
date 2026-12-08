"use strict";

const path = require("node:path");
const fs = require("node:fs");
const { runTests } = require("@vscode/test-electron");

async function main() {
  delete process.env.ELECTRON_RUN_AS_NODE;
  delete process.env.VSCODE_ESM_ENTRYPOINT;
  delete process.env.VSCODE_IPC_HOOK;
  const workspace = process.env.AXIOM_ACCEPTANCE_WORKSPACE;
  const installedExtension = process.env.AXIOM_INSTALLED_EXTENSION;
  const executable = process.env.AXIOM_PINNED_EXECUTABLE;
  if (!workspace || !installedExtension || !executable) {
    throw new Error("acceptance workspace, installed extension, and pinned executable are required");
  }
  const profile = fs.mkdtempSync("/tmp/axiom-b5-code-test.");
  fs.mkdirSync(path.join(profile, "extensions"));
  await runTests({
    vscodeExecutablePath: "/Applications/Visual Studio Code.app/Contents/MacOS/Code",
    extensionDevelopmentPath: installedExtension,
    extensionTestsPath: path.resolve(__dirname, "extension-host.cjs"),
    extensionTestsEnv: { AXIOM_PINNED_EXECUTABLE: executable },
    launchArgs: [workspace, `--user-data-dir=${path.join(profile, "user")}`,
      `--extensions-dir=${path.join(profile, "extensions")}`, "--disable-gpu"]
  });
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
