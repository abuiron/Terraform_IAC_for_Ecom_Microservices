# The contract between stacks.
#
# The database, platform and workloads stacks need to know things this stack created
# (cluster name, subnet ids, certificate ARN, secret names, ...). Instead of letting them
# read this stack's whole state file (which also holds sensitive data), this stack
# publishes exactly the non-secret values they need in one SSM parameter, as JSON.
# That is HashiCorp's recommended alternative to terraform_remote_state.
#
#   /looksmatter/<environment>/infrastructure

locals {
  contract = {
    project     = var.project
    environment = var.environment
    region      = var.region

    cluster_name = module.eks.cluster_name

    vpc_id             = module.network.vpc_id
    vpc_cidr           = module.network.vpc_cidr
    public_subnet_ids  = module.network.public_subnet_ids
    private_subnet_ids = module.network.private_subnet_ids
    nat_public_ips     = module.network.nat_public_ips

    uploads_file_system_id = module.uploads.file_system_id

    hosted_zone_id      = data.aws_route53_zone.this.zone_id
    api_domain          = var.api_domain
    api_certificate_arn = aws_acm_certificate_validation.api.certificate_arn
    waf_web_acl_arn     = one(module.firewall[*].web_acl_arn) # null when WAF is disabled

    storefront_domains         = var.storefront_domains
    storefront_bucket          = one(module.storefront[*].bucket_name) # null when hosted elsewhere
    storefront_distribution_id = one(module.storefront[*].distribution_id)

    databases      = var.databases
    secrets_prefix = module.secrets.prefix
    secret_names   = module.secrets.secret_names
  }
}

resource "aws_ssm_parameter" "contract" {
  name        = "/${var.project}/${var.environment}/infrastructure"
  description = "Non-secret outputs of the infrastructure stack, read by the database, platform and workloads stacks."
  type        = "String"
  tier        = "Standard"
  value       = jsonencode(local.contract)
}
