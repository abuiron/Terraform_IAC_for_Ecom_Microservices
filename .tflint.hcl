# TFLint configuration: run `tflint --init` once, then `tflint --recursive` from this folder.
# It catches mistakes `terraform validate` does not, such as unused variables or missing types.

config {
  call_module_type = "local"
}

plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

# Optional AWS rules (invalid instance types, regions and so on). Pin the newest version from
# https://github.com/terraform-linters/tflint-ruleset-aws/releases and uncomment:
#
# plugin "aws" {
#   enabled = true
#   version = "x.y.z"
#   source  = "github.com/terraform-linters/tflint-ruleset-aws"
# }
