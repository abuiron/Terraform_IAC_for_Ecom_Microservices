output "repository_urls" {
  description = "Image repository per service; scripts/build-and-push.sh pushes here."
  value       = { for service, repository in aws_ecr_repository.service : service => repository.repository_url }
}

output "github_oidc_provider_arn" {
  description = "The account's GitHub Actions OIDC provider."
  value       = local.github_oidc_provider_arn
}

output "backend_ci_role_arn" {
  description = "role-to-assume for the backend repository's image build workflow."
  value       = try(module.backend_ci_role[0].role_arn, null)
}
