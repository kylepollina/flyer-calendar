# To do

## 1. Check in real use

These haven't been confirmed in real use yet.

- [ ] Open in Flyers link, clicked from Calendar
- [ ] Flyer's web link in Calendar notes is clickable
- [ ] View photo loads the original from Photos
- [ ] Stop and Resume during a real scan
- [ ] Trackpad swipe to delete
- [ ] Delete key
- [ ] Link confirmation before opening a flyer's link
- [ ] Menu bar popover
- [ ] Start at login, staying in the menu bar
- [ ] Icon in the Dock and Finder

## 2. Fix

- [ ] Editing an event in Flyers rewrites all its Calendar fields, which overwrites notes and end times changed in Calendar.
- [ ] Calendar changes to an event's end time don't sync back to Flyers.

## 3. Test with more flyers

- [ ] Add schedule-style flyers and a "Sundays 4-6pm" flyer to `samples/`, then check them with `flyers-check`.

## 4. iPhone and sync

How sync works is written at the top of `Sources/FlyersCore/Sync.swift`; the merge rules are tested in
`SyncTests.swift`, and `CloudSync.swift` carries the records through iCloud.

- [ ] iPhone: open an event from the `flyers://` link in Calendar, like the Mac.
- [ ] Share (Share menu on the Mac, Share extension on the iPhone).
- [ ] Push notifications on the Mac. It fetches when it comes to the front and before each scan for now.
- [ ] Sync spending, summed across devices, so the monthly limit covers both.
- [ ] Turn scanning on the phone on by default.
- [ ] Ask iOS for occasional background time with `BGProcessingTask`. It usually comes overnight while charging.
- [ ] Widgets.

## 5. Publish: free app, $3.99 once for sync

Goal: anyone can download Flyers and use it with nothing to set up, and pay once to sync between
their Mac and iPhone.

### Reading flyers without an API key
Pasting an Anthropic key is too much to ask, and Anthropic has no "sign in with Claude" for other
apps to bill against. `AppleIntelligenceReader` already reads flyers with Apple's Foundation Models;
the on-device model alone misses most dates, so it needs Apple's larger model on Private Cloud Compute.

- [ ] Ask Apple for the Private Cloud Compute entitlement at developer.apple.com/private-cloud-compute.
      The form still said "not enrolled in the Small Business Program" on Dec 12, the day after the
      approval email, and still did on Dec 14 with the right team (K9NSF24HZ7) signed in. Next: ask
      Developer Support at developer.apple.com/contact (Membership and Account).
- [ ] Once granted: add it to both entitlements files, run `flyers-check samples --apple` from a
      signed build, and compare with Claude. If it's close, make it the default.
- [ ] Settings: a "Read flyers with" choice, Apple Intelligence or Claude (your key). Hide the key
      and spending unless Claude is chosen.

### Paying for sync
- [ ] StoreKit 2 non-consumable "Sync", $3.99, one purchase for both apps (same bundle ID, so
      Universal Purchase). Restore Purchases in Settings.
- [ ] Without it: everything works on one device. With it: `CloudSync` turns on.
- [ ] Create the product in App Store Connect (yours), and a StoreKit configuration file for testing.

### Setup
- [ ] Setup in three steps: Calendar (choose or make one), Photos, then reading (Apple Intelligence
      with nothing to do, or Claude with a key, tucked under "Use your own Claude key").
- [ ] A Sync step at the end of setup that offers the purchase, skippable.
- [ ] Explain what happens to photos in one plain line during setup (they're read, then deleted
      from Photos with Flyers keeping a copy), with the toggle right there.

### App Store Connect business setup (yours)
- [ ] Developer account address: case 103020049308. Proof uploaded Nov 27, and replied to the case
      on Dec 14 so Apple picks it back up.
- [ ] EU Digital Services Act trader status: App Store Connect → Business → Complete Compliance
      Requirements. Selling the sync purchase in the EU makes you a trader, and Apple then shows
      your contact details (address, phone, email) on the EU App Store listing. A business
      address, phone and email that aren't your home ones avoid publishing those. Not declaring
      means Flyers can't be offered in the EU.

### Mac App Store
- [ ] App Sandbox for the Mac app (needed for the Mac App Store), with the data moved into the
      sandbox container on first launch.
- [ ] App Store listing, screenshots, privacy details (photos sent to Anthropic or Apple), and an
      update to the landing page in `docs/`, which still describes "Weekly schedules".

## 6. Later features

- [ ] Weekly digest notification
- [ ] Leave-by alerts
- [ ] Interests, to rank events by fit
- [ ] Learn from deleted events
- [ ] Deadline reminders, such as "RSVP by" and "tickets on sale"
- [ ] Conflict warnings
- [ ] Flyer wall view
- [ ] Siri
- [ ] Send an event to a friend

## Decisions

- Open-ended repeats go straight to the calendar, and unwanted ones get deleted by hand. Don't add a review step for them.
- Every event goes straight to the calendar, however many a flyer has. "Events from this photo" on an event's page lists them, with Delete All for a flyer that added too much.
- No server of our own for reading flyers.
