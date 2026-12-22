#!/bin/bash
# Copy the modulefiles of petsc-slepc-cmake next to the installs, so that they load without the
# checkout. A modulefile finds its install from its own place, hence the fixed layout:
#   <install root>/<variant>                          an install (tools/build_petsc_slepc.sh)
#   <install root>/modulefiles/petsc-slepc/<variant>  its modulefile
set -euo pipefail

DEFAULT_ROOT=${PETSC_SLEPC_INSTALL_ROOT:-$HOME/Public/INSTALL/petsc-3.25-complex}

usage() {
    cat <<EOF
Usage: $(basename "$0") [INSTALL_ROOT]

Copy the modulefiles of the variants installed in INSTALL_ROOT into INSTALL_ROOT/modulefiles.
The modulefile of a variant that is not installed (any more) is removed from there. Run it again
after each new install.

INSTALL_ROOT is the first argument, else it is asked (Enter: $DEFAULT_ROOT,
from \$PETSC_SLEPC_INSTALL_ROOT when set, else under \$HOME).

  -h, --help    this help
EOF
}
die() { echo "$(basename "$0"): $*" >&2; exit 1; }

case "${1:-}" in
    -h|--help) usage; exit 0 ;;
    -*)        usage >&2; die "unknown option '$1'" ;;
esac
[ $# -le 1 ] || { usage >&2; die "one directory at most"; }

ROOT=${1:-}
if [ -z "$ROOT" ]; then
    if [ -t 0 ]; then
        # -e: tab completion for paths, -r: backslashes as typed
        read -r -e -p "Install root [default: $DEFAULT_ROOT]: " ROOT || true
    fi
    ROOT=${ROOT:-$DEFAULT_ROOT}
fi
ROOT=${ROOT/#\~/$HOME}
[ -d "$ROOT" ] || die "$ROOT: no such directory (the parent of the installs)"
ROOT=$(cd "$ROOT" && pwd)

SOURCE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/petsc-slepc
DEST=$ROOT/modulefiles/petsc-slepc

deployed=0
for file in "$SOURCE"/*; do
    variant=$(basename "$file")
    if [ -e "$ROOT/$variant/include/slepcversion.h" ]; then
        mkdir -p "$DEST"
        cp "$file" "$DEST/$variant"
        echo "deployed:      petsc-slepc/$variant"
        deployed=$((deployed + 1))
    elif [ -f "$DEST/$variant" ]; then
        rm "${DEST:?}/${variant:?}"
        echo "removed:       petsc-slepc/$variant (no install in $ROOT/$variant)"
    else
        echo "not installed: $variant"
    fi
done
[ "$deployed" -gt 0 ] || die "no install in $ROOT: build one with tools/build_petsc_slepc.sh"
# the shared files: .common and the toolchains' (.socle7)
for file in "$SOURCE"/.[!.]*; do
    cp "$file" "$DEST/"
done

echo
echo "To load one:"
case ":${MODULEPATH:-}:" in
    *":$ROOT/modulefiles:"*) ;;
    *) echo "  module use $ROOT/modulefiles" ;;
esac
echo "  module load petsc-slepc/<variant>"
