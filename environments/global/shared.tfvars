# Account-wide resources: image repositories and GitHub Actions access.
project = "looksmatter"
region  = "ap-south-1"

# Only one GitHub OIDC provider can exist per AWS account. Set false if yours already has one.
create_github_oidc_provider = true

# Workflows on main in the backend repository may push images (nothing else).
github_backend_repository = "abuiron/looksmatter_bc"
github_branches           = ["main"]

keep_image_count = 100
