output "active" {
  description = "True when the domain identity and its DNS records are created."
  value       = local.active
}

output "domain_identity_arn" {
  description = "ARN of the SES domain identity, or null when mail is off."
  value       = local.active ? aws_sesv2_email_identity.domain[0].arn : null
}

output "verified_for_sending_status" {
  description = "Whether the SES domain identity is verified for sending, or null when mail is off."
  value       = local.active ? aws_sesv2_email_identity.domain[0].verified_for_sending_status : null
}

output "mail_from_domain" {
  description = "Custom MAIL FROM domain."
  value       = local.mail_from_domain
}

output "dkim_tokens" {
  description = "Easy DKIM tokens. Empty when mail is off."
  value       = local.active ? aws_sesv2_email_identity.domain[0].dkim_signing_attributes[0].tokens : []
}

output "dns_records" {
  description = "DKIM, custom MAIL FROM, and DMARC records. Add them at the DNS host when zone_id is null."
  value       = local.dns_records
}
