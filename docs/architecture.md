# Atlas-09: Secrets Management — Architecture Diagram

## Mermaid Diagram Source

Render at [mermaid.live](https://mermaid.live) or paste into GitHub README for auto-rendering.

```mermaid
flowchart TB
    subgraph ADO["Azure DevOps"]
        Pipeline["9-Stage Pipeline"]
    end

    subgraph TF["Terraform (atlas-infra-base)"]
        Provision["provision"]
    end

    subgraph ACR["Azure ACR"]
        Image["Trivy-scanned image"]
    end

    subgraph AAD["Azure AD"]
        OIDC["OIDC Token Exchange"]
    end

    subgraph MI["Managed Identity"]
        FedCred["Federated Credential"]
    end

    subgraph KV["Azure Key Vault"]
        S1["db-connection-string"]
        S2["api-key"]
        S3["app-secret"]
    end

    subgraph AKS["AKS Cluster"]
        subgraph NS["atlas-09 namespace"]
            SA["Service Account\n(azure.workload.identity/client-id)"]
            SPC["SecretProviderClass\n(CSI config)"]
            subgraph Pod["Pod"]
                App["atlas-platform-app"]
                Vol["/mnt/secrets\n(CSI volume mount)"]
            end
        end
        subgraph KS["kube-system"]
            CSI["CSI Secrets Store Driver\n(rotation: 30s poll)"]
            AzProv["Azure KV Provider"]
        end
    end

    Pipeline --> |provision| TF
    Pipeline --> |push image| ACR
    TF --> AKS
    TF --> KV
    TF --> MI

    Pod --> SA
    SA --> |"OIDC token"| AAD
    AAD --> |"validate federation"| FedCred
    FedCred --> MI
    MI --> |"access policy: get"| KV

    CSI --> |"poll every 30s"| AzProv
    AzProv --> |"fetch secrets"| KV
    CSI --> |"mount as files"| Vol
    SPC --> |"configure"| CSI
    App --> |"read files"| Vol
    ACR --> |"pull image"| Pod

    style KV fill:#4a90d9,color:#fff
    style MI fill:#4a90d9,color:#fff
    style AAD fill:#4a90d9,color:#fff
    style ACR fill:#f5a623,color:#000
    style Pod fill:#7ed321,color:#000
    style CSI fill:#50e3c2,color:#000
```

## Flow Summary

1. **Pod starts** → uses annotated Service Account
2. **AKS issues OIDC token** → Service Account has Workload Identity annotation
3. **Azure AD validates** → checks Federated Credential (issuer + subject + audience)
4. **Managed Identity activated** → linked via federation, no stored credential
5. **Key Vault access** → Managed Identity has access policy (GET secrets)
6. **CSI Driver mounts** → secrets appear as files at /mnt/secrets/
7. **Rotation** → CSI polls every 30s, updates files in-place without pod restart