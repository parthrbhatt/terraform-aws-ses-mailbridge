output "dns_records" {
  description = "Domain and inbound DNS records."
  value       = concat(module.mail.dns_records, module.inbound.dns_records)
}

output "forwarder_name" {
  description = "Inbound forwarder function name."
  value       = module.inbound.function_name
}
