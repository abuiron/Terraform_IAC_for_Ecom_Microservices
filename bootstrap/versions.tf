terraform {
  required_version = ">= 1.11.0, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # No backend block: this stack creates the S3 bucket that every other stack keeps its
  # state in, so its own state has to start out local. README → "Step 1 — Bootstrap"
  # shows how to move it into the bucket afterwards.
}
