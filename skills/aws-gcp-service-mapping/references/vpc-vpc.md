# VPC ↔ VPC (AWS ↔ GCP)

Both clouds call it "VPC". They are similar at concept level but differ enough that "create a VPC and a subnet" is not a portable recipe.

## API shape differences

| AWS VPC | GCP VPC | Notes |
| --- | --- | --- |
| Region-scoped VPC | Region-scoped VPC, **global by default** (VPC is global; subnets are regional/zonal) | GCP VPCs are NOT scoped to a region. |
| 1 VPC = 1 CIDR (or multiple CIDRs after 2023) | 1 VPC = N subnets across regions, each with its own CIDR | Subnets hold the CIDR. |
| Internet Gateway (attached to VPC) | Implicit — every VPC has implicit egress; ingress via external IP | No IGW resource to declare. |
| Route Tables (per subnet) | Routes (per VPC, can be applied by network tags) | Per-VPC + tag-based policy. |
| NAT Gateway (regional, AZ-bound) | Cloud NAT (regional, regional scope) | GCP NAT is regional, not per-AZ. |
| Subnet (1 per AZ) | Subnetwork (1+ per region, span all zones) | GCP subnet is regional. |
| Security Group | No direct equivalent; closest: VPC firewall with target tag | Stateful, tagging-based. |
| NACL (stateless) | No NACL; closest: custom-mode VPC subnet with firewall rules above | All filtering happens via firewall. |
| VPC endpoint (S3, DynamoDB) | Private Google Access via Private Service Connect | Different access surface. |
| Transit Gateway | Network Connectivity Center (NCC) hub-and-spoke | GCP approach is NCC + VPC spokes. |
| VPC peering | VPC peering (transitive peering NOT supported) | Same constraint — no transit. |
| Customer Gateway + VPN | Cloud VPN (HA VPN supported) | Same shape. |
| PrivateLink | Private Service Connect | Same shape. |
| Direct Connect | Cloud Interconnect | Same shape. |

## Auth model differences

VPC networking is policy-based on both clouds, but the policy attachment is different:

- AWS: Network Firewall / NACL / Security Group → attached to subnet or ENI.
- GCP: Firewall rules attached to VPC, target by network tag (instance label) or target by service account. **No resource-level firewall on subnets.**

## Known gotchas

1. **GCP subnets are regional, not zonal.** AWS engineers expect one subnet per AZ; GCP automatically spans all zones in the region. Some workload designs assume AZ-pinned subnets for HA planning.
2. **No IGW to declare**: AWS engineers think about "the IGW is in this VPC, this subnet routes to it via this route table". On GCP, default internet routing is implicit for instances with an external IP. To force egress via NAT, use Cloud NAT.
3. **Firewall rule target**: AWS SG = ENI membership. GCP firewall = network tag (instance-level label). Migrate instance SG association to a `tags` parameter on the compute instance, then write a firewall rule that targets that tag.
4. **NACL missing**: AWS NACL is stateless subnet-level; GCP firewall is stateful. NACL rules cannot be mapped 1:1 — combine VPC firewall with `target_tags` and `source_tags` instead.
5. **No ALB/NLB on VPC**: GCP load balancers are referenced from URL maps. `aws_lb` + `aws_lb_target_group` → `google_compute_url_map` + `google_compute_target_http_proxy` + `google_compute_backend_service`.
6. **Service networking**: AWS PrivateLink for "private access to a single AWS service" = GCP Private Service Connect for "private access to a Google service or your own published service".

## IaC conversion

- `aws_vpc` → `google_compute_network` (custom-mode).
- `aws_subnet` → `google_compute_subnetwork`.
- `aws_security_group` + `aws_security_group_rule` → `google_compute_firewall` with the appropriate `direction`, `allowed`, `source_ranges` / `source_tags`.
- `aws_route_table` + `aws_route_table_association` → `google_compute_route` (per-VPC).
- `aws_internet_gateway` → no resource (default).
- `aws_nat_gateway` → `google_compute_router_nat` (paired with a Cloud Router).
