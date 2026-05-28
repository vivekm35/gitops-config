# ArgoCD — install & access notes

Installed by `bootstrap.sh`, but for reference:

```bash
kubectl create namespace argocd
kubectl apply -n argocd \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl -n argocd rollout status deploy/argocd-server --timeout=300s
```

## Access the UI / CLI

```bash
# Admin password (initial)
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d; echo

# UI
kubectl -n argocd port-forward svc/argocd-server 8080:443
# -> https://localhost:8080  (user: admin)

# CLI login
argocd login localhost:8080 --username admin --password <pw> --insecure
```

## Register the repo (if private)

```bash
argocd repo add https://github.com/your-org/gitops-config.git \
  --username <user> --password <PAT>
```

## Apply the app

```bash
kubectl apply -f ../gitops/argocd/project.yaml
kubectl apply -f ../gitops/argocd/application.yaml
argocd app get myapp
argocd app sync myapp        # first sync; subsequent ones are automatic
```

## Useful drift / health commands

```bash
argocd app get myapp                 # health + sync status
argocd app diff myapp                # live vs git
argocd app history myapp             # for rollback
```
