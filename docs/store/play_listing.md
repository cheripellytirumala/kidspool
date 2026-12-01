# Google Play store listing text

Copy into Play Console → **Grow users → Store presence → Main store listing**
(en-US). Fixes the "Metadata policy: insufficient description" rejection.

**App name and app label:** the app installs as **RideHuddleAI**
(`android:label` / `CFBundleDisplayName`). Use the same name for the store
listing, the Safety Standards page and the privacy policy: Play checks the
safety standards page against the listing name.

---

## App name (max 30 characters)

```
RideHuddleAI: Ride Sharing
```
(26 characters. Or just `RideHuddleAI`.)

## Short description (max 80 characters)

```
Share rides with verified members near you, for riders of any age.
```
(66 characters)

## Full description (max 4,000 characters)

```
RideHuddleAI helps people share rides with trusted, verified members nearby. The rider can be anyone: you, your kids, another adult or an older family member. Fewer cars on the road, and everyone gets where they need to go.

HOW IT WORKS
• Add the people who need rides (yourself, kids, adults or older family members) and the places they go: work, classes, activities, appointments and more.
• See families and members near you who go to the same places.
• Ask for a ride: choose who's riding, the pick-up and drop-off, the day and the time. Ask for just once or for several days, with an optional return trip.
• Send the request to members you choose, or post it in a ride group. A member who can help taps "I can help" and the ride is booked.
• Chat with other members in one-to-one ride chats or in ride groups.

FOLLOW EVERY RIDE
• When the driver starts the ride, you can follow the car live on the map.
• See when your rider is picked up and when they arrive.
• Ride summary at drop-off, with the time and route.
• Call or message the driver from the ride screen in one tap.

GIVE RIDES TOO
• Switch between "I get rides only" and "I get and give rides" at any time.
• Turn "Available" on when you're free to drive, so members know who can help.
• Drivers verify their driver's license before giving rides.
• Get a reminder 30 minutes before a ride you're driving.

BUILT FOR SAFETY
• Every account belongs to a verified adult (18+). Kids and other riders without an account are added by an adult responsible for them.
• Other members see only a first name, an approximate area and the places you share. Your exact address and phone number stay private until a ride is booked.
• An SOS button during rides alerts the other member and the RideHuddleAI team, with a prompt to call emergency services.
• Report or block any user from chats, group members and family cards. Reports go to the RideHuddleAI safety team.
• Delete your account and data at any time from Profile.

PRIVACY
RideHuddleAI uses your location to find members near you and, for the driver only, to share the car's position during an active ride, including in the background until drop-off. Location sharing stops when the ride ends. We never sell your data.

Accounts are for adults aged 18 and over. Riders can be any age.

Questions or feedback? Contact us at bowapps@nfcsolutionsusa.com.
Safety standards: https://kidspool-legal.netlify.app/child-safety/
Privacy policy: https://ridehuddleai.com/privacy/
```
(About 2,500 of 4,000 characters.)

---

## Before you resubmit

- [x] Contact email and policy links filled in. Both pages are public
      (checked: no login).
- [ ] Every claim above must be true in the build you submit:
      - live tracking, 30-minute reminder, SOS, report/block and delete
        account are in the app;
      - report/block needs `docs/backend/2026-11-16_reports_and_blocks.sql`
        applied on the server;
      - don't add "notifications when the app is closed" until push
        (Firebase) is set up.
- [ ] Graphics: 512×512 icon, 1024×500 feature graphic, 2–8 phone
      screenshots (see `store_deployment.md`).
- [ ] Category: **Maps & Navigation** or **Travel & Local**. Tags: carpool,
      ride sharing, commute.
- [ ] Save the listing, then **create a new release** (bump the build number
      in `pubspec.yaml`, e.g. `1.0.0+2`). Send it for review from
      **Publishing overview**.
