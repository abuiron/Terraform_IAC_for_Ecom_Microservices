# ---------------------------------------------------------------------------------------
# Identity
# ---------------------------------------------------------------------------------------

variable "project" {
  description = "Short project name, used as a prefix for resource names."
  type        = string
  default     = "looksmatter"
}

variable "environment" {
  description = "Environment name, e.g. staging or production."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,19}$", var.environment))
    error_message = "environment must be lowercase letters, digits and dashes (2–20 characters)."
  }
}

variable "region" {
  description = "AWS region. ap-south-1 (Mumbai) is closest to shoppers in India."
  type        = string
  default     = "ap-south-1"
}

# ---------------------------------------------------------------------------------------
# Network
# ---------------------------------------------------------------------------------------

variable "vpc_cidr" {
  description = "A /16 for this environment's VPC. Use a different one per environment."
  type        = string
}

variable "az_count" {
  description = "Availability Zones to use (2 or 3)."
  type        = number
  default     = 3
}

variable "single_nat_gateway" {
  description = "One shared NAT gateway (cheaper) instead of one per zone (zone-failure tolerant)."
  type        = bool
  default     = false
}

variable "enable_interface_endpoints" {
  description = "Private endpoints for ECR, STS and CloudWatch Logs."
  type        = bool
  default     = false
}

variable "enable_flow_logs" {
  description = "VPC flow logs to CloudWatch."
  type        = bool
  default     = true
}

variable "flow_logs_traffic_type" {
  description = "ALL, ACCEPT or REJECT."
  type        = string
  default     = "REJECT"
}

variable "log_retention_days" {
  description = "Retention for flow logs and EKS control plane logs."
  type        = number
  default     = 30
}

# ---------------------------------------------------------------------------------------
# Kubernetes
# ---------------------------------------------------------------------------------------

variable "kubernetes_version" {
  description = "EKS Kubernetes version. Upgrade one minor version at a time."
  type        = string
  default     = "1.37"
}

variable "cluster_endpoint_public_access_cidrs" {
  description = "IP ranges allowed to reach the Kubernetes API (IAM auth still required). Narrow to office/VPN/CI ranges."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "cluster_admin_principal_arns" {
  description = "IAM users/roles that get cluster-admin, besides the identity that runs Terraform."
  type        = list(string)
  default     = []
}

variable "eks_deletion_protection" {
  description = "Protect the EKS cluster from deletion."
  type        = bool
  default     = false
}

variable "enable_container_insights" {
  description = "Container logs and metrics in CloudWatch (CloudWatch Observability add-on)."
  type        = bool
  default     = true
}

variable "uploads_backups_enabled" {
  description = "Daily backups of the uploads file system."
  type        = bool
  default     = true
}

# ---------------------------------------------------------------------------------------
# Domains
# ---------------------------------------------------------------------------------------

variable "hosted_zone_name" {
  description = "Route 53 public hosted zone that holds the domains below, e.g. looksmatter.in."
  type        = string
}

variable "api_domain" {
  description = "Public API hostname (the gateway), e.g. api.looksmatter.in."
  type        = string
}

variable "storefront_domains" {
  description = "Domains the storefront is served on. Also used as the API's allowed CORS origins."
  type        = list(string)
}

variable "enable_storefront_hosting" {
  description = "Host the storefront on S3 + CloudFront. false = keep hosting it elsewhere (e.g. Netlify)."
  type        = bool
  default     = true
}

variable "storefront_price_class" {
  description = "CloudFront price class. PriceClass_200 includes India."
  type        = string
  default     = "PriceClass_200"
}

variable "storefront_force_destroy" {
  description = "Allow `destroy` to empty and delete the storefront bucket (its content is just the rebuildable build output)."
  type        = bool
  default     = false
}

# ---------------------------------------------------------------------------------------
# Edge security
# ---------------------------------------------------------------------------------------

variable "enable_waf" {
  description = "Put AWS WAF in front of the API load balancer."
  type        = bool
  default     = true
}

variable "waf_rate_limit_per_5_minutes" {
  description = "Per-IP request limit for the whole API (5-minute window)."
  type        = number
  default     = 10000
}

variable "waf_auth_rate_limit_per_5_minutes" {
  description = "Per-IP request limit for /api/auth/* (5-minute window)."
  type        = number
  default     = 300
}

# ---------------------------------------------------------------------------------------
# Application data
# ---------------------------------------------------------------------------------------

variable "databases" {
  description = "Database name per service. The database stack scopes each service's user to its own database, and the workloads stack sets MONGO_DB from this."
  type        = map(string)
  default = {
    "core-service"  = "looksmatter"
    "order-service" = "looksmatter_orders"
  }

  validation {
    condition     = toset(keys(var.databases)) == toset(["core-service", "order-service"])
    error_message = "databases must have exactly the keys core-service and order-service."
  }
}

variable "secrets_recovery_window_days" {
  description = "Days a deleted secret can be restored (0 or 7–30)."
  type        = number
  default     = 30
}

variable "shared_secrets_version" {
  description = "Bump to rotate JWT_SECRET and INTERNAL_API_KEY (signs all shoppers out; restart both services after)."
  type        = number
  default     = 1
}

# ---------------------------------------------------------------------------------------
# CI/CD
# ---------------------------------------------------------------------------------------

variable "github_storefront_repository" {
  description = "Repository whose workflows may publish the storefront (owner/name). null = no CI role."
  type        = string
  default     = null
}

variable "github_branches" {
  description = "Branches allowed to publish the storefront."
  type        = list(string)
  default     = ["main"]
}

variable "github_environments" {
  description = "GitHub environments allowed to publish the storefront."
  type        = list(string)
  default     = []
}
