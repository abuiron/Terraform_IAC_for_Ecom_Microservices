environment = "staging"
region      = "ap-south-1"

# image_tag is passed on the command line:
#   scripts/tf.sh staging workloads apply -var image_tag=<git-sha>

# One replica each to save money. Staging may blip while a node is replaced; production
# runs at least two of everything.
services = {
  "gateway"       = { min_replicas = 1, max_replicas = 3, target_cpu = 70, cpu_request = "100m", memory_request = "128Mi", memory_limit = "256Mi" }
  "core-service"  = { min_replicas = 1, max_replicas = 3, target_cpu = 70, cpu_request = "100m", memory_request = "256Mi", memory_limit = "512Mi" }
  "order-service" = { min_replicas = 1, max_replicas = 3, target_cpu = 70, cpu_request = "100m", memory_request = "256Mi", memory_limit = "512Mi" }
}

# Lets a storefront running locally (npm run dev) use the staging API.
extra_cors_origins = ["http://localhost:5173"]

enable_network_policies = true
