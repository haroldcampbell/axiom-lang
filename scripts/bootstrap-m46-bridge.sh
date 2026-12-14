#!/bin/sh
set -eu

if [ "$#" -ne 4 ]; then
  echo 'usage: scripts/bootstrap-m46-bridge.sh RUNNER LEGACY_COMPILER SOURCE_ROOT OUTPUT' >&2
  exit 2
fi

runner=$1
legacy_compiler=$2
root=$3
output=$4
manifest=$root/toolchain/active-sources.txt
test -x "$runner"
test -f "$legacy_compiler"
test -f "$manifest"
test -f "$root/bootstrap/compiler/module.ax"
test ! -e "$output"

scratch_parent=${TMPDIR:-/tmp}
scratch=$(mktemp -d "$scratch_parent/axiom-m46-bridge.XXXXXX")
cleanup() {
  chmod -R u+w "$scratch" 2>/dev/null || true
  rm -rf "$scratch"
}
trap cleanup EXIT HUP INT TERM

bridge=$scratch/source
mkdir -p "$bridge"

trace=${AXIOM_M46_BRIDGE_TRACE:-/dev/null}
if "$runner" run "$legacy_compiler" -- build -o "$output" "$root/bootstrap/compiler.ax" \
    >"$scratch/canonical.stdout" 2>"$scratch/canonical.stderr"; then
  printf 'bridge canonical-policy source-root=%s output=%s\n' "$root/bootstrap" "$output" >> "$trace"
  exit 0
fi
rm -f "$output"

{
  printf '%s\n' 'module main' '// axiom:driver'
  sed '1d' "$root/bootstrap/compiler/module.ax"
} > "$bridge/compiler.ax"

while IFS= read -r record; do
  source=${record%% ->*}
  owners=${record#* -> }
  case ",$owners," in *,compiler.axb,*) ;; *) continue ;; esac
  case "$source" in
    bootstrap/compiler.ax|bootstrap/compiler/module.ax) continue ;;
    bootstrap/*/module.ax)
      module=${source#bootstrap/}
      module=${module%/module.ax}
      flat=$(printf '%s' "$module" | tr / .)
      cp "$root/$source" "$bridge/$flat.ax"
      ;;
  esac
done < "$manifest"

printf 'bridge legacy-flat source-root=%s target=compiler\n' "$root/bootstrap" >> "$trace"
layout_compiler=$scratch/layout-compiler.axb
"$runner" run "$legacy_compiler" -- build -o "$layout_compiler" "$bridge/compiler.ax"
"$runner" run "$layout_compiler" -- build -o "$output" "$root/bootstrap/compiler.ax"
printf 'bridge canonical-policy-ready output=%s\n' "$output" >> "$trace"
