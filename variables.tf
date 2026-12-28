variable "name" {
  description = "Name used for the created resources, e.g. prd-tecso-app. Used as-is (no suffix is appended)."
  type        = string
}

variable "bucket_name" {
  description = "Name of the S3 bucket that stores the frontend static files. Defaults to var.name."
  type        = string
  default     = null
}

variable "origin_access_control_name" {
  description = "Name of the CloudFront Origin Access Control. Defaults to var.name."
  type        = string
  default     = null
}

variable "comment" {
  description = "Comment for the CloudFront distribution. Defaults to var.name."
  type        = string
  default     = null
}

variable "aliases" {
  description = "List of alternate domain names (CNAMEs) for the CloudFront distribution."
  type        = list(string)
}

variable "acm_certificate_arn" {
  description = "ARN of the ACM certificate (in us-east-1) used by the CloudFront distribution. Required."
  type        = string

  validation {
    condition     = can(regex("^arn:aws:acm:us-east-1:", var.acm_certificate_arn))
    error_message = "acm_certificate_arn must be an ACM certificate ARN in us-east-1 (CloudFront requirement)."
  }
}

variable "tags" {
  description = "Common tags applied to all resources created by the module."
  type        = map(string)
  default     = {}
}

variable "enabled" {
  description = "Whether the CloudFront distribution is enabled."
  type        = bool
  default     = true
}

variable "is_ipv6_enabled" {
  description = "Whether IPv6 is enabled for the CloudFront distribution."
  type        = bool
  default     = false
}

variable "use_bucket_regional_domain_name" {
  description = "Use the S3 bucket regional domain name as the origin domain (recommended). Set to false to use the global bucket_domain_name."
  type        = bool
  default     = true
}

variable "default_root_object" {
  description = "Object returned when an end user requests the root URL."
  type        = string
  default     = "index.html"
}

variable "price_class" {
  description = "CloudFront price class. One of PriceClass_All, PriceClass_200, PriceClass_100."
  type        = string
  default     = "PriceClass_All"
}

variable "website_index_document" {
  description = "Index document for the S3 website configuration."
  type        = string
  default     = "index.html"
}

variable "website_error_document" {
  description = "Error document key for the S3 website configuration."
  type        = string
  default     = "50x.html"
}

variable "default_cache_behavior" {
  description = "Default cache behavior for the S3 frontend origin. Methods and cache policy are customizable; defaults keep the current production values."
  type = object({
    allowed_methods        = optional(list(string), ["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"])
    cached_methods         = optional(list(string), ["GET", "HEAD"])
    cache_policy_id        = optional(string, "4135ea2d-6df8-44a3-9df3-4b5a84be39ad") # Managed-CachingDisabled
    compress               = optional(bool, true)
    viewer_protocol_policy = optional(string, "redirect-to-https")
  })
  default = {}
}

variable "custom_origins" {
  description = "Additional (non-S3) custom origins for the distribution, referenced by ordered_cache_behaviors via target_origin_id."
  type = list(object({
    domain_name            = string
    origin_id              = string
    http_port              = optional(number, 80)
    https_port             = optional(number, 443)
    origin_protocol_policy = optional(string, "https-only")
    origin_ssl_protocols   = optional(list(string), ["TLSv1.2"])
  }))
  default = []
}

variable "ordered_cache_behaviors" {
  description = "Ordered cache behaviors, evaluated in order. All fields are explicit (no defaults). target_origin_id must reference the S3 origin id or one of custom_origins[*].origin_id."
  type = list(object({
    path_pattern             = string
    target_origin_id         = string
    allowed_methods          = list(string)
    cached_methods           = list(string)
    cache_policy_id          = string
    origin_request_policy_id = string
    compress                 = bool
    viewer_protocol_policy   = string
  }))
  default = []
}

variable "geo_restriction" {
  description = "Geo restriction for the distribution. Defaults keep the current production values (blacklist RU, CN, IN)."
  type = object({
    restriction_type = optional(string, "blacklist")
    locations        = optional(list(string), ["RU", "CN", "IN"])
  })
  default = {}
}

variable "custom_error_responses" {
  description = "Custom error responses. Defaults return index.html with 200 only for 404 so the SPA router can handle routes without masking genuine 403 responses."
  type = list(object({
    error_code            = number
    response_code         = optional(number)
    response_page_path    = optional(string)
    error_caching_min_ttl = optional(number)
  }))
  default = [
    {
      error_code            = 404
      response_code         = 200
      response_page_path    = "/index.html"
      error_caching_min_ttl = 1
    },
  ]
}

variable "access_logs" {
  description = "CloudFront standard logging (v2) configuration. Set to null to disable access logs."
  type = object({
    bucket_arn              = string
    path                    = optional(string)
    retention_days          = optional(number, 30)
    output_format           = optional(string, "w3c")
    manage_bucket_lifecycle = optional(bool, false)
  })
  default = null

  validation {
    condition = var.access_logs == null ? true : can(
      regex("^arn:[^:]+:s3:::[^/]+$", var.access_logs.bucket_arn)
    )
    error_message = "access_logs.bucket_arn must be an S3 bucket ARN without an object path."
  }

  validation {
    condition = var.access_logs == null ? true : (
      var.access_logs.path == null ? true : (
        length(trim(var.access_logs.path, "/")) >= 1 &&
        length(trim(var.access_logs.path, "/")) <= 256
      )
    )
    error_message = "access_logs.path must contain between 1 and 256 characters, excluding leading and trailing slashes."
  }

  validation {
    condition = var.access_logs == null ? true : (
      var.access_logs.path == null ? true :
      !startswith(trim(var.access_logs.path, "/"), "{")
    )
    error_message = "access_logs.path must start with a static destination prefix."
  }

  validation {
    condition = var.access_logs == null ? true : (
      var.access_logs.path == null ? true : can(
        regex("\\{(DistributionId|distributionid|yyyy|MM|dd|HH|accountid)\\}", var.access_logs.path)
      )
    )
    error_message = "access_logs.path must include at least one supported CloudFront partition variable."
  }

  validation {
    condition     = var.access_logs == null ? true : var.access_logs.retention_days > 0
    error_message = "access_logs.retention_days must be greater than zero."
  }

  validation {
    condition = var.access_logs == null ? true : contains(
      ["json", "plain", "w3c", "raw", "parquet"],
      var.access_logs.output_format
    )
    error_message = "access_logs.output_format must be one of json, plain, w3c, raw, or parquet."
  }
}
