# iOS features Android still lacks

What a person on iOS can do that a person on Android cannot yet, and the Android counterpart
each one gets. A row leaves this file in the change that closes it. Android builds are
distributed as GitHub APKs, so a counterpart never depends on Google Play services.

| Feature | Android today | Counterpart | Size |
|---|---|---|---|
| Share images (session, stitched, substance card) | `ImageRenderer` has no Android output, so the image buttons are disabled | render offscreen to a bitmap | M–L |
| PDF reports (journal summary, session) | the summary card does nothing; the session PDF buttons are disabled | `android.graphics.pdf.PdfDocument` over the bitmaps above | M |
| Shortcuts actions (add a session note or summary, restock, switch journal) | launcher shortcuts cover Log Dose, Interactions and Inventory | more launcher shortcuts or a Quick Settings tile where a deep link can carry the action | S |
| Home-screen widgets | none | Jetpack Glance widgets | L |
| Live Activity graph | an ongoing notification names the active doses, the next phase and a countdown, but draws no graph; its settings still say Live Activity and Lock Screen | a custom notification view with the curve, Android 16 Live Updates | M |
| Box and label scanner | Scan buttons hidden; Identify a Box says scanning is unavailable | CameraX with ZXing for barcodes (already used for pairing); text recognition later | M / L |
| Location (search, current place, map) | typed place names only, no coordinates | `LocationManager`, a geocoder, an OSM map | M |
| Skins: animated scenes, Kaleidoscope | every skin's colors, type and buttons apply, over its plain ground; the Kaleidoscope is shelved | scenes through the Canvas composer; the Kaleidoscope's field without Metal | M–L |
| Timeline pinch zoom and hold to scrub | pan and double-tap zoom | Compose gestures in a composer | M |
| Chart selection | charts take no touches | selection in the Charts stand-in | M |
| Tips | none | a dismissible tip card | S |
| Profile photos | letters and emoji only | the Android photo picker | M |
| More than one journal (profiles) | one journal | per-profile stores in PortableData | L |
| In-app language | follows the device | per-app languages (`LocaleManager`) | S–M |
| Swipe to delete a bubble, inventory reorder | menu only | swipe to dismiss, drag handles | S–M |
| Seal when the phone locks | toggle hidden | a Keystore key that requires an unlocked device | M |
| Copy an image or PDF | no-op | `ClipboardManager` with a content URI | S |
| Watch app | none | Wear OS needs Play services for sync, so it waits | L |
