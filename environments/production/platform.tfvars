environment = "production"
region      = "ap-south-1"

# On-demand only in production. Adding "spot" can cut compute cost a lot; the services
# survive spot interruptions (replicas in several zones + disruption budgets).
node_capacity_types        = ["on-demand"]
node_architectures         = ["amd64"]
node_instance_categories   = ["c", "m", "r"]
node_min_generation        = 4
node_pool_cpu_limit        = 32
node_pool_memory_limit_gib = 128
node_consolidate_after     = "5m"

enable_network_policy = true
