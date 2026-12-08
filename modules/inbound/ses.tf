resource "aws_sesv2_email_identity" "forward_to" {
  for_each = local.forward_tos

  email_identity = each.value
}

resource "aws_lambda_permission" "mail_forwarder" {
  for_each = local.rule_names

  statement_id   = "${var.lambda_permission_statement_prefix}-${replace(each.key, ".", "_")}"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.function[0].function_name
  principal      = "ses.amazonaws.com"
  source_account = local.account_id
  source_arn     = local.rule_arn[each.key]
}

resource "aws_ses_receipt_rule" "forward" {
  for_each = local.rule_names

  name          = each.value
  rule_set_name = var.rule_set_name
  recipients    = ["${each.key}@${var.domain_name}"]
  enabled       = var.receipt_rule_enabled
  scan_enabled  = var.scan_enabled
  tls_policy    = var.tls_policy
  after         = var.chain_receipt_rules && local.previous[each.key] != null ? local.rule_names[local.previous[each.key]] : null

  s3_action {
    position          = 1
    bucket_name       = aws_s3_bucket.mail[0].id
    object_key_prefix = "${var.object_key_prefix}${each.key}/"
  }

  lambda_action {
    position        = 2
    function_arn    = aws_lambda_function.function[0].arn
    invocation_type = var.lambda_invocation_type
  }

  depends_on = [aws_s3_bucket_policy.mail, aws_lambda_permission.mail_forwarder]
}
