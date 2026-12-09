# terraform-aws-ses-mailbridge

Receive and send email on your own domain with Amazon SES, bridged to the inbox you already use.

This module proves the domain to Amazon SES and publishes the DNS that makes that proof hold. The [`inbound`](modules/inbound) module stores each message, then forwards it to an inbox you already read. Sending from the domain is planned as a separate module and is not in this release.

## Usage

One account and region can have only one active SES receipt rule set. This module does not create or activate one. Create the rule set beside the module and pass its name in. Activate it after the inbound rules exist.

From [`examples/complete`](examples/complete):

```hcl
provider "aws" {
  region = "us-east-1"
}

locals {
  domain_name = "example.com"
  mailboxes = {
    hello = "owner@example.net"
  }
}

module "mail" {
  source = "../.." # this module

  domain_name  = local.domain_name
  zone_id      = "Z1234567890EXAMPLE" # null to manage DNS yourself
  region       = "us-east-1"
  mailboxes    = local.mailboxes
  dmarc_policy = "none"
}

resource "aws_ses_receipt_rule_set" "mail" {
  rule_set_name = "example-mail"
}

module "inbound" {
  source = "../../modules/inbound"

  domain_name              = local.domain_name
  zone_id                  = "Z1234567890EXAMPLE"
  region                   = "us-east-1"
  mailboxes                = local.mailboxes
  bucket_name              = "example-com-mail"
  rule_set_name            = aws_ses_receipt_rule_set.mail.rule_set_name
  receipt_rule_name_prefix = "example"
  role_name                = "example-mail-forwarder"
  role_path                = "/example/"
  function_name            = "example-mail-forwarder"
  sender_name              = "Example"
  package_path             = "${path.module}/../../build/forwarder.zip"
  chain_receipt_rules      = false
  verify_forward_to        = true
}

resource "aws_ses_active_receipt_rule_set" "mail" {
  rule_set_name = aws_ses_receipt_rule_set.mail.rule_set_name

  depends_on = [module.inbound]
}
```

A full root of the same shape is in [`examples/complete`](examples/complete).

Build the forwarder zip, then pass it as `package_path`. The function `filename` is that path and `source_code_hash` is `filebase64sha256` of it.

```bash
mkdir -p build && cd modules/inbound/src && zip -r ../../../build/forwarder.zip . -x '*__pycache__*' '*.pyc'
```

### Receipt rule set

SES allows one active receipt rule set per account and region. Activating a second one replaces the first for the whole account, not just this domain.

`inbound` only adds rules to `rule_set_name`. Pass the `rule_set_name` attribute of your `aws_ses_receipt_rule_set` so the rules wait for the set. The bucket policy and the Lambda permission use the rule ARN computed from the region, account, rule set name, and rule name. They do not read the rule resource, so the policy does not cycle on the rule.

Set `chain_receipt_rules` to chain rules with `after` in lexicographic order of the local parts. The first rule's `after` stays null. Leave it false on a new stack: the rules are created in parallel, so a fresh multi-mailbox apply can fail with `RuleDoesNotExist` while a later rule still points at one that does not exist yet. An existing chain must set `chain_receipt_rules` to true so `after` stays as it is.

`verify_forward_to` (default true) creates an SES identity for each forward-to address. Set it false to skip those identities.

Mailbox keys must match `^[a-z0-9][a-z0-9.-]{0,31}$`. Values must be email addresses. `package_path` may be null while mail is off (`enabled` is false, `mailboxes` is empty, or `bucket_name` is null).

### DNS

Set `zone_id` and the module creates the records in that Route 53 zone. Leave `zone_id` null and it creates none. Either way, `dns_records` lists what the domain needs:

| Record | Name | Type |
| --- | --- | --- |
| Easy DKIM | `<token>._domainkey.<domain>` | CNAME to `<token>.dkim.amazonses.com`, TTL 1800 |
| Custom MAIL FROM | `mail.<domain>` by default | MX `10 feedback-smtp.<region>.amazonses.com`, TTL 300 |
| Custom MAIL FROM SPF | `mail.<domain>` by default | TXT `v=spf1 include:amazonses.com ~all`, TTL 300 |
| DMARC | `_dmarc.<domain>` | TXT `v=DMARC1; p=<dmarc_policy>`, TTL 300 |
| Inbound (from `modules/inbound`) | the domain apex | MX `10 inbound-smtp.<region>.amazonaws.com`, TTL 300 |

Each object in `dns_records` is `{ name, type, ttl, records }`.

Domain resources, including those records, are created only when `enabled` is true and `mailboxes` is not empty. Inbound resources are also skipped when `bucket_name` is null. An empty mailbox map is the off switch: every resource count is 0.

### Forwarder

The Lambda reads the raw message from `s3://<bucket>/<prefix><local>/<message id>`, rewrites it so SES will send it as `<local>@<domain>`, and delivers it to the address in `mailboxes`. A recipient that is not in the map is not forwarded. A message SES marks as spam or a virus stays in the bucket.

| Variable | Value |
| --- | --- |
| `MAIL_BUCKET` | Bucket name |
| `MAIL_PREFIX` | `object_key_prefix` (`inbound/` by default) |
| `MAIL_DOMAIN` | `domain_name` |
| `MAILBOXES` | `jsonencode` of the `mailboxes` map |
| `FORWARD_SENDER_NAME` | `sender_name` |
| `LOG_LEVEL` | `log_level` (`INFO` by default) |

The zip root is `modules/inbound/src`:

```text
mail_forwarder/handler.py
mail_forwarder/message.py
clock.py
jsonlog.py
lambdahost.py
```

The handler is `mail_forwarder.handler.handler`. The runtime is `python3.14`.

### Sending mail

Receiving and forwarding is this release. Sending as the domain's own addresses, including an IAM user for SMTP, is planned as `modules/outbound`.

## Requirements

| Name | Version |
| --- | --- |
| terraform | `>= 1.11.0, < 2.0.0` |
| aws | `>= 6.62.0, < 7.0.0` |

## Inputs

| Name | Description | Type | Default | Required |
| --- | --- | --- | --- | --- |
| domain_name | Domain that receives mail, such as example.com. | `string` | n/a | yes |
| behavior_on_mx_failure | MAIL FROM behavior when the custom MAIL FROM MX lookup fails. | `string` | `"USE_DEFAULT_VALUE"` | no |
| dkim_signing_key_length | Easy DKIM next signing key length. | `string` | `"RSA_2048_BIT"` | no |
| dkim_ttl | TTL of the Easy DKIM CNAME records. | `number` | `1800` | no |
| dmarc_policy | Value placed after `p=` in the DMARC TXT record. Ignored when `dmarc_record` is set. | `string` | `"none"` | no |
| dmarc_record | Full DMARC TXT value. Null uses `v=DMARC1; p=<dmarc_policy>`. | `string` | `null` | no |
| dns_ttl | TTL of the MAIL FROM and DMARC records. | `number` | `300` | no |
| enabled | Create domain resources. Also off when `mailboxes` is empty. | `bool` | `true` | no |
| mail_from_domain | Custom MAIL FROM domain. Null uses `mail.<domain_name>`. | `string` | `null` | no |
| mail_from_mx_record | MX value for the custom MAIL FROM domain. Null uses `10 feedback-smtp.<region>.amazonses.com`. | `string` | `null` | no |
| mail_from_spf_record | SPF TXT value for the custom MAIL FROM domain. Null uses `v=spf1 include:amazonses.com ~all`. | `string` | `null` | no |
| mailboxes | Local part to forward-to address. Domain resources are created only when this map is non-empty and `enabled` is true. | `map(string)` | `{}` | no |
| region | Region embedded in MAIL FROM record values. Null reads the caller region. | `string` | `null` | no |
| zone_id | Route 53 hosted zone ID. Null skips record creation and leaves the same records in `dns_records`. | `string` | `null` | no |

## Outputs

| Name | Description |
| --- | --- |
| active | True when the domain identity and its DNS records are created. |
| dns_records | DKIM, custom MAIL FROM, and DMARC records. |
| dkim_tokens | Easy DKIM tokens. Empty when mail is off. |
| domain_identity_arn | ARN of the SES domain identity, or null when mail is off. |
| mail_from_domain | Custom MAIL FROM domain. |
| verified_for_sending_status | Whether the SES domain identity is verified for sending, or null when mail is off. |

## Modules

### inbound

| Name | Description | Type | Default | Required |
| --- | --- | --- | --- | --- |
| domain_name | Domain that receives mail. Recipients are `<local part>@<domain_name>`. | `string` | n/a | yes |
| abort_incomplete_multipart_days | Days after which incomplete multipart uploads in the mail bucket are aborted. | `number` | `1` | no |
| account_id | Account ID used in receipt-rule ARNs, the identity ARN, and the log resource. Null reads the caller account. | `string` | `null` | no |
| architectures | Lambda instruction set architectures. | `list(string)` | `["arm64"]` | no |
| assume_role_policy | Trust policy JSON for the forwarder role. | `string` | Lambda service trust | no |
| bucket_name | Name of the S3 bucket that stores raw inbound messages. Null leaves every inbound resource uncreated. | `string` | `null` | no |
| chain_receipt_rules | Chain receipt rules with `after` in sorted local-part order. False avoids a create race on a fresh multi-mailbox apply. | `bool` | `false` | no |
| denied_principal_arns | Principal ARN patterns denied `s3:*` on the mail bucket. Empty omits that statement. Order is preserved. | `list(string)` | `[]` | no |
| denied_principal_sid | Sid of the statement created from `denied_principal_arns`. | `string` | `"DenyPrincipalArns"` | no |
| dns_ttl | TTL of the inbound MX record. | `number` | `300` | no |
| enabled | Create inbound resources. Also off when `mailboxes` is empty or `bucket_name` is null. | `bool` | `true` | no |
| function_description | Forwarder function description. | `string` | `"Forwards mail received for the configured mailboxes."` | no |
| function_name | Forwarder function name. The log group defaults to `/aws/lambda/<function_name>`. | `string` | `"mail-forwarder"` | no |
| handler | Forwarder handler, `module.function`. | `string` | `"mail_forwarder.handler.handler"` | no |
| inbound_mx_record | MX value for the receiving domain. Null uses `10 inbound-smtp.<region>.amazonaws.com`. | `string` | `null` | no |
| lambda_invocation_type | Invocation type of the receipt rule's Lambda action. | `string` | `"Event"` | no |
| lambda_permission_statement_prefix | Statement IDs are `<prefix>-<local part>`, with dots replaced by underscores. | `string` | `"AllowSesReceipt"` | no |
| lifecycle_rule_id | ID of the bucket lifecycle rule that expires stored messages. | `string` | `"expire-mail"` | no |
| log_group_name | Forwarder log group name. Null uses `/aws/lambda/<function_name>`. | `string` | `null` | no |
| log_level | Value of the `LOG_LEVEL` environment variable. | `string` | `"INFO"` | no |
| log_retention_days | Retention of the forwarder log group. | `number` | `30` | no |
| mailboxes | Local part to forward-to address. Inbound resources are omitted when this map is empty. | `map(string)` | `{}` | no |
| memory_mb | Forwarder memory in MB. | `number` | `256` | no |
| object_key_prefix | Prefix for stored messages. Include the trailing slash. Receipt keys are `<prefix><local part>/`. | `string` | `"inbound/"` | no |
| package_path | Deployment zip. Filename is this path and `source_code_hash` is `filebase64sha256` of it. Required when `enabled` is true, `mailboxes` is not empty, and `bucket_name` is set. | `string` | `null` | no |
| receipt_rule_enabled | Whether each receipt rule is enabled. | `bool` | `true` | no |
| receipt_rule_name_prefix | Receipt rules are named `<prefix>-forward-<local part>` unless `receipt_rule_names` sets that local part. | `string` | `"mail"` | no |
| receipt_rule_names | Optional exact receipt rule name for a local part. | `map(string)` | `{}` | no |
| region | Region used in receipt-rule ARNs, the log resource, and the inbound MX value. Null reads the caller region. | `string` | `null` | no |
| reserved_concurrency | Reserved concurrent executions. `-1` leaves the function unreserved. | `number` | `-1` | no |
| retention_days | Days before stored messages expire. | `number` | `30` | no |
| role_name | Name of the forwarder execution role. | `string` | `"mail-forwarder"` | no |
| role_path | Path of the forwarder execution role, including the leading and trailing slashes. | `string` | `"/"` | no |
| role_policy_name | Name of the inline policy on the forwarder role. | `string` | `"runtime"` | no |
| rule_set_name | Name of an existing SES receipt rule set. This module adds rules and does not create or activate a set. | `string` | `"mail"` | no |
| runtime | Lambda runtime. | `string` | `"python3.14"` | no |
| scan_enabled | Whether SES spam and virus scanning is enabled on each receipt rule. | `bool` | `true` | no |
| sender_name | Display name set on `FORWARD_SENDER_NAME`. | `string` | `"Mail"` | no |
| timeout_seconds | Forwarder timeout in seconds. | `number` | `30` | no |
| tls_policy | TLS policy of each receipt rule. | `string` | `"Require"` | no |
| verify_forward_to | Create an SES email identity for each forward-to address. | `bool` | `true` | no |
| zone_id | Route 53 hosted zone ID for the inbound MX record. Null skips record creation. | `string` | `null` | no |

### inbound outputs

| Name | Description |
| --- | --- |
| active | True when inbound resources are created. |
| bucket_arn | Mail bucket ARN, or null when inbound is off. |
| bucket_id | Mail bucket name, or null when inbound is off. |
| dns_records | Inbound MX record. |
| function_arn | Forwarder function ARN, or null when inbound is off. |
| function_name | Forwarder function name, or null when inbound is off. |
| log_group_name | Forwarder log group name, or null when inbound is off. |
| receipt_rule_arns | Local part to computed receipt rule ARN. |
| receipt_rule_names | Local part to receipt rule name. |
| role_arn | Forwarder role ARN, or null when inbound is off. |
| role_name | Forwarder role name, or null when inbound is off. |

## Tests

`terraform test` uses `mock_provider "aws"` and does not call AWS. Pytest covers the forwarder.

```bash
mkdir -p build && cd modules/inbound/src && zip -r ../../../build/forwarder.zip . -x '*__pycache__*' '*.pyc'
terraform init -backend=false
terraform test
terraform -chdir=modules/inbound init -backend=false
terraform -chdir=modules/inbound test
python -m pytest
```
