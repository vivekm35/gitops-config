# Runbook — Release Recovery (target: < 2 minutes)

Recovery is fast because failure is **detected** quickly and **reverted**
automatically. The clock starts when bad pods appear and stops when healthy
pods serve 100% of traffic again.

## Why it's fast (the mechanism)

| Stage | What happens | Typical time |
|-------|--------------|--------------|
| Detect | Readiness probe fails (`periodSeconds: 5`, `failureThreshold: 2`) → pod removed from Service endpoints; `RollingUpdate` with `maxUnavailable: 0` means the old ReplicaSet keeps serving | 10–20 s |
| Decide | ArgoCD marks the app `Degraded` (health checks) and/or `MyAppHighErrorRate` alert fires | 15–60 s |
| Revert | One of the three paths below restores the last-known-good ReplicaSet (already cached on nodes, so no image pull) | 20–40 s |

Because `maxUnavailable: 0`, a broken image that never passes readiness
**never receives traffic at all** — the rollout simply stalls on the new pods
while the old ones keep running. That alone prevents most user-visible outages.

## Path A — GitOps revert (preferred, fully auditable)

```bash
# In the gitops-config repo
git revert HEAD --no-edit
git push
```

ArgoCD detects the new commit and syncs the previous image tag. With
`automated.selfHeal: true` and the retry backoff (5s → 2m), reconvergence
starts within seconds.

## Path B — ArgoCD rollback (fastest button-press)

```bash
argocd app history myapp                 # list synced revisions
argocd app rollback myapp <REVISION_ID>  # redeploy a known-good revision
```

> Note: with self-heal on, disable auto-sync briefly or immediately follow
> with Path A so git and cluster don't fight: `argocd app set myapp --sync-policy none`,
> roll back, fix git, then re-enable.

## Path C — Kubernetes-native (break-glass, cluster only)

```bash
kubectl -n myapp rollout undo deployment/myapp
kubectl -n myapp rollout status deployment/myapp --timeout=120s
```

`revisionHistoryLimit: 10` on the Deployment keeps prior ReplicaSets available
for instant undo. This bypasses git, so reconcile git afterward (self-heal
will otherwise re-apply the bad version).

## Verify recovery

```bash
kubectl -n myapp get deploy myapp           # AVAILABLE == DESIRED
kubectl -n myapp get pods -l app.kubernetes.io/name=myapp
```

Grafana → *myapp – Deployment & Release Health*: "Rollout healthy" stat green,
error-rate panel back to baseline, "Serving version" shows the good tag.

## Simulating a failure (for the demo / metrics in the resume)

1. Push a commit that points `image.tag` at a deliberately broken build, or
   set the readiness path to `/boom` in values.yaml and sync.
2. Watch the rollout stall (old pods still serving) and the alert fire.
3. Trigger Path A; measure git-revert → all pods healthy. This is the
   sub-2-minute number.
