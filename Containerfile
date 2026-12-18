# SPDX-License-Identifier: BSD-2-Clause
# SPDX-FileCopyrightText: 2026 Aryan Ameri <github@aryan.ameri.coffee>

# Renovate moves these two in one PR and computes the checksum itself; its
# regex needs them adjacent and in this order.
ARG BAIKAL_VERSION=0.13.1
ARG BAIKAL_SHA256=c24875733394dcf4f2f95bb18dac0e9eacc4392082e1960f08122c18304ccd56
ARG RUNTIME_IMAGE=gcr.io/distroless/cc-debian13:nonroot@sha256:147226966a55b5d45e282d5c504872f2b0abcc2ef2a3a7eba44f8e175f872bdd

# Docker Hardened Images' git, by digest, from Docker's own build of
# Debian: of DHI's images, it is the one that ships curl, its
# certificates and the shell this stage runs, and git sits idle. unzip
# is the one package the stage adds, from DHI's own repository alone:
# Debian's sources are deleted first, so apt takes nothing DHI does not
# build, and fails on anything it lacks rather than falling back. It is
# apt.toml's fetch stage, installed by ci's apt-locked at exactly the
# builds apt.lock.json locks for the architecture, every dependency
# included, and nothing more: divbast-apt-lock resolves the lock, and
# Renovate moves apt.toml, the image and the lock in one pull request.
# apt-locked comes from the named build context divbast-ci, the .ci
# checkout, which ci's builds and `just build` pass. The image takes
# nothing from this stage but Baikal's own files and /data.
FROM dhi.io/git:2.47.3-debian13-dev@sha256:633174622aff970269ce7a38a5c381f65873c5db09816eda62c36c09de3e9172 AS fetch
ARG BAIKAL_VERSION
ARG BAIKAL_SHA256
ARG TARGETARCH
# divbast-ci is the named build context ci's builds pass, which hadolint cannot know
# hadolint ignore=DL3022
COPY --from=divbast-ci share/apt-lock/apt-locked /usr/local/bin/
COPY apt.lock.json /tmp/
SHELL ["/bin/bash", "-euo", "pipefail", "-c"]
RUN set -x; \
    rm /etc/apt/sources.list.d/debian.sources; \
    apt-locked install fetch; \
    rm -rf /var/lib/apt/lists/*; \
    curl -fsSL -o /tmp/baikal.zip \
    "https://github.com/sabre-io/Baikal/releases/download/${BAIKAL_VERSION}/baikal-${BAIKAL_VERSION}.zip"; \
    printf '%s  /tmp/baikal.zip\n' "${BAIKAL_SHA256}" > /tmp/baikal.zip.sha256; \
    sha256sum -c /tmp/baikal.zip.sha256; \
    unzip -q /tmp/baikal.zip -d /build; \
    test -f /build/baikal/Core/Distrib.php; \
    test -d /build/baikal/vendor; \
    mkdir -p /data
COPY test/upstream-upgrade-api.sh /tmp/upstream-upgrade-api.sh
RUN /tmp/upstream-upgrade-api.sh /build/baikal

FROM ${RUNTIME_IMAGE}

# The binary divbast/frankenphp builds for this image, by digest. CI
# refuses it unless that repository's own build on main attested it.
COPY --from=ghcr.io/divbast/frankenphp:baikal@sha256:c88b93adf2ff66b605c4d3ae909df171b397f9f4dc3386dd8f12bafcff9cf01f --chmod=0755 /frankenphp /usr/local/bin/frankenphp
COPY --from=fetch --chown=root:root /build/baikal /var/www/baikal
COPY --chown=root:root caddy/Caddyfile /etc/caddy/Caddyfile
COPY --chown=root:root php/baikal.ini /etc/frankenphp/php.d/baikal.ini
COPY --from=fetch --chown=65532:65532 /data /data

# Trailing slashes are mandatory
ENV BAIKAL_PATH_CONFIG=/data/config/ \
    BAIKAL_PATH_SPECIFIC=/data/Specific/ \
    XDG_DATA_HOME=/tmp \
    XDG_CONFIG_HOME=/tmp

COPY --chown=root:root --chmod=0755 rootfs/usr/local/bin/baikal-bootstrap /usr/local/bin/baikal-bootstrap
COPY --chown=root:root rootfs/usr/local/share/baikal-health /usr/local/share/baikal-health
COPY --chown=root:root --chmod=0755 rootfs/usr/local/bin/baikal-health /usr/local/bin/baikal-health

# The licences: this repository's, Baikal's, those of the libraries and
# assets Baikal's release ships in vendor/ and html/res/, and FrankenPHP's.
# The README's "Licences in the image" says which file carries which.
ARG BAIKAL_VERSION
LABEL org.opencontainers.image.source="https://github.com/divbast/baikal-oci-image" \
    org.opencontainers.image.url="https://github.com/divbast/baikal-oci-image" \
    org.opencontainers.image.title="Baikal" \
    org.opencontainers.image.version="${BAIKAL_VERSION}" \
    org.opencontainers.image.licenses="BSD-2-Clause AND GPL-3.0-only AND BSD-3-Clause AND MIT AND OFL-1.1"

EXPOSE 8080 8081
# --timeout must clear baikal-health's own budget: it allows each of its two
# sockets 4s and runs them in sequence, so a listener that accepts and never
# answers costs 8s. A shorter timeout kills the probe mid-flight and records a
# bare engine timeout instead of the probe's own stderr line, and with no shell
# and no access log on :8081 that line is the only diagnostic there is.
HEALTHCHECK --interval=30s --timeout=10s --start-period=60s --retries=3 \
    CMD ["/usr/local/bin/frankenphp", "php-cli", "/usr/local/bin/baikal-health"]
USER 65532:65532
ENTRYPOINT ["/usr/local/bin/frankenphp", "php-cli", "/usr/local/bin/baikal-bootstrap"]
