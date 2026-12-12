environment = "production"
region      = "ap-south-1"

# image_tag is not set here on purpose: pass the tag you are releasing on the command line,
#   scripts/tf.sh production workloads apply -var image_tag=<git-sha>

services = {
  "gateway"       = { min_replicas = 2, max_replicas = 6, target_cpu = 70, cpu_request = "100m", memory_request = "128Mi", memory_limit = "256Mi" }
  "core-service"  = { min_replicas = 2, max_replicas = 10, target_cpu = 70, cpu_request = "250m", memory_request = "256Mi", memory_limit = "512Mi" }
  "order-service" = { min_replicas = 2, max_replicas = 10, target_cpu = 70, cpu_request = "250m", memory_request = "256Mi", memory_limit = "512Mi" }
}

# While the old Netlify site is still live during the cutover, also allow it:
# extra_cors_origins = ["https://looksmatter.netlify.app"]
extra_cors_origins = []

enable_network_policies = true
