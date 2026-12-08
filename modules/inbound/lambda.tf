data "archive_file" "forwarder" {
  count = local.active && var.package_path == null ? 1 : 0

  type        = "zip"
  source_dir  = "${path.module}/src"
  output_path = "${path.module}/build/mail_forwarder.zip"
  excludes    = ["**/__pycache__/**", "**/*.pyc"]
}

resource "aws_cloudwatch_log_group" "function" {
  count = local.active ? 1 : 0

  name              = local.log_group_name
  retention_in_days = var.log_retention_days
}

resource "aws_lambda_function" "function" {
  count = local.active ? 1 : 0

  function_name                  = var.function_name
  description                    = var.function_description
  role                           = aws_iam_role.mail_forwarder[0].arn
  runtime                        = var.runtime
  architectures                  = var.architectures
  handler                        = var.handler
  filename                       = var.package_path != null ? var.package_path : data.archive_file.forwarder[0].output_path
  source_code_hash               = var.package_path != null ? filebase64sha256(var.package_path) : data.archive_file.forwarder[0].output_base64sha256
  memory_size                    = var.memory_mb
  timeout                        = var.timeout_seconds
  reserved_concurrent_executions = var.reserved_concurrency

  logging_config {
    log_format = "JSON"
    log_group  = aws_cloudwatch_log_group.function[0].name
  }

  environment {
    variables = {
      MAIL_BUCKET         = aws_s3_bucket.mail[0].id
      MAIL_PREFIX         = var.object_key_prefix
      MAIL_DOMAIN         = var.domain_name
      MAILBOXES           = jsonencode(var.mailboxes)
      FORWARD_SENDER_NAME = var.sender_name
      LOG_LEVEL           = var.log_level
    }
  }
}
