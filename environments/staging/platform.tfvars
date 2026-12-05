environment = "staging"
region      = "ap-south-1"

# Spot first (cheapest), on-demand when no spot capacity is available.
node_capacity_types        = ["spot", "on-demand"]
node_architectures         = ["amd64"]
node_instance_categories   = ["c", "m", "r"]
node_min_generation        = 4
node_pool_cpu_limit        = 16
node_pool_memory_limit_gib = 64
node_consolidate_after     = "2m"

enable_network_policy = true
