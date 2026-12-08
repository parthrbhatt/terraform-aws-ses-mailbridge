mock_provider "aws" {
  mock_resource "aws_sesv2_email_identity" {
    defaults = {
      arn = "arn:aws:ses:us-east-1:123456789012:identity/example.com"
      dkim_signing_attributes = {
        tokens = ["t1", "t2", "t3"]
      }
    }
  }
}

run "mail_off_with_no_mailboxes" {
  command = plan

  variables {
    domain_name = "example.com"
    mailboxes   = {}
    zone_id     = "Z1234567890EXAMPLE"
    region      = "us-east-1"
  }

  assert {
    condition     = output.active == false
    error_message = "Domain resources stay off when there are no mailboxes."
  }

  assert {
    condition     = length(aws_sesv2_email_identity.domain) == 0 && length(aws_sesv2_email_identity_mail_from_attributes.domain) == 0
    error_message = "No SES identity is created when there are no mailboxes."
  }

  assert {
    condition     = length(aws_route53_record.mail_dkim) == 0 && length(aws_route53_record.mail_from_mx) == 0 && length(aws_route53_record.mail_from_spf) == 0 && length(aws_route53_record.mail_dmarc) == 0
    error_message = "No DNS records are created when there are no mailboxes."
  }

  assert {
    condition     = length(output.dns_records) == 0 && length(output.dkim_tokens) == 0 && output.domain_identity_arn == null
    error_message = "Outputs are empty when mail is off."
  }

  assert {
    condition     = length(data.aws_region.current) == 0
    error_message = "A provided region does not read the caller region."
  }
}

run "mail_off_when_disabled" {
  command = plan

  variables {
    domain_name = "example.com"
    enabled     = false
    mailboxes   = { hello = "owner@example.net" }
    zone_id     = "Z1234567890EXAMPLE"
    region      = "us-east-1"
  }

  assert {
    condition     = output.active == false && length(aws_sesv2_email_identity.domain) == 0 && length(output.dns_records) == 0
    error_message = "enabled = false leaves the domain uncreated."
  }
}

run "records_created_in_the_zone" {
  command = plan

  override_resource {
    target          = aws_sesv2_email_identity.domain
    override_during = plan

    values = {
      arn            = "arn:aws:ses:us-east-1:123456789012:identity/example.com"
      email_identity = "example.com"
      dkim_signing_attributes = {
        next_signing_key_length = "RSA_2048_BIT"
        tokens                  = ["t1", "t2", "t3"]
      }
    }
  }

  variables {
    domain_name  = "example.com"
    region       = "us-east-1"
    zone_id      = "Z1234567890EXAMPLE"
    mailboxes    = { hello = "owner@example.net" }
    dmarc_policy = "quarantine"
    dkim_ttl     = 1800
    dns_ttl      = 300
  }

  assert {
    condition     = length(aws_sesv2_email_identity.domain) == 1 && aws_sesv2_email_identity.domain[0].email_identity == "example.com"
    error_message = "The domain identity uses the domain name."
  }

  assert {
    condition     = aws_sesv2_email_identity.domain[0].dkim_signing_attributes[0].next_signing_key_length == "RSA_2048_BIT"
    error_message = "Easy DKIM requests an RSA 2048 signing key."
  }

  assert {
    condition     = length(aws_route53_record.mail_dkim) == 3
    error_message = "Easy DKIM publishes three CNAMEs."
  }

  assert {
    condition = alltrue([
      for index in range(3) :
      aws_route53_record.mail_dkim[index].type == "CNAME"
      && aws_route53_record.mail_dkim[index].ttl == 1800
      && aws_route53_record.mail_dkim[index].zone_id == "Z1234567890EXAMPLE"
      && aws_route53_record.mail_dkim[index].name == "${["t1", "t2", "t3"][index]}._domainkey.example.com"
      && jsonencode(aws_route53_record.mail_dkim[index].records) == jsonencode(["${["t1", "t2", "t3"][index]}.dkim.amazonses.com"])
    ])
    error_message = "DKIM CNAMEs use the identity tokens, TTL 1800, and the amazonses target."
  }

  assert {
    condition = (
      length(aws_route53_record.mail_from_mx) == 1
      && aws_route53_record.mail_from_mx[0].name == "mail.example.com"
      && aws_route53_record.mail_from_mx[0].type == "MX"
      && aws_route53_record.mail_from_mx[0].ttl == 300
      && jsonencode(aws_route53_record.mail_from_mx[0].records) == jsonencode(["10 feedback-smtp.us-east-1.amazonses.com"])
    )
    error_message = "MAIL FROM MX is mail.<domain> with the feedback SMTP host."
  }

  assert {
    condition = (
      aws_route53_record.mail_from_spf[0].name == "mail.example.com"
      && aws_route53_record.mail_from_spf[0].type == "TXT"
      && aws_route53_record.mail_from_spf[0].ttl == 300
      && jsonencode(aws_route53_record.mail_from_spf[0].records) == jsonencode(["v=spf1 include:amazonses.com ~all"])
    )
    error_message = "MAIL FROM SPF allows amazonses.com."
  }

  assert {
    condition = (
      aws_route53_record.mail_dmarc[0].name == "_dmarc.example.com"
      && aws_route53_record.mail_dmarc[0].type == "TXT"
      && aws_route53_record.mail_dmarc[0].ttl == 300
      && jsonencode(aws_route53_record.mail_dmarc[0].records) == jsonencode(["v=DMARC1; p=quarantine"])
    )
    error_message = "DMARC is published at _dmarc.<domain> from dmarc_policy."
  }

  assert {
    condition     = aws_sesv2_email_identity_mail_from_attributes.domain[0].mail_from_domain == "mail.example.com" && aws_sesv2_email_identity_mail_from_attributes.domain[0].behavior_on_mx_failure == "USE_DEFAULT_VALUE"
    error_message = "MAIL FROM uses mail.<domain> and USE_DEFAULT_VALUE."
  }

  assert {
    condition     = length(data.aws_region.current) == 0 && output.mail_from_domain == "mail.example.com" && length(output.dns_records) == 6
    error_message = "Records are created and exported, and the region input skips the data source."
  }
}

run "records_output_when_zone_is_null" {
  command = plan

  override_resource {
    target          = aws_sesv2_email_identity.domain
    override_during = plan

    values = {
      arn            = "arn:aws:ses:us-east-1:123456789012:identity/example.com"
      email_identity = "example.com"
      dkim_signing_attributes = {
        tokens = ["t1", "t2", "t3"]
      }
    }
  }

  variables {
    domain_name  = "example.com"
    region       = "eu-west-1"
    zone_id      = null
    mailboxes    = { hello = "owner@example.net" }
    dmarc_policy = "none"
  }

  assert {
    condition     = length(aws_sesv2_email_identity.domain) == 1
    error_message = "The domain identity is created without a hosted zone."
  }

  assert {
    condition     = length(aws_route53_record.mail_dkim) == 0 && length(aws_route53_record.mail_from_mx) == 0 && length(aws_route53_record.mail_from_spf) == 0 && length(aws_route53_record.mail_dmarc) == 0
    error_message = "No Route 53 records are created when zone_id is null."
  }

  assert {
    condition = jsonencode(output.dns_records) == jsonencode([
      { name = "t1._domainkey.example.com", type = "CNAME", ttl = 1800, records = ["t1.dkim.amazonses.com"] },
      { name = "t2._domainkey.example.com", type = "CNAME", ttl = 1800, records = ["t2.dkim.amazonses.com"] },
      { name = "t3._domainkey.example.com", type = "CNAME", ttl = 1800, records = ["t3.dkim.amazonses.com"] },
      { name = "mail.example.com", type = "MX", ttl = 300, records = ["10 feedback-smtp.eu-west-1.amazonses.com"] },
      { name = "mail.example.com", type = "TXT", ttl = 300, records = ["v=spf1 include:amazonses.com ~all"] },
      { name = "_dmarc.example.com", type = "TXT", ttl = 300, records = ["v=DMARC1; p=none"] },
    ])
    error_message = "dns_records carries the records the operator adds at another DNS host."
  }
}

run "region_defaults_to_the_caller" {
  command = plan

  override_data {
    target          = data.aws_region.current
    override_during = plan

    values = {
      region = "us-west-2"
    }
  }

  variables {
    domain_name = "example.com"
    mailboxes   = { hello = "owner@example.net" }
    zone_id     = "Z1234567890EXAMPLE"
  }

  assert {
    condition     = length(data.aws_region.current) == 1 && jsonencode(aws_route53_record.mail_from_mx[0].records) == jsonencode(["10 feedback-smtp.us-west-2.amazonses.com"])
    error_message = "With no region input, MAIL FROM uses the caller region."
  }
}

run "record_values_pass_through" {
  command = plan

  variables {
    domain_name          = "example.com"
    region               = "us-east-1"
    zone_id              = "Z1234567890EXAMPLE"
    mailboxes            = { hello = "owner@example.net" }
    mail_from_domain     = "bounce.example.com"
    dmarc_record         = "v=DMARC1; p=reject; rua=mailto:dmarc@example.net"
    dkim_ttl             = 60
    dns_ttl              = 120
    mail_from_mx_record  = "10 feedback.example.net"
    mail_from_spf_record = "v=spf1 -all"
  }

  assert {
    condition = (
      aws_route53_record.mail_dkim[0].ttl == 60
      && aws_route53_record.mail_from_mx[0].name == "bounce.example.com"
      && aws_route53_record.mail_from_mx[0].ttl == 120
      && jsonencode(aws_route53_record.mail_from_mx[0].records) == jsonencode(["10 feedback.example.net"])
      && jsonencode(aws_route53_record.mail_from_spf[0].records) == jsonencode(["v=spf1 -all"])
      && aws_route53_record.mail_dmarc[0].ttl == 120
      && jsonencode(aws_route53_record.mail_dmarc[0].records) == jsonencode(["v=DMARC1; p=reject; rua=mailto:dmarc@example.net"])
    )
    error_message = "TTL, MAIL FROM domain, and record values are the ones passed in."
  }
}

run "mailbox_keys_must_be_lowercase_local_parts" {
  command = plan

  variables {
    domain_name = "example.com"
    mailboxes   = { Hello = "not-an-email" }
  }

  expect_failures = [var.mailboxes]
}
