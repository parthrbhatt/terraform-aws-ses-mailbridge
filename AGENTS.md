# AGENTS.md

Guidance for coding agents (and humans) working on this repository. Read this before changing anything.

## What this is

A Terraform module that receives email on your own domain with Amazon SES and forwards it to an inbox you already use.

- The root module creates the SES domain identity and the Easy DKIM, custom MAIL FROM and DMARC records.
- `modules/inbound` stores each message in S3 and forwards it with a Python Lambda, using SES receipt rules. It adds rules to an existing receipt rule set; it never creates or activates one.

Both create Route 53 records only when `zone_id` is set, and create nothing when `mailboxes` is empty.

## Repo layout

```text
*.tf                    root module: domain identity and DNS
modules/inbound/        receipt rules, bucket, IAM role, Lambda, inbound MX
modules/inbound/src/    forwarder source (the root of the Lambda zip)
modules/inbound/tests/  Terraform tests for inbound
examples/complete/      both modules plus the receipt rule set
tests/*.tftest.hcl      Terraform tests for the root module
tests/mail_forwarder/   pytest tests for the forwarder
```

## Running checks

`.github/workflows/ci.yml` is the source of truth. It uses Terraform 1.11.4 and Python 3.14. Run everything from the repo root:

```bash
terraform fmt -check -recursive

# Package the forwarder (build/ is gitignored)
(mkdir -p build && cd modules/inbound/src && zip -r ../../../build/forwarder.zip . -x '*__pycache__*' '*.pyc')

# Root module
terraform init -backend=false -input=false -lockfile=readonly
terraform validate
terraform test

# Inbound module
terraform -chdir=modules/inbound init -backend=false -input=false -lockfile=readonly
terraform -chdir=modules/inbound validate
terraform -chdir=modules/inbound test

# Example (validate only)
terraform -chdir=examples/complete init -backend=false -input=false -lockfile=readonly
terraform -chdir=examples/complete validate

# Forwarder
python -m pip install pytest
python -m pytest
```

Terraform tests use `mock_provider "aws"` and pytest uses mock clients. No AWS credentials are needed.

## Guardrails

- **Keep providers pinned.** Don't change provider versions or any `.terraform.lock.hcl` file (root, `modules/inbound`, `examples/complete`). Always run `terraform init` with `-lockfile=readonly`, never `-upgrade`.
- **Never apply.** Don't run `terraform apply` against real infrastructure.
- **Keep it public-safe.** This repository is public. No account IDs, real email addresses, private project names, bot names, private links or secrets. Use placeholders such as `example.com`, `owner@example.net` and `123456789012`.
- **Keep `README.md` in sync.** Update it in the same change as any input, output or behaviour, for both modules.

## Commits and PRs

- **Author:** `Parth Bhatt <359573+parthrbhatt@users.noreply.github.com>`.
- **AI-assisted commits** include a trailer for the AI that helped: `Co-authored-by: Claude <noreply@anthropic.com>` or `Co-authored-by: Cursor Agent <cursoragent@cursor.com>`.
- **PR descriptions** include the same trailer(s) as the commits.
- **No other attribution.** No "Generated with Claude Code" footers or session links in commits or PRs.
