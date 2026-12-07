# CV Bullets — Laravel E-Commerce (Event-Driven Platform)

> Copy-paste ready. Pick ONE version (full / trimmed) + the skills line + headline.
> Interview cheat-sheet at the bottom — memorize.

---

## Resume entry (title block)

```
E-Commerce Platform — Event-Driven Laravel Application
Laravel 13 · Vue 3 · Inertia.js · Apache Kafka · MySQL 8 · Docker
```

One-line headline (pick for backend-leaning roles):

```
Backend engineer — Laravel + event-driven systems (Kafka, outbox patterns, idempotency)
```

---

## Full version (9 bullets — mid/senior backend)

- Architected an event-driven Laravel 13 e-commerce platform using a **transactional outbox** feeding Apache Kafka (5 topics, 4 consumer groups): producers write events inside the business DB transaction; a dispatcher ships them with compare-and-set claims, exponential backoff and a dead-letter queue — **at-least-once delivery with idempotent consumers, no lost or ghost events**.

- Eliminated dual-write races with **idempotent event processing**: every Kafka envelope carries a UUID `event_id`, claimed via a unique-index insert before processing and released on failure for safe retry.

- Replaced ad-hoc string status columns with **PHP 8.1 backed enums and a validated transition matrix** (Order / Payment / Review); a single transition path now restores stock on cancellation, fixing a bug where admin cancellations bypassed inventory restoration.

- Built the **payment flow for Stripe Checkout Sessions and PayPal Orders API v2**: signature-verified webhooks, server-side price recalculation, capped retries, idempotent confirmation handling, mock modes for offline testing.

- Introduced an **observability stack**: Laravel Pulse (database driver, scheduled aggregation), a crash-safe custom exception tracker (stack trace + request context + affected user), and a Kafka-fed activity log — all exposed in filterable admin screens.

- **Refactored for correctness and performance**: extracted 21 FormRequest validation classes and dedicated Order/Payment/PriceCalculator services; removed N+1 query patterns across six controllers (preloads, `withAvg`/`withCount`, eager-loaded ancestor chains).

- Engineered a **realtime dual-scope notification system** (per-user channel + admin broadcast channel) over Laravel Reverb / Echo with synchronous broadcasting, plus **32-permission RBAC** enforced at middleware, route and UI layers.

- Test suite of **47 files (~7.6k LOC)** across PHPUnit and Vitest; the Kafka pipeline is exercised end-to-end against a faked broker that drives the real consumer handlers. CI on GitHub Actions (PHP 8.4, Node 22).

- **Infrastructure in Docker** (FrankenPHP/Caddy, MySQL, Kafka in KRaft mode, Kafka UI) including a process-fleet manager that supervises consumer and dispatcher workers via pidfiles instead of Supervisor.

---

## Trimmed version — junior / generalist (3 bullets)

- Full-stack Laravel 13 + Vue 3 (Inertia.js) e-commerce platform: catalog with search/filters, session cart, coupons, checkout, order tracking, reviews, address book, wishlist, and a permission-gated admin panel with realtime notifications.

- Added Kafka event streaming with a **transactional outbox** (idempotent consumers, retry + dead-letter queue) and **32-permission RBAC** (Spatie) enforced across middleware, routes and UI.

- **47-file test suite** (PHPUnit + Vitest, ~7.6k LOC) with end-to-end Kafka pipeline tests against a faked broker; GitHub Actions CI (PHP 8.4 / Node 22).

---

## Trimmed version — senior backend (5 bullets)

Use full-version bullets 1, 2, 3, 5, 6 (drop realtime + infra + payments optional).

## Trimmed version — senior fullstack (5 bullets)

Use full-version bullets 3, 4, 6, 7, 8 (Kafka detail optional, keep payments + frontend-perf).

## DevOps / SRE-leaning (4 bullets)

Use full-version bullets 1, 5, 9 + observability/CI mentions.

---

## Skills line (subset you can defend)

```
PHP 8.3, Laravel 11/12/13, Inertia.js, Vue 3, Pinia, Tailwind CSS v4, Vite,
MySQL 8, Apache Kafka (outbox pattern, idempotency, DLQ, consumer groups),
Laravel Reverb / Echo (WebSockets), Stripe, PayPal, Spatie Permission,
Laravel Pulse, Docker, FrankenPHP/Caddy, GitHub Actions, PHPUnit, Vitest
```

Remove anything you cannot explain for 5 minutes straight.

---

## Project stack line (for GitHub/profile README)

```
Laravel 13 · Vue 3 · Inertia.js · Pinia · MySQL 8 · Apache Kafka (transactional outbox)
Laravel Reverb · Stripe · PayPal · Spatie Permission · Laravel Pulse · Docker · PHPUnit + Vitest
```

---

## Numbers (use selectively — interview-safe)

| Metric | Value |
|---|---|
| Application PHP LOC | ~6,500 |
| Frontend Vue/JS LOC | ~7,400 |
| Test LOC / files | ~7,600 / 47 |
| DB migrations | 39 |
| RBAC permissions | 32 (2 roles) |
| Kafka topics / consumer groups | 5 / 4 |
| State enums (validated transitions) | 3 |
| FormRequest validation classes | 21 |
| Inertia Vue pages | 53 |

---

## Interview cheat-sheet (memorize)

| Likely question | One-line answer |
|---|---|
| "Exactly-once delivery?" | No — at-least-once delivery + idempotent consumers (unique-claim on `event_id`) = effectively-once effect |
| "Why outbox instead of publishing directly?" | Direct publish can succeed or fail independently of the DB commit → dual-write race; the outbox makes the event durable in the same transaction |
| "How do you avoid duplicate sends?" | CAS claim: `UPDATE ... SET status='processing' WHERE id=? AND status='pending'`; 0 rows affected → skip |
| "Consumer crashes after doing the work, before commit?" | Event is redelivered; idempotency (unique claim / upsert) makes reprocessing safe |
| "What breaks if Kafka is down?" | Nothing for the customer — rows stay `pending` in MySQL and are dispatched later; a DB rollback discards the event entirely (no ghost events) |
| "Why a database queue?" | Broadcasts use `ShouldBroadcast` and are delivered by a `queue:work` worker, so requests don't block on WebSocket delivery; MySQL `jobs` tables avoid adding Redis at this scale, and the outbox still guarantees business-event durability |
| "How do you handle stock on cancellation?" | Single transition path: `Order::transitionStatus()` restores stock in the same transaction — covers admin, payment-failure and PayPal-cancel paths |

---

## Guardrails (honesty rules for interviews)

- Say **"at-least-once + idempotent consumers"**, never "exactly-once".
- Say **"Stripe/PayPal integration with sandbox/mock modes"**, never "payments in production".
- Say **"process-fleet manager as Supervisor alternative"**, not "I run Kubernetes".
- If asked about something half-finished (Cashier subscriptions, Dusk stubs) — own it: "that's scaffolding I left in place; the tradeoff section in the README documents it."
