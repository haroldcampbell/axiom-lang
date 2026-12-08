"use strict";

const path = require("node:path");

function parseJSONRecords(value) {
  const records = [];
  for (const line of String(value || "").split(/\r?\n/u)) {
    if (!line.trim()) continue;
    try {
      records.push(JSON.parse(line));
    } catch {
      return [];
    }
  }
  return records;
}

function diagnosticRecords(stdout, stderr, route) {
  if (route === "workspace") {
    const values = parseJSONRecords(stdout);
    if (values.length !== 1 || !Array.isArray(values[0].diagnostics)) return [];
    return values[0].diagnostics.map((diagnostic) => ({
      ...diagnostic,
      primary: diagnostic.primary || diagnostic.span
    }));
  }
  return parseJSONRecords(stderr).filter((record) =>
    record && record.schemaVersion === 1 && record.primary && record.code
  );
}

function utf8ByteOffsetToUTF16(source, requested) {
  const bytes = Buffer.from(source, "utf8");
  const offset = Math.max(0, Math.min(Number.isFinite(requested) ? requested : 0, bytes.length));
  let boundary = offset;
  while (boundary > 0 && boundary < bytes.length && (bytes[boundary] & 0xc0) === 0x80) boundary -= 1;
  return bytes.subarray(0, boundary).toString("utf8").length;
}

function utf8Range(source, span) {
  const start = utf8ByteOffsetToUTF16(source, Number(span?.start || 0));
  const end = utf8ByteOffsetToUTF16(source, Number(span?.end || span?.start || 0));
  return { start, end: Math.max(start, end) };
}

function resolveDiagnosticPath(spanPath, routeRoot, sourcePath) {
  if (!spanPath) return sourcePath;
  return path.isAbsolute(spanPath) ? path.normalize(spanPath) : path.resolve(routeRoot, spanPath);
}

function isSupportedWorkspaceManifest(manifest) {
  return manifest && manifest.schema === 1 && manifest.source === "src" &&
    manifest.dependencies && typeof manifest.dependencies === "object" &&
    !Array.isArray(manifest.dependencies) && Object.keys(manifest.dependencies).length === 0;
}

function formatResponseCurrent(cancelled, expectedVersion, currentVersion) {
  return !cancelled && expectedVersion === currentVersion;
}

function checkResponseCurrent({ aborted, dirty, generation, latestGeneration, fingerprint, currentFingerprint }) {
  return !aborted && !dirty && generation === latestGeneration && fingerprint === currentFingerprint;
}

function toolingAllowed(isTrusted, scheme) {
  return Boolean(isTrusted) && scheme === "file";
}

module.exports = {
  checkResponseCurrent,
  diagnosticRecords,
  formatResponseCurrent,
  isSupportedWorkspaceManifest,
  parseJSONRecords,
  resolveDiagnosticPath,
  utf8ByteOffsetToUTF16,
  toolingAllowed,
  utf8Range
};
