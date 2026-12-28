########################
######## S3 ############
########################

output "bucket_id" {
  description = "ID (name) of the S3 bucket that stores the frontend static files"
  value       = aws_s3_bucket.frontend.id
}

output "bucket_arn" {
  description = "ARN of the S3 bucket"
  value       = aws_s3_bucket.frontend.arn
}

output "bucket_domain_name" {
  description = "Domain name of the S3 bucket"
  value       = aws_s3_bucket.frontend.bucket_domain_name
}

output "bucket_regional_domain_name" {
  description = "Regional domain name of the S3 bucket"
  value       = aws_s3_bucket.frontend.bucket_regional_domain_name
}

################################
######## CLOUDFRONT ############
################################

output "distribution_id" {
  description = "ID of the CloudFront distribution"
  value       = aws_cloudfront_distribution.frontend.id
}

output "distribution_arn" {
  description = "ARN of the CloudFront distribution"
  value       = aws_cloudfront_distribution.frontend.arn
}

output "distribution_domain_name" {
  description = "Domain name of the CloudFront distribution (use it as the target for the external DNS record)"
  value       = aws_cloudfront_distribution.frontend.domain_name
}

output "distribution_hosted_zone_id" {
  description = "Route 53 hosted zone id of the CloudFront distribution (for alias records)"
  value       = aws_cloudfront_distribution.frontend.hosted_zone_id
}

output "origin_access_control_id" {
  description = "ID of the CloudFront Origin Access Control"
  value       = aws_cloudfront_origin_access_control.frontend.id
}

output "access_logs_delivery_arn" {
  description = "ARN of the CloudFront standard logging delivery, or null when access logging is disabled"
  value       = try(aws_cloudwatch_log_delivery.cloudfront_access_logs[0].arn, null)
}

output "access_logs_s3_path" {
  description = "Configured S3 object path template for CloudFront access logs, or null when access logging is disabled"
  value       = local.access_logs_path
}
