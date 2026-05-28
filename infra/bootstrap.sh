#!/usr/bin/env bash
# Provision the whole platform from scratch. Run once.
# Requires: awscli (configured), eksctl, kubectl, helm.
set -euo pipefail

REGION="us-east-1"
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
ECR_URI="${ACCOUNT_ID}.dkr.ecr.${REGION}.amazonaws.com/myapp"

echo "==> 1/6  Creating EKS cluster (10-15 min)"
eksctl create cluster -f eksctl-cluster.yaml

echo "==> 2/6  Creating ECR repository"
aws ecr describe-repositories --repository-names myapp --region "$REGION" >/dev/null 2>&1 \
  || aws ecr create-repository --repository-name myapp \
       --image-scanning-configuration scanOnPush=true --region "$REGION"
echo "    ECR: ${ECR_URI}"

echo "==> 3/6  Installing AWS Load Balancer Controller (for ALB Ingress)"
helm repo add eks https://aws.github.io/eks-charts >/dev/null
helm repo update >/dev/null
# NOTE: create the IRSA service account first per AWS docs, then:
helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  -n kube-system \
  --set clusterName=gitops-platform \
  --set serviceAccount.create=false \
  --set serviceAccount.name=aws-load-balancer-controller

echo "==> 4/6  Installing ArgoCD"
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n argocd \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl -n argocd rollout status deploy/argocd-server --timeout=300s

echo "==> 5/6  Installing kube-prometheus-stack (Prometheus + Grafana + Operator)"
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null
helm repo update >/dev/null
kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -
helm upgrade --install kube-prometheus-stack prometheus-community/kube-prometheus-stack \
  -n monitoring \
  -f monitoring/kube-prometheus-values.yaml

echo "==> 6/6  Registering the ArgoCD Application (App-of-Apps entry point)"
kubectl apply -f ../argocd/project.yaml
kubectl apply -f ../argocd/application.yaml

cat <<EOF

================ DONE ================
ECR repo URI : ${ECR_URI}
ArgoCD admin password:
  kubectl -n argocd get secret argocd-initial-admin-secret \\
    -o jsonpath='{.data.password}' | base64 -d; echo
Port-forward ArgoCD UI : kubectl -n argocd port-forward svc/argocd-server 8080:443
Port-forward Grafana   : kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80
  Grafana login: admin / (see values file or the grafana secret)

NEXT:
  1. Put repo URIs/account IDs into gitops/charts/myapp/values.yaml and the
     ArgoCD Application manifest.
  2. Configure GitHub Actions OIDC role + GITOPS_TOKEN secret.
  3. Push to the app repo -> watch ArgoCD sync the new image automatically.
======================================
EOF
