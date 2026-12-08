variable "domain_name" {
  description = "Domain that receives mail, such as example.com. Recipients are <local part>@<domain_name>."
  type        = string
}

variable "zone_id" {
  description = "Route 53 hosted zone ID for the inbound MX record. Null skips record creation and leaves the record in dns_records."
  type        = string
  default     = null
}

variable "enabled" {
  description = "Create inbound resources. Also off when mailboxes is empty or bucket_name is null."
  type        = bool
  default     = true
}

variable "mailboxes" {
  description = "Local part to forward-to address. Inbound resources are omitted when this map is empty. Keys must match ^[a-z0-9][a-z0-9.-]{0,31}$ and values must be email addresses."
  type        = map(string)
  default     = {}

  validation {
    condition = alltrue([
      for local_part, address in var.mailboxes :
      can(regex("^[a-z0-9][a-z0-9.-]{0,31}$", local_part)) && can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", address))
    ])
    error_message = "Mailbox keys must be lowercase local parts matching ^[a-z0-9][a-z0-9.-]{0,31}$ and values must be email addresses."
  }
}

variable "region" {
  description = "Region used in receipt-rule ARNs, the log resource, and the inbound MX value. Null reads the caller region. Set it when adopting existing resources so no data source is added."
  type        = string
  default     = null
}

variable "account_id" {
  description = "Account ID used in receipt-rule ARNs, the identity ARN, and the log resource. Null reads the caller account. Set it when adopting existing resources so no data source is added."
  type        = string
  default     = null
}

variable "bucket_name" {
  description = "Name of the S3 bucket that stores raw inbound messages. Null leaves every inbound resource uncreated."
  type        = string
  default     = null
}

variable "object_key_prefix" {
  description = "Prefix for stored messages. Receipt keys are <prefix><local part>/ and the bucket policy allows <prefix>*. Include the trailing slash."
  type        = string
  default     = "inbound/"
}

variable "retention_days" {
  description = "Days before stored messages expire."
  type        = number
  default     = 30
}

variable "lifecycle_rule_id" {
  description = "ID of the bucket lifecycle rule that expires stored messages."
  type        = string
  default     = "expire-mail"
}

variable "abort_incomplete_multipart_days" {
  description = "Days after which incomplete multipart uploads in the mail bucket are aborted."
  type        = number
  default     = 1
}

variable "denied_principal_arns" {
  description = "Principal ARN patterns denied s3:* on the mail bucket. Empty omits that statement. Order is preserved."
  type        = list(string)
  default     = []
}

variable "denied_principal_sid" {
  description = "Sid of the statement created from denied_principal_arns."
  type        = string
  default     = "DenyPrincipalArns"
}

variable "role_name" {
  description = "Name of the forwarder execution role."
  type        = string
  default     = "mail-forwarder"
}

variable "role_path" {
  description = "Path of the forwarder execution role. Pass it exactly, including the leading and trailing slashes."
  type        = string
  default     = "/"
}

variable "role_policy_name" {
  description = "Name of the inline policy on the forwarder role."
  type        = string
  default     = "runtime"
}

variable "assume_role_policy" {
  description = "Trust policy JSON for the forwarder role. Pass an existing document through unchanged when moving a role into this module."
  type        = string
  default     = "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Action\":\"sts:AssumeRole\",\"Principal\":{\"Service\":\"lambda.amazonaws.com\"}}]}"
}

variable "function_name" {
  description = "Forwarder function name. The log group defaults to /aws/lambda/<function_name>."
  type        = string
  default     = "mail-forwarder"
}

variable "function_description" {
  description = "Forwarder function description."
  type        = string
  default     = "Forwards mail received for the configured mailboxes."
}

variable "log_group_name" {
  description = "Forwarder log group name. Null uses /aws/lambda/<function_name>."
  type        = string
  default     = null
}

variable "package_path" {
  description = "Deployment zip. The function filename is this path and source_code_hash is filebase64sha256 of it. Required when enabled is true, mailboxes is not empty, and bucket_name is set; null is accepted while inbound mail is off."
  type        = string
  default     = null

  validation {
    condition     = var.package_path != null || !var.enabled || length(var.mailboxes) == 0 || var.bucket_name == null
    error_message = "Set package_path to the forwarder zip when inbound mail is enabled, mailboxes is not empty, and bucket_name is set."
  }
}

variable "handler" {
  description = "Forwarder handler, module.function."
  type        = string
  default     = "mail_forwarder.handler.handler"
}

variable "runtime" {
  description = "Lambda runtime."
  type        = string
  default     = "python3.14"
}

variable "architectures" {
  description = "Lambda instruction set architectures."
  type        = list(string)
  default     = ["arm64"]
}

variable "timeout_seconds" {
  description = "Forwarder timeout in seconds."
  type        = number
  default     = 30
}

variable "memory_mb" {
  description = "Forwarder memory in MB."
  type        = number
  default     = 256
}

variable "reserved_concurrency" {
  description = "Reserved concurrent executions. -1 leaves the function unreserved."
  type        = number
  default     = -1
}

variable "log_retention_days" {
  description = "Retention of the forwarder log group."
  type        = number
  default     = 30
}

variable "sender_name" {
  description = "Display name set on FORWARD_SENDER_NAME and appended when a message is forwarded."
  type        = string
  default     = "Mail"
}

variable "log_level" {
  description = "Value of the LOG_LEVEL environment variable."
  type        = string
  default     = "INFO"
}

variable "rule_set_name" {
  description = "Name of an existing SES receipt rule set. This module adds rules to it and does not create or activate a rule set."
  type        = string
  default     = "mail"
}

variable "receipt_rule_name_prefix" {
  description = "Receipt rules are named <prefix>-forward-<local part> unless receipt_rule_names sets that local part."
  type        = string
  default     = "mail"
}

variable "receipt_rule_names" {
  description = "Optional exact receipt rule name for a local part. Missing local parts use receipt_rule_name_prefix."
  type        = map(string)
  default     = {}
}

variable "lambda_permission_statement_prefix" {
  description = "Lambda permission statement IDs are <prefix>-<local part> with dots in the local part replaced by underscores."
  type        = string
  default     = "AllowSesReceipt"
}

variable "receipt_rule_enabled" {
  description = "Whether each receipt rule is enabled."
  type        = bool
  default     = true
}

variable "chain_receipt_rules" {
  description = "Set after so each receipt rule follows the previous one in sorted local-part order. The first rule's after stays null. Leave this false for a new stack: SES creates for_each rules in parallel, so a fresh multi-mailbox apply can fail with RuleDoesNotExist when chaining is on. Set true to keep rules that are already chained."
  type        = bool
  default     = false
}

variable "verify_forward_to" {
  description = "Create an SES email identity for each forward-to address so SES can verify it. Set false to skip those identities."
  type        = bool
  default     = true
}

variable "scan_enabled" {
  description = "Whether SES spam and virus scanning is enabled on each receipt rule."
  type        = bool
  default     = true
}

variable "tls_policy" {
  description = "TLS policy of each receipt rule."
  type        = string
  default     = "Require"
}

variable "lambda_invocation_type" {
  description = "Invocation type of the receipt rule's Lambda action."
  type        = string
  default     = "Event"
}

variable "dns_ttl" {
  description = "TTL of the inbound MX record."
  type        = number
  default     = 300
}

variable "inbound_mx_record" {
  description = "MX value for the receiving domain. Null uses 10 inbound-smtp.<region>.amazonaws.com."
  type        = string
  default     = null
}
