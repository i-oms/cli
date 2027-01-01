## 5zi. The k8s tool (`tools/k8s/`)

Kubernetes through `kubectl` and nothing else. A sheet tool (CONTEXTS, WORKLOADS, PODS,
SERVICES, NODES, EVENTS, FORWARDS) on `lib/rows.sh`; no state of its own but the port forwards.

**Who is contacted, and when.** Opening the tool, `--list` and `--help` read the kubeconfig
(`kubectl config view` through a template that prints names, addresses and the kind of login; no
token, no key, no argument of a login program, never `--raw`). A cluster is asked when one of its
sheets is opened, by `--list CONTEXT`, `--check` and the verbs. Then kubectl may start the login
program of that context, as it always does.

**The cluster goes along with every call.** `kb` / `kb_live` / `kb_tty` are the only ways to
kubectl and add `--context` and `--namespace` themselves, so a switch made in another terminal
changes nothing here. `kb` adds `--request-timeout` and is run under `ut_tmo`; `kb_live` is for what
the user ends (`logs -f`, rollout status). `KUBECTL_KUBERC=false`: a kuberc file could change what
a shown command does. Enter on a context is for this tool only; `X` also asks, separately, to
change kubectl's own (`config use-context`, written by kubectl; no backup copy is made, since the
file holds logins; the way back is printed). `MSYS2_ARG_CONV_EXCL` keeps names as they are in Git
Bash; `MSYS_NO_PATHCONV` must stay unset, or `KUBECONFIG=/c/…` is not converted and kubectl
silently sees an empty configuration.

**Production** is the toolbox's own switch: `prod_ctx` gives `prod_set` (`lib/tui.sh`) the names
of the context and of its cluster instead of the host name, with the patterns of `settings.conf`,
`TOOLBOX_PROD_NAMES` and `*prod*`. Then the header is coral and every change wants the name of the
context typed (`--confirm CONTEXT`). `TOOLBOX_PROD=1` still wants the host name.

**Reading.** One `go-template` per kind, all in parallel: one object = one line, fields split by
`\037`, free text through `%q`, and a last line `END`. Without it the kind gets an `err` row
("cut short"). A kind that failed is an `err` row with a word for the list (`err_text`: not
allowed, no connection, no answer, login refused, not in this cluster) and a `?` in its tab; a
sheet that was not asked yet shows no number. `AWK_ROWS` takes only the line letter that belongs
to the kind, so no text in an event can pass as another object. Pod status follows what
`kubectl get pods` prints. The screen shows 2000 rows per kind and 500 events, `--list` all.

**Changing** (`pick_row` → question → `fresh` → `run_shown`): names must be Kubernetes names
(`name_ok`, so never an option); after the question the object is read again and must have the
uid of the list. A uid exists once in all clusters, so this also proves the cluster. Scaling adds
`--current-replicas`.

- Delete wants the name and shows first: a namespace: the number of objects of every kind that
  can be listed (kinds that may not be read are named); a workload: its pods and what happens to
  volume claims; a pod: its owner, emptyDir volumes; a service: the ingresses that use it.
  `default` and `kube-*` are refused. `--wait=false`.
- Drain wants the node's name, lists its pods, and asks `--delete-emptydir-data` and `--force`
  on their own, only when they are needed and before anything changes; a no ends it. `--yes` does
  not cover them, so such a node is drained in a terminal only.

**Secrets.** Secret objects are not listed (only counted for a namespace). `AWK_DESC` hides every
value written out under `Environment:` and the argument after a flag that looks like a secret;
`act_mask` goes over every line, events and errors included. Logs are shown as they are.

**Port forwards** listen on 127.0.0.1 only and outlive the tool. One file per local port in
`$TMPDIR/cli-toolbox-k8s-UID` (mode 0700, owned by the user, no link): pid, target, context, and
the start time and command line of the process. Only a process that still matches both is ever
stopped (k3s as `kubectl` shows the bare word `kubectl`, hence the start time). Starting one again
uses the context of its record and that context's production rule.

**`--check`** reads nodes, workloads and pods of `K8S_CONTEXT` (else the current context) in
`K8S_NAMESPACE` (else all). Critical: broken; warning: not ready, rolling out, cordoned, pods
that start or end for over five minutes; unknown: whatever could not be read.

**Checked live** against k3s v1.36.8 (one node) with kubectl v1.36.1 on Windows, and with bash
3.2 and busybox awk in a container: every sheet, list, JSON, check, every verb, the screen (logs
with follow and previous run, shell, describe, forward, restart, scale, delete, cordon, drain), a
login limited to pods in one namespace, a dead server, a broken kubeconfig, a replaced object.
With a stand-in for kubectl: answers cut short, a call that hangs.

**Limits.** Not run: macOS, several nodes (moving pods, a PodDisruptionBudget that blocks a
drain), a load balancer with an address, ingresses with one, a cloud login program. Helm, custom
resources, jobs, config maps, metrics and editing YAML are not part of the tool. A forward ends
with its pod, as kubectl's does; it is then shown as ended.
