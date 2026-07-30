# `aws_vpc` → `google_compute_network`

A GCP VPC is **global by default**; subnets hold the CIDR. AWS users assume a regional VPC — surface the conceptual shift.

## Resource block — minimal

```hcl
# Before (AWS)
resource "aws_vpc" "example" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true
  tags = { Environment = "prod" }
}

# After (Google)
resource "google_compute_network" "example" {
  project                         = var.project_id
  name                            = "example"
  auto_create_subnetworks         = false  # custom mode — must declare subnets
  routing_mode                    = "REGIONAL"  # or GLOBAL
  enable_ula_internal_ipv6        = false
  delete_default_routes_on_create = false

  description = "production VPC"
}
```

## Field mapping

| `aws_vpc` | `google_compute_network` | Notes |
| --- | --- | --- |
| `cidr_block` | none — declared per-subnet | GCP VPCs don't hold a CIDR |
| `enable_dns_hostnames` / `enable_dns_support` | Cloud DNS + VPC DNS configuration | Out-of-band; not on the resource |
| `tags` | `description` (resource label; not user-set) | Put per-resource labels on subnets/firewalls |
| `instance_tenancy` | n/a | — |
| `ipv6_*` | `enable_ula_internal_ipv6` | — |
| `peerings` | `google_compute_network_peering` (separate resource) | — |

## Custom mode vs Auto mode

- `auto_create_subnetworks = true`: GCP creates a `/20` subnet in **every region** (legacy default). Discouraged for production.
- `auto_create_subnetworks = false`: custom mode. You declare `google_compute_subnetwork` resources.

## Internet egress / ingress

AWS: explicit `aws_internet_gateway` and `aws_route` rules.
GCP: implicit — no IGW resource to declare. Default route `0.0.0.0/0` with `next_hop_internet` is auto-created on network creation. To force egress via Cloud NAT, do NOT add a default route to the VPC; configure Cloud NAT on a `google_compute_router`.

## Routing modes

- `routing_mode = "REGIONAL"`: route distribution stays within region; better control over cost.
- `routing_mode = "GLOBAL"`: routes propagate globally; required for some inter-region cases (legacy global LB target).

## DNS

```hcl
resource "google_dns_policy" "example" {
  project = var.project_id
  name    = "example-dns-policy"
  enable_inbound_forwarding = true

  networks {
    network_url = google_compute_network.example.id
  }
}
```

## State import

```bash
terraform import 'google_compute_network.example' projects/<project>/global/networks/<name>
```

## Common gotchas

1. **GCP VPC is global; AWS VPC is regional**. Migrating AWS engineers will expect IGW, NAT GW, route tables per-VPC — there are no per-VPC NAT/IGW to declare on GCP.
2. **Auto mode default can collide with on-prem CIDRs**. Pick `custom` for production migrations.
3. **No NACL**: AWS subnet-level stateless filter. GCP firewall is stateful (default `direction:INGRESS` blocks responses unless reversed).
4. **No "main route table" concept**. Custom routes are at VPC level and can be tagged to apply by instance tag.
5. **Default VPC** (`default`) exists at project bootstrap but cannot be selected for production use. Create a custom-mode VPC for the migration.
