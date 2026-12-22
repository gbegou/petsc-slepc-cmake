# petsc-slepc-cmake

PETSc and SLEPc built with CMake from pinned submodules: complex scalars, double precision,
petsc4py and slepc4py, MUMPS with METIS and ParMETIS, on MKL or OpenBLAS.

Projects that use PETSc through petsc4py and slepc4py can share one
install per toolchain, built once with this repository, instead of each building its own. A
project can also embed this repository as a submodule to build PETSc with itself.

| Submodule               | Commit    | Version        |
| ----------------------- | --------- | -------------- |
| `external/petsc`        | `a0b507c` | PETSc 3.25.5   |
| `external/slepc`        | `5bb19b9` | SLEPc 3.25.2   |
| `external/project_utils`| `664220a` | CMake helpers  |

## Building an install

```bash
git clone https://github.com/gbegou/petsc-slepc-cmake.git
cd petsc-slepc-cmake
modulefiles/deploy.sh                        # asks where (Enter: next to the installs)
module use <install root>/petsc-slepc/modulefiles
module load petsc-slepc/socle7/3.25-complex-mkl-threads
tools/build_petsc_slepc.sh -n                # dry run: the settings and the commands
tools/build_petsc_slepc.sh                   # builds, installs where the module says
```

The modulefile loads the environment and gives the script's defaults. Without modules, set the
environment by hand (`MKLROOT` for MKL) and give the BLAS, `--blas mkl|openblas`. The script
fetches the submodules, configures this CMake project from scratch, checks that CMake found the
BLAS asked for, then builds and installs PETSc and SLEPc. It takes about 30 minutes; run it on a
compute node.

- `--blas mkl|openblas`: MKL's gfortran layer with MKL's ScaLAPACK and BLACS for
  Open MPI, or the OpenBLAS CMake finds with ScaLAPACK downloaded.
- Threaded without a modulefile that says otherwise (`--with-openmp`, MKL's `mkl_gnu_thread`), into `<version>-complex-<blas>-threads`;
  `--no-threads` builds the sequential one into `<version>-complex-<blas>`.
- The default install directory is that of the loaded modulefile, else
  `<install root>/petsc-slepc/socle7/<version>-complex-<blas>[-threads]`. The version is that of
  `external/petsc`, and the install root is `$PETSC_SLEPC_INSTALL_ROOT` (set it to a scratch or
  shared filesystem where the home directory is small), else `$HOME/Public/INSTALL`. `--prefix`
  gives another directory.
- METIS and ParMETIS are downloaded from bitbucket.org by PETSc's configure. Where a proxy blocks
  bitbucket.org, download them elsewhere and give their directory with `--packages-dir DIR`:

  ```bash
  wget https://bitbucket.org/petsc/pkg-metis/get/v5.1.0-p12.tar.gz
  wget https://bitbucket.org/petsc/pkg-parmetis/get/v4.0.3-p9.tar.gz
  # optional, PT-Scotch:
  wget https://gitlab.inria.fr/scotch/scotch/-/archive/v7.0.11/scotch-v7.0.11.tar.gz
  ```

  These are the versions PETSc 3.25 asks for. MUMPS (mumps-solver.org) and ScaLAPACK
  (github.com) are still downloaded.

The install holds the libraries, the headers and, in `<prefix>/lib`, petsc4py and slepc4py. To
use it, load its modulefile, the one that built it:

```bash
module use <install root>/petsc-slepc/modulefiles
module load petsc-slepc/socle7/3.25-complex-mkl-threads
```

or set the variables by hand:

```bash
export PETSC_DIR=<prefix> PETSC_ARCH= SLEPC_DIR=<prefix> PYTHONPATH=<prefix>/lib:$PYTHONPATH
```

`PETSC_ARCH` is empty: an install made with a prefix has no architecture directory.

## Using the CMake project directly

```bash
git submodule update --init --checkout --depth 1
cmake -S . -B build -DPETSC_SLEPC_PREFIX=<prefix> -DBLA_VENDOR=Intel10_64lp_seq
cmake --build build
```

| Variable                   | Default                                   | Meaning |
| -------------------------- | ----------------------------------------- | ------- |
| `PETSC_SLEPC_BUILD`        | `ON` on its own, `OFF` embedded           | build PETSc and SLEPc (embedded: when no install is found) |
| `PETSC_SLEPC_PREFIX`       | `CMAKE_INSTALL_PREFIX` if given, else `<build>/petsc-install` | install directory; a PETSc install cannot be moved afterwards |
| `PETSC_SLEPC_DOWNLOADS`    | `--download-mumps;--download-scalapack;--download-metis;--download-parmetis` | packages PETSc downloads, and other options of its configure |
| `PETSC_SLEPC_PACKAGES_DIR` | empty                                     | METIS, ParMETIS (and PT-Scotch) archives that replace their downloads |
| `PETSC_SLEPC_OPENMP`       | `OFF`                                     | PETSc and MUMPS with OpenMP |
| `PETSC_SLEPC_MAKE_NP`      | `8`                                       | parallel jobs of the PETSc and SLEPc builds |
| `BLA_VENDOR`               | CMake's search                            | the BLAS/LAPACK (FindLAPACK); none found: PETSc downloads a reference one |
| `MPI_HOME`                 | the prefix of the `mpicc` on the `PATH`   | the MPI whose wrappers PETSc is given |

The build needs C and Fortran compilers, an MPI with its compiler wrappers, and the Python
modules `setuptools`, `Cython` and `numpy` for petsc4py.

## Embedding in a project

```cmake
# external/petsc-slepc-cmake as a git submodule
set(PETSC_SLEPC_BUILD ON) # build PETSc and SLEPc when no install is found
add_subdirectory(external/petsc-slepc-cmake)
target_link_libraries(my_target PRIVATE SLEPc::SLEPc)
```

An installed PETSc and SLEPc are looked for first (`PETSC_DIR`, `PETSC_ARCH`, `SLEPC_DIR`, or
pkg-config). The subdirectory then provides:

- the imported targets `PETSc::PETSc` and `SLEPc::SLEPc`;
- `PETSC_SLEPC_PYTHONPATH`, the directory of petsc4py and slepc4py (for a `PYTHONPATH`);
- `PETSC_SLEPC_STATUS`, how PETSc and SLEPc were found or built.

It uses the parent's `Python_EXECUTABLE` and project_utils when the parent has them. A project
that only needs to find an install can copy `cmake/FindPETSc.cmake` and `cmake/FindSLEPc.cmake`.

## BLAS comparison

`tools/compare_blas.sh` runs `tools/lu_bench.py`, MUMPS's LU through petsc4py, with an MKL and an
OpenBLAS install and compares their times.

## Ranks and threads

`tools/check_layouts.py` times an install on several layouts of MPI ranks and threads (dense
products, sparse products, MUMPS, SLEPc, messages) and says what is wrong when they do not go
faster: ranks on the same cores, threads not started, separate MPI worlds.

## Documentation

https://gbegou.github.io/petsc-slepc-cmake/: the build, the CMake project, the BLAS and its
measurements, ranks and threads and their check, and MUMPS's orderings, pivoting and working space through
PETSc options. Built from `doc/` (`pip install --group doc`, then
`python -m sphinx -W -b html doc doc/_build/html`).

## License

BSD 2-Clause, as PETSc and SLEPc: see [LICENSE](LICENSE). PETSc, SLEPc and the packages PETSc
downloads keep their own licenses.
