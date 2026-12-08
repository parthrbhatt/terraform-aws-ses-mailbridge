output "active" {
  description = "True when inbound resources are created."
  value       = local.active
}

output "bucket_id" {
  description = "Mail bucket name, or null when inbound is off."
  value       = local.active ? aws_s3_bucket.mail[0].id : null
}

output "bucket_arn" {
  description = "Mail bucket ARN, or null when inbound is off."
  value       = local.active ? aws_s3_bucket.mail[0].arn : null
}

output "role_name" {
  description = "Forwarder role name, or null when inbound is off."
  value       = local.active ? aws_iam_role.mail_forwarder[0].name : null
}

output "role_arn" {
  description = "Forwarder role ARN, or null when inbound is off."
  value       = local.active ? aws_iam_role.mail_forwarder[0].arn : null
}

output "function_name" {
  description = "Forwarder function name, or null when inbound is off."
  value       = local.active ? aws_lambda_function.function[0].function_name : null
}

output "function_arn" {
  description = "Forwarder function ARN, or null when inbound is off."
  value       = local.active ? aws_lambda_function.function[0].arn : null
}

output "log_group_name" {
  description = "Forwarder log group name, or null when inbound is off."
  value       = local.active ? aws_cloudwatch_log_group.function[0].name : null
}

output "receipt_rule_names" {
  description = "Local part to receipt rule name. Empty when inbound is off."
  value       = local.rule_names
}

output "receipt_rule_arns" {
  description = "Local part to computed receipt rule ARN. These strings are not read from the rule resource."
  value       = local.rule_arn
}

output "dns_records" {
  description = "Inbound MX record. Add it at the DNS host when zone_id is null."
  value       = local.dns_records
}
