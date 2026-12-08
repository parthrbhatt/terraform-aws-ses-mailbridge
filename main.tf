data "aws_region" "current" {
  count = var.region == null ? 1 : 0
}

locals {
  active           = var.enabled && length(var.mailboxes) > 0
  region           = var.region != null ? var.region : data.aws_region.current[0].region
  mail_from_domain = var.mail_from_domain != null ? var.mail_from_domain : "mail.${var.domain_name}"
  dns              = local.active && var.zone_id != null

  mail_from_mx_record  = var.mail_from_mx_record != null ? var.mail_from_mx_record : "10 feedback-smtp.${local.region}.amazonses.com"
  mail_from_spf_record = var.mail_from_spf_record != null ? var.mail_from_spf_record : "v=spf1 include:amazonses.com ~all"
  dmarc_record         = var.dmarc_record != null ? var.dmarc_record : "v=DMARC1; p=${var.dmarc_policy}"

  dkim_dns = local.active ? [
    for index in range(3) : {
      name    = "${aws_sesv2_email_identity.domain[0].dkim_signing_attributes[0].tokens[index]}._domainkey.${var.domain_name}"
      type    = "CNAME"
      ttl     = var.dkim_ttl
      records = ["${aws_sesv2_email_identity.domain[0].dkim_signing_attributes[0].tokens[index]}.dkim.amazonses.com"]
    }
  ] : []

  static_dns = local.active ? [
    {
      name    = local.mail_from_domain
      type    = "MX"
      ttl     = var.dns_ttl
      records = [local.mail_from_mx_record]
    },
    {
      name    = local.mail_from_domain
      type    = "TXT"
      ttl     = var.dns_ttl
      records = [local.mail_from_spf_record]
    },
    {
      name    = "_dmarc.${var.domain_name}"
      type    = "TXT"
      ttl     = var.dns_ttl
      records = [local.dmarc_record]
    },
  ] : []

  dns_records = concat(local.dkim_dns, local.static_dns)
}

resource "aws_sesv2_email_identity" "domain" {
  count = local.active ? 1 : 0

  email_identity = var.domain_name

  dkim_signing_attributes {
    next_signing_key_length = var.dkim_signing_key_length
  }
}

resource "aws_route53_record" "mail_dkim" {
  count = local.dns ? 3 : 0

  zone_id = var.zone_id
  name    = local.dkim_dns[count.index].name
  type    = "CNAME"
  ttl     = var.dkim_ttl
  records = local.dkim_dns[count.index].records
}

resource "aws_sesv2_email_identity_mail_from_attributes" "domain" {
  count = local.active ? 1 : 0

  email_identity         = aws_sesv2_email_identity.domain[0].email_identity
  mail_from_domain       = local.mail_from_domain
  behavior_on_mx_failure = var.behavior_on_mx_failure
}

resource "aws_route53_record" "mail_from_mx" {
  count = local.dns ? 1 : 0

  zone_id = var.zone_id
  name    = local.mail_from_domain
  type    = "MX"
  ttl     = var.dns_ttl
  records = [local.mail_from_mx_record]
}

resource "aws_route53_record" "mail_from_spf" {
  count = local.dns ? 1 : 0

  zone_id = var.zone_id
  name    = local.mail_from_domain
  type    = "TXT"
  ttl     = var.dns_ttl
  records = [local.mail_from_spf_record]
}

resource "aws_route53_record" "mail_dmarc" {
  count = local.dns ? 1 : 0

  zone_id = var.zone_id
  name    = "_dmarc.${var.domain_name}"
  type    = "TXT"
  ttl     = var.dns_ttl
  records = [local.dmarc_record]
}
