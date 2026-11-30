# Shared (account-wide) resources, created once and used by every environment:
#
#   ECR repositories   one per backend service. Images are built once and promoted from
#                      staging to production by tag, so both environments pull from here.
#   GitHub OIDC        lets GitHub Actions get short-lived AWS credentials (no stored keys).
#   Backend CI role    what the backend repository's workflow may do: push images, nothing else.

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = var.project
      ManagedBy = "terraform"
      Stack     = "shared"
    }
  }
}

# ---------------------------------------------------------------------------------------
# Container registry
# ---------------------------------------------------------------------------------------

resource "aws_ecr_repository" "service" {
  for_each = toset(var.services)

  name = "${var.project}/${each.key}"

  # A tag can never be pointed at a different image: "what is running" is always knowable.
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "AES256"
  }
}

resource "aws_ecr_lifecycle_policy" "service" {
  for_each = aws_ecr_repository.service

  repository = each.value.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Delete untagged images (leftover build layers) after 7 days"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = 7
        }
        action = {
          type = "expire"
        }
      },
      {
        rulePriority = 2
        description  = "Keep only the newest ${var.keep_image_count} images"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = var.keep_image_count
        }
        action = {
          type = "expire"
        }
      },
    ]
  })
}

# ---------------------------------------------------------------------------------------
# GitHub Actions → AWS without access keys
# ---------------------------------------------------------------------------------------

resource "aws_iam_openid_connect_provider" "github" {
  count = var.create_github_oidc_provider ? 1 : 0

  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_openid_connect_provider" "github" {
  count = var.create_github_oidc_provider ? 0 : 1

  url = "https://token.actions.githubusercontent.com"
}

locals {
  github_oidc_provider_arn = var.create_github_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : data.aws_iam_openid_connect_provider.github[0].arn
}

data "aws_iam_policy_document" "push_images" {
  statement {
    sid       = "Login"
    effect    = "Allow"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid    = "PushToLooksmatterRepositories"
    effect = "Allow"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:CompleteLayerUpload",
      "ecr:DescribeImages",
      "ecr:DescribeRepositories",
      "ecr:GetDownloadUrlForLayer",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
    ]
    resources = [for repository in aws_ecr_repository.service : repository.arn]
  }
}

module "backend_ci_role" {
  source = "../../modules/github-actions-role"
  count  = var.github_backend_repository == null ? 0 : 1

  name              = "${var.project}-ci-push-images"
  oidc_provider_arn = local.github_oidc_provider_arn
  repository        = var.github_backend_repository
  branches          = var.github_branches
  policy_json       = data.aws_iam_policy_document.push_images.json
}
