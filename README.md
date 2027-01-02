# phpbu Docker

[![Build Status](https://github.com/lufox-digital/phpbu-docker/actions/workflows/build.yml/badge.svg)](https://github.com/lufox-digital/phpbu-docker/actions/workflows/build.yml)
[![Container Tests](https://github.com/lufox-digital/phpbu-docker/actions/workflows/test.yml/badge.svg)](https://github.com/lufox-digital/phpbu-docker/actions/workflows/test.yml)
[![CI](https://github.com/lufox-digital/phpbu-docker/actions/workflows/ci.yml/badge.svg)](https://github.com/lufox-digital/phpbu-docker/actions/workflows/ci.yml)
[![OpenSSF Scorecard](https://api.securityscorecards.dev/projects/github.com/lufox-digital/phpbu-docker/badge)](https://securityscorecards.dev/viewer/?uri=github.com/lufox-digital/phpbu-docker)
[![SLSA 3](https://slsa.dev/images/gh-badge-level3.svg)](https://slsa.dev)
[![License: LGPL-3.0](https://img.shields.io/badge/License-LGPL--3.0-blue.svg)](https://opensource.org/licenses/LGPL-3.0)

Production-ready Docker image for [phpbu](https://github.com/sebastianfeldmann/phpbu) - PHP Backup Utility with comprehensive backup, sync, and cleanup capabilities.

## Image Variants

| Variant | Tag | Download size | Use Case |
|---------|-----|---------------|----------|
| **Minimal** | `latest`, `minimal` | ~77 MB | Database backups only |
| **Full** | `full` | ~94 MB | All sync adapters (S3, SFTP, Azure, etc.) |

```bash
# Minimal (recommended for most use cases)
docker pull ghcr.io/lufox-digital/phpbu-docker:latest

# Full (when you need cloud sync adapters)
docker pull ghcr.io/lufox-digital/phpbu-docker:full
```

## Features

- **PHP 8.6** on minimal Alpine base
- **Multi-architecture** support (amd64, arm64)
- **Pre-configured** for MySQL, PostgreSQL, MongoDB, Redis backups
- **Sync support** for S3, SFTP, Dropbox, Google Drive, Azure (full variant)
- **Container security**:
  - Non-root execution (UID 1000, no login shell)
  - Read-only filesystem compatible
  - Multi-stage build (no build tools in production)
  - Pinned base images for reproducibility
  - PHP hardening (disabled dangerous functions, secure defaults)
- **Supply chain security**:
  - Cosign-signed images with keyless OIDC
  - SBOM (Software Bill of Materials) as signed CycloneDX attestation and inside the image
  - SLSA Build Level 3 provenance attestation
  - Daily vulnerability scanning (Trivy)
  - OpenSSF Scorecard monitoring

## Quick Start

```bash
# Pull the image
docker pull ghcr.io/lufox-digital/phpbu-docker:latest

# Verify signature (optional but recommended)
cosign verify ghcr.io/lufox-digital/phpbu-docker:latest \
  --certificate-identity https://github.com/lufox-digital/.github/.github/workflows/build-container-bake.yml@refs/heads/main \
  --certificate-github-workflow-repository lufox-digital/phpbu-docker \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com

# Run a backup
docker run --rm \
  -v ./backup.json:/config/backup.json:ro \
  -v ./backups:/backups \
  ghcr.io/lufox-digital/phpbu-docker:latest \
  --configuration=/config/backup.json
```

## Architecture

```mermaid
flowchart TB
    subgraph container["phpbu-docker"]
        subgraph components["Components"]
            config["/config<br/>(read-only)"]
            phpbu["phpbu 6.0.x"]
            clients["Backup Clients<br/>mysql, pg, mongo, redis"]
        end

        config --> phpbu
        phpbu --> clients

        subgraph storage["Storage"]
            backups["/backups<br/>(writable volume)"]
        end

        components --> backups
    end

    subgraph security["Security"]
        user["User: phpbu (1000)"]
        shell["Shell: /sbin/nologin"]
        fs["Read-only FS"]
    end

    container -.-> security
```


## Usage

### Basic Backup with JSON Config

Create a `backup.json` configuration file:

```json
{
  "verbose": true,
  "backups": [
    {
      "name": "MySQL Backup",
      "source": {
        "type": "mysqldump",
        "options": {
          "host": "mysql",
          "user": "root",
          "password": "secret",
          "databases": "myapp"
        }
      },
      "target": {
        "dirname": "/backups",
        "filename": "mysql-%Y%m%d-%H%i%s.sql",
        "compress": "gzip"
      }
    }
  ]
}
```

Run the backup:

```bash
docker run --rm \
  -v ./backup.json:/config/backup.json:ro \
  -v ./backups:/backups \
  --network myapp_network \
  ghcr.io/lufox-digital/phpbu-docker:latest \
  --configuration=/config/backup.json
```

### Docker Compose (Recommended)

```yaml
services:
  phpbu:
    image: ghcr.io/lufox-digital/phpbu-docker:latest
    volumes:
      - ./config:/config:ro
      - ./backups:/backups
    environment:
      - TZ=UTC
    # Security hardening
    security_opt:
      - no-new-privileges:true
    read_only: true
    cap_drop:
      - ALL
    tmpfs:
      - /tmp:mode=1777,size=64M,noexec,nosuid,nodev
    depends_on:
      - mysql
    profiles:
      - backup
    command: ["--configuration=/config/backup.json"]

  mysql:
    image: mysql:8
    environment:
      MYSQL_ROOT_PASSWORD: secret
      MYSQL_DATABASE: myapp
    volumes:
      - mysql_data:/var/lib/mysql

volumes:
  mysql_data:
```

Run backup manually:

```bash
docker compose --profile backup run --rm phpbu
```

### Scheduled Backups

For scheduled backups, use the host's cron or a scheduler container:

```bash
# Add to crontab
0 2 * * * docker compose --profile backup run --rm phpbu
```

Or use Ofelia scheduler:

```yaml
services:
  scheduler:
    image: ghcr.io/lufox-digital/ofelia:latest
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock:ro
    labels:
      ofelia.job-run.phpbu.schedule: "0 0 2 * * *"
      ofelia.job-run.phpbu.container: "phpbu"
```

Ofelia can also run phpbu inside a container that stays up (`job-exec`):

```yaml
services:
  backup:
    image: ghcr.io/lufox-digital/phpbu-docker:latest
    restart: unless-stopped
    entrypoint: ["tail", "-f", "/dev/null"]
    volumes:
      - ./config:/config:ro
      - ./backups:/backups
    labels:
      ofelia.enabled: "true"
      ofelia.job-exec.database.schedule: "0 0 2 * * *"
      ofelia.job-exec.database.user: "default"
      ofelia.job-exec.database.command: "/app/docker-entrypoint.sh --configuration=/config/backup.json"

  scheduler:
    image: ghcr.io/lufox-digital/ofelia:latest
    restart: unless-stopped
    # only jobs of this compose project, not of every container on the host
    command: daemon -f label=com.docker.compose.project=${COMPOSE_PROJECT_NAME}
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock:ro
    depends_on:
      - backup
```

- **Path:** `/app/docker-entrypoint.sh` applies `TZ` and starts `/app/vendor/bin/phpbu`. A job that calls the program directly writes file names in UTC. The image has no `/app/phpbu`; a job with that path ends with exit code 127.
- **Entrypoint:** without the `entrypoint` line the container prints the help and exits, and `job-exec` needs a running container.
- **Permissions:** Ofelia runs a `job-exec` as `nobody` unless the job sets a user. The value `default` takes the user of the image, UID 1000, so make the backup directory writable for UID 1000.

After the first scheduled run, check that a backup file exists and that the Ofelia log shows `failed: false`.

### Detecting a Failed Dump

With `"compress": "gzip"`, phpbu pipes `mysqldump` into `gzip`. This image sets `pipefail`, so a dump that fails or breaks off ends the run with a failure. Plain phpbu and older images read only the exit code of `gzip` and report success. A size check catches a dump that is almost empty there, but no dump that breaks off later:

```json
"checks": [
  { "type": "sizemin", "value": "1k" }
]
```

### Exit Code After a Failed Copy, Encryption or Cleanup

In this image phpbu ends with an exit code other than 0 when a copy to another place (`syncs`), an encryption (`crypt`) or a cleanup fails, so a scheduler such as Ofelia reports the job as failed. The finished backup file stays. Plain phpbu ends with 0 in this case and only prints a warning.

The minimal image has no libraries for copies to S3, SFTP and the other targets. Use the full image for a configuration with `syncs`.

### Database Servers Without TLS or With Their Own Certificate

The MariaDB client in the image requires TLS and verifies the certificate of the server. Against a server without TLS it stops with `TLS/SSL error: SSL is required, but the server does not support it`. Against a MySQL 8 server with its generated certificate it stops with `TLS/SSL error: self-signed certificate in certificate chain`. To allow such a server, put a `my.cnf` next to the phpbu configuration and set `MYSQL_HOME` to its directory (`MYSQL_HOME=/config`):

```ini
[client]
skip-ssl-verify-server-cert
```

## Configuration

### Environment Variables

| Variable | Description | Default |
|----------|-------------|---------|
| `TZ` | Sets PHP `date.timezone` at container startup. Affects log timestamps and date-based backup filenames (e.g., `%Y%m%d` patterns). | `UTC` |

> **Note**: `TZ` is not compatible with `read_only: true` because the entrypoint writes
> a PHP config file at startup. For read-only containers, set the timezone at build time
> in a derived Dockerfile instead:
>
> ```dockerfile
> FROM ghcr.io/lufox-digital/phpbu-docker:latest
> RUN printf 'date.timezone = Europe/Berlin\n' > /usr/local/etc/php/conf.d/tz.ini
> ```

### Volume Mounts

| Path | Purpose | Mode |
|------|---------|------|
| `/config` | Configuration files | Read-only |
| `/backups` | Backup output directory | Read-write |

### Supported Backup Sources

| Type | Client | Variant |
|------|--------|---------|
| MySQL/MariaDB | `mysqldump` | minimal, full |
| PostgreSQL | `pg_dump` | minimal, full |
| MongoDB | `mongodump`, `mongorestore` | minimal, full |
| Redis | `redis-cli` | minimal, full |
| Tar archives | `tar` | minimal, full |

### Supported Sync Targets

| Target | PHP Package | Variant |
|--------|-------------|---------|
| Amazon S3 / S3-compatible | `aws/aws-sdk-php` | **full** |
| Google Cloud Storage | `google/cloud-storage` | **full** |
| Azure Blob Storage | `microsoft/azure-storage-blob` | **full** |
| SFTP | `phpseclib/phpseclib` | **full** |
| FTP | `sebastianfeldmann/ftp` | **full** |
| Dropbox | `kunalvarma05/dropbox-php-sdk` | **full** |
| Rsync | system binary | **full** |
| Local/NFS | - | minimal, full |

> **Warning**: phpbu's SFTP sync does not verify the server's host key. Anyone who
> can intercept the connection can impersonate the server and receive the password
> and the backup. Use SFTP only on a network you trust, or use the Rsync target,
> which connects through `ssh` and checks the host key against `known_hosts`.

### Additional Tools (full variant only)

| Tool | Purpose |
|------|---------|
| `rsync` | Rsync sync target |
| `gpg` | Encryption support |
| `ssh` | SFTP/SCP connections |
| `curl` | HTTP operations |

### Supported Cleanup Strategies

| Strategy | Description |
|----------|-------------|
| `capacity` | Keep backups up to specified size |
| `quantity` | Keep N most recent backups |
| `outdated` | Remove backups older than specified time |

## Examples

See the [examples/](examples/) directory:

| Example | Description | Required Variant |
|---------|-------------|------------------|
| [`mysql-backup.json`](examples/mysql-backup.json) | MySQL database backup | `minimal` or `full` |
| [`postgres-backup.json`](examples/postgres-backup.json) | PostgreSQL database backup | `minimal` or `full` |
| [`s3-sync.json`](examples/s3-sync.json) | File backup with S3 sync | **`full`** |

## Building

### Local Build

```bash
# Build minimal variant (development)
docker buildx bake dev

# Build minimal variant for all platforms
docker buildx bake minimal

# Build full variant for all platforms
docker buildx bake full

# Build all variants
docker buildx bake

# Print build configuration
docker buildx bake --print
```

### Development

```bash
# Start development environment
docker compose up -d dev

# Run phpbu with custom config
docker compose run --rm phpbu --configuration=/config/backup.json

# Run tests
docker compose run --rm phpbu --simulate --configuration=/config/backup.json
```

## Security

### Container Security Features

| Feature | Implementation |
|---------|----------------|
| Non-root user | UID 1000, GID 1000 |
| No login shell | `/sbin/nologin` |
| Read-only filesystem | Supported |
| Dropped capabilities | `cap_drop: ALL` |
| No privilege escalation | `no-new-privileges` |
| Minimal base image | Alpine Linux |
| No build tools | Multi-stage build |

### Supply Chain Security

| Feature | Tool |
|---------|------|
| Image signing | Cosign (keyless OIDC) |
| SBOM | CycloneDX attestation (Composer lock file plus Syft scan), SPDX inside the image |
| Provenance | SLSA Build Level 3 |
| Vulnerability scanning | Trivy |
| Secrets detection | Gitleaks |
| Dependency updates | Dependabot, Renovate |
| Scorecard monitoring | OpenSSF Scorecard |

### Verify Image Signature

A shared workflow of the organization builds and signs the images. The certificate
names that workflow as identity and this repository as source, so the commands
check both.

```bash
# Verify signature
cosign verify ghcr.io/lufox-digital/phpbu-docker:latest \
  --certificate-identity https://github.com/lufox-digital/.github/.github/workflows/build-container-bake.yml@refs/heads/main \
  --certificate-github-workflow-repository lufox-digital/phpbu-docker \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com

# Verify and download the CycloneDX SBOM (packages of the linux/amd64 image)
cosign verify-attestation ghcr.io/lufox-digital/phpbu-docker:latest --type cyclonedx \
  --certificate-identity https://github.com/lufox-digital/.github/.github/workflows/build-container-bake.yml@refs/heads/main \
  --certificate-github-workflow-repository lufox-digital/phpbu-docker \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com > attestation.json &&
  jq '.payload | @base64d | fromjson | .predicate' attestation.json > sbom.cdx.json

# Download the SPDX SBOM (in-image BuildKit attestation, one document per platform)
docker buildx imagetools inspect ghcr.io/lufox-digital/phpbu-docker:latest \
  --format '{{ json .SBOM }}' > sbom.spdx.json

# Show provenance (in-image BuildKit attestation, one document per platform)
docker buildx imagetools inspect ghcr.io/lufox-digital/phpbu-docker:latest \
  --format '{{ json .Provenance }}' > provenance.json
```

See [SECURITY.md](SECURITY.md) for vulnerability reporting.

## Image Tags

Tags are based on **phpbu version** and **variant**:

### Minimal Variant (default)

| Tag | Description |
|-----|-------------|
| `latest` | Latest minimal build |
| `minimal` | Alias for latest minimal |
| `6`, `6-minimal` | Latest phpbu 6.x (minimal) |
| `6.0`, `6.0-minimal` | Latest phpbu 6.0.x (minimal) |
| `6.0.30`, `6.0.30-minimal` | Specific phpbu version (minimal) |
| `6.0.30-2026-01-22` | Version + build date (immutable) |
| `6.0.30-abc1234` | Version + git SHA (immutable) |

### Full Variant

| Tag | Description |
|-----|-------------|
| `full` | Latest full build |
| `6-full` | Latest phpbu 6.x (full) |
| `6.0-full` | Latest phpbu 6.0.x (full) |
| `6.0.30-full` | Specific version (full) |
| `6.0.30-full-2026-01-22` | Version + build date (immutable) |
| `6.0.30-full-abc1234` | Version + git SHA (immutable) |

**Recommendation**: Use immutable tags (`6.0.30-2026-01-22` or `6.0.30-full-abc1234`) for reproducible deployments.

## Releases and Versions

The repository uses two version numbers:

| Number | Example | What it counts | Where it appears |
|--------|---------|----------------|------------------|
| Image release | `v1.0.0` | Changes to the image: PHP, system packages, PHP dependencies, sync adapters, entrypoint | Git tag, [GitHub Releases](https://github.com/lufox-digital/phpbu-docker/releases) |
| phpbu version | `6.0.33` | The phpbu release inside the image | Image tags (see above) |

A push to `main` that changes `Dockerfile`, `app/` or `docker-bake.hcl` publishes the next image release automatically; commits typed `docs`, `ci`, `test` or `style` do not count. A breaking change raises the major version, a `feat` commit the minor version, and every other image change the patch version. Changes to CI or documentation publish no release, and neither does the weekly rebuild that only picks up Alpine package updates.

Each release title names both numbers, for example "v1.0.0 — phpbu 6.0.33, PHP 8.6.0". The release lists the commits that changed the image and the immutable tags of exactly that build. To be notified, watch the repository with *Custom → Releases*.

## Architecture Support

| Platform | Status |
|----------|--------|
| `linux/amd64` | ✅ Full support |
| `linux/arm64` | ✅ Full support |

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines.

### Development Setup

```bash
# Clone repository
git clone https://github.com/lufox-digital/phpbu-docker.git
cd phpbu-docker

# Install pre-commit hooks
pip install pre-commit
pre-commit install

# Build and test
docker buildx bake dev
docker run --rm phpbu:dev --version
```

## License

This project is licensed under the LGPL-3.0 License - see the [LICENSE](LICENSE) file for details.

phpbu itself is created by [Sebastian Feldmann](https://github.com/sebastianfeldmann) and licensed under the BSD-3-Clause license.

## Links

- [phpbu on GitHub](https://github.com/sebastianfeldmann/phpbu)
- [Container Registry](https://ghcr.io/lufox-digital/phpbu-docker)
- [Security Scorecard](https://securityscorecards.dev/viewer/?uri=github.com/lufox-digital/phpbu-docker)
