#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# SPDX-FileCopyrightText: Copyright 2026 Jonas I. Liechti <j-i-l@t4d.ch>

# Install INLA into .Library, with stable -> testing fallback.
#
# The official INLA server (inla.r-inla-download.org) can be intermittently
# unreachable, so we try the testing repo as a fallback if stable fails.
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

USER_AGENT="Mozilla/5.0 (Windows NT 10.0; Win64; x64)"

install_inla_from_repo() {
  local repo_tag=$1
  local inla_repo="https://inla.r-inla-download.org/R/${repo_tag}/src/contrib"
  local inla_version
  local packages_file

  echo ">>> Trying INLA from ${repo_tag} ..."
  packages_file=$(mktemp)
  local attempt
  for attempt in 1 2 3; do
    if curl -fsSL \
      --compressed \
      --retry 5 \
      --retry-delay 2 \
      --retry-all-errors \
      --connect-timeout 30 \
      --max-time 120 \
      -A "$USER_AGENT" \
      -o "$packages_file" \
      "$inla_repo/PACKAGES"; then
      if grep -q '^Package: INLA' "$packages_file"; then
        break
      fi
      echo "Downloaded INLA index from ${repo_tag} does not contain INLA (attempt ${attempt})."
      echo "First lines:"
      sed -n '1,5p' "$packages_file"
      echo "Size: $(wc -c < "$packages_file") bytes"
    else
      echo "Failed to fetch the INLA package index from ${repo_tag} (attempt ${attempt})."
    fi
    if [ "$attempt" -lt 3 ]; then
      sleep 2
    fi
  done

  if ! grep -q '^Package: INLA' "$packages_file"; then
    echo "INLA package index from ${repo_tag} is unavailable or invalid."
    rm -f "$packages_file"
    return 1
  fi

  inla_version=$(awk '
    /^Package:/ { sub(/\r$/, "", $2); pkg=$2 }
    pkg=="INLA" && /^Version:/ { sub(/\r$/, "", $2); print $2 }
  ' "$packages_file" | sort -V | tail -n 1)
  rm -f "$packages_file"

  if [ -z "$inla_version" ]; then
    echo "INLA package index from ${repo_tag} did not contain a version."
    return 1
  fi

  echo ">>> Found highest INLA version: ${inla_version} in ${repo_tag}. Downloading..."
  rm -f /tmp/INLA.tar.gz
  if ! curl -fsSL \
    --retry 5 \
    --retry-delay 2 \
    --retry-all-errors \
    --connect-timeout 30 \
    --max-time 300 \
    -A "$USER_AGENT" \
    -o /tmp/INLA.tar.gz \
    "$inla_repo/INLA_${inla_version}.tar.gz"; then
    echo "Failed to download INLA ${inla_version} from ${repo_tag}."
    rm -f /tmp/INLA.tar.gz
    return 1
  fi

  if [ ! -s /tmp/INLA.tar.gz ]; then
    echo "Failed to download INLA tarball from ${repo_tag}."
    return 1
  fi

  echo ">>> Installing INLA and dependencies from local tarball..."
  Rscript --vanilla - <<'RSCRIPT'
if (!requireNamespace("remotes", quietly = TRUE)) {
  install.packages("remotes", lib = .Library,
                   repos = "https://cloud.r-project.org/")
}

repos <- c(
  CRAN = "https://cloud.r-project.org/",
  INLA = "https://inlabru-org.r-universe.dev/"
)

inla_dir <- tempfile("INLA-")
dir.create(inla_dir)
on.exit(unlink(inla_dir, recursive = TRUE), add = TRUE)
utils::untar("/tmp/INLA.tar.gz", exdir = inla_dir)

message(">>> Installing INLA dependency chain")
remotes::install_deps(
  file.path(inla_dir, "INLA"),
  dependencies = NA,
  upgrade = "never",
  lib = .Library,
  repos = repos
)

message(">>> Installing INLA without re-resolving dependencies")
remotes::install_local(
  "/tmp/INLA.tar.gz",
  lib = .Library,
  dependencies = FALSE,
  upgrade = "never",
  build = FALSE,
  repos = repos
)

if (!requireNamespace("INLA", quietly = TRUE)) {
  stop("INLA not loadable after local install")
}
RSCRIPT
}

if install_inla_from_repo stable; then
  echo ">>> INLA installed successfully from stable."
elif install_inla_from_repo testing; then
  echo ">>> INLA installed successfully from testing."
else
  echo "ERROR: Failed to install INLA from any source."
  exit 1
fi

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
