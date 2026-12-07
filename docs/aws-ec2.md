# EC2 production runbook

Use the existing Sydney `m7i-flex.large`, its 50 GiB EBS volume, and one stable public IPv4 address. Keep the single-host Compose setup. Schedule the 15-day shutdown and set an AWS Budget alert for expected compute, storage and IPv4 spend. An alert does not stop spend. Verify EBS encryption and set IMDSv2 to required. Prevent containers from reaching instance metadata (use an IMDS response hop limit of 1 and verify from an isolated test container).

## AWS Console checklist

1. Check the instance's public address and Elastic IP association. Associate an Elastic IP if the current address is ephemeral, and update the SSH alias and future Cloudflare records to the resulting address. Allow SSH only from the operator's current public IP. Allow TCP 443 only from the IPv4 Cloudflare ranges in [Cloudflare's current IP list](https://www.cloudflare.com/ips/). Include IPv6 ranges only if the origin uses IPv6. Do not open TCP 80, MySQL or application ports. Keep outbound access for AWS endpoints, registries, model downloads, the approved LLM API, DNS and SMTP.
2. Create or attach an EC2 instance profile with `AmazonSSMManagedInstanceCore`, `ecr:GetAuthorizationToken` on `*`, and `ecr:BatchGetImage`, `ecr:GetDownloadUrlForLayer`, `ecr:BatchCheckLayerAvailability` for the three ECR repositories. Add scoped S3 backup permissions below. In Systems Manager → Fleet Manager, verify the snap-managed agent is Online before relying on automation. Retain restricted SSH until Session Manager is verified.
3. Create private ECR repositories `legal-admin`, `legal-chat` and `legal-rag`. Enable immutable tags and basic scan-on-push. Keep enough releases for rollback and archive important digests before expiration. Do not expire the running image or the previous verified image during the demo.
4. Use `ludexora-production-backups-486128031901` with public access blocked, TLS enforced and SSE-S3. Restrict the instance role's `s3:PutObject` and `s3:GetObject` to `arn:aws:s3:::ludexora-production-backups-486128031901/daily/*` and `arn:aws:s3:::ludexora-production-backups-486128031901/final/*`. For enumeration scope `s3:ListBucket` on the bucket ARN via `s3:prefix` to the two prefixes. Expire only `daily/` after seven days and configure unfinished multipart upload cleanup. If versioning is enabled, scope any noncurrent-version expiry to `daily/` as well. Keep validated final archives under `final/` without automatic expiry.
5. Configure the restricted GitHub IAM users and private `LudexoraDeploy` command document using [CI/CD](cicd.md).

## Host foundation and first launch

1. Install Docker Engine and the Compose plugin from Docker's signed Ubuntu 26.04 repository, and the AWS CLI. Verify daemon access, Compose support for `up --wait`, ECR pull, S3 access and SSM. Install a 2 GiB root-only persistent swap file during foundation. Use swap as an OOM buffer and measure RAG performance before changing instance size.
2. Follow [first production bootstrap](bootstrap.md) to install the reviewed checkout, create the external volumes, authenticate and pull the published digests, migrate, create the initial Admin account, and verify startup.

## Cloudflare and email

Create one PEM Origin CA certificate for `ludexora.live` and `admin.ludexora.live`. Put it at `tls/origin.pem` and its mode-600 key at `tls/origin.key`. Verify both SANs and the expiry. Back up the key and `.env` separately in an approved secrets store. Validate Nginx with `"${compose[@]}" run --rm --no-deps nginx nginx -t`, then start Nginx. Before cutover, verify SNI/hostname and the origin chain locally with the Cloudflare Origin CA trust root. Use proxied `@` and `admin` A records, Full (strict), active Universal SSL and Always Use HTTPS at Cloudflare. Check both public HTTPS hosts and HTTP redirects. Keep authenticated app traffic outside any cache-everything rules. Update the Nginx trusted-proxy list alongside security-group changes and verify client IP attribution using the proxied routes.

Set `CHAT_MAIL_*` to a verified TLS SMTP sender. Port 465 with `smtps` is the default. If using SES SMTP, verify the sending domain, publish the DKIM records, and request production access or restrict demo recipients to verified addresses while in sandbox. Verify a real password-reset message and HTTPS link before launch. Chat does not currently enforce email verification at signup. The mail credentials live on EC2.

## Backups and shutdown

Run `scripts/backup.sh daily` as root via the systemd timer and `scripts/backup.sh final` before retirement. See [first production bootstrap](bootstrap.md) for retention, restore checks, and a rollback procedure. Keep enough free disk for temporary backup and index files.

Measure memory, swap activity, disk, OOM events and chat latency with real indexes and expected concurrency. On day 15, verify the final archive and restore notes, then retire the public routes and stop the instance. After confirming retention, explicitly review any remaining EBS volumes, snapshots, EIP, ECR images and S3 objects that incur charges. Never use `docker compose down -v` as a deployment action.
