# ImageGate: a secure container image supply chain on Kubernetes

ImageGate makes sure that a container only runs in the cluster if its image:

1. comes from the private registry (`harbor.imagegate.local/prod/`),
2. has no **Critical** vulnerabilities,
3. is **signed** by the team's cosign key (the signature is checked against the digest, not the tag),
4. runs as a **non-root** user, is not privileged, and does not use `:latest`.

Any other image is refused automatically, at more than one layer.

I built this to learn software supply-chain security hands-on: a real cluster, a real private registry, real attacks, and controls that hold even when one of them fails.

---

## Architecture

```mermaid
flowchart LR
    A[GitHub<br/>push to main] --> B[Self-hosted runner<br/>build · Trivy · push · sign]
    B --> C[Harbor<br/>private registry<br/>scan on push · blocks Critical<br/>requires cosign]
    C --> D[Kyverno<br/>registry · signature · non-root]
    D --> E[k3s pods<br/>pinned by sha256 digest]
    D -. refuses .-> X[Public, unsigned,<br/>vulnerable or root image]
```

Everything runs on one Azure VM (Ubuntu 24.04, k3s). Prometheus and Grafana monitor Kyverno and Harbor.

| Layer | Tool | What it enforces |
|---|---|---|
| Build | GitHub Actions + Trivy CLI | The pipeline fails on any Critical CVE before anything is pushed |
| Registry | Harbor (private project `prod`) | Scan on push, SBOM, blocks pulls of Critical images, requires a cosign signature |
| Signature | cosign | Signs the image **digest** (SHA-256); the public key lives in [`policies/cosign.pub`](policies/cosign.pub) |
| Admission | Kyverno 1.20 (CEL policies) | Allowed registry, signature check with `mutateDigest`, non-root runtime |
| Monitoring | kube-prometheus-stack | Kyverno dashboard in Grafana (policy results and failure rate) |

## Stack

| Component | Version / details |
|---|---|
| Cloud | Azure, `Standard_B4as_v2` (4 vCPU, 16 GB), Spain Central |
| OS | Ubuntu 24.04 LTS |
| Kubernetes | k3s v1.37, Helm v3.22 |
| Registry | Harbor (Helm chart), TLS from a private CA |
| Scanner | Trivy 0.77 (CLI in CI, plus Harbor's built-in scanner) |
| Signing | cosign v3.1 |
| Admission control | Kyverno 1.20 (`ValidatingPolicy`, `ImageValidatingPolicy`) |
| CI | GitHub Actions, self-hosted runner on the VM |
| Monitoring | Prometheus + Grafana |

## Repository layout

```
.
├── .github/workflows/
│   └── build-scan-sign.yml   # CI: build → Trivy → push → wait for Harbor scan → cosign sign → verify
├── apps/
│   ├── good/                 # Alpine-based, non-root nginx (0 vulnerabilities)
│   └── bad/                  # nginx:1.16 from 2019 (362 vulnerabilities, demo only)
├── demo/
│   ├── 0-app-good.yaml       # legitimate deployment, accepted
│   ├── 1-attack-dockerhub.yaml
│   ├── 2-attack-unsigned.yaml
│   ├── 3-attack-vulnerable.yaml
│   ├── 4-attack-root.yaml
│   └── run-demo.sh           # runs the 4 attacks + the legitimate deployment
├── docs/screenshots/
├── infra/
│   ├── azure-create.ps1      # creates the resource group, VM and NSG
│   ├── start.ps1 / stop.ps1  # start the VM and update the NSG with your IP / deallocate
│   ├── vm-setup.sh           # hardening (UFW), k3s, Helm
│   ├── harbor-values.yaml
│   ├── registries.yaml       # k3s trust for the private registry
│   ├── coredns-custom.yaml   # in-cluster DNS for harbor.imagegate.local
│   └── monitoring-values.yaml
└── policies/
    ├── 1-restrict-registry.yaml
    ├── 2-verify-signature.yaml
    ├── 3-secure-runtime.yaml
    └── cosign.pub
```

## Security design

**Infrastructure**
- The Azure NSG only allows SSH (22), and only from the operator's current IP. `start.ps1` updates that rule each time the VM starts.
- SSH accepts keys only (ed25519); password login is disabled, as `sshd -T` confirms.
- UFW denies inbound traffic by default and only allows OpenSSH plus the k3s pod and service CIDRs.
- Harbor and Grafana are never exposed to the internet. They are reached through an SSH tunnel.

**PKI**
- The private CA "ImageGate Lab CA" (RSA 4096) signs the Harbor certificate (hostname in the SAN, `CA:FALSE`, `serverAuth`).
- That CA is trusted by the system store, Docker, k3s (`registries.yaml`) and Kyverno.

**Least privilege**
- There are two Harbor robot accounts. `k3s-pull` can only pull. `ci-push` can pull and push, but **cannot delete**.
- The CI runner runs as a dedicated unprivileged user, `gh-runner`.
- The workflow triggers only on `push` to `main` and `workflow_dispatch`, **never on `pull_request`**, so outside contributors cannot run code on the VM.
- Only GitHub-created actions are allowed, and `GITHUB_TOKEN` is read-only.

**Admission policies (Kyverno, CEL)**

| Policy | Rule | Attack blocked |
|---|---|---|
| `restrict-registry` | Images must start with `harbor.imagegate.local/prod/` | Public or typosquatted images |
| `verify-image-signature` | Must be signed with the team's cosign key; the image is rewritten to its digest (`mutateDigest`); `failurePolicy: Fail` | Malicious image pushed with stolen credentials, tag swapping (TOCTOU) |
| `secure-runtime` | `runAsNonRoot: true`, no privileged containers, no `:latest` | Privilege escalation after compromise |

**Defense in depth.** Harbor and Kyverno check different things. Harbor is not consulted for an image already cached on the node, or for an image from another registry; Kyverno still blocks both. With Harbor's cosign rule switched off on purpose, Kyverno alone still refused the unsigned image.

## CI pipeline

[`.github/workflows/build-scan-sign.yml`](.github/workflows/build-scan-sign.yml), on every push to `main` that touches `apps/good/**`:

1. Build `harbor.imagegate.local/prod/app-good:ci-<run_number>`
2. `trivy image --exit-code 1 --severity CRITICAL`: the job fails on any Critical CVE
3. `docker login` as the `ci-push` robot, with `--password-stdin`
4. Push the image and record its digest
5. Poll the Harbor API until the scan finishes. Harbor refuses to attach a signature (HTTP 412) while the scan is still pending.
6. `cosign sign --key env://COSIGN_KEY <image>@sha256:...`
7. `cosign verify` with `policies/cosign.pub`
8. `docker logout`, which runs even if an earlier step failed

Required repository secrets: `HARBOR_USERNAME`, `HARBOR_PASSWORD`, `COSIGN_KEY`, `COSIGN_PASSWORD`.

## Demo

```bash
./demo/run-demo.sh
```

| # | Scenario | Result | Control that fires |
|---|---|---|---|
| 1 | Public Docker Hub image | Refused | Kyverno `restrict-registry` |
| 2 | Unsigned image from the registry | Refused | Harbor refuses to serve it; Kyverno `verify-image-signature` fails closed |
| 3 | Vulnerable image (`app-bad`, 362 CVEs) | Refused | Harbor never serves it (unsigned and above the Critical threshold) |
| 4 | Signed, clean image running as root | Refused | Kyverno `secure-runtime` |
| – | Legitimate `app-good` | **Accepted** | All checks pass; the pod runs `@sha256:...` |

![Demo output](docs/screenshots/01-demo-attaques.png)

## Reproducing the setup (outline)

> Prerequisites: Azure CLI, an Azure subscription, an SSH key pair.

1. **VM**: `infra/azure-create.ps1`, then `infra/start.ps1`. When you are done, run `infra/stop.ps1` to deallocate the VM and stop billing.
2. **Base system**: run `infra/vm-setup.sh` on the VM (updates, UFW, k3s, Helm).
3. **PKI**: create the CA and the Harbor certificate, then trust the CA in the system store, Docker, k3s and Kyverno.
4. **Harbor**: `helm install` with `infra/harbor-values.yaml`. Create the private project `prod` (scan on push, block Critical, require cosign) and the two robot accounts.
5. **cosign**: `cosign generate-key-pair`. Keep `cosign.key` off the repository.
6. **Kyverno**: install the chart, apply `infra/coredns-custom.yaml`, then `kubectl apply -f policies/`.
7. **Monitoring**: install `kube-prometheus-stack` with `infra/monitoring-values.yaml`.
8. **CI**: register a self-hosted runner (label `imagegate`) as a dedicated user, and add the four secrets.

Private keys (`cosign.key`, `ca.key`, `harbor.key`) and admin passwords stay on the VM with `chmod 600`. `.gitignore` excludes them.

## Limitations and next steps

| Limitation | Next step |
|---|---|
| The threshold is *Critical*, so *High* CVEs still pass | Lower the threshold, or add an allow-list with expiry dates |
| A signature proves where an image came from, not that its code is safe: malicious code merged into `main` gets signed too | Require reviews on `main`; use ephemeral runners |
| The signing key is stored as a GitHub secret | Keyless signing (Sigstore + OIDC) |
| Only the image is signed | Signed attestations (SBOM, scan report), verified by Kyverno |
| Kubernetes secrets are base64-encoded, not encrypted | External secrets manager (Vault), encryption at rest |
| Single node | HA cluster, GitOps (Argo CD / Flux) |

## Screenshots

See [`docs/screenshots/`](docs/screenshots/) for Harbor scans, the signed artifact, Grafana dashboards, pods and the Azure VM.

## Author

**Zakaria Sibousse**, cybersecurity and cloud infrastructure
GitHub [@zakaria-sib](https://github.com/zakaria-sib) · Instagram / TikTok [@sibousse_zakaria](https://www.instagram.com/sibousse_zakaria)
