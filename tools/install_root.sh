# Sourced by build_petsc_slepc.sh, compare_blas.sh and modulefiles/deploy.sh, not run.
# shellcheck shell=bash

# the checkout, found now: the scripts change directory
PETSC_SLEPC_CHECKOUT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

# petsc_version: <major>.<minor> of the PETSc that this checkout pins, read in the pinned commit of
# external/petsc (what the build checks out, whatever is checked out now), fetched if it is not there
petsc_version() {
    local top=$PETSC_SLEPC_CHECKOUT commit header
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

# default_install_root [DIR]: the directory of the installs and of their modulefiles, petsc-slepc in
# DIR, else in PETSC_SLEPC_INSTALL_ROOT when set (e.g. on a scratch filesystem), else in
# $HOME/Public/INSTALL
default_install_root() {
    local root=${1:-}
    if [ -z "$root" ] && [ -n "${PETSC_SLEPC_INSTALL_ROOT:-}" ]; then
        root=$PETSC_SLEPC_INSTALL_ROOT
        # said, so that a variable set in a profile is not forgotten
        echo "note: install root from the environment variable PETSC_SLEPC_INSTALL_ROOT=$root" >&2
    fi
    root=${root:-$HOME/Public/INSTALL}
    root=${root%/}
    echo "$root/petsc-slepc"
}

# install_version VARIANT: the name of an install, <version>-complex-<variant>, from the version of
# external/petsc
install_version() {
    local version
    if ! version=$(petsc_version); then
        echo "error: no version of PETSc in external/petsc" >&2
        return 1
    fi
    echo "$version-complex-$1"
}
