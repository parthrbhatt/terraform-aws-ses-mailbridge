variable "domain_name" {
  description = "Domain that receives mail, such as example.com."
  type        = string
}

variable "zone_id" {
  description = "Route 53 hosted zone ID for domain_name. Null skips record creation and leaves the same records in dns_records."
  type        = string
  default     = null
}

variable "enabled" {
  description = "Create domain resources. Also off when mailboxes is empty, so a stack with nowhere to deliver does not publish the domain."
  type        = bool
  default     = true
}

variable "mailboxes" {
  description = "Local part to forward-to address. Domain resources are created only when this map is non-empty and enabled is true. Keys must match ^[a-z0-9][a-z0-9.-]{0,31}$ and values must be email addresses."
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
  description = "Region used in the custom MAIL FROM MX record (10 feedback-smtp.<region>.amazonses.com). Null reads the caller region. Set it when adopting existing records so no data source is added."
  type        = string
  default     = null
}

variable "mail_from_domain" {
  description = "Custom MAIL FROM domain. Null uses mail.<domain_name>."
  type        = string
  default     = null
}

variable "dmarc_policy" {
  description = "Value placed after p= in the DMARC TXT record. Ignored when dmarc_record is set."
  type        = string
  default     = "none"
}

variable "dmarc_record" {
  description = "Full DMARC TXT value. Null uses v=DMARC1; p=<dmarc_policy>."
  type        = string
  default     = null
}

variable "dkim_signing_key_length" {
  description = "Easy DKIM next signing key length."
  type        = string
  default     = "RSA_2048_BIT"
}

variable "behavior_on_mx_failure" {
  description = "MAIL FROM behavior when the custom MAIL FROM MX lookup fails."
  type        = string
  default     = "USE_DEFAULT_VALUE"
}

variable "dkim_ttl" {
  description = "TTL of the Easy DKIM CNAME records."
  type        = number
  default     = 1800
}

variable "dns_ttl" {
  description = "TTL of the MAIL FROM and DMARC records."
  type        = number
  default     = 300
}

variable "mail_from_mx_record" {
  description = "MX value for the custom MAIL FROM domain. Null uses 10 feedback-smtp.<region>.amazonses.com."
  type        = string
  default     = null
}

variable "mail_from_spf_record" {
  description = "SPF TXT value for the custom MAIL FROM domain. Null uses v=spf1 include:amazonses.com ~all."
  type        = string
  default     = null
}
