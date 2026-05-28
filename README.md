# gitops-config — ArgoCD source of truth

ArgoCD watches this repo and reconciles its contents onto AWS EKS. Every change
to what runs in the cluster is a reviewable, revertible git commit. The
companion application repo is [`myapp`](../myapp).

```
gitops-config/
├── charts/myapp/                 # Helm chart (the deployable unit)
│   ├── Chart.yaml · values.yaml  # CI patches only image.tag in values.yaml
│   └── templates/                # deployment, service, ingress, hpa,
│                                 #   servicemonitor, prometheusrule
├── argocd/
│   ├── project.yaml              # AppProject (source allowlist / RBAC)
│   ├── application.yaml          # Application: self-heal + retry + prune
│   └── image-updater.yaml        # OPTIONAL: ArgoCD watches ECR instead of CI
├── infra/                        # cluster bootstrap (run once)
│   ├── eksctl-cluster.yaml · bootstrap.sh · argocd-install.md
│   └── monitoring/               # kube-prometheus-stack values + Grafana dashboard
└── docs/runbook-rollback.md      # the < 2-minute recovery procedure
```

## Architecture

```
 push code ─▶ GitHub Actions ─▶ ECR (image sha-XXXX)
                    │ writes image.tag
                    ▼
              gitops-config ◀── ArgoCD (self-heal/retry/prune) ──▶ EKS (myapp ns)
                                                                      │ /metrics
                                                                      ▼
                                              Prometheus ─▶ Grafana
                                       (deploy status · restarts · CPU · errors)
```

## How the project claims are delivered

**1. Automated GitOps workflow.** CI builds/tests/pushes to ECR (SHA-tagged via
OIDC) and bumps `charts/myapp/values.yaml`. ArgoCD's `syncPolicy.automated`
renders the Helm chart and rolls it out — no human `kubectl`.

**2. Recovery < 2 minutes.** Readiness probes (5s) + `maxUnavailable: 0` keep a
bad image from ever serving traffic; ArgoCD `selfHeal` + retry backoff (5s→2m)
re-converges; rollback is `git revert`, `argocd app rollback`, or
`kubectl rollout undo` against cached ReplicaSets. See `docs/runbook-rollback.md`.

**3. Prometheus + Grafana validation.** A ServiceMonitor scrapes the app's
custom metrics; kube-state-metrics supplies deployment/restart data; the Grafana
dashboard shows replicas available-vs-desired, pod restarts, CPU, and error
trends on one screen, plus a "Rollout healthy" stat. A PrometheusRule alerts on
error rate, restart loops, and degraded deployments.

## Bring it up

```bash
helm lint charts/myapp && helm template charts/myapp   # validate the chart
cd infra && ./bootstrap.sh                              # cluster→ECR→ALB→ArgoCD→monitoring
```

Then fill in real values (account id, ECR URI, repo URLs) in
`charts/myapp/values.yaml` and `argocd/application.yaml`, and apply the app:

```bash
kubectl apply -f argocd/project.yaml
kubectl apply -f argocd/application.yaml
argocd app get myapp
```

## Failure → recovery demo
1. Point the readiness probe at `/boom` in `values.yaml` (or push a broken tag) and commit.
2. The rollout stalls — old pods keep serving; `MyAppHighErrorRate` fires.
3. `git revert HEAD && git push` → ArgoCD restores the good version in seconds.

## Notes
- `release: kube-prometheus-stack` label on the ServiceMonitor/PrometheusRule
  must match your kube-prometheus-stack release name.
- eksctl is used for speed; a Terraform module is a drop-in for `infra/`.
- Choose one tag-delivery method: the CI bump job **or** `argocd/image-updater.yaml`.
