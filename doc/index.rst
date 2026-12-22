petsc-slepc-cmake
=================

PETSc and SLEPc built with CMake from pinned submodules: complex scalars, double precision,
petsc4py and slepc4py, MUMPS with METIS and ParMETIS, on MKL or OpenBLAS.

Projects that use PETSc through petsc4py and slepc4py can share one
install per toolchain, built once with this repository, instead of each building its own. A
project can also embed this repository as a submodule to build PETSc with itself.

.. list-table::
   :header-rows: 1

   * - Submodule
     - Commit
     - Version
   * - ``external/petsc``
     - ``a0b507c``
     - PETSc 3.25.5
   * - ``external/slepc``
     - ``5bb19b9``
     - SLEPc 3.25.2
   * - ``external/project_utils``
     - ``664220a``
     - CMake helpers

Short version
-------------

.. code-block:: bash

   git clone https://github.com/gbegou/petsc-slepc-cmake.git
   cd petsc-slepc-cmake
   modulefiles/deploy.sh                        # asks where (Enter: next to the installs)
   module use <install root>/petsc-slepc/modulefiles
   module load petsc-slepc/socle7/3.25-complex-mkl-threads
   tools/build_petsc_slepc.sh -n                # dry run: the settings and the commands
   tools/build_petsc_slepc.sh                   # builds, installs where the module says

The script fetches the submodules, configures this CMake project from scratch, then builds and
installs PETSc and SLEPc: about 30 minutes, on a compute node. A project then loads the deployed
modulefile (:ref:`modulefiles`), or finds the install through four variables:

.. code-block:: bash

   export PETSC_DIR=<prefix> PETSC_ARCH= SLEPC_DIR=<prefix> PYTHONPATH=<prefix>/lib:$PYTHONPATH

``PETSC_ARCH`` is empty: an install made with a prefix has no architecture directory.

A project that wants PETSc built with itself embeds this repository:

.. code-block:: cmake

   # external/petsc-slepc-cmake as a git submodule
   set(PETSC_SLEPC_BUILD ON) # build PETSc and SLEPc when no install is found
   add_subdirectory(external/petsc-slepc-cmake)
   target_link_libraries(my_target PRIVATE SLEPc::SLEPc)

Where to go
-----------

* :doc:`build`: the build script, its options, METIS and ParMETIS behind a proxy, checking and
  using an install.
* :doc:`cmake`: the CMake project used directly or embedded, its variables and targets.
* :doc:`blas`: what the BLAS is for, MKL or OpenBLAS, measured times.
* :doc:`threads`: MPI ranks, threads and the variables that set them.
* :doc:`layouts`: ``tools/check_layouts.py``, the times of ranks and threads, and what slows them.
* :doc:`mumps`: MUMPS as PETSc uses it: orderings, pivoting, working space, failures.
* :doc:`benchmark`: ``tools/compare_blas.sh`` and ``tools/lu_bench.py``.

.. toctree::
   :hidden:
   :maxdepth: 2

   build
   cmake
   blas
   threads
   layouts
   mumps
   benchmark
