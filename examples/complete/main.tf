provider "aws" {
  region = "us-east-1"
}

locals {
  domain_name = "example.com"
  zone_id     = "Z1234567890EXAMPLE"
  region      = "us-east-1"
  mailboxes = {
    hello = "owner@example.net"
  }
}

data "aws_caller_identity" "current" {}

data "aws_iam_policy_document" "lambda_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

module "mail" {
  source = "../.."

  domain_name  = local.domain_name
  zone_id      = local.zone_id
  region       = local.region
  mailboxes    = local.mailboxes
  dmarc_policy = "none"
}

resource "aws_ses_receipt_rule_set" "mail" {
  rule_set_name = "example-mail"
}

module "inbound" {
  source = "../../modules/inbound"

  domain_name = local.domain_name
  zone_id     = local.zone_id
  region      = local.region
  account_id  = data.aws_caller_identity.current.account_id
  mailboxes   = local.mailboxes
  bucket_name = "example-com-mail"

  rule_set_name            = aws_ses_receipt_rule_set.mail.rule_set_name
  receipt_rule_name_prefix = "example"
  role_name                = "example-mail-forwarder"
  role_path                = "/example/"
  assume_role_policy       = data.aws_iam_policy_document.lambda_trust.json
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
