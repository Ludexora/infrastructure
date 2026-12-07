# Ludexora implementation report

> Historical snapshot. Use [the EC2 runbook](aws-ec2.md) and [CI/CD](cicd.md) for current production instructions.

## 1. Executive summary

The three application repositories remain independent. Each now has its own production Dockerfile, ignore file, CI/deployment workflow, security configuration, and regression tests. Shared Compose, Nginx, MySQL initialization, backups, deployment locking, and operations documentation live in the separate, non-Git `infrastructure/` directory.

No commit, push, AWS request, production deployment, real-data migration, or destructive volume operation was performed.

## 2. Problems fixed

- RAG endpoints previously lacked consistent inbound service authentication, user propagation, request bounds, rebuild locking, and distinct liveness/readiness behavior.
- Chat service endpoints trusted session identifiers without consistently constraining queries to the authenticated user. Chat messages could also be persisted twice.
- Admin internal APIs and RAG maintenance calls lacked a consistent service credential boundary.
- Admin PDF import resolved an uploaded file through the wrong storage path and did not fail clearly when `pdftotext`, Anthropic configuration, or provider responses failed.
- Production seeding allowed an insecure default admin account.
- Internal clients assumed localhost/public URLs and had unsafe retry behavior for writes.
- The chat profile routes and navigation/login targets were stale.
- PHP and Python lock sets contained security advisories. The final Composer and installed Python audits report no known vulnerabilities (PyTorch's `+cpu` local-version wheel is not recognized by the advisory tool, but is pinned to the current CPU release).

## 3. Security improvements

RAG uses constant-time bearer-token validation, requires authenticated user context on user-scoped calls, protects rebuild operations, rate-limits questions, bounds request lengths, disables API docs in production, avoids prompt logging, and explicitly treats retrieved text as untrusted. Admin internal routes use service-token middleware while the intended public read API remains public. Chat service calls require both the token and propagated user identity, and every session/history mutation is ownership-scoped. Secure-cookie and trusted-proxy production settings are supplied by Compose.

CI now includes dependency audits. Secrets are represented only by placeholders. Separate tokens are supported for RAG inbound access and RAG-to-Admin access; production operators should rotate them independently.

## 4. Repository changes

### `legal_rag`

Added `Dockerfile`, `.dockerignore`, `.env.example`, `security.py`, security tests, and `.github/workflows/ci-deploy.yml`. Updated the FastAPI entrypoint, configuration, service client, LLM prompt boundary, and fully pinned CPU dependency set.

### `legal_admin`

Added a production Docker build, Apache/PHP resource configuration, entrypoint, service-auth middleware, security tests, and CI/deployment workflow. Updated internal routes, trusted proxies, service settings, RAG maintenance calls, PDF import, production seeding, Composer manifests/locks, and the root-route test.

### `Labor_law`

Added a production Docker build, Apache/PHP resource configuration, entrypoint, service-auth tests, and CI/deployment workflow. Updated service-token middleware/client, user ownership enforcement, persistence flow, rate limits, profile routes, navigation/login redirects, trusted proxies, and Composer manifests/locks.

### Shared infrastructure

Added base/development/production Compose files, MySQL database initialization, Nginx templates, deploy/index/backup/restore scripts, environment template, and operations/AWS/CI/privacy documentation.

## 5. Final architecture

Nginx is the only public application entrypoint. It proxies the public Chat and Admin HTTP containers. RAG and MySQL have no production host ports. One MySQL 8.4 server contains `ludexora_admin` and `ludexora_chat`, each with a distinct restricted user. All service calls use the private Compose network. Admin and Chat use bounded Apache prefork pools (12 request workers each); RAG uses one Uvicorn worker and two CPU math threads.

## 6. Runtime versions

- PHP `8.3.21`, Composer `2.8.9`, Node `22.15.0`
- Python `3.11.12`, Uvicorn `0.55.0`, CPU PyTorch `2.15.0+cpu`
- MySQL `8.4.5`, Nginx `1.28.0-alpine3.21`

These are explicit x86_64-compatible versions. Node and Composer exist only in build stages. Apache/mod_php was retained to minimize architectural change; the equivalent worker limit is enforced through prefork configuration rather than PHP-FPM.

## 7. Environment variables

Shared deployment variables: `COMPOSE_PROJECT_NAME`, `ADMIN_IMAGE`, `CHAT_IMAGE`, `RAG_IMAGE`, `ADMIN_DOMAIN`, `CHAT_DOMAIN`, `LETSENCRYPT_EMAIL`, `MYSQL_ROOT_PASSWORD`, `ADMIN_DB_NAME`, `ADMIN_DB_USER`, `ADMIN_DB_PASSWORD`, `CHAT_DB_NAME`, `CHAT_DB_USER`, `CHAT_DB_PASSWORD`, `ADMIN_APP_KEY`, `CHAT_APP_KEY`, `ADMIN_API_TOKEN`, `RAG_INBOUND_TOKEN`, `ANTHROPIC_API_KEY`, `GROQ_API_KEY`, `GEMINI_API_KEY`, `BACKUP_S3_URI`, and `BACKUP_RETENTION_DAYS`.

Application-derived settings include `APP_ENV`, `APP_DEBUG`, `APP_URL`, `DB_*`, `API_BASE_URL`, `CLIENT_BASE_URL`, `API_TOKEN`, `RAG_URL`, `RAG_TOKEN`, `AI_BACKEND_URL`, `AI_BACKEND_TOKEN`, `LEGAL_API_URL`, `INDEX_DIR`, `HF_HOME`, `SESSION_SECURE_COOKIE`, `TRUSTED_PROXIES`, `OMP_NUM_THREADS`, and `MKL_NUM_THREADS`. Use the checked-in `.env.example` files; never commit populated `.env` files.

## 8. Persistent data

- `ludexora_mysql_data`: both MySQL databases
- `ludexora_admin_storage`: uploaded PDFs and Admin persistent files
- `ludexora_chat_storage`: Chat persistent files
- `ludexora_rag_indexes`: FAISS/BM25/index metadata
- `ludexora_hf_cache`: downloaded model cache
- `infrastructure/certbot/conf`: production TLS material

Production declares the application volumes as external so Compose cannot create them under a changing project name. No existing SQLite, database, FAISS, or pickle data file was found in the inspected application paths. Any real data discovered elsewhere must be backed up and migrated only after approval and record-count validation.

## 9. Local startup and development

From `infrastructure/`:

```bash
cp .env.example .env
# Populate secrets, domains/URLs, and generated Laravel APP_KEY values.
docker compose --env-file .env -f compose.yml -f compose.dev.yml up -d --build
docker compose --env-file .env -f compose.yml -f compose.dev.yml run --rm admin php artisan migrate
docker compose --env-file .env -f compose.yml -f compose.dev.yml run --rm chat php artisan migrate
```

Chat is at `http://localhost:8080`; Admin is at `http://localhost:8081`. Stop with `docker compose ... stop`. Never use `down -v`.

Use `docker compose ... exec admin php artisan test`, `exec chat php artisan test`, `exec rag python -m pytest`, `exec admin composer ...`, or the Vite services defined by the development override. Rebuild only one service with `build <service>` and `up -d --no-deps <service>`.

## 10. AWS EC2 setup

Follow `docs/aws-ec2.md`. Use Ubuntu x86_64 in `ap-southeast-2`, encrypted gp3, an EC2 role for ECR/SSM/S3/CloudWatch, and a security group exposing only TCP 80/443. SSM is preferred over SSH. Create the five external volumes once, install TLS certificates after confirming both domains, and store the mode-600 production `.env` outside all app repositories.

## 11. CI/CD and registry

Each repository has a manual `workflow_dispatch` deployment and PR validation. Images use commit-SHA tags, GitHub OIDC, ECR, and SSM. Configure repository variables `AWS_REGION`, `AWS_BUILD_ROLE_ARN`, `ECR_REPOSITORY`, and `EC2_INSTANCE_ID`. No long-lived AWS keys are required. Protect deployment with a GitHub `production` Environment and approval rules before enabling it.

The GitHub role needs repository/ref-restricted OIDC trust, scoped ECR push, and SSM command permission for the one instance. The EC2 role needs scoped ECR pull, SSM managed-instance access, CloudWatch delivery, and scoped S3 backup-prefix access. The server-side `/var/lock/ludexora-deploy.lock` serializes deployments from all three repositories.

## 12. Deploy, rollback, backup, and restore

Deploy one service with `scripts/deploy-service.sh <admin|chat|rag> <ecr-image:commit-sha>`. The script pulls and replaces only that service; Laravel deployments back up before controlled `migrate --force`. Rollback is the same command with a previous SHA tag.

Run `scripts/backup.sh` daily from a systemd timer. It creates transaction-consistent database dumps, archives Admin storage and RAG indexes, writes SHA-256 checksums, uploads to S3 with server-side encryption, and applies local retention. For restore testing, create an isolated database and run `CONFIRM_RESTORE=YES scripts/restore-database.sh <dump.sql.gz> <isolated-database>`. The script refuses the configured application database names.

## 13. Index operations

Use `scripts/indexes.sh readiness`, `statutes`, `caselaw`, or `metadata`. Rebuilds are authenticated and serialized. New index files are built away from the active set, validated, and swapped while preserving the previous working index on failure. Indexes are not rebuilt during normal application deployment.

## 14. Verification results

- All three production images built successfully.
- Uncompressed local image sizes: Admin 1.01 GB, Chat 0.89 GB, RAG 2.42 GB. RAG runs as UID/GID 10001; Apache uses its standard root master with unprivileged `www-data` request workers.
- Development and production Compose configurations validate.
- PHP source lint, Python byte compilation, Composer validation, and shell syntax checks pass.
- Admin: 4 tests/4 assertions pass; local PHP 8.5 reports three non-failing warnings because `.env` is intentionally absent.
- Chat: 27 tests/64 assertions pass against disposable MySQL 8.4; 26 are reported as non-failing missing-`.env` warnings on local PHP 8.5.
- RAG: 3 security tests pass and all upgraded package imports pass inside the image.
- Composer audits: zero advisories for both Laravel applications.
- Runtime JavaScript audit (`--omit=dev`): zero advisories for both Laravel applications. The frontend build-only dependency tree still reports dev-tool advisories and should continue to be monitored.
- Exact installed Python audit: no known vulnerabilities; the audit database cannot identify the `torch` CPU local-version suffix.
- No application data files were modified or deleted. The disposable MySQL test container was removed.

## 15. Remaining blockers and confirmation items

The following require credentials, confirmed domains, representative data, or production authority and were not executed: full-stack startup with real model/API credentials; end-to-end LLM answer/citation flow; actual PDF/provider processing; full index generation and model download; live TLS issuance/renewal; S3 backup upload and isolated restore drill; container-recreation persistence drill; production migration; AWS IAM/ECR/SSM creation; and load/resource measurement.

Eight GiB RAM is only a starting estimate. The fixed MySQL buffer pool is 768 MiB; PHP request concurrency is bounded; RAG has one worker/two math threads. The dominant unknown is model plus index memory. Measure `docker stats`, disk use, latency, and OOM events using production-sized indexes and representative concurrency before accepting the instance size. Increase RAM first if the RAG resident set plus database/page cache leaves inadequate headroom; increase gp3 storage before image layers, model cache, indexes, logs, and backups approach 70% usage.

Confirm: production Chat/Admin domains; the protected production branch/environment; final ECR repository names; whether one RAG inbound token is acceptable or separate Chat-to-RAG and Admin-to-RAG credentials are required; the approved LLM provider/data-retention terms; TLS automation method; S3 KMS/retention policy; backup schedule; and the maintenance window for any real-data migration.

## 16. Git state

All three repositories remain on their existing histories/remotes. Changes are uncommitted. No new Git repository was initialized for `infrastructure/`. The Admin repository tracks `vendor/`, so the security dependency refresh also produces a large generated vendor diff; `composer.json` and `composer.lock` remain the authoritative dependency definitions.
