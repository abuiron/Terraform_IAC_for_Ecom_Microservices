environment = "staging"
region      = "ap-south-1"

# Atlas UI → Organization → Settings → Organization ID (24 hex characters).
atlas_org_id = "REPLACE_WITH_ATLAS_ORG_ID"

instance_size                  = "M10"
max_instance_size              = "M20"
mongo_db_major_version         = "8.0"
backup_enabled                 = true
pit_enabled                    = false # point-in-time restore costs extra; snapshots are enough here
termination_protection_enabled = false

admin_access_cidrs  = {}
credentials_version = 1
