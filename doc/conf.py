"""Sphinx configuration of the petsc-slepc-cmake documentation."""

project = "petsc-slepc-cmake"
author = "Guillaume Bégou"
copyright = "2026, Guillaume Bégou"

extensions = ["sphinx.ext.mathjax"]
exclude_patterns = ["_build"]
html_theme = "furo"
html_title = "petsc-slepc-cmake"
html_static_path = ["_static"]
