# Infrastructure: everything the application runs on, for one environment.
#
#   network          VPC, subnets in 3 zones, NAT, S3 endpoint, flow logs
#   eks              Kubernetes control plane + Auto Mode nodes (node autoscaling)
#   uploads          EFS shared storage for product images + its CSI driver
#   secrets          Secrets Manager entries (generated JWT/internal keys, slots for the rest)
#   firewall         AWS WAF for the API load balancer
#   api certificate  TLS certificate for api.<domain>
#   storefront       S3 + CloudFront for the React storefront
#   storefront CI    role the storefront repository's workflow uses to publish
#   contract         SSM parameter the other stacks read (see contract.tf)

locals {
  name = "${var.project}-${var.environment}"
}

data "aws_route53_zone" "this" {
  name         = var.hosted_zone_name
  private_zone = false
}

module "network" {
  source = "../../modules/network"

  name                       = local.name
  region                     = var.region
  vpc_cidr                   = var.vpc_cidr
  az_count                   = var.az_count
  single_nat_gateway         = var.single_nat_gateway
  enable_interface_endpoints = var.enable_interface_endpoints
  enable_flow_logs           = var.enable_flow_logs
  flow_logs_traffic_type     = var.flow_logs_traffic_type
  log_retention_days         = var.log_retention_days
}

module "eks" {
  source = "../../modules/eks-cluster"

  name                         = local.name
  kubernetes_version           = var.kubernetes_version
  subnet_ids                   = module.network.private_subnet_ids
  endpoint_public_access_cidrs = var.cluster_endpoint_public_access_cidrs
  admin_principal_arns         = var.cluster_admin_principal_arns
  deletion_protection          = var.eks_deletion_protection
  enable_container_insights    = var.enable_container_insights
  log_retention_days           = var.log_retention_days
}

module "uploads" {
  source = "../../modules/uploads-storage"

  name           = local.name
  cluster_name   = module.eks.cluster_name
  vpc_id         = module.network.vpc_id
  subnet_ids     = module.network.private_subnet_ids
  allowed_cidrs  = module.network.private_subnet_cidrs
  enable_backups = var.uploads_backups_enabled
}

module "secrets" {
  source = "../../modules/app-secrets"

  prefix                  = "${var.project}/${var.environment}"
  recovery_window_in_days = var.secrets_recovery_window_days
  shared_secrets_version  = var.shared_secrets_version
}

module "firewall" {
  source = "../../modules/api-firewall"
  count  = var.enable_waf ? 1 : 0

  name                          = "${local.name}-api"
  rate_limit_per_5_minutes      = var.waf_rate_limit_per_5_minutes
  auth_rate_limit_per_5_minutes = var.waf_auth_rate_limit_per_5_minutes
}

# ---------------------------------------------------------------------------------------
# TLS certificate for the API (regional: the load balancer is in this region)
# ---------------------------------------------------------------------------------------

resource "aws_acm_certificate" "api" {
  domain_name       = var.api_domain
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "api_validation" {
  for_each = {
    for option in aws_acm_certificate.api.domain_validation_options : option.domain_name => {
      name   = option.resource_record_name
      record = option.resource_record_value
      type   = option.resource_record_type
    }
  }

  zone_id         = data.aws_route53_zone.this.zone_id
  name            = each.value.name
  type            = each.value.type
  records         = [each.value.record]
  ttl             = 60
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "api" {
  certificate_arn         = aws_acm_certificate.api.arn
  validation_record_fqdns = [for record in aws_route53_record.api_validation : record.fqdn]
}

# ---------------------------------------------------------------------------------------
# Storefront
# ---------------------------------------------------------------------------------------

module "storefront" {
  source = "../../modules/storefront-cdn"
  count  = var.enable_storefront_hosting ? 1 : 0

  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  name           = local.name
  domain_names   = var.storefront_domains
  hosted_zone_id = data.aws_route53_zone.this.zone_id
  price_class    = var.storefront_price_class
  force_destroy  = var.storefront_force_destroy
}

# The storefront repository's workflow may upload the build and refresh the CDN cache.
data "aws_iam_openid_connect_provider" "github" {
  count = local.create_storefront_ci_role ? 1 : 0

  url = "https://token.actions.githubusercontent.com"
}

locals {
  create_storefront_ci_role = var.enable_storefront_hosting && var.github_storefront_repository != null
}

data "aws_iam_policy_document" "publish_storefront" {
  count = local.create_storefront_ci_role ? 1 : 0

  statement {
    sid       = "ListBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [module.storefront[0].bucket_arn]
  }

  statement {
    sid       = "WriteObjects"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${module.storefront[0].bucket_arn}/*"]
  }

  statement {
    sid       = "InvalidateCache"
    effect    = "Allow"
    actions   = ["cloudfront:CreateInvalidation", "cloudfront:GetInvalidation"]
    resources = [module.storefront[0].distribution_arn]
  }

  statement {
    sid       = "ReadInfrastructureContract"
    effect    = "Allow"
    actions   = ["ssm:GetParameter"]
    resources = [aws_ssm_parameter.contract.arn]
  }
}

module "storefront_ci_role" {
  source = "../../modules/github-actions-role"
  count  = local.create_storefront_ci_role ? 1 : 0

  name              = "${local.name}-ci-publish-storefront"
  oidc_provider_arn = data.aws_iam_openid_connect_provider.github[0].arn
  repository        = var.github_storefront_repository
  branches          = var.github_branches
  environments      = var.github_environments
  policy_json       = data.aws_iam_policy_document.publish_storefront[0].json
}
