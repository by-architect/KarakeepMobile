# Linkstow

**An open-source mobile client for [Karakeep](https://github.com/karakeep-app/karakeep)** —
the self-hostable "bookmark everything" app. Sign in to your own server (or
Karakeep Cloud) and read, sort and clean up your bookmarks from your phone.

> Linkstow is an independent, community project. It is **not affiliated with or
> endorsed by Karakeep** or Localhost Labs Ltd. "Karakeep" is used here only
> to say what the app works with.

<p align="center">
  <img src="docs/screenshots/favorites.png" alt="Favorites, with archived items hidden" width="260">
  &nbsp;&nbsp;
  <img src="docs/screenshots/settings.png" alt="Settings" width="260">
</p>

## Features

**Connect**
- Any Karakeep server: self-hosted (LAN `http://`, private CAs) or Karakeep Cloud
- Checks the server before sign-in and shows its version
- Email + password, or an API key — the way in for SSO-only servers
- Custom request headers for servers behind Cloudflare Access, Authelia or
  another auth proxy
- Linkstow exchanges your password for an API key and keeps only the key
  in your phone’s secure storage

**Browse**
- Link-preview cards with image, title, description, site, every tag and date
- Tap a shortened link description to expand it. Tap it again to collapse it.
- Drawer with All / Favorites / Archived, your lists (nested, smart lists
  marked) and tags
- `unarchived / total` count on every list — Karakeep treats archived as
  read, so this is your unread count
- "Show archived" filter, remembered along with the last opened list
- Search with Karakeep's query language, limited to the open list or tag,
  with tappable syntax examples
- Create tags and manage nested manual and smart lists from the drawer
- Subscribe to RSS and Atom feeds from **Add** and group posts in smart lists
- Choose **Add group** in the drawer to combine lists and tags in one feed.
  A bookmark appears once if it belongs to several of your selections. Use the
  pencil to edit or delete the group. Your lists and tags stay in place.
- In a list, open **Filter → Prevent duplicate links** to change the default.
  Linkstow blocks additions and hides repeats only when the full web address
  and tag set match. Tag order doesn’t matter. Existing bookmarks stay on
  the server and still count toward the list total.
- Linkstow remembers groups and each list’s duplicate setting for your
  account on this device.

**Read**
- In-app viewer: the live page or Karakeep's saved **Reader** article
- Full-screen playback for public Facebook and Instagram reels, YouTube
  videos and Shorts, Reddit videos, direct video links and videos saved
  by Karakeep
- Swipe through photos in supported Instagram and Reddit galleries and
  pinch to zoom
- Download individual photos, videos and PDFs to a folder you choose
- Browse photos and videos in **Reels** with optional auto-archive
- Remember your preferred view and lock the app in portrait or landscape
- Swipe left/right for the next/previous bookmark
- Toolbar: lists, favorite, share, open in browser, archive, delete, tags,
  copy link
- Archiving while archived items are hidden moves straight to the next one

**Act fast**
- Swipe actions on cards — pick what right and left swipes do: favorite,
  archive, add to list, add tag, delete
- Undo on every action; deletes are only sent to the server once the Undo
  window has passed
- Optional "Ask before deleting"
- Optional removal of bookmarks for deleted social posts, with separate
  switches for lists, tags and archived bookmarks

## Requirements

- A Karakeep server. Developed against **0.33.x**.
- Android. iOS builds from the same code but hasn't been tested on a device
  yet.

## Download

<a href="https://fdroid.byarchitect.org/fdroid/repo?fingerprint=50941BDAC56B056A520ABFA3FC7DAAB789DEE5B83B295DA54A1961C7BC8A91C9"><img src="docs/readme/fdroid-byarchitect-qr.svg" alt="QR code that adds the ByArchitect repository to F-Droid" width="170" align="right"></a>

<p>
  <a href="https://play.google.com/store/apps/details?id=com.byarchitect.linkstow"><img alt="Get it on Google Play" src="docs/readme/badge-google-play.png" height="80"></a>
  <a href="https://f-droid.org/packages/com.byarchitect.linkstow/"><img alt="Get it on F-Droid" src="docs/readme/badge-fdroid.png" height="80"></a>
  <br>
  <a href="https://fdroid.byarchitect.org/fdroid/repo?fingerprint=50941BDAC56B056A520ABFA3FC7DAAB789DEE5B83B295DA54A1961C7BC8A91C9"><img alt="Get it from the ByArchitect F-Droid repository" src="docs/readme/badge-fdroid-byarchitect.png" height="80"></a>
  <a href="https://github.com/by-architect/KarakeepMobile/releases/latest"><img alt="Get it on GitHub" src="docs/readme/badge-github.png" height="80"></a>
</p>

- **[Google Play](https://play.google.com/store/apps/details?id=com.byarchitect.linkstow)**
- **[F-Droid](https://f-droid.org/packages/com.byarchitect.linkstow/)** — just
  accepted; the page goes live once F-Droid has built the app.
- **[ByArchitect F-Droid repository](https://fdroid.byarchitect.org/fdroid/repo?fingerprint=50941BDAC56B056A520ABFA3FC7DAAB789DEE5B83B295DA54A1961C7BC8A91C9)**
  — new versions arrive here first. Open the link on your phone, or in
  F-Droid go to **Repositories**, tap **+** and scan the QR code, then search for
  Linkstow.
- **APK:** download `linkstow-<version>-arm64-v8a.apk` from the
  [latest release](https://github.com/by-architect/KarakeepMobile/releases/latest)
  (`armeabi-v7a` for older 32-bit phones). It doesn't update itself.

F-Droid, the ByArchitect repository and the GitHub APKs are signed with the
same key, so they update each other. Google signs the Play version with its
own key, so switching between Play and the others means uninstalling first.

## Getting started

1. Enter your server address — `keep.example.com`, `http://192.168.1.20:3000`,
   or tap **Karakeep Cloud**. Add custom headers under **Advanced** if a proxy
   sits in front of it.
2. Sign in with **Email & password**, or switch to **API key** and paste a key
   from Karakeep's web UI → Settings → API Keys (needed if you sign in with
   SSO).

Tap **Email** or **Password** to see suggestions from your phone’s password
manager. Tap the key beside **Email** to request them again. Check the server
address before you tap **Sign in**. After a successful sign-in, your password
manager may offer to save or update the login.

Signing out removes the key from the phone. Karakeep doesn't let an API key
revoke itself, so revoke it on the web if you no longer need it.

### Organizing lists and groups

Open the left drawer and use the menu beside a list you own. **Add sublist**
starts a new list inside it. **Edit list** lets you change its name, icon,
description or smart search. Choose another parent under **Inside** to move
the whole branch, or select **Top level** to take it out of its parent.
**Delete list** keeps the bookmarks and moves its immediate children to the
top level.

Tap a list name to open it or the arrow to collapse or expand its children.
The drawer remembers collapsed branches for your account. Deeper lists show
their level so there is still room for names and counts. All lists remain
available in pickers, including ones in a collapsed branch.

Use **Add group** to read several lists and tags together. Existing saved
groups and the last group you opened carry over automatically.

### Auto-remove deleted posts

Open **Settings → Auto-remove deleted posts** to turn on **Lists**,
**Tags** or **Archived**. All three start off. Linkstow remembers your
choices for this account on this device.

Every switch that applies to a bookmark must be on. For example, turn on
**Tags** alone to clean up tagged links outside lists and the archive.
A tagged link in a list needs both **Tags** and **Lists**. If it is also
archived, it needs all three. Favorites and links with none of these
categories always stay.

While the home feed is open, Linkstow checks loaded posts one at a time
with Reddit, Facebook, Instagram and YouTube. It skips uncertain results,
including sign-in pages, failed requests and ordinary “not found” pages.
Some sites hide the reason a post is unavailable, so those links stay too.

When the site confirms removal, you have eight seconds to tap **Undo**
before Linkstow deletes the **whole bookmark** from Karakeep, including
every list and tag. The manual delete prompt does not apply. Leaving the
feed during that window cancels the deletion. To protect a bookmark from
future checks, add it to Favorites.

### Subscribing to a feed

Choose **Add → Add RSS feed**, enter a unique name and the RSS or Atom
feed address, then tap **Subscribe**. Karakeep saves posts as bookmarks.
Linkstow requests the first import right away. Karakeep checks for updates
hourly, even when the app is closed. Pull down to refresh after the import.

- **Create a smart list** is on by default. Tap **Open list** after saving
  or find the list in the drawer. A feed called Tech News uses the search
  `feed:"Tech News"`. If you rename the feed, update the list query too.
- **Import categories as tags** adds the publisher’s categories to each
  bookmark. Leave it off if you prefer to use your own tags.

Subscriptions belong to your account. Adding one while viewing a list or
tag leaves that list or tag unchanged. To pause, edit or remove a feed,
open **Settings → RSS Feeds** in Karakeep on the web. Deleting a smart
list alone leaves the subscription active.

### Watching videos and viewing photos

With **In-app viewer** and **Browser** selected, Linkstow checks for media
when you open a bookmark. It uses Karakeep's saved video when available.
Otherwise it streams from the site. Direct image links open as photos.

The screen stays awake while a video plays. The speaker button mutes or
unmutes the player. Linkstow remembers your choice on this device.

Swipe or tap the arrows to move between pictures in a gallery. Pinch to
zoom in, then drag to move around that picture. Zoom back out to swipe to
the next one. In a mixed gallery, only the current video plays.

Tap **Exit full screen** to see the bookmark actions. Tap the title to
choose **Media**, **Browser** for the original post or **Reader** for the
saved article. Some sites require sign-in or restrict playback. If a post
cannot be shown as media, use **View original** or **Open in browser**.

### Reels and orientation

New installs open photos and videos in **Reels**. Tap the arrow next to
the full-screen button, or hold the button, to choose **Standard view**,
**Full screen** or **Reels**. Linkstow remembers the choice. You can also
switch Reels on or off in **Settings → Media and rotation**.

Reels starts on the bookmark you tapped and follows the order of your
list or search results. Swipe **up** for the next photo or video and
**down** for the previous one. Swipe sideways within a gallery. Press
**Back** once to return to the list or search results.

Use the buttons on the right to add the current bookmark to a list,
favorite it, archive it, change tags or share. **More** holds the
remaining actions.

**Auto-archive seen reels** is off by default. Turn it on in Settings to
archive the previous bookmark on your server when you swipe past loaded
media to another reel. Tap **Undo** to restore it. Zooming, moving between
gallery items and closing the viewer leave the bookmark unchanged.

The speaker button stays at the bottom right while watching a video.
For YouTube, bookmark actions sit below the player in portrait and beside
it in landscape. Tap a caption with a description to read it in full.

Tap the rotation button to switch between portrait and landscape. The
viewer keeps that orientation as you swipe between bookmarks. Closing the
viewer restores the app’s **System**, **Portrait** or **Landscape** setting.

### Downloading media

Tap **Download** in the viewer to save the current photo, video or PDF.
In a gallery, swipe to the item you want first. You can cancel while the
file downloads.

By default, your phone asks where to save each file. To save automatically,
open **Settings → Downloads → Download folder** and choose a folder. Turn
on **Ask every time** to pick a location for each download again. Linkstow
remembers the folder until you tap **Forget folder**. Clearing the cache
leaves your downloads in place.

The button stays available for embedded players and streams. Linkstow checks
for a saved copy in Karakeep or a public file and tells you when the site
only allows playback. Reddit's separate video file may lack the audio track
you hear when streaming.

For YouTube videos and Shorts, Linkstow checks Karakeep for a saved video
first. If needed, it asks YouTube for a public video with sound. When YouTube
provides separate compatible video and audio tracks, Linkstow combines them
into one MP4 on your phone. Some videos can play in the viewer even when
YouTube declines the download.

## Building from source

Linkstow is Flutter (Dart) with Riverpod. It builds with **stable Flutter
3.47.5**, pinned in [`apps/flutter/.fvmrc`](apps/flutter/.fvmrc) — the same
version F-Droid builds with.

```sh
cd apps/flutter
flutter pub get
flutter run                # on a connected device
flutter test               # unit + widget tests
flutter build apk --release
```

### Release signing

Release builds are signed only when a key is provided; otherwise the APK is
unsigned (F-Droid signs its own builds). Provide the key either way:

- **Locally:** copy `apps/flutter/android/key.properties.example` to
  `key.properties` (git-ignored) and fill it in.
- **CI:** set `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`,
  `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`.

An unsigned APK can't be installed, so use a debug build (`flutter run`) for
day-to-day testing. Never commit a keystore.

### Store listing and icons

The store listing that F-Droid and Google Play read lives in
[`fastlane/metadata/android/en-US/`](fastlane/metadata/android/en-US/):
title, descriptions, screenshots, and `changelogs/<versionCode>.txt` for each
release. Icons and store graphics are drawn by scripts:

```sh
python3 tool/generate_app_icon.py        # launcher icon artwork
dart run flutter_launcher_icons          # → Android/iOS icons
python3 tool/generate_store_graphics.py  # → store icon + feature graphic
```

## How it's built

- **Architecture:** MVVM in three layers — `data`, `domain`, `presentation` —
  per feature under `apps/flutter/lib/features/` (`auth`, `bookmarks`,
  `settings`), with shared pieces in `lib/core/`. See
  [`docs/architecture/`](docs/architecture/README.md) and the decision record
  [`docs/adr/0001`](docs/adr/0001-flutter-riverpod-rest-auth.md).
- **Karakeep API:** the public REST API (`/api/v1`) wherever it's enough. The
  internal tRPC API is used only where REST has no equivalent: password
  sign-in, server feature flags, list/tag feeds with the archive filter, and
  list counts. Details and findings are in
  [`docs/research/karakeep-server.md`](docs/research/karakeep-server.md).

```
apps/flutter/     the app
docs/             architecture, ADRs, research notes, screenshots
design/           design tokens and source assets
scripts/verify.sh one entry point for CI and local checks
```

## Roadmap

Ideas, roughly in order: save from the Android share sheet, highlights,
editing notes and titles, offline reading, multiple accounts, editing and
pausing RSS subscriptions, and a light theme.

## Contributing

Issues and pull requests are welcome. Please run `flutter analyze` and
`flutter test` in `apps/flutter` before opening a PR.

## License

[GPL-3.0](LICENSE). You may use, study, share and change Linkstow; if you
distribute a modified version, its source must be available under the same
license.

"Karakeep" is the name of the project Linkstow connects to and belongs to its
owners; Linkstow's own name and icon are separate.
