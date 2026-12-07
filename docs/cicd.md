# CI/CD configuration

Each application repository owns its Dockerfile and `.github/workflows/ci-deploy.yml`. Pull requests test and build without publishing. Production publication and deployment are manual `workflow_dispatch` actions until a production branch and protected GitHub Environment are explicitly approved.

Use one private ECR repository per application. ECR is recommended over GHCR because the EC2 instance can pull with its instance role and no long-lived registry credential. Set these GitHub repository variables independently: `AWS_REGION=ap-southeast-2`, `AWS_BUILD_ROLE_ARN`, `ECR_REPOSITORY`, and `EC2_INSTANCE_ID`. No static AWS key is required. Put deployment approval rules on a `production` GitHub Environment before enabling unattended deploys.

The GitHub OIDC build role trust policy must restrict `token.actions.githubusercontent.com` by organization, repository, and ref/environment. Its permissions should be limited to ECR authorization and layer/image upload for that repository plus `ssm:SendCommand` and command status reads for the one EC2 instance. The EC2 role needs ECR pull, SSM managed-instance permissions, CloudWatch log delivery, and access to the one backup S3 prefix.

The server command uses `/var/lock/ludexora-deploy.lock`, so deployments from all three independent repositories serialize even though GitHub concurrency groups cannot coordinate across repositories. The deploy script changes only the requested service with `up -d --no-deps`. Roll back by dispatching or manually invoking the same script with a previously known-good SHA tag.

Application secrets belong only in `/opt/ludexora/infrastructure/.env` or an approved secrets manager. They are not GitHub build secrets. GitHub variables contain only identifiers and role ARNs.
