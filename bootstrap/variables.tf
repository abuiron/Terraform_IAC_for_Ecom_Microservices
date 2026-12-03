variable "project" {
  description = "Short project name, used as a prefix for resource names."
  type        = string
  default     = "looksmatter"
}

variable "region" {
  description = "AWS region for the state bucket. Keep it the same as the workloads (ap-south-1 = Mumbai)."
  type        = string
  default     = "ap-south-1"
}

variable "state_bucket_name" {
  description = "Override the bucket name. By default it is <project>-terraform-state-<account id>, which is globally unique."
  type        = string
  default     = null
}
