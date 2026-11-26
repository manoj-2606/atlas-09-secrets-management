# Atlas-09: Screenshots Guide

Capture these screenshots after a successful pipeline run for the README and portfolio.

| # | Filename | What to Capture | Where / Command |
|---|----------|----------------|-----------------|
| 1 | `pipeline-stages.png` | ADO pipeline showing all 9 stages passed (Build ∥ InstallCSIDriver parallel) | Azure DevOps → Pipelines → Run detail |
| 2 | `keyvault-secrets.png` | Azure Portal showing Key Vault with 3 secrets listed (db-connection-string, api-key, app-secret) | Azure Portal → Key Vault → Secrets blade |
| 3 | `csi-driver-pods.png` | CSI driver pods running in kube-system | `kubectl get pods -n kube-system \| grep secrets-store` |
| 4 | `secret-mounted.png` | kubectl exec into pod showing mounted secret file content | `kubectl exec -n atlas-09 <pod> -- cat /mnt/secrets/db-connection-string` |
| 5 | `secret-rotation.png` | Before/after of secret value change without pod restart — pipeline logs showing old value → rotation → new value read from pod | ADO pipeline → RotateSecret stage logs |
| 6 | `workload-identity.png` | Azure Portal showing Managed Identity with Federated Credential configured (issuer, subject, audience) | Azure Portal → Managed Identity → Federated credentials |
| 7 | `app-secrets-status.png` | /secrets-status endpoint response showing mounted secret key names (NOT values) | `kubectl exec -n atlas-09 <pod> -- python -c "import urllib.request, json; r = urllib.request.urlopen('http://localhost:8000/secrets-status'); print(json.loads(r.read()))"` |

## Tips

- Take screenshots BEFORE running destroy pipeline
- Use browser zoom at 100% for Portal screenshots
- Terminal screenshots: use dark theme, increase font size for readability
- For pipeline stages: expand the parallel stages view to show Build ∥ InstallCSIDriver clearly
- For secret-rotation: capture the RotateSecret stage log that shows PowerShell + Bash steps