environment = "production"
region      = "ap-south-1"

# --- Network -----------------------------------------------------------------------------
vpc_cidr                   = "10.20.0.0/16"
az_count                   = 3
single_nat_gateway         = false # one NAT per zone: a zone outage can't cut the others off
enable_interface_endpoints = false # turn on if NAT data charges grow or compliance requires it
enable_flow_logs           = true
flow_logs_traffic_type     = "ALL"
log_retention_days         = 90

# --- Kubernetes --------------------------------------------------------------------------
kubernetes_version = "1.37"

# Who can reach the Kubernetes API (IAM auth is still required). Replace with your office,
# VPN and CI ranges, e.g. ["203.0.113.0/24"].
cluster_endpoint_public_access_cidrs = ["0.0.0.0/0"]

# Teammates/CI roles that need kubectl admin. Not the identity running Terraform.
# e.g. ["arn:aws:iam::123456789012:role/platform-admins"]
cluster_admin_principal_arns = []

eks_deletion_protection   = true
enable_container_insights = true
uploads_backups_enabled   = true

# --- Domains (the hosted zone must already exist in Route 53) ------------------------------
hosted_zone_name          = "looksmatter.in"
api_domain                = "api.looksmatter.in"
storefront_domains        = ["looksmatter.in", "www.looksmatter.in"]
enable_storefront_hosting = true
storefront_price_class    = "PriceClass_200"
storefront_force_destroy  = false

# --- Edge security -----------------------------------------------------------------------
enable_waf                        = true
waf_rate_limit_per_5_minutes      = 10000
waf_auth_rate_limit_per_5_minutes = 300

# --- Secrets -----------------------------------------------------------------------------
secrets_recovery_window_days = 30
shared_secrets_version       = 1

# --- CI/CD -------------------------------------------------------------------------------
# Production publishes only from jobs that use the GitHub environment "production"
# (add required reviewers to it in GitHub → Settings → Environments).
github_storefront_repository = "abuiron/looksmatter_ui"
github_branches              = []
github_environments          = ["production"]
