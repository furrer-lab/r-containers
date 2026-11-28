#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# SPDX-FileCopyrightText: Copyright 2026 Jonas I. Liechti <j-i-l@t4d.ch>

# Install INLA into .Library using the official INLA repository.
#
# The official installation method is install.packages() with the INLA
# repository added to the CRAN repositories. Stable is tried first, then
# testing as a fallback.
#
# Requirements (must be set up by the Dockerfile before running this script):
#   - R is on PATH
#   - .Library is writable
#   - CRAN mirror is configured in Rprofile / Rprofile.site
set -euo pipefail

echo ">>> Verifying .Library is writable"
R -e "if (file.access(.Library, 2) != 0) stop('.Library is not writable: ', .Library)"

echo ">>> Verifying CRAN mirror is configured"
R -e "if (is.null(getOption('repos')['CRAN']) || getOption('repos')['CRAN'] == '@CRAN@') stop('CRAN mirror not configured. Set it up in the Dockerfile before running this script.')"

echo ">>> Installing INLA with the official INLA repository"
Rscript --vanilla - <<'RSCRIPT'
repos <- c(
  getOption("repos"),
  inlabruorg = "https://inlabru-org.r-universe.dev"
)

install_inla <- function(inla_repo) {
  repos[["INLA"]] <- inla_repo
  tryCatch(
    install.packages("INLA", lib = .Library, repos = repos, dep = TRUE),
    error = function(e) message("INLA install error: ", conditionMessage(e))
  )
  requireNamespace("INLA", quietly = TRUE)
}

if (!install_inla("https://inla.r-inla-download.org/R/stable")) {
  message(">>> INLA stable install failed; trying testing")
  unlink(file.path(.Library, "INLA"), recursive = TRUE)
  if (!install_inla("https://inla.r-inla-download.org/R/testing")) {
    stop("Failed to install INLA from stable or testing")
  }
  message(">>> INLA installed successfully from testing.")
} else {
  message(">>> INLA installed successfully from stable.")
}
RSCRIPT

echo ">>> Smoke-testing INLA binary (fails build if inla.mkl cannot run)"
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

# The smoke test above runs INLA as root, which materializes the runtime
# wrapper (inla.mkl.run) in the package directory owner-executable only.
# Images are consumed with --user 1001, so open up the INLA bin tree.
INLA_BIN=$(R -s -e 'cat(system.file("bin", package = "INLA"))')
chmod -R a+rX "$INLA_BIN"

echo ">>> INLA installation complete"
