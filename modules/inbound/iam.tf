resource "aws_iam_role" "mail_forwarder" {
  count = local.active ? 1 : 0

  name               = var.role_name
  path               = var.role_path
  assume_role_policy = var.assume_role_policy
}

resource "aws_iam_role_policy" "mail_forwarder" {
  count = local.active ? 1 : 0

  name = var.role_policy_name
  role = aws_iam_role.mail_forwarder[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ReadStoredMail"
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = "${aws_s3_bucket.mail[0].arn}/${var.object_key_prefix}*"
      },
      {
        Sid    = "SendFromMailbox"
        Effect = "Allow"
        Action = "ses:SendRawEmail"
        Resource = concat(
          [local.identity_arn],
          [for address in sort(tolist(local.forward_tos)) : aws_sesv2_email_identity.forward_to[address].arn],
        )
        Condition = {
          StringEquals = {
            "ses:FromAddress" = local.addresses
          }
        }
      },
      {
        Sid      = "WriteOwnLogs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "arn:aws:logs:${local.region}:${local.account_id}:log-group:${local.log_group_name}:*"
      },
    ]
  })
}
