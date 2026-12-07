# EC2 production runbook

Use the existing Sydney `m7i-flex.large`, its 50 GiB EBS volume, and one stable public IPv4 address. Keep the single-host Compose setup. Schedule the 15-day shutdown and set an AWS Budget alert for expected compute, storage and IPv4 spend. An alert does not stop spend. Verify EBS encryption and set IMDSv2 to required. Prevent containers from reaching instance metadata (use an IMDS response hop limit of 1 and verify from an isolated test container).

## AWS Console checklist

1. Check the instance's public address and Elastic IP association. Associate an Elastic IP if the current address is ephemeral, and update the SSH alias and future Cloudflare records to the resulting address. Allow SSH only from the operator's current public IP. Allow TCP 443 only from the IPv4 Cloudflare ranges in [Cloudflare's current IP list](https://www.cloudflare.com/ips/). Include IPv6 ranges only if the origin uses IPv6. Do not open TCP 80, MySQL or application ports. Keep outbound access for AWS endpoints, registries, model downloads, the approved LLM API, DNS and SMTP.
2. Create or attach an EC2 instance profile with `AmazonSSMManagedInstanceCore`, `ecr:GetAuthorizationToken` on `*`, and `ecr:BatchGetImage`, `ecr:GetDownloadUrlForLayer`, `ecr:BatchCheckLayerAvailability` for the three ECR repositories. Add scoped S3 backup permissions below. In Systems Manager → Fleet Manager, verify the snap-managed agent is Online before relying on automation. Retain restricted SSH until Session Manager is verified.
3. Create private ECR repositories `legal-admin`, `legal-chat` and `legal-rag`. Enable immutable tags and basic scan-on-push. Keep enough releases for rollback and archive important digests before expiration. Do not expire the running image or the previous verified image during the demo.
4. Create one regional S3 bucket. Block all public access, enforce TLS, use SSE-S3, and restrict the instance role to `s3:PutObject` and `s3:GetObject` on the chosen object prefix. A restore operator that needs to enumerate objects also needs prefix-constrained `s3:ListBucket`. Add a prefix lifecycle rule, for example expire normal backups after seven days and abort unfinished multipart uploads after one day. If enabling versioning, configure noncurrent-version expiry too. Move the final validated archive to a separately retained location before removing the deployment.
5. Create the GitHub OIDC provider and roles described in [CI/CD](cicd.md). Register the custom command document from `ssm/deploy.yml` as type Command, name `LudexoraDeploy`, format YAML. Keep AWS-RunShellScript outside the GitHub deploy role. Review command history in Systems Manager; CloudWatch streaming is optional.

## Host foundation and first launch

1. Install Docker Engine and the Compose plugin from Docker's signed Ubuntu 26.04 repository, and the AWS CLI. Verify daemon access, Compose support for `up --wait`, ECR pull, S3 access and SSM. Install a 2 GiB root-only persistent swap file during foundation. Use swap as an OOM buffer and measure RAG performance before changing instance size.
2. Install the reviewed infrastructure revision in root-owned `/opt/ludexora/infrastructure`; keep the directory and deployment scripts writable only by root. Copy `.env.example` to `.env` (mode 600), set three ECR image references by digest, real HTTPS URLs, registry, S3 prefix and fresh production credentials. Use random hex for MySQL passwords and service tokens. Generate independent Laravel keys and preserve them securely. Set either a Groq or Gemini key and verify the approved model. Set an Anthropic key only if PDF parsing is approved. Never paste rendered Compose environment or private keys into logs.
3. Create each named external volume once. In the root-owned infrastructure directory:

   ```bash
   for suffix in mysql_data admin_storage chat_storage rag_indexes hf_cache; do
     docker volume create "ludexora_$suffix"
   done
   compose=(docker compose --env-file .env -f compose.yml -f compose.prod.yml)
   "${compose[@]}" config --quiet
   "${compose[@]}" pull
   "${compose[@]}" up -d --wait mysql
   "${compose[@]}" run --rm --no-deps admin php artisan migrate --force
   "${compose[@]}" run --rm --no-deps chat php artisan migrate --force
   "${compose[@]}" up -d --wait admin chat
   ```

   Authenticate to ECR first using the instance role and `aws ecr get-login-password --region ap-southeast-2 | docker login --username AWS --password-stdin REGISTRY`. Bootstrap the administrator interactively or with the Admin UserSeeder alone and securely supplied inputs. Never run the full Admin DatabaseSeeder on existing data without review. Load data only after dataset approval. Start RAG, build statutes first and other applicable indexes one at a time, then verify readiness and a representative answer. Keep RAG and MySQL unpublished.

## Cloudflare and email

Create one PEM Origin CA certificate for `ludexora.live` and `admin.ludexora.live`. Put it at `tls/origin.pem` and its mode-600 key at `tls/origin.key`. Verify both SANs and the expiry. Back up the key and `.env` separately in an approved secrets store. Validate Nginx with `"${compose[@]}" run --rm --no-deps nginx nginx -t`, then start Nginx. Before cutover, verify SNI/hostname and the origin chain locally with the Cloudflare Origin CA trust root. Use proxied `@` and `admin` A records, Full (strict), active Universal SSL and Always Use HTTPS at Cloudflare. Check both public HTTPS hosts and HTTP redirects. Keep authenticated app traffic outside any cache-everything rules. Update the Nginx trusted-proxy list alongside security-group changes and verify client IP attribution using the proxied routes.

Set `CHAT_MAIL_*` to a verified TLS SMTP sender. Port 465 with `smtps` is the default. If using SES SMTP, verify the sending domain, publish the DKIM records, and request production access or restrict demo recipients to verified addresses while in sandbox. Verify a real password-reset message and HTTPS link before launch. Chat does not currently enforce email verification at signup. The mail credentials live on EC2.

## Backups and shutdown

Run `scripts/backup.sh` as root daily via a systemd timer and before planned maintenance. Archives contain two MySQL dumps, Admin/Chat file storage and RAG indexes, with SHA-256 checksums. The model cache can be downloaded again. Run a restore drill with a pre-created empty `restore_<suffix>` database, verify counts, and separately restore file/index archives to disposable volumes. Serialize operator-driven imports with backups and index rebuilds, and pause application writes when a cross-service consistent recovery point is required. Keep enough free disk for temporary backup and index files.

Measure memory, swap activity, disk, OOM events and chat latency with real indexes and expected concurrency. On day 15, verify the final archive and restore notes, then retire the public routes and stop the instance. After confirming retention, explicitly review any remaining EBS volumes, snapshots, EIP, ECR images and S3 objects that incur charges. Never use `docker compose down -v` as a deployment action.
