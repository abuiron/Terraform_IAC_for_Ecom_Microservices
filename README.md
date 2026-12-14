# looksmatter-terraform

**Infrastructure as Code for the looksmatter e-commerce platform.** Terraform builds a production-grade AWS environment and takes the shop from Docker images to Kubernetes, with autoscaling at every layer.

| | |
| --- | --- |
| **Application** | [`looksmatter_ui`](https://github.com/abuiron/looksmatter_ui) (React storefront) and [`looksmatter_bc`](https://github.com/abuiron/looksmatter_bc) (API gateway, core-service, order-service) |
| **Cloud** | AWS `ap-south-1` (Mumbai), closest to shoppers in India |
| **Runtime** | Amazon EKS in Auto Mode (managed Kubernetes with node autoscaling) |
| **Data** | MongoDB Atlas (one database per service), Amazon EFS for uploaded images |
| **Edge** | CloudFront for the storefront; Application Load Balancer with AWS WAF for the API |
| **Tooling** | Terraform ≥ 1.11, AWS CLI, kubectl, Docker, bash |

The application code needs **no changes** to run here. The same Docker images that run under `docker compose` run in Kubernetes, configured by environment variables, exactly as before.

---

## Contents

1. [What this builds](#1-what-this-builds)
2. [The path of a request](#2-the-path-of-a-request)
3. [Key decisions and their alternatives](#3-key-decisions-and-their-alternatives)
4. [Terraform in ten minutes](#4-terraform-in-ten-minutes)
5. [From docker-compose to Kubernetes](#5-from-docker-compose-to-kubernetes)
6. [Repository layout](#6-repository-layout)
7. [Stacks, and the order they run in](#7-stacks-and-the-order-they-run-in)
8. [Autoscaling, layer by layer](#8-autoscaling-layer-by-layer)
9. [Security model](#9-security-model)
10. [Prerequisites](#10-prerequisites)
11. [First deployment, step by step](#11-first-deployment-step-by-step)
12. [Day-2 operations](#12-day-2-operations)
13. [CI/CD with GitHub Actions](#13-cicd-with-github-actions)
14. [Staging vs production](#14-staging-vs-production)
15. [What it costs](#15-what-it-costs)
16. [App changes worth making](#16-app-changes-worth-making)
17. [Troubleshooting](#17-troubleshooting)
18. [Versions and upgrades](#18-versions-and-upgrades)
19. [Glossary](#19-glossary)

---

## 1. What this builds

```mermaid
flowchart TB
  shopper(["Shopper or admin browser"])
  provider(["UPI payment provider"])

  subgraph awsedge["AWS edge network"]
    dns["Route 53<br/>looksmatter.in"]
    cf["CloudFront CDN<br/>TLS, security headers, cache"]
    s3[("S3 bucket<br/>React build")]
  end

  subgraph vpc["VPC in ap-south-1 across 3 Availability Zones"]
    subgraph publicnet["Public subnets"]
      alb["Application Load Balancer<br/>TLS 1.2+, AWS WAF"]
      nat["NAT gateways"]
    end
    subgraph cluster["Private subnets: EKS Auto Mode cluster"]
      gw["gateway<br/>2 to 6 pods"]
      core["core-service<br/>2 to 10 pods"]
      order["order-service<br/>2 to 10 pods"]
    end
    efs[("EFS<br/>uploaded images")]
  end

  atlas[("MongoDB Atlas<br/>looksmatter + looksmatter_orders")]

  shopper --> dns
  dns --> cf
  cf --> s3
  dns --> alb
  provider -->|payment webhook| alb
  alb --> gw
  gw --> core
  gw --> order
  order -->|internal API| core
  core -->|internal API| order
  core --> efs
  core --> nat
  order --> nat
  nat --> atlas
```

| Piece | AWS service | Why it is there |
| --- | --- | --- |
| Storefront hosting | S3 + CloudFront | The React build is static files. A CDN serves them from edge locations in India and worldwide, with no servers to run. |
| DNS and certificates | Route 53 + ACM | Domains point at CloudFront and the load balancer; TLS certificates are issued and renewed automatically. |
| API entry point | Application Load Balancer | The only public door into the cluster. Terminates TLS and forwards to gateway pods. |
| Web firewall | AWS WAF | Rate limits (stricter on login), known-bad IPs, OWASP-style rules. |
| Network | VPC, 3 zones, NAT | Pods live in private subnets with no public IPs. Outbound traffic (MongoDB Atlas, the payment provider) leaves through fixed NAT IPs. |
| Kubernetes | EKS Auto Mode | AWS runs the control plane *and* manages nodes: it launches, patches, scales and removes EC2 instances. |
| Microservices | Deployments, Services, HPAs | gateway, core-service and order-service, each scaling on its own. |
| Shared files | EFS | Product images uploaded by admins, visible to every core-service pod in every zone. |
| Database | MongoDB Atlas | 3-node replica set in the same region, backups, point-in-time restore, compute and disk autoscaling. One database user per service. |
| Secrets | Secrets Manager + External Secrets Operator | Secrets never live in Git, `.tfvars` files or Terraform state. |
| Images | ECR | One repository per service, immutable tags, vulnerability scan on push. |
| Observability | CloudWatch | Control plane logs, container logs and metrics (Container Insights), VPC flow logs, WAF metrics. |
| CI access | IAM OIDC for GitHub Actions | Workflows get short-lived credentials. There are no AWS keys to store or leak. |

---

## 2. The path of a request

```mermaid
sequenceDiagram
  autonumber
  participant B as Browser
  participant CF as CloudFront
  participant ALB as ALB and WAF
  participant GW as gateway pod
  participant OS as order-service pod
  participant CS as core-service pod
  participant DB as MongoDB Atlas

  B->>CF: GET https://looksmatter.in/
  CF-->>B: index.html and JS bundle, cached at the edge
  B->>ALB: POST https://api.looksmatter.in/api/orders with JWT
  ALB->>ALB: terminate TLS, apply WAF rules
  ALB->>GW: forward to a ready gateway pod
  GW->>OS: proxy /api/orders with X-Request-Id
  OS->>CS: POST /internal/users/ID/checkout-cart
  CS->>DB: read cart and prices in looksmatter
  CS-->>OS: priced cart lines
  OS->>DB: insert order in looksmatter_orders
  OS-->>GW: 201 Created
  GW-->>B: 201 Created with the order
```

Every hop has a timeout. The `X-Request-Id` the gateway assigns is logged by each service and lands in CloudWatch, so one ID traces a request across all three services.

---

## 3. Key decisions and their alternatives

| Decision | Chosen | Why | Main alternative |
| --- | --- | --- | --- |
| Region | `ap-south-1` Mumbai | Lowest latency for Indian shoppers; data stays in India. | Any region. Change `region` in the `.tfvars` files. |
| Kubernetes flavour | **EKS Auto Mode** | Node autoscaling, load balancers, block storage, pod networking and DNS are run by AWS. Less to operate, patch and upgrade. | EKS with managed node groups plus self-installed Karpenter and AWS Load Balancer Controller: more control, more moving parts. |
| Database | **MongoDB Atlas** on AWS, same region | It *is* MongoDB, so Mongoose works unchanged. Managed backups, failover, point-in-time restore, autoscaling. | Amazon DocumentDB: MongoDB-compatible but not identical (needs `retryWrites=false` and a CA bundle). Running MongoDB yourself in Kubernetes is possible but hard to do well. |
| Uploaded images | **EFS** (shared network disk) | core-service writes to its local `uploads/` folder; EFS makes that folder shared across all pods without a code change. | S3, which is better long-term but needs an app change (see [§16](#16-app-changes-worth-making)). |
| Secrets | **Secrets Manager + External Secrets Operator** | Values stay out of Git and Terraform state; rotation in AWS propagates to the cluster. | Terraform writing Kubernetes Secrets (puts values in state), or the Secrets Store CSI driver. |
| Storefront | **S3 + CloudFront** | Static files need no servers; the CDN is fast in India and cheap. | Serving the build from an nginx container in the cluster: possible, but slower and dearer. |
| API ingress | **ALB created by Auto Mode** from a Kubernetes Ingress | Managed TLS, WAF integration, health checks, pod-IP targets. | An NGINX ingress controller behind a Network Load Balancer. |
| Deploying the apps | **Terraform's Kubernetes provider** | One tool for everything, which is easy to learn and review in one place. | GitOps with Argo CD or Flux, which is worth it once several teams deploy often. |
| Terraform state | **S3 with native lock files** | Encrypted, versioned, and no DynamoDB table needed (Terraform ≥ 1.10). | Terraform Cloud / HCP Terraform. |
| Code structure | **Five small stacks + reusable modules** | Smaller blast radius, faster plans, and a clean split between AWS resources and Kubernetes resources. See [§7](#7-stacks-and-the-order-they-run-in). | One big root module, which hits ordering problems with Kubernetes custom resources. |

---

## 4. Terraform in ten minutes

Terraform reads `.tf` files that *describe* infrastructure, compares that description with what exists, and makes the changes needed to match. Here are the concepts this repository uses, each with an example from it.

| Concept | What it is | Example in this repo |
| --- | --- | --- |
| **Provider** | Plugin that talks to an API (AWS, Kubernetes, Helm, Atlas). | `provider "aws"` in [stacks/infrastructure/providers.tf](stacks/infrastructure/providers.tf) |
| **Resource** | Something Terraform creates and owns. | `resource "aws_eks_cluster" "this"` in [modules/eks-cluster/main.tf](modules/eks-cluster/main.tf) |
| **Data source** | Something Terraform only *reads*. | `data "aws_route53_zone" "this"`, which looks up the existing hosted zone |
| **Variable / output / local** | Inputs, results, and named intermediate values. | `var.environment`, `output "configure_kubectl"`, `local.name` |
| **Module** | A reusable folder of `.tf` files with inputs and outputs. | [modules/k8s-microservice](modules/k8s-microservice), used three times |
| **State** | Terraform's record of what it created (the mapping from code to real resource IDs). | Stored in S3, one file per stack and environment |
| **Backend** | Where state lives, and how it is locked against concurrent runs. | `backend "s3" {}` plus `use_lockfile = true` |
| **Plan / apply** | `plan` shows the diff; `apply` executes it. | `bash scripts/tf.sh production platform plan` |
| **`count` / `for_each`** | Create 0..n copies of a resource. | One NAT gateway per zone; one ECR repository per service |
| **`dynamic` block** | Generate nested blocks from a list. | Env vars and volumes in the microservice module |
| **`lifecycle`** | Fine-tune how Terraform treats a resource. | `prevent_destroy` on the state bucket; `ignore_changes` on replica counts the autoscaler owns |
| **Validation / precondition** | Fail early with a readable message. | `vpc_cidr` must be a `/16`; `image_tag` can't be `latest` |
| **Provider alias** | A second configuration of the same provider. | `aws.us_east_1`, because CloudFront certificates must live in us-east-1 |
| **Ephemeral resource** | A value that exists only during a run and is never saved. | `ephemeral "random_password"` for the JWT secret and DB passwords |
| **Write-only argument** | An argument sent to the API but never stored in state. | `secret_string_wo`, `password_wo` |

**Ephemeral values and write-only arguments** are worth a closer look, because they solve Terraform's oldest security problem: *state files contain secrets*. Here the JWT secret is generated, written to AWS and forgotten in one move:

```hcl
ephemeral "random_password" "jwt_secret" {      # lives only while Terraform runs
  length  = 64
  special = false
}

resource "aws_secretsmanager_secret_version" "shared" {
  secret_id                = aws_secretsmanager_secret.this["shared"].id
  secret_string_wo         = jsonencode({ JWT_SECRET = ephemeral.random_password.jwt_secret.result })
  secret_string_wo_version = var.shared_secrets_version   # bump to rotate
}
```

Terraform sends the value only when `secret_string_wo_version` changes. Every other run generates a throwaway value that is never used.

---

## 5. From docker-compose to Kubernetes

The backend's `docker-compose.yml` already describes the system. Here is where each idea went:

| docker-compose | Kubernetes / AWS here | Defined in |
| --- | --- | --- |
| `services: gateway / core-service / order-service` | A **Deployment** per service (desired number of identical pods) | [modules/k8s-microservice](modules/k8s-microservice) |
| Service name as hostname (`http://core-service:5001`) | A **Service** per microservice: stable DNS name and load balancing across pods | same |
| Only the gateway publishes a port | Only the gateway has an **Ingress**, which becomes the ALB. core/order are `ClusterIP` (internal only) | [stacks/workloads/main.tf](stacks/workloads/main.tf) |
| Private compose network | Private subnets, plus **NetworkPolicies** that allow only expected pod-to-pod calls | [stacks/workloads/network-policies.tf](stacks/workloads/network-policies.tf) |
| `HEALTHCHECK` in the Dockerfile | **startup, readiness and liveness probes** | module |
| `depends_on: condition: service_healthy` | Readiness probes: no traffic until a pod is ready | module |
| `restart: unless-stopped` | The Deployment controller replaces crashed pods automatically | Kubernetes |
| `env_file: .env` | Plain settings as `env`; secrets from a **Secret** synced from Secrets Manager | [stacks/workloads/main.tf](stacks/workloads/main.tf) |
| `volumes: uploads:` | A **PersistentVolumeClaim** on EFS (ReadWriteMany) | workloads + platform stacks |
| `docker compose up --scale core-service=3` | A **HorizontalPodAutoscaler** picks the number from CPU load | module |
| (no equivalent) | **PodDisruptionBudget**: during node maintenance, at most one pod per service goes away at a time | module |
| (no equivalent) | **Node autoscaling**: machines are added and removed to fit the pods | [stacks/platform/main.tf](stacks/platform/main.tf) |

### How a microservice pod is configured

Each pod gets production defaults from the module:

- **Probes**. Startup: up to 2 minutes for MongoDB to connect. Readiness: `/health` for core and order, `/` for the gateway. Liveness: a TCP check. Liveness deliberately doesn't use `/health`, because a database outage must not make Kubernetes restart every pod in a loop.
- **Zero-downtime rollouts**: `maxUnavailable: 0`. A new pod must be ready before an old one stops. For the gateway, a new pod also has to stay ready for 30 seconds (`min_ready_seconds`), which gives the ALB time to pass its own health checks (2 checks, 10 seconds apart) before an old target goes away.
- **Graceful shutdown**: a 10-second `preStop` pause lets the load balancer stop sending traffic, then the app's own `SIGTERM` handler closes the HTTP server and MongoDB connection, within a 30-second grace period. The ALB's deregistration delay is set to match (30 s instead of the 300 s default).
- **Spread**: pods are spread across zones first, then across nodes.
- **Resources**: CPU and memory *requests* tell the scheduler what to reserve. There is a memory *limit* but no CPU limit, because CPU limits throttle Node.js under load. `NODE_OPTIONS=--max-old-space-size` is set to 75% of the memory limit, so the garbage collector works before the kernel kills the pod.
- **Hardening**: runs as uid 1000 (the `node` user from the Dockerfiles), read-only root filesystem with a small writable `/tmp`, all Linux capabilities dropped, default seccomp profile, no Kubernetes API token mounted.
- **Images pinned by digest**: `repo:tag@sha256:…`. The tag is for humans; the digest guarantees the exact bytes. Terraform resolves the digest from ECR at plan time and fails early if a tag was never pushed.

---

## 6. Repository layout

```text
looksmatter-terraform/
├── README.md                      ← this guide
├── .gitignore                     ← state, plans, secrets never get committed
├── .gitattributes                 ← keeps the bash scripts LF on Windows checkouts
├── .tflint.hcl                    ← linter configuration
│
├── bootstrap/                     ← 0. S3 bucket for Terraform state (local state, run once)
│
├── stacks/                        ← root modules: what you run `terraform` in
│   ├── shared/                    ← 1. account-wide: ECR repositories, GitHub OIDC, image-push role
│   ├── infrastructure/            ← 2. per environment: VPC, EKS, EFS, secrets, WAF, certificates, CDN
│   │   └── contract.tf            ←    publishes values for the next stacks (SSM parameter)
│   ├── database/                  ← 3. per environment: MongoDB Atlas (optional)
│   ├── platform/                  ← 4. per environment: node pool, ingress class, storage class,
│   │                              ←    network policy switch, metrics-server, External Secrets
│   └── workloads/                 ← 5. per environment: namespace, secrets sync, the 3 services,
│       └── network-policies.tf    ←    ingress + DNS, pod firewall rules
│
├── modules/                       ← reusable building blocks (no provider config, no state)
│   ├── network/                   ← VPC, subnets, NAT, S3 endpoint, flow logs
│   ├── eks-cluster/               ← EKS Auto Mode, IAM roles, KMS, access entries, Container Insights
│   ├── uploads-storage/           ← EFS + mount targets + EFS CSI driver add-on
│   ├── app-secrets/               ← Secrets Manager entries, generated JWT/internal keys
│   ├── api-firewall/              ← AWS WAF web ACL
│   ├── storefront-cdn/            ← S3 + CloudFront + certificate + DNS
│   ├── github-actions-role/       ← IAM role GitHub Actions can assume via OIDC
│   ├── mongodb-atlas/             ← Atlas project, cluster, per-service users, MONGO_URI secrets
│   └── k8s-microservice/          ← Deployment, Service, HPA, PDB, ServiceAccount
│
├── environments/                  ← all per-environment values live here, nothing else
│   ├── global/                    ← backend config + shared.tfvars
│   ├── staging/                   ← backend config + one .tfvars per stack
│   └── production/
│
└── scripts/
    ├── tf.sh                      ← run terraform for <environment> <stack> safely
    ├── build-and-push.sh          ← build the 3 backend images, push to ECR
    └── deploy-storefront.sh       ← build the React app, publish to S3 + CloudFront
```

Why **modules vs stacks**: a *module* is a function (inputs, outputs, no state of its own). A *stack* (root module) is a program that calls modules and owns one state file. All environments run the *same* stack code with *different* `.tfvars`, so staging really is a rehearsal for production.

---

## 7. Stacks, and the order they run in

```mermaid
flowchart LR
  b["0 bootstrap<br/>state bucket"] --> s["1 shared<br/>ECR, GitHub OIDC"]
  s --> i["2 infrastructure<br/>VPC, EKS, EFS, secrets, WAF, CDN"]
  i -->|SSM contract| d["3 database<br/>MongoDB Atlas, optional"]
  i -->|SSM contract| p["4 platform<br/>node pool, ingress, ESO, metrics"]
  d --> w["5 workloads<br/>the 3 microservices"]
  p --> w
```

| # | Stack | State key | Runs | Typical change |
| --- | --- | --- | --- | --- |
| 0 | `bootstrap` | local file | Once per AWS account | Never |
| 1 | `shared` | `global/shared.tfstate` | Once per account | A new service needs an image repository |
| 2 | `infrastructure` | `<env>/infrastructure.tfstate` | Per environment | Kubernetes upgrade, network or domain changes |
| 3 | `database` | `<env>/database.tfstate` | Per environment, optional | Database tier, backup policy, rotating DB passwords |
| 4 | `platform` | `<env>/platform.tfstate` | Per environment | Node autoscaling limits, add-on upgrades |
| 5 | `workloads` | `<env>/workloads.tfstate` | Per environment, every release | New image tag, replicas, settings |

### Why split into stacks instead of one big configuration?

1. **Kubernetes custom resources need their definitions first.** The workloads stack creates `ExternalSecret` objects. Terraform can only plan those once the External Secrets Operator (platform stack) has installed their definitions into a cluster, which in turn must already exist (infrastructure stack). In a single configuration, the very first `plan` fails.
2. **Provider configuration.** The Kubernetes and Helm providers need the cluster's endpoint *before* planning. When the cluster is created in the same run, that value is unknown, which is a well-known source of flaky plans. Reading it from an existing cluster avoids that.
3. **Blast radius.** A release only touches `workloads`. A typo there can never delete the VPC or the database.
4. **Data outlives clusters.** The database has its own state, so rebuilding or even destroying the infrastructure can't reach it.
5. **Speed.** Small stacks plan in seconds, not minutes.

### The contract between stacks

Later stacks need values from the infrastructure stack (cluster name, subnet IDs, certificate ARN, secret names…). Instead of reading its state file with `terraform_remote_state`, which would expose the whole state including sensitive data, the infrastructure stack **publishes exactly what others need** as one JSON SSM parameter, as HashiCorp recommends:

```jsonc
// /looksmatter/production/infrastructure  (written by stacks/infrastructure/contract.tf)
{
  "cluster_name": "looksmatter-production",
  "region": "ap-south-1",
  "public_subnet_ids": ["subnet-…", "subnet-…", "subnet-…"],
  "nat_public_ips": ["13.x.x.x", "15.x.x.x", "65.x.x.x"],
  "uploads_file_system_id": "fs-…",
  "api_domain": "api.looksmatter.in",
  "api_certificate_arn": "arn:aws:acm:ap-south-1:…",
  "waf_web_acl_arn": "arn:aws:wafv2:ap-south-1:…",
  "storefront_bucket": "looksmatter-production-storefront-…",
  "databases": { "core-service": "looksmatter", "order-service": "looksmatter_orders" },
  "secret_names": { "shared": "looksmatter/production/shared", "payment-gateway": "…" }
}
```

The consumers read it with one data source:

```hcl
data "aws_ssm_parameter" "infrastructure" {
  name = "/${var.project}/${var.environment}/infrastructure"
}
locals {
  infra = jsondecode(data.aws_ssm_parameter.infrastructure.insecure_value)
}
```

`insecure_value` is used on purpose: the parameter holds no secrets, and the regular `value` attribute is marked sensitive, which Terraform refuses to use in `for_each`.

### `scripts/tf.sh`, and why it sets `TF_DATA_DIR`

Every environment uses the same folder per stack (`stacks/workloads/`). Terraform caches the backend settings in the folder's `.terraform/` directory. So without care, `plan` for production right after working on staging would compare *production variables against staging's state*. The wrapper gives every environment its own data directory (`.terraform/production/`, `.terraform/staging/`), passes the right backend key and `.tfvars` file, and initialises on first use:

```bash
bash scripts/tf.sh production infrastructure plan
# = cd stacks/infrastructure
#   TF_DATA_DIR=.terraform/production terraform init -backend-config=../../environments/production/backend.s3.tfbackend \
#                                                   -backend-config=key=production/infrastructure.tfstate
#   TF_DATA_DIR=.terraform/production terraform plan -var-file=../../environments/production/infrastructure.tfvars
```

PowerShell without bash:

```powershell
cd stacks/infrastructure
$env:TF_DATA_DIR = ".terraform/production"
terraform init -reconfigure "-backend-config=../../environments/production/backend.s3.tfbackend" "-backend-config=key=production/infrastructure.tfstate"
terraform plan "-var-file=../../environments/production/infrastructure.tfvars"
```

---

## 8. Autoscaling, layer by layer

| Layer | What scales | Driven by | Configured in |
| --- | --- | --- | --- |
| **Pods** | Replicas of each service (e.g. core-service 2 → 10) | HorizontalPodAutoscaler: average CPU vs 70% of the request | `services` in `environments/<env>/workloads.tfvars` |
| **Nodes** | EC2 instances in the cluster | EKS Auto Mode adds nodes when pods can't be scheduled and removes or replaces them when empty or underused | NodePool `looksmatter-apps` in [stacks/platform/main.tf](stacks/platform/main.tf) |
| **Database** | Atlas tier (M10 → M30) and disk | Atlas compute and disk auto-scaling | `instance_size`, `max_instance_size` in `database.tfvars` |
| **File storage** | EFS throughput and size | EFS elastic mode (automatic) | [modules/uploads-storage](modules/uploads-storage) |
| **Edge** | ALB, CloudFront, WAF | AWS (automatic) | nothing to configure |

### What happens when a sale starts

```mermaid
sequenceDiagram
  participant U as Shoppers
  participant HPA as HorizontalPodAutoscaler
  participant S as Kubernetes scheduler
  participant AM as EKS Auto Mode
  participant SVC as Service endpoints

  U->>HPA: core-service CPU rises above 70 percent of its request
  HPA->>S: scale core-service from 2 to 4 replicas
  S->>S: one new pod fits on an existing node, one stays Pending
  S->>AM: Pending pod needs capacity
  AM->>AM: choose the cheapest fitting instance allowed by the NodePool
  AM-->>S: a new node joins in about a minute
  S->>SVC: pod passes readiness and starts receiving requests
  Note over U,SVC: later, traffic falls
  HPA->>S: after 5 quiet minutes, scale down by at most 50 percent per minute
  AM->>AM: node empty or underused for 5 minutes, drain it within PDB limits
```

The numbers, and the reasoning behind them:

- **Target 70% CPU**: headroom for spikes while new pods start.
- **Scale up fast**: up to double the pods, or +4 pods, every 30 seconds, with no waiting.
- **Scale down slowly**: wait 5 minutes, then remove at most half per minute. Traffic often comes back, and churn wastes money.
- **Node pool ceiling**: `node_pool_cpu_limit` (32 vCPU in production) is a hard cost cap; the pool never grows beyond it. The built-in `general-purpose` pool remains as a fallback for system add-ons.
- **Consolidation**: Auto Mode moves pods off underused nodes and replaces nodes with cheaper ones, never evicting more than a PodDisruptionBudget allows (one pod per service at a time).
- **Node refresh**: every node is replaced at least every 14 days (`expireAfter: 336h`), so nodes always run recently patched images.
- **Spot capacity**: staging prefers spot instances (much cheaper; AWS can reclaim them with 2 minutes' notice). The services tolerate this because they run several replicas spread over zones.

### Watching it work

```bash
kubectl -n looksmatter get hpa -w                 # replicas and CPU, live
kubectl get nodes -L karpenter.sh/capacity-type,node.kubernetes.io/instance-type,topology.kubernetes.io/zone
kubectl get nodepools,nodeclaims                  # what Auto Mode decided to launch
kubectl -n looksmatter top pods                   # needs metrics-server (installed by the platform stack)
```

To see it scale, put load on a read endpoint **in staging**: for example `GET /api/products` with a load generator such as k6, hey, or `postman performance run`. Watch the HPA react within a minute and a new node appear shortly after.

---

## 9. Security model

### Network

- Nodes and pods are in **private subnets**: nothing in the cluster has a public IP. The only public entry is the ALB.
- core-service and order-service are `ClusterIP` Services, unreachable from outside the cluster. The gateway never routes `/internal/*` (that is the app's own rule), and **NetworkPolicies** add a pod-level firewall:

  | From | To | Allowed? | Why |
  | --- | --- | --- | --- |
  | ALB (anyone) | gateway :5000 | ✅ | Public API |
  | gateway | core-service :5001 | ✅ | Routes `/api/auth`, `/api/products`, … |
  | gateway | order-service :5002 | ✅ | Routes `/api/orders`, `/api/payment` |
  | order-service | core-service :5001 | ✅ | Checkout reads the priced cart |
  | core-service | order-service :5002 | ✅ | Support reports look up orders |
  | anything else | core / order | ❌ | Default deny |

- **MongoDB Atlas accepts connections only from the NAT gateway IPs** (plus admin IPs you add temporarily). TLS 1.2+ is enforced.
- The default security group of the VPC is emptied so nothing relies on it by accident. VPC flow logs record traffic for investigations.

### Identity and access

- **People and CI → cluster**: EKS *access entries* (`authentication_mode = "API"`). The old `aws-auth` ConfigMap is not used. The identity that runs Terraform becomes cluster admin; add others with `cluster_admin_principal_arns`.
- **Pods → AWS**: **EKS Pod Identity**. Only three components need AWS access, and each has its own narrow role: External Secrets (read this environment's secrets), EFS CSI driver (manage access points), CloudWatch agent (write logs and metrics). The application pods get **no** AWS credentials and **no** Kubernetes API token.
- **Nodes**: the node role has only the minimal worker and image-pull policies.
- **Database**: one Atlas user per service with `readWrite` on **its own database only**. order-service cannot even read the users collection. That enforces the microservice boundary in the database itself.
- **CI**: GitHub Actions uses OIDC. The backend workflow can only push images; the storefront workflow can only upload to its bucket and invalidate its CDN. Production storefront releases require the GitHub environment `production`, where you can require a reviewer's approval.

### Secrets: where they come from and how they reach a pod

```mermaid
flowchart LR
  tf["infrastructure stack<br/>ephemeral random values"] -->|write-only| sm[("AWS Secrets Manager<br/>looksmatter/ENV/*")]
  db["database stack<br/>Atlas users"] -->|write-only MONGO_URI| sm
  you["You, once<br/>payment credentials"] -->|put-secret-value| sm
  sm -->|Pod Identity, read-only| eso["External Secrets Operator"]
  eso -->|creates and refreshes| ks["Kubernetes Secret<br/>order-service-secrets"]
  ks -->|envFrom| pod["order-service pod<br/>process.env"]
```

| Secret | Keys | Written by | Ever in Git / tfvars / state? |
| --- | --- | --- | --- |
| `looksmatter/<env>/shared` | `JWT_SECRET`, `INTERNAL_API_KEY` | infrastructure stack (ephemeral + write-only) | No |
| `looksmatter/<env>/core-service` | `MONGO_URI` | database stack (or you) | No |
| `looksmatter/<env>/order-service` | `MONGO_URI` | database stack (or you) | No |
| `looksmatter/<env>/payment-gateway` | `PaymentGateway_CLIENT_ID`, `_SECRET_KEY`, `_ENCRYPTION_KEY`, `_API_URL`, `_STATUS_API_URL` | you, with the AWS CLI | No |

Kubernetes Secrets in etcd are additionally envelope-encrypted with a customer-managed KMS key (rotated yearly).

### Workload hardening

The `looksmatter` namespace enforces the **restricted Pod Security Standard**: Kubernetes rejects any pod that runs as root, allows privilege escalation, keeps Linux capabilities, or skips the seccomp profile. The microservice module meets all of it: uid 1000, read-only root filesystem, `drop: [ALL]`, `RuntimeDefault` seccomp.

### Edge protection (AWS WAF)

| Priority | Rule | Effect |
| --- | --- | --- |
| 0 | `/api/auth/*` rate limit: 300 requests per IP per 5 min | Slows password guessing and signup abuse |
| 1 | Global rate limit: 10,000 per IP per 5 min | Stops floods and aggressive scrapers |
| 2 | AWS IP reputation list | Blocks known malicious sources |
| 3 | AWS common rule set | XSS, path traversal and similar attacks. The 8 KB body-size rule is set to *count* only, because image uploads and bulk product imports are larger |
| 4 | Known bad inputs | Exploit patterns such as Log4Shell |

The limits are deliberately generous: Indian mobile carriers put many customers behind one shared IP (CGNAT), so a tight per-IP limit would block real shoppers. Tune them using the WAF console's sampled requests.

### Encryption and supply chain

- TLS everywhere: CloudFront (TLS 1.2+, HTTP/2 and HTTP/3), ALB (`ELBSecurityPolicy-TLS13-1-2-2021-06`), Atlas (TLS 1.2 minimum), EFS mounts (TLS through the CSI driver).
- At rest: EKS secrets (KMS), EFS, S3 buckets, ECR, Secrets Manager, Atlas.
- Images: immutable tags, vulnerability scan on push, deployments pinned by digest.
- The Terraform state bucket refuses non-TLS access, blocks public access, and keeps versions of every state file.

---

## 10. Prerequisites

### Tools

| Tool | Version | Used for |
| --- | --- | --- |
| [Terraform](https://developer.hashicorp.com/terraform/install) | ≥ 1.11 | Everything (write-only arguments need 1.11) |
| [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) | latest | Credentials; also used by Terraform to log in to EKS |
| [kubectl](https://kubernetes.io/docs/tasks/tools/) | within one minor version of the cluster | Inspecting the cluster |
| Docker | 24+ | Building images |
| Node.js | 22+ | Building the storefront |
| bash | any | The scripts. On Windows, use **Git Bash** |
| [TFLint](https://github.com/terraform-linters/tflint) | optional | Linting |

### Accounts and one-time setup

1. **AWS account**, with an identity that can create IAM, VPC, EKS and related resources. Prefer AWS IAM Identity Center (SSO): `aws configure sso`, then `export AWS_PROFILE=<profile>`.
2. **Route 53 hosted zone for `looksmatter.in`.** Certificates are validated through DNS, and DNS records are created automatically. If the domain is registered elsewhere, create the hosted zone in Route 53 and replace the domain's name servers at the registrar with the four NS values Route 53 shows. Move existing records (e-mail MX, verification TXT) into Route 53 first.
3. **MongoDB Atlas organization** (if you use the database stack). Create a service account in Atlas (Organization → Access Manager → Service Accounts) with the *Organization Project Creator* role, then:

   ```bash
   export MONGODB_ATLAS_CLIENT_ID="…"
   export MONGODB_ATLAS_CLIENT_SECRET="…"
   ```

   Programmatic API keys work too: `MONGODB_ATLAS_PUBLIC_API_KEY` / `MONGODB_ATLAS_PRIVATE_API_KEY`.
4. **Payment provider credentials** for the UPI gateway, the same values as in `services/order-service/.env`.

---

## 11. First deployment, step by step

Allow about two hours the first time; most of it is waiting for AWS. Do **staging first**, then repeat for production.

### Step 0: Validate the code (no AWS access needed)

```bash
terraform fmt -check -recursive

for dir in bootstrap stacks/*; do
  (cd "$dir" && TF_DATA_DIR=.terraform/validate terraform init -backend=false -input=false >/dev/null \
    && TF_DATA_DIR=.terraform/validate terraform validate) || echo "❌ $dir"
done

tflint --init && tflint --recursive    # optional
```

`init -backend=false` downloads providers without touching any state. Commit the generated `.terraform.lock.hcl` files: they pin the exact provider builds for everyone. If your team uses several operating systems, add their hashes with `terraform providers lock -platform=linux_amd64 -platform=windows_amd64 -platform=darwin_arm64`.

### Step 1: Bootstrap the state bucket (once per AWS account)

```bash
cd bootstrap
terraform init
terraform apply
terraform output backend_config
cd ..
```

Copy the bucket name into `environments/global/`, `environments/staging/` and `environments/production/` `backend.s3.tfbackend` (replace `REPLACE_WITH_AWS_ACCOUNT_ID`).

This stack's own state is a local file (`bootstrap/terraform.tfstate`, git-ignored). Either back it up, or move it into the bucket: add `backend "s3" {}` to `bootstrap/versions.tf`, then run `terraform init -migrate-state -backend-config=../environments/global/backend.s3.tfbackend -backend-config=key=global/bootstrap.tfstate`.

### Step 2: Shared resources (once per account)

Check `environments/global/shared.tfvars`. If your account already has a GitHub OIDC provider, set `create_github_oidc_provider = false`. Then:

```bash
bash scripts/tf.sh global shared plan
bash scripts/tf.sh global shared apply
```

### Step 3: Build and push the backend images

```bash
bash scripts/build-and-push.sh
# → Pushed tag: 3f2c1ab9d4e5
```

The tag is the backend's commit ID, so you always know exactly which code is running. The script expects the backend checked out next to this folder (`../looksmatter-backend`); point `BACKEND_DIR` elsewhere if not. Likewise, the storefront script uses `UI_DIR` (default `../looksmatter_ui`).

### Step 4: Infrastructure

Review `environments/staging/infrastructure.tfvars`: domains, CIDRs, and `cluster_endpoint_public_access_cidrs`, which should be narrowed to your office/VPN/CI IPs. Then:

```bash
bash scripts/tf.sh staging infrastructure plan
bash scripts/tf.sh staging infrastructure apply      # ~20–30 minutes; EKS and CloudFront take the longest
```

Point kubectl at the new cluster (the command is also an output):

```bash
aws eks update-kubeconfig --region ap-south-1 --name looksmatter-staging
kubectl get nodes    # one or two nodes for the add-ons: Auto Mode launches nodes only when pods need them
```

### Step 5: Store the payment provider credentials

Create `payment-gateway.json` (git-ignored by name) with the values from your current `order-service/.env`:

```json
{
  "PaymentGateway_CLIENT_ID": "…",
  "PaymentGateway_SECRET_KEY": "…",
  "PaymentGateway_ENCRYPTION_KEY": "…",
  "PaymentGateway_API_URL": "…",
  "PaymentGateway_STATUS_API_URL": "…"
}
```

```bash
aws secretsmanager put-secret-value --region ap-south-1 \
  --secret-id looksmatter/staging/payment-gateway --secret-string file://payment-gateway.json
rm payment-gateway.json
```

`PaymentGateway_CALLBACK_URL` is not in this file: Terraform sets it to `https://<api_domain>/api/payment/webhook`. A staging environment without real credentials still needs the secret to exist, so use placeholder values. order-service only warns about them, and payments fail until real values are set.

### Step 6: Database

**Option A: new Atlas cluster (database stack).** Put your Atlas organization ID into `environments/staging/database.tfvars`, export the Atlas credentials ([§10](#10-prerequisites)), then:

```bash
bash scripts/tf.sh staging database apply     # ~10 minutes
```

This creates the cluster, one user per service, an IP access list containing the NAT IPs, and writes each service's `MONGO_URI` into its secret.

**Option B: keep an existing MongoDB.** Skip the database stack. Allow-list the NAT IPs (`terraform output nat_public_ips` of the infrastructure stack) in your MongoDB, then store the connection strings:

```bash
aws secretsmanager put-secret-value --region ap-south-1 --secret-id looksmatter/staging/core-service \
  --secret-string '{"MONGO_URI":"mongodb+srv://core-user:…@cluster.example.mongodb.net/?retryWrites=true&w=majority"}'
aws secretsmanager put-secret-value --region ap-south-1 --secret-id looksmatter/staging/order-service \
  --secret-string '{"MONGO_URI":"mongodb+srv://order-user:…@cluster.example.mongodb.net/?retryWrites=true&w=majority"}'
```

The database *names* (`looksmatter`, `looksmatter_orders`) come from the `databases` variable of the infrastructure stack (a default in `stacks/infrastructure/variables.tf`; override it in `infrastructure.tfvars`), not from the URI.

**Moving existing data into a new cluster.** Add your IP to `admin_access_cidrs`, re-apply the database stack, then copy the old database (users, products, carts, reports and the old orders) during a quiet period:

```bash
mongodump --uri "<old connection string>" --db looksmatter --archive \
  | mongorestore --uri "<new core-service MONGO_URI>" --archive --nsInclude "looksmatter.*"
```

Then split the orders into `looksmatter_orders` with the backend's migration script, run as a Kubernetes Job (see [One-off jobs](#one-off-jobs-seed-data-and-the-orders-migration)) after Step 8. Remove your IP from `admin_access_cidrs` afterwards.

### Step 7: Platform

```bash
bash scripts/tf.sh staging platform apply
kubectl get nodepools                       # looksmatter-apps, general-purpose, system
kubectl -n external-secrets get pods        # external-secrets controller running
```

### Step 8: Workloads

```bash
bash scripts/tf.sh staging workloads apply -var image_tag=3f2c1ab9d4e5
```

Terraform waits until the secrets are synced, every Deployment has rolled out, and the load balancer exists, then creates the `api.staging.looksmatter.in` DNS record. If anything isn't healthy, the apply fails instead of reporting success.

### Step 9: Storefront

```bash
bash scripts/deploy-storefront.sh staging
```

This builds the React app with `VITE_API_BASE_URL=https://api.staging.looksmatter.in/api`, uploads it with the right cache headers, and refreshes CloudFront.

### Step 10: Verify

```bash
curl -s https://api.staging.looksmatter.in/            # "API running successfully"
curl -s https://api.staging.looksmatter.in/health      # {"status":"ok","services":{...}}
kubectl -n looksmatter get pods,hpa,pdb
kubectl -n looksmatter logs deploy/gateway --tail=20
```

Then open `https://staging.looksmatter.in`: sign up, add to bag, check out, upload a product image as admin, and file a support report.

### Step 11: Going live (production)

Repeat Steps 4–10 with `production`, then:

- [ ] Register `https://api.looksmatter.in/api/payment/webhook` as the callback URL with the payment provider. Give them the NAT IPs if they allow-list callers.
- [ ] If `looksmatter.in` still points at Netlify, the storefront apply fails on the existing DNS records (on purpose: nothing gets overwritten silently). Delete the old records at cutover time, then apply again.
- [ ] Keep the old backend running until traffic has moved. Set `extra_cors_origins = ["https://looksmatter.netlify.app"]` during the switch if the old site stays up.
- [ ] Set up alarms in CloudWatch (5xx rate on the ALB, pod restarts, Atlas alerts) and an AWS Budgets alert.

---

## 12. Day-2 operations

### Release a new backend version

```bash
bash scripts/build-and-push.sh                                  # → tag abc123def456
bash scripts/tf.sh staging    workloads apply -var image_tag=abc123def456
bash scripts/tf.sh production workloads apply -var image_tag=abc123def456
```

The same image goes to staging and then production. Kubernetes performs a rolling update with zero downtime. **Rollback** is the same command with the previous tag.

To release **one service only**, keep `image_tag` at the tag that is running now (the `deployed_images` output shows it) and override just that service:

```bash
bash scripts/tf.sh production workloads apply -var image_tag=<current tag> \
  -var 'image_tag_overrides={"order-service":"abc123def456"}'
```

### Release the storefront

```bash
bash scripts/deploy-storefront.sh production
```

### Change scaling

Edit `services` in `environments/<env>/workloads.tfvars` (replicas, CPU target, requests and limits), or the node pool limits in `platform.tfvars`, then apply that stack.

### Rotate secrets

| What | How | Then |
| --- | --- | --- |
| `JWT_SECRET` + `INTERNAL_API_KEY` | Increment `shared_secrets_version` in `infrastructure.tfvars`, apply | Restart both services (shoppers are signed out) |
| Database passwords | Increment `credentials_version` in `database.tfvars`, apply | Restart core-service and order-service |
| Payment credentials | `aws secretsmanager put-secret-value …` | Restart order-service |

External Secrets refreshes the Kubernetes Secrets within an hour. To apply immediately, force a sync, then restart:

```bash
kubectl -n looksmatter annotate externalsecret --all force-sync=$(date +%s) --overwrite
kubectl -n looksmatter rollout restart deploy/core-service deploy/order-service
```

Environment variables are read when a process starts, which is why the restart is needed.

### Upgrade Kubernetes

Upgrade one minor version at a time, staging first. Set `kubernetes_version = "1.38"` in `infrastructure.tfvars` and apply. EKS upgrades the control plane; Auto Mode then replaces nodes gradually, respecting the PodDisruptionBudgets. Clusters use `upgrade_policy = STANDARD`: when a version leaves standard support, EKS upgrades it automatically instead of moving it to the much more expensive extended support. Check the [EKS version calendar](https://docs.aws.amazon.com/eks/latest/userguide/kubernetes-versions.html) a few times a year.

### Logs and metrics

- `kubectl -n looksmatter logs deploy/order-service -f` for live logs.
- CloudWatch Logs: `/aws/containerinsights/<cluster>/application` holds every container log line. Search by `X-Request-Id` with CloudWatch Logs Insights.
- CloudWatch → Container Insights: CPU, memory and restarts per service, node and pod.
- `/aws/eks/<cluster>/cluster` holds control plane logs (API, audit, authenticator).

### One-off jobs: seed data and the orders migration

Both run the existing images as Kubernetes Jobs. The examples use production names; change the tag and namespace as needed.

**Orders migration** (copies `looksmatter.orders` into `looksmatter_orders` and backfills snapshots). It uses core-service's credentials for the source database and order-service's for the target, so neither user gets extra rights:

```yaml
# migrate-orders.yaml. Run the dry run, read the plan in the logs, then add "--apply" and run again.
apiVersion: batch/v1
kind: Job
metadata:
  name: migrate-orders
  namespace: looksmatter
spec:
  backoffLimit: 0
  ttlSecondsAfterFinished: 86400
  template:
    spec:
      restartPolicy: Never
      securityContext:
        runAsNonRoot: true
        runAsUser: 1000
        seccompProfile:
          type: RuntimeDefault
      containers:
        - name: migrate
          image: <account>.dkr.ecr.ap-south-1.amazonaws.com/looksmatter/order-service:<tag>
          command: ["node", "scripts/migrate-orders.js"]
          envFrom:
            - secretRef:
                name: order-service-secrets          # MONGO_URI = target cluster user
          env:
            - name: MONGO_DB
              value: looksmatter_orders
            - name: SOURCE_MONGO_DB
              value: looksmatter
            - name: SOURCE_MONGO_URI
              valueFrom:
                secretKeyRef:
                  name: core-service-secrets         # core-service's user owns "looksmatter"
                  key: MONGO_URI
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop: ["ALL"]
```

```bash
kubectl apply -f migrate-orders.yaml && kubectl -n looksmatter logs -f job/migrate-orders
kubectl -n looksmatter delete job migrate-orders    # before running it again with --apply
```

**Seed data**: ⚠️ the seed script **deletes all products and users** before inserting samples. Only ever run it against a new, empty database, such as a fresh staging environment. It needs the catalogue file and admin credentials:

```bash
kubectl -n looksmatter create configmap seed-products --from-file=products.json=../looksmatter_ui/src/data/products.json
kubectl -n looksmatter create secret generic seed-admin \
  --from-literal=ADMIN_EMAIL=admin@example.com --from-literal=ADMIN_PASSWORD='<strong password>'
```

Then run a Job like the one above with the **core-service** image, `command: ["node", "src/seed/seed.js"]`, `envFrom` both `core-service-secrets` and `seed-admin`, `MONGO_DB=looksmatter`, `SEED_PRODUCTS_FILE=/seed/products.json`, and the ConfigMap mounted at `/seed`. Delete the ConfigMap, the Secret and the Job afterwards.

### Add a new microservice

1. Add its name to `services` in `environments/global/shared.tfvars` and apply `shared` (new ECR repository).
2. Add a build context for it to `scripts/build-and-push.sh`.
3. If it needs secrets: add an entry in `modules/app-secrets` and in `secret_sources` in `stacks/workloads/main.tf`.
4. Add a `module "<name>"` block calling `modules/k8s-microservice` in `stacks/workloads/main.tf`, and a sizing entry in `services` in each `workloads.tfvars`.
5. Allow its callers in `stacks/workloads/network-policies.tf`, and route to it from the gateway (application code).

### Destroy an environment

First turn off the protections, and **apply** that change: Terraform reads these settings from state at destroy time.

| Setting | File | Value for destroy |
| --- | --- | --- |
| `termination_protection_enabled` | `database.tfvars` | `false` |
| `eks_deletion_protection` | `infrastructure.tfvars` | `false` |
| `storefront_force_destroy` | `infrastructure.tfvars` | `true` (already in staging): S3 can't delete a bucket that still holds files or old versions |
| `secrets_recovery_window_days` | `infrastructure.tfvars` | `0` if you will re-create the environment soon (see below) |

Then destroy in reverse order, so each controller can clean up what it created (for example, deleting the Ingress removes the ALB):

```bash
bash scripts/tf.sh staging workloads destroy -var image_tag=<the deployed tag>   # it must still exist in ECR
bash scripts/tf.sh staging platform destroy
bash scripts/tf.sh staging database destroy
bash scripts/tf.sh staging infrastructure destroy
```

Secrets Manager normally keeps deleted secrets for the recovery window (7 days in staging), and their names stay taken. Re-creating the environment within that window then fails with `ResourceExistsException`. Either destroy with `secrets_recovery_window_days = 0` as above, or afterwards run `aws secretsmanager delete-secret --force-delete-without-recovery --secret-id <name>` for each of the four secrets. To keep the old values instead, `restore-secret` them and `terraform import` each into `module.secrets.aws_secretsmanager_secret.this["<key>"]`.

---

## 13. CI/CD with GitHub Actions

The Terraform creates the IAM roles; these workflows (added to the application repositories) use them. Store the role ARNs from the `shared` and `infrastructure` outputs as repository variables.

**Backend: build and push images on every push to `main`** (`looksmatter_bc/.github/workflows/images.yml`):

```yaml
name: Build images
on:
  push:
    branches: [main]

permissions:
  id-token: write    # lets the job request the OIDC token AWS verifies
  contents: read

jobs:
  build:
    runs-on: ubuntu-latest
    strategy:
      matrix:
        include:
          - { service: gateway, context: gateway }
          - { service: core-service, context: services/core-service }
          - { service: order-service, context: services/order-service }
    steps:
      - uses: actions/checkout@v4
      - uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: ${{ vars.AWS_IMAGE_PUSH_ROLE_ARN }}   # output backend_ci_role_arn
          aws-region: ap-south-1
      - id: ecr
        uses: aws-actions/amazon-ecr-login@v2
      - name: Build and push
        run: |
          image="${{ steps.ecr.outputs.registry }}/looksmatter/${{ matrix.service }}:${GITHUB_SHA::12}"
          docker build --platform linux/amd64 -t "$image" "${{ matrix.context }}"
          docker push "$image"
```

**Storefront: publish to staging on `main`, production after approval** (`looksmatter_ui/.github/workflows/publish.yml`):

```yaml
name: Publish storefront
on:
  push:
    branches: [main]

permissions:
  id-token: write
  contents: read

jobs:
  staging:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-node@v4
        with:
          node-version: 22
      - uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: ${{ vars.AWS_STAGING_STOREFRONT_ROLE_ARN }}
          aws-region: ap-south-1
      - run: bash .github/publish.sh staging

  production:
    needs: staging
    runs-on: ubuntu-latest
    environment: production    # add required reviewers in GitHub → Settings → Environments
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-node@v4
        with:
          node-version: 22
      - uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: ${{ vars.AWS_PRODUCTION_STOREFRONT_ROLE_ARN }}
          aws-region: ap-south-1
      - run: bash .github/publish.sh production
```

`.github/publish.sh` is the body of `scripts/deploy-storefront.sh`. The storefront role is allowed to read the infrastructure contract, upload to its bucket, and invalidate its CDN, and nothing else.

**Deploying the workloads from CI** needs a role that can apply the workloads stack (read the state bucket, describe the cluster, be a cluster admin through an access entry). That role is not included on purpose: start with releases run by a person, and automate once the process is routine. Its ARN then goes into `cluster_admin_principal_arns`.

---

## 14. Staging vs production

Same code, different values. These are the main differences:

| Setting | Staging | Production |
| --- | --- | --- |
| Availability Zones | 2 | 3 |
| NAT gateways | 1 shared | 1 per zone |
| Flow logs | rejected traffic, 14 days | all traffic, 90 days |
| EKS deletion protection | off | on |
| Node capacity | spot first, then on-demand | on-demand |
| Node pool ceiling | 16 vCPU / 64 GiB | 32 vCPU / 128 GiB |
| Replicas per service | 1–3 | 2–6 (gateway), 2–10 (core, order) |
| Atlas | M10 → M20, no point-in-time restore, no termination protection | M10 → M30, point-in-time restore, termination protection |
| Upload backups | off | daily |
| Storefront bucket `force_destroy` | on (one-step teardown) | off |
| Secret recovery window | 7 days | 30 days |
| Storefront publish | every push to `main` | GitHub environment `production` (approval) |
| CORS | storefront + `http://localhost:5173` | storefront domains only |

---

## 15. What it costs

Rough monthly estimates for `ap-south-1` at small-shop traffic, in USD. Prices change, so confirm with the [AWS Pricing Calculator](https://calculator.aws/) and Atlas's pricing page before committing.

| Item | Staging | Production | Notes |
| --- | --- | --- | --- |
| EKS control plane | ~$73 | ~$73 | $0.10 per hour per cluster |
| EC2 nodes + Auto Mode fee | ~$30–70 (spot) | ~$130–250 | 2–3 small nodes at baseline; grows only under load |
| NAT gateways | ~$35–45 | ~$110–130 | per gateway-hour + per GB |
| Load balancer | ~$20–25 | ~$20–35 | |
| AWS WAF | ~$10–12 | ~$10–15 | ACL + rules + per million requests |
| MongoDB Atlas | ~$60–80 (M10) | ~$70–150 (M10 → autoscaled, PITR) | |
| CloudWatch (logs, Container Insights, flow logs) | ~$10–25 | ~$30–80 | depends mostly on log volume |
| EFS, S3, CloudFront, Secrets Manager, KMS, Route 53 | ~$5–15 | ~$10–40 | CloudFront grows with traffic |
| **Total** | **~$250–350** | **~$450–750** | |

Ways to spend less:

- Use **spot** in production too (`node_capacity_types = ["spot", "on-demand"]`).
- Build **arm64** images and allow Graviton nodes (`node_architectures = ["amd64", "arm64"]` after a multi-arch build); they are typically cheaper per vCPU.
- **Compute Savings Plans** for the steady baseline.
- Staging: shorter log retention, `enable_container_insights = false`, and a cheaper Atlas tier for development.
- Leave `enable_interface_endpoints = false` until NAT data charges justify it.

---

## 16. App changes worth making

None of these block deployment, but they would make the platform simpler or more robust. They came out of reviewing the backend code while writing this.

| Change | Why |
| --- | --- |
| **Store uploads in S3** instead of the local folder | Removes EFS and its CSI driver; images could be served straight from CloudFront. |
| **Make order numbers collision-proof** | `orderNumber` is built from `countDocuments()` plus a timestamp. Two orders saved in the same millisecond could get the same number; the unique index then rejects one with a 500. More replicas make this slightly more likely. Retry on duplicate-key errors or use an atomic counter. |
| **Protect the seed script** | It deletes all products and users. Refuse to run when `NODE_ENV=production` unless a `--force` flag is given. |
| **Add a `/livez` endpoint** | A trivial "process is alive" route lets liveness use HTTP instead of TCP, catching a frozen event loop. |
| **Structured JSON logs** | CloudWatch Logs Insights can then filter by field (request ID, status, latency). |
| **Multi-arch images** | `docker buildx build --platform linux/amd64,linux/arm64` unlocks cheaper Graviton nodes. |

---

## 17. Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| `tf.sh` says to fill in the backend file | Placeholder bucket name | Copy the bucket from `terraform output` in `bootstrap/`. |
| `Error acquiring the state lock` | Another run is in progress, or one crashed | Wait. If you are sure nothing runs: `terraform force-unlock <lock-id>` (via `tf.sh <env> <stack> force-unlock <id>`). |
| `ParameterNotFound: /looksmatter/<env>/infrastructure` | Infrastructure stack not applied yet, or wrong environment name | Apply infrastructure first; check `environment` in the `.tfvars`. |
| Kubernetes provider: `Unauthorized`, or `executable aws not found` | Your identity isn't a cluster admin, or the AWS CLI isn't installed | Run as the identity that created the cluster, or add yours to `cluster_admin_principal_arns`. Install AWS CLI v2. |
| `no matches for kind "ExternalSecret"` | Platform stack not applied (CRDs missing) | Apply the platform stack first. |
| Workloads apply times out on `kubernetes_manifest.external_secret` | A secret has no value or isn't valid JSON (usually `payment-gateway`) | `kubectl -n looksmatter describe externalsecret order-service`, then fix the value (Step 5). |
| Pods `CrashLoopBackOff`, log says `missing environment variables` | A key is missing from a secret | Check the JSON keys against [§9](#secrets-where-they-come-from-and-how-they-reach-a-pod). |
| Pods restart, log says `DB connection error` / timeouts | MongoDB doesn't accept the NAT IPs, or wrong `MONGO_URI` | Check the Atlas IP access list (database stack) or your MongoDB's allow-list. |
| `kubectl get hpa` shows `<unknown>` | metrics-server not ready yet | `kubectl -n kube-system get pods -l app.kubernetes.io/name=metrics-server`; wait a minute after install. |
| Pods `Pending` for minutes | Node pool limit reached, or no capacity for the allowed instance types | `kubectl describe pod …`, `kubectl get nodeclaims`. Raise `node_pool_cpu_limit` or allow more instance categories. |
| PVC `core-service-uploads` stays `Pending` | EFS CSI add-on not active, or mount targets missing | `aws eks describe-addon --cluster-name <cluster> --addon-name aws-efs-csi-driver`; check the EFS security group allows 2049 from the private subnets. |
| Ingress has no address; apply waits on `wait_for_load_balancer` | Load balancer couldn't be created | `kubectl -n looksmatter describe ingress api` shows the reason (certificate not issued, subnet problem). |
| `502` from the API | No ready gateway pods, or a service is down | `kubectl -n looksmatter get pods`; the gateway answers `502` with the service name when one service is unreachable. |
| `504` from the API | A service took longer than `PROXY_TIMEOUT_MS` | Check that service's logs and database latency. |
| `403` from the API for real users | A WAF rule matched | WAF console → web ACL → Sampled requests. Raise a rate limit, or override the rule. |
| Browser CORS error | Origin not allowed | Add the domain to `storefront_domains` or `extra_cors_origins`, then apply workloads. |
| Storefront shows `AccessDenied` XML | Bucket empty, or the request is reaching S3 directly | Run `deploy-storefront.sh`; use the CloudFront URL or domain, not the bucket URL. |
| ACM certificate stuck in "Pending validation" | The domain's DNS isn't served by this Route 53 zone | Check the name servers at the registrar ([§10](#10-prerequisites)). |
| `Route53 record already exists` | Old records (e.g. Netlify) for the same name | Delete them at cutover, or import them into Terraform. |
| Payment status never updates | Webhook not reaching the API | Callback URL registered with the provider? WAF blocking it? Check order-service logs for `/api/payment/webhook`. |
| `destroy` fails with `BucketNotEmpty` | The storefront bucket still holds files or old versions | Set `storefront_force_destroy = true`, **apply**, then destroy again. |
| `ResourceExistsException` when re-creating an environment | Secrets from the destroyed one are still in their recovery window | See [Destroy an environment](#destroy-an-environment). |
| `destroy` hangs on subnets or the VPC | Load balancer or network interfaces left behind by Kubernetes | Destroy `workloads` and `platform` before `infrastructure`; delete stray load balancers tagged with the cluster name. |
| Atlas provider: `credentials` error | Atlas variables not exported in this shell | Export `MONGODB_ATLAS_CLIENT_ID` / `MONGODB_ATLAS_CLIENT_SECRET`. |

---

## 18. Versions and upgrades

Pinned in each `versions.tf` (current as of November 2026):

| Component | Constraint / version | Notes |
| --- | --- | --- |
| Terraform | `>= 1.11, < 2.0` | 1.10 added S3 lock files and ephemeral resources, 1.11 write-only arguments |
| `hashicorp/aws` | `~> 6.0` | |
| `hashicorp/kubernetes` | `~> 3.0` | Only versioned resource types (`*_v1`, `*_v2`) are used |
| `hashicorp/helm` | `~> 3.0` | v3 syntax: `kubernetes = { … }` is an attribute, not a block |
| `hashicorp/random` | `~> 3.7` | 3.7 added the ephemeral `random_password` |
| `mongodb/mongodbatlas` | `~> 2.0` | v2 syntax: `replication_specs = [ … ]` and other nested attributes |
| Kubernetes (EKS) | `1.37` | standard support until December 2027 |
| metrics-server chart | `3.14.0` | |
| External Secrets chart | `2.15.0` | API `external-secrets.io/v1` |

`~> 6.0` allows any 6.x release but never 7.0, so minor updates arrive with `terraform init -upgrade` and majors are a deliberate decision. After upgrading, run `terraform plan` in every stack and commit the updated `.terraform.lock.hcl` files. Upgrade Helm charts by changing the version variables in the platform stack, in staging first.

---

## 19. Glossary

| Term | Meaning |
| --- | --- |
| **ALB** | Application Load Balancer: AWS's HTTP(S) load balancer. |
| **Availability Zone (AZ)** | One of several isolated data centres in a region. Spreading across 3 survives losing one. |
| **CRD** | Custom Resource Definition: teaches Kubernetes a new object type (e.g. `ExternalSecret`). |
| **CIDR** | IP range notation, e.g. `10.20.0.0/16` (65,536 addresses). |
| **EKS Auto Mode** | EKS where AWS also manages the nodes and core add-ons. |
| **ECR** | Elastic Container Registry: AWS's private Docker registry. |
| **EFS** | Elastic File System: a network file system many machines can mount at once. |
| **ESO** | External Secrets Operator: copies secrets from AWS into Kubernetes Secrets. |
| **HPA** | HorizontalPodAutoscaler: changes the number of pods based on metrics. |
| **Ingress** | Kubernetes object describing HTTP routing into the cluster; here it becomes an ALB. |
| **Karpenter / NodePool** | Node autoscaler and its configuration object; Auto Mode uses this API. |
| **NAT gateway** | Lets private subnets reach the internet without being reachable from it. |
| **NetworkPolicy** | Firewall rules between pods. |
| **OIDC** | OpenID Connect: lets GitHub prove a workflow's identity to AWS. |
| **PDB** | PodDisruptionBudget: limits how many pods voluntary maintenance may stop at once. |
| **Pod Identity** | EKS feature that gives a pod an IAM role. |
| **Pod Security Standards** | Built-in Kubernetes rules (`restricted` is the strictest) enforced per namespace. |
| **Probe** | Kubernetes health check: startup, readiness (receive traffic?) and liveness (restart?). |
| **State** | Terraform's record of what it manages. Treat it as sensitive. |
| **Write-only argument** | A Terraform argument that is sent to the API but never saved in state. |
| **WAF** | Web Application Firewall: filters HTTP requests before they reach the app. |
