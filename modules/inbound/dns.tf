resource "aws_route53_record" "mail_mx" {
  count = local.active && var.zone_id != null ? 1 : 0

  zone_id = var.zone_id
  name    = var.domain_name
  type    = "MX"
  ttl     = var.dns_ttl
  records = [local.inbound_mx_record]
}
