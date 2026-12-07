# First production deployment

Use this procedure after approval of the release and before enabling public traffic. The service update workflow requires an already running stack.

1. Review the four repository heads. Publish the three images from GitHub as described in [CI/CD](cicd.md). Record the immutable digests. Confirm ECR scans and retain the approved images. Register the restricted SSM document and configure the deployment user as described there.
2. Stage the exact approved infrastructure Git commit from the public `Ludexora/infrastructure` repository using an operator session. For a fresh checkout from a root shell, replace `APPROVED_INFRA_COMMIT` with the reviewed commit:

   ```bash
   test ! -e /opt/ludexora/infrastructure && test ! -L /opt/ludexora/infrastructure
   stage=$(mktemp -d /opt/ludexora/.infra.XXXXXX)
   git clone https://github.com/Ludexora/infrastructure.git "$stage"
   git -C "$stage" checkout --detach APPROVED_INFRA_COMMIT
   git -C "$stage" rev-parse HEAD
   git -C "$stage" status --short
   ```

   Confirm the commit and clean status before running `mv -T --no-clobber "$stage" /opt/ludexora/infrastructure`. Keep this path, its parent, scripts, and config writable only by root. If the target exists, review it separately before replacing any files.
3. In the production checkout, create a root-owned mode-`600` `.env` from the template. The following root-shell block refuses to overwrite an existing file and writes generated secrets directly to disk. Preserve those secrets on retries. Keep shell tracing off.

   ```bash
   cd /opt/ludexora/infrastructure
   (
     set -eC
     umask 077
     {
       sed -E '/^(MYSQL_ROOT_PASSWORD|ADMIN_DB_PASSWORD|CHAT_DB_PASSWORD|ADMIN_APP_KEY|CHAT_APP_KEY|ADMIN_API_TOKEN|RAG_INBOUND_TOKEN)=/d' .env.example
       for name in MYSQL_ROOT_PASSWORD ADMIN_DB_PASSWORD CHAT_DB_PASSWORD ADMIN_API_TOKEN RAG_INBOUND_TOKEN; do
         value=$(openssl rand -hex 32)
         printf '%s=%s\n' "$name" "$value"
       done
       for name in ADMIN_APP_KEY CHAT_APP_KEY; do
         value=$(openssl rand -base64 32)
         printf '%s=base64:%s\n' "$name" "$value"
       done
     } > .env
   )
   ```

   Edit the three image values to `486128031901.dkr.ecr.ap-southeast-2.amazonaws.com/legal-<service>@sha256:<digest>`. Supply real SMTP credentials and an approved Groq or Gemini key. Add an Anthropic key only for approved PDF parsing. Keep production credentials out of Git and rendered Compose output. EC2 registry and backup authentication use its instance role.
4. Confirm the five volumes are absent or belong to an earlier attempt at this same bootstrap. If there is existing production data, stop and review its provenance and recovery plan before running migrations. Run:

   ```bash
   bash scripts/bootstrap.sh core
   compose=(docker compose --env-file .env -f compose.yml -f compose.prod.yml)
   "${compose[@]}" ps
   "${compose[@]}" run --rm --no-deps --pull never admin php artisan ludexora:bootstrap-admin
   ```

   The script creates the external volumes, signs in to ECR using the instance role in a temporary Docker config, pulls the digest references, starts MySQL, migrates both apps, and waits for Laravel container health. The interactive administrator command prompts for the password without echo, and leaves an existing Admin account unchanged.
5. Load **only the separately approved** legal dataset using the reviewed import or seed procedure. Nothing in bootstrap loads legal records. Run `bash scripts/bootstrap.sh rag` to warm the model cache and verify liveness. If readiness reports no statute index, run `scripts/indexes.sh statutes` once after reviewing corpus counts. Confirm `scripts/indexes.sh readiness` and test a representative query. Run optional index jobs one at a time. A healthy RAG container can still be unready without an index.
6. Write the approved Cloudflare Origin CA certificate to `tls/origin.pem` and its root-owned mode-`600` key to `tls/origin.key`. Use a root-owned TLS directory. Confirm the certificate covers both hostnames and inspect its expiry. Run `bash scripts/bootstrap.sh origin`. This checks statute readiness, validates Nginx and starts the origin. Verify both virtual hosts locally with the Cloudflare CA root and SNI, for example `curl --cacert /secure/cloudflare-origin-ca.pem --resolve ludexora.live:443:127.0.0.1 https://ludexora.live/up`. Repeat for `admin.ludexora.live`, then verify Admin login, Chat, reset email and a RAG answer. Change public DNS only at the separately approved cutover.
7. Run the first backup and restore drill below before opening the service to users. Enable scheduled backups after the drill.

## Backup and restore verification

- Run `scripts/backup.sh daily` before first launch and scheduled maintenance. This uploads under `s3://ludexora-production-backups-486128031901/daily/`. Before teardown, pause writes and run `scripts/backup.sh final` to upload under `final/`. Configure the S3 lifecycle to expire only `daily/` after seven days. Retain the final prefix. The instance does not need `s3:DeleteObject`. Configure an S3 lifecycle rule to abort abandoned multipart uploads, or grant prefix-scoped `s3:AbortMultipartUpload` if client-side cleanup is desired.
- From a root shell, download the newly reported S3 object into a private temporary directory using `aws s3 cp` with the full object URI. Extract the archive there and run `sha256sum -c SHA256SUMS` from the extraction directory. Check each file and index archive with `tar -tzf`. For a full file drill, extract into separate scratch directories or volumes and compare representative files and index artifacts.
- Create empty isolated MySQL schemas using the existing DB server and its root credential from inside the container. Use a fresh suffix each time. Then restore into the isolated schemas and compare counts. For example, using `compose` from the bootstrap step:

   ```bash
   "${compose[@]}" exec -T mysql sh -ec '
     MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot -e "CREATE DATABASE restore_admin_first; CREATE DATABASE restore_chat_first;"
   '
   CONFIRM_RESTORE=YES scripts/restore-database.sh /secure/drill/admin.sql.gz restore_admin_first
   CONFIRM_RESTORE=YES scripts/restore-database.sh /secure/drill/chat.sql.gz restore_chat_first
   "${compose[@]}" exec -T mysql sh -ec '
     MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot -e "SELECT COUNT(*) AS acts FROM restore_admin_first.acts; SELECT COUNT(*) AS users FROM restore_chat_first.users;"
   '
   ```

   Compare counts against the source at backup time and record the backup URI and results. The SQL dumps and file archives are sensitive. Store production keys and the origin private key separately. The Hugging Face cache can be downloaded again.
- Install `systemd/ludexora-backup.service` and `systemd/ludexora-backup.timer` in `/etc/systemd/system/` as root. Run `systemctl daemon-reload`, `systemctl enable --now ludexora-backup.timer`, and `systemctl list-timers ludexora-backup.timer`. Observe the first scheduled result in the journal.

## Capacity and rollback

Start with four Admin and six Chat Apache workers, existing PHP per-request limits, a 512 MiB MySQL buffer pool, and one RAG worker. Cache Hugging Face artifacts in the persistent volume. FAISS builds add normalized embeddings in batches of 16. The active indexes, staged indexes, and corpus data can still coexist in memory during a rebuild. Run rebuilds sequentially away from peak traffic. Monitor working-set memory, swap activity, OOM events, and free disk during cold start and rebuild. Add capacity only if cost and workload measurements justify it.

Keep the previous verified digest and its pre-migration archive. If an update fails health verification, the deploy script attempts to restore the old image. To manually roll back a healthy but incorrect release, dispatch the previous digest after checking schema compatibility. If a migration was incompatible, pause writes and prefer a forward fix or a separately approved restore. Do not revert a schema automatically or remove production volumes.
