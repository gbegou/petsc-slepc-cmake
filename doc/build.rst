Building an install
===================

PETSc's configure has dozens of options (scalars, precision, MPI, BLAS, the packages it
downloads). It takes half an hour with MUMPS and ScaLAPACK, and it needs the network for the
downloads. The projects that use PETSc therefore share a PETSc built once per toolchain, with
options set and checked once, into a shared directory. Every build, every CI pipeline and every
modulefile of these projects reuses that install, which has three benefits:

* the same PETSc runs everywhere, so a result does not depend on the pipeline that built it;
* the long build and its network access happen once, on a node where they work;
* the BLAS is chosen and measured once (:doc:`blas`), instead of being left to what CMake finds
  on each machine.

Build script
------------

``tools/build_petsc_slepc.sh`` builds and installs PETSc and SLEPc from ``external/petsc`` and
``external/slepc`` with this repository's CMake project (:doc:`cmake`), and builds nothing else.
It runs from any directory, in the environment that is loaded: the compilers, Open MPI, CMake,
Python and the BLAS. The modulefile of the variant to build gives that environment, and the
script's defaults (:ref:`modulefiles`):

.. code-block:: bash

   modulefiles/deploy.sh                    # once per version of PETSc; asks where
   module use <install root>/petsc-slepc/modulefiles
   module purge
   LOAD_MODE=build module load petsc-slepc/socle7/3.25-complex-mkl-threads
   tools/build_petsc_slepc.sh -n            # dry run: the settings and commands
   tools/build_petsc_slepc.sh               # asks for the directory (Enter: the module's)
   module purge
   module load petsc-slepc/socle7/3.25-complex-mkl-threads     # to use the install

Without modules, set the environment by hand (``MKLROOT`` for MKL) and give the BLAS:
``tools/build_petsc_slepc.sh --blas mkl``.

It takes about 30 minutes: run it on a compute node. In order, it asks for the install
directory, checks that the tools and the BLAS are there, fetches the submodules (``git submodule
update --init --checkout --depth 1``), configures from scratch (``cmake --fresh``, because ``BLA_VENDOR`` and the BLAS
found are only read at a first configure), stops if CMake did not find the library that was
asked for, builds and installs PETSc then SLEPc, and prints the BLAS and ScaLAPACK that the
install links. It stops too if petsc4py or slepc4py is missing from ``<prefix>/lib``. Any
``PETSC_DIR``, ``PETSC_ARCH`` and ``SLEPC_DIR`` of the environment are unset first: CMake would
take that PETSc and build nothing. An install that is loaded is taken off the paths
of the build, which could otherwise take its libraries.

Options
~~~~~~~

``--blas mkl|openblas`` (default: the loaded modulefile's; required without one)
   The BLAS and LAPACK, and the ScaLAPACK. With ``mkl``: MKL's gfortran layer
   (``mkl_gf_lp64``) with MKL's ScaLAPACK and BLACS for Open MPI. With ``openblas``: the
   OpenBLAS that CMake finds, with a ScaLAPACK downloaded. :doc:`blas` explains the choice.
``--threads``, ``--no-threads`` (default: the loaded modulefile's, else ``--threads``)
   Threaded: PETSc and MUMPS with OpenMP (``--with-openmp``), on MKL's threaded layer
   (``mkl_gnu_thread``, with ``--blas mkl``) or on a threaded OpenBLAS (with ``--blas
   openblas``, the OpenBLAS that CMake finds must be its OpenMP or pthreads build). The default
   prefix and build directory get ``-threads``. Sequential: ``mkl_sequential`` (or the OpenBLAS
   found), no OpenMP. A threaded install runs one thread per rank as well as a sequential one
   when the thread variables are 1 (:doc:`threads`).
``--prefix DIR``
   The install directory. Without it, the script asks. Enter takes the default,
   ``INSTALL_ROOT/petsc-slepc/SOCLE_NAME/<version>-complex-<variant>``: the version is that of
   ``external/petsc``, and ``<variant>`` is the BLAS, followed by ``-threads`` when threaded. A
   relative directory is taken from where the script was started. An
   existing PETSc there is overwritten, and the script says so.
``--install-root DIR``
   The directory that holds ``petsc-slepc``, itself the parent of all the installs. Default: the
   one of the loaded modulefile, else ``$PETSC_SLEPC_INSTALL_ROOT`` when that variable is set (a
   scratch or shared filesystem where the home directory is small), else
   ``$HOME/Public/INSTALL``. The version in the install's name (3.25) is read in the
   pinned commit of ``external/petsc``, fetched if it is not there: a new
   PETSc goes into a new directory. When the default comes from ``PETSC_SLEPC_INSTALL_ROOT``,
   the script says so, so that a variable set in a profile is not forgotten.
``--socle-name NAME``
   The name of the toolchain in the default prefix (default: the loaded modulefile's, else
   ``socle7``).
``--build-dir DIR``
   The CMake build directory (default ``build-petsc-<variant>`` in the checkout).
``--packages-dir DIR``
   METIS and ParMETIS from archives downloaded by hand (next section).
``-j N``, ``--jobs N``
   Parallel jobs of PETSc's and SLEPc's builds (default 16).
``-y``, ``--yes``
   Asks nothing: the default install directory without ``--prefix``. An input that is not a
   terminal (a batch job, CI) does the same.
``-n``, ``--dry-run``
   Prints the settings and the commands, runs nothing.

The logs are ``configure-<variant>.log`` and ``build-<variant>.log``, in the directory where the
script was started. PETSc's own configure log is ``<build-dir>/petsc-src/configure.log``.

METIS, ParMETIS and a proxy
~~~~~~~~~~~~~~~~~~~~~~~~~~~

METIS and ParMETIS are always built: they give MUMPS a nested-dissection ordering, which keeps
the factors of large meshes smaller than MUMPS's own orderings do (:doc:`mumps`). PETSc's
configure downloads them from bitbucket.org. Where a proxy blocks bitbucket.org, download the
archives elsewhere and give their directory:

.. code-block:: bash

   wget https://bitbucket.org/petsc/pkg-metis/get/v5.1.0-p12.tar.gz
   wget https://bitbucket.org/petsc/pkg-parmetis/get/v4.0.3-p9.tar.gz
   # optional, PT-Scotch:
   wget https://gitlab.inria.fr/scotch/scotch/-/archive/v7.0.11/scotch-v7.0.11.tar.gz

   tools/build_petsc_slepc.sh --packages-dir <dir>

These are the versions that PETSc 3.25 asks for: METIS v5.1.0-p12, ParMETIS v4.0.3-p9 and
PT-Scotch v7.0.11. The script also takes the names that bitbucket gives a download by commit
(``petsc-pkg-metis-<commit>.tar.gz``, ``petsc-pkg-parmetis-<commit>.tar.gz``) and any
``scotch-*.tar.gz``. The configuration stops with the missing name and its URL when METIS or
ParMETIS is not in the directory; PT-Scotch is optional, and built only when its archive is
there. MUMPS (mumps-solver.org or web.cels.anl.gov) and ScaLAPACK (github.com) are still
downloaded. Without network access on the build node, PETSc takes any downloaded archive the
same way: :ref:`cmake-downloads` lists the CMake side.

.. _modulefiles:

Modulefiles
-----------

The installs and their modulefiles are in one directory, whose ``modulefiles`` goes on the
``MODULEPATH`` once:

.. code-block:: text

   <install root>/petsc-slepc/
     modulefiles/petsc-slepc/socle7/3.25-complex-mkl-threads    a module
     socle7/3.25-complex-mkl-threads/                           its install

A module is ``petsc-slepc/<arch>/<version>-complex-<variant>``: the architecture is the toolchain
(``socle7``), the version that of PETSc, and the variant ``mkl-threads``, ``mkl``,
``openblas-threads`` or ``openblas``. It

* loads the toolchain, CMake and, for ``mkl*``, MKL's modules;
* gives the build script its defaults: ``PETSC_SLEPC_PREFIX`` (the install directory),
  ``PETSC_SLEPC_TOOLCHAIN``, ``PETSC_SLEPC_BLAS`` and ``PETSC_SLEPC_THREADS``;
* sets the environment of the install (:ref:`using-an-install`), with one thread per MPI rank
  (:doc:`threads`).

``LOAD_MODE=build module load ...`` leaves the install out of the environment, to build it: a
former install on the paths could be taken by the new build. Without it, the module does the same
whether the install exists or not, and says at the load when it is not there yet.

``modulefiles/deploy.sh [DEST]`` copies the modulefiles into a directory, by default
``<install root>/petsc-slepc/modulefiles``, and names them after the version of
``external/petsc``. A module finds its install from the place of its file, next to ``DEST``. Deploy
them once per version of PETSc, before or after the build; those of the other versions are kept.
The modulefiles of the checkout have no version, and do not load from there.

Another toolchain is another directory next to ``socle7``: its ``.common`` lists the modules, and it
holds one file per variant, all the same.

The modulefile of another project can load this one, in place of its own lists of MKL modules and
PETSc variables. The project's compiler, when it is not the toolchain's, is loaded after it.

Checking an install
-------------------

The install holds the libraries, the headers and, in ``<prefix>/lib``, petsc4py and slepc4py.

.. code-block:: bash

   P=<prefix>
   grep -E "^(BLASLAPACK_LIB|SCALAPACK_LIB) " $P/lib/petsc/conf/petscvariables
   ldd $P/lib/libpetsc.so | grep -iE "mkl|openblas|scalapack"
   PYTHONPATH=$P/lib python3 -c "from petsc4py import PETSc; from slepc4py import SLEPc; print(PETSc.Sys.getVersion(), PETSc.ScalarType)"
   # (3, 25, ...) <class 'numpy.complex128'>

.. _using-an-install:

Using an install
----------------

The install's modulefile (:ref:`modulefiles`) sets all that a project needs. By hand, a project
finds an install through four variables:

.. code-block:: bash

   export PETSC_DIR=$P PETSC_ARCH= SLEPC_DIR=$P PYTHONPATH=$P/lib:$PYTHONPATH

* ``PETSC_DIR`` and ``SLEPC_DIR`` are the install prefix, which a project's CMake reads
  (:doc:`cmake` describes ``cmake/FindPETSc.cmake`` and ``cmake/FindSLEPc.cmake``);
* ``PETSC_ARCH`` is empty: an install made with ``--prefix`` has no architecture directory, and
  a value left from another PETSc would send CMake elsewhere;
* ``PYTHONPATH`` holds ``<prefix>/lib``, where petsc4py and slepc4py are. At run time the
  libraries must also be on ``LD_LIBRARY_PATH``, unless the project's own install records them,
  and ``PKG_CONFIG_PATH`` can hold ``<prefix>/lib/pkgconfig``.

With an MKL install, the MKL modules (or ``MKLROOT``) must be loaded at run time too: MUMPS
needs MKL's libraries.

New install
-----------

A PETSc install records its prefix and cannot be moved. A new PETSc (a moved submodule),
another toolchain or another BLAS needs a new install: build it in a new directory with the
script, deploy the modulefiles there, check it, then point the projects at it. The former install stays usable until then.
