MUMPS
=====

MUMPS is the parallel sparse direct solver that PETSc uses for LU factorizations here. This
page explains what it does, and how to set its orderings, pivoting and memory through PETSc
options. Only what PETSc and MUMPS define is here. A code's own options and names stay in its
documentation: RECAST and MARCeL expose several of the controls below as readable names of a
``linear_options`` argument (``ordering``, ``workspace``, ``out_of_core``, ``blr``,
``verbosity``, and, in MARCeL, ``pivot_threshold``); see their documentation.

Direct solvers
--------------

A direct solver computes :math:`x` in :math:`A x = b` exactly (to round-off) in a fixed number
of operations. It is Gaussian elimination, organized as a factorization :math:`A = L U`, with
:math:`L` lower triangular and :math:`U` upper triangular. Once :math:`A` is factorized, each
solve is two cheap sweeps, forward with :math:`L` and backward with :math:`U`.

* The factorization costs far more than a solve. A code that needs many right-hand sides with
  one matrix (a resolvent, a shift-invert eigensolver) factorizes once and solves many times.
* The factors :math:`L` and :math:`U` have many more non-zeros than :math:`A`: eliminating an
  unknown couples all its neighbours to each other (fill-in). A good ordering of the unknowns
  keeps the fill down, but the factors are still many times larger than :math:`A`, and the more
  so the larger the mesh. Memory is the limit of direct solvers, in 3D much more than in 2D.
* Direct solvers do not care how difficult :math:`A` is, as long as it is not singular. Their
  costs are memory and the time of the factorization, both growing faster than the number of
  unknowns.

MUMPS works in three phases, all timed in PETSc's log (``-log_view``):

* the analysis (``MatLUFactorSym``): the ordering and the structure of the factors, from the
  pattern of :math:`A` only. It can be kept while the pattern does not change;
* the numerical factorization (``MatLUFactorNum``);
* the solves (``MatSolve``).

MUMPS groups the eliminations into dense blocks (fronts) and does most of its arithmetic on
them with the BLAS (:doc:`blas`).

Choosing MUMPS in PETSc
-----------------------

PETSc uses MUMPS as the solver of an LU preconditioner, with a Krylov solver that applies it
once:

.. code-block:: text

   -ksp_type preonly -pc_type lu -pc_factor_mat_solver_type mumps

The controls of MUMPS are PETSc options ``-mat_mumps_icntl_<n>`` (integer control
:math:`\mathrm{ICNTL}(n)`) and ``-mat_mumps_cntl_<n>`` (real control :math:`\mathrm{CNTL}(n)`).
They take the options prefix of the solver they are for. In a SLEPc shift-invert, the LU is the
preconditioner of the KSP of the spectral transformation, so the prefix is ``st_``:

.. code-block:: text

   -eps_type krylovschur -st_type sinvert -eps_target <sigma>
   -st_ksp_type preonly -st_pc_type lu -st_pc_factor_mat_solver_type mumps
   -st_mat_mumps_icntl_14 100

A code that gives its solvers a prefix of their own (``-<solver>_st_mat_mumps_icntl_14``)
addresses them one by one. An option with a missing prefix does nothing, and PETSc prints it
with ``-options_left``. The options come from the command line, from the environment variable
``PETSC_OPTIONS`` and from a file (``-options_file``); the command line overrides
``PETSC_OPTIONS``. A code that also sets options from its scripts decides its own order: RECAST
and MARCeL let the options given to a solver replace the same options of the command line and of
``PETSC_OPTIONS`` for that solver, and keep their own defaults last.

Orderings
---------

The ordering of the unknowns sets the fill-in, hence the size of the factors, the memory and
the time. :math:`\mathrm{ICNTL}(7)` chooses it:

.. list-table::
   :header-rows: 1

   * - ``-mat_mumps_icntl_7``
     - Ordering
     - Needs
   * - 0
     - AMD
     -
   * - 2
     - AMF
     -
   * - 3
     - Scotch
     - PETSc built with PT-Scotch
   * - 4
     - PORD, built into MUMPS (nested dissection)
     -
   * - 5
     - METIS (nested dissection)
     - PETSc built with METIS
   * - 6
     - QAMD
     -
   * - 7
     - automatic choice of MUMPS
     -

This install is built with METIS and ParMETIS (:doc:`build`), and with PT-Scotch when its
archive was given. :math:`\mathrm{ICNTL}(28)` chooses who analyzes: 0 automatic, 1 one
process (the sequential orderings above), 2 all processes, with a parallel ordering chosen by
:math:`\mathrm{ICNTL}(29)`: 1 for PT-Scotch, 2 for ParMETIS (0, automatic):

.. code-block:: text

   -mat_mumps_icntl_7 5                              # METIS, sequential analysis
   -mat_mumps_icntl_28 2 -mat_mumps_icntl_29 2       # ParMETIS, parallel analysis
   -mat_mumps_icntl_28 2 -mat_mumps_icntl_29 1       # PT-Scotch, parallel analysis

MUMPS reports the ordering it used (``INFOG(7)``). Its automatic choice depends on the matrix
and on the packages that PETSc was built with, so ask for an ordering when it matters. On large
matrices (50,000 unknowns or more), AMD, AMF and QAMD produce more fill than a nested
dissection (4 PORD, 5 METIS), which keeps the factors, and each solve, smaller. The ordering
explains a factorization's size and time; it rarely explains slow solves.

Pivoting threshold
------------------

MUMPS accepts a pivot when it is at least a fraction of the largest entry of its column. That
fraction is the relative pivoting threshold :math:`\mathrm{CNTL}(1)`
(``-mat_mumps_cntl_1``). The value 1 means partial pivoting; MUMPS's default is 0.01, which
favours sparsity over stability. A matrix with a structurally zero diagonal, or with
coefficients that differ by orders of magnitude, may need more pivoting.

MARCeL measured this on its stability matrices (the companion form of the linear stability
equations: about half of the diagonal is structurally zero), with SLEPc's shift-invert:

* with 0.01, the LU of some of the shifted matrices was unstable: a solve had a relative
  residual of :math:`2\times10^{3}` on a Blasius problem of 101 points, and SLEPc returned
  wrong eigenvalues;
* with 0.1 to 0.3, the eigenvalues were right but some eigenvectors were not (residuals up to
  0.9);
* from 0.5 on, both were exact (residuals :math:`10^{-14}`) in all the cases measured (the
  Blasius layer on 101 to 801 points, a Mach 2 plate and a Mach 4.5 second mode, on one process
  and on four), for the same time.

The residual is :math:`\lVert A q - \lambda B q \rVert / \lVert \lambda B q \rVert` for each
eigenpair. Check it on your own matrices before changing :math:`\mathrm{CNTL}(1)`: these cases
are not a rule for other problems.

Working space
-------------

MUMPS estimates the working space of a factorization in its analysis. :math:`\mathrm{ICNTL}(14)`
(``-mat_mumps_icntl_14``) is the percentage added to that estimate. PETSc keeps MUMPS's own
default, which depends on MUMPS's version and on the number of ranks (unchecked here);
``lu_bench.py`` sets 20. The pivots that a high threshold delays need the extra space: MARCeL
raises it to 100 for the matrices above, because with 20 MUMPS stopped on a Mach 2 plate of 401
points (``INFOG(1) = -9``). The memory of small problems is not an issue; for large ones, a margin
costs memory on every rank.

MUMPS failures
--------------

A failed factorization leaves ``INFOG(1) < 0``:

.. list-table::
   :header-rows: 1

   * - ``INFOG(1)``
     - Meaning
     - Try
   * - -9
     - the working space is short of its estimate
     - raise ``-mat_mumps_icntl_14`` (200, say)
   * - -13
     - not enough memory for the factors
     - more ranks, a nested-dissection ordering, ``-mat_mumps_icntl_22 1`` (out of core), or
       block low-rank (below)
   * - -10
     - singular matrix
     - move the shift slightly
   * - other
     - see MUMPS's user guide, table of error codes
     -

Other controls
--------------

.. list-table::
   :header-rows: 1

   * - Option
     - Effect
   * - ``-mat_mumps_icntl_22 1``
     - out-of-core factors: the factors go to disk, less memory
   * - ``-mat_mumps_icntl_35 1`` with ``-mat_mumps_cntl_7 <tol>``
     - block low-rank factors and their dropping tolerance (for instance ``1e-10``): less
       memory, an inexact LU
   * - ``-mat_mumps_icntl_4 <0 to 4>``
     - the verbosity of MUMPS itself
   * - ``-mat_mumps_icntl_20 0``
     - centralized right-hand sides, gathered on one rank; PETSc's default is 10, distributed
       right-hand sides, when its MUMPS supports them

When the solves take more than a few percent of the time of their factorization (about 1 % is
expected on a 2D mesh, RECAST's measure), check the threads per rank first (:doc:`threads`),
then that no ``-mat_mumps_icntl_20 0`` centralizes the right-hand sides, and read ``-log_view``
(``MatLUFactorNum`` and ``MatSolve``).

Other solvers in PETSc
----------------------

Direct solvers are not always the right tool. For a matrix too large for an LU, PETSc offers
Krylov methods, which use :math:`A` only through products :math:`A v`. GMRES
(``-ksp_type gmres``, restarted every ``-ksp_gmres_restart`` iterations) minimizes the residual
in the Krylov space :math:`\mathrm{span}\{r_0, A r_0, A^2 r_0, \dots\}` and stops when
:math:`\lVert r \rVert / \lVert b \rVert` is below a tolerance. Its number of iterations depends
on :math:`A`: for matrices with eigenvalues spread over many orders of magnitude, it needs a
preconditioner :math:`M`, an approximation of :math:`A` cheap to invert, that makes
:math:`A M^{-1}` close to the identity. With left preconditioning (PETSc's default), the
stopping test is on the preconditioned residual, which can be small while the true one is not; ``-ksp_pc_side right`` tests the true residual.

* An incomplete LU (``-pc_type ilu``, ``-pc_factor_levels <k>`` for ILU(:math:`k`)) is cheap
  and small, but an approximation: on matrices far from diagonally dominant, the dropped terms
  matter, the pivots can be tiny and the preconditioner breaks down.
* In parallel, the additive Schwarz method (``-pc_type asm``, ``-pc_asm_overlap <n>``) solves
  each process's subdomain, extended by an overlap, approximately and at the same time. The
  subdomain solver (``-sub_pc_type``) is the choice that matters: an exact LU, by MUMPS
  (``-sub_pc_type lu -sub_pc_factor_mat_solver_type mumps``) or by PETSc, is robust and needs
  few iterations, at the price of a factorization of each subdomain; ILU is cheap and may break
  down. On many ranks, the subdomains are small and a local LU is cheap; on few ranks, one LU of
  the whole matrix is as cheap and exact. The iterations grow with the number of subdomains.
* ``-ksp_monitor_true_residual`` prints the residual of each iteration, and ``-log_view`` gives
  where the time goes (``MatLUFactorNum``, ``MatSolve``, ``KSPSolve``, ``PCSetUp``).

Eigenvalue solvers are Krylov methods too. In SLEPc, shift-invert (``-st_type sinvert``,
target ``-eps_target``) works on :math:`(A - \sigma B)^{-1}`, whose largest eigenvalues are those
of the problem nearest :math:`\sigma`; each product with it is a solve with the LU of the shifted
matrix, factorized once. Krylov-Schur (``-eps_type krylovschur``, SLEPc's default) restarts
Arnoldi's method by keeping the converging part of the basis, which converges with a fixed
number of vectors (``-eps_ncv``). Here the direct solver works inside the Krylov method, and
MUMPS and its BLAS set the time.

Measure on your own case before changing a default: the balance between these choices moves with
the mesh, the conditioning and the number of ranks.
