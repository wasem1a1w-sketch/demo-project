# Kubernetes (kind + Kustomize)

This directory runs the whole stack on a local Kubernetes cluster so the
production-shaped pieces are visible: separate Deployments for web, WebSockets,
queue and Kafka workers, a StatefulSet each for MySQL and Kafka, an Ingress,
migration Job, PVCs, Secrets and resource limits.

> The Compose setup is still the fastest way to hack on the app. Kubernetes is
> here to learn the orchestration layer, not to replace `make dev`.

## What runs

| Workload | Kind | Replicas | Process |
|---|---|---|---|
| `app` | Deployment | 1 | FrankenPHP + Caddy (`:8080`) |
| `reverb` | Deployment | 1 | `php artisan reverb:start` (`:8081`) |
| `queue-worker` | Deployment | 1 | `php artisan queue:work` (database queue) |
| `worker-activity-logs` | Deployment | 1 | `php artisan kafka:consume activity-logs` |
| `worker-order-notifications` | Deployment | 1 | `php artisan kafka:consume order-notifications` |
| `worker-order-analytics` | Deployment | 1 | `php artisan kafka:consume order-analytics` |
| `worker-payments` | Deployment | 1 | `php artisan kafka:consume payments` |
| `dispatcher` | Deployment | 1 | `php artisan kafka:dispatch-loop` |
| `scheduler` | Deployment | 1 | `php artisan schedule:work` |
| `migrate` | Job | 1 | `php artisan migrate --force` |
| `mysql` | StatefulSet | 1 | MySQL 8 (`:3306`) |
| `kafka` | StatefulSet | 1 | Kafka 3.9 KRaft (`:29092`) |
| `kafka-ui` | Deployment | 1 | Kafka UI (`:8080`) |

Two PVCs hold `/app/storage` and `/app/public/uploads`; MySQL and Kafka each use
a `volumeClaimTemplates` PVC.

## Prerequisites

- Docker with your user in the `docker` group:

  ```bash
  sudo usermod -aG docker "$USER"   # then log out/in
  docker ps
  ```

- `curl` and `openssl` (the script installs `kubectl` and `kind` into
  `~/.local/bin` if they are missing).
- Roughly 4 CPUs and 8 GB RAM free. The first run builds the image and pulls
  MySQL, Kafka, ingress-nginx and Kafka UI.

## Quick start

```bash
make k8s-up
```

`scripts/k8s/up.sh`:

1. creates a `kind` cluster named `myproject`, mapping host `8088 → 80` and
   `8443 → 443`;
2. installs `ingress-nginx` (kind flavour);
3. generates `k8s/overlays/local/secrets.env` with random values if missing;
4. `docker build`s the app image and loads it into the kind node;
5. applies the `local` Kustomize overlay;
6. waits for MySQL and runs the migration Job;
7. restarts the database consumers so they start after migrations;
8. waits for every Deployment and runs a smoke test.

Open **http://myproject.127.0.0.1.nip.io:8088** (nip.io resolves that host to
`127.0.0.1`). Kafka UI:

```bash
kubectl -n myproject port-forward svc/kafka-ui 8082:8080
# http://localhost:8082
```

Seed the demo data once:

```bash
make k8s-seed          # php artisan db:seed --force
# test@test.com / password
```

The default admin (`admin@admin.com`) is only created when
`SEED_DEFAULT_ADMIN=true`. Set it in `k8s/base/configmap.yaml` (or a local
patch), restart the app pod, and run `make k8s-seed` if you want it.

## Architecture

```
Browser
  │  http://myproject.127.0.0.1.nip.io:8088
  ▼
ingress-nginx (kind node, host ports 8088/8443)
  ├─ /      ──▶ Service app     ──▶ Deployment app (FrankenPHP)
  └─ /app   ──▶ Service reverb  ──▶ Deployment reverb (WebSocket upgrade)

Deployment queue-worker ──▶ MySQL jobs table (ShouldBroadcast events)
Deployment scheduler    ──▶ pulse:check, exceptions:prune
Deployment dispatcher   ──▶ outbox_messages ──▶ Kafka
Deployment worker-*     ──▶ Kafka topics ──▶ DB / mail / broadcasts
StatefulSet mysql       ◀── app, queue, workers, dispatcher, scheduler, migrate
StatefulSet kafka       ◀── dispatcher, consumers, kafka-ui
```

Service discovery is plain Kubernetes DNS: `mysql:3306`, `kafka:29092`,
`reverb:8081`. Kafka advertises `PLAINTEXT://kafka:29092` so both producers and
consumers resolve the same address from inside the cluster.

## Configuration

- **`k8s/base/configmap.yaml`** — non-secret environment. It overrides the
  `.env` baked into the image (Laravel's Dotenv is immutable, so real env wins).
- **`k8s/overlays/local/secrets.env`** — gitignored; rendered into the
  `app-secrets` Secret by Kustomize's `secretGenerator`. `up.sh` fills
  `APP_KEY`, `DB_PASSWORD`, `DB_ROOT_PASSWORD` and `REVERB_APP_SECRET` on first
  run and never rotates them on re-runs.
- **`APP_KEY` is required.** `docker-start.sh` is not used here, so nothing
  generates a key at boot.
- **`KAFKA_MANAGED_WORKERS=false`** — the scheduler must not spawn a second
  consumer fleet; each worker is its own Deployment.
- **Local overlay** patches `APP_ENV`, `APP_DEBUG`, `APP_URL` and the Ingress
  host. The base values are production-shaped.
- **Vite/Reverb:** built assets connect to the page's own origin and `/app`,
  so no per-environment frontend rebuild is needed. In dev (`npm run dev`) the
  store still uses `VITE_REVERB_PORT` and talks to Reverb directly.
- **Config changes need a rollout.** Env vars are read when a pod starts;
  `kubectl apply -k ...` alone does not restart running pods. Use
  `kubectl -n myproject rollout restart deploy/app deploy/queue-worker` (and the
  workers that consume the changed value) after editing the ConfigMap or
  Secret.

## Migrations and seeding

Migrations do **not** run in the web container. The `migrate` Job is applied
with the stack, and `up.sh` waits for it to complete before recycling the app.
To re-run them after new migration files:

```bash
make k8s-migrate       # deletes the old Job, re-applies, waits, prints logs
```

The Job uses `restartPolicy: OnFailure` and a `wait-for-db` init container, so
it is safe to apply before MySQL is ready. `ttlSecondsAfterFinished` keeps it
around for 10 minutes for log inspection.

Seeding is optional and runs in the existing app pod:

```bash
make k8s-seed
```

## Operations

```bash
kubectl -n myproject get pods,svc,ingress,pvc
kubectl -n myproject get events --sort-by=.lastTimestamp
kubectl -n myproject logs -f deploy/app
kubectl -n myproject logs -f deploy/queue-worker
kubectl -n myproject logs -f deploy/worker-payments
kubectl -n myproject exec -it deploy/app -- bash
kubectl -n myproject exec deploy/app -- php artisan about
kubectl -n myproject exec deploy/app -- php artisan queue:failed
kubectl -n myproject exec deploy/app -- php artisan kafka:workers status
kubectl -n myproject rollout restart deploy/app
kubectl -n myproject rollout status deploy/app
kubectl -n myproject describe pod -l app=app
```

Kafka topic/consumer inspection:

```bash
kubectl -n myproject exec kafka-0 -- \
  /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:29092 --describe
kubectl -n myproject exec kafka-0 -- \
  /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:29092 --all-groups --describe
```

Everything is namespaced under `myproject`. Tear it down (keeps `secrets.env`):

```bash
make k8s-down
```

## Learning exercises

1. **Self-healing** — `kubectl -n myproject delete pod -l app=app`; watch the
   Deployment replace it.
2. **Rolling update and rollback** — change `APP_DEBUG` in the ConfigMap, then
   `kubectl apply -k k8s/overlays/local && kubectl rollout restart deploy/app`.
   Inspect with `kubectl rollout history`.
3. **Bad image** — set the app image tag to `nope`, apply, watch
   `ImagePullBackOff`, then fix it. The old pod keeps serving during a
   RollingUpdate (`maxUnavailable: 0`).
4. **Probe failure** — point the readiness probe at `/does-not-exist`; the pod
   stays Running but leaves the Service endpoints (`kubectl get endpoints app`).
5. **Queue behaviour** — trigger a notification (`notify:test`), then stop the
   `queue-worker` Deployment and watch broadcasts stop; start it again.
6. **Consumer scaling** — topics are created with `KAFKA_NUM_PARTITIONS=3`, so
   `kubectl -n myproject scale deploy/worker-order-analytics --replicas=3`
   actually spreads partitions. With one partition, extra replicas sit idle.
7. **Stateful data** — delete `mysql-0`; the PVC keeps the data. Delete the PVC
   and the next pod starts from an empty datadir (and re-runs migrations).
8. **Jobs** — `kubectl -n myproject delete job migrate`, then
   `make k8s-migrate`.
9. **Limits** — lower the app memory limit below its working set and observe
   `OOMKilled` / restart counts.
10. **Extras** — add `metrics-server` + an HPA for `app`, a `CronJob` for
    `outbox:dispatch` instead of the long-running dispatcher, a
    `PodDisruptionBudget`, or a `NetworkPolicy` allowing only ingress-nginx to
    reach the app.

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `up.sh` stops at Docker | user not in `docker` group | `sudo usermod -aG docker $USER`, re-login |
| `ImagePullBackOff` | image not loaded into kind | `kind load docker-image myproject:local --name myproject` |
| App pods `CrashLoopBackOff`, permission errors | UID/storage mismatch | pods run as `33:33` with `fsGroup: 33`; check the PVC |
| `502` from Ingress | no ready app endpoints | `kubectl get endpoints app`, app logs, `/up` |
| MySQL `Access denied` after changing secrets | existing PVC was initialised with the old password | delete the `data-mysql-0` PVC (loses data) or `ALTER USER` |
| Kafka clients cannot connect | advertised listener / DNS | check `kafka` Service and `KAFKA_ADVERTISED_LISTENERS` |
| WebSocket never connects | `/app` not routed to Reverb or wrong port | check Ingress paths, browser devtools, `kubectl logs deploy/reverb` |
| Queue jobs pile up | queue worker down or `retry_after` too low | `kubectl logs deploy/queue-worker`, `queue:failed` |
| Migration Job failed | bad migration or DB not ready | `kubectl -n myproject logs job/migrate` |
| Two consumer fleets | `KAFKA_MANAGED_WORKERS` left true in the scheduler | set it to `false` in the ConfigMap |
| Host not found | nip.io/DNS rejected | add `127.0.0.1 myproject.127.0.0.1.nip.io` to `/etc/hosts` |

## Known limitations / next steps

- **One web replica** because uploads live on a `ReadWriteOnce` PVC. Multiple
  replicas need `ReadWriteMany` (NFS/CephFS) or object storage (S3).
- **Single-node MySQL and Kafka** — fine for learning, not HA. Production
  would use a managed database, Strimzi/Confluent for Kafka, or at least
  replication and anti-affinity.
- **Secrets are a local env file.** Move to Sealed Secrets, External Secrets or
  your cloud's secret manager before sharing a cluster.
- **No TLS.** Add cert-manager and a TLS-enabled Ingress for HTTPS/WSS.
- **No autoscaling.** Install metrics-server and add an HPA for `app`; queue
  and consumers scale on their own metrics (KEDA) rather than CPU.
- **Reverb does not scale horizontally** without Redis-backed scaling
  (`REVERB_SCALING_ENABLED=true`).
- **`provectuslabs/kafka-ui:latest`** is convenient for a lab; pin a digest for
  anything shared.
- **Image promotion** — the image is built and loaded locally. A real cluster
  pulls from a registry; build once, tag by commit, promote through overlays.

## File map

```
k8s/
  base/                     # cluster-agnostic objects
    kustomization.yaml
    namespace.yaml
    configmap.yaml
    app-deployment.yaml / app-service.yaml
    reverb-deployment.yaml / reverb-service.yaml
    queue-worker-deployment.yaml
    worker-*.yaml           # four Kafka consumer Deployments
    dispatcher-deployment.yaml
    scheduler-deployment.yaml
    mysql-statefulset.yaml / mysql-service.yaml
    kafka-statefulset.yaml / kafka-service.yaml
    kafka-ui-deployment.yaml / kafka-ui-service.yaml
    migrate-job.yaml
    ingress.yaml
    pvc-storage.yaml / pvc-uploads.yaml
  overlays/local/           # kind: image tag, host, dev settings, secrets
    kustomization.yaml
    configmap-patch.yaml
    ingress-patch.yaml
    secrets.example.env
scripts/k8s/
  up.sh                     # cluster + image + apply + migrate + wait
  migrate.sh                # re-runnable migration Job
  smoke.sh                  # /up + / checks
  down.sh                   # delete the kind cluster
```
