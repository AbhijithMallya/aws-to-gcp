# IAM ↔ Cloud IAM

## Read this first

AWS IAM and GCP Cloud IAM are **NOT** 1:1. They are structurally different:

| Aspect | AWS IAM | Cloud IAM |
| --- | --- | --- |
| Center of gravity | Identity (User/Role) | Policy binding (who × what × where) |
| Where policies attach | Identity or resource | Resource only — policies bind members to roles on resources |
| Policy syntax | JSON with `Action`, `Resource`, `Effect` | YAML or JSON binding, with role definition separate |
| Principal model | Principal = user/role + account + federation | Principal = user/service-account/group × org/workload identity |
| Wildcard `*` Action | Allowed (some services) | Allowed but discouraged; many roles are pre-defined |
| Custom policy authoring | Common; hand-write JSON inline | Discouraged; use pre-defined roles + custom roles for tightening |
| Time-limited credentials | STS `AssumeRole` + external ID | Service account impersonation + short-lived tokens |
| Resource policies | Bucket policy, KMS policy, etc. | Same resources, but always enforced via IAM bindings |
| Trust policies | Per-role trust policy determines who can assume | Implicit in binding — `role.grants.iam.serviceAccountTokenCreator` |
| Permission boundaries | `PermissionsBoundary` on role | IAM Conditions (e.g., `request.time` ); no direct boundary concept |
| Cross-account | Whole-account trust, roles | Org hierarchy + Workload Identity Federation |
| Service accounts | Inline roles attached to EC2 instance profile or Lambda | First-class principals: `name@project.iam.gserviceaccount.com` |

## Hard rules

1. **Never** translate `aws_iam_role` 1:1 to a single `google_service_account`. AWS IAM role = identity; Cloud IAM SA = identity. **AWS IAM policy = role definition + attachment**; on GCP, **role definition is separate from binding**. Forgetting this is the most common bug.
2. Pre-defined GCP roles (`roles/storage.objectAdmin`, `roles/run.invoker`) cover most needs. Custom roles only for gaps.
3. GCP resource bindings are **additive across hierarchy** — granting at project grants to all child resources unless overridden. AWS IAM is the opposite: per-identity grants accumulate.
4. Workload Identity Federation (WIF) replaces IAM Roles Anywhere + STS for cross-cloud (e.g., AWS → GCP via OIDC trust).

## API shape differences

| AWS IAM | Cloud IAM |
| --- | --- |
| `aws iam create-role --assume-role-policy-document file://...` | `gcloud iam service-accounts create` (identity) AND `gcloud projects add-iam-policy-binding` (binding) |
| `aws iam attach-role-policy` | Implicit — choose a pre-defined role when adding binding |
| Inline policy JSON: `{ "Version": "2012-10-17", "Statement": [...] }` | Binding YAML: `{ role: roles/..., members: [serviceAccount:...] }` + role ID |
| `aws:SourceAccount`, `aws:SourceArn` condition keys | `iam.googleapis.com/modified-by`, request-context fields |
| `aws iam create-policy --policy-document file://...` | `gcloud iam roles create --project ...` (custom role YAML) |
| Managed policy ARN | `roles/<id>` (pre-defined) or `projects/<p>/roles/<custom>` |

## Auth model differences

- **AWS**: principal (user/role) signs request with SigV4 using credentials. STS mints temporary credentials for federated users.
- **GCP**: principal (user/SA) signs request with OAuth2 token. Short-lived OIDC tokens for service accounts; impersonation chains via `iam.serviceAccountTokenCreator`.
- **Migration path**: a typical workload running on EC2 with an instance profile attached to an IAM role → GKE/GCE workload with a Kubernetes service account → bound to a GCP service account via Workload Identity.

## Known gotchas

1. **Org folder hierarchy vs AWS OU**: GCP org/folder/project hierarchy acts as a policy boundary (bindings inherit downward). AWS OU is not the same — AWS SCPs are deny-only and apply to the OU subtree.
2. **Trust policies in AWS ≠ condition keys in GCP**: AWS trust policy says "who can assume this role". GCP has no trust policy — instead, callers get `iam.serviceAccountTokenCreator` on a SA, then they can mint tokens. Migration pattern: AWS trust = GCP `roles/iam.serviceAccountTokenCreator` on the target SA.
3. **Maximum policies**: AWS limits managed policies per role to 10. Cloud IAM allows multiple bindings on a resource, but limits role-per-resource to **~1500 bindings**; beyond this, use a Google Group.
4. **Conditional access**: AWS supports `aws:MultiFactorAuthPresent` etc. GCP supports IAM Conditions (CEL — Common Expression Language); syntax is different.
5. **Service account keys**: JSON keys for service accounts are deprecated for new services. Use workload identity federation.
6. **No gMSA, no passRole with managed tags**: AWS PassRole + tag-based auth has no direct GCP equivalent. Translate to direct role binding.
7. **Cross-project grants**: Same org needed. Cross-org requires Workload Identity Federation with explicit trust.
8. **Edge cases**: AWS resource policies (S3 bucket policy, KMS key policy) implement cross-account access — translate to GCP IAM Conditions + bindings, NOT a mirror of the same JSON.

## IaC conversion

`aws_iam_role` is NOT a single resource. Split into:

1. `google_service_account` (identity)
2. `google_project_iam_custom_role` (if a custom role is needed; otherwise use pre-defined)
3. `google_project_iam_member` / `google_storage_bucket_iam_member` (binding to the resource)

See `terraform-cdk-conversion` skill for specific resource block examples.
