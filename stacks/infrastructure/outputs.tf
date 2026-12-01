output "cluster_name" {
  description = "EKS cluster name."
  value       = module.eks.cluster_name
}

output "configure_kubectl" {
  description = "Run this to point kubectl at the cluster."
  value       = "aws eks update-kubeconfig --region ${var.region} --name ${module.eks.cluster_name}"
}

output "api_url" {
  description = "Public API base URL (becomes reachable after the workloads stack is applied)."
  value       = "https://${var.api_domain}/api"
}

output "storefront_urls" {
  description = "Storefront URLs."
  value       = try(module.storefront[0].urls, [])
}

output "storefront_cloudfront_domain" {
  description = "CloudFront's own domain, for testing before DNS is switched."
  value       = one(module.storefront[*].distribution_domain_name)
}

output "nat_public_ips" {
  description = "Outbound IPs of the cluster. Allow-list them in MongoDB Atlas (done automatically by the database stack) and with the payment provider if it filters by IP."
  value       = module.network.nat_public_ips
}

output "secret_names" {
  description = "Secrets Manager secret per purpose."
  value       = module.secrets.secret_names
}

output "set_payment_gateway_secret" {
  description = "Command to store the payment provider credentials (see README for the JSON format)."
  value       = "aws secretsmanager put-secret-value --region ${var.region} --secret-id ${module.secrets.secret_names["payment-gateway"]} --secret-string file://payment-gateway.json"
}

output "storefront_ci_role_arn" {
  description = "role-to-assume for the storefront repository's publish workflow."
  value       = one(module.storefront_ci_role[*].role_arn)
}

output "contract_parameter" {
  description = "SSM parameter the other stacks read."
  value       = aws_ssm_parameter.contract.name
}
