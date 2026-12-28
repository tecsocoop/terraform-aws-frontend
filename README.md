# terraform-aws-frontend

Terraform module that deploys a static frontend (SPA) on AWS: a private S3
bucket serving the static files and a CloudFront distribution in front of it,
secured with Origin Access Control (OAC). It supports additional custom
(non-S3) origins and ordered cache behaviors so backends such as an ERP can be
proxied through the same distribution.

DNS records and the ACM certificate are managed **outside** the module. The
distribution domain name is exposed as an output so an external Route 53 record
can point to it, and the ACM certificate ARN is a **required** input.

Follows the same conventions as the `terraform-aws-vpc` and
`terraform-aws-nat-instance` modules.

## Requirements

| Name      | Version   |
|-----------|-----------|
| terraform | >= 1.3.7  |
| aws       | >= 5.83.0 |

> [!important]
> CloudFront requires the ACM certificate to live in the `us-east-1` region.

## Usage

```hcl
module "frontend" {
  source  = "tecsocoop/frontend/aws"
#  version = "X.X.X" # see the latest available tag

  name                = "prd-tecso-app"
  aliases             = ["app.tecso.coop"]
  acm_certificate_arn = "arn:aws:acm:us-east-1:123456789012:certificate/xxxxxxxx"

  access_logs = {
    bucket_arn              = "arn:aws:s3:::prd-tecso-cloudfront-logs"
    path                    = "dev/{distributionid}/{MM}/{dd}"
    retention_days          = 30
    output_format           = "w3c"
    manage_bucket_lifecycle = true
  }

  tags = {
    Jira    = "TDEVOPS-26"
    Project = "tecso"
  }
}
```

### CloudFront access logs

The optional `access_logs` object enables CloudFront standard logging (v2) to
an existing S3 bucket. Standard logging has no additional CloudFront charge,
but normal S3 storage and request charges still apply. The log delivery
resources are managed through the CloudWatch Logs API in `us-east-1`, so the
AWS provider passed to this module must use that region when access logging is
enabled.

The default path is partitioned by distribution name, year, month, day, and
hour directly from the bucket root:

```text
frontends/<name>/<yyyy>/<MM>/<dd>/<HH>/
```

The main usage example overrides it with a per-environment and per-distribution
path grouped by month and day:

```text
dev/<distributionid>/<MM>/<dd>/
```

The module uses the static portion before the first partition variable as the
S3 destination prefix. For example, `dev` is the destination prefix and
`{distributionid}/{MM}/{dd}` is the delivery suffix path. CloudFront standard
logging v2 replaces the AWS-managed `AWSLogs/<account-id>/CloudFront` path when
a destination prefix is configured.

CloudFront can deliver several files per hour, depending on traffic. Files are
usually delivered within one hour, but individual entries can be delayed by up
to 24 hours. Existing objects are not moved when `path` changes.

Supported `path` variables are:

- `{DistributionId}` or `{distributionid}`
- `{yyyy}`
- `{MM}`
- `{dd}`
- `{HH}`
- `{accountid}`

Supported `output_format` values are:

- `w3c` (default): the traditional CloudFront text format.
- `json`: structured JSON output.
- `plain`: plain text output.
- `raw`: raw output.
- `parquet`: columnar output for analytics.

For example, use `output_format = "json"` for structured logs or keep
`output_format = "w3c"` for the default CloudFront-compatible text format.
Changing `output_format` replaces the log delivery destination because AWS
does not allow updating the format in place. `parquet` incurs CloudWatch
conversion charges; use `w3c`, `json`, `plain`, or `raw` when no conversion
charge is desired.

`manage_bucket_lifecycle = true` creates an S3 lifecycle rule that deletes log
objects after `retention_days` (30 by default). Enable it only when this module
is the sole owner of the bucket lifecycle configuration. For shared logging
buckets, leave it disabled and add the expiration rule to the Terraform module
that owns the bucket. `path` must begin with a unique static prefix and include
at least one supported partition variable. The lifecycle rule uses the static
part before the first partition variable to select objects for expiration.

The destination bucket must allow `delivery.logs.amazonaws.com` to call
`s3:PutObject`. AWS can append the required statement when the caller has
`s3:GetBucketPolicy` and `s3:PutBucketPolicy`; otherwise, add the log-delivery
statement to the bucket policy before enabling access logs. Use a dedicated log
bucket instead of the frontend content bucket to avoid lifecycle and bucket
policy ownership conflicts.

References:

- https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/standard-logging.html
- https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/standard-logs-reference.html
- https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/AWS-logs-infrastructure-V2-S3.html

### External DNS record

DNS is not created by the module. Point an external Route 53 record to the
distribution domain name:

```hcl
resource "aws_route53_record" "frontend" {
  zone_id = data.aws_route53_zone.tecso_coop.zone_id
  name    = "app.tecso.coop"
  type    = "CNAME"
  records = [module.frontend.distribution_domain_name]
  ttl     = 300
}
```

### Customizing the default cache behavior

Only the fields you want to change need to be set; the rest keep the production
defaults (methods and `CachingDisabled` policy):

```hcl
module "frontend" {
  # ...
  default_cache_behavior = {
    cache_policy_id = "658327ea-f89d-4fab-a63d-7e88639e58f6" # Managed-CachingOptimized
    allowed_methods = ["GET", "HEAD", "OPTIONS"]
  }
}
```

### Ordered cache behaviors and custom origins

To proxy a backend (e.g. the ERP) through the distribution, declare it as a
custom origin and add one or more ordered cache behaviors that target it by
`origin_id`. Ordered behaviors are evaluated in the order they are declared.

```hcl
module "frontend" {
  # ...
  custom_origins = [
    {
      domain_name = "erp.tecso.coop"
      origin_id   = "erp.tecso.coop"
      # http_port / https_port / origin_protocol_policy / origin_ssl_protocols
      # have sensible defaults (80 / 443 / "https-only" / ["TLSv1.2"])
    },
  ]

  ordered_cache_behaviors = [
    {
      path_pattern             = "/tecsoerp-prod/"
      target_origin_id         = "erp.tecso.coop"
      allowed_methods          = ["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]
      cached_methods           = ["GET", "HEAD"]
      cache_policy_id          = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad" # Managed-CachingDisabled
      origin_request_policy_id = "216adef6-5c7f-47e4-b989-5492eafa07d3" # Managed-AllViewer
      compress                 = true
      viewer_protocol_policy   = "https-only"
    },
  ]
}
```

> [!note]
> Unlike `default_cache_behavior`, `ordered_cache_behaviors` have **no defaults**:
> every field is required and must be set explicitly (use
> `origin_request_policy_id = null` when the behavior has no origin request
> policy). `target_origin_id` must reference either the S3 origin id (module
> output `bucket_id`) or one of the `custom_origins[*].origin_id` values.

### Geo restriction

Defaults to a blacklist of `RU`, `CN`, `IN`. Override as needed:

```hcl
module "frontend" {
  # ...
  geo_restriction = {
    restriction_type = "whitelist"
    locations        = ["AR", "UY", "CL"]
  }
}
```

### SPA routing and access-denied responses

The module grants CloudFront `s3:ListBucket` on the bucket so Amazon S3 returns
`404 Not Found` for missing objects instead of `403 Access Denied`. The default
custom error response maps only `404` to `/index.html` with status `200`, which
supports client-side SPA routes without masking genuine `403` responses such as
geographic restrictions.

Do not add a `403` to `200` custom error response unless masking every access-
denied response is intentional. Doing so can make a blocked request return the
SPA shell with status `200` while its JavaScript and CSS assets remain blocked.

When upgrading from a release whose defaults mapped both `403` and `404` to
`/index.html`, review the CloudFront distribution change before applying it.
Explicit values supplied through `custom_error_responses` remain unchanged.

<details>
<summary>Variables</summary>

| Variable                     | Descripción                                                                 | Valores                                  | Default                                              |
|------------------------------|-----------------------------------------------------------------------------|------------------------------------------|------------------------------------------------------|
| `name`                       | Name used for the created resources (used as-is, no suffix appended).       | string - e.g. `prd-tecso-app`            | -                                                    |
| `aliases`                    | Alternate domain names (CNAMEs) for the distribution.                       | list(string)                             | -                                                    |
| `acm_certificate_arn`        | ACM certificate ARN in us-east-1. Required.                                 | string                                   | -                                                    |
| `bucket_name`                | S3 bucket name.                                                             | string                                   | `var.name`                                           |
| `origin_access_control_name` | CloudFront OAC name.                                                        | string                                   | `var.name`                                           |
| `comment`                    | CloudFront distribution comment.                                           | string                                   | `var.name`                                           |
| `tags`                       | Common tags applied to all resources.                                      | map(string)                              | `{}`                                                 |
| `enabled`                    | Whether the distribution is enabled.                                       | bool                                     | `true`                                               |
| `is_ipv6_enabled`            | Whether IPv6 is enabled.                                                    | bool                                     | `false`                                              |
| `use_bucket_regional_domain_name` | Use the S3 regional domain name as origin (false = global `bucket_domain_name`). | bool                             | `true`                                               |
| `default_root_object`        | Object returned for the root URL.                                          | string                                   | `index.html`                                         |
| `price_class`                | CloudFront price class.                                                     | `PriceClass_All` / `_200` / `_100`       | `PriceClass_All`                                     |
| `website_index_document`     | Index document for the S3 website config.                                  | string                                   | `index.html`                                         |
| `website_error_document`     | Error document key for the S3 website config.                              | string                                   | `50x.html`                                           |
| `default_cache_behavior`     | Default cache behavior (methods and cache policy are customizable).        | object (see above)                       | current production values                            |
| `custom_origins`             | Additional non-S3 custom origins.                                          | list(object)                             | `[]`                                                 |
| `ordered_cache_behaviors`    | Ordered cache behaviors, evaluated in order (no defaults; all fields required). | list(object)                          | `[]`                                                 |
| `geo_restriction`            | Geo restriction for the distribution.                                     | object `{ restriction_type, locations }` | `blacklist` / `["RU","CN","IN"]`                     |
| `custom_error_responses`     | Custom error responses (SPA fallback).                                    | list(object)                             | 404 -> `/index.html` (200), ttl 1                    |
| `access_logs`                | CloudFront standard logging v2 destination, path, format, and retention.   | object or `null`                         | `null`                                               |

</details>

<details>
<summary>Outputs</summary>

| Output                        | Description                                                            |
|-------------------------------|------------------------------------------------------------------------|
| `bucket_id`                   | ID (name) of the S3 bucket.                                            |
| `bucket_arn`                  | ARN of the S3 bucket.                                                  |
| `bucket_domain_name`          | Domain name of the S3 bucket.                                          |
| `bucket_regional_domain_name` | Regional domain name of the S3 bucket.                                 |
| `distribution_id`             | ID of the CloudFront distribution.                                     |
| `distribution_arn`            | ARN of the CloudFront distribution.                                    |
| `distribution_domain_name`    | Distribution domain name (target for the external DNS record).        |
| `distribution_hosted_zone_id` | Route 53 hosted zone id of the distribution (for alias records).      |
| `origin_access_control_id`    | ID of the CloudFront Origin Access Control.                           |
| `access_logs_delivery_arn`    | ARN of the standard logging delivery, or `null` when disabled.        |
| `access_logs_s3_path`         | Configured S3 object path template, or `null` when logging is disabled. |

</details>

## References

- CloudFront distribution: https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_distribution
- Origin Access Control (OAC): https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-restricting-access-to-s3.html
- Managed cache and origin request policies: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-cache-policies.html
- ACM certificate region requirement: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cnames-and-https-requirements.html
- CloudFront custom error responses: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/creating-custom-error-pages.html
- CloudFront standard logging v2: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/standard-logging.html
- CloudFront standard logging reference: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/standard-logs-reference.html
- CloudWatch Logs delivery to S3: https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/AWS-logs-infrastructure-V2-S3.html
- S3 Lifecycle expiration: https://docs.aws.amazon.com/AmazonS3/latest/userguide/object-lifecycle-mgmt.html
- S3 missing-object response behavior: https://docs.aws.amazon.com/AmazonS3/latest/API/API_GetObject.html

## License

Licensed under the [Apache-2.0](LICENSE) license.
