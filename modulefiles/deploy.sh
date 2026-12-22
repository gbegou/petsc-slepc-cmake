#!/bin/bash
#
# Install the petsc-slepc modulefiles into a destination directory.
#
set -euo pipefail

usage() {
    cat <<EOF
Usage: $(basename "$0") [DEST]

Copy the petsc-slepc modulefiles (the 'petsc-slepc' directory next to this script)
into DEST. The installs are next to DEST: the module petsc-slepc/<arch>/<version>
is that of <DEST's parent>/<arch>-<version>, built before or after.

The destination is chosen in this order:
  1. DEST, if given as the first argument
  2. an interactive prompt, defaulting to
       <install root>/petsc-<version>-complex/modulefiles
     <install root> is \$PETSC_SLEPC_INSTALL_ROOT when set, else
     \$HOME/Public/INSTALL; <version> is that of external/petsc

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

# --- Choose the destination --------------------------------------------------
if [ -n "${1:-}" ]; then
    DEST="$1"
else
    # next to the installs of the build script
    # shellcheck source=tools/install_root.sh
    source "$(dirname "${BASH_SOURCE[0]}")/../tools/install_root.sh"
    DEFAULT_DEST="$(default_install_root "")/modulefiles"
    # -e: tab completion for paths, -r: keep backslashes as typed
    read -r -e -p "Enter destination path [default: $DEFAULT_DEST]: " DEST || true
    DEST="${DEST:-$DEFAULT_DEST}"
fi

# Expand a leading '~' (not done automatically for typed input)
DEST="${DEST/#\~/$HOME}"

# --- Copy ----------------------------------------------------------------------
SOURCE="$(cd "$(dirname "$0")" && pwd)/petsc-slepc"
mkdir -p "$DEST"
if command -v rsync >/dev/null 2>&1; then
    # Mirror: files removed from the source are also removed from DEST/petsc-slepc
    rsync -av --delete "$SOURCE/" "$DEST/petsc-slepc/"
else
    echo "Warning: rsync not found, falling back to cp." >&2
    echo "         Files removed from the source will remain in the destination." >&2
    cp -rv "$SOURCE" "$DEST/"
fi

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
