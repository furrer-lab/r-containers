#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# SPDX-FileCopyrightText: Copyright 2026 Jonas I. Liechti <j-i-l@t4d.ch>

# Install INLA from the maintainer-provided GitHub mirror.
#
# The website repository (inla.r-inla-download.org) is protected by a
# Cloudflare challenge for cloud runners. The INLA maintainers provide
# r-inla/install for installing the R package from within R; the matching
# binary is downloaded from the official GitHub release by
# inla.stiles.install().
#
# Requirements (must be set up by the Dockerfile before running this script):
#   - R is on PATH
#   - .Library is writable
#   - CRAN mirror is configured in Rprofile / Rprofile.site
#   - pak is installed (the R-hub bases provide it)
set -euo pipefail

echo ">>> Verifying .Library is writable"
R -e "if (file.access(.Library, 2) != 0) stop('.Library is not writable: ', .Library)"

echo ">>> Verifying CRAN mirror is configured"
R -e "if (is.null(getOption('repos')['CRAN']) || getOption('repos')['CRAN'] == '@CRAN@') stop('CRAN mirror not configured. Set it up in the Dockerfile before running this script.')"

echo ">>> Installing INLA from r-inla/install"
Rscript --vanilla - <<'RSCRIPT'
if (!requireNamespace("pak", quietly = TRUE)) {
  stop("pak is required to install INLA")
}

pak::pkg_install("r-inla/install", lib = .Library)
if (!requireNamespace("INLA", quietly = TRUE)) {
  stop("Failed to install INLA from r-inla/install")
}

version <- as.character(utils::packageVersion("INLA"))
binary_dir <- file.path(.Library, "INLA", "bin", paste0("Version_", version))
message(">>> Installing INLA ", version, " binary into ", binary_dir)
INLA::inla.stiles.install(dir = binary_dir)
RSCRIPT

echo ">>> Smoke-testing INLA binary (fails build if the binary cannot run)"
Rscript --vanilla - <<'RSCRIPT'
library(INLA)
set.seed(1)
d <- data.frame(y = rnorm(100), x = rnorm(100))
m <- inla(y ~ x, data = d, family = "gaussian")
if (is.null(m$summary.fixed)) {
  stop("INLA smoke test failed: inla() returned no results (binary mismatch?)")
}
cat(">>> INLA smoke test passed (INLA", as.character(packageVersion("INLA")), ")\n")
RSCRIPT

# The smoke test above runs INLA as root. Open up the INLA bin tree so the
# image can be consumed with --user 1001.
INLA_BIN=$(R -s -e 'cat(system.file("bin", package = "INLA"))')
chmod -R a+rX "$INLA_BIN"

echo ">>> INLA installation complete"
