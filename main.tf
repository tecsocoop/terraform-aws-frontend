locals {
  bucket_name      = coalesce(var.bucket_name, var.name)
  oac_name         = coalesce(var.origin_access_control_name, var.name)
  comment          = coalesce(var.comment, var.name)
  s3_origin_id     = aws_s3_bucket.frontend.id
  s3_origin_domain = var.use_bucket_regional_domain_name ? aws_s3_bucket.frontend.bucket_regional_domain_name : aws_s3_bucket.frontend.bucket_domain_name

  access_logs_enabled            = var.access_logs != null
  manage_access_logs_lifecycle   = local.access_logs_enabled ? var.access_logs.manage_bucket_lifecycle : false
  access_logs_bucket_arn         = local.access_logs_enabled ? var.access_logs.bucket_arn : null
  access_logs_bucket_name        = local.access_logs_enabled ? split(":::", local.access_logs_bucket_arn)[1] : null
  access_logs_output_format      = local.access_logs_enabled ? var.access_logs.output_format : null
  access_logs_retention_days     = local.access_logs_enabled ? var.access_logs.retention_days : null
  access_logs_path               = local.access_logs_enabled ? trim(coalesce(var.access_logs.path, "frontends/${var.name}/{yyyy}/{MM}/{dd}/{HH}"), "/") : null
  access_logs_destination_prefix = local.access_logs_enabled ? trimsuffix(split("{", local.access_logs_path)[0], "/") : null
  access_logs_suffix_path        = local.access_logs_enabled ? trim(trimprefix(local.access_logs_path, local.access_logs_destination_prefix), "/") : null
  access_logs_destination_arn    = local.access_logs_enabled ? "${local.access_logs_bucket_arn}/${local.access_logs_destination_prefix}" : null
}

####################
######## S3 ########
####################

resource "aws_s3_bucket" "frontend" {
  bucket = local.bucket_name

  tags = merge(var.tags, {
    "Name" = local.bucket_name
  })
}

resource "aws_s3_bucket_ownership_controls" "frontend" {
  bucket = aws_s3_bucket.frontend.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_website_configuration" "frontend" {
  bucket = aws_s3_bucket.frontend.bucket

  index_document {
    suffix = var.website_index_document
  }

  error_document {
    key = var.website_error_document
  }
}

resource "aws_s3_bucket_policy" "frontend" {
  bucket = aws_s3_bucket.frontend.id
  policy = jsonencode({
    Version = "2008-10-17"
    Id      = "PolicyForCloudFrontPrivateContent"
    Statement = [
      {
        Sid       = "AllowCloudFrontServicePrincipal"
        Effect    = "Allow"
        Principal = { Service = "cloudfront.amazonaws.com" }
        Action    = "s3:GetObject"
        Resource  = "${aws_s3_bucket.frontend.arn}/*"
        Condition = {
          StringEquals = {
            "AWS:SourceArn" = aws_cloudfront_distribution.frontend.arn
          }
        }
      },
      {
        Sid       = "AllowCloudFrontListBucket"
        Effect    = "Allow"
        Principal = { Service = "cloudfront.amazonaws.com" }
        Action    = "s3:ListBucket"
        Resource  = aws_s3_bucket.frontend.arn
        Condition = {
          StringEquals = {
            "AWS:SourceArn" = aws_cloudfront_distribution.frontend.arn
          }
        }
      }
    ]
  })
}

############################
######## CLOUDFRONT ########
############################

resource "aws_cloudfront_origin_access_control" "frontend" {
  name                              = local.oac_name
  description                       = local.oac_name
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_distribution" "frontend" {
  origin {
    domain_name              = local.s3_origin_domain
    origin_access_control_id = aws_cloudfront_origin_access_control.frontend.id
    origin_id                = local.s3_origin_id
  }

  dynamic "origin" {
    for_each = { for o in var.custom_origins : o.origin_id => o }
    content {
      domain_name = origin.value.domain_name
      origin_id   = origin.value.origin_id
      custom_origin_config {
        http_port              = origin.value.http_port
        https_port             = origin.value.https_port
        origin_protocol_policy = origin.value.origin_protocol_policy
        origin_ssl_protocols   = origin.value.origin_ssl_protocols
      }
    }
  }

  enabled             = var.enabled
  is_ipv6_enabled     = var.is_ipv6_enabled
  comment             = local.comment
  default_root_object = var.default_root_object
  aliases             = var.aliases
  price_class         = var.price_class

  default_cache_behavior {
    allowed_methods        = var.default_cache_behavior.allowed_methods
    cached_methods         = var.default_cache_behavior.cached_methods
    target_origin_id       = local.s3_origin_id
    cache_policy_id        = var.default_cache_behavior.cache_policy_id
    compress               = var.default_cache_behavior.compress
    viewer_protocol_policy = var.default_cache_behavior.viewer_protocol_policy
  }

  dynamic "ordered_cache_behavior" {
    for_each = var.ordered_cache_behaviors
    content {
      path_pattern             = ordered_cache_behavior.value.path_pattern
      target_origin_id         = ordered_cache_behavior.value.target_origin_id
      allowed_methods          = ordered_cache_behavior.value.allowed_methods
      cached_methods           = ordered_cache_behavior.value.cached_methods
      cache_policy_id          = ordered_cache_behavior.value.cache_policy_id
      origin_request_policy_id = ordered_cache_behavior.value.origin_request_policy_id
      compress                 = ordered_cache_behavior.value.compress
      viewer_protocol_policy   = ordered_cache_behavior.value.viewer_protocol_policy
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = var.geo_restriction.restriction_type
      locations        = var.geo_restriction.locations
    }
  }

  # CloudFront has s3:ListBucket permission so missing objects return 404.
  # The default custom error response maps only 404 to index.html, preserving
  # genuine 403 responses such as geographic access restrictions.
  dynamic "custom_error_response" {
    for_each = var.custom_error_responses
    content {
      error_code            = custom_error_response.value.error_code
      response_code         = custom_error_response.value.response_code
      response_page_path    = custom_error_response.value.response_page_path
      error_caching_min_ttl = custom_error_response.value.error_caching_min_ttl
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = false
    acm_certificate_arn            = var.acm_certificate_arn
    ssl_support_method             = "sni-only"
  }

  tags = merge(var.tags, {
    "Name" = var.name
  })
}

########################################
######## CLOUDFRONT ACCESS LOGS ########
########################################

resource "aws_cloudwatch_log_delivery_source" "cloudfront_access_logs" {
  count = local.access_logs_enabled ? 1 : 0

  name         = "${var.name}-cloudfront-access-logs"
  log_type     = "ACCESS_LOGS"
  resource_arn = aws_cloudfront_distribution.frontend.arn

  tags = var.tags
}

resource "aws_cloudwatch_log_delivery_destination" "cloudfront_access_logs" {
  count = local.access_logs_enabled ? 1 : 0

  name          = "${var.name}-cloudfront-access-logs"
  output_format = local.access_logs_output_format

  delivery_destination_configuration {
    destination_resource_arn = local.access_logs_destination_arn
  }

  tags = var.tags
}

resource "aws_cloudwatch_log_delivery" "cloudfront_access_logs" {
  count = local.access_logs_enabled ? 1 : 0

  delivery_source_name     = aws_cloudwatch_log_delivery_source.cloudfront_access_logs[0].name
  delivery_destination_arn = aws_cloudwatch_log_delivery_destination.cloudfront_access_logs[0].arn

  s3_delivery_configuration {
    enable_hive_compatible_path = false
    suffix_path                 = local.access_logs_suffix_path
  }

  tags = var.tags
}

resource "aws_s3_bucket_lifecycle_configuration" "cloudfront_access_logs" {
  count = local.manage_access_logs_lifecycle ? 1 : 0

  bucket = local.access_logs_bucket_name

  rule {
    id     = "${var.name}-cloudfront-access-logs-expiration"
    status = "Enabled"

    filter {
      prefix = "${local.access_logs_destination_prefix}/"
    }

    expiration {
      days = local.access_logs_retention_days
    }
  }
}
