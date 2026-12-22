# Sourced by build_petsc_slepc.sh, compare_blas.sh and modulefiles/deploy.sh, not run.
# shellcheck shell=bash

# petsc_version: <major>.<minor> of the PETSc that this checkout pins, read in the pinned commit of
# external/petsc (what the build checks out, whatever is checked out now), fetched if it is not there
petsc_version() {
    local top commit header
    top=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
    commit=$(git -C "$top" rev-parse :external/petsc) || return 1
    if ! header=$(git -C "$top/external/petsc" show "$commit:include/petscversion.h" 2>/dev/null); then
        echo "note: fetching external/petsc, for its version" >&2
        git -C "$top" submodule update --init --checkout --depth 1 external/petsc >&2 || return 1
        header=$(git -C "$top/external/petsc" show "$commit:include/petscversion.h") || return 1
    fi
    awk '$2 == "PETSC_VERSION_MAJOR" { major = $3 }
         $2 == "PETSC_VERSION_MINOR" { minor = $3 }
         END { if (major == "" || minor == "") exit 1; print major "." minor }' <<< "$header"
}

# default_install_root: PETSC_SLEPC_INSTALL_ROOT when set (e.g. on a scratch filesystem), else
# under $HOME, a directory per version of PETSc
default_install_root() {
    local version
    if [ -n "${PETSC_SLEPC_INSTALL_ROOT:-}" ]; then
        # said, so that a variable set in a profile is not forgotten
        echo "note: install root from the environment variable PETSC_SLEPC_INSTALL_ROOT=$PETSC_SLEPC_INSTALL_ROOT" >&2
        echo "$PETSC_SLEPC_INSTALL_ROOT"
        return
    fi
    if ! version=$(petsc_version); then
        echo "error: no version of PETSc in external/petsc: set PETSC_SLEPC_INSTALL_ROOT, or give the directory" >&2
        return 1
    fi
    echo "$HOME/Public/INSTALL/petsc-$version-complex"
}
