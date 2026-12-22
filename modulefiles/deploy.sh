#!/bin/bash
#
# Install the petsc-slepc modulefiles into a destination directory.
#
set -euo pipefail

usage() {
    cat <<EOF
Usage: $(basename "$0") [DEST]

Copy the petsc-slepc modulefiles (the 'petsc-slepc' directory next to this script)
into DEST, named after the version of PETSc in external/petsc:
petsc-slepc/<arch>/<version>-complex-<variant>. Those of the other versions, already
there, are kept. The installs are next to DEST, <DEST's parent>/<arch>/<version>-complex-<variant>,
built before or after.

The destination is chosen in this order:
  1. DEST, if given as the first argument
  2. an interactive prompt, defaulting to
       <install root>/petsc-slepc/modulefiles
     <install root> is \$PETSC_SLEPC_INSTALL_ROOT when set, else
     \$HOME/Public/INSTALL

Options:
  -h, --help    Show this help and exit
EOF
}

# --- Parse arguments ---------------------------------------------------------
case "${1:-}" in
    -h|--help)
        usage
        exit 0
        ;;
    -*)
        echo "Error: unknown option '$1'." >&2
        usage >&2
        exit 1
        ;;
esac

# shellcheck source=tools/install_root.sh
source "$(dirname "${BASH_SOURCE[0]}")/../tools/install_root.sh"

# --- Choose the destination --------------------------------------------------
if [ -n "${1:-}" ]; then
    DEST="$1"
else
    # next to the installs of the build script
    DEFAULT_DEST="$(default_install_root "")/modulefiles"
    # -e: tab completion for paths, -r: keep backslashes as typed
    read -r -e -p "Enter destination path [default: $DEFAULT_DEST]: " DEST || true
    DEST="${DEST:-$DEFAULT_DEST}"
fi

# Expand a leading '~' (not done automatically for typed input)
DEST="${DEST/#\~/$HOME}"
case "$DEST" in /*) ;; *) DEST="$PWD/$DEST" ;; esac

# --- Copy ----------------------------------------------------------------------
SOURCE="$(cd "$(dirname "$0")" && pwd)/petsc-slepc"
# the shared files, then one file per variant, renamed with the version
cd "$SOURCE"
mkdir -p "$DEST/petsc-slepc"
cp -v .common "$DEST/petsc-slepc/"
for arch in */; do
    arch=${arch%/}
    mkdir -p "$DEST/petsc-slepc/$arch"
    cp -v "$arch/.common" "$DEST/petsc-slepc/$arch/"
    for file in "$arch"/*; do
        version=$(install_version "$(basename "$file")")
        cp -v "$file" "$DEST/petsc-slepc/$arch/$version"
    done
done

DEST_ABS="$(cd "$DEST" && pwd)"
echo "Copied $SOURCE to $DEST_ABS/petsc-slepc"

# --- Next step hint ------------------------------------------------------------
case ":${MODULEPATH:-}:" in
    *":$DEST_ABS:"*)
        ;;
    *)
        echo
        echo "To make these modulefiles available, run:"
        echo "    module use $DEST_ABS"
        ;;
esac
