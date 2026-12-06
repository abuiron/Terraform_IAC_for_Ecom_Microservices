environment = "production"
region      = "ap-south-1"

# Atlas UI → Organization → Settings → Organization ID (24 hex characters).
atlas_org_id = "REPLACE_WITH_ATLAS_ORG_ID"

instance_size                  = "M10"
max_instance_size              = "M30"
mongo_db_major_version         = "8.0"
backup_enabled                 = true
pit_enabled                    = true
termination_protection_enabled = true

# Temporary extra access, e.g. to run the order migration from your machine:
# admin_access_cidrs = { "office" = "203.0.113.10/32" }
admin_access_cidrs = {}

credentials_version = 1
