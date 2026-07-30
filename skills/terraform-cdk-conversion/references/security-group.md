# `aws_security_group` + `aws_security_group_rule` → `google_compute_firewall`

A GCP VPC firewall is a flat collection of rules. No "group" object. Rules target a `direction`, `action`, `target_tags` (instance labels), `source_ranges` (or `source_tags`), and `allowed` (or `denied`). AWS users expect SG-as-object — surface the absence.

## Resource block — minimal

```hcl
# Before (AWS)
resource "aws_security_group" "example" {
  name        = "example"
  description = "allow app traffic"
  vpc_id      = aws_vpc.example.id

  ingress {
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/16"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# After (Google) — two rules (ingress + egress), no group resource
resource "google_compute_firewall" "example_ingress" {
  project     = var.project_id
  name        = "example-ingress"
  network     = google_compute_network.example.id
  description = "allow app traffic"
  direction   = "INGRESS"
  priority    = 1000

  allow {
    protocol = "tcp"
    ports    = ["8080"]
  }

  source_ranges = ["10.0.0.0/16"]
  target_tags   = ["app"]  # applied to instances with `tags = ["app"]`
}

resource "google_compute_firewall" "example_egress" {
  project   = var.project_id
  name      = "example-egress"
  network   = google_compute_network.example.id
  direction = "EGRESS"
  priority  = 1000

  allow {
    protocol = "all"
  }

  destination_ranges = ["0.0.0.0/0"]
  target_tags        = ["app"]
}
```

## Field mapping

| `aws_security_group` (intra-config) | `google_compute_firewall` | Notes |
| --- | --- | --- |
| `name` | `name` | Append `-ingress` / `-egress` to keep both rules. |
| `vpc_id` | `network` | — |
| `description` | `description` | — |
| `ingress` block | separate `INGRESS` rule | — |
| `egress` block | separate `EGRESS` rule | — |
| `cidr_blocks` (source) | `source_ranges` | — |
| `cidr_blocks` (egress dest) | `destination_ranges` | — |
| `from_port` / `to_port` | `ports` list in `allow` block | Single range; multiple ports → multiple rules |
| `protocol` | `protocol` (`tcp`, `udp`, `icmp`, `all`, `esp`, `ah`, `sctp`) | AWS `-1` → GCP `all` |
| `source_security_group_id` (refers to other SG) | `source_tags` (refers to instance tag) | Tag-based reference; not a 1:1 |
| `self = true` | `target_tags = ["..."]` with `source_tags = ["..."]` | Tag referencing same set |
| `priority` (default 1000 — same) | `priority` | Lower = higher priority |

## Stateful vs stateless

AWS SG is **stateful**: an inbound rule implies outbound return traffic is permitted.
GCP firewall is **stateful** by default. Same return-traffic semantics.

## Egress default

- AWS default SG has `allow all egress`. **No explicit egress rule needed in many cases.**
- GCP default: **all egress is allowed** by default (default route exists). Adding an explicit deny-egress rule is recommended for production.

## Default deny

GCP ships with 4 implicit rules:

- `default-allow-ssh`: tcp:22 from `0.0.0.0/0` to all targets (allow).
- `default-allow-rdp`: tcp:3389 from `0.0.0.0/0` (allow).
- `default-allow-icmp`: icmp from `0.0.0.0/0` (allow).
- `default-allow-internal`: internal traffic (allow).

DELETE these in production: they're a backdoor.

```hcl
resource "google_compute_firewall" "delete_default_ssh" {
  name    = "default-allow-ssh"
  network = google_compute_network.example.id
  # When replacing the rule with a deny, omit or recreate with `deny` and `action: "deny"`
}

# WARNING: deleting the default rule (target = no `target_tags`) blocks SSH. Better:
# replace `default-allow-ssh` with a tagged version:
resource "google_compute_firewall" "ssh_admin_only" {
  name      = "default-allow-ssh"
  network   = google_compute_network.example.id
  direction = "INGRESS"
  source_ranges = ["0.0.0.0/0"]
  target_tags = ["ssh-allowed"]
  allow { protocol = "tcp"; ports = ["22"] }
}
# This OVERWRITES the default rule (same name) with a stricter target_tags filter.
```

## State import

Existing GCP firewall rules will conflict on `apply` because default rules share names with the originals. Either delete-then-recreate the rule OR keep the default rules and add narrower tagged rules.

```bash
terraform import 'google_compute_firewall.example_ingress' projects/<project>/global/firewalls/<name>
```

## Common gotchas

1. **Tag-driven, not SG-attached**. Refactor instance code/config to apply tags that match firewall `target_tags`.
2. **Rule conflicts**: GCP firewall rules are evaluated by **priority**, then by **deny precedence**. Same-name rules overwrite each other.
3. **`source_security_group_id`** is **not direct**: AWS SG-as-principal becomes GCP tag-as-principal. Tag mapping is mandatory during conversion.
4. **NACL is gone**: stateless rules have no analog. GCP firewall is always stateful; for stateless behavior use custom VPC subnetworks with explicit `purpose` + custom routes.
5. **Egress deny-all requires explicit rule**. Surface this — many AWS designs assume SG-default-denies-egress and that translates to nothing in GCP.
