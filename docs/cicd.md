# CI/CD

The three application repositories validate and build on PRs and main updates. Run their **CI and image publication** workflows manually from `main` to publish to the matching private ECR repository in Sydney. Each uses the commit SHA as an immutable tag and reports the resulting digest. In `Ludexora/infrastructure`, dispatch **Deploy Ludexora** from `main` with the service and digest after initial stack bootstrap.

## GitHub credentials and IAM

- In each repository, set Actions repository secrets `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` from its assigned IAM user. Use `LudexoraGitHubAdmin`, `LudexoraGitHubChat`, `LudexoraGitHubRag`, and `LudexoraGitHubDeploy` only in their corresponding repositories. Protect main, require review of workflow changes, enable push protection, and revoke these access keys at teardown.
- Set `AWS_REGION=ap-southeast-2` and `ECR_REGISTRY=486128031901.dkr.ecr.ap-southeast-2.amazonaws.com` in all four repositories. Set `ECR_REPOSITORY` to `legal-admin`, `legal-chat`, or `legal-rag` in the corresponding app repository. In infrastructure set `EC2_INSTANCE_ID=i-0e1fe29b938b06e3b` and `S3_BACKUP_BUCKET=ludexora-production-backups-486128031901`.
- Configure the infrastructure `production` Environment with required reviewers and branch `main`. Enable prevention of self-review if a second reviewer is available. For approval to gate access to the deploy credential itself, put the deploy key pair in **production Environment secrets** under the same names and remove the repository-level copies. With repository secrets, the deploy job waits for approval, but another workflow in that repository could access those secrets.
- Each publisher needs the policy below with `legal-admin` replaced by its assigned ECR repository as appropriate. If the push actions are already present, the only extra ECR action for SHA-tag reuse is `ecr:DescribeImages`. Build users need no SSM permissions.
- Application, SMTP and origin credentials are supplied directly to the server. The EC2 role handles ECR pull and S3 access.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": "ecr:GetAuthorizationToken",
      "Resource": "*"
    },
    {
      "Effect": "Allow",
      "Action": [
        "ecr:DescribeImages",
        "ecr:BatchCheckLayerAvailability",
        "ecr:BatchGetImage",
        "ecr:InitiateLayerUpload",
        "ecr:UploadLayerPart",
        "ecr:CompleteLayerUpload",
        "ecr:PutImage"
      ],
      "Resource": "arn:aws:ecr:ap-southeast-2:486128031901:repository/legal-admin"
    }
  ]
}
```

## Register the restricted deployment document

In AWS Console in Sydney, open **Systems Manager → Documents → Create document → Command or Session**. Set the name to `LudexoraDeploy`, document type to **Command**, target type to `/AWS::EC2::Instance` if offered, and content format to **YAML**. Paste [ssm/deploy.yml](../ssm/deploy.yml), create it as a private document, and verify its reviewed version is the default. The document accepts a service enum and a SHA-256 digest using environment interpolation. It executes a fixed root-owned host script. Keep document edits and production path writes outside the GitHub deploy user's grants.

Replace the deploy user's existing SendCommand grant for `AWS-RunShellScript` with this policy. Keep operator-only SSM troubleshooting separate from GitHub. The deploy user requires no ECR or S3 grants.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": "ssm:SendCommand",
      "Resource": [
        "arn:aws:ssm:ap-southeast-2:486128031901:document/LudexoraDeploy",
        "arn:aws:ec2:ap-southeast-2:486128031901:instance/i-0e1fe29b938b06e3b"
      ]
    },
    {
      "Effect": "Allow",
      "Action": "ssm:GetCommandInvocation",
      "Resource": "*",
      "Condition": {
        "StringEquals": {
          "aws:RequestedRegion": "ap-southeast-2"
        }
      }
    }
  ]
}
```

## Release behavior

The host script serializes releases, backups and operator-triggered index rebuilds. It authenticates to ECR through the instance role, pulls the digest and backs up before Laravel migrations. Compose replaces one service and waits for container health. Laravel also checks database access through migration status; RAG checks the loaded statute index. Nginx re-resolves Compose services after container replacement.

An unsuccessful rollout restores the previous image and fails the GitHub job. Image rollback does not reverse schema changes. Review migrations for compatibility with the prior image before dispatch, and use a separately approved data restore or forward fix if a migration is incompatible. For a manual rollback after a successful release, dispatch the previous verified digest. Verify HTTPS and exercise the affected app after any deploy or rollback. If the workflow times out or is canceled, inspect the SSM command before retrying.
