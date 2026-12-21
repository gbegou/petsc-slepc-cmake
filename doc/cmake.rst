CMake project
=============

The build script (:doc:`build`) drives this repository's CMake project, which can also be used
directly, or embedded in another project.

Using it directly
-----------------

.. code-block:: bash

   git submodule update --init --checkout --depth 1
   cmake -S . -B build -DPETSC_SLEPC_PREFIX=<prefix> -DBLA_VENDOR=Intel10_64lp_seq
   cmake --build build

Two targets build the install: ``petsc_slepc_petsc`` (PETSc, with petsc4py), then
``petsc_slepc_slepc`` (SLEPc, with slepc4py), which depends on it. In-source builds are
refused. The project enables C and Fortran only when it builds PETSc, so finding an installed
PETSc needs no compiler.

The build needs C and Fortran compilers, an MPI with its compiler wrappers (``mpicc``,
``mpif90``), and the Python modules ``setuptools``, ``Cython`` and ``numpy`` for petsc4py. The
configuration stops with a message when one is missing.

Variables
---------

.. list-table::
   :header-rows: 1
   :widths: 22 30 48

   * - Variable
     - Default
     - Meaning
   * - ``PETSC_SLEPC_BUILD``
     - ``ON`` on its own, ``OFF`` embedded
     - build PETSc and SLEPc (embedded: when no install is found)
   * - ``PETSC_SLEPC_PREFIX``
     - ``CMAKE_INSTALL_PREFIX`` if given, else ``<build>/petsc-install``
     - install directory
   * - ``PETSC_SLEPC_DOWNLOADS``
     - ``--download-mumps;--download-scalapack;--download-metis;--download-parmetis``
     - packages PETSc downloads, and other options of its configure; empty for none
   * - ``PETSC_SLEPC_PACKAGES_DIR``
     - empty
     - METIS, ParMETIS (and PT-Scotch) archives that replace their downloads
   * - ``PETSC_SLEPC_OPENMP``
     - ``OFF``
     - PETSc and MUMPS with OpenMP (``--with-openmp``); the BLAS should be threaded too
   * - ``PETSC_SLEPC_MAKE_NP``
     - ``8``
     - parallel jobs of the PETSc and SLEPc builds
   * - ``BLA_VENDOR``
     - CMake's search
     - the BLAS and LAPACK (``FindLAPACK``); none found: PETSc downloads a reference one
   * - ``MPI_HOME``
     - the prefix of the ``mpicc`` on the ``PATH``
     - the MPI whose wrappers PETSc is given

Outputs: the imported targets ``PETSc::PETSc`` and ``SLEPc::SLEPc`` (which links ``PETSc::PETSc``),
and two internal cache variables, ``PETSC_SLEPC_PYTHONPATH``, the directory of petsc4py and
slepc4py, and ``PETSC_SLEPC_STATUS``, how PETSc and SLEPc were found or built. The status is
also printed at configure time (``PETSc/SLEPc: ...``).

Embedding in a project
----------------------

A project keeps this repository as a submodule, as it does its other dependencies, and adds it
as a subdirectory:

.. code-block:: bash

   git submodule add https://github.com/gbegou/petsc-slepc-cmake external/petsc-slepc-cmake
   git submodule update --init external/petsc-slepc-cmake

.. code-block:: cmake

   set(PETSC_SLEPC_BUILD ON) # build PETSc and SLEPc when no install is found
   add_subdirectory(external/petsc-slepc-cmake)
   target_link_libraries(my_target PRIVATE SLEPc::SLEPc)

An installed PETSc and SLEPc are looked for first (``PETSC_DIR``, ``PETSC_ARCH``,
``SLEPC_DIR``, or pkg-config; version 3.19 or later). If both are found, the targets point at
them and nothing is built. If not, and ``PETSC_SLEPC_BUILD`` is ``ON``, the build described
below runs with the project, into ``PETSC_SLEPC_PREFIX``, and the imported targets depend on
``petsc_slepc_petsc`` and ``petsc_slepc_slepc``. With ``PETSC_SLEPC_BUILD`` ``OFF`` and no
install found, ``PETSC_SLEPC_STATUS`` says so and the targets do not exist.

The subdirectory uses the parent's ``Python_EXECUTABLE`` (petsc4py and slepc4py are built for
it) and, when the parent defines ``PROJECT_UTILS_CMAKE_DIR``, the parent's project_utils;
otherwise it needs its own ``external/project_utils``. The project then puts
``PETSC_SLEPC_PYTHONPATH`` on the ``PYTHONPATH`` of what runs petsc4py.

Finding an install
------------------

A project that only needs to find an install can copy ``cmake/FindPETSc.cmake`` and
``cmake/FindSLEPc.cmake`` and add their directory to ``CMAKE_MODULE_PATH``. ``FindPETSc``
reads ``PETSC_DIR`` and ``PETSC_ARCH`` (CMake variables or environment; ``PETSc_ROOT`` too),
and searches ``<PETSC_DIR>/<PETSC_ARCH>/lib/pkgconfig`` and ``<PETSC_DIR>/lib/pkgconfig``, then
the default pkg-config path (a distribution's PETSc). It sets ``PETSc_FOUND``,
``PETSc_VERSION``, ``PETSc_PREFIX``, ``PETSc_SCALAR_TYPE`` (``complex`` or ``real``, read from
``petscconf.h``), ``PETSc_PYTHONPATH`` (where petsc4py was built with PETSc; may be empty) and
the target ``PETSc::PETSc``. ``FindSLEPc`` does the same from ``SLEPC_DIR`` for SLEPc.

Details of the build
--------------------

Configuration
   Complex scalars, double precision, no debugging, shared libraries, petsc4py and slepc4py
   (built with the configured Python), no CUDA or HIP. PETSc gets the MPI wrappers
   (``--with-mpi-dir``), and the BLAS and LAPACK that ``FindLAPACK`` finds (below).
Install prefix
   ``PETSC_SLEPC_PREFIX``, else ``CMAKE_INSTALL_PREFIX`` when one is given, else
   ``<build>/petsc-install`` (``/usr/local``, the default, is not written by a build). PETSc's
   and SLEPc's own ``make install`` run during the build. A PETSc install records its prefix
   (``petscvariables``, pkg-config files, petsc4py's ``petsc.cfg``, the libraries' RPATHs) and
   cannot be moved, so the prefix must be writable when building.
Sources
   PETSc and SLEPc build in their source tree (the architecture directory, ``configure.log``,
   the downloaded packages). The build therefore works on copies of the submodules,
   ``petsc-src`` and ``slepc-src`` in the build directory, which hold the committed tree of
   their HEAD (``cmake/copy_git_tree.cmake``). ``external/`` stays clean and each build tree
   has its own PETSc. The commit is on the copy command line: a submodule moved to another
   commit is copied again and rebuilt, and moving it reruns CMake (its HEAD is a configure
   dependency).
Environment
   The steps run in a clean environment: no ``MAKEFLAGS``, ``MFLAGS`` or ``MAKELEVEL`` of a
   parallel ``make`` (the jobserver's file descriptors do not exist in the builds of the
   packages PETSc downloads), no ``CC``, ``CXX`` or ``FC`` (PETSc's configure ignores them, it
   uses the MPI wrappers), and no ``PETSC_DIR``, ``PETSC_ARCH`` or ``SLEPC_DIR``. They run with
   ``PETSC_SLEPC_MAKE_NP`` parallel jobs. SLEPc's configure runs with ``PETSC_DIR`` set to the
   new install, ``PETSC_ARCH`` empty and ``<prefix>/lib`` first on ``PYTHONPATH``, so that
   slepc4py finds petsc4py; it runs with ``--force``, because it skips itself when its options
   did not change, which would keep the rules of an earlier environment.
MPI
   PETSc gets the MPI of the ``mpicc`` first on the ``PATH`` (the loaded MPI module): CMake's
   ``FindMPI`` looks for ``mpiexec`` in ``MPI_HOME``, ``$MPI_HOME`` and ``$I_MPI_ROOT`` before
   the ``PATH``, and with an Intel MPI module also loaded it would pick Intel MPI even when
   another MPI comes first. ``MPI_HOME`` is therefore set to the prefix of that ``mpicc``,
   unless ``MPI_HOME``, ``MPI_<lang>_COMPILER`` or ``MPIEXEC_EXECUTABLE`` is given
   (``-DMPI_HOME=<prefix>`` chooses another MPI). The configuration stops if the wrappers
   ``mpicc`` and ``mpif90`` are not found.
BLAS and LAPACK
   ``find_package(LAPACK)``: ``BLA_VENDOR`` chooses the library (``Intel10_64lp_seq`` for MKL's
   gfortran layer without threads, ``Intel10_64lp`` for the threaded one, ``OpenBLAS``). It
   reaches PETSc as ``--with-blaslapack-lib``, each library written as ``-L<dir> -l<name>``:
   PETSc hands the link line to ScaLAPACK's CMake as one string, which CMake would take for a
   file name when it starts with a path. If CMake finds none, PETSc downloads a reference BLAS
   and LAPACK (``--download-f2cblaslapack``). ``BLA_VENDOR`` and the BLAS found are only read
   at a first configure: use ``cmake --fresh`` to change them. MKL is looked for under
   ``MKLROOT``.
petsc4py check
   SLEPc's configure is given ``--have-petsc4py=1``: it skips the check ``from petsc4py import
   PETSc``, which calls ``MPI_Init`` and fails outside ``mpirun`` on some clusters.

.. _cmake-downloads:

Downloads
---------

``PETSC_SLEPC_DOWNLOADS`` is a cache variable, so ``cmake --fresh`` takes a new default. Its
default lists MUMPS (mumps-solver.org or web.cels.anl.gov), ScaLAPACK (github.com), METIS and
ParMETIS (bitbucket.org). The build script replaces ScaLAPACK by MKL's with ``--blas mkl``.

Where bitbucket.org is blocked, ``PETSC_SLEPC_PACKAGES_DIR`` names a directory of archives that
replace the downloads of METIS, ParMETIS and PT-Scotch:

.. code-block:: bash

   cmake -S . -B build -DPETSC_SLEPC_PACKAGES_DIR=<dir>

It looks in ``<dir>`` for ``v5.1.0-p12.tar.gz`` (METIS), ``v4.0.3-p9.tar.gz`` (ParMETIS) and
``scotch-v7.0.11.tar.gz`` (PT-Scotch, optional), or, failing the exact name, for
``petsc-pkg-metis-*.tar.gz``, ``petsc-pkg-parmetis-*.tar.gz`` and ``scotch-*.tar.gz``. Each
archive found becomes ``--download-<package>=<file>``; the downloads of these three packages in
``PETSC_SLEPC_DOWNLOADS`` are removed, the others stay. A missing METIS or ParMETIS stops the
configuration with the name and the URL (:doc:`build` gives them). PETSc accepts other
downloaded archives the same way (``--with-packages-download-dir=<dir>`` lists them in its
message). With no network access at all, an empty ``-DPETSC_SLEPC_DOWNLOADS=`` builds without
MUMPS: the SLEPc shift-invert then runs in serial only.

``PETSC_SLEPC_OPENMP=ON`` appends ``--with-openmp`` to these options: PETSc's OpenMP flags, and
MUMPS built with them.
