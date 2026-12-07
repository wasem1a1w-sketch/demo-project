# Laravel E-Commerce — Event-Driven Platform

![CI](https://github.com/wasem1a1w-sketch/demo-project/actions/workflows/ci.yml/badge.svg?branch=development)
![PHP](https://img.shields.io/badge/PHP-8.3+-777BB4)
![License](https://img.shields.io/badge/license-MIT-green)

A full-stack e-commerce platform built with **Laravel 13, Vue 3 and Inertia.js**, with an **event-driven core**: business events flow through a **transactional outbox** into **Apache Kafka**, where idempotent consumers handle notifications, analytics and payment processing asynchronously.

**Live demo:** [demo-project-production-8ced.up.railway.app](https://demo-project-production-8ced.up.railway.app)

## TL;DR — what makes this project interesting

- **Transactional outbox → Kafka** — business events are written to the DB in the same transaction as the business change, then shipped to Kafka with CAS claims, exponential backoff and a dead-letter queue. No lost events, no ghost events.
- **Idempotent consumers** — every event carries a UUID `event_id` claimed via unique-index insert; at-least-once delivery, effectively-once effect.
- **Enum state machines** — Order / Payment / Review statuses are PHP 8.1 backed enums with validated transition matrices; stock restoration on cancellation is part of the transition path, not an afterthought.
- **Observability** — Laravel Pulse, a crash-safe exception tracker with an admin viewer, and a Kafka-fed activity log.
- **32-permission RBAC** (Spatie) enforced at middleware, route and UI layers; realtime notifications over Laravel Reverb.
- **Kubernetes manifests** — a kind + Kustomize stack with separate web, Reverb, queue, Kafka consumer, dispatcher and scheduler workloads; migrations run as a Job. See [`K8S.md`](K8S.md).

| Homepage | Shop | Cart |
|----------|------|------|
| ![Homepage](screenshots/homepage.png) | ![Shop](screenshots/shop.png) | ![Cart](screenshots/cart.png) |

| Checkout | Dashboard | Products |
|----------|-----------|----------|
| ![Checkout](screenshots/checkout.png) | ![Dashboard](screenshots/dashboard.png) | ![Products](screenshots/products.png) |

---

## Architecture

```
                    ┌──────────────────────────────────────────────────────┐
 Browser ──────────▶│ Laravel: Route → Controller → FormRequest → Service  │
   ▲                 │            │                        │               │
   │ Inertia JSON    │        Eloquent / DB txn        Outbox::record()    │
   │ {component,props}│            │                        │               │
 Vue 3 page          │   ┌────────▼─────────┐      ┌───────▼──────────┐    │
 (Pinia stores)      │   │  MySQL 8         │      │ outbox_messages  │    │
                     │   └──────────────────┘      └───────┬──────────┘    │
                     └──────────────────────────────────────┼──────────────┘
                                                            │ outbox:dispatch
                                            ┌───────────────▼──────────────┐
                                            │ Apache Kafka                 │
                                            │ user-activity-logs           │
                                            │ order-events                 │
                                            │ payment-events (+retry,dlq)  │
                                            └───────┬──────────────────────┘
                                                    │ kafka:consume (4 groups)
                            ┌───────────────────────┼───────────────────────┐
                            ▼                       ▼                       ▼
                  ActivityLogHandler     OrderNotificationsHandler   PaymentEventProcessor
                  (persist log rows)     (emails + broadcasts)       (idempotent, retry/DLQ)

 Reverb/WebSockets ◀── ClientNotificationBroadcast (per-user channel)
                   ◀── AdminNotificationBroadcast (admin channel)
```

**Data flow in words:** the browser talks to Laravel routes; controllers stay thin (validation in FormRequests, business logic in services). Page loads go through Inertia — first request renders HTML, subsequent navigations return JSON (`component + props`) that Vue renders. Mutations redirect back and Inertia refetches, so the server stays the single source of truth.

Side effects (notifications, analytics, activity logging, payment processing) never run inline. Services record an event envelope into `outbox_messages` **inside the business DB transaction**; a scheduled dispatcher ships pending rows to Kafka; consumers process them asynchronously with manual offset commits (at-least-once).

See [`KAFKA.md`](KAFKA.md) for the full Kafka walkthrough (outbox lifecycle, every producer/consumer, failure scenarios, ops runbook).

---

## Design decisions

**Why a transactional outbox?**
Publishing to Kafka directly from a service creates a dual-write race: the DB commit and the broker publish cannot be atomic. If the commit succeeds and the publish fails (or vice versa) you get ghost events or lost events. Writing the event row in the same transaction makes "the business changed" and "the event exists" one atomic fact. A dispatcher with compare-and-set claims (`UPDATE ... SET status='processing' WHERE id=? AND status='pending'`) then ships rows without double-sending under concurrency, with exponential backoff (capped at 30 min) and a terminal `failed` state after 5 attempts.

**Why enums for state instead of strings?**
Raw string statuses allow impossible transitions (`shipped → pending`). Backed enums with an `allowedTransitions()` matrix move the rule into the type system; illegal transitions throw `InvalidStateTransitionException`, which controllers turn into a flash error instead of a 500. The transition method is also the natural place for invariants — cancelling an order restores stock in the same transaction, which fixed a real bug where admin cancellations bypassed stock restoration.

**Why idempotent consumers?**
Kafka gives at-least-once delivery: a consumer that crashes after doing the work but before committing will see the message again. Payments deduplicate by claiming the envelope's UUID in a `processed_payment_events` table (unique index) before processing, and release the claim on failure so retries can re-claim. Net effect is effectively-once without needing broker-side transactions.

**Why a database queue?**
Broadcast events implement `ShouldBroadcast`, so they are queued and delivered by a `queue:work` worker instead of blocking the request that triggered them. Sessions and cache already live in MySQL, so using the `jobs` / `failed_jobs` tables keeps Redis out of the stack while still giving retries and a failed-job trail. Kafka remains the durable bus for business events; the Laravel queue only carries framework work such as broadcasts. A queue worker is a separate process in both Compose and Kubernetes. For higher throughput the next step is Redis (or SQS) plus Horizon.

---

## Features

**Storefront** — homepage with featured products, shop grid (pagination 12/page, category/search/featured filters, sort by newest/price/name, average ratings), AJAX product autocomplete (≤7 results), product detail, hierarchical categories, session-based guest cart (stock validation, coupons, live pricing, free-shipping threshold), checkout with address form + payment method selection, order confirmation, newsletter subscription, contact form.

**Customer account** — order history/detail, address book (one default per type), database-backed wishlist, product reviews (1–5 stars, one per product, admin approval required), payment via Stripe Checkout Sessions or PayPal Orders v2 with retry (≤3 attempts), realtime notification center over WebSockets.

**Admin panel** — dashboard with 7-day ApexCharts and recent orders; product CRUD with image upload (Imagick → WebP, 3 generated sizes); order management with status/payment updates; category tree CRUD; coupon CRUD (percentage/fixed, usage limits, date ranges); user + role management with a grouped permission matrix; review moderation with realtime user notification; settings (shipping rate, free-shipping threshold, tax rate, payment credentials); filterable activity-log viewer; exception viewer with full stack traces; Laravel Pulse monitoring at `/pulse`.

**Platform** — auth with email verification, per-endpoint rate limiting (API 60/min, login 5/min, register 3/min, password reset 3/min, checkout 10/min), 32 granular permissions via Spatie, dark/light theme, responsive Tailwind UI.

### Tech stack

| Layer | Technology |
|-------|-----------|
| Backend | Laravel 13, PHP 8.3+ |
| Frontend | Vue 3 (Composition API) + Inertia.js v3, Pinia |
| Database | MySQL 8 (CI: SQLite in-memory) |
| Streaming | Apache Kafka via `mateusjunges/laravel-kafka` (rdkafka) |
| WebSockets | Laravel Reverb + Echo + Pusher JS |
| Payments | Stripe Checkout Sessions, PayPal Orders API v2 (both with mock modes) |
| RBAC | Spatie Laravel Permission (32 permissions) |
| Monitoring | Laravel Pulse + custom exception tracker |
| Server / deploy | FrankenPHP (Caddy) → Docker → Railway, or Kubernetes (kind/Kustomize) |
| Build / CSS | Vite 8, Tailwind CSS v4, ApexCharts, Ziggy |
| Tests | PHPUnit 12, Vitest 3 |

---

## Kafka event streaming (summary)

Producers **never publish directly** — they call `Outbox::record()` inside the business transaction. `outbox:dispatch` (scheduled every minute, plus a continuous loop under the worker watchdog) ships pending rows to Kafka.

| Topic | Produced by | Consumed by (group) |
|---|---|---|
| `user-activity-logs` | `UserActivityLog::record()` | `activity-logs` → `ActivityLogHandler` |
| `order-events` | `OrderService::placeOrder()`, `Order::transitionStatus()` | `order-notifications` → emails/broadcasts · `order-analytics` → analytics rows |
| `payment-events` | `PaymentController@handleWebhook` | `payments` → `PaymentEventProcessor` (idempotent; retry topic, DLQ after 3 attempts) |
| `payment-events-retry` / `-dlq` | `PaymentEventProcessor` | retry: same processor · dlq: manual inspection |

Envelope: `{ event_type, event_id (UUID, idempotency), occurred_at, key (partition), data }`.

```bash
sudo docker compose up -d kafka kafka-ui      # broker + UI at http://localhost:8082
php artisan kafka:consume activity-logs        # 4 workers: activity-logs, order-notifications,
php artisan outbox:dispatch                    #   order-analytics, payments
php artisan kafka:workers watch                # watchdog: keeps all workers alive (no supervisor)
```

Env: `KAFKA_BROKERS` (default `localhost:9092`), `KAFKA_CONSUMER_GROUP_ID`, `KAFKA_OFFSET_RESET` (`earliest`), `KAFKA_AUTO_COMMIT` (`false`).
Feature tests never touch a real broker — the fake broker's captured messages are drained through the **real** consumer handlers (see "Testing").

---

## Realtime notifications

| Scope | Channel | Persistence |
|---|---|---|
| Client | `App.Models.User.{id}` (self) | Laravel `notifications` table, bell in shop layout |
| Admin | `admin.notifications` (requires `admin.access`) | `admin_notifications` + read-pivot, own bell |

Both implement `ShouldBroadcast` and are delivered by the `database` queue worker (`php artisan queue:work` or the Compose/Kubernetes `queue` workload). Test: `php artisan notify:test {userId} [--admin]`.

## Observability

- **Laravel Pulse** at `/pulse` — servers, requests, slow queries, exceptions, queues, cache; DB driver, aggregated by `pulse:check` every minute; period filter 1h/6h/24h/7d.
- **Exception tracker** — `reportable()` hook stores class, message, 50-frame stack trace, file:line, request context and user in an `exceptions` table (crash-safe: re-entrancy guard + silent failure). Admin page at `/admin/exceptions`; pruned weekly by `exceptions:prune`.
- **Activity log** — 25+ event types recorded through Kafka; filterable admin viewer at `/admin/activity-logs`.
- **Slow-query demo** — `SLOW_DEMO=true` + `SlowDemoSeeder` generate genuine slow queries for Pulse.

---

## Testing

| Layer | Files | How to run |
|---|---|---|
| Backend feature (Api, Admin, Kafka, Notifications, Acceptance, integrations) | ~40 | `php vendor/bin/phpunit tests/Feature/` |
| Backend unit | 1 | `php vendor/bin/phpunit tests/Unit/` |
| Frontend (Vitest + @vue/test-utils + happy-dom) | 4 | `npx vitest run tests/frontend/` |

CI runs everything on GitHub Actions (PHP 8.4 with `imagick` + `rdkafka`, Node 22, SQLite in-memory).

**Kafka tests:** producers write to the outbox as usual; tests call `dispatchOutbox()` to deliver pending rows to `Kafka::fake()`, then the `InteractsWithKafka` trait routes captured messages through the real consumer handlers — the full pipeline runs end-to-end without a broker.

---

## Quick start

Prerequisites: PHP 8.3+, Composer, Node 22+, MySQL 8+.

```bash
git clone https://github.com/wasem1a1w-sketch/demo-project.git
cd demo-project
composer install
npm install
cp .env.example .env
php artisan key:generate
# create a MySQL database 'myproject' (or adjust DB_* in .env)
php artisan migrate --seed
npm run build
php artisan serve                      # http://localhost:8000
```

Useful make targets: `make dev` (serve + queue + pail + vite), `make test`, `make setup`.

Seeded accounts: `test@test.com` / `password`. A default admin (`admin@admin.com` / `password`) is created **only** when `SEED_DEFAULT_ADMIN=true` — enable it for local development, never on a public deploy.

### Realtime locally

```bash
php artisan reverb:start --host=127.0.0.1 --port=8081
```

## Local infrastructure (Docker)

`docker compose up -d --build` starts:

| Service | Port | Notes |
|---|---|---|
| `app` | 8090 → 8080 | FrankenPHP/Caddy, mounts storage + uploads |
| `reverb` | 8081 | WebSocket server |
| `queue` | — | `queue:work` database queue worker (broadcasts) |
| `db` | 3307 → 3306 | MySQL 8, healthcheck |
| `kafka` | 9092 | KRaft single-node (broker + controller), auto-create topics |
| `kafka-ui` | 8082 | cluster UI |

Consumer workers and the outbox dispatcher run under the in-app watchdog: `php artisan kafka:workers watch` (scheduled every minute) — no Supervisor/systemd needed.

> The Kafka producer/consumer path needs the `rdkafka` PHP extension. Locally it is built into `~/.local`; use the `bin/php` wrapper so artisan/composer/phpunit resolve it.
>
> Compose uses a fixed local-only `APP_KEY` so the app, Reverb and queue containers share one encryption key. Kubernetes generates its own Secret instead.

## Kubernetes (kind)

The [`k8s/`](k8s) directory contains a Kustomize base plus a kind overlay: FrankenPHP, Reverb, the database queue worker, four Kafka consumers, the outbox dispatcher, the scheduler, MySQL and Kafka all run as separate workloads. Migrations run as a Kubernetes Job rather than at container boot.

```bash
make k8s-up     # create kind cluster, build/load image, apply, migrate
make k8s-status
make k8s-logs
make k8s-down
```

Requires Docker access for kind. Full walkthrough, design notes and exercises: [`K8S.md`](K8S.md).

## Project structure (condensed)

```
app/
  Console/Commands/   kafka:consume, kafka:produce, kafka:setup, kafka:workers,
                      kafka:dispatch-loop, outbox:dispatch, exceptions:prune, notify:test
  Enums/              OrderStatus, PaymentStatus, ReviewStatus (transition matrices)
  Http/               Controllers (storefront + Admin/ + Api/), AdminOnly middleware, 21 FormRequests
  Kafka/              EventEnvelope, KafkaTopics, KafkaEventPublisher, Outbox, Consumers/
  Models/             20 models (Order, Product, Coupon, Payment, OutboxMessage, ...)
  Notifications/      8 notifications (order, review, low stock, ...)
  Services/           OrderService, PaymentService, PriceCalculator, ExceptionTracker, KafkaWorkerManager
routes/               web.php, admin.php, api.php, channels.php, console.php (scheduler)
resources/js/         Pages/ (53 Inertia pages), Components/, Layouts/, Stores/ (Pinia), composables/
database/             migrations (39), factories (9), seeders (8)
tests/                Feature/ (~40), Unit/, frontend/ (Vitest), Support/ (Kafka test traits)
```

---

## Known tradeoffs & what I'd do next

- **Database queue, single worker.** Broadcasts are queued in MySQL and handled by one `queue:work` process. It adds a worker to run and `retry_after` tuning, but keeps Redis out of the stack; for higher throughput I'd move to Redis/SQS and add Horizon.
- **Migrations show iteration.** Variant system and `is_admin` were added then removed; for a clean history I'd squash before a v1.0 tag. I kept the churn as-is because it documents real decisions.
- **Cashier tables are scaffolding.** Subscription/customer tables exist from `laravel/cashier` but billing beyond one-time Stripe payments is unused.
- **No frontend E2E.** Backend coverage is broad; browser tests are Dusk stubs. I'd add Playwright for the checkout path.
- **Payment modes are sandbox/mock.** Stripe/PayPal integrations are exercised with mock modes and signature-verified webhooks, not live production traffic.
- **Demo slow queries are a deliberate hack** (`SLOW_DEMO=true`) to generate Pulse data; remove for production.

---

## Documentation

| File | Content |
|---|---|
| [`KAFKA.md`](KAFKA.md) | Kafka deep dive: outbox lifecycle, every producer/consumer, delivery guarantees, failure scenarios, ops runbook |
| [`K8S.md`](K8S.md) | Kubernetes walkthrough: kind + Kustomize stack, workloads, migrations, scaling, exercises |
| [`CHANGELOG.md`](CHANGELOG.md) | Refactoring history: FormRequests, N+1 fixes, service extraction, state machine |
| [`CODEBASE_OVERVIEW.md`](CODEBASE_OVERVIEW.md) | Machine-readable architecture reference (full route/model/service/Kafka detail) |
| [`CV_BULLETS.md`](CV_BULLETS.md) | Resume-ready project bullets + interview cheat-sheet |

---

## License

MIT — see [`LICENSE`](LICENSE).

## Author

**Waseem Idries** — [@wasem1a1w-sketch](https://github.com/wasem1a1w-sketch)
