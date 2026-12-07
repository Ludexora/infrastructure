# CI/CD

The three application repositories validate and build on PRs and main updates. Run their **CI and image publication** workflows manually from `main` to publish to the matching private ECR repository in Sydney. Each uses the commit SHA as an immutable tag and reports the resulting digest. In `Ludexora/infrastructure`, dispatch **Deploy Ludexora** from `main` with the service and digest after initial stack bootstrap.

## GitHub and IAM

- In each app repository, set the Actions variable `AWS_BUILD_ROLE_ARN`. Create one GitHub OIDC role per app. Use audience `sts.amazonaws.com` and a StringEquals subject such as `repo:Ludexora/legal_chat:ref:refs/heads/main`. Match the exact organization and repository spelling in the token. Grant `ecr:GetAuthorizationToken` on `*`. Grant `ecr:DescribeImages`, `ecr:BatchCheckLayerAvailability`, `ecr:GetDownloadUrlForLayer`, `ecr:BatchGetImage`, `ecr:InitiateLayerUpload`, `ecr:UploadLayerPart`, `ecr:CompleteLayerUpload` and `ecr:PutImage` on the corresponding repository ARN. Build roles need no SSM permissions.
- In the infrastructure repository create the `production` Environment with required reviewers, allowed branch `main`, and prevention of self-review if a second reviewer is available. Set its variables `AWS_DEPLOY_ROLE_ARN` and `EC2_INSTANCE_ID`. Protect `main` and require review of workflow and infrastructure changes. Enable secret scanning and push protection across all repositories.
- Trust `repo:Ludexora/infrastructure:environment:production` for the deployment OIDC role with audience `sts.amazonaws.com`. Allow `ssm:SendCommand` on both the account-owned `LudexoraDeploy` document ARN and the single EC2 instance ARN in `ap-southeast-2`. Allow `ssm:GetCommandInvocation` on `*` for polling. Use the custom document's default reviewed version and restrict permissions to update it.
- Application credentials, SMTP credentials, and TLS keys are supplied directly to the server. GitHub variables contain identifiers and role ARNs.

## Release behavior

The host script serializes releases, backups and operator-triggered index rebuilds. It authenticates to ECR through the instance role, pulls the digest and backs up before Laravel migrations. Compose replaces one service and waits for container health. Laravel also checks database access through migration status; RAG checks the loaded statute index. Nginx re-resolves Compose services after container replacement.

An unsuccessful rollout restores the previous image and fails the GitHub job. Image rollback does not reverse schema changes. Review migrations for compatibility with the prior image before dispatch, and use a separately approved data restore or forward fix if a migration is incompatible. For a manual rollback after a successful release, dispatch the previous verified digest. Verify HTTPS and exercise the affected app after any deploy or rollback. If the workflow times out or is canceled, inspect the SSM command before retrying.
