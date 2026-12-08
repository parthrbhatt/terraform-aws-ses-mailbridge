mock_provider "aws" {}

run "mail_off_with_no_mailboxes" {
  command = plan

  variables {
    domain_name = "example.com"
    mailboxes   = {}
    bucket_name = "example-com-mail"
    region      = "us-east-1"
    account_id  = "123456789012"
  }

  assert {
    condition     = output.active == false
    error_message = "Inbound stays off when there are no mailboxes."
  }

  assert {
    condition = (
      length(aws_s3_bucket.mail) == 0
      && length(aws_s3_bucket_ownership_controls.mail) == 0
      && length(aws_s3_bucket_public_access_block.mail) == 0
      && length(aws_s3_bucket_server_side_encryption_configuration.mail) == 0
      && length(aws_s3_bucket_lifecycle_configuration.mail) == 0
      && length(aws_s3_bucket_policy.mail) == 0
      && length(aws_iam_role.mail_forwarder) == 0
      && length(aws_iam_role_policy.mail_forwarder) == 0
      && length(aws_cloudwatch_log_group.function) == 0
      && length(aws_lambda_function.function) == 0
      && length(aws_lambda_permission.mail_forwarder) == 0
      && length(aws_ses_receipt_rule.forward) == 0
      && length(aws_sesv2_email_identity.forward_to) == 0
      && length(aws_route53_record.mail_mx) == 0
    )
    error_message = "Every inbound resource has count 0 when there are no mailboxes."
  }

  assert {
    condition     = output.bucket_id == null && output.function_name == null && length(output.receipt_rule_names) == 0 && length(output.dns_records) == 0
    error_message = "Outputs are empty when inbound is off."
  }
}

run "mail_off_without_a_bucket" {
  command = plan

  variables {
    domain_name  = "example.com"
    mailboxes    = { hello = "owner@example.net" }
    bucket_name  = null
    region       = "us-east-1"
    account_id   = "123456789012"
    package_path = "tests/fixtures/package.zip"
  }

  assert {
    condition     = output.active == false && length(aws_lambda_function.function) == 0 && length(aws_ses_receipt_rule.forward) == 0
    error_message = "A null bucket name leaves inbound off even when mailboxes are set."
  }
}

run "mail_off_when_disabled" {
  command = plan

  variables {
    domain_name  = "example.com"
    enabled      = false
    mailboxes    = { hello = "owner@example.net" }
    bucket_name  = "example-com-mail"
    region       = "us-east-1"
    account_id   = "123456789012"
    package_path = "tests/fixtures/package.zip"
  }

  assert {
    condition     = output.active == false && length(aws_s3_bucket.mail) == 0
    error_message = "enabled = false leaves inbound uncreated."
  }
}

run "names_and_policy_pass_through" {
  command = plan

  override_resource {
    target          = aws_s3_bucket.mail
    override_during = plan

    values = {
      arn    = "arn:aws:s3:::example-com-mail"
      bucket = "example-com-mail"
      id     = "example-com-mail"
    }
  }

  override_resource {
    target          = aws_sesv2_email_identity.forward_to
    override_during = plan

    values = {
      arn = "arn:aws:ses:us-east-1:123456789012:identity/forward@example.net"
    }
  }

  variables {
    domain_name = "example.com"
    region      = "us-east-1"
    account_id  = "123456789012"
    zone_id     = "Z1234567890EXAMPLE"
    bucket_name = "example-com-mail"
    mailboxes = {
      "a.b" = "desk@example.net"
      hello = "owner@example.net"
      zulu  = "owner@example.net"
    }
    rule_set_name            = "example-mail"
    receipt_rule_name_prefix = "example"
    role_name                = "example-mail-role"
    role_path                = "/example/"
    function_name            = "example-mail-function"
    sender_name              = "Example"
    assume_role_policy       = "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Principal\":{\"Service\":\"lambda.amazonaws.com\"},\"Action\":\"sts:AssumeRole\"}]}"
    package_path             = "tests/fixtures/package.zip"
    denied_principal_sid     = "DenyCiAndServiceRoles"
    denied_principal_arns = [
      "arn:aws:iam::123456789012:role/ci/*",
      "arn:aws:iam::123456789012:role/service/*",
    ]
    retention_days      = 14
    object_key_prefix   = "inbound/"
    chain_receipt_rules = true
    verify_forward_to   = true
  }

  assert {
    condition     = length(data.aws_region.current) == 0 && length(data.aws_caller_identity.current) == 0
    error_message = "Region and account inputs add no data sources."
  }

  assert {
    condition = (
      aws_iam_role.mail_forwarder[0].name == "example-mail-role"
      && aws_iam_role.mail_forwarder[0].path == "/example/"
      && aws_iam_role.mail_forwarder[0].assume_role_policy == "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Principal\":{\"Service\":\"lambda.amazonaws.com\"},\"Action\":\"sts:AssumeRole\"}]}"
      && aws_iam_role_policy.mail_forwarder[0].name == "runtime"
    )
    error_message = "Role name, path, trust policy, and inline policy name pass through."
  }

  assert {
    condition = (
      aws_lambda_function.function[0].function_name == "example-mail-function"
      && aws_lambda_function.function[0].description == "Forwards mail received for the configured mailboxes."
      && aws_lambda_function.function[0].handler == "mail_forwarder.handler.handler"
      && aws_lambda_function.function[0].runtime == "python3.14"
      && jsonencode(aws_lambda_function.function[0].architectures) == jsonencode(["arm64"])
      && aws_lambda_function.function[0].timeout == 30
      && aws_lambda_function.function[0].memory_size == 256
      && aws_lambda_function.function[0].reserved_concurrent_executions == -1
      && aws_lambda_function.function[0].filename == "tests/fixtures/package.zip"
      && aws_lambda_function.function[0].source_code_hash == filebase64sha256("tests/fixtures/package.zip")
      && aws_lambda_function.function[0].logging_config[0].log_format == "JSON"
      && aws_lambda_function.function[0].logging_config[0].log_group == "/aws/lambda/example-mail-function"
    )
    error_message = "The function keeps the caller zip, hash, and the fixed Lambda settings."
  }

  assert {
    condition = (
      aws_cloudwatch_log_group.function[0].name == "/aws/lambda/example-mail-function"
      && aws_cloudwatch_log_group.function[0].retention_in_days == 30
    )
    error_message = "The log group is /aws/lambda/<function name> retained for 30 days."
  }

  assert {
    condition = jsonencode(aws_lambda_function.function[0].environment[0].variables) == jsonencode({
      MAIL_BUCKET         = aws_s3_bucket.mail[0].id
      MAIL_PREFIX         = "inbound/"
      MAIL_DOMAIN         = "example.com"
      MAILBOXES           = jsonencode({ "a.b" = "desk@example.net", hello = "owner@example.net", zulu = "owner@example.net" })
      FORWARD_SENDER_NAME = "Example"
      LOG_LEVEL           = "INFO"
    })
    error_message = "Environment names and values match the mailbox map and sender."
  }

  assert {
    condition = (
      aws_s3_bucket.mail[0].bucket == "example-com-mail"
      && aws_s3_bucket_ownership_controls.mail[0].rule[0].object_ownership == "BucketOwnerEnforced"
      && aws_s3_bucket_public_access_block.mail[0].block_public_acls == true
      && aws_s3_bucket_public_access_block.mail[0].block_public_policy == true
      && aws_s3_bucket_public_access_block.mail[0].ignore_public_acls == true
      && aws_s3_bucket_public_access_block.mail[0].restrict_public_buckets == true
      && one(one(aws_s3_bucket_server_side_encryption_configuration.mail[0].rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256"
      && aws_s3_bucket_lifecycle_configuration.mail[0].rule[0].id == "expire-mail"
      && aws_s3_bucket_lifecycle_configuration.mail[0].rule[0].expiration[0].days == 14
      && aws_s3_bucket_lifecycle_configuration.mail[0].rule[0].abort_incomplete_multipart_upload[0].days_after_initiation == 1
    )
    error_message = "The bucket name, ownership, public access block, encryption, and lifecycle pass through."
  }

  assert {
    condition = jsonencode([
      for statement in jsondecode(aws_s3_bucket_policy.mail[0].policy).Statement : statement.Sid
    ]) == jsonencode(["AllowSesReceiptRule", "DenyCiAndServiceRoles", "DenyInsecureTransport"])
    error_message = "Bucket policy statements stay in Sid order, including the caller Sid."
  }

  assert {
    condition = (
      jsondecode(aws_s3_bucket_policy.mail[0].policy).Statement[0].Action == "s3:PutObject"
      && jsondecode(aws_s3_bucket_policy.mail[0].policy).Statement[0].Principal.Service == "ses.amazonaws.com"
      && jsondecode(aws_s3_bucket_policy.mail[0].policy).Statement[0].Resource == "${aws_s3_bucket.mail[0].arn}/inbound/*"
      && jsondecode(aws_s3_bucket_policy.mail[0].policy).Statement[0].Condition.StringEquals["aws:SourceAccount"] == "123456789012"
      && jsonencode(jsondecode(aws_s3_bucket_policy.mail[0].policy).Statement[0].Condition.StringEquals["aws:SourceArn"]) == jsonencode([
        "arn:aws:ses:us-east-1:123456789012:receipt-rule-set/example-mail:receipt-rule/example-forward-a.b",
        "arn:aws:ses:us-east-1:123456789012:receipt-rule-set/example-mail:receipt-rule/example-forward-hello",
        "arn:aws:ses:us-east-1:123456789012:receipt-rule-set/example-mail:receipt-rule/example-forward-zulu",
      ])
    )
    error_message = "SES PutObject is limited to this account and these receipt rules, in mailbox order."
  }

  assert {
    condition = (
      jsonencode(jsondecode(aws_s3_bucket_policy.mail[0].policy).Statement[1].Condition.ArnLike["aws:PrincipalArn"]) == jsonencode([
        "arn:aws:iam::123456789012:role/ci/*",
        "arn:aws:iam::123456789012:role/service/*",
      ])
      && jsonencode(jsondecode(aws_s3_bucket_policy.mail[0].policy).Statement[1].Resource) == jsonencode([
        aws_s3_bucket.mail[0].arn,
        "${aws_s3_bucket.mail[0].arn}/*",
      ])
      && jsondecode(aws_s3_bucket_policy.mail[0].policy).Statement[2].Condition.Bool["aws:SecureTransport"] == "false"
    )
    error_message = "Denied principal patterns keep their order, and insecure transport is denied."
  }

  assert {
    condition = jsonencode([
      for statement in jsondecode(aws_iam_role_policy.mail_forwarder[0].policy).Statement : statement.Sid
    ]) == jsonencode(["ReadStoredMail", "SendFromMailbox", "WriteOwnLogs"])
    error_message = "The role policy statements stay in Sid order."
  }

  assert {
    condition = (
      jsondecode(aws_iam_role_policy.mail_forwarder[0].policy).Statement[0].Action == "s3:GetObject"
      && jsondecode(aws_iam_role_policy.mail_forwarder[0].policy).Statement[0].Resource == "${aws_s3_bucket.mail[0].arn}/inbound/*"
      && jsondecode(aws_iam_role_policy.mail_forwarder[0].policy).Statement[1].Action == "ses:SendRawEmail"
      && jsonencode(jsondecode(aws_iam_role_policy.mail_forwarder[0].policy).Statement[1].Condition.StringEquals["ses:FromAddress"]) == jsonencode([
        "a.b@example.com",
        "hello@example.com",
        "zulu@example.com",
      ])
      && jsonencode(jsondecode(aws_iam_role_policy.mail_forwarder[0].policy).Statement[2].Action) == jsonencode(["logs:CreateLogStream", "logs:PutLogEvents"])
      && jsondecode(aws_iam_role_policy.mail_forwarder[0].policy).Statement[2].Resource == "arn:aws:logs:us-east-1:123456789012:log-group:/aws/lambda/example-mail-function:*"
    )
    error_message = "The role may read stored mail, send from the mailboxes, and write its own log streams."
  }

  assert {
    condition     = length(aws_sesv2_email_identity.forward_to) == 2 && aws_sesv2_email_identity.forward_to["desk@example.net"].email_identity == "desk@example.net" && aws_sesv2_email_identity.forward_to["owner@example.net"].email_identity == "owner@example.net"
    error_message = "Forward-to identities are the distinct destination addresses."
  }

  assert {
    condition = (
      aws_ses_receipt_rule.forward["a.b"].name == "example-forward-a.b"
      && aws_ses_receipt_rule.forward["a.b"].rule_set_name == "example-mail"
      && aws_ses_receipt_rule.forward["a.b"].after == null
      && jsonencode(aws_ses_receipt_rule.forward["a.b"].recipients) == jsonencode(["a.b@example.com"])
      && aws_ses_receipt_rule.forward["hello"].after == "example-forward-a.b"
      && aws_ses_receipt_rule.forward["zulu"].after == "example-forward-hello"
      && aws_ses_receipt_rule.forward["hello"].enabled == true
      && aws_ses_receipt_rule.forward["hello"].scan_enabled == true
      && aws_ses_receipt_rule.forward["hello"].tls_policy == "Require"
      && one(aws_ses_receipt_rule.forward["hello"].s3_action).position == 1
      && one(aws_ses_receipt_rule.forward["hello"].s3_action).object_key_prefix == "inbound/hello/"
      && one(aws_ses_receipt_rule.forward["a.b"].s3_action).object_key_prefix == "inbound/a.b/"
      && one(aws_ses_receipt_rule.forward["hello"].lambda_action).position == 2
      && one(aws_ses_receipt_rule.forward["hello"].lambda_action).invocation_type == "Event"
    )
    error_message = "Receipt rules chain in sorted local-part order inside the given rule set."
  }

  assert {
    condition = (
      aws_lambda_permission.mail_forwarder["a.b"].statement_id == "AllowSesReceipt-a_b"
      && aws_lambda_permission.mail_forwarder["hello"].statement_id == "AllowSesReceipt-hello"
      && aws_lambda_permission.mail_forwarder["hello"].action == "lambda:InvokeFunction"
      && aws_lambda_permission.mail_forwarder["hello"].principal == "ses.amazonaws.com"
      && aws_lambda_permission.mail_forwarder["hello"].source_account == "123456789012"
      && aws_lambda_permission.mail_forwarder["hello"].source_arn == "arn:aws:ses:us-east-1:123456789012:receipt-rule-set/example-mail:receipt-rule/example-forward-hello"
    )
    error_message = "Lambda permissions use AllowSesReceipt-<local> and the computed rule ARN."
  }

  assert {
    condition = (
      length(aws_route53_record.mail_mx) == 1
      && aws_route53_record.mail_mx[0].name == "example.com"
      && aws_route53_record.mail_mx[0].type == "MX"
      && aws_route53_record.mail_mx[0].ttl == 300
      && jsonencode(aws_route53_record.mail_mx[0].records) == jsonencode(["10 inbound-smtp.us-east-1.amazonaws.com"])
    )
    error_message = "The inbound MX record points at the regional SES SMTP endpoint."
  }
}

run "mx_is_output_when_zone_is_null" {
  command = plan

  variables {
    domain_name  = "example.com"
    region       = "eu-west-1"
    account_id   = "123456789012"
    zone_id      = null
    bucket_name  = "example-com-mail"
    mailboxes    = { hello = "owner@example.net" }
    package_path = "tests/fixtures/package.zip"
  }

  assert {
    condition     = length(aws_route53_record.mail_mx) == 0
    error_message = "No MX record is created when zone_id is null."
  }

  assert {
    condition = jsonencode(output.dns_records) == jsonencode([
      {
        name    = "example.com"
        type    = "MX"
        ttl     = 300
        records = ["10 inbound-smtp.eu-west-1.amazonaws.com"]
      },
    ])
    error_message = "dns_records carries the inbound MX record for another DNS host."
  }
}

run "default_names" {
  command = plan

  override_resource {
    target          = aws_s3_bucket.mail
    override_during = plan

    values = {
      arn    = "arn:aws:s3:::example-com-mail"
      bucket = "example-com-mail"
      id     = "example-com-mail"
    }
  }

  override_resource {
    target          = aws_sesv2_email_identity.forward_to
    override_during = plan

    values = {
      arn = "arn:aws:ses:us-east-1:123456789012:identity/forward@example.net"
    }
  }

  variables {
    domain_name  = "example.com"
    region       = "us-east-1"
    account_id   = "123456789012"
    bucket_name  = "example-com-mail"
    mailboxes    = { hello = "owner@example.net" }
    package_path = "tests/fixtures/package.zip"
  }

  assert {
    condition = (
      aws_lambda_function.function[0].filename == "tests/fixtures/package.zip"
      && aws_lambda_function.function[0].source_code_hash == filebase64sha256("tests/fixtures/package.zip")
      && aws_lambda_function.function[0].function_name == "mail-forwarder"
      && aws_iam_role.mail_forwarder[0].name == "mail-forwarder"
      && aws_iam_role.mail_forwarder[0].path == "/"
      && aws_ses_receipt_rule.forward["hello"].name == "mail-forward-hello"
      && aws_ses_receipt_rule.forward["hello"].rule_set_name == "mail"
      && aws_lambda_permission.mail_forwarder["hello"].statement_id == "AllowSesReceipt-hello"
      && aws_s3_bucket_lifecycle_configuration.mail[0].rule[0].expiration[0].days == 30
      && aws_lambda_function.function[0].environment[0].variables["FORWARD_SENDER_NAME"] == "Mail"
      && aws_lambda_function.function[0].environment[0].variables["LOG_LEVEL"] == "INFO"
      && aws_lambda_function.function[0].environment[0].variables["MAIL_PREFIX"] == "inbound/"
      && aws_ses_receipt_rule.forward["hello"].after == null
      && length(aws_sesv2_email_identity.forward_to) == 1
    )
    error_message = "The supplied zip and the default names are wired through."
  }

  assert {
    condition = jsonencode([
      for statement in jsondecode(aws_s3_bucket_policy.mail[0].policy).Statement : statement.Sid
    ]) == jsonencode(["AllowSesReceiptRule", "DenyInsecureTransport"])
    error_message = "An empty denied-principal list omits that statement."
  }
}

run "exact_rule_name_override" {
  command = plan

  variables {
    domain_name        = "example.com"
    region             = "us-east-1"
    account_id         = "123456789012"
    bucket_name        = "example-com-mail"
    mailboxes          = { hello = "owner@example.net" }
    package_path       = "tests/fixtures/package.zip"
    receipt_rule_names = { hello = "custom-hello-rule" }
    log_group_name     = "/aws/lambda/custom-log"
  }

  assert {
    condition = (
      aws_ses_receipt_rule.forward["hello"].name == "custom-hello-rule"
      && aws_cloudwatch_log_group.function[0].name == "/aws/lambda/custom-log"
      && aws_lambda_permission.mail_forwarder["hello"].source_arn == "arn:aws:ses:us-east-1:123456789012:receipt-rule-set/mail:receipt-rule/custom-hello-rule"
    )
    error_message = "An explicit rule name and log group replace the generated ones."
  }
}

run "unchained_rules_and_unverified_forwarding" {
  command = plan

  override_resource {
    target          = aws_s3_bucket.mail
    override_during = plan

    values = {
      arn    = "arn:aws:s3:::example-com-mail"
      bucket = "example-com-mail"
      id     = "example-com-mail"
    }
  }

  variables {
    domain_name       = "example.com"
    region            = "us-east-1"
    account_id        = "123456789012"
    bucket_name       = "example-com-mail"
    mailboxes         = { hello = "owner@example.net", support = "desk@example.net" }
    package_path      = "tests/fixtures/package.zip"
    verify_forward_to = false
  }

  assert {
    condition     = length(aws_sesv2_email_identity.forward_to) == 0
    error_message = "Forward-to identities are omitted when verify_forward_to is false."
  }

  assert {
    condition     = aws_ses_receipt_rule.forward["hello"].after == null && aws_ses_receipt_rule.forward["support"].after == null
    error_message = "Receipt rules are not chained unless chain_receipt_rules is true."
  }

  assert {
    condition     = jsonencode(jsondecode(aws_iam_role_policy.mail_forwarder[0].policy).Statement[1].Resource) == jsonencode(["arn:aws:ses:us-east-1:123456789012:identity/example.com"])
    error_message = "Without forward-to identities the send policy only names the domain identity."
  }
}

run "package_path_is_required_when_mail_is_on" {
  command = plan

  variables {
    domain_name = "example.com"
    region      = "us-east-1"
    account_id  = "123456789012"
    bucket_name = "example-com-mail"
    mailboxes   = { hello = "owner@example.net" }
  }

  expect_failures = [var.package_path]
}

run "mailbox_keys_must_be_lowercase_local_parts" {
  command = plan

  variables {
    domain_name  = "example.com"
    region       = "us-east-1"
    account_id   = "123456789012"
    bucket_name  = "example-com-mail"
    package_path = "tests/fixtures/package.zip"
    mailboxes    = { Hello = "not-an-email" }
  }

  expect_failures = [var.mailboxes]
}
