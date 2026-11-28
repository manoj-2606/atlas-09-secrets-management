# Atlas-09: Secrets Management with Azure Key Vault on AKS

> **Project 9 of 11** in the [Atlas Platform Portfolio](https://github.com/manoj-2606) — a production-grade Azure cloud engineering portfolio targeting Senior DevOps/Platform Engineer roles in Europe.

## Problem

Projects P1–P8 deploy workloads into Kubernetes with **secrets handled the wrong way** — hardcoded in ConfigMaps, passed as environment variables, or not managed at all:

- **Environment variables leak everywhere.** `kubectl describe pod`, `docker inspect`, `/proc/<pid>/environ`, crash dumps, logging frameworks — all expose env var secrets in plaintext.
- **No centralized secret store.** Secrets scattered across ConfigMaps, pipeline variables, and Helm values — no single source of truth, no audit trail, no rotation.
- **Stored credentials in clusters.** Kubernetes Secrets are base64-encoded (not encrypted). Anyone with RBAC access can decode them instantly.
- **No secret rotation.** Changing a secret means redeploying the pod. No way to update secrets without downtime.
- **No identity-based access.** Pods authenticate to external services with static credentials — shared API keys, connection strings embedded in YAML.

These aren't edge cases — they're **the #1 reason production secrets get compromised** in Kubernetes environments.

## Solution

This project implements **Azure Key Vault + CSI Secrets Store Driver + Workload Identity** — the zero-credential, volume-mounted, auto-rotating secrets pattern:

- **Azure Key Vault** — centralized secret store with audit logging, soft delete, and RBAC
- **CSI Secrets Store Driver** — mounts Key Vault secrets as **files inside the pod** (not env vars)
- **Workload Identity Federation** — pod authenticates to Key Vault via OIDC token exchange, zero stored credentials
- **Secret rotation without restart** — CSI driver polls Key Vault every 30s, pod reads updated file
- **AzurePowerShell@5 for Key Vault ops** — demonstrates cross-tool fluency (Bash + PowerShell in same pipeline)

The paradigm shift: **pods prove their identity to get secrets, instead of secrets being pushed into pods.**

## Architecture

### Secrets Flow — How Pods Get Secrets Without Stored Credentials

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                              AKS Cluster                                    │
│                                                                             │
│  ┌─────────────────────┐     ┌──────────────────────┐                       │
│  │  Pod                │     │  CSI Secrets Store    │                       │
│  │  ┌───────────────┐  │     │  Driver (DaemonSet)   │                       │
│  │  │ /mnt/secrets/  │◄─────│  Polls every 30s      │                       │
│  │  │  db-conn-str   │  │     │                      │                       │
│  │  │  api-key       │  │     └──────────┬───────────┘                       │
│  │  │  app-secret    │  │                │                                   │
│  │  └───────────────┘  │                │ Fetches secrets                    │
│  │                     │                │ using pod's identity               │
│  │  Service Account    │                │                                   │
│  │  (annotated with    │                ▼                                   │
│  │   client-id)        │     ┌──────────────────────┐                       │
│  │  Label: workload    │     │  SecretProviderClass  │                       │
│  │  identity/use=true  │     │  (CRD)                │                       │
│  └─────────┬───────────┘     │  - keyvaultName       │                       │
│            │                 │  - tenantId            │                       │
│            │ OIDC Token      │  - secret objects      │                       │
│            ▼                 └──────────────────────┘                       │
│  ┌───────────────────┐                                                     │
│  │ OIDC Issuer (AKS) │                                                     │
│  │ Issues JWT token   │                                                     │
│  └─────────┬─────────┘                                                     │
└────────────┼───────────────────────────────────────────────────────────────┘
             │
             │ JWT with service account identity
             ▼
  ┌──────────────────────┐         ┌──────────────────────┐
  │  Azure AD            │────────►│  Managed Identity    │
  │  (Entra ID)          │ Matches │  (User-Assigned)     │
  │                      │ federated│                     │
  │  Validates JWT       │ credential│  Has Key Vault     │
  │  against federated   │         │  access policy:      │
  │  credential          │         │  secrets/get          │
  └──────────────────────┘         └──────────┬───────────┘
                                              │
                                              │ Authenticated request
                                              ▼
                                   ┌──────────────────────┐
                                   │  Azure Key Vault     │
                                   │  (Standard SKU)      │
                                   │                      │
                                   │  db-connection-string│
                                   │  api-key             │
                                   │  app-secret          │
                                   └──────────────────────┘
```

### Why Volumes Over Environment Variables

| Aspect | Environment Variables ✗ | Volume Mounts ✓ |
|--------|------------------------|-----------------|
| `kubectl describe pod` | Visible in output | Not shown |
| `docker inspect` | Visible in config | Not shown |
| `/proc/<pid>/environ` | Readable by any process | File-level access control |
| Crash dumps | Included in dump | Not included |
| Logging frameworks | Often logged on startup | Never logged |
| Secret rotation | Requires pod restart | CSI driver updates file, no restart |
| Child processes | Inherit all env vars | Must explicitly read file |

> **Interview answer:** "I never expose secrets as environment variables. Volume mounts are more secure — they don't leak in describe, inspect, or crash dumps, and they support rotation without pod restart via the CSI driver's polling mechanism."

### Secret Rotation Flow

```
1. Secret updated in Key Vault (via PowerShell: Set-AzKeyVaultSecret)
       │
       ▼
2. CSI Secrets Store Driver polls Key Vault (every 30 seconds)
       │
       ▼
3. Driver detects version change
       │
       ▼
4. Driver updates mounted file at /mnt/secrets/<secret-name>
       │
       ▼
5. Pod reads new value on next file read — NO restart needed
```

### Pipeline Flow

```
┌──────────────────────────────────────────────────────────────────────────┐
│                                                                          │
│  ADO Pipeline (azure-pipelines.yml)                                      │
│       │                                                                  │
│       ├── Stage 1: Bootstrap (tfstate storage)                           │
│       ├── Stage 2: Infrastructure (Terraform → AKS + ACR + KV + MI)     │
│       ├── Stage 3a: Build (Docker → Trivy → ACR push) ──────┐           │
│       ├── Stage 3b: InstallCSIDriver (Helm install)  ────────┤ PARALLEL  │
│       ├── Stage 4: DeployApp (Helm → atlas-09 namespace)                 │
│       │       └── SecretProviderClass + volume mount + workload identity │
│       ├── Stage 5: VerifySecrets (kubectl exec → read mounted secrets)   │
│       ├── Stage 6: RotateSecret (AzurePowerShell@5 → update KV secret)  │
│       │       ├── Set-AzKeyVaultSecret (new value)                       │
│       │       ├── Wait 60s (rotation poll + buffer)                      │
│       │       └── kubectl exec → verify pod has new value                │
│       └── Stage 7: Verify (final health checks)                          │
│                                                                          │
└──────────────────────────────────────────────────────────────────────────┘
```

![Architecture](docs/architecture.png)

### Pipeline Stage Details

| Stage | What Happens | Script/Method | Key Detail |
|-------|-------------|---------------|------------|
| Bootstrap | Create TF backend storage | Inline bash | Idempotent |
| Infrastructure | Terraform apply (AKS + ACR + KV + Identity) | `infra.sh` (AzureCLI@2) | Deployment job, `atlas-09-deploy` |
| Build | Vendor → Docker → Trivy → Push ACR | `build.sh` (AzureCLI@2) | Multi-repo checkout |
| InstallCSIDriver | Helm install CSI driver + Azure provider | `install-csi-driver.sh` (AzureCLI@2) | Parallel with Build |
| DeployApp | Helm deploy app with SecretProviderClass | `deploy-app.sh` (AzureCLI@2) | Mounts secrets as volume |
| VerifySecrets | kubectl exec to read mounted secret | `verify-secrets.sh` (AzureCLI@2) | Proves secrets are mounted |
| RotateSecret | Update KV secret → verify pod gets new value | `rotate-secret.ps1` (**AzurePowerShell@5**) | P9 differentiator — PowerShell for KV ops |
| Verify | Final status check | Inline bash | All components healthy |

## Repo Structure

```
atlas-09-secrets-management/
├── terraform/
│   ├── main.tf                           # atlas-infra-base + provider config
│   ├── keyvault.tf                       # Key Vault + secrets + access policies
│   ├── workload-identity.tf              # Managed Identity + Federated Credential
│   ├── variables.tf
│   ├── outputs.tf                        # RG, ACR, AKS, KV name, KV URI, MI client ID
│   └── environments/
│       └── dev.tfvars                    # 1 node, K8s version, cost tags
│
├── charts/
│   └── atlas-platform/
│       ├── Chart.yaml
│       ├── values.yaml                   # Includes volume mounts + KV config
│       └── templates/
│           ├── _helpers.tpl
│           ├── deployment.yaml           # CSI volume mount at /mnt/secrets
│           ├── service.yaml
│           ├── configmap.yaml
│           ├── secret-provider-class.yaml  # SecretProviderClass CRD
│           └── service-account.yaml       # Annotated with Workload Identity
│
├── scripts/
│   ├── infra.sh                          # Terraform init/plan/apply + export outputs
│   ├── build.sh                          # Vendor wheels + Docker build + Trivy + push ACR
│   ├── install-csi-driver.sh             # Helm install CSI driver + Azure provider
│   ├── deploy-app.sh                     # Helm upgrade app with KV values
│   ├── verify-secrets.sh                 # kubectl exec to verify mounted secrets
│   ├── rotate-secret.ps1                 # PowerShell: update KV secret + verify rotation
│   └── destroy.sh                        # Terraform destroy + verify
│
├── docs/
│   ├── architecture.md                   # Mermaid diagram source
│   ├── architecture-prompt.md            # Prompt for generating PNG diagram
│   └── screenshots-guide.md             # What screenshots to capture
│
├── Dockerfile                            # Multi-stage, vendor wheels, non-root
├── azure-pipelines.yml                   # Deploy (8 stages, Build ∥ InstallCSIDriver parallel)
├── azure-pipelines-destroy.yml           # Destroy (approval gate)
├── .pre-commit-config.yaml               # gitleaks + terraform_fmt + terraform_validate
├── .gitignore
└── README.md
```

## How to Run

### Prerequisites

- Azure subscription with Contributor access
- Azure DevOps project `Atlas-Platform` with `MI-ADO-API` service connection
- Terraform state backend: `atlastfstate2606` in `rg-atlas-tfstate`
- `atlas-platform-app` repo in ADO (multi-repo checkout)

### Deploy

```bash
# 1. Push code to ADO
git remote add ado https://dev.azure.com/manojmanojkumar2513/Atlas-Platform/_git/atlas-09-secrets-management
git push ado main

# 2. Set ADO repo permissions (Build Service → Contribute + Bypass)

# 3. Create environments: atlas-09-deploy (approval gate), atlas-09-destroy (approval)

# 4. Create variable group: atlas-09-vars
#    Variables: ARM_SUBSCRIPTION_ID, ARM_TENANT_ID, ARM_CLIENT_ID

# 5. Create pipeline → azure-pipelines.yml → Run
#    Stage 1: Bootstrap (tfstate storage)
#    Stage 2: Infrastructure (Terraform → AKS + ACR + Key Vault + Managed Identity)
#    Stage 3a: Build (Docker → Trivy → SBOM → ACR push)         ─┐
#    Stage 3b: InstallCSIDriver (Helm install CSI + Azure provider)─┤ PARALLEL
#    Stage 4: DeployApp (Helm → atlas-09 namespace + SecretProviderClass)
#    Stage 5: VerifySecrets (kubectl exec → read /mnt/secrets/*)
#    Stage 6: RotateSecret (PowerShell → update secret → verify new value in pod)
#    Stage 7: Verify (final checks)
```

### Manual Verification (after pipeline completes)

```bash
# Get AKS credentials
az aks get-credentials --resource-group rg-atlas-09-dev --name aks-atlas-09-dev

# Check CSI driver pods
kubectl get pods -n kube-system | grep secrets-store
# Should show: secrets-store-csi-driver + secrets-store-provider-azure

# Check SecretProviderClass
kubectl get secretproviderclass -n atlas-09

# Verify secrets are mounted
kubectl exec -n atlas-09 $(kubectl get pod -n atlas-09 -l app.kubernetes.io/name=atlas-platform -o jsonpath='{.items[0].metadata.name}') -- ls /mnt/secrets/
# Should show: db-connection-string  api-key  app-secret

# Read a mounted secret
kubectl exec -n atlas-09 $(kubectl get pod -n atlas-09 -l app.kubernetes.io/name=atlas-platform -o jsonpath='{.items[0].metadata.name}') -- cat /mnt/secrets/db-connection-string

# Check /secrets-status endpoint
kubectl exec -n atlas-09 $(kubectl get pod -n atlas-09 -l app.kubernetes.io/name=atlas-platform -o jsonpath='{.items[0].metadata.name}') -- python -c "
import urllib.request, json
r = urllib.request.urlopen('http://localhost:8000/secrets-status')
print(json.dumps(json.loads(r.read()), indent=2))"

# Demo: Secret Rotation
# 1. Note current value
kubectl exec -n atlas-09 <pod> -- cat /mnt/secrets/api-key
# 2. Update in Key Vault
az keyvault secret set --vault-name kv-atlas-09-dev --name api-key --value "rotated-$(date +%s)"
# 3. Wait 30-60 seconds
# 4. Check new value (no pod restart!)
kubectl exec -n atlas-09 <pod> -- cat /mnt/secrets/api-key
```

### Destroy

```bash
# Create pipeline → azure-pipelines-destroy.yml → Run
# Requires approval on atlas-09-destroy environment
# Verify: Azure Portal → Resource Groups → rg-atlas-09-dev gone
```

### State Lock Recovery

```bash
az storage blob lease break \
  --blob-name atlas-09.tfstate \
  --container-name tfstate \
  --account-name atlastfstate2606
```

## Key Concepts

### Workload Identity Federation — How It Works

| Step | What Happens | Component |
|------|-------------|-----------|
| 1 | Pod starts with annotated Service Account | Kubernetes |
| 2 | AKS OIDC issuer creates JWT token for the pod | AKS OIDC Issuer |
| 3 | CSI driver presents JWT to Azure AD | CSI Secrets Store Driver |
| 4 | Azure AD validates JWT against federated credential | Azure AD / Entra ID |
| 5 | Azure AD issues access token for the Managed Identity | Managed Identity |
| 6 | CSI driver uses access token to fetch secrets from Key Vault | Azure Key Vault |
| 7 | Secrets mounted as files at `/mnt/secrets/` | Pod volume |

> **Zero stored credentials:** No client secret, no certificate, no connection string stored in the cluster. The pod proves its identity via OIDC token exchange — the same pattern used by GitHub Actions OIDC and ADO service connections.

### CSI Secrets Store Driver Components

| Component | What It Does | Helm Chart |
|-----------|-------------|------------|
| secrets-store-csi-driver | DaemonSet that implements the CSI volume driver interface. Mounts secrets as files into pods. | `secrets-store-csi-driver` |
| csi-secrets-store-provider-azure | Provider plugin that knows how to fetch secrets from Azure Key Vault specifically. | `csi-secrets-store-provider-azure` |
| SecretProviderClass | CRD (`secrets-store.csi.x-k8s.io/v1`) that defines which secrets to fetch and from which Key Vault. | Deployed via app Helm chart |

### SecretProviderClass — The Bridge Between K8s and Key Vault

```yaml
apiVersion: secrets-store.csi.x-k8s.io/v1
kind: SecretProviderClass
metadata:
  name: atlas-platform-secrets
spec:
  provider: azure
  parameters:
    usePodIdentity: "false"              # Not using AAD Pod Identity (deprecated)
    useVMAssignedIdentity: "false"        # Not using VM-level identity
    clientID: <managed-identity-client-id>  # Workload Identity's client ID
    keyvaultName: <key-vault-name>
    tenantId: <tenant-id>
    objects: |
      array:
        - |
          objectName: db-connection-string
          objectType: secret
        - |
          objectName: api-key
          objectType: secret
        - |
          objectName: app-secret
          objectType: secret
```

## Infrastructure

| Component | Sizing | Why |
|-----------|--------|-----|
| AKS | 1× Standard_B2s (4GB RAM) | CSI driver is lightweight — DaemonSet + provider pod. Single node sufficient. |
| Key Vault | Standard SKU | No HSM needed. Standard supports software-protected keys + secrets. |
| ACR | Basic SKU | Image storage only. Basic = cheapest tier. |
| Managed Identity | User-Assigned | Required for Workload Identity Federation. No cost. |
| Federated Credential | 1 credential | Links MI to K8s Service Account. No cost. |
| OS Disk | 30GB | Minimum viable. No persistent data stored on node. |

## Pipeline Pattern — AzurePowerShell@5 (P9 Differentiator)

P9 introduces **AzurePowerShell@5** for Key Vault secret operations, mixed with AzureCLI@2 bash for everything else. This demonstrates cross-tool fluency — real teams use whatever tool fits the task.

| Project | Pipeline Pattern | Why Different |
|---------|-----------------|---------------|
| P1 | Inline Bash + PowerShell validation | Prove range — mixed tooling |
| P2 | Bash `.sh` files | Reusable across pipelines |
| P3 | PowerShell `.ps1` engine scripts | Windows/PS competency |
| P4 | YAML templates with parameters | ADO-native reusability |
| P5 | Reusable GitHub Actions workflows | GHA-native reusability |
| P6 | Inline AzureCLI bash | Simple stack, complex monitoring |
| P7 | External `.sh` scripts | Testable, readable, debuggable |
| P8 | External `.sh` + negative test stage | Policy testing as CI/CD gate |
| **P9** | **External scripts + AzurePowerShell@5** | **Cross-tool fluency — Bash + PowerShell in same pipeline** |

## DevSecOps — Baked In

| Practice | Implementation |
|----------|---------------|
| Secrets scanning | gitleaks pre-commit hook — secrets never reach Git |
| OIDC authentication | MI-ADO-API — zero stored credentials in pipeline |
| Image scanning | Trivy — zero CRITICAL CVEs reach ACR |
| SBOM generation | `trivy --format cyclonedx` — supply chain visibility |
| Non-root containers | `runAsNonRoot: true`, `runAsUser: 1000` |
| Read-only filesystem | `readOnlyRootFilesystem: true` |
| Secrets as volumes | Not env vars — no leak in describe/inspect/crash dumps |
| Workload Identity | Pod → OIDC → Azure AD → Key Vault. Zero stored credentials in cluster. |
| Key Vault access policy | Managed Identity gets `get` only. Pipeline SP gets `get/set/list/delete`. |

## FinOps — Baked In

| Practice | Implementation |
|----------|---------------|
| Cost tags | Every resource: project, environment, team, cost-center, created-by, managed-by, destroy-by |
| Right-sizing | 1× Standard_B2s (not D-series), Basic ACR, Standard KV, 30GB OS disk |
| Ephemeral infra | Created and destroyed same day — `destroy-by: end-of-day` tag |
| Key Vault tier | Standard (not Premium) — no HSM needed for learning/portfolio |
| Soft delete | 7 days (minimum) — fast cleanup after destroy |

## Cost

| Resource | Cost/Day |
|----------|----------|
| AKS control plane | Free |
| 1× Standard_B2s node | ~₹3.5 (~$0.04/hr × 8hr) |
| ACR Basic | ~₹14 (~$0.17/day) |
| Key Vault (Standard) | ~₹0.3 (per 10K operations) |
| Managed Identity | Free |
| VNet / NSG | Free |
| **Total** | **~₹40-50 per execution** |

## Evidence

<!-- POST-EXECUTION: Replace placeholders with actual screenshots -->

**Pipeline — all 8 stages passed (Build ∥ InstallCSIDriver in parallel):**

![Pipeline Stages](docs/pipeline-stages.png)

**Key Vault — secrets listed in Azure Portal:**

![Key Vault Secrets](docs/keyvault-secrets.png)

**CSI Driver — pods running in kube-system:**

![CSI Driver Pods](docs/csi-driver-pods.png)

**Secrets Mounted — kubectl exec showing /mnt/secrets/ contents:**

![Secret Mounted](docs/secret-mounted.png)

**Secret Rotation — before/after value change without pod restart:**

![Secret Rotation](docs/secret-rotation.png)

**Workload Identity — Managed Identity with federated credential in Azure Portal:**

![Workload Identity](docs/workload-identity.png)

## Versus Previous Projects

| Aspect | P1 | P2 | P3 | P4 | P5 | P6 | P7 | P8 | **P9** |
|--------|----|----|----|----|----|----|----|----|--------|
| Pipeline Pattern | Inline | .sh files | .ps1 | Templates | Workflows | Inline CLI | External .sh | .sh + tests | **Scripts + PS@5** |
| Secret Mgmt | None | None | None | None | OIDC only | None | None | None | **Key Vault + CSI** |
| Identity | OIDC | OIDC | OIDC | OIDC | OIDC | OIDC | OIDC | OIDC | **OIDC + Workload ID** |
| Rotation | No | No | No | No | No | No | No | No | **Yes — 30s poll** |
| New CRDs | — | — | — | — | — | ServiceMonitor | Application | ClusterPolicy | **SecretProviderClass** |

## Lessons Learned

### What is Workload Identity Federation?

Workload Identity Federation replaces the old pattern of storing a client secret or certificate in a Kubernetes Secret. Instead:

1. AKS runs an **OIDC issuer** that mints JWT tokens for pods based on their Service Account
2. A **Federated Identity Credential** in Azure AD says: "trust tokens from this AKS OIDC issuer for this specific Service Account"
3. When the pod needs to access Key Vault, the CSI driver presents the pod's JWT to Azure AD
4. Azure AD validates the token, confirms the federated credential match, and issues an Azure access token
5. The CSI driver uses that access token to fetch secrets from Key Vault

**Result:** No secret or credential is ever stored in the Kubernetes cluster. The pod proves who it is, and Azure gives it what it needs.

### CSI Secrets Store Driver vs External Secrets Operator

```
CSI Secrets Store Driver (this project):
  ✓ Official Kubernetes SIG project
  ✓ Mounts secrets as volumes — most secure
  ✓ Supports rotation via polling
  ✓ Azure-native provider available
  ✗ Secrets only available via volume mount (not K8s Secret object)
  ✗ Requires DaemonSet on every node

External Secrets Operator:
  ✓ Creates Kubernetes Secret objects from external stores
  ✓ Works with any workload expecting K8s Secrets
  ✓ Supports multiple providers (AWS, GCP, Azure, HashiCorp)
  ✗ Secrets end up as K8s Secrets (base64, not encrypted)
  ✗ Less secure — secrets stored in etcd
```

> **For this portfolio:** CSI driver is the right choice because it demonstrates the most secure pattern — secrets never touch etcd, never become Kubernetes Secrets, and are only readable as files inside the pod.

### Errors Encountered

| # | Stage | Error | Root Cause | Fix | Time Lost |
|---|-------|-------|------------|-----|-----------|
| 1 | InstallCSIDriver | `ServiceAccount "secrets-store-csi-driver" in namespace "kube-system" exists and cannot be imported into the current release: invalid ownership metadata; annotation validation error: key "meta.helm.sh/release-name" must equal "azure-kv-provider": current value is "csi-secrets-store"` | The Azure KV Provider Helm chart bundles the CSI driver as a subchart dependency. Since the CSI driver was already installed as a separate release (`csi-secrets-store`), the provider chart tried to create a ServiceAccount that already existed and was owned by a different Helm release. Helm enforces ownership — two releases cannot manage the same resource. | Added `--set "secrets-store-csi-driver.install=false"` to the Azure KV Provider Helm install command, telling it to skip installing its bundled CSI driver subchart since we already installed it separately. | ~10 min |
| 2 | Build | `trivy: command not found` (exit code 127) | Trivy is not pre-installed on the Azure DevOps `ubuntu-latest` hosted agent. The `build.sh` script assumed it was available in PATH. | Added Trivy installation step in `build.sh` before the scan: `curl -sfL https://raw.githubusercontent.com/aquasecurity/trivy/main/contrib/install.sh \| sh -s -- -b /usr/local/bin` | ~5 min |
| 3 | DeployApp | `resource Deployment/atlas-09/atlas-platform-atlas-platform not ready. status: InProgress, message: Available: 0/1` — Pod stuck in `ContainerCreating` | CSI Secrets Store volume mount failed. The Azure KV Provider could not authenticate to Key Vault because the CSI driver was not configured to request and forward projected Service Account tokens to the provider. Error: `failed to build auth config for mode None: failed to parse workload identity tokens, error: service account tokens not found` | Added `--set "tokenRequests[0].audience=api://AzureADTokenExchange"` to the CSI driver Helm install. This tells the driver to request a projected SA token with the correct audience (matching the Federated Identity Credential) and pass it to the Azure provider for OIDC authentication. | ~30 min |
| 4 | InstallCSIDriver | `server-side apply failed for object kube-system/azure-kv-provider-csi-secrets-store-provider-azure apps/v1, Kind=DaemonSet: .spec.template.metadata.labels.azure.workload.identity/use: expected string, got &value.valueUnstructured{Value:true}` | The `--set` flag passed the label value `true` as a boolean instead of a string. Kubernetes labels must be strings. The dot-separated label key `azure.workload.identity/use` also needed proper escaping. | Changed `--set` to `--set-string` for the pod label: `--set-string "linux.podLabels.azure\.workload\.identity/use=true"`. `--set-string` forces Helm to treat the value as a string `"true"` instead of boolean `true`. | ~10 min |
| 5 | DeployApp | `resource Deployment/atlas-09/atlas-platform-atlas-platform not ready. status: InProgress, message: Pending termination: 1` | Old pods from previous failed deployments were stuck in `Terminating` state, blocking the new rollout from proceeding within the 300s Helm timeout. | Force deleted all stuck pods: `kubectl delete pods -n atlas-09 --all --force --grace-period=0` and also deleted the stuck deployment: `kubectl delete deployment -n atlas-09 --all --force --grace-period=0`. Cleaned namespace before re-running pipeline. | ~10 min |
| 6 | Post-Deploy (Manual) | `/secrets-status` endpoint returned HTTP 404 | The `atlas-platform-app` application does not implement a `/secrets-status` endpoint. It was documented in the README as expected evidence but was never built into the app code. | Replaced the screenshot evidence with `kubectl exec -- ls /mnt/secrets/` output, which proves the same thing — all 3 secret files are mounted and accessible inside the pod. Updated README accordingly. | ~5 min |

**Total debugging time: ~70 minutes**

**Key Takeaway:** The hardest error was #3 — the CSI driver's `tokenRequests` configuration. The CSI Secrets Store Driver does not automatically forward Service Account tokens to providers. When using Workload Identity, the driver must be explicitly told to request a projected token with the correct audience (`api://AzureADTokenExchange`) so the Azure provider can perform OIDC token exchange with Azure AD. Without this, the provider receives no token and cannot authenticate to Key Vault, even though the pod itself has the correct Workload Identity labels and annotations. This is poorly documented and is a common pitfall when combining CSI Secrets Store Driver + Workload Identity on AKS.

## Interview Summary

### Primary Story — Secrets Management / Zero-Credential Architecture

> "I implement secrets management using Azure Key Vault with the CSI Secrets Store Driver and Workload Identity Federation. Pods authenticate to Key Vault via OIDC token exchange — zero stored credentials in the cluster. Secrets are mounted as volumes, not environment variables, so they never leak in kubectl describe, docker inspect, or crash dumps. I demonstrate secret rotation in the pipeline: update the secret in Key Vault, wait for the CSI driver to poll (30-second interval), and verify the pod reads the new value without restarting."

### Secondary Story — Cross-Tool Fluency

> "My pipeline uses AzurePowerShell@5 for Key Vault operations (Set-AzKeyVaultSecret, Get-AzKeyVaultSecret) mixed with AzureCLI@2 bash for infrastructure and Kubernetes. Real teams don't use one tool for everything — I demonstrate I can work with Bash, PowerShell, Terraform, Helm, and kubectl in the same pipeline without friction."

### Questions This Project Answers

- How do you manage secrets in Kubernetes without storing them in the cluster?
- What is Workload Identity Federation and how does it differ from Pod Identity?
- Why mount secrets as volumes instead of environment variables?
- How does the CSI Secrets Store Driver work? What are its components?
- What is a SecretProviderClass? How do you configure it?
- How does secret rotation work without pod restart?
- What is a Federated Identity Credential? What are subject, issuer, and audience?
- How do you secure Key Vault access — least privilege access policies?
- CSI Secrets Store Driver vs External Secrets Operator — when to use which?
- How do you verify secrets are properly mounted in a pod?
- What happens if Key Vault is unreachable? How does the pod behave?
- How does purge protection affect dev vs production Key Vault configuration?

## Screenshots Guide

| # | Filename | What to Capture | Where |
|---|----------|----------------|-------|
| 1 | `pipeline-stages.png` | ADO pipeline showing all 8 stages passed | ADO → Pipeline run |
| 2 | `keyvault-secrets.png` | Azure Portal → Key Vault → Secrets list | Azure Portal |
| 3 | `csi-driver-pods.png` | `kubectl get pods -n kube-system \| grep secrets-store` | Terminal |
| 4 | `secret-mounted.png` | `kubectl exec` → `ls /mnt/secrets/` | Terminal |
| 5 | `secret-rotation.png` | Before/after secret value change (no pod restart) | Pipeline logs or terminal |
| 6 | `workload-identity.png` | Azure Portal → Managed Identity → Federated credentials | Azure Portal |
| 7 | `app-secrets-status.png` | `/secrets-status` endpoint response | Terminal |

## Related Projects

| Project | Focus | Repo |
|---------|-------|------|
| P1 — IaC Foundation | Terraform + AKS from scratch | [atlas-01-iac-foundation](https://github.com/manoj-2606/atlas-01-iac-foundation) |
| P2 — Container Security | Docker + Trivy + SBOM | [atlas-02-container-security](https://github.com/manoj-2606/atlas-02-container-security) |
| P3 — Helm Deployment | Helm charts + AKS deployment | [atlas-03-helm-deployment](https://github.com/manoj-2606/atlas-03-helm-deployment) |
| P4 — Pipeline Mastery | YAML templates + multi-env CI/CD (ADO) | [atlas-04-pipeline-mastery-ado](https://github.com/manoj-2606/atlas-04-pipeline-mastery-ado) |
| P5 — GHA + OIDC | GitHub Actions + OIDC Federation | [atlas-05-gha-oidc](https://github.com/manoj-2606/atlas-05-gha-oidc) |
| P6 — Observability | Prometheus + Grafana + Kubecost + SLO | [atlas-06-observability-stack](https://github.com/manoj-2606/atlas-06-observability-stack) |
| P7 — GitOps ArgoCD | ArgoCD + Pull-based deployment | [atlas-07-ArgoCD-GitOps](https://github.com/manoj-2606/atlas-07-ArgoCD-GitOps) |
| P8 — Policy Kyverno | Kyverno + Admission control | [atlas-08-policy-kyverno](https://github.com/manoj-2606/atlas-08-policy-kyverno) |
| **P9 — Secrets Management** | **Key Vault + CSI + Workload Identity** | **This repo** |
| P10 — K8s Networking | Multi-service networking + NetworkPolicy + CoreDNS | *Coming next* |
| P11 — Capstone | Everything from P1-P10 integrated | *Planned* |

---

**Built by [Manoj Kumar R](https://github.com/manoj-2606) — Atlas Platform Portfolio**
**Target: Senior DevOps / Platform Engineer — Netherlands | Finland | Sweden | Ireland**