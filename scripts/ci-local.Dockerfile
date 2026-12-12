# =============================================================================
# The Ubuntu leg of scripts/ci-local.sh (CR-460): the full suite in a
# container, as the ubuntu-latest leg of ci.yml ran it before it left GitHub.
#
# Built with an empty context (`docker build -t craftsman-suite-ubuntu - <
# scripts/ci-local.Dockerfile`): the repository reaches the container as a git
# bundle of the commit under judgement, never as a copy of the working tree.
#
# Pinned by digest, Ubuntu 24.04 and its Python 3.12, the version the removed
# leg set up. PyYAML is pinned as on that leg, ruff as in the lint-python job.
# A tool the suite calls and this image lacks reads as not run in the suite's
# summary, never as a pass.
# =============================================================================
FROM ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391

RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    bash ca-certificates coreutils git jq php-cli python3 python3-pip shellcheck sqlite3 \
 && rm -rf /var/lib/apt/lists/*

# Ubuntu 24.04 marks its Python as externally managed (PEP 668).
RUN python3 -m pip install --no-cache-dir --break-system-packages 'PyYAML==6.0.3' 'ruff==0.16.4'

# The removed GitHub leg ran as an unprivileged user. Under root, a test that
# expects a permission denial fails (tests/core/test-tmpdir-leftovers.sh, an
# unwritable cache), and scripts/ci-local.sh refuses uid 0.
RUN useradd --create-home craftsman
USER craftsman
WORKDIR /home/craftsman
