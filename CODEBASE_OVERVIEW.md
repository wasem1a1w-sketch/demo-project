# CODEBASE OVERVIEW — Laravel E-Commerce (demo-project)

> Machine-readable architecture reference. Generated 2026-10-21 from branch `feature/kafka-event-streaming`.

---

## 1. Identity

| | |
|---|---|
| **Repo** | https://github.com/wasem1a1w-sketch/demo-project |
| **Local path** | `/var/www/html/myproject` |
| **Purpose** | Full-stack e-commerce: storefront + customer account + admin panel + Kafka event streaming |
| **Author** | Waseem Idries |
| **Live demo** | https://demo-project-production-8ced.up.railway.app |
| **Branches** | `master`, `development`, `feature/kafka-event-streaming` (current, checked out) |
| **Recent commits** | docker updates · kafka worker fleet manager + rdkafka vendoring · KAFKA.md · Kafka streaming w/ transactional outbox · Pulse monitoring + exception tracking · enum state machine · FormRequest/N+1/service refactor |

---

## 2. Tech stack

| Layer | Technology |
|---|---|
| Backend | Laravel 13, PHP `^8.3` (platform pin 8.3.30, CI runs 8.4) |
| Frontend | Vue 3.5 (Composition API) + Inertia.js v3 (`inertiajs/inertia-laravel` ^3.0) |
| State | Pinia 3 (5 stores) |
| Database | MySQL 8.0 (dev/prod); SQLite in-memory (CI) |
| Queue | `database` (`queue:work` worker — broadcasts are `ShouldBroadcast`) |
| Realtime | Laravel Reverb + Laravel Echo + Pusher JS client |
| Streaming | Apache Kafka 3.9.1 (KRaft) via `mateusjunges/laravel-kafka` ^2.11, `rdkafka` PHP ext |
| Payments | Stripe Checkout Sessions (`laravel/cashier` + `stripe/stripe-php`), PayPal Orders API v2 (capture intent), offline manual |
| RBAC | Spatie Laravel Permission — 32 permissions, roles `admin` / `client` (lowercase, canonical) |
| Monitoring | Laravel Pulse ^1.8 (DB driver) + custom `exceptions` table |
| Images | Imagick → WebP, 3 generated sizes |
| Server | FrankenPHP (Caddy) → Docker → Railway |
| Build/CSS | Vite 8, Tailwind CSS v4 (`@tailwindcss/forms`), ApexCharts (vue3-apexcharts) |
| Routing | Ziggy — Laravel route names as `route()` in Vue |
| HTTP | Axios (global CSRF binding) |
| Dev tooling | Laravel Pint, Rector (`driftingly/rector-laravel`), Pail, Breeze, Tinker |
| Tests | PHPUnit 12.5 (backend), Vitest 3 + happy-dom + @vue/test-utils (frontend), Dusk (stubs) |

---

## 3. Architecture

```
Browser
  └→ Laravel Route (web/admin/api)
       └→ Controller (thin) + FormRequest (validation)
            └→ Service (business logic: OrderService / PaymentService / PriceCalculator)
                 ├→ Model / DB (Eloquent, DB::transaction)
                 ├→ Outbox::record()  → outbox_messages table (same txn)
                 │        └→ outbox:dispatch (scheduled) → KafkaEventPublisher → Kafka topic
                 └→ Inertia::render(Component, props) → JSON {component, props} → Vue Page
```

- **Server = single source of truth.** Mutations → redirect → Inertia client follows with GET → fresh props.
- **Kafka decouples side effects.** Notifications, analytics, activity logging, payment processing all async via consumers.
- **Transactional outbox** is the ONLY path to Kafka for business events (exception: retry/DLQ publishes from PaymentEventProcessor).

### Inertia shared props (`HandleInertiaRequests::share`)

```php
auth.user = { id, name, email, roles[], permissions[], unread_notifications, unread_admin_notifications } | null
flash = { success, error }   // session-backed, lazily evaluated
```

`unread_admin_notifications` computed as: all `admin_notifications` NOT IN user's `admin_notification_user` pivot rows (unread = no pivot row).

---

## 4. Directory map

```
app/
  Console/Commands/
    KafkaConsumeCommand.php        kafka:consume {worker} — worker registry → topics/group/handler
    KafkaDispatchLoopCommand.php   kafka:dispatch-loop — continuous outbox delivery
    KafkaProduceCommand.php        kafka:produce — smoke-test publish
    KafkaSetupCommand.php          kafka:setup — topic creation
    KafkaWorkersCommand.php        kafka:workers {start|stop|watch|...} — fleet watchdog
    OutboxDispatchCommand.php      outbox:dispatch {--limit=500} — one-shot delivery
    PruneExceptions.php            exceptions:prune {--days=30}
    SendTestNotification.php       notify:test {id} {--admin}
  Enums/
    OrderStatus.php  PaymentStatus.php  ReviewStatus.php   // backed enums + transition matrix
  Events/
    AdminNotificationBroadcast.php  ClientNotificationBroadcast.php   // ShouldBroadcast (queued)
  Exceptions/
    InvalidStateTransitionException.php  RetryableException.php
  Http/
    Controllers/          8 storefront controllers
      Admin/              14 admin controllers (ActivityLog, Admin, Category, Coupon, Exception,
                          Notification, Order, Product, ProductImage, Review, Role, Settings, User)
      Api/                6 API controllers (Cart, Order, Product, ProductReview, Settings, Wishlist)
    Middleware/           AdminOnly, HandleInertiaRequests
    Requests/             21 FormRequests (Address, CartItem, CartQuantity, Coupon, CouponCode,
                          Contact, Login, Newsletter, OrderStatus, PasswordReset, PasswordUpdate,
                          Payment, PlaceOrder, Product, Register, Review, Role, Settings, User,
                          Wishlist + Api/ namespace 6)
  Kafka/
    EventEnvelope.php             {event_type, event_id(uuid), occurred_at, key, data}
    KafkaEventPublisher.php       sync producer via Kafka::publish()
    KafkaTopics.php               5 topic constants + all()
    Outbox.php                    record() + dispatch() with CAS claim, backoff, MAX_ATTEMPTS=5
    Consumers/
      ActivityLogHandler.php          persist activity_log.recorded → user_activity_logs
      OrderAnalyticsHandler.php       order events → analytics activity rows
      OrderNotificationsHandler.php   order events → emails + broadcasts + low-stock alerts
      PaymentEventProcessor.php       payment events: idempotent, retry topic, DLQ
  Models/                 20 models (see §6)
  Notifications/          8: LowStockAlert, NewOrderNotification, NewUserRegistered,
                          OrderConfirmation, OrderStatusChanged, ReviewApproved,
                          SendPasswordResetLink, TestNotification
  Providers/              AppServiceProvider, InertiaServiceProvider
  Services/
    OrderService.php           (167L) placeOrder, saveShippingAddress
    PaymentService.php         (410L) Stripe/PayPal full lifecycle
    PriceCalculator.php        (51L)  subtotal/discount/tax/shipping/total
    ExceptionTracker.php       (54L)  crash-safe reportable() hook → exceptions table
    KafkaWorkerManager.php     (248L) process fleet: start/stop/watch, pidfiles, rdkafka probe

routes/        web.php · admin.php · api.php · channels.php · console.php (scheduler)
config/        app, auth, broadcasting, cache, database, filesystems, inertia, kafka, logging,
               mail, permission, pulse, queue, reverb, services, session, ziggy
resources/js/  app.js · bootstrap.js · ziggy.js
               Components/ (10) · Layouts/ (2) · Pages/ (53) · Stores/ (5) · composables/ (2) · helpers/
database/      migrations (39) · factories (9) · seeders (8)
tests/         Feature/ (~50, incl. Kafka/, Admin/, Api/, Notifications/, Acceptance/) ·
               Unit/ · frontend/ (Vitest, 4) · Browser/ (Dusk stubs) · Support/ (Kafka test traits)
public/        build/ · uploads/
storage/       logs · framework · app · kafka (worker state: pidfiles/logs)
.github/       workflows/ci.yml
Dockerfile · docker-compose.yml · Caddyfile · Caddyfile.local · docker-start.sh
README.md · KAFKA.md (21KB deep dive) · CHANGELOG.md · CODEBASE_OVERVIEW.md · CV_BULLETS.md ·
LICENSE (MIT) · Makefile · docs/kafka-migration-summary.json
```

---

## 5. Routes

### `routes/web.php` (storefront)

| Method | URI | Name | Controller |
|---|---|---|---|
| GET | `/` | home | ShopController@index |
| GET | `/shop` | shop | ShopController@shop (paginate 12, filter/sort) |
| GET | `/product/{slug}` | product | ShopController@product |
| GET | `/cart` | cart | ShopController@cart |
| GET | `/checkout` | checkout | ShopController@checkout |
| GET | `/checkout/success` | checkout.success | ShopController@checkoutSuccess |
| GET | `/categories` | categories | ShopController@categories |
| GET | `/orders/{orderNumber}` | orders.show | OrderController@show (public) |
| GET/POST | `/contact` | contact | ContactController |
| GET/POST | `/broadcasting/auth` | — | BroadcastController (CSRF-exempt) |

**auth group:** `/orders` (index), `/addresses` (CRUD), `/wishlist`, `/notifications` (index/unread/read/read-all)

**`/api` prefix (session-cart, guest OK):** `cart` (index/add/clear/coupon±/update/remove), `newsletter/subscribe|unsubscribe`, `POST orders` (throttle:checkout), `GET orders/{orderNumber}`, `payments/create-session` (auth), `payments/{order}/retry` (auth), `payments/success`, `payments/paypal/capture|cancel` (auth), `GET products/{product}/reviews` (public, approved only)

**auth `/api`:** reviews store/update/destroy; wishlist index/add/remove/clear

**auth:** `/login` `POST login` (throttle:login), `/register` `POST register` (throttle:register), `/logout`, password reset + email verification routes

### `routes/admin.php` (middleware: `auth` + `AdminOnly`, per-route `->can()`)

| Area | Routes | Permissions |
|---|---|---|
| Dashboard | `GET /admin` | `dashboard.view` |
| Products | index/create/store/show/edit/update/destroy + `DELETE /admin/product-images/{id}` | `products.*`, `products.images.delete` |
| Orders | index/show/update | `orders.read`, `orders.update` |
| Categories | index/store/update/destroy (POST for update) | `categories.*` |
| Coupons | index/create/store/edit/update/destroy | `coupons.*` |
| Users | index/create/store/show/edit/update/destroy | `users.*` |
| Roles | create/store/edit/update/destroy under `/admin/users/roles` | `roles.*` |
| Reviews | index, `PATCH .../approve`, `PATCH .../reject`, destroy | `reviews.read/update/delete` |
| Notifications | index/unread/read/read-all (no perm beyond AdminOnly) | — |
| Activity logs | index + `/data` (AJAX) | `activity-logs.read` |
| Exceptions | index + `/data` + `/{exception}` + `POST /test` | `exceptions.read` |
| Settings | index + `PUT` update | `settings.read/update` |

### `routes/api.php`

| Method | URI | Notes |
|---|---|---|
| GET | `products` | list (throttle:api) |
| GET | `products/autocomplete` | ≤7 results (throttle:api) |
| GET | `products/{slug}` | (throttle:api) |
| GET | `categories` | (throttle:api) |
| GET | `settings` | public settings for checkout pricing |
| POST | `payments/webhook` | Stripe + PayPal webhooks, no auth, signature-verified |

### `routes/channels.php`

```php
App.Models.User.{id}  →  (int)$user->id === (int)$id
admin.notifications   →  $user->can('admin.access')
```

### `routes/console.php` (scheduler)

```php
Schedule::command('pulse:check')->everyMinute();
Schedule::command('exceptions:prune --days=30')->weekly();
Schedule::command('kafka:workers watch')->everyMinute()->withoutOverlapping();  // watchdog
```

---

## 6. Domain model

### Entity-relationship (key tables)

```
users ─┬─< addresses (default per type: shipping/billing)
       ├─< wishlist_items >─ products
       ├─< orders (order_number unique, status, payment_status, totals, shipping_* fields)
       │     ├─< order_items (product_id, name, sku, price, quantity, subtotal)
       │     └─< payments (provider, provider_id, status, amount)
       ├─< notifications (Laravel)          // client bell
       └─< cart_items (session_id based — guests OK)
products >─ categories (self-referencing parent/children, sort_order, is_active)
products ─< product_images (webp paths: image_path, thumb_path, icon_path, is_primary)
products ─< product_reviews (user_id, rating, title, body, status → ReviewStatus; UNIQUE user+product)
coupons (code unique, type percentage|fixed, value, min/max_amount, usage_limit, used_count, dates)
orders >─ coupons (coupon_id)
settings (key/value: shipping_rate, free_shipping_threshold, tax_rate, stripe/paypal creds)
user_activity_logs (user_id, type, description, json data, ip, user_agent)
admin_notifications + admin_notification_user (pivot created only on read)
contact_messages · subscribers
outbox_messages (event_id, topic, payload json, status pending|processing|sent|failed, attempts, available_at, sent_at)
processed_payment_events (event_id UNIQUE, event_type)   // payment idempotency
app_exceptions (class, message, trace, file, line, method, url, ip, user_id, environment)
payments + Cashier tables: subscriptions, subscription_items, customers
pulse_entries / pulse_aggregates
```

### Models (20) + notable behavior

| Model | Notes |
|---|---|
| `User` | casts; `addresses()`, `wishlistItems()`; Spatie roles; `unreadNotifications()` |
| `Category` | parent/children, `loadAncestors()` avoids N+1 on `path` accessor |
| `Product` | `category()`, `images()`, `primaryImage()`, `reviews()`; scopes `active`/`featured`; `discount_percentage`, `formatted_price` accessors; `isInStock()` |
| `ProductImage` | Imagick WebP: original ≤1920px, thumb 400×400, icon 100×100; 3MB limit |
| `Order` | `user()`, `coupon()`, `items()`, `payments()`; `generateOrderNumber()` = `Str::random(8)` + uniqueness loop; **`transitionStatus()`** (see §7); `cancel()` |
| `OrderItem` | snapshots product_name/sku/price at purchase time |
| `Payment` | enum cast `status`; `transitionStatus()` |
| `Coupon` | usage limits, date ranges, `used_count` incremented on order |
| `Address` | one default per type per user |
| `CartItem` | session_id keyed, guest-friendly |
| `WishlistItem` | DB-persisted |
| `ProductReview` | 1 per user per product; `status` enum (replaced old `is_approved` bool) |
| `Setting` | `Setting::get(key)` with env fallbacks (shipping_rate=15, free_shipping_threshold=100, tax_rate=10) |
| `UserActivityLog` | **`record()` publishes to outbox** → Kafka (not direct insert) |
| `AdminNotification` | `notify()` = 1 row + broadcast to `admin.notifications`; pivot only on read |
| `AppException` | target of ExceptionTracker |
| `OutboxMessage` | statuses: `STATUS_PENDING`, processing, `STATUS_SENT`, `STATUS_FAILED` |
| `ProcessedPaymentEvent` | unique `event_id` index = idempotency claim |

### Seeders / factories

- **Seeders:** `DatabaseSeeder`, `UserSeeder`, `ClientSeeder`, `RoleAndPermissionSeeder`, `SettingSeeder`, `StoreSeeder`, `OrderSeeder`, `SlowDemoSeeder` (500k rows for Pulse demo, `SLOW_DEMO_ROWS`)
- **Factories:** Address, Category, Coupon, Order, OrderItem, Product, ProductImage, ProductReview, User
- Default admin: `admin@admin.com` / `password` (all perms). Registration → `Client` role.

---

## 7. State machine (PHP 8.1 backed enums)

### Transition matrices

**`OrderStatus`** (values: pending, processing, shipped, delivered, cancelled)

| From | Allowed |
|---|---|
| pending | processing, cancelled |
| processing | shipped, cancelled |
| shipped | delivered |
| delivered | ∅ (terminal) |
| cancelled | pending (re-open) |

**`PaymentStatus`** (pending, paid, failed, refunded, expired)

| From | Allowed |
|---|---|
| pending | paid, failed, expired |
| paid | refunded |
| failed | pending (retry) |
| refunded | ∅ |
| expired | ∅ |

**`ReviewStatus`** (pending, approved, rejected)

| From | Allowed |
|---|---|
| pending | approved, rejected |
| approved | rejected, pending |
| rejected | approved, pending |

### Enum API (all three)

`allowedTransitions(): array` · `canTransitionTo(self $target): bool` · `label(): string` · `color(): string` (OrderStatus only)

### `Order::transitionStatus(OrderStatus $new, ?int $actorUserId)` — critical path

1. No-op if same status. Throws `InvalidStateTransitionException` if not allowed (message uses `class_basename` → "Order" not FQCN).
2. Inside `DB::transaction`:
   - If target = **Cancelled**: `loadMissing('items.product')`, then `increment('stock', $item->quantity)` per item → **auto-restock on every cancellation path** (admin panel, payment failure, PayPal cancel).
   - Save new status.
   - `Outbox::record(order-events, 'order.status_changed', {order_id, order_number, old_status, new_status, actor_user_id}, key=order_id)`.
3. Controllers catch `InvalidStateTransitionException` → `back()->with('error', ...)`. Layouts (AdminLayout/ShopLayout) bridge flash → toast via deep `page.props` watcher.

---

## 8. Services (deep)

### `OrderService::placeOrder(array $validated, ?string $cartSession, $user): Order`

1. Reject empty items (`InvalidArgumentException('Cart is empty')`).
2. **Preload** all products in ONE query (`whereIn(...)->get()->keyBy('id')`) — N+1 fix.
3. Load settings: `shipping_rate` (def 15), `free_shipping_threshold` (def 100), `tax_rate` (def 10).
4. `DB::transaction`:
   - `Order::generateOrderNumber()`
   - Per item: recompute line total from **DB price** (client price ignored), accumulate subtotal, **decrement stock**, track low-stock (≤5) products in `$this->lowStockProducts`.
   - Tax = `(subtotal − discount) × taxRate/100` (floored at 0). Shipping = 0 if `(subtotal − discount) ≥ freeShippingThreshold` else rate. Total = subtotal − discount + tax + shipping.
   - Create `Order` (status `Pending`, payment_status `Pending`, full shipping_* snapshot fields, payment_method).
   - Create `OrderItem` rows (name/sku/price snapshots).
   - Coupon: `increment('used_count')`.
   - If `$cartSession`: delete `cart_items` by session + `Session::forget(['cart_coupon_id', 'cart_session'])`.
   - `recordOrderPlaced()` → outbox `order.placed` with order/user/payment data + `low_stock[]`, key = order_id.
5. After txn: `NewOrderNotification` to admins, `OrderConfirmation` to customer, `LowStockAlert` per low-stock product (caller side).
6. `saveShippingAddress(array $validated, $user)` — persists address for authed users.

### `PaymentService` (410L) — method index

| Method | Role |
|---|---|
| `processCheckout(Order, provider='stripe')` | create Payment row + provider session/order |
| `retryPayment(Order, Payment, provider)` | ≤3 attempts, back to Pending |
| `confirmPayment(Payment, sessionData)` | mark Paid, transition enums |
| `handleCheckoutComplete(sessionId)` | Stripe webhook success path |
| `handlePaymentFailed(paymentIntentId)` | failure path → order/payment Failed |
| `isOrderAlreadyPaid` / `isOrderExpired` | guards |
| `validateItemStock(Order): ?string` | stock re-check before capture |
| `handlePayPalCapture(Payment, captureData)` | PayPal COMPLETED capture (mock mode fakes) |
| `handlePayPalCancel(?token)` | cancel path → restock via transition |
| `createStripeSession(Order)` | Stripe Checkout Session (success/cancel URLs) |
| `createPayPalOrder(Order)` | Orders API v2 create |
| `capturePayPalOrder(Request)` | capture intent |
| `verifyWebhookSignature(Request)` | Stripe signature check |
| `retrieveStripeSession(sessionId)` | session retrieval |

Mock mode: fake session ID/URL (Stripe), fake `COMPLETED` capture (PayPal) — enables offline testing. Credentials: admin Settings (DB) overriding `.env`/`config/services.php`.

### `PriceCalculator` (51L)

Pure pricing: subtotal → discount (coupon) → tax → shipping (free threshold) → total. Unit-tested (`tests/Unit/Services/PriceCalculatorTest.php`).

### `ExceptionTracker` (54L)

Hooked into `reportable()` (AppServiceProvider). Captures: class, message, 50-frame stack trace, file:line, method/URL/IP, authenticated user, environment → `app_exceptions` table. **Crash-safe**: re-entrancy guard + silent catch — cannot break the app. Pruned by `exceptions:prune --days=30` (weekly).

### `KafkaWorkerManager` (248L)

Supervisor-from-code. State dir `storage/kafka/` (pidfiles + logs). `workers()` / `start()` / `stop()` / `isRunning()` / `watch()` (restart dead workers, runs via scheduler every minute). `resolvePhp()` finds rdkafka-capable PHP binary; `phpHasRdkafka()` probes extension. Worker set: 4 consumers + `kafka:dispatch-loop` (outbox dispatcher).

---

## 9. Kafka subsystem

> Full walkthrough in **KAFKA.md** (21KB): outbox lifecycle, per-producer/consumer detail, delivery guarantees, failure scenarios, ops runbook.

### Envelope (`EventEnvelope`)

```json
{
  "event_type":  "order.placed",
  "event_id":    "uuid-v4",
  "occurred_at": "2026-08-10T12:00:00+00:00",
  "key":         "42",
  "data":        { }
}
```

`event_id` → idempotency. `key` → partition (per-user/order/payment) → ordering guarantee per key. `make()` / `toArray()` / `fromArray()` with safe defaults.

### Topics (`KafkaTopics`)

| Constant | Topic | Partitions key |
|---|---|---|
| `ACTIVITY_LOGS` | `user-activity-logs` | user_id |
| `ORDER_EVENTS` | `order-events` | order_id |
| `PAYMENT_EVENTS` | `payment-events` | order/payment id |
| `PAYMENT_EVENTS_RETRY` | `payment-events-retry` | preserved |
| `PAYMENT_EVENTS_DLQ` | `payment-events-dlq` | preserved |

### Transactional outbox (`Outbox` + `outbox_messages`)

**Record side** — `Outbox::record(topic, eventType, data, key)`: creates `OutboxMessage` row (status `pending`, attempts 0). MUST be called inside the business `DB::transaction` → rollback = no ghost event.

**Dispatch side** — `Outbox::dispatch(limit=500)` (constant `MAX_ATTEMPTS=5`, `MAX_BACKOFF_MINUTES=30`):

1. Select `pending` rows where `available_at IS NULL OR <= now()`, order by id, limit.
2. **CAS claim**: `UPDATE ... SET status='processing' WHERE id=? AND status='pending'` — 0 rows affected → skip (concurrent dispatchers never double-send).
3. Publish via `KafkaEventPublisher::publish()` → `status='sent', sent_at=now()`.
4. On `Throwable`: `attempts+1`. If `>= 5` → `status='failed'` (manual review, terminal). Else → back to `pending`, `available_at = now + min(30, 2^(attempts-1))` minutes.

Triggers: `outbox:dispatch` (scheduled every minute in prod + manual catch-up), `kafka:dispatch-loop` (continuous under watchdog).

### Producers (event types)

| Source | Event | Topic | Payload highlights |
|---|---|---|---|
| `UserActivityLog::record()` | `activity_log.recorded` | user-activity-logs | user_id, type, description, data, ip, user_agent, created_at |
| `OrderService::placeOrder()` | `order.placed` | order-events | order_id, order_number, total, user_*, payment_*, low_stock[] |
| `Order::transitionStatus()` | `order.status_changed` | order-events | old_status, new_status, actor_user_id |
| `PaymentController@handleWebhook` | `payment.confirmed` / `payment.failed` | payment-events | session_id / provider_reference |

### Consumers (`kafka:consume {worker}` registry in KafkaConsumeCommand)

| Worker | Topics | Group | Handler | Action |
|---|---|---|---|---|
| `activity-logs` | user-activity-logs | `activity-log-writer` | ActivityLogHandler | persist row to `user_activity_logs` |
| `order-notifications` | order-events | `order-notifications` | OrderNotificationsHandler | emails (OrderConfirmation, OrderStatusChanged, NewOrderNotification) + broadcasts + LowStockAlert |
| `order-analytics` | order-events | `order-analytics` | OrderAnalyticsHandler | analytics activity rows |
| `payments` | payment-events + payment-events-retry | `payment-processor` | PaymentEventProcessor | see below |

All: `withManualCommit()` (at-least-once). Same topic, different groups = independent fan-out (notifications ≠ analytics).

### `PaymentEventProcessor` — idempotency + retry + DLQ (`MAX_ATTEMPTS=3`)

1. Parse envelope, read `data.attempts` (default 0).
2. **Claim**: insert `processed_payment_events(event_id, event_type)` — unique index. Duplicate (`QueryException` codes 23000/1062/19/23505/2601/1555 or "unique" in msg) → already processed → commit + return.
3. `process()`: `match(event_type)`:
   - `payment.confirmed` → `PaymentService::handleCheckoutComplete(session_id)`
   - `payment.failed` → `PaymentService::handlePaymentFailed(provider_reference)`
4. On `Throwable`: **release claim** (delete row). If `attempts < 2` → publish to `payment-events-retry` with `attempts+1` + `error`. Else → publish to `payment-events-dlq` (manual inspection, no consumer).
5. `finally`: `$consumer->commit($message)` — always commits (retries flow via topics, not redelivery).

### Delivery guarantees

- **Producer → broker:** at-least-once (outbox row survives until `sent`; CAS prevents dupes).
- **Broker → consumer:** at-least-once (manual offset commit).
- **Net effect:** consumers MUST be idempotent (payments: unique claim; others: upsert/natural idempotency).

### Config (`config/kafka.php` + env)

| Env | Default | Notes |
|---|---|---|
| `KAFKA_BROKERS` | `localhost:9092` | compose: `kafka:29092` |
| `KAFKA_CONSUMER_GROUP_ID` | `group` | workers override with own groups |
| `KAFKA_OFFSET_RESET` | `latest` (lib default; README says `earliest` recommended) | |
| `KAFKA_AUTO_COMMIT` | `false` | manual commit |
| `KAFKA_SECURITY_PROTOCOL` / SASL | PLAINTEXT | |

**rdkafka extension**: not bundled with system PHP. Built into `~/.local`; use `bin/php` wrapper so `php artisan` / `php composer` / `php vendor/bin/phpunit` resolve it. `KafkaWorkerManager::resolvePhp()` auto-detects at runtime. CI installs `librdkafka-dev` + ext.

### Kafka testing strategy

Feature tests never touch a real broker:
1. Producers write to outbox table (as normal).
2. Test calls `dispatchOutbox()` → delivers pending rows to `Kafka::fake()`.
3. `Tests\Support\InteractsWithKafka` trait routes captured messages through REAL consumer handlers: `drainActivityLogs()`, `drainOrderEvents()`, `drainPaymentEvents()`.
→ Full pipeline exercised end-to-end. Files: `tests/Feature/Kafka/{ActivityLogKafkaTest, OrderEventsKafkaTest, OutboxTest, PaymentEventsKafkaTest}.php`. Support: `TestKafkaConsumer.php`.

---

## 10. Realtime notifications

Two fully separate scopes:

| | Client | Admin |
|---|---|---|
| Broadcast event | `ClientNotificationBroadcast` | `AdminNotificationBroadcast` |
| Channel | `App.Models.User.{id}` (self only) | `admin.notifications` (`admin.access` perm) |
| Persistence | Laravel `notifications` table via `$user->notify()` | `admin_notifications` + `admin_notification_user` pivot |
| Unread calc | `unreadNotifications()->count()` | count of all NOT IN pivot reads |
| UI | NotificationBell in ShopLayout | bell in AdminLayout |
| Store | Pinia `notificationStore` | same |

Both implement `ShouldBroadcast` → queued; a `queue:work` worker delivers them.

Env: `BROADCAST_CONNECTION=reverb`, `QUEUE_CONNECTION=database`, `REVERB_{HOST,PORT,SCHEME}` (server-to-server), `VITE_REVERB_{HOST,PORT,SCHEME}`, `VITE_REVERB_APP_KEY` (dev only).

Smoke test: `php artisan notify:test {userId}` (client, ephemeral no-DB) / `--admin`.

---

## 11. Payments

| Provider | API | Mock mode | Webhooks |
|---|---|---|---|
| Stripe | Checkout Sessions (card) | fake session ID/URL | `checkout.session.completed`, `payment_intent.payment_failed`; signature-verified |
| PayPal | Orders API v2 (capture intent) | fake `COMPLETED` capture | return/cancel URL handling (`paypal.capture`, `paypal.cancel`) |
| Offline | manual admin confirmation | n/a | none — admin sets payment status |

Flow: checkout → `POST api/payments/create-session` → `PaymentService::processCheckout` → redirect provider → webhook/return → `handleWebhook` → outbox `payment.confirmed|failed` → PaymentEventProcessor → `handleCheckoutComplete` (Payment→Paid, Order status transitions, confirmation email/broadcast).

Retry: `POST api/payments/{order}/retry` — max 3 attempts, status back to Pending. Guards: `isOrderAlreadyPaid`, `isOrderExpired`, `validateItemStock`.

Cashier tables (subscriptions/customers/subscription_items + meters) exist via `laravel/cashier` — Stripe billing scaffolding, lightly used.

---

## 12. Admin panel (Vue pages under `Pages/Admin/`)

`Dashboard.vue` (stats + 7-day ApexCharts + recent orders) · `Products/` (Index/Create/Edit/Show — image upload, WebP) · `Orders/` (Index filter by status, Show + status update) · `Categories/` (hierarchy CRUD) · `Coupons/` · `Users/` (Index/Create/Edit/Show + `Roles/` matrix UI) · `Reviews/` (approve/reject/delete) · `Settings/` (shipping/tax/payment creds) · `ActivityLogs/` (filter + `/data` AJAX) · `Exceptions/` (search, class filter, date range, detail modal, "Throw test exception" button)

Permission-gated rendering via `usePermission()` composable reading Inertia shared props.

---

## 13. Frontend detail (`resources/js`)

### Stores (Pinia)

| Store | State |
|---|---|
| `cart.js` | session-cart items, coupon, totals (synced to `/api/cart/*`) |
| `wishlist.js` | wishlist items + avg rating/count |
| `notificationStore.js` | unread counts, list, Echo subscription |
| `theme.js` | dark/light, system preference, localStorage |
| `reviews.js` | product review state |

### Components (10 reusable)

`LazyImage` · `Dropdown` · `Pagination` · `ConfirmModal` · `StarRating` · `ProductReviews` · `NotificationBell` · `Notifications` (toast stack — success green / error red) · `ThemeToggle` · `Link`

### Composables / helpers

- `usePermission(key)` — perm check from `auth.user.permissions`
- `useNotification()` — ephemeral toast push, auto-dismiss
- `helpers/format.js` — price/date formatting

### Layouts

`ShopLayout.vue` · `AdminLayout.vue` — both include **flash→toast bridge**: deep-watch `page.props`, push `flash.success/error` into Notifications.vue.

### Pages (53)

`Welcome` · `Shop/{Index,Product,Cart,Wishlist}` · `Checkout/{Index,Success}` · `Contact/Index` · `Auth/{Login,Register,ForgotPassword,ResetPassword,VerifyEmail}` · `User/{Addresses/Index, Orders/Index, Orders/Show}` · `Admin/*` (see §12)

### Infra

- `app.js`: createInertiaApp + resolvePageComponent + Pinia + Ziggy route()
- `bootstrap.js`: Axios CSRF
- `ziggy.js`: route() bridge
- Dark mode: Tailwind class-based; `ThemeToggle` persists to localStorage

---

## 14. Security

- **Auth**: Sanctum session-based; `MustVerifyEmail` enforced for sensitive ops; password reset flow
- **CSRF**: meta tag + Axios default header; broadcasting-auth exempted via `PreventRequestForgery`
- **RBAC**: Spatie; 32 permissions (`admin.access`, `dashboard.view`, `products.{read,create,update,delete}`, `products.images.delete`, `reviews.{read,update,delete}`, `orders.{read,update}`, `categories.*`, `users.*`, `roles.*`, `settings.{read,update}`, `coupons.*`, `activity-logs.read`, `exceptions.read`); roles `admin` (all) / `client` (none) — lowercase is canonical across app code, seeders and tests; system roles locked from edit/delete
- **Route gates**: `AdminOnly` middleware + per-route `->can()` on every admin route
- **Rate limits**: API 60/min · login 5/min · register 3/min · password reset 3/min · checkout 10/min
- **Payments**: webhook signature verification; credentials from DB Settings (admin-managed) with `.env` fallback
- **Input**: 21 FormRequests; server-side price recalculation (never trust client totals)
- **Proxies**: trusted proxy config for AWS ELB (Railway)
- Default admin `admin@admin.com`/`password` — dev convenience, documented in README

---

## 15. Monitoring & observability

### Laravel Pulse

- Dashboard `/pulse` (perm `admin.access`): servers (CPU/mem/disk), app usage, queues, cache, slow queries, exceptions, slow requests/jobs/outgoing requests
- DB driver: `pulse_entries` / `pulse_aggregates` (migration `2026_08_06_065119`)
- `pulse:check` every minute (scheduler); `php artisan schedule:work` runs in Docker
- Period filter 1h/6h/24h/7d (custom header tabs)
- `SLOW_DEMO=true` → dashboard runs 3 deliberately bad queries (`ORDER BY RAND()`, `GROUP BY SUBSTRING(...)`, `REGEXP ... LIKE '%bot%'`) against `user_activity_logs`; seed with `SlowDemoSeeder` (500k rows, `SLOW_DEMO_ROWS`), tagged `data.demo=true` for cleanup
- `PULSE_ENABLED` master switch; `PULSE_PATH=pulse`

### Exception tracking

`reportable()` → `ExceptionTracker` → `app_exceptions` (crash-safe). Admin page `/admin/exceptions` (perm `exceptions.read`): search, class filter, date range, detail modal w/ full trace + copy-to-clipboard, "Throw test exception" demo button. Prune weekly.

### Activity log

25+ event types via `UserActivityLog::record()` → outbox → Kafka → `ActivityLogHandler` → table. Admin filterable viewer at `/admin/activity-logs` (+ `/data` AJAX endpoint), 50/page, date-range filter.

---

## 16. Testing

### Backend (PHPUnit 12) — `tests/Feature/` (~50 files)

- `Api/` — Cart, Order, Product, ProductReview, Settings, ActivityLogRecording
- `Admin/` — ActivityLog(+Recording), Dashboard, Order, Product, Review(+Admin), Settings(+Admin), User
- `Kafka/` — ActivityLogKafka, OrderEventsKafka, Outbox, PaymentEventsKafka
- `Notifications/` — LowStockAlert, NewOrderNotification, NewUserRegistered
- `Acceptance/` — AdminProductAcceptance, CheckoutAcceptance
- Root — Auth, Address, CategoryAdmin, CouponAdmin, Contact, ExceptionCapture, Newsletter, Order, Payment, PayPalIntegration, StripeIntegration, ProductAdminShow, ProductImageProcessing, Pulse, RateLimiting, Review, UserAdminShow
- `Unit/Services/PriceCalculatorTest.php`
- `tests/TestCase.php` base; `tests/DuskTestCase.php` + `Browser/` (Dusk stubs)

### Frontend (Vitest + happy-dom)

`tests/frontend/`: AdminProductCreate, CheckoutIndex, ProductReviews, StarRating + `setup.js`. Config `vitest.config.js`.

### CI (`.github/workflows/ci.yml`)

- **backend**: PHP 8.4 (sqlite, imagick, rdkafka ext via `libmagickwand-dev libwebp-dev librdkafka-dev`) · composer cache · `npm ci` + `npm run build` · `php vendor/bin/phpunit`
- **frontend**: Node 22 · `npx vitest run`
- Triggers: push/PR → main, master, development

Run locally:

```bash
php vendor/bin/phpunit tests/Feature/
php vendor/bin/phpunit tests/Feature/Api/ProductReviewTest.php
npx vitest run tests/frontend/
```

---

## 17. Deployment

### Docker

- **Dockerfile** → FrankenPHP/Caddy, port 8080 (`$PORT` for Railway), APP_KEY auto-gen (`docker-start.sh`)
- **Caddyfile** / Caddyfile.local
- **docker-compose.yml** services:

| Service | Image/Build | Ports | Notes |
|---|---|---|---|
| `app` | build ./Dockerfile | 8090→8080 | full env (DB/Reverb/Kafka), volumes app_storage, app_public_uploads |
| `reverb` | same image | 8081 | `reverb:start --host=0.0.0.0` |
| `kafka` | apache/kafka:3.9.1 | 9092 | KRaft single-node (broker+controller), auto-create topics, healthcheck |
| `kafka-ui` | provectuslabs/kafka-ui | 8082 | UI for local clusters |
| `db` | mysql:8.0 | 3307→3306 | max-connections=500, healthcheck mysqladmin ping |

Volumes: `db_data`, `kafka_data`, `app_storage`, `app_public_uploads`.

### Railway (production)

FrankenPHP on `$PORT`; auto-generates APP_KEY; env from dashboard. Live: `demo-project-production-8ced.up.railway.app`.

### Key env vars (`.env.example`)

`APP_ENV/APP_KEY/APP_URL` · `DB_{CONNECTION,HOST,DATABASE,USERNAME,PASSWORD}` · `SESSION_DRIVER=database` · `CACHE_STORE=database` · `QUEUE_CONNECTION=database` · `BROADCAST_CONNECTION=reverb` · `REVERB_{APP_ID,APP_KEY,APP_SECRET,HOST,PORT,SCHEME}` + `VITE_REVERB_*` · `STRIPE_{KEY,SECRET}` · `PAYPAL_{CLIENT_ID,SECRET}` · `KAFKA_{BROKERS,CONSUMER_GROUP_ID,OFFSET_RESET,AUTO_COMMIT}` · `KAFKA_MANAGED_WORKERS` · `SLOW_DEMO`/`SLOW_DEMO_ROWS` · `PULSE_{ENABLED,PATH}`

### Dev workflow

```bash
composer setup    # install + .env + key + migrate + npm + build
composer dev      # concurrently: serve + queue:listen + pail + vite
composer test     # config:clear + artisan test
```

---

## 18. Artisan command reference

| Command | Purpose |
|---|---|
| `kafka:consume {activity-logs\|order-notifications\|order-analytics\|payments}` | long-running consumer (manual commit) |
| `kafka:produce --topic=...` | publish smoke-test message |
| `kafka:setup` | create topics |
| `kafka:workers {start,stop,watch,status,...}` | fleet manager (pidfiles in storage/kafka) |
| `kafka:dispatch-loop` | continuous outbox dispatcher |
| `outbox:dispatch {--limit=500}` | one-shot outbox delivery |
| `notify:test {id} {--admin}` | ephemeral notification test |
| `exceptions:prune {--days=30}` | delete old app_exceptions |
| `pulse:check` / `pulse:clear --force` | Pulse aggregation / wipe |
| `db:seed --class=SlowDemoSeeder --force` | 500k rows for slow-query demo |

---

## 19. Invariants & patterns (read before changing code)

1. **Outbox = only path to Kafka** for business events. Never `Kafka::publish()` directly from models/services (exception: PaymentEventProcessor → retry/DLQ topics, already-async path). Call `Outbox::record()` INSIDE the DB transaction.
2. **Idempotency everywhere**: `event_id` UUID in every envelope; payments claim via `processed_payment_events` unique insert (release claim on failure so retry can re-claim).
3. **Stock**: decrement in `OrderService::placeOrder` txn; auto-restore in `Order::transitionStatus()` on `Cancelled` — covers ALL cancellation paths (admin, payment fail, PayPal cancel). Do not add status writes that bypass `transitionStatus()`.
4. **Server-side pricing**: checkout totals recomputed from DB prices + Setting rates. Client totals are hints only.
5. **Enum state machine**: statuses are backed enums with validated transitions. Invalid → `InvalidStateTransitionException` → flash error → toast (never 500).
6. **Thin controllers**: validation in FormRequests (21), business logic in Services. Controllers only orchestrate + catch.
7. **N+1 discipline**: preload before loops (Product in placeOrder, `withAvg/withCount` wishlist, `loadAncestors` category, `with('user')` admin orders).
8. **Crash-safe telemetry**: ExceptionTracker + outbox dispatch swallow their own errors — telemetry must never break commerce flows.
9. **Queue = database**: broadcast events use `ShouldBroadcast`, delivered by a `queue:work` worker. Redis/SQS is the next step at higher throughput.
10. **Two notification systems**: client (Laravel notifications, per-user channel) vs admin (single row + broadcast, pivot-on-read). Keep separate.
11. **At-least-once everywhere**: consumers must tolerate duplicates (commit always in `finally` for payments; retries re-published as new messages).
12. **rdkafka is external**: local PHP lacks ext — use `bin/php` wrapper; `KafkaWorkerManager` probes for a capable binary at runtime.
13. **Session cart**: guests supported via `session_id`; cart cleared server-side after order placement.
14. **Permission checks twice**: middleware (`AdminOnly`) + route `->can()` + Vue `usePermission()` for UI. Defense in depth.

---

## 20. Docs map

| File | Content |
|---|---|
| `README.md` | project overview: architecture, design decisions, features, setup, known tradeoffs |
| `KAFKA.md` | Kafka deep dive: outbox, every producer/consumer, delivery guarantees, failure scenarios, ops runbook |
| `CHANGELOG.md` | refactoring history |
| `docs/kafka-migration-summary.json` | Kafka migration artifact |
| `LICENSE` | MIT |
| `Makefile` | dev/infra convenience targets (`make help`) |
| `CV_BULLETS.md` | resume-ready bullets + interview cheat-sheet |
| `CODEBASE_OVERVIEW.md` | this file |
