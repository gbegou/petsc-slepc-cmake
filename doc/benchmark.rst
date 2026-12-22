Comparing two BLAS
==================

``tools/compare_blas.sh`` runs ``tools/lu_bench.py`` with two installs, by default the
``openblas`` and ``mkl`` installs of the build script (:doc:`build`). It runs them
alternately and several times each, on the same ranks, with one thread per rank
(``OMP_NUM_THREADS``, ``MKL_NUM_THREADS`` and ``OPENBLAS_NUM_THREADS`` at 1), and it tabulates
the best times. Run it on a compute node:

.. code-block:: bash

   salloc -N 1 -n 8 -t 01:00:00
   tools/compare_blas.sh --np 8 --ni 512 --nj 256
   tools/compare_blas.sh --np 8 --matrix /path/to/Jacobian   # a saved PETSc binary matrix
   tools/compare_blas.sh -n                                  # print the settings and commands only

It needs ``python3`` with numpy and mpi4py, and the petsc4py of each install.

``lu_bench.py``
---------------

``lu_bench.py`` needs petsc4py, mpi4py and numpy only. It factorizes with MUMPS (a KSP of one
LU) either a synthetic matrix or a saved one (``--matrix``, a PETSc binary matrix). The
synthetic matrix is shaped like a structured-mesh CFD Jacobian: :math:`n_v \times n_v` dense blocks
(``--nv``, 5: the conservative variables) on an ``--ni`` by ``--nj`` grid, each cell coupled to
the cells within ``--reach`` along each direction and to its four diagonal neighbours. It
is non-symmetric and diagonally dominant, and its values depend
on the global indices only, so it is the same matrix on any number of ranks.

For each frequency :math:`f` (``--frequencies``), the benchmark factorizes :math:`A - i\,2\pi f\,I`
once (complex scalars; a real PETSc factorizes :math:`A` alone) and solves ``--solves``
right-hand sides with that factorization. PETSc's log gives the times of the analyses
(``MatLUFactorSym``), of the factorizations (``MatLUFactorNum``) and of the solves
(``MatSolve``) on the slowest rank. ``--icntl14`` sets MUMPS's workspace margin
(:math:`\mathrm{ICNTL}(14)`, in percent, default 20; :doc:`mumps`). The report ``report.json``,
in the directory of ``--out``, holds these times, the wall time, the relative residual of the
solves, a checksum of the solutions (the same on any BLAS, to round-off), and the BLAS,
LAPACK, ScaLAPACK and MUMPS libraries that the process loaded.

.. code-block:: bash

   export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1
   mpirun -np 4 python tools/lu_bench.py --ni 400 --nj 200 --out run_mkl

Options of ``compare_blas.sh``
------------------------------

Installs
   ``--openblas-prefix DIR`` and ``--mkl-prefix DIR`` (default
   ``<version>-complex-openblas`` and ``<version>-complex-mkl`` in
   ``INSTALL_ROOT/petsc-slepc/SOCLE_NAME``),
   ``--install-root DIR`` and ``--socle-name NAME``, as the build script. ``--env FILE`` sources a file first
   (repeatable). The script loads no module: load the modulefile of the MKL install first
   (:ref:`modulefiles`), whose MKL and Python both runs then find.
Benchmark
   ``--np N`` ranks (default 4), ``--matrix FILE``, ``--ni N`` and ``--nj N`` (default 256 and
   128), ``--nv N`` (5), ``--reach N`` (2), ``--frequencies "F..."`` (default ``"0 0.1 1"``),
   ``--solves N`` (20), ``--repeats N`` runs of each install (2).
Launch
   ``--mpirun CMD`` (default ``mpirun``; ``srun`` takes ``-n``), ``--out DIR`` for the runs and
   the comparison (default ``blas_comparison``), ``-n`` or ``--dry-run``.

The table gives each install's times, their ratio, whether the solutions agree, and the
libraries that each run loaded, with a warning when a run did not load the library that it was
meant to load. :doc:`blas` gives a measured table.
