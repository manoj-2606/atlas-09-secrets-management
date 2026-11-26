# Architecture Diagram Generation Prompt

Use this prompt with draw.io, Excalidraw, or any diagram tool to generate the Atlas-09 architecture PNG.

---

## Prompt

Create a professional architecture diagram titled **"Atlas-09: Secrets Management — Architecture"** with the following specifications:

### Components (left to right, top to bottom):

**Top Row — CI/CD & Registry:**
- **Azure DevOps** (purple/lavender box): "9-stage pipeline" subtitle
- **Terraform** (neutral/beige box): "atlas-infra-base" subtitle, arrow labeled "provision" from ADO
- **Azure ACR** (orange/coral box): "Trivy-scanned image" subtitle, arrow labeled "push image" from ADO

**Middle Section — AKS Cluster (large blue rounded rectangle):**
- **Kubernetes API Server** (dark box at top of cluster)
- Arrow labeled "intercept" going down to CSI Driver area

**CSI Driver Section (green-tinted area inside AKS):**
- **CSI Secrets Store Driver** (teal box): "kube-system namespace"
- **Azure KV Provider** (teal box): connected to CSI Driver
- Arrow from Azure KV Provider to Key Vault labeled "fetch secrets (poll 30s)"

**Pod Section (inside AKS):**
- **Pod** containing:
  - **atlas-platform-app** container
  - **/mnt/secrets** volume mount (green)
- **Service Account** (annotated with Workload Identity client ID)
- Arrow from CSI Driver to Pod volume labeled "mount as files"

**Right Side — Azure Identity Chain:**
- **Azure AD** (blue box): Arrow from Service Account labeled "OIDC token"
- **Managed Identity** (blue box): Arrow from Azure AD labeled "federated credential validation"
- **Federated Credential** connecting MI to Service Account

**Bottom — Key Vault (blue box):**
- **Azure Key Vault** containing: db-connection-string, api-key, app-secret
- Arrow from Managed Identity labeled "access policy: get secrets"
- Arrow from Key Vault to CSI Driver labeled "secrets data"

### Color Coding:
- **Azure resources**: Blue (#4a90d9) — Key Vault, Managed Identity, Azure AD
- **Kubernetes resources**: Green (#7ed321) — Pod, Service Account, Namespace
- **Security/auth flow**: Orange arrows (#f5a623) — OIDC token exchange path
- **Data flow**: Green arrows — secret data from KV to pod
- **CI/CD**: Purple (#9b59b6) — Azure DevOps
- **Infrastructure**: Neutral/beige — Terraform

### Key/Legend (bottom):
- "Volumes over env vars — secrets mounted as files, not exposed in kubectl describe"
- "CSI Driver rotation: 30s poll interval — pod picks up new secrets without restart"
- "Zero stored credentials — Workload Identity Federation (OIDC)"

### Style:
- Clean, professional, minimal — similar to Azure architecture center diagrams
- Rounded rectangles for all components
- Clear directional arrows with labels
- White or light background
- Font: Segoe UI or similar sans-serif