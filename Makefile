# Convenience targets replacing the old commads.json snippets.
# `make help` lists everything. Docker targets use sudo like the originals.

.PHONY: help setup dev test build serve queue logs vite reverb \
        caddy run-caddy-reverb docker-up docker-build docker-logs docker-shell \
        docker-everything kafka-up outbox-dispatch \
        consume-activity-logs consume-order-notifications consume-order-analytics consume-workers \
        workers-watch pulse-work pulse-check notify-test prune-exceptions \
        k8s-up k8s-apply k8s-migrate k8s-status k8s-logs k8s-shell k8s-seed k8s-down \
        k8s-kafka-ui k8s-render

help: ## List targets
	@grep -E '^[a-zA-Z0-9_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-26s\033[0m %s\n", $$1, $$2}'

# ── Setup / dev ──────────────────────────────────────────────
setup: ## composer install + .env + key + migrate --seed + npm install + build
	composer install
	[ -f .env ] || cp .env.example .env
	php artisan key:generate
	php artisan migrate --seed --force
	npm install --ignore-scripts
	npm run build

dev: ## serve + queue + pail + vite (concurrently)
	composer dev

test: ## backend + frontend tests
	php vendor/bin/phpunit
	npx vitest run tests/frontend/

build: ## build frontend assets
	npm run build

serve: ## php artisan serve
	php artisan serve

queue: ## queue listener
	php artisan queue:listen --tries=1 --timeout=0

logs: ## pail log tail
	php artisan pail --timeout=0

vite: ## vite dev server
	npm run dev

# ── Local servers (non-Docker) ───────────────────────────────
caddy: ## run caddy with local config
	caddy run --config Caddyfile.local --adapter caddyfile

run-caddy-reverb: ## serve + caddy concurrently
	npx concurrently -k -c '#93c5fd,#c4d4d8' 'php artisan serve' 'caddy run --config Caddyfile.local' --names='server,caddy'

# ── Realtime ─────────────────────────────────────────────────
reverb: ## start reverb websocket server
	php artisan reverb:start --host=127.0.0.1 --port=8081

# ── Docker ───────────────────────────────────────────────────
docker-build: ## build image
	sudo docker compose build

docker-up: ## start app + reverb + queue + db
	sudo docker compose up -d --build

docker-logs: ## follow app logs
	sudo docker compose logs -f app

docker-shell: ## shell into app container
	sudo docker compose exec app bash

kafka-up: ## start kafka + kafka-ui (UI: http://localhost:8082)
	sudo docker compose up -d kafka kafka-ui

docker-everything: ## full stack: app + db + reverb + queue + kafka + consumers
	sudo docker compose up -d --build app reverb queue && \
	sudo docker compose up -d kafka kafka-ui && \
	sleep 5 && \
	until sudo docker compose exec -T app php artisan --version >/dev/null 2>&1; do sleep 2; done && \
	sudo docker compose exec -d app php artisan kafka:consume activity-logs && \
	sudo docker compose exec -d app php artisan kafka:consume order-notifications && \
	sudo docker compose exec -d app php artisan kafka:consume order-analytics && \
	sudo docker compose exec -d app php artisan kafka:consume payments && \
	sudo docker compose exec -d app php artisan kafka:dispatch-loop && \
	echo 'Stack up: app :8090 | kafka-ui :8082'

# ── Kubernetes (kind) ────────────────────────────────────────
k8s-up: ## create kind cluster, build image, deploy full stack
	./scripts/k8s/up.sh

k8s-apply: ## apply manifests to the local kind cluster
	kubectl apply -k k8s/overlays/local

k8s-migrate: ## re-run the database migration Job
	./scripts/k8s/migrate.sh

k8s-status: ## show pods, services, ingress and PVCs
	kubectl -n myproject get pods,svc,ingress,pvc

k8s-logs: ## follow app logs
	kubectl -n myproject logs -f deploy/app

k8s-shell: ## shell into the app pod
	kubectl -n myproject exec -it deploy/app -- bash

k8s-seed: ## seed demo data into the cluster database
	kubectl -n myproject exec deploy/app -- php artisan db:seed --force

k8s-down: ## delete the kind cluster
	./scripts/k8s/down.sh

k8s-kafka-ui: ## port-forward Kafka UI to http://localhost:8082
	kubectl -n myproject port-forward svc/kafka-ui 8082:8080

k8s-render: ## render the local overlay without applying it
	kubectl kustomize k8s/overlays/local

# ── Kafka / outbox ───────────────────────────────────────────
outbox-dispatch: ## deliver pending outbox rows now
	php artisan outbox:dispatch

consume-activity-logs: ## run activity-logs consumer
	php artisan kafka:consume activity-logs

consume-order-notifications: ## run order-notifications consumer
	php artisan kafka:consume order-notifications

consume-order-analytics: ## run order-analytics consumer
	php artisan kafka:consume order-analytics

consume-workers: ## run all four consumers (backgrounded; make returns immediately)
	php artisan kafka:consume activity-logs & \
	php artisan kafka:consume order-notifications & \
	php artisan kafka:consume order-analytics & \
	php artisan kafka:consume payments & \
	wait

workers-watch: ## start supervisor-from-code watchdog
	php artisan kafka:workers watch

# ── Monitoring / misc ────────────────────────────────────────
pulse-work: ## run pulse worker
	php artisan pulse:work

pulse-check: ## aggregate pulse entries now
	php artisan pulse:check

notify-test: ## send test notification: make notify-test ID=2 [ADMIN=--admin]
	php artisan notify:test $(ID) $(ADMIN)

prune-exceptions: ## delete exceptions older than 30 days
	php artisan exceptions:prune --days=30
