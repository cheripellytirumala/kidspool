# Push notifications — setup

Ride notifications reach phones in two ways:

| | Works today | What it needs |
|---|---|---|
| **In-app** — the app checks `get_my_notifications` every 30 s while it's open and shows a banner plus a notification in the tray. | Yes | Nothing. |
| **Push (FCM)** — sent the moment something happens, even when the app is closed. | After steps 1–5 below | Firebase project, config files, APNs key, two Edge Function secrets. |

## What's already done on the server (2026-12-01)

- `push_tokens` table + `register_push_token` / `unregister_push_token`
  (`2026-11-10_push_tokens.sql`). The app registers each phone on Home.
- Database triggers decide who gets which push and send it through `pg_net`
  (`2026-12-01_push_notifications.sql`) — no Database Webhook to set up:

  | Who | When | Kind |
  |---|---|---|
  | Member who asked | a driver offered | `offer_received` |
  | | ride started / driver at pick-up / arrived | `ride_started` / `driver_at_pickup` / `ride_arrived` |
  | | the driver dropped out / cancelled on the way | `driver_cancelled` / `ride_cancelled` |
  | **Ride Partner** | new ride request | `ride_request` |
  | | **offer accepted** (ride booked) | `drive_booked` |
  | | **member cancelled** before the ride | `drive_cancelled` |
  | | offer declined / member chose someone else | `offer_declined` |
  | | member cancelled on the way | `ride_cancelled` |

- Vault secrets `ride_push_url` and `ride_push_secret` (read by the triggers).
- Edge Function `send-ride-push` deployed (no JWT check; it checks the
  `x-webhook-secret` header instead).

Until the steps below are done, the function answers `401` / `fcm_not_configured`
and nothing else changes: the in-app notifications keep working.

---

## 1. Firebase project

1. <https://console.firebase.google.com> → **Add project**.
2. Add an **Android app** with package **`com.nfc.ridehuddleai`** and an **iOS
   app** with bundle id **`com.nfc.kidpool`**.

## 2. Config files in the app

```sh
dart pub global activate flutterfire_cli
flutterfire configure            # pick the project, platforms Android + iOS
```

This adds `android/app/google-services.json` and
`ios/Runner/GoogleService-Info.plist` (the Android build applies the Google
Services plugin automatically once the file is there). The app calls
`Firebase.initializeApp()` without options, so `lib/firebase_options.dart` isn't
needed. Then on a Mac: `cd ios && pod install`.

## 3. iOS: capabilities and APNs key

1. Xcode → Runner target → **Signing & Capabilities** → **+ Push Notifications**
   and **+ Background Modes → Remote notifications**.
2. Apple Developer → **Keys → +** → enable **APNs** → download the `.p8`
   (once only); note the Key ID and Team ID.
3. Firebase → Project settings → **Cloud Messaging** → Apple app → **APNs
   Authentication Key → Upload**.

## 4. Edge Function secrets

Supabase dashboard → **Edge Functions → Secrets** (project
`cojraqxramlirnepncrd`) → add:

| Name | Value |
|---|---|
| `RIDE_PUSH_WEBHOOK_SECRET` | The value of the vault secret `ride_push_secret`. Read it in the SQL editor: `select decrypted_secret from vault.decrypted_secrets where name = 'ride_push_secret';` |
| `FCM_SERVICE_ACCOUNT` | Firebase → Project settings → **Service accounts → Generate new private key** → paste the **whole JSON file**. |

Don't commit the service-account JSON.

## 5. Test

1. Build to a **real phone** (Android with Google Play, or an iPhone — the iOS
   simulator can't receive pushes).
2. Sign in, reach Home, allow notifications. Check the token:
   `select user_id, platform, updated_at from public.push_tokens;`
3. Put the app in the background and do a ride step from another account
   (ask for a ride, offer, accept, cancel, start…). The phone gets the push.
4. Tap it: the app opens the ride.
5. Delivery log: `select id, status_code, content from net._http_response order by id desc limit 20;`
   (`{"kind":…, "sent":1}` = delivered to FCM). Function logs: Supabase →
   Edge Functions → `send-ride-push` → Logs.

## Changing the secret

Run in the SQL editor, then set the same value as `RIDE_PUSH_WEBHOOK_SECRET`:

```sql
select vault.update_secret(id, '<new value>') from vault.secrets where name = 'ride_push_secret';
```
