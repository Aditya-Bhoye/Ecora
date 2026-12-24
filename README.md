# Ecora 🌱

A marketplace mobile app for eco-friendly products (think Amazon/Flipkart, but green).
Sellers list products, an admin approves them, and buyers browse, buy and review.

- **Root folder (`lib/`, `android/`, `pubspec.yaml`)**: the Android app (Flutter 3.41, provider + go_router).
- **`supabase/`**: the whole backend.
  - `migrations/`: database, shop logic, emails
  - `functions/`: Edge Functions for Cashfree payments and emails
  - `tools/`: PC-side scripts for migrating, deploying and seeding the catalogue

There is **no server to run**. The app talks straight to Supabase.

## How it fits together

```
Flutter app ──Google sign-in──▶ Supabase Auth
     ├── supabase.rpc('…')  ─▶ Postgres functions: all shop logic + permission checks (auth.uid())
     ├── supabase.storage   ─▶ product-images bucket (seller uploads, public read)
     └── supabase.functions ─▶ Edge Functions: cashfree-create-order, cashfree-verify, cancel-order
Cashfree ──webhook──▶ cashfree-webhook  (confirms payments even if the app was closed)
Postgres triggers + pg_cron ─▶ email_outbox ─▶ send-emails (Gmail SMTP)
```

- **Locked tables:** they stay locked (Row Level Security on, no table policies). The app can only call the
  functions in [`supabase/migrations/002_shop_api.sql`](supabase/migrations/002_shop_api.sql), which check who is
  calling, exactly like a backend would.
- **Google is the only sign-in method.** Accounts from any other provider are rejected.
- **Admins** are the emails in the `app_admins` table (`ecora247@gmail.com` to start).
- **Sellers:** every new user starts as a buyer, and anyone can open a store from *Account → Sell on Ecora*. Their
  products go live only after an admin approves them.
- **Catalogue:** the "Ecora Official" store (the admin account) sells about 190 eco products across 8 categories, with
  real photos from Openverse (public domain where possible; CC BY photos are credited in the product description).
- **Payments:**
  - Cash on delivery always works.
  - Online payment (UPI / cards / netbanking via **Cashfree**) switches on as soon as the Cashfree keys are deployed.
- **Emails** (from ecora247@gmail.com):
  - order confirmation
  - shipped / delivered / cancelled (with refund note)
  - a "you left items in your cart" reminder after 6 hours of inactivity, once per cart change
- **First launch:** the app asks for location once (shown as "Delivering to *your city*", and used by "Use current
  location" in the address form), then Google sign-in.

## Features

| Buyer | Seller | Admin |
|---|---|---|
| Browse, search, filter by category / price / eco score | Seller dashboard (sales, active orders, stock alerts) | Stats dashboard (revenue, users, orders) |
| Product page with eco score, badges, certifications, reviews | Add/edit products with photos and eco attributes | Approve / reject / unlist products |
| Cart, Buy now, addresses, use current location | Live eco score preview | Activate/block users, verify sellers |
| Checkout with **Cashfree** (UPI/cards) or **Cash on delivery** | Orders received: confirm → ship → deliver | View all orders, cancel any order |
| Order tracking, cancel (auto-refund), retry payment, reviews, emails | | |

**Eco score (0–100)** is computed by the database from what the seller declares:
- recyclable +15, biodegradable +15, plastic-free +15, made locally +10
- certifications +10 each (max 30)
- carbon footprint: ≤1 kg +15, ≤5 kg +8

---

# Setup

Values you'll copy along the way are marked like **[A]**, **[B]**…

## 1. Supabase project

1. https://supabase.com → **New project**: name `ecora`, region **South Asia (Mumbai)**.
   Save the **database password** **[A]**.
2. **Project Settings → API Keys**. Copy:
   - Project URL **[B]**
   - Publishable key **[C]** (goes in the app)
   - Secret key **[D]** (only in `supabase/tools/.env`)
3. **Connect → Connection string → Session pooler**: copy the URI and put **[A]** in place of the password **[E]**.
   The pooler is free and works over IPv4.
4. **Authentication → Sign In / Providers**: turn **off** Email and Phone, and turn **on** Google (step 2.5).

## 2. Google Cloud Console (sign-in)

1. https://console.cloud.google.com → **New project** `Ecora`.
2. **Google Auth Platform** (OAuth consent screen) → Get started:
   - App name `Ecora`, Audience **External**.
   - Add test users until you click **Publish app**.
3. **Credentials → Create OAuth client ID → Web application**:
   - Redirect URI: `https://<project-ref>.supabase.co/auth/v1/callback`
   - Copy the **Client ID** **[F]** and **Client secret** **[G]**.
4. **Create OAuth client ID → Android**:
   - Package `com.example.ecora`.
   - SHA-1 of your debug key:
     ```powershell
     keytool -list -v -keystore "$env:USERPROFILE\.android\debug.keystore" -alias androiddebugkey -storepass android -keypass android
     ```
   - For release builds, add another Android client with the release/Play signing SHA-1.
5. **Supabase → Authentication → Providers → Google**: enable it, paste **[F]** as Client ID and **[G]** as secret.

## 3. Backend (one-time, from a PC)

Needs Node.js 20.19+. In `supabase/tools`:

```bash
npm install
cp .env.example .env      # fill DATABASE_URL [E], SUPABASE_URL [B], SUPABASE_SECRET_KEY [D]
npm run migrate           # creates tables, shop functions, email outbox, cron jobs
npm run seed:catalog      # ~190 products with real photos (re-run any time; it updates, never duplicates)
```

Then fill the rest of `.env` and deploy the Edge Functions:

| Variable | Where to get it |
|---|---|
| `SUPABASE_ACCESS_TOKEN` | Supabase Dashboard → avatar → Account preferences → Access Tokens |
| `GMAIL_USER` / `GMAIL_APP_PASSWORD` | ecora247@gmail.com → Google Account → Security → 2-Step Verification on → **App passwords** |
| `CASHFREE_APP_ID` / `CASHFREE_SECRET_KEY` / `CASHFREE_ENV` | Cashfree dashboard → Developers → API Keys (`sandbox` first, `production` later). Optional: without them the app offers COD only. |

```bash
npm run deploy
```

After deploying with Cashfree keys, add the webhook URL the script prints (`…/functions/v1/cashfree-webhook`) under
**Cashfree → Developers → Webhooks**.

Open `supabase/tools/catalog-report.html` after seeding to check every product photo. To change a photo, edit that
product's search phrase in `catalog.js`, remove its images, and re-run the seed.

## 4. Run the app

The public values (Supabase URL, publishable key **[C]**, Web client ID **[F]**) are in
[`lib/core/config.dart`](lib/core/config.dart). In PowerShell:

```powershell
cd E:\Eco
flutter run
```

That's all. No server, no `adb reverse`. Release APK: `flutter build apk --release` →
`build\app\outputs\flutter-apk\app-release.apk`.

**Cashfree sandbox test payment:** UPI ID `testsuccess@gocash`, or card `4111 1111 1111 1111` with any future
expiry, CVV `123`, OTP `111000`.

## Troubleshooting sign-in

| Symptom | Fix |
|---|---|
| Account picker closes immediately / "developer console is not set up correctly" | The Android OAuth client's package or SHA-1 doesn't match the build. Each signing key needs its own Android client. |
| "Google did not return an ID token" | `googleWebClientId` in `lib/core/config.dart` must be the **Web** client ID. |
| "Unacceptable audience in id_token" | The Web client ID in Supabase's Google provider doesn't match `googleWebClientId`. |
| "Access blocked: app has not completed verification" | Add the account as a test user, or **Publish app**. |
| "Please sign in with Google" | Someone signed in with another provider. Keep Email/Phone disabled in Supabase. |

## Going to production

- **Package name:** Google Play rejects `com.example.*`. Before publishing, change `applicationId`/`namespace` in
  `android/app/build.gradle.kts` (and the `MainActivity.kt` folder/package), and create a matching Android OAuth client.
- **Release signing:** create a release keystore and add its SHA-1 as another Android OAuth client.
- **Cashfree:** set `CASHFREE_ENV=production` with live keys (after KYC), run `npm run deploy`, and update the webhook.
- **Email volume:** Gmail sends about 500 emails a day. For more, switch `send-emails` to a provider like Resend with
  your own domain.

## Database API (what the app calls)

All are Postgres functions, called with `supabase.rpc(name, params)`; see `002_shop_api.sql`.

| Area | Functions |
|---|---|
| Account | `me`, `update_me`, `become_seller`, `add_address`, `remove_address` |
| Catalogue (public) | `list_categories`, `home_feed`, `list_products`, `get_product`, `product_meta`, `list_reviews`, `app_config` |
| Seller | `my_products`, `create_product`, `update_product`, `delete_product`, `seller_orders`, `update_order_status` |
| Cart & orders | `get_cart`, `cart_add`, `cart_set_qty`, `cart_remove`, `cart_clear`, `place_order`, `my_orders`, `get_order`, `cancel_order`, `add_review` |
| Admin | `admin_stats`, `admin_products`, `admin_set_product_status`, `admin_users`, `admin_update_user`, `admin_orders`, `admin_save_category`, `admin_delete_category` |
| Edge Functions only | `mark_order_paid`, `cancel_order_tx`, `claim_emails`, `finish_email`, `queue_cart_reminders` |

## Project structure

```
lib/                 Flutter app (run from the project root)
  core/              config, theme, Supabase API wrapper, Cashfree flow, formatting
  models/            Product, Order, User, Cart, Review...
  state/             AuthProvider (Google -> Supabase), CartProvider, LocationProvider
  router.dart        routes, location + sign-in gate, floating bottom bar
  screens/           tabs/ (Explore, Cart, Orders, Account), shop/, auth/, seller/, admin/
  widgets/           hero banners, product cards & rails, eco score, Ecora + Google logos
assets/              ecora_logo.png (in-app) + ecora_icon_full.png (app icon: dart run flutter_launcher_icons)
android/             Android project (package com.example.ecora)
supabase/
  migrations/        001 schema · 002 shop API · 003 emails + cron · 004 app config
  functions/         cashfree-create-order · cashfree-verify · cashfree-webhook · cancel-order · send-emails
  tools/             migrate.js · deploy.js · seed-catalog.js + catalog.js
```
