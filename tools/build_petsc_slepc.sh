#!/bin/bash
# Build and install PETSc + SLEPc (complex scalars, petsc4py/slepc4py, MUMPS with METIS and
# ParMETIS) from the submodules external/petsc and external/slepc, on OpenBLAS or MKL, with this
# repository's CMake project. It loads no module: the compilers, MPI, CMake and the BLAS are those of
# the environment, e.g. of the modulefiles (modulefiles/petsc-slepc). Runs from anywhere: it works
# in the checkout that holds it.
set -euo pipefail

# ---- defaults: those of the loaded modulefile, if any ------------------------------------------
BLAS=${PETSC_SLEPC_BLAS:-}
SOCLE_NAME=${PETSC_SLEPC_TOOLCHAIN:-socle7}
# The directory of the installs of this version of PETSc: the loaded modulefile's (deployed, not the
# checkout's), else, looked for when it is needed, petsc-<version>-complex in the install root
# (default_install_root, install_root.sh)
# shellcheck source=tools/install_root.sh
source "$(dirname "${BASH_SOURCE[0]}")/install_root.sh"
INSTALL_ROOT=""
VERSION_ROOT=""
MODULE_PREFIX=${PETSC_SLEPC_PREFIX:-}
if [ -n "$MODULE_PREFIX" ] && [ ! -e "$(dirname "$MODULE_PREFIX")/tools/build_petsc_slepc.sh" ]; then
    VERSION_ROOT=$(dirname "$MODULE_PREFIX")
fi
PREFIX=""
BUILD=""
MAKE_NP=16
THREADS=${PETSC_SLEPC_THREADS:-1}
DRY_RUN=0
ASK=1
PACKAGES_DIR=""

usage() {
    cat <<EOF
Usage: $(basename "$0") [--blas mkl|openblas] [options]

Build PETSc and SLEPc (complex, double, petsc4py/slepc4py, MUMPS with METIS and ParMETIS)
from external/petsc and external/slepc with this repository's CMake project, and install them
into PREFIX, in the current environment. Deploy the modulefiles once, then load the variant to
build, which gives the environment, the BLAS, the threads and the install directory:
  modulefiles/deploy.sh; module use <the directory it names>
  module load petsc-slepc/socle7/mkl-threads

  --blas mkl|openblas    the BLAS/LAPACK (required without a modulefile)
                           mkl:      MKL's gfortran layer, sequential (mkl_gf_lp64,
                                     mkl_sequential, mkl_core), MKL's ScaLAPACK and BLACS
                                     for Open MPI
                           openblas: the OpenBLAS CMake finds, ScaLAPACK downloaded
  --threads              (the default without a modulefile) threaded: PETSc and MUMPS with OpenMP
                           (--with-openmp), on MKL's threaded layer (mkl_gnu_thread, with
                           --blas mkl) or on a threaded OpenBLAS (with --blas openblas: the
                           one CMake finds must be its OpenMP or pthreads build); the
                           default prefix and build directory get "-threads". The runs
                           choose their threads with OMP_NUM_THREADS, MKL_NUM_THREADS
                           (1: one rank per core; doc/threads.rst)
  --no-threads           sequential: mkl_sequential (or the OpenBLAS found), no OpenMP
  --prefix DIR           install directory; without it, asked (Enter: the default
                           the loaded modulefile's, else
                           INSTALL_ROOT/petsc-<version>-complex/SOCLE_NAME-BLAS,
                           <version> that of external/petsc)
  --install-root DIR     the parent of petsc-<version>-complex, in place of the
                           loaded modulefile's directory (default:
                           \$PETSC_SLEPC_INSTALL_ROOT, else \$HOME/Public/INSTALL)
  --socle-name NAME      name of the toolchain in the default prefix (default: $SOCLE_NAME)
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
  $(basename "$0")                          # the variant of the loaded modulefile
  $(basename "$0") --blas openblas --prefix /path/to/petsc-openblas -j 32
  $(basename "$0") --blas mkl --no-threads  # sequential (socle7-mkl)

Then, to use the install, its modulefile (the one loaded to build it) or:
  export PETSC_DIR=PREFIX PETSC_ARCH= SLEPC_DIR=PREFIX PYTHONPATH=PREFIX/lib:\$PYTHONPATH
EOF
}

die() { echo "$(basename "$0"): $*" >&2; exit 1; }

# ---- arguments ---------------------------------------------------------------------------
while [ $# -gt 0 ]; do
    case "$1" in
        --blas)          BLAS=${2:?--blas needs mkl or openblas}; shift 2 ;;
        --blas=*)        BLAS=${1#*=}; shift ;;
        --prefix)        PREFIX=${2:?--prefix needs a directory}; shift 2 ;;
        --prefix=*)      PREFIX=${1#*=}; shift ;;
        --install-root)  INSTALL_ROOT=${2:?--install-root needs a directory}; VERSION_ROOT=""; shift 2 ;;
        --install-root=*) INSTALL_ROOT=${1#*=}; VERSION_ROOT=""; shift ;;
        --socle-name)    SOCLE_NAME=${2:?--socle-name needs a name}; shift 2 ;;
        --socle-name=*)  SOCLE_NAME=${1#*=}; shift ;;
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
    "") usage >&2; die "no BLAS: load a modulefile (petsc-slepc/<arch>/<version>) or give --blas mkl|openblas" ;;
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
    [ -n "$VERSION_ROOT" ] || VERSION_ROOT=$(default_install_root "$INSTALL_ROOT")
    # the modulefiles of a former PETSc: its install would be overwritten with this one
    if [[ "${VERSION_ROOT##*/}" =~ ^petsc-([0-9.]+)-complex$ ]]; then
        former=${BASH_REMATCH[1]}
        version=$(petsc_version) || die "no version of PETSc in external/petsc"
        [ "$former" = "$version" ] || die "external/petsc is PETSc $version and the loaded modulefile is that" \
            "of PETSc $former ($VERSION_ROOT): deploy the modulefiles for $version and load one, or give --prefix"
    fi
    PREFIX=$VERSION_ROOT/$SOCLE_NAME-$variant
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
echo "jobs:          $MAKE_NP"
if [ "$DRY_RUN" = 1 ]; then
    run() { echo "+ $*"; }
else
    run() { "$@"; }
fi

# ---- environment -------------------------------------------------------------------------
if [ "$DRY_RUN" = 0 ]; then
    for tool in mpicc mpif90 cmake python3; do
        command -v "$tool" >/dev/null 2>&1 \
            || die "no $tool on the PATH: load the environment first (petsc-slepc/<arch>/<version>, see --help)"
    done
    # The loaded modulefile puts its install on the paths: off them here, else the build could take
    # the libraries and Python packages of a former install
    for name in LD_LIBRARY_PATH PYTHONPATH PKG_CONFIG_PATH; do
        paths=:${!name:-}:
        for prefix in "$PREFIX" "$MODULE_PREFIX"; do
            [ -n "$prefix" ] || continue
            for dir in "$prefix/lib" "$prefix/lib/pkgconfig"; do
                while [[ "$paths" == *":$dir:"* ]]; do paths=${paths/":$dir:"/:}; done
            done
        done
        paths=${paths#:}
        export "$name=${paths%:}"
    done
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
            [ -n "${MKLROOT:-}" ] || die "MKLROOT is not set: load the MKL modules (petsc-slepc/$SOCLE_NAME/$variant) or export it"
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
