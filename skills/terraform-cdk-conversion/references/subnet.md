# `aws_subnet` → `google_compute_subnetwork`

A GCP subnetwork (a "subnet") is **regional and spans all zones** in that region. AWS subnet is **zonal**. Surface this conceptual change.

## Resource block — minimal

```hcl
# Before (AWS)
resource "aws_subnet" "example" {
  vpc_id                  = aws_vpc.example.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = "us-east-1a"
  map_public_ip_on_launch = false
  tags = { Tier = "app" }
}

# After (Google)
resource "google_compute_subnetwork" "example" {
  project       = var.project_id
  name          = "example"
  ip_cidr_range = "10.0.1.0/24"
  region        = "us-east1"  # region only, NOT zone
  network       = google_compute_network.example.id

  private_ip_google_access = true

  description = "app subnet"
}
```

## Field mapping

| `aws_subnet` | `google_compute_subnetwork` | Notes |
| --- | --- | --- |
| `vpc_id` | `network` | — |
| `cidr_block` | `ip_cidr_range` | — |
| `availability_zone` | n/a — region-scoped | Cloud auto-spans zones |
| `map_public_ip_on_launch` | `purpose = "REGIONAL_MANAGED_PROXY"` for load balancer subnets | Not directly applicable |
| `route_table_id` (assoc via `aws_route_table_association`) | n/a — routes are VPC-level + tag-targeted | — |
| `ipv6_cidr_block` | `ip_cidr_range` on the network (ULA) | — |
| `tags` | description only; no per-subnet labels via resource | Use `purpose` or a pre-described convention |
| `assign_ipv6_address_on_creation` | sub-pool on the VPC | — |
| `customer_owned_ipv4_pool` | sub-pool on the VPC | — |

## Subnet purposes

GCP subnets have a `purpose` that constrains what loads them:

- `purpose = "PRIVATE"`: regular subnet.
- `purpose = "REGIONAL_MANAGED_PROXY"`: reserved for Application Load Balancer backends.
- `purpose = "INTERNAL_HTTPS_LOAD_BALANCER"`: reserved for HTTPS LB.
- `purpose = "PRIVATE_SERVICE_CONNECT"`: for Private Service Connect endpoints.

## Private Google Access

`private_ip_google_access = true` enables instances without external IPs to reach Google APIs (Pub/Sub, GCS, etc.). This replaces AWS S3 Gateway Endpoints + private subnets for similar effect.

## Secondary ranges

```hcl
resource "google_compute_subnetwork" "example" {
  name          = "example"
  ip_cidr_range = "10.0.1.0/24"
  region        = "us-east1"
  network       = google_compute_network.example.id

  secondary_ip_range {
    range_name    = "pods"
    ip_cidr_range = "10.1.0.0/16"
  }
  secondary_ip_range {
    range_name    = "services"
    ip_cidr_range = "10.2.0.0/20"
  }
}
```

Used for GKE `cluster_ip_range` and `services_ip_range` aliases.

## State import

```bash
terraform import 'google_compute_subnetwork.example' projects/<project>/regions/<region>/subnetworks/<name>
```

## Common gotchas

1. **GCP subnets span zones**. If the AWS design assumed one subnet per AZ, refactor to one subnet per region with HA via NAT distribution.
2. **Route table association doesn't exist**. All routes are at the VPC level. To restrict instances to a route, use `network_tags` and tag-targeted routes.
3. **`map_public_ip_on_launch`** has no direct parallel — public IP is decided at instance creation (or template).
4. **Cross-region subnets**: not possible. Cross-region traffic must go through the VPC backbone.
