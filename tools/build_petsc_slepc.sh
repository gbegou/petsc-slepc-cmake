#!/bin/bash
# Build and install PETSc + SLEPc (complex scalars, petsc4py/slepc4py, MUMPS with METIS and
# ParMETIS) from the submodules external/petsc and external/slepc, on OpenBLAS or MKL, with this
# repository's CMake project. Runs from anywhere: it works in the checkout that holds it.
set -euo pipefail

# ---- defaults (socle-cfd 7) ----------------------------------------------------------------
# The install root: PETSC_SLEPC_INSTALL_ROOT when set (e.g. a scratch filesystem), else under $HOME
BLAS=""
SOCLE_NAME=socle7
SOCLE_MODULE=socle-cfd/7.0-gnu850-ompi502
CMAKE_MODULE=cmake/3.29.3
MKL_MODULES="intel/25.1.0-src/tbb intel/25.1.0-src/compiler-rt intel/25.1.0-src/mkl/2025.1"
INSTALL_ROOT=${PETSC_SLEPC_INSTALL_ROOT:-$HOME/Public/INSTALL/petsc-3.25-complex}
PREFIX=""
BUILD=""
MAKE_NP=16
USE_MODULES=1
THREADS=1
DRY_RUN=0
ASK=1
PACKAGES_DIR=""

usage() {
    cat <<EOF
Usage: $(basename "$0") --blas mkl|openblas [options]

Build PETSc and SLEPc (complex, double, petsc4py/slepc4py, MUMPS with METIS and ParMETIS)
from external/petsc and external/slepc with this repository's CMake project, and install them
into PREFIX.

  --blas mkl|openblas    the BLAS/LAPACK (required)
                           mkl:      MKL's gfortran layer, sequential (mkl_gf_lp64,
                                     mkl_sequential, mkl_core), MKL's ScaLAPACK and BLACS
                                     for Open MPI
                           openblas: the OpenBLAS CMake finds, ScaLAPACK downloaded
  --threads              (the default) threaded: PETSc and MUMPS with OpenMP
                           (--with-openmp), on MKL's threaded layer (mkl_gnu_thread, with
                           --blas mkl) or on a threaded OpenBLAS (with --blas openblas: the
                           one CMake finds must be its OpenMP or pthreads build); the
                           default prefix and build directory get "-threads". The runs
                           choose their threads with OMP_NUM_THREADS, MKL_NUM_THREADS
                           (1: one rank per core; doc/petsc_blas.rst)
  --no-threads           sequential: mkl_sequential (or the OpenBLAS found), no OpenMP
  --prefix DIR           install directory; without it, asked (Enter: the default
                           INSTALL_ROOT/SOCLE_NAME-BLAS)
  --install-root DIR     parent of the default prefix (default: $INSTALL_ROOT;
                           \$PETSC_SLEPC_INSTALL_ROOT when set, else
                           \$HOME/Public/INSTALL/petsc-3.25-complex)
  --socle-name NAME      name of the toolchain in the default prefix (default: $SOCLE_NAME)
  --socle-module MOD     the toolchain module (default: $SOCLE_MODULE)
  --cmake-module MOD     the CMake module (default: $CMAKE_MODULE)
  --mkl-modules "M..."   the modules that set MKLROOT, loaded with --blas mkl
                           (default: "$MKL_MODULES")
  --no-modules           load no module: the environment is already set (MKLROOT for mkl)
  --build-dir DIR        CMake build directory (default: build-petsc-VARIANT in the
                           checkout)
  --packages-dir DIR     METIS and ParMETIS from archives downloaded by hand, not from
                           bitbucket.org (where a proxy blocks it): v5.1.0-p12.tar.gz
                           (METIS) and v4.0.3-p9.tar.gz (ParMETIS), from
                             https://bitbucket.org/petsc/pkg-metis/get/v5.1.0-p12.tar.gz
                             https://bitbucket.org/petsc/pkg-parmetis/get/v4.0.3-p9.tar.gz
                           (or as bitbucket names them, petsc-pkg-metis-<commit>.tar.gz,
                           petsc-pkg-parmetis-<commit>.tar.gz), and optionally
                           scotch-v7.0.11.tar.gz (PT-Scotch), from
                             https://gitlab.inria.fr/scotch/scotch/-/archive/v7.0.11/scotch-v7.0.11.tar.gz
                           Without it, PETSc downloads METIS and ParMETIS itself
  -j, --jobs N           parallel jobs of PETSc's and SLEPc's builds (default: $MAKE_NP)
  -y, --yes              ask nothing: the default install directory without --prefix
                           (also when the input is not a terminal: batch jobs, CI)
  -n, --dry-run          print the settings and the commands, run nothing
  -h, --help             this help

Examples:
  $(basename "$0") --blas mkl
  $(basename "$0") --blas openblas --prefix /path/to/petsc-openblas -j 32
  $(basename "$0") --blas mkl --no-threads  # sequential (socle7-mkl)

Then, to use the install (a project's CMake, a CI, the modulefiles):
  export PETSC_DIR=PREFIX PETSC_ARCH= SLEPC_DIR=PREFIX PYTHONPATH=PREFIX/lib:\$PYTHONPATH
EOF
}

# The default install root came from the environment: said, so that the variable is not forgotten
root_note() {
    if [ -n "${PETSC_SLEPC_INSTALL_ROOT:-}" ] && [ "$INSTALL_ROOT" = "$PETSC_SLEPC_INSTALL_ROOT" ]; then
        echo "note: install root from the environment variable PETSC_SLEPC_INSTALL_ROOT=$PETSC_SLEPC_INSTALL_ROOT" >&2
    fi
}
die() { echo "$(basename "$0"): $*" >&2; exit 1; }

# ---- arguments ---------------------------------------------------------------------------
while [ $# -gt 0 ]; do
    case "$1" in
        --blas)          BLAS=${2:?--blas needs mkl or openblas}; shift 2 ;;
        --blas=*)        BLAS=${1#*=}; shift ;;
        --prefix)        PREFIX=${2:?--prefix needs a directory}; shift 2 ;;
        --prefix=*)      PREFIX=${1#*=}; shift ;;
        --install-root)  INSTALL_ROOT=${2:?--install-root needs a directory}; shift 2 ;;
        --install-root=*) INSTALL_ROOT=${1#*=}; shift ;;
        --socle-name)    SOCLE_NAME=${2:?--socle-name needs a name}; shift 2 ;;
        --socle-name=*)  SOCLE_NAME=${1#*=}; shift ;;
        --socle-module)  SOCLE_MODULE=${2:?--socle-module needs a module}; shift 2 ;;
        --socle-module=*) SOCLE_MODULE=${1#*=}; shift ;;
        --cmake-module)  CMAKE_MODULE=${2:?--cmake-module needs a module}; shift 2 ;;
        --cmake-module=*) CMAKE_MODULE=${1#*=}; shift ;;
        --mkl-modules)   MKL_MODULES=${2:?--mkl-modules needs modules}; shift 2 ;;
        --mkl-modules=*) MKL_MODULES=${1#*=}; shift ;;
        --no-modules)    USE_MODULES=0; shift ;;
        --threads)       THREADS=1; shift ;;
        --no-threads)    THREADS=0; shift ;;
        --build-dir)     BUILD=${2:?--build-dir needs a directory}; shift 2 ;;
        --build-dir=*)   BUILD=${1#*=}; shift ;;
        --packages-dir)  PACKAGES_DIR=${2:?--packages-dir needs a directory}; shift 2 ;;
        --packages-dir=*) PACKAGES_DIR=${1#*=}; shift ;;
        -j|--jobs)       MAKE_NP=${2:?$1 needs a number}; shift 2 ;;
        --jobs=*)        MAKE_NP=${1#*=}; shift ;;
        -y|--yes)        ASK=0; shift ;;
        -n|--dry-run)    DRY_RUN=1; shift ;;
        -h|--help)       usage; exit 0 ;;
        *)               usage >&2; die "unknown argument '$1'" ;;
    esac
done

case "$BLAS" in
    mkl|openblas) ;;
    "") usage >&2; die "--blas mkl|openblas is required" ;;
    *)  die "--blas must be mkl or openblas, not '$BLAS'" ;;
esac
[[ "$MAKE_NP" =~ ^[1-9][0-9]*$ ]] || die "--jobs must be a positive number, not '$MAKE_NP'"
# The paths given are relative to the current directory; the script then works in the checkout
if [ -n "$PACKAGES_DIR" ]; then
    [ -d "$PACKAGES_DIR" ] || die "--packages-dir $PACKAGES_DIR: no such directory"
    PACKAGES_DIR=$(cd "$PACKAGES_DIR" && pwd)
fi
case "$BUILD" in ""|/*) ;; *) BUILD=$PWD/$BUILD ;; esac
CALLER_DIR=$PWD
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"
{ [ -f CMakeLists.txt ] && [ -f .gitmodules ]; } || die "$ROOT is not a petsc-slepc-cmake checkout"

variant=$BLAS
[ "$THREADS" = 1 ] && variant=$BLAS-threads
if [ -z "$PREFIX" ]; then
    root_note
    PREFIX=$INSTALL_ROOT/$SOCLE_NAME-$variant
    if [ "$ASK" = 1 ] && [ -t 0 ]; then
        # -e: tab completion for paths, -r: backslashes as typed
        read -r -e -p "Install directory [default: $PREFIX]: " answer || true
        PREFIX=${answer:-$PREFIX}
    fi
fi
case "$PREFIX" in /*) ;; *) PREFIX=$CALLER_DIR/$PREFIX ;; esac   # PETSc's --prefix must be absolute
if [ -e "$PREFIX/lib/libpetsc.so" ]; then
    echo "note: $PREFIX already holds a PETSc: it will be overwritten"
fi
BUILD=${BUILD:-build-petsc-$variant}

echo "BLAS:          $BLAS$([ "$THREADS" = 1 ] && echo ", threaded, PETSc and MUMPS with OpenMP")"
echo "install:       $PREFIX"
echo "build dir:     $BUILD"
if [ "$USE_MODULES" = 1 ]; then
    echo "modules:       $SOCLE_MODULE $CMAKE_MODULE$([ "$BLAS" = mkl ] && echo " $MKL_MODULES")"
else
    echo "modules:       none (the current environment)"
fi
echo "jobs:          $MAKE_NP"
if [ "$DRY_RUN" = 1 ]; then
    run() { echo "+ $*"; }
else
    run() { "$@"; }
fi

# ---- environment -------------------------------------------------------------------------
if [ "$USE_MODULES" = 1 ]; then
    command -v module >/dev/null 2>&1 || type module >/dev/null 2>&1 \
        || die "no 'module' command: load the environment yourself and pass --no-modules"
    run module purge
    # shellcheck disable=SC2086
    run module load $SOCLE_MODULE $CMAKE_MODULE
    if [ "$BLAS" = mkl ]; then
        # shellcheck disable=SC2086
        run module load $MKL_MODULES
    fi
fi

case "$BLAS" in
    mkl)
        vendor=Intel10_64lp_seq             # gfortran's layer (mkl_gf_lp64), no threads
        expect=libmkl_gf_lp64
        layer=sequential
        if [ "$THREADS" = 1 ]; then
            vendor=Intel10_64lp             # gfortran's layer and GNU OpenMP's (mkl_gnu_thread)
            expect=libmkl_gnu_thread
            layer=gnu_thread
        fi
        if [ "$DRY_RUN" = 0 ]; then
            [ -n "${MKLROOT:-}" ] || die "MKLROOT is not set (the MKL modules, or export it)"
            for lib in gf_lp64 $layer core scalapack_lp64 blacs_openmpi_lp64; do
                ls "$MKLROOT"/lib/libmkl_"$lib".so* "$MKLROOT"/lib/intel64/libmkl_"$lib".so* >/dev/null 2>&1 \
                    || die "no libmkl_$lib.so under $MKLROOT/lib[/intel64]"
            done
        fi
        mkl_lib=${MKLROOT:-\$MKLROOT}/lib
        [ -d "${MKLROOT:-/nonexistent}/lib/intel64" ] && mkl_lib=$MKLROOT/lib/intel64  # oneAPI < 2024
        downloads="--download-mumps;--with-scalapack-lib=[-L$mkl_lib,-lmkl_scalapack_lp64,-lmkl_blacs_openmpi_lp64]"
        downloads="$downloads;--download-metis;--download-parmetis"
        ;;
    openblas)
        vendor=OpenBLAS
        expect=libopenblas
        downloads="--download-mumps;--download-scalapack;--download-metis;--download-parmetis"
        ;;
esac
if [ -n "$PACKAGES_DIR" ]; then
    orderings="METIS, ParMETIS (and PT-Scotch if its archive is there) from $PACKAGES_DIR"
else
    orderings="METIS, ParMETIS downloaded by PETSc (bitbucket.org)"
fi
echo "orderings:     MUMPS's own (AMD, AMF, QAMD, PORD), $orderings"
if [ "$DRY_RUN" = 0 ]; then
    echo "compilers:     $(command -v mpicc) $(command -v mpif90) $(command -v gfortran)"
fi

# ---- build -------------------------------------------------------------------------------
run git submodule update --init --checkout --depth 1 external/project_utils external/petsc external/slepc
unset PETSC_DIR PETSC_ARCH SLEPC_DIR    # else CMake takes that PETSc and builds nothing

# --fresh: BLA_VENDOR and the BLAS found are only read at a first configure
configure=(cmake --fresh -S . -B "$BUILD"
    "-DPETSC_SLEPC_PREFIX=$PREFIX"
    "-DPETSC_SLEPC_MAKE_NP=$MAKE_NP"
    "-DPETSC_SLEPC_OPENMP=$([ "$THREADS" = 1 ] && echo ON || echo OFF)"
    "-DPETSC_SLEPC_PACKAGES_DIR=$PACKAGES_DIR"
    "-DBLA_VENDOR=$vendor"
    "-DPETSC_SLEPC_DOWNLOADS=$downloads")
if [ "$DRY_RUN" = 1 ]; then
    run "${configure[@]}"
    run cmake --build "$BUILD" --target petsc_slepc_slepc
    exit 0
fi

"${configure[@]}" 2>&1 | tee "configure-$variant.log"
grep -q "$expect" "configure-$variant.log" \
    || die "CMake did not find $expect (BLA_VENDOR=$vendor): see configure-$variant.log"

# PETSc then SLEPc, each with its own make install into PREFIX
cmake --build "$BUILD" --target petsc_slepc_slepc 2>&1 | tee "build-$variant.log"

echo "---- installed in $PREFIX"
grep -E "^BLASLAPACK_LIB|^SCALAPACK_LIB|^PETSC_OPENMP|OPENMP" "$PREFIX/lib/petsc/conf/petscvariables" || true
ldd "$PREFIX/lib/libpetsc.so" | grep -iE "mkl|openblas|scalapack" || true
{ [ -d "$PREFIX/lib/petsc4py" ] && [ -d "$PREFIX/lib/slepc4py" ]; } \
    || die "petsc4py or slepc4py missing in $PREFIX/lib"
echo "done: export PETSC_DIR=$PREFIX PETSC_ARCH= SLEPC_DIR=$PREFIX PYTHONPATH=$PREFIX/lib:\$PYTHONPATH"
