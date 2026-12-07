# AWS EC2 deployment

Use Ubuntu x86_64 on an `m7i-flex.large` with a 50 GiB encrypted gp3 volume in `ap-southeast-2`. Install Docker Engine and the Compose plugin from Docker's signed Ubuntu repository. Attach an EC2 instance role that can pull the three ECR repositories, receive SSM commands, and write only to the configured S3 backup prefix.

The security group should allow TCP 80 and 443 from the internet and no application database ports. Do not open SSH when SSM Session Manager is available. MySQL, RAG, and application container ports stay on the Compose network.

Place this directory at `/opt/ludexora/infrastructure`, copy `.env.example` to `.env`, generate all secrets, and set mode `600`. Create certificates before enabling `compose.prod.yml`; the production Nginx configuration deliberately fails closed when certificates are absent. Use Certbot webroot against `infrastructure/certbot/www`, then schedule `certbot renew` and an Nginx reload. Confirm both domain names before issuance.

Create the stable external volumes once: `docker volume create ludexora_mysql_data`, `ludexora_admin_storage`, `ludexora_chat_storage`, `ludexora_rag_indexes`, and `ludexora_hf_cache`. Never remove these during deployment and never run `docker compose down -v`.

Create a daily systemd timer that runs `scripts/backup.sh`. The instance role needs `s3:PutObject`, `s3:GetObject`, and `s3:ListBucket` limited to the backup prefix. Enable an S3 lifecycle rule for retention and use bucket default SSE-KMS if customer-managed keys are required.

Before relying on the proposed instance size, run the full index and a representative concurrent chat workload while recording `docker stats`, free disk space, and OOM events. Model memory and index size are data-dependent; 8 GiB is a starting target, not a verified guarantee.
