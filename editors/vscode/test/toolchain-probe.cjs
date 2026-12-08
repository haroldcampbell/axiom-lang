#!/usr/bin/env node
"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const directory = process.env.AXIOM_TEST_PROBE_DIR;
const control = path.join(directory, "hold");
const tag = fs.existsSync(control) ? fs.readFileSync(control, "utf8") : "";
if (tag) fs.unlinkSync(control);
fs.appendFileSync(path.join(directory, "launches"), JSON.stringify(process.argv.slice(2)) + "\n");
const result = spawnSync(process.env.AXIOM_PINNED_EXECUTABLE, process.argv.slice(2), { encoding: "utf8" });
function finish() {
  process.stdout.write(result.stdout || "");
  process.stderr.write(result.stderr || "");
  process.exitCode = result.status ?? 2;
}
if (tag) {
  process.on("SIGTERM", () => {
    fs.writeFileSync(path.join(directory, `${tag}.cancelled`), "");
    if (tag === "cancel-format") process.exit(143);
  });
  fs.writeFileSync(path.join(directory, `${tag}.ready`), "");
  const deadline = Date.now() + 12_000;
  const wait = setInterval(() => {
    if (fs.existsSync(path.join(directory, `${tag}.release`)) || Date.now() > deadline) {
      clearInterval(wait);
      finish();
    }
  }, 10);
} else {
  finish();
}
