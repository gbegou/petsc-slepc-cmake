# ------------------------------------------------------------------------------
# petsc-slepc-cmake: builds and installs PETSc and SLEPc (complex scalars, petsc4py and slepc4py,
# MUMPS with METIS and ParMETIS) from the pinned submodules external/petsc and external/slepc.
#
# Two uses:
#   - on its own (the top-level project): builds and installs PETSc and SLEPc into
#     PETSC_SLEPC_PREFIX (tools/build_petsc_slepc.sh drives it, README.md);
#   - as a subdirectory of another project (add_subdirectory): finds an installed PETSc and
#     SLEPc (PETSC_DIR, PETSC_ARCH, SLEPC_DIR), else builds them with that project when
#     PETSC_SLEPC_BUILD is ON. The targets PETSc::PETSc and SLEPc::SLEPc then exist, and
#     PETSC_SLEPC_PYTHONPATH holds the directory of petsc4py and slepc4py.
# ------------------------------------------------------------------------------
cmake_minimum_required(VERSION 3.21 FATAL_ERROR)

if(CMAKE_SOURCE_DIR STREQUAL CMAKE_BINARY_DIR)
  message(FATAL_ERROR "In-source builds not allowed. Create a build/ directory")
endif()

# No language here: C and Fortran are enabled only when PETSc is built (cmake/petsc_slepc_build.cmake),
# so that finding an installed PETSc needs no compiler
project(
  petsc_slepc_cmake VERSION 0.1.0
  DESCRIPTION "PETSc and SLEPc (complex, petsc4py/slepc4py, MUMPS) built with CMake from pinned submodules"
  HOMEPAGE_URL "https://github.com/gbegou/petsc-slepc-cmake"
  LANGUAGES NONE
)

# ------ project_utils (git submodule): the parent's when embedded in a project that has it
if(NOT DEFINED PROJECT_UTILS_CMAKE_DIR)
  if(NOT EXISTS "${PROJECT_SOURCE_DIR}/external/project_utils/cmake/dependency_management.cmake")
    message(FATAL_ERROR "external/project_utils is empty: "
                        "git submodule update --init external/project_utils")
  endif()
  set(PROJECT_UTILS_CMAKE_DIR "${PROJECT_SOURCE_DIR}/external/project_utils/cmake")
endif()
include(${PROJECT_UTILS_CMAKE_DIR}/dependency_management.cmake) # project_find_package
list(APPEND CMAKE_MODULE_PATH "${PROJECT_SOURCE_DIR}/cmake")

# ------ Options
# Top level: the project's purpose is the build. Embedded: an installed PETSc is looked for first.
if(PROJECT_IS_TOP_LEVEL)
  set(_build_default ON)
else()
  set(_build_default OFF)
endif()
option(PETSC_SLEPC_BUILD "Build PETSc and SLEPc from external/ (embedded: when no install is found)" ${_build_default})
option(PETSC_SLEPC_OPENMP "Build PETSc and MUMPS with OpenMP (--with-openmp); the BLAS should be threaded too" OFF)
set(PETSC_SLEPC_PREFIX "" CACHE PATH
  "Install prefix of PETSc and SLEPc (empty: CMAKE_INSTALL_PREFIX if given, else <build>/petsc-install)")
set(PETSC_SLEPC_MAKE_NP 8 CACHE STRING "Parallel jobs of the PETSc and SLEPc builds")
# MUMPS (mumps-solver.org), ScaLAPACK (github.com), METIS and ParMETIS (bitbucket.org): needs
# network access to them. Where bitbucket.org is blocked, PETSC_SLEPC_PACKAGES_DIR gives the
# METIS and ParMETIS archives downloaded by hand.
set(PETSC_SLEPC_DOWNLOADS "--download-mumps;--download-scalapack;--download-metis;--download-parmetis"
  CACHE STRING "Packages PETSc downloads, and other options of PETSc's configure; empty for none")
set(PETSC_SLEPC_PACKAGES_DIR "" CACHE PATH
  "Directory of archives downloaded by hand: METIS and ParMETIS (replace their downloads), PT-Scotch (optional)")

# Python: petsc4py and slepc4py are built for it (the parent's when embedded)
if(NOT Python_EXECUTABLE)
  find_package(Python REQUIRED COMPONENTS Interpreter)
endif()

include(petsc_slepc_build)

set(PETSC_SLEPC_PYTHONPATH "" CACHE INTERNAL "Directory of petsc4py and slepc4py")
set(PETSC_SLEPC_STATUS "" CACHE INTERNAL "How PETSc and SLEPc were found or built")

if(NOT PROJECT_IS_TOP_LEVEL)
  project_find_package(PETSc 3.19)
  if(PETSc_FOUND)
    project_find_package(SLEPc 3.19)
  endif()
endif()

if(PETSc_FOUND AND SLEPc_FOUND)
  set(_pp "")
  foreach(p IN ITEMS "${PETSc_PYTHONPATH}" "${SLEPc_PYTHONPATH}")
    if(p)
      list(APPEND _pp "${p}")
    endif()
  endforeach()
  list(REMOVE_DUPLICATES _pp)
  string(JOIN ":" _pp_str ${_pp})
  set(PETSC_SLEPC_PYTHONPATH "${_pp_str}" CACHE INTERNAL "Directory of petsc4py and slepc4py")
  set(PETSC_SLEPC_STATUS "PETSc ${PETSc_VERSION} (${PETSc_SCALAR_TYPE}) / SLEPc ${SLEPc_VERSION} from ${PETSc_PREFIX}"
      CACHE INTERNAL "How PETSc and SLEPc were found or built")
elseif(PETSC_SLEPC_BUILD)
  petsc_slepc_build()
else()
  set(PETSC_SLEPC_STATUS "not found (set PETSC_DIR, PETSC_ARCH, SLEPC_DIR, or -DPETSC_SLEPC_BUILD=ON)"
      CACHE INTERNAL "How PETSc and SLEPc were found or built")
endif()

message(STATUS "PETSc/SLEPc: ${PETSC_SLEPC_STATUS}")
