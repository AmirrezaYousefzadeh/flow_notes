#!/usr/bin/env bash
# Tapeout tool set of 2026-12 on the reference installation (approved by the owner on 2026-12-23): the versions a
# ChipFoundry shuttle template pins, installed NEXT TO the measurement defaults. It changes no default, no existing
# symlink and no existing version, and the measurement flow does not use it.
# Pins: chipfoundry/openframe_user_project (main, pushed 2026-12-02): Makefile (OPEN_PDKS_COMMIT, OPEN_PDKS_COMMIT_LVS,
# CIEL_DATA_SOURCE) and openlane/Makefile (CF_LIBRELANE_TAG); cf-precheck from PyPI; cvc_rv as the precheck's
# Dockerfile builds it (dependencies/Dockerfile of chipfoundry/cf-precheck).
# Usage: install_2026-12_tapeout.sh <step>   steps: pdk | librelane | precheck | cvc | lvstools | klayout | cfcli | versions
# Each step goes through the job queue (jobq) with 2 threads. Nix builds run in the Nix daemon, outside the queue,
# so every nix call is capped (--max-jobs 1 --cores 2), and the librelane step stops if Nix would compile a tool.
set -euo pipefail
T=/media/hardware_design_tools
P=/media/pdk
source /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
NIX=(nix --extra-experimental-features "nix-command flakes")
CAP=(--max-jobs 1 --cores 2)
CF_SOURCE=static-web:https://chipfoundry.github.io/ciel-releases
PDK_REV=3e0e31dcce8519a7dbb82590346db16d91b7244f       # OPEN_PDKS_COMMIT
PDK_LVS_REV=6d4d11780c40b20ee63cc98e645307a9bf2b2ab8   # OPEN_PDKS_COMMIT_LVS (the template enables it for LVS)
LL_TAG=CI2511                                          # chipfoundry/openlane-2, LibreLane 2.4.6
LL_REV=15bc034a51562cdd89b1adc0786b9833511ef562        # the commit the tag pointed to on 2026-12-23
LLT=$T/librelane-cf-$LL_TAG
PRECHECK_VER=1.4.0
PC=$T/cf-precheck-$PRECHECK_VER
CVC_TAG=v1.1.7                                         # d-m-bailey/cvc, the tag of the precheck's Dockerfile
CVC=$T/cvc-${CVC_TAG#v}
NIXPKGS=github:NixOS/nixpkgs/b3aad468604d3e488d627c0b43984eb60e75e782   # the revision LibreLane 3.0.16 locks (build tools only)
# Magic and Netgen of the precheck's image (dependencies/Dockerfile): tag and source hash (nix flake prefetch)
MAGIC_VER=8.3.471;  MAGIC_SHA=sha256-7XpwC/Y6Y7MpgAq6X/i4HgOLgaxt59r4FTh2A1s/EAM=
NETGEN_VER=1.5.272; NETGEN_SHA=sha256-ANyKOJpmeNI47MkUolqx9k3sGfiWTqYg0zi9JqTDLSI=
# KLayout of the precheck's image. nixpkgs carried 0.29.12 from 2025-03-06 to 2025-03-24; this revision of 2025-03-21
# is in the public binary cache, so the step downloads (about 200 MB) and compiles nothing.
KLAYOUT_VER=0.29.12
KLAYOUT_NIXPKGS=github:NixOS/nixpkgs/44a28f26c861221553912743e3ac3a0812030657
CFCLI_VER=2.8.0                                        # chipfoundry-cli on PyPI (the commands cf and ipm), 2026-12-04

shell_versions='python3 -m librelane --version | head -n 3; openroad -version; sta -version; yosys -V
  klayout -v; magic --version </dev/null || true; (timeout 20 netgen -batch quit 2>&1 || true) | grep -m1 -i netgen || true'

case "${1:?step}" in
  pdk)
    # Fetch only. "ciel enable" would repoint sky130A/sky130B in the PDK root, which the old stack uses.
    V=$T/ciel-venv
    "$V/bin/ciel" fetch --data-source "$CF_SOURCE" --pdk-root "$P" --pdk-family sky130 "$PDK_REV"
    "$V/bin/ciel" fetch --data-source "$CF_SOURCE" --pdk-root "$P" --pdk-family sky130 "$PDK_LVS_REV" \
      || "$V/bin/ciel" fetch --pdk-root "$P" --pdk-family sky130 "$PDK_LVS_REV"
    for r in "$PDK_REV" "$PDK_LVS_REV"; do
      l=$P/sky130_${r:0:7}
      [[ -e $l ]] || ln -s "ciel/sky130/versions/$r" "$l"
      echo "$l: $(grep -h open_pdks "$l/sky130A/SOURCES" | head -n 1)"; ls "$l/sky130A/libs.ref"
    done
    ;;
  librelane)
    # A checkout at the tag's commit (a tag can move), then the package ("nix run") and the tool shell.
    [[ -d $LLT/.git ]] || git clone -q https://github.com/chipfoundry/openlane-2.git "$LLT"
    git -C "$LLT" checkout -q "$LL_REV"
    [[ $(git -C "$LLT" rev-parse HEAD) == "$LL_REV" ]]
    dry=$("${NIX[@]}" build --dry-run --accept-flake-config "$LLT#devShells.x86_64-linux.default" 2>&1 || true)
    echo "$dry" | grep -v -i "sqlite\|busy" || true
    n=$(echo "$dry" | grep -c '\.drv$' || true)
    if (( n > 8 )) || echo "$dry" | grep '\.drv$' | grep -q -i -E 'openroad|opensta|yosys|klayout|magic|netgen|verilator'; then
      echo "Nix would build $n derivations, a tool among them: stopped. Ask the maintainer."; exit 3
    fi
    mkdir -p "$T/.gcroots"
    "${NIX[@]}" build "${CAP[@]}" --accept-flake-config --out-link "$T/.gcroots/librelane-cf-$LL_TAG" "$LLT"
    "${NIX[@]}" develop "${CAP[@]}" --accept-flake-config --profile "$T/.gcroots/librelane-cf-$LL_TAG-shell" "$LLT" \
      -c bash -c "$shell_versions"
    # The template's LIBRELANE_USE_NIX=1 calls the flake by its GitHub reference, which gives another derivation
    # than the checkout (one Python package, built with its tests). Build it here once, capped, so that a
    # project's first call does not start an uncapped build in the Nix daemon.
    "${NIX[@]}" build "${CAP[@]}" --accept-flake-config --out-link "$T/.gcroots/librelane-cf-$LL_TAG-github" \
      "github:chipfoundry/openlane-2/$LL_REV"
    ;;
  precheck)
    # A venv on the system Python. Run it through tools/cf_precheck.sh, which takes only PATH from the Nix shell.
    [[ -x $PC/bin/cf-precheck ]] || {
      python3 -m venv "$PC"
      PYTHONPATH= "$PC/bin/pip" install -q --no-cache-dir "cf-precheck==$PRECHECK_VER"; }
    PYTHONPATH= "$PC/bin/pip" freeze > "$PC/manifest.txt"
    "$PC/bin/cf-precheck" --version; grep -i -E "^(klayout|numpy|pyverilog)=" "$PC/manifest.txt"
    # The precheck's LVS and output-enable scripts need GNU awk (gensub, its syntax); the system awk is mawk.
    "${NIX[@]}" build "${CAP[@]}" --out-link "$T/.gcroots/gawk" "$NIXPKGS#gawk"
    "$T/.gcroots/gawk/bin/awk" --version | head -n 1
    ;;
  cvc)
    # cvc_rv for the precheck's output-enable check: the Dockerfile's recipe. The build tools (not on the system)
    # come from a Nix shell; the compiler is the system's g++, so the binary does not depend on the Nix store.
    [[ -x $CVC/bin/cvc_rv ]] && { echo "$CVC/bin/cvc_rv exists"; exit 0; }
    mkdir -p "$CVC"
    [[ -d $CVC/src/.git ]] || git clone -q --depth=1 --branch "$CVC_TAG" https://github.com/d-m-bailey/cvc.git "$CVC/src"
    git -C "$CVC/src" log -1 --format='%H %ci'
    git -C "$CVC/src" clean -qfdx; git -C "$CVC/src" checkout -q .     # a clean tree, also after a failed build
    "${NIX[@]}" shell "${CAP[@]}" "$NIXPKGS#autoconf" "$NIXPKGS#automake" "$NIXPKGS#libtool" "$NIXPKGS#bison" \
      "$NIXPKGS#flex" "$NIXPKGS#gettext" -c bash -c '
        set -euo pipefail; cd "$1"
        acl=; inc=
        IFS=: read -ra dirs <<< "$PATH"
        for d in "${dirs[@]}"; do
          [[ $d == /nix/store/* ]] || continue; r=${d%/bin}
          [[ -d $r/share/aclocal ]] && acl+="${acl:+:}$r/share/aclocal"
          [[ -f $r/include/FlexLexer.h ]] && inc="-I$r/include"
        done
        export ACLOCAL_PATH=$acl CPPFLAGS="$inc"
        autoconf --version | head -n 1; bison --version | head -n 1; flex --version; g++ --version | head -n 1
        autoreconf -vif
        ./configure --disable-nls --prefix="$2"
        sed -i "s/api.parser.class/parser_class_name/" src/cdlParser.yy
        # configure looks for yywrap in libfl, which the system compiler does not see, and then drops flex
        # ("yywrap not found; giving up on flex"). The scanner sets noyywrap, so name flex and link no lex library.
        make -j2 LEX=flex LEXLIB=
        make install LEX=flex LEXLIB=' _ "$CVC/src" "$CVC"
    ls -la "$CVC/bin"; ldd "$CVC/bin/cvc_rv"
    ;;
  lvstools)
    # Magic and Netgen at the versions of the precheck's image. LVS and the output-enable check depend on them:
    # with the fork's Magic 8.3.489 and Netgen 1.5.278 both checks fail on the project that the precheck's own CI
    # passes. Built with the fork's own package recipes (nix-eda), only version and source hash changed.
    for spec in "magic $MAGIC_VER $MAGIC_SHA" "netgen $NETGEN_VER $NETGEN_SHA"; do
      set -- $spec
      "${NIX[@]}" build "${CAP[@]}" --accept-flake-config --impure --out-link "$T/$1-$2" --expr "
        let f = builtins.getFlake \"$LLT\";
        in f.legacyPackages.x86_64-linux.$1.override { rev = \"$2\"; sha256 = \"$3\"; }"
    done
    "$T/magic-$MAGIC_VER/bin/magic" --version </dev/null
    (timeout 20 "$T/netgen-$NETGEN_VER/bin/netgen" -batch quit 2>&1 || true) | grep -m1 -i netgen
    ;;
  klayout)
    # Added 2026-12-24. KLayout at the version of the precheck's image, for tools/cf_precheck.sh only: the tapeout
    # LibreLane keeps its own 0.29.4. Stops if Nix would compile anything.
    dry=$("${NIX[@]}" build --dry-run "$KLAYOUT_NIXPKGS#klayout" 2>&1 || true)
    echo "$dry" | grep -i "will be" || true
    if echo "$dry" | grep -q "will be built"; then echo "Nix would compile: stopped. Ask the maintainer."; exit 3; fi
    "${NIX[@]}" build "${CAP[@]}" --out-link "$T/klayout-$KLAYOUT_VER" "$KLAYOUT_NIXPKGS#klayout"
    QT_QPA_PLATFORM=offscreen "$T/klayout-$KLAYOUT_VER/bin/klayout" -v
    ;;
  cfcli)
    # Added 2026-12-24. ChipFoundry's command-line tools (cf, and ipm of cf-ipm) in their own Python environment.
    # The step configures nothing: no key, no login, no project. See the traps in sky130 notes 12.1 before use.
    V=$T/chipfoundry-cli-$CFCLI_VER
    [[ -x $V/bin/cf ]] || {
      python3 -m venv "$V"
      PYTHONPATH= "$V/bin/pip" install -q --no-cache-dir "chipfoundry-cli==$CFCLI_VER"; }
    PYTHONPATH= "$V/bin/pip" freeze > "$V/manifest.txt"
    grep -i -E "^(chipfoundry-cli|cf-ipm|paramiko|textual)=" "$V/manifest.txt"
    CF_SKIP_VERSION_CHECK=1 "$V/bin/cf" --version
    "$V/bin/ipm" --version || true
    ;;
  versions)
    "${NIX[@]}" develop "${CAP[@]}" --accept-flake-config "$LLT" -c bash -c "$shell_versions"
    "$PC/bin/cf-precheck" --version
    (cd "$(mktemp -d)" && "$CVC/bin/cvc_rv" -v 2>&1 || true) | head -n 1     # cvc_rv -v writes default.cvcrc where it runs
    "$T/magic-$MAGIC_VER/bin/magic" --version </dev/null
    (timeout 20 "$T/netgen-$NETGEN_VER/bin/netgen" -batch quit 2>&1 || true) | grep -m1 -i netgen
    "$T/.gcroots/gawk/bin/awk" --version | head -n 1
    [[ -x $T/klayout-$KLAYOUT_VER/bin/klayout ]] && QT_QPA_PLATFORM=offscreen "$T/klayout-$KLAYOUT_VER/bin/klayout" -v
    [[ -x $T/chipfoundry-cli-$CFCLI_VER/bin/cf ]] && CF_SKIP_VERSION_CHECK=1 "$T/chipfoundry-cli-$CFCLI_VER/bin/cf" --version
    for r in "$PDK_REV" "$PDK_LVS_REV"; do grep -h open_pdks "$P/sky130_${r:0:7}/sky130A/SOURCES" | head -n 1; done
    ;;
  *) echo "unknown step $1"; exit 2 ;;
esac
