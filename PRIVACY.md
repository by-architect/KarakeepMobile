Privacy Policy for Linkstow

Effective date: December 30, 2026

Linkstow ("the app", "we") is an open-source mobile client for Karakeep, a bookmarking application. It is developed by by-architect and published under the GPL-3.0 license. Source code: https://github.com/by-architect/KarakeepMobile

Linkstow is an independent, community project. It is not affiliated with or endorsed by Karakeep or Localhost Labs Ltd.

Summary

We do not collect, store, sell, or share your personal data. Linkstow has no developer-run server, no accounts with us, no advertising, and no analytics. The app connects to your Karakeep server and to websites that provide bookmarked content.

Information the app handles

Linkstow stores your settings and sign-in details on your device and uses the Karakeep server you configure to manage your bookmarks. Opening a bookmark may also contact the websites described below.

Server address. The address of the Karakeep server you enter (self-hosted or Karakeep Cloud), stored on your device.
Sign-in credentials. If you sign in with email and password, the password is sent to your Karakeep server to obtain an API key and is not stored by the app. The API key (or an API key you paste in yourself) is kept in your device's secure storage. Signing out removes it from your device.
Custom request headers. If you add headers for a proxy in front of your server (for example Cloudflare Access or Authelia), they are stored on your device and sent only to your server.
Your bookmarks, lists, and tags. The app requests this content from your Karakeep server so it can display it and let you manage it. It is not sent to us.
Sharing from Android. Linkstow holds incoming text, links and file references in memory while you review them. When you tap Save, it sends the selected content to your Karakeep server. It copies each shared image or PDF into a temporary file in the app's cache for upload and removes the copy after the upload attempt.
Opening supported links. If you choose Linkstow as a link handler in Android, opening a supported link from another app may contact the site and its media providers to display a preview. Linkstow saves the link to your server only if you choose to save it. Choosing to open a link in the phone's default app passes its address to that app.
RSS subscriptions. Linkstow sends the feed name, address and import settings to your Karakeep server. That server requests the feed from its publisher and saves new posts as bookmarks.
App settings. Preferences such as swipe actions, the "Show archived" filter, and the last opened list are stored locally on your device.
Downloads. When you tap Download, Linkstow gets the file from your Karakeep server or the media provider and saves it in the location you choose. For YouTube videos without a saved copy in Karakeep, Linkstow sends the video ID to YouTube and may combine video and sound on your device. If you set a download folder, Linkstow keeps access to it on this device until you change or forget it. If you choose a cloud folder, its provider may sync the file.
Data sent to your Karakeep server

Everything you do in the app (reading, searching, favoriting, archiving, deleting, tagging, and creating lists) is sent to the Karakeep server you configured. That server is operated by you or by the provider you chose (for example Karakeep Cloud). Its handling of your data is governed by its operator's own privacy policy, not this one.

Third-party websites

When you open a bookmark in the in-app viewer, the app may request the page, public post details, photos, or video streams from the site and its media providers. Videos may use the site's player. Link previews may also load images from those sites. Those websites can see your device's IP address and other standard request information, and they have their own privacy practices. Linkstow keeps your Karakeep key and custom request headers separate from these requests. You can use Karakeep's saved Reader view or open links in your browser instead.

If you turn on Auto-remove deleted posts, Linkstow also checks eligible links with Reddit, Facebook, Instagram and YouTube while you browse your feed, even if you never open those posts. The site receives the post address and standard request information, including your IP address. These checks use no Karakeep credentials, custom headers or browser cookies. If the site confirms removal, Linkstow can delete the whole bookmark from your Karakeep server after giving you a chance to undo. You can turn off all three switches in Settings to stop these checks.

What we do not do
We do not collect personal data on any server we control.
We do not use advertising or tracking services.
We do not sell or share your data with third parties.
Data retention and deletion

We hold no data about you, so there is nothing for us to delete. To remove app data from your device, sign out in the app or uninstall it. Delete downloaded files separately in the folder where you saved them. Karakeep does not let an API key revoke itself, so if you no longer need the key, revoke it in your Karakeep web interface under Settings → API Keys.

Children's privacy

Linkstow does not knowingly collect any data from anyone, including children under 13.

Changes to this policy

If this policy changes, the updated version will be posted at the same location with a new effective date.

Contact

Questions about this policy: byarchitect@disroot.org, or open an issue at https://github.com/by-architect/KarakeepMobile/issues
