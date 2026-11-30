variable "project" {
  description = "Short project name, used as a prefix for resource names."
  type        = string
  default     = "looksmatter"
}

variable "region" {
  description = "AWS region of the container registry (same as the clusters)."
  type        = string
  default     = "ap-south-1"
}

variable "services" {
  description = "Backend services that get a container image repository."
  type        = list(string)
  default     = ["gateway", "core-service", "order-service"]
}

variable "keep_image_count" {
  description = "Tagged images kept per repository. Keep this well above the number of builds between production deploys, or a running image could be deleted."
  type        = number
  default     = 100
}

variable "create_github_oidc_provider" {
  description = "Create the account's GitHub Actions OIDC provider. Set false if the account already has one (only one per account is allowed)."
  type        = bool
  default     = true
}

variable "github_backend_repository" {
  description = "Repository whose workflows may push backend images (owner/name). null = no CI role."
  type        = string
  default     = null
}

variable "github_branches" {
  description = "Branches whose workflows may push images."
  type        = list(string)
  default     = ["main"]
}
