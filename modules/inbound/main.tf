data "aws_region" "current" {
  count = var.region == null ? 1 : 0
}

data "aws_caller_identity" "current" {
  count = var.account_id == null ? 1 : 0
}

locals {
  active     = var.enabled && length(var.mailboxes) > 0 && var.bucket_name != null
  region     = var.region != null ? var.region : data.aws_region.current[0].region
  account_id = var.account_id != null ? var.account_id : data.aws_caller_identity.current[0].account_id

  local_parts = local.active ? sort(keys(var.mailboxes)) : []
  forward_tos = local.active && var.verify_forward_to ? toset(values(var.mailboxes)) : toset([])
  addresses   = [for local_part in local.local_parts : "${local_part}@${var.domain_name}"]

  rule_names = {
    for local_part in local.local_parts : local_part => (
      contains(keys(var.receipt_rule_names), local_part)
      ? var.receipt_rule_names[local_part]
      : "${var.receipt_rule_name_prefix}-forward-${local_part}"
    )
  }

  rule_arn = {
    for local_part, name in local.rule_names :
    local_part => "arn:aws:ses:${local.region}:${local.account_id}:receipt-rule-set/${var.rule_set_name}:receipt-rule/${name}"
  }

  previous = {
    for index, local_part in local.local_parts :
    local_part => index == 0 ? null : local.local_parts[index - 1]
  }

  identity_arn      = "arn:aws:ses:${local.region}:${local.account_id}:identity/${var.domain_name}"
  log_group_name    = var.log_group_name != null ? var.log_group_name : "/aws/lambda/${var.function_name}"
  inbound_mx_record = var.inbound_mx_record != null ? var.inbound_mx_record : "10 inbound-smtp.${local.region}.amazonaws.com"

  dns_records = local.active ? [
    {
      name    = var.domain_name
      type    = "MX"
      ttl     = var.dns_ttl
      records = [local.inbound_mx_record]
    }
  ] : []
}
