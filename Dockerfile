# syntax=docker/dockerfile:1.29
#########################################
# Build stage - mongodump and mongorestore from source
# Alpine ships version 100.14.1, whose Go modules have known vulnerabilities.
# Remove this stage and install mongodb-tools again as soon as the Alpine
# package has version 100.20.1 or newer.
FROM --platform=$BUILDPLATFORM golang:1.27-alpine@sha256:8a75a689dd0c842764e6df05ff6d8a06fd2c2824f3668352f747bef28e6b39fa AS mongo-tools

ARG MONGO_TOOLS_VERSION=100.20.1
ARG MONGO_TOOLS_COMMIT=99fd6bc7140e31e0287a9b4ef7e03194d834c7f0
ARG TARGETOS TARGETARCH

ADD --checksum=${MONGO_TOOLS_COMMIT} https://github.com/mongodb/mongo-tools.git#${MONGO_TOOLS_VERSION} /src
WORKDIR /src

# The repository holds all modules in vendor/, so the build needs no network.
RUN --network=none for tool in mongodump mongorestore; do \
        CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build \
            -mod=vendor -trimpath \
            -ldflags "-s -w -X main.VersionStr=${MONGO_TOOLS_VERSION} -X main.GitCommit=${MONGO_TOOLS_COMMIT}" \
            -o "/out/$tool" "./$tool/main" || exit 1; \
    done

#########################################
# Base stage - minimal runtime dependencies
# Pin to digest for supply chain security (renovate will update)
FROM php:8.6-alpine@sha256:f8de47c5fe9444c5f58d92e16955465c31a6fe7667e0324eaf6d72ac8e54905a AS base

# Security: Create non-root user early
RUN addgroup -g 1000 phpbu && \
    adduser -D -u 1000 -G phpbu -s /sbin/nologin phpbu

# Install runtime dependencies only
# Note: redis package includes redis-cli for Redis backups
# mariadb-connector-c holds the login plugin for MySQL 8 (caching_sha2_password)
# hadolint ignore=DL3018
RUN apk --no-cache --update upgrade && \
    apk --no-cache add \
        mysql-client \
        mariadb-connector-c \
        postgresql-client \
        redis \
        ca-certificates \
        tzdata && \
    # Remove apk cache, temp files, and unnecessary files
    rm -rf /var/cache/apk/* /tmp/* /root/.cache /var/log/*

COPY --from=mongo-tools /out/ /usr/local/bin/

WORKDIR /app

#########################################
# Base-full stage - additional tools for full variant
FROM base AS base-full

# Additional tools for sync adapters and encryption
# hadolint ignore=DL3018
RUN apk --no-cache add \
        rsync \
        gnupg \
        openssh-client \
        curl && \
    rm -rf /var/cache/apk/* /tmp/*

# Install PHP FTP extension for FTP sync adapter
RUN docker-php-ext-install ftp

#########################################
# Build stage - compile dependencies (minimal)
FROM base AS build-minimal

# Composer in build stage only (not in final image)
ENV COMPOSER_ALLOW_SUPERUSER=1 \
    COMPOSER_HOME=/tmp/composer

# Install Composer from official image (pinned for reproducibility)
COPY --from=composer:2@sha256:e9b7acaf51666397cca0df2e570b7e1bf01a3bb8154737244025b6e215baaa0e /usr/bin/composer /usr/bin/composer

# Copy dependency files first (layer caching)
COPY --chown=phpbu:phpbu app/composer.json app/composer.lock ./

# Install dependencies with optimization
RUN composer install \
    --no-ansi \
    --no-dev \
    --no-interaction \
    --no-scripts \
    --prefer-dist \
    --optimize-autoloader \
    --classmap-authoritative && \
    # Clean up composer cache
    rm -rf /tmp/composer

# phpbu ends with exit code 0 when the backup file exists, also after a failed
# copy, encryption or cleanup. A scheduler reads only the exit code, so these
# failures count here too.
# The grep ends the build when an update changes the line.
# hadolint ignore=SC2016
RUN cmd=vendor/phpbu/phpbu/src/Cmd.php && \
    sed -i 's/if (\$result->wasSuccessful()) {/if ($result->wasSuccessful() \&\& $result->noneFailed()) {/' "$cmd" && \
    grep -qF 'if ($result->wasSuccessful() && $result->noneFailed()) {' "$cmd"

# phpbu pipes a database dump into the compressor. Without pipefail the exit
# code is the one of the compressor, and a dump that breaks off passes as a
# good backup. The library has the switch, but phpbu never sets it.
# The grep ends the build when an update changes the line.
# hadolint ignore=SC2016
RUN cli=vendor/sebastianfeldmann/cli/src/CommandLine.php && \
    sed -i 's/private \$pipeFail = false;/private $pipeFail = true;/' "$cli" && \
    grep -qF 'private $pipeFail = true;' "$cli"

#########################################
# Build stage - compile dependencies (full)
FROM base-full AS build-full

# Composer in build stage only (not in final image)
ENV COMPOSER_ALLOW_SUPERUSER=1 \
    COMPOSER_HOME=/tmp/composer

# Note: PHP FTP extension already installed in base-full stage

# Install Composer from official image (pinned for reproducibility)
COPY --from=composer:2@sha256:e9b7acaf51666397cca0df2e570b7e1bf01a3bb8154737244025b6e215baaa0e /usr/bin/composer /usr/bin/composer

# Copy full variant dependency files
COPY --chown=phpbu:phpbu app/full/composer.json ./composer.json
COPY --chown=phpbu:phpbu app/full/composer.lock ./composer.lock

# Install dependencies with optimization
RUN composer install \
    --no-ansi \
    --no-dev \
    --no-interaction \
    --no-scripts \
    --prefer-dist \
    --optimize-autoloader \
    --classmap-authoritative && \
    # Clean up composer cache
    rm -rf /tmp/composer

# phpbu ends with exit code 0 when the backup file exists, also after a failed
# copy, encryption or cleanup. A scheduler reads only the exit code, so these
# failures count here too.
# The grep ends the build when an update changes the line.
# hadolint ignore=SC2016
RUN cmd=vendor/phpbu/phpbu/src/Cmd.php && \
    sed -i 's/if (\$result->wasSuccessful()) {/if ($result->wasSuccessful() \&\& $result->noneFailed()) {/' "$cmd" && \
    grep -qF 'if ($result->wasSuccessful() && $result->noneFailed()) {' "$cmd"

# phpbu pipes a database dump into the compressor. Without pipefail the exit
# code is the one of the compressor, and a dump that breaks off passes as a
# good backup. The library has the switch, but phpbu never sets it.
# The grep ends the build when an update changes the line.
# hadolint ignore=SC2016
RUN cli=vendor/sebastianfeldmann/cli/src/CommandLine.php && \
    sed -i 's/private \$pipeFail = false;/private $pipeFail = true;/' "$cli" && \
    grep -qF 'private $pipeFail = true;' "$cli"

#########################################
# Final stage - minimal production image
FROM base AS minimal

# PHP security hardening
COPY app/php-hardening.ini /usr/local/etc/php/conf.d/99-hardening.ini

# OCI image labels
LABEL org.opencontainers.image.title="phpbu-docker" \
      org.opencontainers.image.description="PHP Backup Utility Docker Image (minimal)" \
      org.opencontainers.image.vendor="Lufox Digital GmbH" \
      org.opencontainers.image.source="https://github.com/lufox-digital/phpbu-docker" \
      org.opencontainers.image.documentation="https://github.com/lufox-digital/phpbu-docker#readme" \
      org.opencontainers.image.licenses="LGPL-3.0" \
      org.opencontainers.image.base.name="docker.io/library/php:8.6-alpine" \
      org.opencontainers.image.variant="minimal"

# Copy built application from build stage
COPY --from=build-minimal --chown=phpbu:phpbu /app /app

# Copy entrypoint script (not in build stage, must be copied separately)
COPY --chmod=755 --chown=phpbu:phpbu app/docker-entrypoint.sh /app/docker-entrypoint.sh

# Create directories with correct permissions
# tz.ini owned by phpbu so entrypoint can set timezone from TZ env var
RUN mkdir -p /backups && chown phpbu:phpbu /backups && \
    touch /usr/local/etc/php/conf.d/tz.ini && chown phpbu:phpbu /usr/local/etc/php/conf.d/tz.ini

# Security: Switch to non-root user
USER phpbu

# Volumes for config and backup output
VOLUME ["/backups"]

# Healthcheck - verify phpbu is functional
HEALTHCHECK --interval=60s --timeout=10s --start-period=5s --retries=3 \
    CMD ["/app/vendor/bin/phpbu", "--version"]

ENTRYPOINT ["/app/docker-entrypoint.sh"]
CMD ["--help"]

#########################################
# Final stage - full production image
FROM base-full AS full

# PHP security hardening
COPY app/php-hardening.ini /usr/local/etc/php/conf.d/99-hardening.ini

# OCI image labels
LABEL org.opencontainers.image.title="phpbu-docker" \
      org.opencontainers.image.description="PHP Backup Utility Docker Image (full - all sync adapters)" \
      org.opencontainers.image.vendor="Lufox Digital GmbH" \
      org.opencontainers.image.source="https://github.com/lufox-digital/phpbu-docker" \
      org.opencontainers.image.documentation="https://github.com/lufox-digital/phpbu-docker#readme" \
      org.opencontainers.image.licenses="LGPL-3.0" \
      org.opencontainers.image.base.name="docker.io/library/php:8.6-alpine" \
      org.opencontainers.image.variant="full"

# Copy built application from build stage
COPY --from=build-full --chown=phpbu:phpbu /app /app

# Copy entrypoint script (not in build stage, must be copied separately)
COPY --chmod=755 --chown=phpbu:phpbu app/docker-entrypoint.sh /app/docker-entrypoint.sh

# Create directories with correct permissions
# tz.ini owned by phpbu so entrypoint can set timezone from TZ env var
RUN mkdir -p /backups && chown phpbu:phpbu /backups && \
    touch /usr/local/etc/php/conf.d/tz.ini && chown phpbu:phpbu /usr/local/etc/php/conf.d/tz.ini

# Security: Switch to non-root user
USER phpbu

# Volumes for config and backup output
VOLUME ["/backups"]

# Healthcheck - verify phpbu is functional
HEALTHCHECK --interval=60s --timeout=10s --start-period=5s --retries=3 \
    CMD ["/app/vendor/bin/phpbu", "--version"]

ENTRYPOINT ["/app/docker-entrypoint.sh"]
CMD ["--help"]
