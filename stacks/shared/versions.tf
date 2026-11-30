terraform {
  required_version = ">= 1.11.0, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Partial configuration: bucket/region come from environments/global/backend.s3.tfbackend
  # and the key from scripts/tf.sh (global/shared.tfstate).
  backend "s3" {}
}
