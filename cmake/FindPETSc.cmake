# ------------------------------------------------------------------------------
# FindPETSc
# ------------------------------------------------------------------------------
# Locate an installed PETSc through its pkg-config file.
#
# Hints (CMake or environment variables): PETSC_DIR, PETSC_ARCH, PETSc_ROOT.
# Searched: $PETSC_DIR/$PETSC_ARCH/lib/pkgconfig, $PETSC_DIR/lib/pkgconfig, then
# the default pkg-config path (e.g. Debian's libpetsc-*-dev packages).
#
# Result variables:
#   PETSc_FOUND, PETSc_VERSION, PETSc_PREFIX (install prefix / arch dir)
#   PETSc_SCALAR_TYPE  "complex" | "real"   (read from petscconf.h)
#   PETSc_PYTHONPATH   directory holding petsc4py when it was built with PETSc (may be empty)
# Imported target:
#   PETSc::PETSc
# ------------------------------------------------------------------------------
find_package(PkgConfig QUIET)

set(_petsc_dir  "${PETSC_DIR}")
set(_petsc_arch "${PETSC_ARCH}")
if(NOT _petsc_dir AND DEFINED ENV{PETSC_DIR})
  set(_petsc_dir "$ENV{PETSC_DIR}")
endif()
if(NOT _petsc_arch AND DEFINED ENV{PETSC_ARCH})
  set(_petsc_arch "$ENV{PETSC_ARCH}")
endif()

set(_petsc_pc_dirs "")
foreach(root IN ITEMS "${PETSc_ROOT}" "${_petsc_dir}/${_petsc_arch}" "${_petsc_dir}")
  if(root AND EXISTS "${root}/lib/pkgconfig")
    list(APPEND _petsc_pc_dirs "${root}/lib/pkgconfig")
  endif()
endforeach()

if(PKG_CONFIG_FOUND)
  set(_saved_pc_path "$ENV{PKG_CONFIG_PATH}")
  string(JOIN ":" _pc_path ${_petsc_pc_dirs} "$ENV{PKG_CONFIG_PATH}")
  set(ENV{PKG_CONFIG_PATH} "${_pc_path}")
  pkg_check_modules(PC_PETSC QUIET IMPORTED_TARGET GLOBAL PETSc)
  if(NOT PC_PETSC_FOUND)
    pkg_check_modules(PC_PETSC QUIET IMPORTED_TARGET GLOBAL petsc)
  endif()
  set(ENV{PKG_CONFIG_PATH} "${_saved_pc_path}")
endif()

if(PC_PETSC_FOUND)
  set(PETSc_VERSION "${PC_PETSC_VERSION}")
  set(PETSc_PREFIX "${PC_PETSC_PREFIX}")
  find_file(PETSc_CONF_H petscconf.h HINTS ${PC_PETSC_INCLUDE_DIRS} "${PC_PETSC_PREFIX}/include" NO_DEFAULT_PATH)
  set(PETSc_SCALAR_TYPE "real")
  if(PETSc_CONF_H)
    file(STRINGS "${PETSc_CONF_H}" _complex REGEX "^#define PETSC_USE_COMPLEX 1")
    if(_complex)
      set(PETSc_SCALAR_TYPE "complex")
    endif()
  endif()
  set(PETSc_PYTHONPATH "")
  foreach(cand IN ITEMS "${PETSc_PREFIX}/lib" "${PETSc_PREFIX}/lib/python${Python_VERSION_MAJOR}.${Python_VERSION_MINOR}/site-packages")
    if(EXISTS "${cand}/petsc4py/__init__.py")
      set(PETSc_PYTHONPATH "${cand}")
    endif()
  endforeach()
  if(NOT TARGET PETSc::PETSc)
    add_library(PETSc::PETSc ALIAS PkgConfig::PC_PETSC)
  endif()
endif()

include(FindPackageHandleStandardArgs)
find_package_handle_standard_args(PETSc
  REQUIRED_VARS PC_PETSC_FOUND PETSc_PREFIX
  VERSION_VAR PETSc_VERSION)
