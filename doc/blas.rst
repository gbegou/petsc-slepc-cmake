BLAS
====

The BLAS (Basic Linear Algebra Subprograms) and LAPACK are the libraries of dense linear
algebra: products of matrices (``gemm``), triangular solves (``trsm``) and factorizations.
MUMPS, which factorizes the sparse operators of the projects that use this install, breaks the
sparse LU into dense blocks and does most of its arithmetic on them with the BLAS (``zgemm``
and ``ztrsm`` for complex scalars). The speed of the BLAS therefore sets the speed of the
factorization.

The reference BLAS from Netlib, which Linux distributions install by default, is a plain
loop. Optimized libraries (Intel's MKL, OpenBLAS, and AOCL or BLIS from AMD on AMD processors)
use the vector instructions and the caches of the processor, and they run several times
faster. The build script chooses one of them once (``--blas mkl|openblas``,
:doc:`build`), instead of leaving the choice to what CMake finds on each machine.

Measured times
--------------

The following times were measured with ``tools/compare_blas.sh`` (:doc:`benchmark`) on one
cluster node,
with 4 ranks, a matrix of 163,840 rows and 10.6 million non-zeros, 3 factorizations and 60
solves, as the best of 2 runs:

.. list-table::
   :header-rows: 1

   * -
     - OpenBLAS 0.3.15 (the system's)
     - MKL 2025.1
     - MKL / OpenBLAS
   * - factorizations
     - 18.2 s
     - 6.6 s
     - 0.36
   * - solves
     - 6.1 s
     - 4.4 s
     - 0.71
   * - analyses (no BLAS)
     - 0.59 s
     - 0.58 s
     - 0.99
   * - all
     - 25.5 s
     - 12.1 s
     - 0.48

Both libraries give the same solutions, to 2.8e-16. The matrix is shaped like a
structured-mesh CFD Jacobian (:doc:`benchmark`). Earlier, on a flat plate of 256 x 128 cells, a
CFD code's Newton step factorized 5.8 times faster with OpenBLAS than with the reference BLAS,
and its resolvent 4.3 times.
ILU-preconditioned GMRES steps run on PETSc's own kernels and do not depend on the BLAS.

MKL with GCC and Open MPI
-------------------------

MKL is free (Intel oneAPI), and it works with the GNU compilers and Open MPI through its GNU
layers:

* ``mkl_gf_lp64`` has the calling convention of gfortran and 32-bit integers. Do not use
  ``mkl_intel_lp64``, whose complex functions return their result differently and give wrong
  results with code compiled by gfortran, such as MUMPS. Do not use ILP64 either, because the
  integers of this PETSc are 32-bit.
* ``mkl_sequential`` and ``mkl_core`` start no threads (one thread per MPI rank,
  :doc:`threads`). A threaded install uses ``mkl_gnu_thread`` in place of ``mkl_sequential``.
* ``mkl_scalapack_lp64`` and ``mkl_blacs_openmpi_lp64`` are MKL's ScaLAPACK, with its BLACS for
  Open MPI (``mkl_blacs_intelmpi_lp64`` for Intel MPI or MPICH), for MUMPS in parallel.

``BLA_VENDOR=Intel10_64lp_seq`` lets CMake find the first three (``Intel10_64lp`` for the
threaded layer); the build script passes it, with the ScaLAPACK option. CMake looks for the
libraries under ``MKLROOT``: in ``$MKLROOT/lib`` from oneAPI 2024 on, and in
``$MKLROOT/lib/intel64`` before.

On clusters with environment modules, MKL often comes with the Intel oneAPI modules (``intel/<version>``). These
modules also load Intel MPI and the Intel compilers, and CMake would then find Intel MPI next to
the Open MPI of the toolchain. Load only the sub-modules of MKL, which set ``MKLROOT``; the
modulefiles of this repository (:ref:`modulefiles`) load ``intel/25.1.0-src/tbb``,
``intel/25.1.0-src/compiler-rt`` and ``intel/25.1.0-src/mkl/2025.1``. Alternatively, set ``MKLROOT`` to
the MKL of these modules. Then check that ``mpicc`` still comes from the toolchain.

OpenBLAS
--------

``--blas openblas`` (``BLA_VENDOR=OpenBLAS``) uses the OpenBLAS that CMake finds and a
ScaLAPACK built on it. On the cluster measured above, CMake finds the system library ``/lib64/libopenblas.so.0``,
version 0.3.15, single-threaded. A recent OpenBLAS (0.3.21 or later) has better kernels for
recent Intel processors than 0.3.15.

Choosing
--------

Install MKL where it is available: it was 2.8 times faster than the system's OpenBLAS on the
factorizations above. Check which BLAS a PETSc links with the commands of :doc:`build`
(``ldd`` on ``libpetsc.so``). Compare two installs on your own matrices with
``tools/compare_blas.sh`` (:doc:`benchmark`) before changing a default: the balance moves with
the matrix, the number of ranks and the processor.

A PETSc, a MUMPS, numpy and mpi4py that load different BLAS or different MPI libraries in one
process (a module loaded after the build, an ``LD_LIBRARY_PATH`` that mixes installs) are a
common cause of slow or wrong runs. Put them on one BLAS and one MPI.
