environment = "staging"
region      = "ap-south-1"

# --- Network: same design as production, tuned for cost ------------------------------------
vpc_cidr                   = "10.30.0.0/16" # different from production, so they can be peered later
az_count                   = 2
single_nat_gateway         = true
enable_interface_endpoints = false
enable_flow_logs           = true
flow_logs_traffic_type     = "REJECT"
log_retention_days         = 14

# --- Kubernetes --------------------------------------------------------------------------
kubernetes_version                   = "1.37"
cluster_endpoint_public_access_cidrs = ["0.0.0.0/0"]
cluster_admin_principal_arns         = []
eks_deletion_protection              = false
enable_container_insights            = true
uploads_backups_enabled              = false

# --- Domains -----------------------------------------------------------------------------
hosted_zone_name          = "looksmatter.in"
api_domain                = "api.staging.looksmatter.in"
storefront_domains        = ["staging.looksmatter.in"]
enable_storefront_hosting = true
storefront_price_class    = "PriceClass_200"
storefront_force_destroy  = true # staging can be torn down in one go

# --- Edge security (kept on, so rule changes are tested before production) ----------------
enable_waf                        = true
waf_rate_limit_per_5_minutes      = 10000
waf_auth_rate_limit_per_5_minutes = 300

# --- Secrets -----------------------------------------------------------------------------
secrets_recovery_window_days = 7
shared_secrets_version       = 1

# --- CI/CD: every push to main publishes the staging storefront ----------------------------
github_storefront_repository = "abuiron/looksmatter_ui"
github_branches              = ["main"]
github_environments          = []
