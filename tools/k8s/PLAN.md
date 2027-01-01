# Kubernetes tool: plan

Goal and design: "R10 `k8s`" in the root `PLAN.md`. The contract, the decisions and the limits
are in [AGENTS.md](AGENTS.md).

## Status

| Open                                                                             | State  |
| -------------------------------------------------------------------------------- | ------ |
| A run on macOS, in a real terminal (mouse, shell in a pod, Ctrl-C while following) | active |
| A cluster with several nodes: drain with pods that move and one a budget holds    | active |
| A managed cluster with a login program (EKS, GKE or AKS)                          | active |

Next step: `toolbox k8s --list`, then `--list CONTEXT`, on a machine with a managed cluster, and
compare with `kubectl get deploy,sts,ds,pods,svc,ing -A` and `kubectl get nodes`.

## Verification

- `./check-frames.sh --quick k8s`, `./check-theme.sh`, `./check-keys.sh`, `./check-gate.sh`
- Live: `docker run -d --privileged --name tb-k8s-srv -p 127.0.0.1:16443:6443 rancher/k3s:v1.36.8-k3s1
  server --tls-san 127.0.0.1`, its `/etc/rancher/k3s/k3s.yaml` in a scratch `KUBECONFIG` (never `~/.kube/config`).
