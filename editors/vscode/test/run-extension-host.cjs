"use strict";

const path = require("node:path");
const fs = require("node:fs");
const { spawn } = require("node:child_process");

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
  for (const restricted of [false, true]) {
    const profile = fs.mkdtempSync("/tmp/axiom-b5-code-test.");
    try {
      const user = path.join(profile, "user");
      const extensions = path.join(profile, "extensions");
      const toolBin = path.join(profile, "bin");
      const peer = path.join(profile, "peer");
      const workspaceFile = path.join(profile, "acceptance.code-workspace");
      fs.mkdirSync(path.join(user, "User"), { recursive: true });
      fs.mkdirSync(extensions);
      fs.mkdirSync(toolBin);
      fs.mkdirSync(peer);
      fs.writeFileSync(workspaceFile, JSON.stringify({ folders: [{ path: workspace }, { path: peer }] }));
      fs.writeFileSync(path.join(user, "User", "settings.json"), JSON.stringify({
        "security.workspace.trust.enabled": true,
        "security.workspace.trust.startupPrompt": "never",
        "security.workspace.trust.banner": "never",
        "workbench.startupEditor": "none"
      }));
      const probe = path.join(toolBin, "axiom");
      fs.copyFileSync(path.join(__dirname, "toolchain-probe.cjs"), probe);
      fs.chmodSync(probe, 0o700);
      const args = [workspaceFile, `--user-data-dir=${user}`, `--extensions-dir=${extensions}`,
        `--extensionDevelopmentPath=${installedExtension}`,
        `--extensionTestsPath=${path.resolve(__dirname, "extension-host.cjs")}`,
        "--disable-gpu", "--disable-updates", "--skip-welcome", "--skip-release-notes"];
      if (!restricted) args.push("--disable-workspace-trust");
      const env = {
        ...process.env,
        PATH: `${toolBin}${path.delimiter}${process.env.PATH}`,
        AXIOM_PINNED_EXECUTABLE: executable,
        AXIOM_TEST_PROBE: probe,
        AXIOM_TEST_PROBE_DIR: profile,
        AXIOM_TEST_RESTRICTED: restricted ? "1" : "0"
      };
      await new Promise((resolve, reject) => {
        const child = spawn("/Applications/Visual Studio Code.app/Contents/MacOS/Code", args, { env, stdio: "inherit" });
        const timer = setTimeout(() => child.kill("SIGTERM"), 45_000);
        child.on("error", reject);
        child.on("close", (code, signal) => {
          clearTimeout(timer);
          if (code === 0) resolve();
          else reject(new Error(`VS Code ${restricted ? "restricted" : "trusted"} acceptance exited ${code ?? signal}`));
        });
      });
    } finally {
      fs.rmSync(profile, { recursive: true, force: true });
    }
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
