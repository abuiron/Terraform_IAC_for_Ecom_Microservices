terraform {
  required_version = ">= 1.11.0, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
  }

  # Partial configuration, completed by scripts/tf.sh:
  #   bucket/region from environments/<env>/backend.s3.tfbackend, key = <env>/infrastructure.tfstate
  backend "s3" {}
}
