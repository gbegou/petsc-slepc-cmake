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

# default_install_root [DIR]: the directory of the installs of this version of PETSc,
# petsc-<version>-complex in DIR, else in PETSC_SLEPC_INSTALL_ROOT when set (e.g. on a scratch
# filesystem), else in $HOME/Public/INSTALL
default_install_root() {
    local root=${1:-} version
    if [ -z "$root" ] && [ -n "${PETSC_SLEPC_INSTALL_ROOT:-}" ]; then
        root=$PETSC_SLEPC_INSTALL_ROOT
        # said, so that a variable set in a profile is not forgotten
        echo "note: install root from the environment variable PETSC_SLEPC_INSTALL_ROOT=$root" >&2
    fi
    root=${root:-$HOME/Public/INSTALL}
    root=${root%/}
    if [[ "${root##*/}" =~ ^petsc-[0-9.]+-complex$ ]]; then
        echo "error: install root $root: give its parent, ${root%/*} (petsc-<version>-complex is added)" >&2
        return 1
    fi
    if ! version=$(petsc_version); then
        echo "error: no version of PETSc in external/petsc: give the install directory" >&2
        return 1
    fi
    echo "$root/petsc-$version-complex"
}
