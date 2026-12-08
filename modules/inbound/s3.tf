resource "aws_s3_bucket" "mail" {
  count = local.active ? 1 : 0

  bucket = var.bucket_name
}

resource "aws_s3_bucket_ownership_controls" "mail" {
  count = local.active ? 1 : 0

  bucket = aws_s3_bucket.mail[0].id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "mail" {
  count = local.active ? 1 : 0

  bucket = aws_s3_bucket.mail[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "mail" {
  count = local.active ? 1 : 0

  bucket = aws_s3_bucket.mail[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "mail" {
  count = local.active ? 1 : 0

  bucket = aws_s3_bucket.mail[0].id

  rule {
    id     = var.lifecycle_rule_id
    status = "Enabled"

    filter {}

    expiration {
      days = var.retention_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = var.abort_incomplete_multipart_days
    }
  }
}

resource "aws_s3_bucket_policy" "mail" {
  count = local.active ? 1 : 0

  bucket = aws_s3_bucket.mail[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Sid       = "AllowSesReceiptRule"
          Effect    = "Allow"
          Principal = { Service = "ses.amazonaws.com" }
          Action    = "s3:PutObject"
          Resource  = "${aws_s3_bucket.mail[0].arn}/${var.object_key_prefix}*"
          Condition = {
            StringEquals = {
              "aws:SourceAccount" = local.account_id
              "aws:SourceArn"     = [for local_part in local.local_parts : local.rule_arn[local_part]]
            }
          }
        },
      ],
      length(var.denied_principal_arns) > 0 ? [
        {
          Sid       = var.denied_principal_sid
          Effect    = "Deny"
          Principal = "*"
          Action    = "s3:*"
          Resource  = [aws_s3_bucket.mail[0].arn, "${aws_s3_bucket.mail[0].arn}/*"]
          Condition = {
            ArnLike = {
              "aws:PrincipalArn" = var.denied_principal_arns
            }
          }
        },
      ] : [],
      [
        {
          Sid       = "DenyInsecureTransport"
          Effect    = "Deny"
          Principal = "*"
          Action    = "s3:*"
          Resource  = [aws_s3_bucket.mail[0].arn, "${aws_s3_bucket.mail[0].arn}/*"]
          Condition = {
            Bool = {
              "aws:SecureTransport" = "false"
            }
          }
        },
      ],
    )
  })

  depends_on = [aws_s3_bucket_public_access_block.mail]
}
