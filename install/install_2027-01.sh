#!/usr/bin/env bash
# Tool update of 2027-01 on the reference installation (approved by the owner on 2026-12-30): LibreLane 3.1 with the
# sky130 PDK it pins, installed NEXT TO 3.0.16. It becomes the default only after validation on the reference set
# (step "switch", run by the maintainer). Earlier versions stay installed: projects that pin them keep them.
# Usage: install_2027-01.sh <step>   steps: librelane | pdk | versions | switch
# Each step goes through the job queue. Nix runs in its daemon, outside the queue: every call is capped, and the
# librelane step stops if Nix would compile a tool instead of downloading it.
set -euo pipefail
T=/media/hardware_design_tools
P=/media/pdk
source /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
NIX=(nix --extra-experimental-features "nix-command flakes")
CAP=(--max-jobs 1 --cores 2)
LL_TAG=3.1.1                                           # 3.1.0 of 2026-12-23 plus its fix for non-default rules
LL_REV=cacba4a2c0b0c5a4319753752f88ea6276c0a79f
LL=$T/librelane-$LL_TAG
versions='python3 -m librelane --version | head -n 3; openroad -version; sta -version; yosys -V
  klayout -v; magic --version </dev/null || true'

case "${1:?step}" in
  librelane)
    [[ -d $LL/.git ]] || git clone -q https://github.com/librelane/librelane.git "$LL"
    git -C "$LL" -c advice.detachedHead=false checkout -q "$LL_REV"
    [[ $(git -C "$LL" rev-parse HEAD) == "$LL_REV" ]]
    dry=$("${NIX[@]}" build --dry-run --accept-flake-config "$LL#devShells.x86_64-linux.default" 2>&1 || true)
    echo "$dry" | grep -i "will be" || true
    if echo "$dry" | grep '\.drv$' | grep -q -i -E 'openroad|opensta|yosys|klayout|magic|netgen|verilator'; then
      echo "Nix would compile a tool: stopped. Ask the maintainer."; exit 3
    fi
    mkdir -p "$T/.gcroots"
    "${NIX[@]}" develop "${CAP[@]}" --accept-flake-config --profile "$T/.gcroots/librelane-$LL_TAG-shell" "$LL" \
      -c bash -c "$versions"
    ;;
  pdk)
    # Fetch only, never "ciel enable" in the shared PDK root. The revision is the one this LibreLane pins.
    rev=$(grep -E '^sky130:' "$LL/librelane/pdk_hashes.yaml" | awk '{print $2}' | tr -d '"')
    [[ ${#rev} -eq 40 ]] || { echo "no sky130 revision in pdk_hashes.yaml"; exit 3; }
    "$T/ciel-venv/bin/ciel" fetch --pdk-root "$P" --pdk-family sky130 "$rev"
    l=$P/sky130_${rev:0:7}
    [[ -e $l ]] || ln -s "ciel/sky130/versions/$rev" "$l"
    echo "$l: $(grep -h open_pdks "$l/sky130A/SOURCES" | head -n 1)"; ls "$l/sky130A/libs.ref"
    ;;
  versions)
    "${NIX[@]}" develop "${CAP[@]}" --accept-flake-config "$LL" -c bash -c "$versions"
    ;;
  switch)
    echo "not yet: the set is not validated (validation/README.md)"; exit 3
    ;;
  *) echo "unknown step $1"; exit 2 ;;
esac
