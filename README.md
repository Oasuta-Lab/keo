# Keo

<img src="Design/banner.png" alt="Keo banner" width="100%"/>

Native iOS photo/video gallery for Freebox, through the Freebox OS API.
SwiftUI, Swift 6 with strict concurrency, no external dependencies.

This file explains **why** the code is the way it is. `CLAUDE.md` says **what applies**: the
rule on the NAS, the check command, the conventions, and the traps that have already cost
dearly.

## Non-negotiable rule

**Keo never destroys anything on the NAS.** The one thing it does there besides reading is
put a file into `Corbeille Keo`, a visible folder at the root of the volume that the owner
empties by hand. No deleting, no renaming, no overwriting, no writing of content, no folder
moved. Until December 2026 the rule was « Keo never writes to the NAS »; the owner lifted it
in this form, and only this form, so that the « À supprimer » pile can actually be emptied
(see « Keo's trash » below). This is not an intention, it is a structural constraint:

- `ReadOnlyTransport` is still the only door of the read path and exposes nothing but reads.
  No HTTP method parameter, no request body.
- `TrashTransport` is the only door that writes. It knows two routes, `fs/mkdir` and `fs/mv`
  in `skip` mode, written in the type; there is no generic request. What it accepts cannot be
  made by hand: a `ListedFile` comes only out of a fresh `fs/ls` and is never a folder or a
  link, a `TrashFolder` only out of an `fs/info` under `/<volume>/Corbeille Keo/`. Every move
  has one end in the trash by construction.
- The login handshake and `TrashTransport` are the only two places that do a `POST`.
- `Tests/main.swift` reads the sources back and fails if a `PUT`/`DELETE`/`PATCH`/`MOVE`/
  `MKCOL`/`COPY`, an `fs/rm`, `fs/rename`, `fs/cp`, `fs/archive`… route, or the modes
  `overwrite`, `both`, `recent` appear anywhere other than in a comment; if `fs/mv` or
  `fs/mkdir` appear outside `TrashTransport.swift`; if a POST or a request body appears
  outside the two doors. The widget extension is read back too, and may reach nothing. The
  check then slips each of those violations into a copy of the tree and requires it to fail:
  a guard nobody has seen bite is a guard nobody knows works.

## Running it

```sh
open Keo.xcodeproj     # ⌘R
```

On first launch: "Associer à la Freebox" (pair with the Freebox), then **press ✓ on the front
of the Freebox Server**. The app token goes into the iOS Keychain.

If browsing returns a permissions error: Freebox OS → Settings → Access management →
Applications → Keo → tick "File access".

## One pairing for all your devices

The app token is marked `kSecAttrSynchronizable`: the **iCloud Keychain** carries it from one
device to the next. A second phone signed in to the same Apple account installs Keo, opens it,
and finds itself paired without anyone touching the box.

**Nothing to do with the personalisation sync further down.** That one is a CloudKit mirror
the app drives; the Keychain is a system service the app merely hands an item to. Two
mechanisms, two switches in Settings, no dependency between them: Keychain off still lets
favourites sync, and the reverse holds too.

The trade-off, accepted: the Freebox sees **only one authorisation**, shared. No way to revoke
one without revoking the others. The pairing screen says so in one line, because a shared
authorisation you believe is individual is a nasty surprise the day you want to pull access
from a lost device.

Nothing to configure: no capability to tick, no entitlement to add; the default keychain group
is enough. The switch already exists on the system side (Settings → account → iCloud →
Passwords), and turning it off brings back exactly the previous behaviour: a local token, one
pairing per device.

### What is delicate, and what the code does

- **`Synchronizable` is part of an item's primary key.** A query that omits it sees only
  local items; a query that sets it to `true` sees only synchronised ones. And an item does
  not convert in place. Every `Keychain` query therefore goes through
  `kSecAttrSynchronizableAny`: a single read, a single delete, which find the token whatever
  its nature. No caller changed.
- **Migration of tokens already stored** happens on read, the one place everyone already goes
  through. If the item found is not synchronisable, it is rewritten. It is idempotent: a
  token already migrated is read and left alone.
- **The write order is the no-loss guarantee.** The synchronised item is updated in place
  (`SecItemUpdate`), added only if it does not exist, and the local one is deleted
  **only after** a success. iOS does not say whether iCloud Keychain is active; a failure, an
  offline device or a missing Apple account therefore cost nothing, the token stays readable
  and the attempt repeats on the next launch. Losing the token would cost a trip to the box,
  which is precisely the bug already lived through once.

  This paragraph long described an intention rather than the code: `set` began with a
  `SecItemDelete` of the synchronisable predecessor, *before* the add. A refused `SecItemAdd`
  therefore destroyed the only copy that travels through iCloud, exactly the loss the
  paragraph promised to avoid. The source scan in `Tests/sync.swift` now forbids the
  regression: it requires `SecItemUpdate`, and that no `SecItemDelete` precede the write.
- **`kSecAttrAccessibleAfterFirstUnlock` is kept.** The `…ThisDeviceOnly` classes are refused
  for a synchronisable item, and refused **silently**. `AfterFirstUnlock` is the strictest
  class that still synchronises, and it is the one needed so that a download resumed in the
  background after a reboot can read the token.
- **Signing out erases both natures**, always through `Any`. Without that, the local item
  would survive the deletion of the synchronised one and the token would come back from the
  dead on the next launch.
- **The token sometimes takes a few seconds to arrive** on a device that has just joined the
  keychain. The pairing screen therefore waits up to fifteen seconds before giving up, without
  ever blocking the button: a tap on it ends the wait.
- **The token is the only thing stored in the Keychain**; `Keychain.set/get/delete` is never
  called with any account other than the box's host. The question "what else to synchronise"
  therefore does not arise; the day it does, it will arise per secret, not wholesale: sharing
  is justified here because the authorisation belongs to the household, not to the device.

### Checking by hand

The source scan in `Tests/main.swift` forbids the two regressions that fail silently (a
`ThisDeviceOnly` class, a query without `Synchronizable`). The rest requires two devices and a
real iCloud Keychain:

- **Migration**: on a device already paired by the previous version, install this one and
  launch. The gallery opens directly, with no pairing screen and **no press on ✓**. The token
  was rewritten silently.
- **Second device, same Apple account**: install Keo, launch. The pairing screen appears, then
  switches to the gallery by itself within a few seconds, box never touched.
- **iCloud Keychain off** (Settings → account → iCloud → Passwords): the device already
  paired stays paired, the gallery opens as before. A new device, though, asks for the press
  on ✓: the previous behaviour, not a failure.
- **Offline**: airplane mode, uninstall, reinstall, launch. With the local token gone with the
  app and the keychain unable to deliver anything, the pairing screen shows without spinning
  in circles. Network back, relaunch: the gallery opens on its own.
- **Second Apple account**: on the device signed in with the other account, the token does not
  arrive. Pair normally, and check that this second pairing does not break the first (the box
  does allow two apps with the same name, they have distinct tokens).
- **Sign out then relaunch**: "Déconnecter" (sign out) on device A, kill the app, relaunch:
  the pairing screen stays, the token does not come back. Then relaunch device B: it asks for
  pairing again too, which is the trade-off, not a bug.
- **Revocation on the box side**: Freebox OS → Access management → remove Keo. On the next
  launch, validation by listing fails, the token is erased in both natures and normal pairing
  resumes, without looping.

## Build number

`Scripts/stamp-build.sh` stamps the **built** `Info.plist`, never the one in the repo, during
a build phase:

- `CFBundleVersion` = number of commits, so it goes up with every commit, no manual entry
- `KeoCommit` = short hash, suffixed with a `+` if the build carried uncommitted changes

Shown small at the bottom of the pairing screen, in the form `v0.1 (13) · a1b2c3d`.

**No longer on Home.** It is support information, looked at twice a year, and it took up a
permanent line on the one page the owner opens every day. It sits behind **ten taps on the
Keo logo** at the top of Home, appears under the logotype and closes by itself after eight
seconds: a hatch, not a box to untick. The count resets to zero as soon as a tap is more than
a second and a half late: otherwise ten absent-minded presses spread over a week would end up
opening it, and a hatch that opens on its own is a bug.

It stays visible on the pairing screen, because that is the screen you are on when nothing
works yet and there is no Home to tap.

Without git (building from an archive), the script exits without doing anything and the
repo's value is kept.

The phase is mounted **on both targets**, Keo and KeoWidgetExtension. The script works on
`$TARGET_BUILD_DIR/$INFOPLIST_PATH`, so it stamps the bundle of whichever target runs it,
changing nothing else. Do not remove it from either: **iOS refuses to install an app whose
extension does not carry the same `CFBundleVersion` as the host**, and the app would ship as
build 42 with an `.appex` still at 1. The failure is at install time, not at compile time.

## Identity

Mascot and logos come from `../keo assets`. Only what is used is copied into
`Keo/Assets.xcassets`:

- **`AppIcon`** ← generated by `Design/icon/build.py` from the master SVGs, in three
  appearances (light, dark, tinted). An iOS icon cannot have an alpha channel, so the cut-out
  variant does not fit here. The same script outputs `MarkGlyph.imageset` from
  `keo-glyph.svg`: the mark redrawn for the size of a tab. See `Design/icon/README.md`,
  which is the reference for everything that touches the icon.
- **`AccentColor`** ← `#e9a178`, the brand's peach, **in dark**; `#a54209`, the same hue
  taken deeper, **in light**. It tints the whole app: buttons, folders, the timeline rail.

  The peach alone gave **2.14:1 on white**. It has a consequence no `grep` shows: iOS paints
  **every unstyled `Button`** in the tint — "Plus tard", bar buttons, alert buttons, links —
  so in light they were all faint. The deeper orange reads at 6.2:1 on white and 4.9:1 on
  the grey of a bordered button or a sheet's glass (`#e5e5ea`); the peach stays where it
  always read, at 9.8:1 on black. Going back to
  the peach in light is a matter of deleting the light entry of the colour set, and
  `checkKeoColoursRead` will say what that costs.
- **`OnAccent`** ← white in light, `#1C1C1E` in dark. It is the ink laid **on** the tint: the
  label of a prominent button, an active filter chip, a selection tick, a counter — and it
  must be set by hand on every `.borderedProminent`, which otherwise draws white, 2.1:1 on the
  peach. Each pair is above 4.5:1 (6.2:1 and 8.0:1).
- **`Warning`** ← `#9c4e00` in light, `#ff9f0a` in dark: `Theme.warning`, formerly
  `Color.orange`, which gave 2.2:1 on white for what is mostly small text.
- **`Muted`** ← `#636366` / `#98989f`, and `#48484a` / `#c7c7cc` under Increase Contrast:
  `Theme.muted`, the grey of every date, count, size and explanation. The system's
  `.secondary` gives 3.4:1 on white; this one at least 4.5:1 on every surface it lands on.
  `.secondary` stays only where the words say nothing new — see "Contrast and legibility".
- **`ChartPhotos` / `ChartVideos`** do not follow the brand, and that is deliberate: they are
  categorical data colours, which must be told apart from each other **and** hold up on the
  background. They went through a validator (lightness band, chroma floor, colour-blind
  separation, contrast) in light and in dark. Repainting them peach would make the chart
  unreadable.

## The app spoke English without knowing it

`CFBundleDevelopmentRegion` was `en` and no French localisation was declared.
`Locale.current` therefore resolved to English **whatever the iPhone's setting**: every date
the app formatted came out in English, "August 2011" under an entirely French interface.
Visible only where a month is spelled out in full, so it stayed invisible for months.

The bundle now declares `fr`, in the app as in the widget extension.

## Home

Opening Keo landed in a folder listing titled with a hostname. That listing is the best
folder browser a Freebox will ever have, fifteen years of someone's organisation, but it was
never a home. It stays, one tab over.

**The principle, and it is the one holding the whole redesign together: the soul does not go
in the chrome.** Apple's two warmest apps, Journal and Fitness, have rigorously standard
chrome. The warmth comes from elsewhere: from the person's content, from the language, and
from a single character strictly rationed. System skeleton, personal flesh.

Since Lumière (see « The photograph's light » below), the flesh reaches a little further than
the photograph: the ground and the glass of Home and of the viewer take the photo's colour.
The skeleton has not moved: tab bar, navigation bars, sheets, menus and gestures are still the
system's own.

Home shows, in order: **the front page** (« Ce jour-là », On this day: the photos taken on
this date in past years, one page per year, edge to edge under the status bar, the text laid
on a veil measured on the photo itself, and the page under it tinted with the photo's own
colour, extracted from its thumbnail: see « The photograph's light »), the **pinned folders**, **Ranger** (Trier, Comparer les photos similaires,
À supprimer), the **latest photos by capture date** (which no NAS gallery does honestly: Plex
and Jellyfin sort by import date, which on a NAS is the copy date, precisely the lie this
index exists to correct), the **map** (« Lieux »), the latest arrivals, and the **Bibliothèque**
(Library) card.

Everything comes out of the local index: five queries, not the dozen of `statistics`, because
this screen opens on every launch. The box can stay off all day without Home so much as
blinking, which is the point, since it sits on the home network and the phone is not on it
two thirds of the time.

### The front page

The first of the three directions studied for a new Home (« La une »), in its first step: the
photograph of the day goes from a 4:3 card to the full width, up under the status bar, about
55 % of the screen, with the date and the logotype on it. The rest of the page did not move,
except that the gestures of the week came up to it.

- **What leads** is decided outside SwiftUI (`FrontPage`, `Keo/UI/`, checked in
  `Tests/une.swift`). A day with memories: « Ce jour-là ». A day without, which for a modest
  library is most days: the **latest moment**, the folder the newest dated photo sits in,
  « DERNIER MOMENT · Raclette chez Aoife · Vendredi · 14 éléments », and under it « Rien ce
  jour-là dans les années passées ». A tap opens the folder. Only with no dated photo at all
  does the page fall back to the plain header and the sentence. The folder's sort prefix
  (« 12 Raclette… ») is not said; four digits are a year and stay. The rule lives in
  `FolderName.spoken` (`Keo/Media/`) and holds wherever a name is *said*: folder cards and
  pins, grid titles, the widgets, the morning notification. The breadcrumb, the info panel
  and the statistics keep the real name, the one the Finder shows.
- **No query of its own.** The memories come with the summary, the newest photos with their
  shelf (read first, so the page does not open plain and jump), and the moment's count rides
  on the pins' `stats(for:)`.
- **The years are chips** that set `memoryYear` directly. The turn is drawn around them: the
  chip on screen fills a contour from the top, clockwise, as its six seconds run out; the years
  already shown keep a quiet full contour, the ones to come have none (`FrontPage.turn`). Around
  the chip rather than inside it, so the year stays plain to read. With Reduce Motion nothing
  turns and the year on screen wears its full contour; VoiceOver says « 2023, en cours ». The calendar and the bell are round buttons on the photo, siblings of the
  photo's element so VoiceOver reaches them on their own. The invitation to the morning
  reminder stays under the photo until it has been answered.
- **A sharper photo.** The grid's 400 px thumbnail shows first, a 1600 px one replaces it
  when the box answers.
- **The veils are measured, not guessed** (`ReadableVeil`, `Keo/Media/`, checked in
  `Tests/veil.swift`). A fixed gradient strong enough for snow greys a night shot for nothing,
  and one light enough for the night loses the date on a beach. So the first thumbnail to
  arrive is shrunk to 48 patches on its long side, each about the size of a letter, and under
  each block of text (the status bar, the date and the logotype at the top; the caption and the
  chips at the bottom, as laid out, Dynamic Type included, and as `scaledToFill` crops the
  photo) the brightest patch decides the least black veil that brings every line to 5:1, or
  3.5:1 for the large title and the logotype (`FrontPage.Ink`). Those were WCAG's 4.5:1 and
  3:1 until Lumière held every text of Home and of the viewer to the same margin. Blending is
  computed the way the screen composites, on encoded values, and contrast on luminance, as
  WCAG does. The veil is
  flat across its block and fades over a fifth of the photo beyond it; a photo already dark
  enough gets none. Until the thumbnail is measured, the fixed gradients of before.
- **The ring left the header** for a « Stockage » row in Bibliothèque: next to the date it ran
  over it at the largest text sizes. The Library rows are plain buttons now: a link and a
  menu resolve `.primary` to the accent, which put « Vérifié il y a 2 h » at 1.37:1. A row's
  detail goes under its title whenever both do not fit on one line.

To check by hand, on the device:

1. A day with memories: the photo reaches the top edge, the status bar and « DIMANCHE
   6 DÉCEMBRE » / Keo read in white, the chips show the years, newest first. A chip jumps to
   its year and restarts the contour filling around it; the years before keep a quiet full
   contour; with Reduce Motion nothing turns and the chip on screen has its full contour.
2. A tap on the photo opens « Ce jour-là en <année> »; back, the page has not reloaded and the
   year is the same.
3. A very light photo under the title and the date (snow, a beach, a white sky): both still
   readable, at the default text size and at the largest; a night photo is not greyed.
4. A day without memories (the calendar → a day with nothing): « DERNIER MOMENT », the
   folder name without its number, the day and the count, then « Rien le … dans les années
   passées » and « Revenir à aujourd'hui ». A tap opens the folder.
5. VoiceOver: the date, Keo, « Choisir un autre jour », « Rappel du matin… », then the photo as
   one button that says the year and the count, then the chips, each « 2023 », the shown one
   selected.
6. Text size at the largest accessibility setting: the date wraps instead of running under
   the buttons, the photo grows with its caption, the Library rows put their detail under
   their title; nothing is hyphenated.
7. Light and dark: the photo is the same, the cards below follow the appearance.
8. Ranger: Trier opens the sort, Comparer the duel, À supprimer the pile (only when it holds
   something). Bibliothèque: Indexation, Statistiques, Stockage, Freebox, all in the text
   colour.
9. Pull to refresh still starts a discovery.

### The photograph's light

Of the three directions studied to give Keo a soul (KEO-20: « Papier », « Lumière »,
« Tirage »), the owner chose Lumière: « je lance Lumière, en commençant par l'accueil et la
visionneuse ». Keo has no colour of its own; each screen takes the light of the photograph it
shows. This first step covers Home and the viewer, and it overturns two choices this file used
to defend: the front page took its colour from the photo « without a line of palette
extraction », and the viewer was plain black « as in Photos ». There is now exactly one place
that extracts a palette, and the viewer glows above and below the photo.

- **What is read.** `PhotoLight` (`Keo/Media/`, checked in `Tests/lumiere.swift`) works on the
  `ReadableVeil.Tone` the front page already measures its veils on: the thumbnail on screen,
  shrunk to 48 patches, never the original. Each third of the photo, top, middle and bottom,
  gives its dominant colour: every patch votes for its hue (twelve sectors of 30° in OKLab)
  with its chroma, the three neighbouring sectors with the most votes give the colour. A red
  coat beats a street's blue cast; two colours side by side give one of them, never the muddy
  purple between; a band where fewer than one patch in eight has a hue is grey and stays grey.
- **What is drawn.** Three halos on the page (`LightField`), cards of glass over them
  (`LightCard`: the page's white at 0.62 in light, the middle tint in dark), and in the viewer
  two halos, above and below, with the photo's tint laid inside the glass of the chrome. Home's
  section titles and the front page's title are in SF Rounded, the direction's face.
- **Legibility is decided at run time, in one direction only.** Each tint starts as a wash of
  the photo's hue (pale in light, deep in dark, chroma capped) and is then pulled towards the
  plain page, never the text towards the tint, until `.primary`, Muted, the accent and the
  warning all read at **5:1** on it, with Increase Contrast's Muted when it is on. The study's
  mock-up stopped at 4.51:1; 5:1 is the margin it lacked. Everything painted under text is the
  page, these tints, or a blend of them, so the check bounds every blend by the per-channel
  envelope of the three tints, and pulls them together until that reads too. The tints are
  chosen 2 % above the floor because the fade from one photo to the next darkens a blend of two
  pale opposite hues a shade: without it, the sweep found 4.999:1.
- **The viewer's glass** is measured over a white sky, the worst photo there is: the least
  opacity of the tint at which the name (white), the date (white at 0.85, no longer Muted, which
  is opaque and would have needed an all but black glass) reach 5:1 and the glyphs and the
  accent of a heart that is on reach 3.5:1, whatever the material below has made of the photo.
- **The proof** is a sweep, not a list: 4 913 uniform photos on a grid of the sRGB cube and
  6 000 random three-band photos, in both appearances, with and without Increase Contrast, each
  composed the way the screen does it (halos at any strength over one another, a card at any
  opacity, the fade to the previous photo's light, the viewer's glass over white). The check
  prints the worst case; `checkKeoColoursRead` holds the inks `PhotoLight` reasons about to the
  asset catalog.
- **One light per photo**, kept by path in `PhotoLight.Cache` (512 entries): the carousel and
  the viewer come back to the same covers on every turn and every page.
- **Movement.** A new photo's light fades in over the old one, in a second on Home (the years of
  the front page), 0.6 s in the viewer (paging). A fade rather than an interpolation of the
  colours, because a fade is the blend the check sweeps. With Reduce Motion it simply changes.
- **Accessibility settings.** Reduce Transparency and Increase Contrast make every glass opaque
  (the cards, the viewer's capsule, buttons and bar); Increase Contrast also draws the cards'
  edge. Nothing breathes or drifts: the only motion is the fade on a change of photo.
- **What did not change.** The widget and the icon; no navigation destination; nothing touches
  the NAS. On a video or a document the viewer is black, as the player and Quick Look draw
  their own. The grids and « Ce jour-là » followed in a second step, below.

To check by hand, on the device:

1. Home in light then dark, on a day with memories: under the photo the page carries a pale
   (light) or deep (dark) wash of its colours; the cards are glass over it. Tapping another year
   fades the light into the next photo's in about a second.
2. A snow photo, a night photo, a beach, a warm interior, a green landscape, a nearly grey photo:
   every line under the photograph (titles, rows, the grey details, the accent glyphs, the
   warning) reads comfortably; a vivid photo never turns the page into a poster.
3. The viewer: opened on a photo, a deep glow of its colours above and below it, black behind
   it; paging fades the glow to the next photo's. The name and the date stay readable over a
   white sky in a portrait photo; the heart, once on, too. A video page is plain black.
4. Settings › Accessibility › Display: Reduce Transparency, then Increase Contrast: the cards
   and the viewer's glass turn opaque; Reduce Motion: the light changes without a fade.
5. AX3: nothing overlaps more than before; the titles in SF Rounded wrap like the others.
6. Out of the house, a photo whose thumbnail is not cached: the page stays on the grey light
   until the thumbnail comes, and never on a colour from another photo.

**Second step: the grids and « Ce jour-là ».** Parcourir and every folder, Favoris, a
collection, search results, the « À supprimer » pile, and the day screen take the same light.

- **Where a grid's light comes from.** A folder takes its cover in the index
  (`IndexStore.covers`, the photo its card shows in the folder above), so opening a card keeps
  the colour it promised. Favourites, a collection, the pile and results have no cover: they
  take the first photo at the top of the grid, which changes when that photo does. « Ce jour-là »
  takes the year's first photo, the one its morning starts on. The light is read by
  `PhotoLight.read`, the viewer's reading moved where both can use it: cache by path, then the
  thumbnail, never the original. Until it comes, the plain grey light.
- **Glass a photo scrolls under.** The breadcrumb, the « introuvables » banner, the section
  headers, now pills (`lightPill`) rather than bars across, and the year chips are the card's
  colour at `PhotoLight.veil`: the least opacity at which every ink of the page reads at 5:1,
  fade allowance included, over the photograph hardest on it, black under dark text, white
  under light. In practice about 0.92 in light, near 1 in dark: the glass is honest about what
  text over any photo costs. No material under it: a material makes `.primary` vibrant, a
  colour no check bounds. Opaque under Reduce Transparency and Increase Contrast, which also
  draws the pills' edge. The folder cards in a grid are Home's glass cards (`filled: false`).
- **Titles in SF Rounded**: the navigation title (drawn in the bar's centre, the title itself
  kept for the back button and VoiceOver) and the section headers.
- **« Ce jour-là »** opens on its year in big, in SF Rounded, in the photograph's hue (deep in
  light, pale in dark, `PhotoLight.title`, held to 3.5:1 over every ground the halos make),
  then « Samedi 16 décembre · il y a trois ans · 4 éléments » and the year chips: glass like
  Home's, the year on screen solid. These scroll with the grid, as in the mock-up; the bar
  says « Ce jour-là » (or the chosen day) without repeating the year. The field is drawn by
  `MemoryDayView` rather than by the grid, which is rebuilt with every year, so one year's
  light fades into the next one's.
- **The proof** extends the sweep: for each of the 10 913 photos, in both appearances and with
  Increase Contrast, the grids' glass over black, white and random photos, and the big year
  over every ground of the page.
- **Not changed here**: the cells and the mosaic of the mock-up (the grid stays square, two
  points apart), the timeline rail and its year labels, the bars at the bottom (download,
  selection, trash, sync line), which keep their own materials.

To check by hand, on the device:

1. Parcourir, then a year folder, then a month: each grid carries a wash of its cover's
   colours, the same photo as on the card just tapped. The folder cards are glass.
2. Scroll: the section pill stays pinned, readable over a white sky in light and over a night
   photo in dark; the photos pass on either side of it. Same for the breadcrumb.
3. Favoris, a collection, a search, « À supprimer »: the light of the first photo at the top.
4. « Ce jour-là » from Home: the year in big in the photo's colour, the line under it, the
   chips; another chip fades the light to that year's first photo. With Reduce Motion it
   simply changes.
5. Reduce Transparency, Increase Contrast: pills, chips and bars opaque, edged under the latter.
6. AX3: the year shrinks to fit its line, the line under it wraps, the chips grow and scroll.

### Catching up on a missed day

« Ce jour-là » changes at midnight, so a day not opened was a day lost. The calendar button on
the photo, **Choisir un autre jour**, opens two wheels, day then month, and the card shows that day for
every year; **Revenir à aujourd'hui**, on the photo, brings today back. The button also stands
when the day is empty, which is precisely when someone needs a way to the day before.

- **No year, so not a `DatePicker`.** Bound to a `Date`, a picker lives in the current year,
  and in 2026 it cannot offer 29 February. `MonthDay` (`Keo/Media/`) lets February go to 29,
  pulls 31 March back to 30 April when the month wheel turns, and reads a date in the
  Gregorian calendar whatever the phone is set to, since `strftime('%m-%d')` knows no other.
- **One query for both.** A chosen day and today go through the same SQL, on the capture date
  only and bounded by the start of today: the catch-up the morning after shows exactly what
  the card showed the day before, a day already past this year counts, and a copy made on 25
  December is not a Christmas memory.
- **A catch-up, not a new default.** The choice lives in the view's state and remembers the
  day it was made (`DayChoice`): relaunching, or the calendar moving on, opens on today again.
- **Nothing pushed differently.** The card pushes the same screen as today's, titled
  « 25 décembre 2019 » instead of « Ce jour-là en 2019 », and the wheels are a sheet: no
  destination is declared outside `PushTargets`. Statistics and the widget stay on today.

To check by hand, on the device:

1. A day with memories: **Choisir un autre jour** → a day known to have photos (a birthday,
   25 décembre) → **Afficher**. The card's eyebrow reads « LE 25 DÉCEMBRE », the years match
   the library, a tap opens « 25 décembre <année> » with the right photos.
2. **Revenir à aujourd'hui**: the card shows today again and the eyebrow « CE JOUR-LÀ ».
3. An empty day: pick a day with nothing. « Rien le … dans les années passées » shows with the
   latest moment, and « Revenir à aujourd'hui » still leads back.
4. A day where today is empty: the calendar stands on the latest moment, over « Rien ce
   jour-là … »; yesterday can be picked from it.
5. 29 February: offered by the wheel, shows only leap years; from 31 janvier, turning to
   février lands on 29.
6. 1er janvier and 31 décembre: a photo taken around midnight on New Year's Eve sits on the
   day the phone's clock showed.
7. A file copied to the NAS on the chosen day but taken another day does not appear.
8. Pick a day, kill the app, relaunch: back on today. Pick a day in the evening and leave
   the app open past midnight, then pull to refresh: back on today.
9. VoiceOver: the line reads « Choisir un autre jour » or « Jour affiché : … », the wheels
   are adjustable, the card still announces « 25 décembre 2019 » as a button.

### One day, year by year

The card opens one year of the day. The owner wanted to go from one year to the next without
coming back to Home, and to see the day in its own order: « Ce jour-là en 2019 » is a day to
live again, not a library to search, so it reads from the morning to the evening.

- **Its own source, `.memories(MemoryDay)`**: the day, whether it was chosen, the year to
  land on. `PushTargets` hands it to `MemoryDayView`, which keeps the year in its state and
  shows an ordinary `BrowserView` of that year's results, rebuilt per year (`.id(year)`)
  so the scroll and the selection stay with the year they belong to. Changing year changes
  the content in place: the stack stays one level deep, Back always lands on Home, and no
  destination is declared anywhere new.
- **Chips, not a swipe.** The years sit in a row under the year in big, the same chips as on
  the photograph, in glass over the photograph's light (see « The photograph's light »). A horizontal swipe was the other candidate (Calendar's
  day view does it), but since iOS 26 a swipe to the right from anywhere on the content is
  Back: « the year before » and « Home » would share one gesture. VoiceOver reads the row as
  one adjustable element: « Année, 2019 », swipe up for the year after, down for the one
  before.
- **Oldest first, morning first.** The chips run oldest to newest, left to right, as time
  went; Home's chips stay newest first, since they lead with the latest memory. A year's
  photos sort by capture date ascending, the name breaking ties within a burst, through
  `fixedOrder: .oldest` on this one grid: the owner's sort for every other grid, results
  included, is untouched, and the order picker is not offered here. The modification date
  plays no part.
- **The whole day, uncapped.** Home's card keeps the 120 newest memories, which cuts the
  oldest year it reaches at the bottom of the list; read from the morning, that year would
  start at noon. The screen asks the index for the whole day and can offer years the card
  never reached.
- **Logic outside SwiftUI** (`DayPages`, `Keo/UI/`): years, the year after and before, the
  landing year when the one asked for has left the index (the closest, the older on a tie),
  and the order of a year. Checked in `Tests/yearbyyear.swift`, on the real SQLite.

To check by hand, on the device:

1. Home on a day with memories over several years: a tap on the photo opens « Ce jour-là » on
   <année>, the chips under the year show every year of the day, oldest on the left, the
   one opened selected and scrolled into view.
2. The grid starts with the first photo of the morning and ends with the last of the evening;
   a burst stays in its order. Same check on a year with photos copied to the NAS on another
   day than they were taken.
3. A chip: the year in big becomes that year, the grid shows its photos from the top, the
   chip row follows. Back: Home, in one step, whatever the number of years visited.
4. Open a photo, page through it, close it, change year, open another: the viewer pages
   through the year on screen only.
5. The menu … offers Regrouper, Trier ces photos and Comparer, but no sort order; another
   folder, a search, the favourites keep the order chosen before.
6. A day chosen with the calendar (25 décembre): the bar reads « 25 décembre », the year in
   big 2019, and the chips change it to 2015.
7. A day with only one year: no chip row.
8. A very busy day (more than 120 photos in a recent year): the oldest years are there, and
   each starts in the morning.
9. VoiceOver: the chip row is one element, « Année, 2019, ajustable »; swiping up and down
   changes the year and the year in big.
10. Largest text size: the chips grow and the row scrolls sideways.

### Surprends-moi

A round button with a die, at the top of Home beside the calendar and the bell, opens a photo
at random: **a year first**, drawn among the years that have photos, **then a photo of that
year** (`Surprise`, `Keo/Media/`, checked in `Tests/hasard.swift` on the real SQLite with a
seeded generator). The year first because a library is lopsided: drawn over every photo, the
dice would nearly always land in the two or three years of a first child, and 2009 with its
twelve photos would never come up.

- **What can come up**: dated photos **and videos**. A moment filmed is a memory as much as
  one photographed, and the viewer plays it. Not the hidden half of a Live Photo (its still
  stands for the moment), not a document, not a file without a capture date (no year to draw;
  the copy date is never used), not the « À supprimer » pile, not an excluded folder — Keo's
  trash among them. The draw refuses excluded folders on its own, not only the walk: a row
  indexed before a rule changed, or a browse into the trash, must still never be a surprise.
- **Two queries per throw**: the count of photos per year and per folder (one `GROUP BY`), then
  the one file the draw landed on (`OFFSET` in that folder and year). Nothing is kept in
  memory between throws.
- **Again**: in the viewer, a die in its own bubble at the left of the action bar, mirroring
  the Live one at the right (beside the glyphs' row on a video, below the transport).
  It replaces the photo, and the next throw lands **in another year**
  whenever the library has more than one: the same year twice reads as the dice not having
  been thrown. The pager holds one page, so a swipe never brings back a photo already passed.
- **No shake.** Keo already answers a shake: it is the iOS undo, wired through `Undoer` and
  reaching further back than the banner. A shake that sometimes undoes and sometimes draws a
  photo would make both unreliable, and a shake while walking would throw away the photo on
  screen. The button is the one door.
- **No Live Photo play** on a surprise, for now: the viewer gets the still without its video.

To check by hand:

1. Home: the die sits left of the calendar, same glass on the photo, same quiet fill on the
   plain page. VoiceOver says « Surprends-moi ».
2. A tap opens a photo full screen; its date says « · il y a N ans » when it has one.
3. The die at the bottom left: another photo, from another year; again and again, videos
   among them, play in the bar.
4. Something in « À supprimer », and a folder holding only that: it never comes up.
5. AX3: the three round buttons go under the logotype, in a row of their own, rather than
   squeezing the date into a column of letters; the die in the viewer stops growing like the
   bar's glyphs.

### A reminder in the morning

« Ce jour-là » only works if someone opens it on the day. A notification at **9 h** says what
the day holds — « Il y a 3 ans, ce jour-là… », « 12 photos du 7 décembre 2023 à revoir. » —
and a tap opens Home on that day's card.

- **Silent on an empty day.** A repeating trigger carries one fixed text and rings every day;
  so the mornings are planned ahead instead, one `UNCalendarNotificationTrigger` each, for
  the next seven (`MorningPlan`, `Keo/Media/`). A morning with nothing in the index gets
  nothing.
- **Planned again, often.** On every opening, after every indexing pass, and at the end of the
  periodic background discovery. A week is the horizon only for someone who stopped opening
  Keo, and a reminder that fades after a week of silence is not nagging.
- **The count is the card's.** `IndexStore.memoryYears(on:before:)` shares its SQL filter
  with the card's query: capture date only, this morning's own photos excluded. A
  notification that promises three photos opens on those three.
- **Asked when it means something.** Not at first launch: a line under the photo, **Me le
  rappeler chaque matin**, asks iOS once. The bell on the photo, beside the calendar, asks the
  same until then; after any answer the line goes away and the bell is: filled when mornings ring, a tap offers **Ne plus me rappeler**;
  struck through when they do not, a tap turns them back on, or opens Settings when iOS
  holds the refusal.
- **It names the memory when a folder can.** With one year, the folder that holds at least
  half of that day's photos gives the title, without its sort prefix and without a guessed
  preposition: « Il y a 3 ans : Noël ». With several years, the body ends on « dont « Noël »
  en 2023 ». A filing name says nothing and is never used (« 2023-12 », « Décembre 2023 »,
  « DCIM », « 100APPLE », « Vrac »): the plain title stays. `IndexStore.memoryFolders`
  counts over the same bounded selection as the card.
- **Local, and nothing else.** No server, no push, nothing read from or written to the NAS.
- **The tap goes through `DeepLink`** (`keo://onthisday?day=MM-DD`), into Home's stack with
  no destination of its own: the day becomes a `DayChoice`, so the next day is today again.

To check by hand, on the device (none of this has been seen on one yet):

1. Home → **Me le rappeler chaque matin** → iOS asks → **Autoriser**. The line becomes a filled
   bell. Settings → Notifications → Keo is on.
2. See it ring without waiting a night: with Keo closed, Settings → Général → Date et heure →
   uncheck « Réglage automatique », set the clock to 8 h 59 on a day known to have memories,
   open and close Keo (it plans on opening), lock the phone. At 9 h the notification shows,
   with the right years and counts. Set the clock back to automatic afterwards.
3. Tap it: Keo opens on Home, the card shows that day (eyebrow « LE … » if the clock is back
   to another day, « CE JOUR-LÀ » otherwise), the counts match the notification.
4. Same tap with Keo killed beforehand: same landing, not the last screen.
5. Same tap with Keo open on a folder three levels deep in Accueil: back to Home's root.
6. A day with no memories: set the clock to 8 h 59 that day; nothing at 9 h.
7. Filled bell → **Ne plus me rappeler**: the bell is struck through, and step 2 rings nothing.
8. Refuse at the iOS prompt (delete the app and install it again to get the prompt back): the bell is struck through;
   a tap on it opens Keo's notification settings.
9. Keo open at 9 h: the banner still shows.
10. VoiceOver: « Rappel du matin activé / désactivé », and the invitation reads its hint.

### The Pinned tab goes away

A pin is an **accelerator, not a destination**, and parking an accelerator in a destination
slot is exactly what made that tab ring false; its content was only ever a list of paths,
there was never the idea of a screen in it. Pins become Home's shelf, *above the fold*, so
strictly more reachable than before.

### The machinery has a room of its own

Indexing, Statistics and Sign out lived in the sort menu of every folder. Machinery visible
everywhere is the disease that makes Immich look like an admin console. They are in the
Library card, where the indexing state is **permanently visible** rather than something to
rediscover. The contextual surfaces stay, because the context justifies them: the badges, and
the search button.

### Appearance follows the system

The app forced dark mode. Defensible for a gallery, Lightroom does the same, but Lightroom's
argument is a **calibration** argument: a neutral surround for judging the colours you are
correcting. Looking at family photos is not that, and a black surface at noon in the kitchen
is a cinema, not a home. The brand had already voted anyway: `AccentColor` ships a light
variant that had never once been rendered.

**The viewer stays dark**, pinned on itself and not at the app's root: a photo is looked at
on a dark surround whatever the light in the room. It used to be plain black « as in Photos »;
since Lumière, the black behind the photo stays, and only above and below it does the photo's
own light glow, deep enough that it never competes with the picture (see « The photograph's
light »).

What had to change: the timeline rail painted in `.white` on a background assumed black, it
paints in `.primary`; the mascot, cream on white, would be invisible, so it became a
*template* image that receives its colour instead of carrying it. (The mascot has since gone:
see below.) The remaining whites are all laid **on photos**, where they are right in both
modes.

### The mascot, and why it is no longer there

The 3D-rendered otter never made it into the app: photorealistic fur next to SF Symbols and
liquid glass reads like the title screen of a free-to-play game, and it would date within two
years. It stays on the icon, and nowhere else.

The flat cream silhouette, for its part, lived in three "the app has nothing of yours to show
yet" screens: pairing, the welcome card, indexing never started. It left with them. What
replaces it is not another drawing but **less drawing**: those screens say what they are
waiting for, in text, and the brand now appears only on the icon and on the Home tab
(`MarkGlyph`, the cage redrawn for 30 pt). A mascot that appears only where the app is empty
is a mascot you associate with emptiness.

## Structure

| Folder | Role |
|---|---|
| `Keo/App/` | Entry point, `Store` (session, pairing), Keychain, build stamp |
| `Keo/Freebox/` | `Item` and `FolderContents`, transports (read, login, trash), client, authenticated video asset |
| `Keo/Media/` | Thumbnail pipeline, ImageIO decoding, LRU disk cache, date index |
| `Keo/Downloads/` | Queue, camera roll, share sheet |
| `Keo/Sync/` | CloudKit mirror of personalisation: record identity, engine |
| `Keo/UI/` | Home, pairing, grid, search, statistics, viewer |
| `KeoWidget/` | The WidgetKit extension. Links only Foundation, SwiftUI, ImageIO and AppIntents |

Dependencies point inwards: `UI` → `Media`/`Downloads` → `Freebox`. Nothing in `Freebox`
knows about SwiftUI.

Splitting into SPM packages was deliberately deferred: at this size it would add ceremony
without reducing complexity. The boundaries are already in place to do it the day several
people work on it in parallel.

## The date shown in full screen

The name and the date appear at the top, in a translucent capsule.

The date comes from the **EXIF** (`DateTimeOriginal`) when the file carries it, readable for
free, since the viewer already downloads the original. For videos, it is the asset's
`creationDate`. Failing that, the modification date is shown **prefixed with "Modifié le"**
(modified on): a copy date must never pass for a capture date. With no date at all, nothing
is shown rather than an invented date.

It is also the answer to the sorting limit: in full screen, the real date is known. The grid,
though, cannot sort on it without downloading a piece of every file.

### How long ago

Beside a capture date, how long ago: « 12 h 40 · il y a deux ans » under « Samedi 11 mai 2024 », to place the
photo at a glance (`MediaDate.ago`, checked in `Tests/elapsed.swift`). The rule:

- **The words of « Ce jour-là »**: the same `HumanDate.yearsAgo`, lowercased, so the two
  screens never say one span two ways. Spelled out up to twelve (« il y a huit ans »), in
  figures beyond (« il y a 14 ans »), and « l'année dernière » for last year.
- **Calendar years**, as « Ce jour-là » counts them: 2019 is « il y a sept ans » all through
  2026, and the evening of 31 December is « l'année dernière » from the first minute of
  1 January, as a person would say it.
- **Only from a capture date.** Under « Modifié le », nothing: the copy date would say how
  long ago the file was copied and read as how long ago the photo was taken.
- **Nothing for this year's photos**: the date beside them already reads as recent. Nothing
  for a date ahead of the phone's clock either.
- One line while it fits; at the large text sizes the elapsed time goes under the date rather
  than breaking the date in the middle. The capsule around them stays a capsule at the usual
  sizes and becomes a rounded rectangle when the text stacks: that tall, a capsule is an oval
  and bites the words.

To check by hand: a photo with an EXIF date of a few years ago says « · il y a N ans », in
the same words as « Ce jour-là »; a photo of this year says nothing more than its date; a photo
shown « Modifié le … » says nothing more either; at AX3 « il y a N ans » has a line of its own
under the date, and the capsule becomes a rounded rectangle rather than an oval.

### The cartel

The top of the viewer is a cartel, the way a museum labels a picture: the day in full in the
rounded face, « Lundi 11 août 2025 », then « 16 h 42 · Larmor-Plage · l'année dernière »
(`Cartel`, `Keo/UI/`, checked in `Tests/legende.swift`). The file name used to lead it; it
lives in the info panel, under « Nom du fichier ».

- **The hour the French way**, « 16 h 42 », not the clock's « 16:42 ».
- **The place only once it has a name** (`PlaceNamer`: the cache, then Apple's geocoder, one
  request at a time, dropped when paging moves on). Never coordinates: the panel shows them.
  For a photo the index has no position for, the place appears once the panel has read the
  file's own GPS block.
- **A copy date keeps its name**: « Modifié le 16 décembre 2021 », no weekday, no « il y a ».
  No date at all: « Date de prise de vue inconnue ».
- **One element for VoiceOver**, read in the order printed: « Lundi 11 août 2025, 16 h 42,
  Larmor-Plage, l'année dernière ».
- Same inks as before (white, and white at 0.85), so `PhotoLight.glass` still guarantees 5:1
  over the brightest photo.

To check by hand: a photo with a GPS position and a date shows the three; paging quickly
through a folder asks the geocoder for nothing but the photo that stays on screen; « i » still
shows the file name; at AX3 the elapsed time goes on a line of its own.

## The copy date stays out of the timeline

`timelineDate` fell back to `modified` when the capture date was missing. On a NAS, `modified`
is the **copy** date: an undated photo therefore carried a recent date and rose to the top of
the "plus récentes" (newest) sort, above photos actually taken yesterday.

And it was inconsistent depending on the path. A fresh listing from the box carries that
mtime, a re-read from the index does not; the same photo changed place depending on who
painted the grid.

The timeline now looks only at the capture date. The modification date stays available and is
still stated honestly where it means something, under the photo in full screen ("Modifié
le"). An undated photo belongs in "sans date" (undated), not at the top of a chronology under
a date on which nobody took it.

## Real dates rather than copy dates

On a NAS, the modification date is often the day everything was copied: every file then
carries the same one, and sorting or grouping by date yields nothing. So Keo reads the real
capture date.

How many bytes does it take? Measured on **120 photos drawn at random from a real photo
library**, not on files made up for the occasion:

| First tier | Dates found | Requests/photo | Average transfer |
|---|---|---|---|
| 4 KB | 38.9% | 1.63 | 85 KB |
| 16 KB | 92.0% | 1.13 | 33 KB |
| **24 KB** | **99.1%** | **1.07** | **33 KB** |
| 128 KB | 100% | 1.06 | 135 KB |

So Keo reads **24 KB**, then 128 KB for the last percent. No photo in the sample revealed its
date only in the full file: what 128 KB does not find does not exist. In this sample, 6% of
photos genuinely have no date: web exports, received images, screenshots.

**`readerVersion`**: when this reader improves, every photo still without a date is queued
again. A date already found is never discarded. Without that, the 61% missed by the 4 KB
tier would have stayed wrong forever.

Beware the HEIC trap: the source must be a `CGImageSourceCreateWithData`, because in
non-finalised incremental mode ImageIO refuses to parse HEIF metadata and returns nothing,
however many bytes it is given.

- When a folder is opened, the dates already known are applied **before the first render**.
- Files never seen before are read in the background, `Indexer.parallel` at a time (**4**,
  measured, see "Read benchmark") and 24 KB each. A folder of 10,000 photos therefore costs
  about 240 MB of reads, **once**.
- The thumbnail pipeline records the date on the way through: it already downloads 256 KB
  per image, so the read is free. But it is not allowed to **erase** one: its `note()` passes
  `preservingCapture`, which switches the `DO UPDATE` to `coalesce(excluded.capture, …)`.
  Without that, a decode that found no date replaced the one the indexer had read with NULL,
  and marked the row `read = 1`, so nobody ever read it again. The `coalesce` cannot be
  global: the indexer, for its part, must keep the right to write NULL, because "read, no
  EXIF date" is a verdict and not ignorance. It is the same distinction as everywhere else in
  this file, one level up.
- `IndexStore` persists everything in Application Support, including files **without** a
  date; otherwise every visit would analyse them again indefinitely.
- Reordering happens **only at the end of the scan**, not during it: the grid never
  rearranges itself under your finger. Progress shows on the outline of the tab bar
  (`TabBarGlow`) and in the "Indexation" row on Home.

### 6.9% undated: measure before fixing

The 120-photo sample promised ~1% genuinely undated; the whole library shows **1,584 of
23,073** (6.9%), read end to end. A sample from a single folder was not the library; the
lesson is already written above, and it repeats.

Before touching the reader, a probe, `ReadBench.dateless` (since removed: its answer is
below), drew at random from the very list the Statistics screen counts and asked each file
*why*: for a photo, it climbs the indexer's exact ladder again (24 KB then 128 KB; a date
found there is marked `(!)`, the index should have had it), then two rungs the indexer does
not have (512 KB, then the whole file under 8 MB); for a video, it replays the atom parser.
The whole thing is aggregated **by extension and by verdict** in `[keo] sansdate:`, because
the hypotheses to settle can be read straight off it: EXIF beyond 128 KB, formats without
EXIF (PNG, screenshots, exports), a bug in the second attempt, or videos dominating the count.

The last line counts what a fallback on the **filename** would recover (`FilenameDate`, pure
and tested: `IMG_20190714_103000`, WhatsApp, screenshots, Pixel, and the traps rejected:
counters, 30 February, the future). It is **another truth** than the capture date, a label
put there by a device, not a shutter, and it will never be silently mixed with a real date.
Today only the benchmark consumes it; wiring it into the index, widening a window, or
concluding that N files genuinely have no date and saying so as is: the decision waits for
the benchmark's verdict, not for a hunch.

### The index: SQLite, incremental and durable

`Keo/Media/IndexStore.swift`: an actor owning a SQLite connection in WAL mode, in Application
Support. `libsqlite3` ships with iOS, so still no external dependency.

The previous version was a JSON dictionary loaded whole into memory and **rewritten in full**
on every save. The problem was not the size but the granularity: the unit of writing was
"the whole index" and the unit of loss "everything since the last save". A kill in the middle
of a folder of 14,600 photos threw away six minutes of work.

```sql
folder(id, path UNIQUE, mtime, child_count, media_count, bytes, gen)
file(folder_id, name, size, capture, read, kind, gen, live, cid, added, geo, lat, lon)  PRIMARY KEY (folder_id, name, size)
INDEX file_by_identity ON file(name, size)
meta(k, v)
```

| Guarantee | How |
|---|---|
| Durable at every instant | WAL + `synchronous = NORMAL`. A kill, a crash or a flat battery corrupts nothing |
| Bounded loss | One transaction every 256 files: at worst 256 reads to redo, not a whole folder |
| Consistent marking | The "folder finished" mark goes in **the same transaction** as its last batch; it can never claim more than what is written |
| Memory | Nothing is loaded at startup any more; one query per folder opened |
| Free renames | `file_by_identity` finds the date of a moved file by `(name, size)`. Renaming a folder of 14,600 photos used to cost hours of rereading; it is now a few milliseconds |
| No bloat | Generation counter: whatever was not seen again in the listing is deleted, subtrees by cascade |
| Skipped subtrees | An untouched folder is not listed, but its whole subtree sees its generation advance; otherwise the sweep would erase it |

The key `(folder, name, size)` replaces `"path|size"`: the old one repeated 456 KB of path
prefix on the one big folder alone.

**Migration**: the old `capture-dates.json` and `indexed-folders.json` are taken over on
first launch, then deleted. Indexing already paid for is not paid for again; that is checked.

### The first time

As long as the index is empty, Keo explains once why indexing matters: without it, the NAS
only provides the copy date, so sorting by date and the timeline stay inert, and the app
looks broken rather than unconfigured. The screen offers to start or to put it off; in that
case the badge and the menu are enough, it does not ask again.

### Keo forgot nothing, except what it had just done

The summary of a walk lived eight seconds in a floating card, the reader set it back to
`nil`, and the trouble (unreachable folders, unreadable files, folders set aside by the rule)
lived only in `Progress`, so for the duration of the walk and not a second longer. Everything
the app knew about its indexing therefore covered the five per cent of the time a walk is
running. The rest of the time, only totals remained, and a total answers no question.

`LastPass` is what the pass leaves behind: the `WalkSummary`, its date, the trouble counters
and the first paths in detail. It is stored in the index's `meta` table and not in settings,
**because it describes the index**: "Tout relire depuis zéro" (reread everything from
scratch) takes it away in the same transaction as the dates it summarises. A record written
by an older version that no longer reads back is simply absent; a missing summary is one
sentence fewer, and refusing to open the screen for that would be worse.

What it unlocks, which is the real subject: the Indexation screen finally has something to
say when nothing is running, and the Home row can speak of failures and freshness instead of
a folder report.

#### But it remembered too well

Keeping the summary revealed the reverse of the original bug. Four counters (`datesRead`,
`dateless`, `adopted`, `unreadable`) were not reset between two passes of the same session.
Accumulating is **right** for a resume: an interrupted pass that starts again skips the
folders already finished instead of rereading them, so its counters must carry on. It is
**wrong** for a fresh pass launched after a `finished` one: "N dates lues" then announced
the sum of two walks, and `LastPass.hasTrouble`, which only looks at `unreadable > 0`,
stayed true until the end of time after a single unreadable file, long after the cause had
gone. A warning light that never goes out is a warning light nobody reads any more. The
starting progress is therefore chosen on the state: `.paused`/`.running` carries on,
`.idle`/`.finished` starts from zero.

Two other lies from the same screen went with it:

- **"Interrompue" on a healthy index.** Opening a non-indexed folder starts a targeted scan
  without a walk; the end of such a pass had no `walkCompleted`, so it set `.paused`, so
  Home displayed "Interrompue · reste N" in amber when nothing had been interrupted. The
  right distinction is `resumeWanted`, which only a real pass sets; without it, the end of a
  targeted scan falls back to `.idle` and the row says "N fichiers à lire", in black, which
  is exactly what happened.
- **A superseded worker was deciding.** The `token == runToken` guard in `finishRun` sat
  below the publication of the summary and below the clearing of `summary`/`record`: a stale
  worker could empty the report a fresh worker was in the middle of building. It has moved
  to the top. `walkCompleted = true` still exists in only one place in the project; that is
  the criterion for rereading this file, and it can be checked with a `grep`.

### "X folders of Y" said nothing

The "Indexation" row on Home announced `4 781 dossiers sur 4 802`. Wrong answer twice over:
the subtraction is left to the reader, and the branch almost never shows, because periodic
discovery stamps every folder it lists, so folders are up to date long before files are. A
folder report is the machinery talking about itself.

`IndexingLine` replaces it with an **order of priority**, not a formula: at any moment only
one thing deserves the line, and the rarest is the most precious.

1. a walk in progress, with a figure that moves: `En cours · 412 dates lues`. No ellipsis: an
   ellipsis proves a flag is raised, a counter proves work, and that is exactly the
   distinction `isStalled` exists to make;
2. `Interrompue · reste 340`, in amber: the only state waiting for a gesture;
3. `3 dossiers inaccessibles`, in amber: an unmounted share lets the index rot in silence,
   and nothing else on Home would ever mention it;
4. `340 fichiers à lire`, **without** amber: periodic discovery produces these on its own
   every time photos arrive, and colouring the normal course of things teaches you to ignore
   the colour;
5. `Vérifié hier`, otherwise. The daily question is not "how many?" but "can I trust what I
   am looking at". Machine register, so the system's relative style and above all not
   `HumanDate`: "Un mardi de juillet" (a Tuesday in July) for a walk over a NAS would be
   absurd.

The order is checked in `Tests/indexation.swift`, not the formatting: the order is what is
easy to break and impossible to see.

### The Indexation screen, rebuilt

Four sections instead of three, and above all content at the right moment.

- **Maintenant** (now): during the walk, the folder under the needle and its bar; the rest
  of the time, the last pass told. The ten lines of counters were a dump of the `Progress`
  struct: per-pass and global mixed, zeros spelled out, and two of them repeated what the
  bar already said. They now go through `WalkSummary.details`, which already decides what to
  say and in what order; the walk and its summary speak with one voice.
- **À surveiller** (to watch): unreachable, unreadable, technical folders set aside, each
  opening the list of paths. Absent when there is nothing to say. They could only be read
  while walking, which is the opposite of the need: a vanished share deserves to be known
  precisely when nothing is running.
- **Action**: one main gesture and "Revérifier". "Tout relire depuis zéro" goes into the "…"
  menu of the bar: three lines of equal rank was the screen claiming the three gestures are
  equivalent. They are not; the last throws away hours of network reads.
- **Comment ça marche** (how it works): four paragraphs instead of six plus a section footer.
  The paragraph comparing "Revérifier" and "Tout relire" is gone: it already lives in
  `rebuildWarning`, at the one moment it is needed.

### Instant opening

The database mirrors the full listing of every folder already indexed, including files never
read, hence the `read` column that distinguishes "seen" from "read". A folder already visited
therefore displays **before the box has answered**, then updates when the real listing
arrives.

Two consequences, accepted:

- The first page of the live listing is no longer displayed when the grid already comes from
  the cache: it would shrink the display before filling it back up.
- If the box does not answer, a folder already known stays browsable instead of showing an
  error. Only a folder never seen shows the failure.

### A schema migration trap

`ALTER TABLE ... ADD COLUMN kind INTEGER NOT NULL DEFAULT 0` gave the value 0 to every
existing row, and 0 meant "folder". Photos already indexed therefore came back from the
cache as folders you could enter, and vanished from the grid.

Three fixes, because one would not have been enough:

- `isDirectory` alone decides what is a folder. A mimeType can no longer do it, which makes
  the class of bug impossible rather than fixed.
- The column default becomes 3 ("other"): **no default value may claim a file is a folder**.
- Databases already written are repaired on opening, the kind being re-derived from the
  filename.

### A single read pipeline

`DateScan` and `Indexer` were two independent loops that could read the same folder at the
same time and double the traffic to the box. Only one remains: a serial queue that the
displayed folder jumps to the head of, since it is the one somebody is waiting for.

Beyond **2,000 undated files**, a folder is no longer read on opening: a badge points to the
indexing screen ("…" menu → *Indexation de la bibliothèque*). Indexing pauses in the
background and resumes on return.

### Technical folders are not walked

A NAS that also serves as a working disk contains development projects, and a single
`node_modules` is tens of thousands of files spread over thousands of directories, not one
of which is a photo. Walking them cost listing requests to the box, rows in SQLite, a sweep
at the end of every pass, and inflated every counter and every weight shown on folder tiles.

`Keo/Media/FolderExclusion.swift` holds the rule. Pure and outside SwiftUI, like `LivePhotos`
and `WalkOutcome`, and for the same reason: it has to hold in two places, the walk, which
must not descend, and the cleanup of what previous versions have already indexed. A rule
that drifts between the two leaves rows nothing will ever delete.

| Excluded | Why |
|---|---|
| `node_modules` | npm, and the reason this file exists |
| `__pycache__` | Python bytecode, underscored on both sides by the interpreter |
| `venv` | Python virtual environment; `.venv` falls under the dot rule |
| `@eaDir` | Synology's store of thumbnails and indexes |
| `#recycle` | Synology's recycle bin |
| `$RECYCLE.BIN` | the Windows recycle bin, as it appears on a share |
| `System Volume Information` | Windows volume metadata, written on every share |
| `lost+found` | what `fsck` pieces back together, never what someone put away |
| `Corbeille Keo` | Keo's own trash: what the owner asked to be rid of must leave every count, the search, the timeline and the widget, while staying browsable to be put back |
| any name starting with `.` | `.git`, `.svn`, `.venv`, `.build`, `.gradle`, `.next`, `.tox`, `.Trash`, `.Spotlight-V100`, `.fseventsd`, `.DS_Store`, `._*` |

The comparison is **case-insensitive**: an SMB share is, so `NODE_MODULES` and
`node_modules` name the same directory. Same reasoning as `LivePhotos.key`.

The dot line deserves a note. `FreeboxClient.listPage` already discards every dotted name
before the rule is consulted, so it removes nothing more from the walk. What it brings: the
cleanup below reaches the rows an old build may have written, and the rule stays **the**
answer to "does Keo index this folder?" rather than half an answer split between the
transport and the indexer.

### What the rule deliberately does not exclude

`build`, `dist`, `target`, `vendor`, `Pods`, `bin`, `obj`, `cache`, `tmp`: all proposed, all
refused. They are ordinary words: "Build" may be a building site someone photographed,
"Vendor" a folder of supplier photos. The two errors do not cost the same. A folder indexed
by mistake is a few requests wasted on an artefact directory that weighs a thousand times
less than a `node_modules` anyway. A folder excluded by mistake is photos the owner will
never find again, **without the slightest message**. So the list stays short, and a name
only enters it if nobody would give it to a folder of photos.

The match is exact, never a substring: `node_modules copie` and `mon-node_modules` stay
indexed. `Tests/exclusions.swift` pins both directions.

Excluded folders **stay browsable in Parcourir** (Browse): you can enter them, the files
display, they download. Only the index ignores them. Hiding would be a heavier decision than
the one asked for here, and impossible to recover from with a finger.

### No settings screen

No editable list, no switch. Nine names that cannot be photo folders, plus the dot rule, do
not justify a screen nobody will open, and a misunderstood setting is exactly how photos get
lost in silence. The only real failure mode, a rule grown too greedy, is already visible: the
Indexation screen shows **"Dossiers techniques exclus"** (technical folders excluded) with
the pass's count, and the line opens on the first ten paths set aside. A silent exclusion
list looks like a bug; this one can be read.

### Cleaning up what is already indexed

Ceasing to add is not enough: the owner's index held 4,799 folders and about 48,000 files,
development debris included. `exclusionVersion` in `meta` follows the idiom already in place
(`listingVersion`, `liveVersion`, `readerVersion`): on the first launch that sees a newer
number, `IndexStore` sweeps the `folder` table once and deletes every row with an excluded
component in its path. Files follow by cascade (`ON DELETE CASCADE`, with
`PRAGMA foreign_keys = ON`).

What it does not touch, and this is structural rather than declarative: **only the `folder`
table is targeted**. Favourites, collections, shortcuts and notes are keyed on the path and
have no foreign key to `folder`; they are deliberately outside the index's lifetime. A
favourite set *inside* a `node_modules`, a shortcut to that folder, a note on one of its
files: all survive, and `Tests/exclusions.swift` checks it against real SQLite, the cleanup
replayed twice to show the pass is idempotent.

The filter acts **before** the walk descends, not during: nothing in the indexing lifecycle
changes, a subtree simply never enters it. That is what makes this change safe where the
other optimisation leads are not.

## Thumbnails: scrolling far must not empty the grid

A slow scroll was fine, a long scroll landed on grey cells, and opening a photo or a video
from that point displayed nothing either. Three causes, all in the read path, none in the
network.

**Prefetching stacked up instead of replacing.** Every cell that appeared requested the next
twenty-four rows, each as a separate task. Passing a thousand cells therefore left tens of
thousands of pending requests, all for rows long gone off screen, and all **ahead** of the
one where the reader had just stopped. Deduplication caught none of it: the key only entered
`inFlight` once the task was scheduled, so the same file was requested again as many times
as it was flown over.

`PrefetchWindow` replaces that queue with a **single window**, overwritten on every
instruction and emptied by two drains. What has been passed is forgotten: nobody is looking
at it, and the disk cache answers if the reader scrolls back up. It is a pure structure,
outside the actor, so that `Tests/prefetch.swift` can push it through a thousand
instructions in a row and check that one window and two drains remain.

**All decoding was serialised on the actor.** A `Task { }` created in an isolated method
**inherits the actor**: disk read, decode, JPEG encode and cache write therefore ran on the
pipeline's executor, one thumbnail at a time. The `Gate(limit: 4)` bounded a queue that was
already serial, and a cell arriving on screen waited behind everything already queued. The
`Task` became `Task.detached`, and `produce` / `still` / `frame` are `nonisolated`. The
actor keeps only what is its own: the memory cache, the tasks in flight, the window.

**The viewer waited for its thumbnail before starting its work.** `PhotoPage` chained
"thumbnail, then full file"; with the thumbnail coming from the congested pipeline, the page
stayed black when the download could have started straight away. The two now run in
parallel, and whichever arrives first is displayed; the thumbnail does not overwrite an
image already sharp.

Incidentally, `still` no longer waits for the capture date to be written to SQLite: that is
a side effect of the thumbnail, not its reason for being, and making it wait put every cell
behind whatever the indexing pass was writing.

### Checking by hand

`Tests/prefetch.swift` covers the window; the rest needs the device and a real library:

- **Long scroll**: open a folder of several thousand photos, scroll in one go to the middle,
  let go. The visible cells must fill within a second or two, regardless of the distance
  covered.
- **Open from there**: tap a photo right after that scroll. Something must appear at once,
  the thumbnail or the sharp image, whichever wins, never a black screen that lingers.
- **Video from there**: same gesture on a video, playback must start as it would from the
  top of the folder.
- **Scroll back up**: scroll back to the top, thumbnails already seen come back from the
  disk cache instantly.
- **During indexing**: repeat the first three while the indexing screen is working. That is
  the case where the SQLite actor is busiest.

## Search

A dedicated tab, carried by `TabRole.search`: iOS puts it where it puts search everywhere
else, apart, at the far right, instead of forcing a fifth equal tab into the row. The other
four switch to unfilled symbols (`symbolVariants = .none`), which a tab bar applies as
`.fill` by default; the row breathes.

And **a single source: the local index**. The box is never queried.

The deal is explicit: search answers in a few milliseconds, it works with the box switched
off, and it only sees what has been indexed. A folder never walked does not appear. The
screen says so ("la recherche porte sur les N dossiers déjà indexés", search covers the N
folders already indexed), with a button to the analysis, rather than letting a "aucun
résultat" (no results) lie by omission.

### Accents

`LIKE` only ignores case for ASCII: `Été` would never answer `ete`. So a SQL function
`fold()` is registered on the connection (`registerFold`), which folds case and diacritics
on the Swift side. The price is a scan of the `file` table instead of an index walk: a few
milliseconds at our scale. The ceiling is noted in the code: if the index grows a lot, a
folded column and its index will be needed.

The SQL wildcards `%` and `_` are escaped: a file can legitimately be called `100%_brut`.

### Documents too

The index only kept photos and videos: a `Contrat.pdf` was counted in the folder's weight
and nowhere else. It was therefore unfindable, and missing from a grid painted from the
cache. The walk now records the whole list, documents included, **recorded, never read**:
there is no capture date in a PDF, fetching its first kilobytes would buy nothing.

Folders already stamped would stay complete forever, so their files would never appear.
`listingVersion` clears the stamps once: every folder is relisted, no file is reread
(`read = 1` is untouched).

A period filter necessarily excludes documents, which have no date. That is intended, and
the "Fichiers" (files) filter says so.

### Finding the place again

A result is shown stripped of its folder, which is precisely the bearing you want back once
you have found it. Long-press any result → "Aller dans *…*" (go to …). Also applies in
Favourites and Collections, which lose the same bearing; pointless in a real folder, you are
already there.

`BrowserSource.parent(of:)` is deliberately outside SwiftUI so it can be checked: it returns
`nil` at the root and for any path we do not know how to split, never an invented folder.

### Period

One axis, three states: all periods, one year, or an interval between two dates. Not a year
*and* a range side by side: two controls restricting the same thing end up contradicting
each other. `SearchQuery.Period` carries the three cases and computes the window in seconds
itself: inclusive bounds, whole days (same date at both ends = that day, not that instant),
and bounds put back the right way round if reversed.

### Folders

A folder matches on **its name**, never on its path: searching `Photos` must not return the
two hundred subfolders of `/Photos`. A folder that matches also brings up what it contains.
Type and period filters exclude folders, which have neither.

Results go through the same `BrowserView` as everything else (`BrowserSource.results`): same
grid, same viewer, same selection, same downloads.
## Live Photos

An iPhone Live Photo copied to a NAS arrives as two ordinary files: `IMG_4821.HEIC` and
`IMG_4821.MOV`, same stem, same folder. The pairing iOS kept in the `PHAsset` metadata is lost
in the copy, and nothing in the files says they belong together. The result: a library that
looks twice as full as it is, and a grey twin next to every photo.

Keo reunites them on the only evidence left, the name. The `.MOV` disappears from the grid; in
full screen, a button in the bottom bar plays the video: muted, one pass, tap again to stop.
Its mere presence says the photo has one: the "LIVE" badge in the top-left corner that used to
say so has been removed, it was ugly and redundant.

Two attempts preceded this button, and both failed under the finger. **Long press**, as in
Photos: you don't know how long to hold or whether anything is happening. **The badge itself
as a button**: top left is the corner furthest from the thumb. Hence the rule already written
in the code, *"Bottom: everything you actually do, within thumb reach"*, applied here too.

So the bar moves to **five slots of equal width** instead of fixed spacing, and the fifth stays
empty on a photo without a video. Placing it only when it exists would slide the heart out of
thumb reach when going from a Live Photo to an ordinary one.

### The name is not enough: Apple's identity

A real case showed it: an `IMG_0988.HEIC` and an `IMG_0988.MOV` with no relation whatsoever,
merged into a single moment because the iPhone's counters cycle through the same numbers. A
real video was silently disappearing.

Apple writes a **shared UUID** into both halves of a Live Photo, MakerNote 17 on the image
side, `com.apple.quicktime.content.identifier` on the video side, and Photos itself requires
them to match. The filename is just a convention laid on top. Pairing therefore becomes an
identity, and the name only serves to designate candidates.

**Measured before being written**, twice:

- On 120 photos drawn at random: identifier present in **80.8%**, and the figure is
  *identical* at 24 KB and at 128 KB. So it isn't truncation: an ordinary photo simply has no
  identifier. (The date, for its part, is at 95.0% then 96.7%.)
- On 60 **real pairs**: 57 identical, **0 contradictions**, 3 with an identifier on one side
  only.

### Why silence does not unpair

The recommendation said a single carrying side is enough to reject the pair, since a Live
Photo video always carries one. The measurement demands caution: the probe cannot tell "read,
no identifier" from "read failure". Unpairing on silence would have cost correct pairs to buy
nothing: the reported case carries an identifier **on both sides**.

So the rule is: **only an explicit contradiction rejects the pair**. Both halves read, both
carrying, and both different. As long as one side has not been read, the name rule applies
exactly as before: no flag day, the index converges as reads go by.

**Pairing has never crossed folder boundaries**: the rule requires the same `folder_id` on
the SQL side, and only works on the media of a single folder on the Swift side. The real case
came from elsewhere: **two different iPhones** whose counters cycle through the same numbers,
and whose photos ended up in the same folder.

Across the whole library, once the migration had run: **13,882 matching pairs, 71
contradictions, 227 with a single carrying side, 40 with no identifier at all**. The 71
contradictions are 70 real videos that were hidden behind an unrelated photo.

The cost is bounded by construction: only a video whose name matches a photo in the same
folder is a candidate. On the photo side, the identifier arrives in the prefix already read:
free.

**An isolated `.MOV` stays a visible video.** That is everything not shot on an iPhone, and
hiding it would lose it.

#### "Not read" is not "no identifier", and that had been lost twice

The whole doctrine above rests on a three-valued verdict: *found*, *absent*, *I need more
bytes*. An audit found two places where the third value was being overwritten by the second,
that is, where ignorance was presenting itself as certainty.

`metaChildrenStart` returns a `.bail` that sometimes means "this `meta` is too small to hold
anything" (certain absence), sometimes "the four probe bytes haven't been fetched yet" (ask
again). The date path propagated the inner verdict; **the identifier path flattened both into
`.absent`**. Bytes never read thus became "no Live Photo identifier", and the driver recorded
that `nil` as "ordinary video": a real pair unpaired, permanently, with nothing to catch it.
Reachable as soon as a `moov` exceeds the 512 KB slurp with an unfavourable chunk geometry,
that is, on large clips. `Tests/videodatechecks.swift` builds that exact geometry and shows
the two scanners disagreeing.

The same flattening existed one floor up, on the indexer side. The group that probes the
*video* side of a pair committed `read = 1` even when the scan had thrown (`Undecided`, network
cut) without incrementing `failures`, so the folder was stamped complete and the video never
read again. Yet it is precisely its date that settles the 227 one-sided pairs. The group now
returns a `Result`, like the photo one: a legitimate verdict is committed, a throw is counted,
reported, and retried on the next pass. That is exactly the population the
`identityVersion = 2` migration had once had to catch up on.

The lesson fits in one sentence, and it holds beyond Live Photos: **a dropped connection gets
retried, it never gets recorded.** A `catch` that returns the same thing as an empty success
is a bug that cannot be seen.

The rule lives in `LivePhotos`, outside SwiftUI, because it must hold in three places, a
fresh listing from the box, a listing replayed from the index, and the `UPDATE` that marks the
database, and a rule that drifts between them shows the video on one side and hides it on the
other. On the SQL side it is the same function, registered on the connection under the name
`stem`, like `fold` for accents.

And it did drift: a fresh listing from the box carries neither identifier nor date, so
`FolderContents` re-paired on name alone at every refresh: the video that identity had freed
went back into hiding as soon as the box answered. `IndexStore.enrich` now copies onto the
fresh listing what the index already knows, *before* pairing.

### The one-sided 227s: the date decides

The real case, in a real folder: `IMG_0985.JPEG` read end to end, no identifier;
`IMG_0985.MOV` carrying one. Two possible stories, and the right one changes per file. Either
the photo was re-encoded by a tool that lost Apple's MakerNote, and the pair is real:
unpairing it manufactures a visible duplicate. Or the real half is elsewhere and the video is
a separate film: keeping it paired hides a real video, which is the only serious fault.

What tells them apart: **the dates**. The two halves of a Live Photo are written within a few
seconds of each other, the photo's date is already in the index, and the video's comes out of
the same `moov` as its identifier, so it is read in the same window, for free, and recorded.

The rule, held in all three places: **a single carrying side and two known dates that diverge
by more than sixteen hours, the pair comes apart.** A missing date keeps the pair (hiding
wrongly loses a video, showing a duplicate is only cosmetic) and the index converges as reads
go by, like everything else.

Sixteen hours, not a few seconds, because of a trap already pinned here: the photo's EXIF
date is a naive local time, reduced to an epoch by *this* device's time zone, whereas the
video's `creationdate` carries its original time zone. A real pair taken abroad therefore
lands up to ~13 hours apart once both are reduced to an epoch. No false pair the date could
catch lives that close: two iPhones cycling through the same counter do so months apart. The
false pair taken *on the same day* remains the rule's accepted limit: the error is in the
right direction, at worst it hides what was already hidden.

Three mechanical consequences:

- `identityVersion = 2` re-queues **only** the videos of one-sided pairs whose date is
  missing: ~227 reads of two or three requests, not a general re-read.
- The companion now carries its own date in the database. All date aggregates (years, months,
  loaded days, "that day", "undated") therefore filter on `live = 0`: the moment is already
  counted by its photo, and an undated companion does not make the *moment* "undated".
- `ReadBench.oneSided` (since removed) judged the whole library **before** the queue made the
  verdicts permanent: it read the video date exactly as the indexer was going to, and traced,
  per pair, the gap and the verdict, then the totals. The result is below, "The one-sided
  227s, judged". What the probe guaranteed, `Tests/live.swift` keeps without it:
  `IndexStore.oneSidedPairs` and the Swift rule are held against each other and must return
  the same verdict.

### The cache returns everything, the grid applies the rule

`IndexStore.listing` returns the companion along with the rest, and it is `FolderContents`
that hides it: the same code as for a fresh listing from the box. Filtering in SQL looked
cleaner, but a folder opened from the cache then had no `.MOV` to pair: no "live" badge, no
playback under the finger, until the box answered. Two paths, two behaviours, for a rule meant
to be unique.

The `live` column serves the queries that have no `FolderContents` to lean on: search, tile
covers, the widget's photos, the counters.

### What is hidden stays indexed

Hiding a file from the grid must never hide it from the index: the sweep would erase it, and
the viewer would have no video left to play. Companions are therefore recorded, and probed for
the only two things their pairing depends on, the identifier and the date, read in the same
`moov` window. Nothing else: the rest of their content is not worth a request.

They also count in the folder's **weight**, which must say what the NAS occupies, not what is
visible. The media counter, for its part, counts moments: a Live Photo is one.

The migration re-reads nothing from the NAS. A single `UPDATE` on the `file` table marks every
folder already indexed at first launch, governed by `liveVersion`.

## Undo

Removing three favourites at once took them out of the list instantly, and the list was the
only place they existed: nothing left to find them with. None of this touches the NAS, so none
of it is dangerous, but it is **unrecoverable**, which in practice is worse.

A banner *and* a shake, deliberately both. The shake is the iOS mechanism, but nobody
discovers it: alone, the feature would exist without existing. The banner makes it visible;
the shake lets you go further back, up to eight steps.

Undoable: favourites (adding as well as removing, multiple selection included), adding to a
collection, pinning a folder, and writing or erasing a note. For the note, the previous text is
captured **before** the write: clearing the field deletes the row, and there would be nothing
left to read back.

A swipe down dismisses it without waiting the five seconds. The step stays on the stack (the
shake still undoes it), the banner has simply stopped demanding attention.

The banner is placed in two spots: above the tab bar, and again in the viewer. A
`fullScreenCover` is drawn over the root, so an overlay placed on the root would be invisible
from the photo.

### A single place that knows something changed

A thumbnail's markers (favourite, collection, note) are read once per load. Each screen
therefore refreshed its own where the action happened, which worked as long as the action
happened there: favouriting from full screen left the grid behind with the old markers, and an
undo refreshed nothing at all.

Every change to personalisation already goes through the `Undoer` to be reversible. So it is
the `Undoer` that carries a revision number, and every screen watches it. One source, instead
of a refresh to copy into each new call site.

The shake sensor is a zero-sized first responder, for lack of a shake gesture in SwiftUI and
because the alternatives are *swizzling* `UIWindow` or a deprecated window list. It gives up
first responder as soon as a text field claims it, which is the intended behaviour: while
typing, a shake belongs to the field's undo.

## Notes

A note on a photo, a video or a folder. It is the only personalisation whose **content**
changes, and that changes everything for sync: for a favourite, presence is enough to settle a
conflict, so `INSERT OR IGNORE` handles it all. Two devices can however hold *different texts*
for the same note. The row therefore carries its own `modified`, and the guard is in the SQL
statement itself:

```sql
ON CONFLICT(path, size) DO UPDATE SET body = excluded.body, modified = excluded.modified
  WHERE excluded.modified > note.modified
```

An older edit arriving late cannot overwrite a newer one. Replaying the journal re-emits the
note's date, never the replay's, otherwise a stale note would pass for the freshest.

An emptied note is a **deleted** note, not a row containing `""` that search would surface on
any query.

Nothing is written on the NAS: a sidecar file next to the photo would be writing content, and
that is precisely what the app never does. Its only gesture on the NAS is putting a file into
its trash. Notes live in the index, next to the favourites, and go
through the same CloudKit mirror.

The note is part of the item's text for search: writing "EDF bill" on a photo is the only way
to find a file called `IMG_4821.HEIC`.

### The root trap

A subtree's extent used to be written `substr(path, 1, length(?1) + 1) = ?1 || '/'`. At the
root, `?1` is `/` and the expression looks for paths starting with `//`: none. Two live bugs
followed from it, discovered while writing the statistics: `hasChildFolders("/")` answered "no
children" (which lets the indexer skip a folder outright), and `listing("/")` returned no
subfolder, so the root showed empty until the box had answered.

The prefix is now computed in Swift (`Statistics.scopePrefix`) and bound as a parameter. But
the obvious fix reintroduces another in the opposite direction: at the root, `/` satisfies its
own prefix, and the root started to appear **among its own subfolders**, a tile you could enter
indefinitely. Hence the length guard, `length(path) > length(?1)`, which makes "strictly
inside" true in both cases. `Tests/stats.swift` pins all three behaviours, on the real
database, not by reasoning.

The same prefix serves the five subtree queries: tile totals, covers, listing, generation,
weight. Both bounds are bound together, by `bindSubtree`, and that is the whole point of that
function: a forgotten upper bound gives `path < NULL`, which returns nothing and says nothing.
`touchSubtree` had forgotten it on its file branch: the folders of a skipped subtree moved up a
generation, their files did not. `Tests/store.swift` pins it now.

## Favourites, collections, shortcuts

Two levels, because they answer two different gestures:

- **Favourites**: a heart, one tap, from full screen or selection mode. No choice to make when
  you just want to mark a nice photo.
- **Collections**: a deliberate choice, in two steps. A photo can be a favourite **and** in
  several collections.
- **Shortcuts**: folders pinned by long-pressing their tile, with their parent path and the
  totals the index has already counted.

Five tabs: **Accueil · Parcourir · Favoris · Collections · Recherche** (Home · Browse · Favourites · Collections · Search). Shortcuts no longer have one: they are a shelf on the home screen, where you look for them on arrival.

A side drawer would have been the obvious shape, and it is precisely what Apple's guidelines
rule out: navigation hidden behind an icon is navigation nobody finds. Tabs are what Photos
uses for the same split. Tapping the active tab again goes back to its root, and on iOS 26 the
bar shrinks on scroll so as to steal nothing from the grid.

The word "collection" is deliberate: **nothing is created on the NAS**. "Album" would suggest
a folder had been written on the box; the only folders Keo ever creates are those of its
trash.

### When a favourite disappears from the NAS

Nothing is purged behind the user's back. The rule is to distinguish **"absent"** from
**"unknown"**:

- A file whose folder has **never been fully read** is unknown, not gone. Condemning it would
  hide perfectly valid photos.
- A file absent from a folder **carrying a completion marker** has really gone.
- A file found elsewhere **under the same name and the same size** has moved, not vanished:
  its path is silently corrected and persisted. Since the sync identity derives from name and
  size, that move generates no traffic between devices.
- Several matches: no guessing, same doctrine as date adoption.

The unfindable ones show up in a banner announcing their number, and removing them remains
**a deliberate gesture**.

Shortcuts follow the same rule, but didn't really. `resolveFolders`, the counterpart of
`resolve` for a pinned folder, existed, was checked in `Tests/favourites.swift`, and was
called by no production code: a shortcut to a folder gone from the NAS said nothing, it simply
led to an empty grid. That was unfinished wiring, not dead code; the difference matters,
because deleting it would have looked like a clean-up. The home screen's "Épinglés" (Pinned)
shelf now shows "N dossiers épinglés introuvables sur le NAS" (N pinned folders not found on
the NAS) with a **Retirer** (Remove) button, and stays visible even when every shortcut is
missing: a shelf that disappears explains nothing.

### They outlive the index, not the other way round

`favourite`, `shortcut`, `collection` and `collection_item` are **keyed on the path**, not on
an index row. A sweep, a "Tout relire depuis zéro" (re-read everything from scratch), or a
folder unreachable one evening must never take someone's favourites with it. It is checked:
the checks wipe the whole index and require favourites, collections and members to still be
there.

They are also the only thing that deserves to outlive the device: that is exactly what the
iCloud sync below mirrors, and nothing else.

A collection borrows from the index the capture date it already knows, so it sorts and groups
exactly like a folder.

## The "À supprimer" pile

The owner wants to be able to get rid of files. The first step is a pile kept on the phone:
**« Mettre de côté » sets a file aside**, and nothing else (it was « Supprimer », which said
what the button does not do); the pile works away from home, which is
two thirds of the time. Emptying it into « Corbeille Keo » on the box is the separate door
described in the next section, the only one that changes the NAS.

- **The gesture.** First slot of the viewer's capsule, last line of a grid's long-press menu,
  first action of the selection bar. A file at a time, any kind, **never a folder**: folder
  tiles have their own menu and `DiscardPile.eligible` refuses them anyway. No confirmation,
  because nothing is destroyed: the banner says « Mis de côté · Annuler », a shake goes
  further back, and the viewer moves on to the next photo as Photos does.
- **Where it lives.** A `discard` table in `index.sqlite`, keyed on path + size like
  `favourite`, and moved with it when `resolve` repaths a file. A new table rather than a
  column on `file`: no default value can ever claim the library was set aside (the schema
  migration trap). It outlives « Tout relire depuis zéro », and it is **not journalled to
  iCloud**: one person's marks must not show up on another's phone.
- **Hidden, not purged.** The `file` row stays, so putting a file back is instant and the walk
  keeps seeing it as present. Grids filter the listing through `DiscardPile.split` (a hidden
  item is kept aside, so an undo brings it back without asking the box); every query that
  shows the index adds `kept()` / `keptByID()`: search, years, « Ce jour-là », the morning
  reminder, « Dernières photos », « Derniers ajouts », folder covers and date spans, the
  statistics, the widget. What is deliberately left alone: folder weights and media counts
  (`folder.bytes`, `media_count`), which say what the NAS occupies — and the file is still on
  the NAS — and the indexing counters.
- **Live Photos.** The still takes its `.MOV` along only under the study's strict rule,
  `DiscardPile.companion`, judged on what the index knows of the folder: the video carries an
  identifier equal to a still's of that name (both read, both equal), **and** the last still of
  that name is leaving (dropping the JPEG while keeping the HEIC keeps the video). Any doubt
  and the video stays — in a grid it then becomes a visible video again, which is cosmetic;
  taking a real video along with a homonymous photo would lose it.
- **The pile itself.** « À supprimer · N fichiers · X Go » in the home Bibliothèque card, only
  while the pile is not empty. It opens an ordinary `BrowserView` on `BrowserSource.discards`,
  pushed through `\.stackPath` like every grid (no new destination). « Tout remettre » in the
  toolbar, « Remettre » per file (menu, selection, viewer). A still comes back with the video
  that left with it. At the head of the grid, a sentence says what waits, how heavy, that
  nothing has moved on the Freebox yet, where it will go and how it comes back
  (`DiscardPile.waiting`, `DiscardPile.destination`). « Envoyer dans la corbeille », at the
  foot of that grid, is the next section.
- **Widget and reminders.** The pile's revision is part of the widget's render signature, and a
  change to the pile replans the mornings, so neither waits for the next pass.

### Checking the pile by hand

On the device, box reachable or not (nothing here needs it):

1. Open a folder, long-press a photo: « Mettre de côté » is the last line, in red. Tap it: the tile
   leaves, the banner says « Mis de côté ». « Annuler »: the tile comes back where it was.
2. Long-press a folder tile: no « Mettre de côté ».
3. In full screen, the trash is the first slot. Tap it: the viewer moves to the next photo; on
   the last photo of a folder it closes. « Annuler » from the banner in the viewer brings the
   photo back into the pager and the grid.
4. Select three files, trash in the selection bar: « 3 fichiers mis de côté ».
5. Home: « À supprimer · 4 fichiers · … » appears in Bibliothèque. Tap it: the grid shows the
   four. « Remettre » on one, then « Tout remettre »: the row disappears from Home.
6. A Live Photo whose two halves were read (the Live button plays): set it aside, then open
   the pile: one tile, Live still playable. Put it back: the folder shows it paired again.
7. A photo shot on today's date in an earlier year: set it aside, « Ce jour-là » no longer
   shows it; search by its name finds nothing; Statistiques count one photo fewer that year.
8. A photo pinned in the widget's folder: set it aside, leave the app, the widget redraws
   without it.
9. Kill and relaunch: the pile is still there. On a second device on the same iCloud account,
   the pile is empty.

## Keo's trash

The pile is emptied into **« Corbeille Keo »**, a visible folder at the root of the volume,
and nowhere else. The box has no trash of its own and `fs/rm` is final, so Keo never calls it:
it **moves**, on the same volume, and the owner empties the trash by hand from the Finder or
Freebox OS. The worst a bug can do is put a file in the wrong place, where it stays intact.

**The door.** `TrashTransport` (`Keo/Freebox/TrashTransport.swift`) is the only type that
changes the NAS. Two routes, a closed enumeration: `fs/mkdir` and `fs/mv`, the latter with
`mode` fixed to `skip` (whatever already sits at the destination stays, and so does the file
that would have replaced it). No generic request. Its arguments come only from the box:

- `ListedFile`, out of a fresh `fs/ls`, carrying the path **exactly as the box spelled it**
  in base64. The documentation insists that two Unicode spellings of « Spécial » are two
  files; a path rebuilt from the index is never sent back. Folders and links never become one.
- `TrashFolder`, out of an `fs/info` on a path under `/<volume>/Corbeille Keo/` that the box
  confirms is a real directory, not a link. `..`, `.` and separators are refused before any
  request.
- `TrashedFile`, out of an `fs/ls` of a folder of the trash: a file (never a folder, never a
  link) inside a batch, carrying the path it came from, read in its own path.
- `OriginalFolder`, out of an `fs/info` on a `TrashedFile`'s folder of origin, which the box
  confirms is a real directory **outside** the trash.

The door has two moves and their types are the whole rule: `move` takes `ListedFile`s into a
`TrashFolder`, `restore` takes `TrashedFile`s back into **their own** `OriginalFolder` (a
mixed batch is refused before any request, names compared byte for byte). So a move always
has one end in the trash, by type. The compiler is part of the guarantee:
`checkTrashTypesCannotBeForged` asks it to compile code that fabricates either type from a
string, or calls a route the door does not expose, and requires a refusal.

**The trash mirrors the tree.** `/NAS/Perso/Photos/IMG_1234.HEIC` goes to
`/NAS/Corbeille Keo/2026-12-06 11h42/Perso/Photos/IMG_1234.HEIC`. No name can collide within a
batch, the way back can be read in the trash itself by any device or by the Finder, and Keo
writes no manifest on the NAS, which would be writing content. One trash per volume, derived
from the first component of the path: a move across volumes would be a copy then a delete.

**A batch, in order** (`TrashBatch`, Foundation only):

1. `TrashPlan` decides, purely: which files, grouped by source folder (one `fs/mv` each), into
   which folder of the trash, and which Live videos go along — the pile's own rule,
   `DiscardPile.companion`, re-judged at the last moment in case an identifier was read since.
   A still and its video share a folder, hence a call and a destination.
2. A fresh listing of the source folder. Only what it shows **with the size the index knows**
   is moved; a file replaced or gone since is left out and stays in the pile. Names are
   compared **byte for byte**: Swift's `String` equality holds a composed and a decomposed
   « é.jpg » equal, the box holds them apart, and matching the wrong one would move a file
   nobody chose.
3. The intention, in `trash_intent`, **before** the request: one row per file.
4. The trash's folders, one level at a time, each believed only once `fs/info` confirms it.
   A `mkdir` that fails because the folder exists is fine; one that succeeds over nothing is
   not.
5. `fs/mv`, then `fs/tasks/{id}` until `done` or `failed`. A move the box has not finished
   after two minutes (queued behind another task, paused in Freebox OS) or whose answer was
   lost is **not judged**: if `fs/tasks/` still lists a move into that folder, or cannot be
   read, the journal stays open. Judging it would call "stayed" a file the box is about to
   move, and close the only record that could catch it.
6. Fresh listings of the source and the destination. **The index follows what the box shows,
   never the answer to the request**: gone from the source and present in the trash is moved;
   still in the source is not, whatever the task said; gone from both is « introuvable »,
   counted apart. One transaction removes the moved rows from `file`, `arrival` and `discard`,
   clears the source folder's stamp so the next pass relists it, and closes the journal.

Nothing in the indexing lifecycle is touched: no sweep, no completion path, only rows removed
and a stamp cleared, which the normal pass already knows how to handle.

**A kill in the middle** leaves rows in `trash_intent`. At the next launch, with the box
reachable, `TrashBatch.resume` asks `fs/tasks/` first, leaves alone any move the box has not
finished, then lists the two folders of each other interrupted move and settles them with the
same verdict. It never moves anything again: a file still at its source stays in the
pile. Only intentions older than the current process are considered, so a launch cannot
settle a batch it is itself running. The journal survives « Tout relire depuis zéro »: it
describes the NAS, not the index.

**What is kept.** Favourites, notes and collections are keyed on the path and nothing purges
them: putting a file back must find them again. The confirmation says how many are concerned.

**The gesture.** At the foot of the pile's grid, **« Envoyer dans la corbeille »**, filled in
the accent (the system's red on grey read at 2.94:1, and nothing here destroys), shown only
once the box has answered a listing within four seconds (away from home the hostname still
resolves, to an address that never answers). One confirmation for the whole batch: « 42
fichiers · 1,2 Go iront dans « Corbeille Keo » sur la Freebox. Rien n'est effacé : la corbeille
se vide à la main… Dont 3 favoris, 2 fichiers avec une note et 31 vidéos de Live Photos. »
The banner then says « N fichiers dans la corbeille », and what did not go, apart. « Rien n'a
été déplacé » is said only when that was verified; a move nobody could check is announced as
« Lot à vérifier au prochain lancement ». Its « Annuler » puts the batch back (below); the
rest of the undo stack is emptied, since an earlier « Remettre » would otherwise put back into
the pile a file that is no longer where it was. The pile's revision moves, so the widget redraws and the mornings are
replanned at once.

**Excluded from the index, still browsable.** `Corbeille Keo` joins `FolderExclusion`: out of
search, the timeline, « Ce jour-là », statistics and the widget, but it opens in Parcourir like
any excluded folder, which is where « Remettre en place » lives. `exclusionVersion` moves to 2, so a
device that indexed a trash made elsewhere before this version forgets it once.

### Putting back

Two ways in, one path: **« Annuler »** on the banner right after a batch (or a shake, while it
is the last step) puts back every file that reached the trash; **« Remettre en place »**, in
the context menu of a file under `Corbeille Keo` in Parcourir, puts back that file, and the
videos of its name in the same folder of the trash when it is a still. No new destination, no
confirmation: nothing leaves the NAS. The rule for videos is looser than on the way in on
purpose: every file of a folder of the trash came from the same folder, so the worst a
homonymous video can do is go home too, and the trash is out of the index, so its Live
identifiers were never read.

**Where back is** is read in the trash itself: `/NAS/Corbeille Keo/2026-12-06 11h42/Perso/a.jpg`
came from `/NAS/Perso/a.jpg` (`KeoTrash.original`). Any device, or the Finder, can tell.

**In order** (`TrashBatch.restore`):

1. A fresh listing of the folder of the trash. Only what it shows with the same name, byte
   for byte, the same size, and a path leading back to that very folder goes back; anything
   else is « introuvable ».
2. The folder of origin, confirmed by `fs/info`. **A folder that is gone is never recreated**:
   that would be creating a folder outside the trash. The files stay, and the banner says
   « resté dans la corbeille : le dossier n'existe plus ».
3. A listing of that folder: a name taken again since is not even asked for — « resté dans la
   corbeille : la place est prise ». `skip` would keep it in the trash anyway; knowing it first
   is what lets Keo say why.
4. The intention in `trash_intent`, with a `direction` column (0, the default, is the way in,
   which every row written before the column was).
5. `fs/mv` in `skip` mode, followed in `fs/tasks`, and the same verdict from two fresh
   listings, the trash as source and the folder of origin as destination.

**The index without a re-read.** When a batch is settled, what the index knew of each file
that reached the trash is copied into `trashed` (path of origin, size, capture date, read,
kind, Live flag and identifier, and the arrival's date). Putting it back restores the `file`
row and the `arrival` row **with its first date**, so the photo does not climb to the top of
« Derniers ajouts », clears the folder's stamp so the next pass relists it, and moves the
pile's revision, so the widget redraws and the mornings are replanned. Favourites, notes and
collections were never touched and find their file again. A file Keo has no memory of (put in
the trash from the Finder or another device) gets no invented row: the next pass reads it like
any newcomer. Put back is not « back in the pile »: the pile was emptied by the batch, and
undoing the batch undoes the move, nothing more. What stayed in the trash keeps its memory
for a later try. `trashed` lives outside the index's lifetime, like the journal.

**A kill on the way back** is settled like one on the way in: at the next launch `resume`
groups intentions by direction, leaves alone what `fs/tasks` still moves into the folder of
origin, and settles the rest with `settleRestore`.

### What the box does, verified on /NAS/Keo-test

On 6 December 2026, in a folder of copies the owner made for the purpose, with a separate
app (« Keo banc d'essai ») paired on the box so that Keo's own token was never re-paired, and
writes refused by the bench script outside `/NAS/Keo-test` and `/NAS/Corbeille Keo`. The four
points the study left to the box:

| Question | What the box did |
|---|---|
| Is `explorer` enough for `fs/mkdir` and `fs/mv`? | Yes. The bench app has `explorer` and not `settings`; `mkdir` answered `success` with the new folder's base64 path as `result` (the documentation shows none), `mv` started a task that ended `done`. Keo's own token asks for nothing more |
| Is a move on one volume a rename? | Yes. 0.03 to 0.5 s from POST to `done`, `total_bytes` 0, size unchanged, and the file's modification date **kept** (`1796561311` before and after) |
| What does `fs/mv` do when `dst` does not exist? | **It renames the file to `dst`**, Unix style: `FAC000733.pdf` moved to `/NAS/Keo-test/absent` became a file called `absent`, and the task said `done`, `error: none`. Hence the rule: create the folder, confirm it with `fs/info`, and only then move into a `TrashFolder` — a type that cannot name a folder the box has not confirmed |
| What happens to the source folder? | Its modification date moves to the instant of the move (`1796561900` → `1796561971` → `1796561987`). This box returns **no `filecount`**, neither in `fs/ls` nor in `fs/info`, so the walk's « this folder changed » rests on the date alone, which does move. Keo clears the folder's stamp after a batch anyway |

Two more things the box showed: `fs/tasks` keeps `nfiles` and `nfiles_done` at 0 even for a
finished move, and reports `src` / `dst` as clear paths rather than base64. Neither is used to
decide anything: the listings after the move are.

**A real batch, through Keo's own code** (`TrashPlan`, `TrashBatch`, `TrashTransport`,
`IndexStore`, compiled as is on the Mac, only the app identifier swapped for the bench's): four
files of `/NAS/Keo-test` set aside, including `Capture d’écran 2026-11-14 à 15.07.33.png`,
whose name carries a typographic apostrophe and accents.

```
avant   /NAS/Keo-test : 13 fichiers, dont Capture d’écran….png, FAC000845.pdf,
                        IMG_2870.HEIC, IMG_2871.HEIC ; /NAS/Corbeille Keo : path_not_found
[keo] trash batch=2026-12-06 13h59 moves=1 files=4
[keo] trash source=/NAS/Keo-test listed=13 kept=4 changed=[]
[keo] trash mkdir path=/NAS/Corbeille Keo confirmed
[keo] trash mkdir path=/NAS/Corbeille Keo/2026-12-06 13h59 confirmed
[keo] trash mkdir path=/NAS/Corbeille Keo/2026-12-06 13h59/Keo-test confirmed
[keo] trash mv task=3 state=done error=none done=0 ms=441
[keo] trash settled source=/NAS/Keo-test moved=4 stayed=0 vanished=0
après   /NAS/Keo-test : 9 fichiers, les quatre absents
        /NAS/Corbeille Keo/2026-12-06 13h59/Keo-test : les quatre, mêmes tailles, mêmes dates
        index : les quatre lignes retirées, pile vide, journal vide, dossier à relire
```

**From the iPhone, with Keo's own token** (build 196): the owner set aside `FAC001305.pdf`
and `IMG_2873.HEIC` in Keo-test, opened « À supprimer », and confirmed.

```
[keo] 14:27:47.578 trash door reachable=true
[keo] 14:28:00.749 trash batch=2026-12-06 14h27 moves=1 files=2
[keo] 14:28:00.776 trash source=/NAS/Keo-test listed=8 kept=2 changed=[]
[keo] 14:28:00.815 trash mkdir path=/NAS/Corbeille Keo/2026-12-06 14h27 confirmed
[keo] 14:28:01.297 trash mkdir path=/NAS/Corbeille Keo/2026-12-06 14h27/Keo-test confirmed
[keo] 14:28:01.645 trash mv task=5 state=done error=none done=0 ms=348
[keo] 14:28:01.686 trash settled source=/NAS/Keo-test moved=2 stayed=0 vanished=0
```

Read back afterwards from the bench: both files in `…/2026-12-06 14h27/Keo-test/` with their
sizes and dates, gone from Keo-test; the device's `index.sqlite` has an empty pile and an
empty journal. So `explorer` is enough for Keo's own token too.

The first build tested on the iPhone never showed the button: the probe was a `.task` on a
`Group`, and a `Group` hands its modifiers to its children — of which there were none until
the probe had answered. `TrashBar` now hangs it on a stack that always exists, and traces
`trash door reachable=`.

**The way back, through Keo's own code, on 6 December 2026** (same bench, same rules).

« Annuler » right after a batch of two files:

```
Keo-test avant : CFE Initial Les Mées.pdf, FAC001465.pdf, IMG_2872.HEIC, absent,
                 linkedin-yield.zip, macosicons 2.zip
[keo] trash mv task=6 state=done error=none done=0 ms=489
[keo] trash settled source=/NAS/Keo-test moved=2 stayed=0 vanished=0
Keo-test après l'aller : CFE Initial Les Mées.pdf, absent, linkedin-yield.zip, macosicons 2.zip
corbeille …/2026-12-06 14h43/Keo-test : FAC001465.pdf, IMG_2872.HEIC
[keo] restore source=/NAS/Corbeille Keo/2026-12-06 14h43/Keo-test listed=2 kept=2 taken=[] changed=[]
[keo] restore mv task=7 state=done error=none
[keo] restore settled into=/NAS/Keo-test moved=2 stayed=0 vanished=0
issue : 2 fichiers remis en place
Keo-test après le retour : CFE Initial Les Mées.pdf, FAC001465.pdf, IMG_2872.HEIC, absent,
                           linkedin-yield.zip, macosicons 2.zip
corbeille …/2026-12-06 14h43/Keo-test : vide ; index : les deux lignes revenues, date de prise
de vue comprise, sans relecture ; pile et journal vides
```

The place taken: `FAC001465.pdf` put in the trash, then another file put in Keo-test under the
same name from the bench (standing in for a copy from the Finder). « Remettre en place »:

```
[keo] restore source=…/2026-12-06 14h44/Keo-test listed=1 kept=0 taken=["FAC001465.pdf"]
issue : 1 resté dans la corbeille : la place est prise
```

No move was asked of the box; the squatter was untouched, and once it had gone the same gesture gave
« 1 fichier remis en place ». The folder of origin gone: a file put by the bench in
`…/2026-12-06 14h07/Dossier disparu/` (so its origin is `/NAS/Dossier disparu`, which does not
exist) gave `restore origin gone path=/NAS/Dossier disparu` and « 1 resté dans la corbeille :
le dossier n'existe plus », and `/NAS/Dossier disparu` was still absent afterwards.

A kill in each direction, the process killed right after the box finished the move and before
anything was settled, then relaunched:

```
[banc] kill -9 simulé après : trash mv task=12 state=done
journal : IMG_2872.HEIC/toTrash ; index : IMG_2872.HEIC encore là ; pile : IMG_2872.HEIC
[keo] trash resumed intents=1 moved=1 stayed=0 vanished=0 unsettled=0
index : IMG_2872.HEIC retiré ; pile et journal vides

[banc] kill -9 simulé après : restore mv task=13 state=done
journal : IMG_2872.HEIC/fromTrash ; index : IMG_2872.HEIC absent
[keo] trash resumed intents=1 moved=1 stayed=0 vanished=0 unsettled=0
index : IMG_2872.HEIC@1600000000 revenu avec sa date ; journal vide
```

Not verified on the box: a Live Photo pair (the test folder holds HEICs without their `.MOV`;
both rules are checked in `Tests/`), and a kill on the device itself. Both are in the plan
below.

### Checking the trash by hand

On the iPhone, at home, with a folder of copies of no value (never a real album):

1. Set aside a photo, a Live Photo whose Live button plays, and a PDF of the test folder. Open
   « À supprimer »: « Envoyer dans la corbeille » sits at the foot of the grid.
2. Airplane mode, reopen the pile: the button does not appear. Back on the home Wi-Fi: it
   appears within a few seconds.
3. Tap it: one dialog, « Envoyer dans la Corbeille Keo ? », with the count, the weight and
   « Dont 1 vidéo de Live Photos ». Favourite one file and add a note to another beforehand:
   both are counted. « Annuler »: nothing happens, the pile is intact.
4. Confirm: the banner says « 4 fichiers dans la corbeille » (photo, Live photo and its
   video, PDF). The pile empties, the Home row disappears.
5. Parcourir → the volume: « Corbeille Keo » → the batch folder named after the minute → the
   original path → the four files. The test folder no longer shows them, from the Finder too.
6. Search for the moved photo by name: nothing. « Ce jour-là », statistics and the widget no
   longer count it.
7. The favourite is still in Favoris (as « introuvable » once the folder has been relisted);
   do not « Retirer » it if it will be put back.
8. Kill the app during a batch of a few dozen files (swipe it away right after confirming),
   relaunch at home: the banner says what reached the trash, the pile keeps what did not, and
   `trace.log` has a `trash resumed` line.
9. Set aside a file, replace it on the NAS by another of the same name and a different size
   from the Finder, then empty the pile: « 1 resté dans la pile »; the new file is untouched.
10. Right after a batch, tap « Annuler » on the banner: « N fichiers remis en place ». The
    files are back in the test folder (Finder too), the batch folder in the trash is empty,
    the photos are back in search and in their folder with their dates, and they are **not**
    at the top of « Derniers ajouts ».
11. Parcourir → « Corbeille Keo » → a batch → long press on a Live Photo → « Remettre en
    place »: the photo and its video go home together; the banner says so.
12. Put a file in the trash, copy another file of the same name into the test folder from the
    Finder, then « Remettre en place »: « 1 resté dans la corbeille : la place est prise »; the
    copy is untouched.
13. Kill the app right after « Annuler », relaunch at home: the banner says what came back,
    and `trace.log` has a `trash resumed` line.
14. Empty the trash by hand from the Finder: Keo never offers to.

## Sorting photo by photo

The pile answers "this one goes"; sorting answers "go through these". It is iteration 4 of the
study, and it **writes nothing new to the NAS**: it only fills the pile, and the one way to the
box stays the pile's own « Envoyer dans la corbeille », with its single confirmation.

- **Entry points.** « Trier ces photos » in a grid's … menu (not in the pile, not in Keo's
  trash), and « Trier » in the home Bibliothèque card, which sorts the whole library newest
  first. Both open `TriageView` as a `fullScreenCover`, like the viewer: **no destination is
  declared**, so the `navigationDestination` trap cannot come back through here.
- **The screen.** Dark in every appearance, on the viewer's Lumière light taken from the
  photo on top. Top: ✕, the series title, « 12 / 240 », « Terminer ». Under the deck, the
  capture date (never the modification date) and the weight. Bottom: « Mettre de côté » on the
  left, ↩︎ in the middle, « Garder » on the right. The screen asks « On la garde ? » above the
  photo; the two answers are capsules in words, white and accent, and stack at the largest
  text sizes. **Every gesture has its button**, and the buttons throw the card the way the
  thumb would. Touching the photo fills the screen with the viewer's `ZoomableImage` (pinch,
  double tap), swipes off until « Réduire ». VoiceOver reads the photo by name and date, the
  buttons as « Mettre de côté » and « Garder », and offers both as actions on the top card.
- **The deck** (borrowed from the « Geste » direction). The photos are prints — a white margin,
  a shadow — and the next two lie under the top one, a little lower, smaller and turned,
  alternating along the series; a card straightens only when it reaches the top, so the photo
  being judged reads level. Swiping left is « Mettre de côté », right is « Garder », with a
  stamp (« DE CÔTÉ » in white, « GARDÉE » in the accent, each filled with its button's colours)
  growing as the card leans. **The meaning did not change**: left fills the local pile, right
  marks the photo kept, and nothing leaves for the NAS from this screen.
- **The hand, in `CardDeck`** (pure, checked in `Tests/paquet.swift`): the line is 110 pt, and
  a drag more upright than level never arms. Once armed, the card stays armed 14 pt inside the
  line, so a thumb resting on it does not tick twice. Letting go past the line sends the card,
  **unless the finger was flinging it back towards the middle**: that is how a decision is
  taken back before it is made. Before the line, only a deliberate flick (40 pt of travel,
  momentum carrying it twice past the line) sends it. A sent card flies off its side carrying
  the thumb's slope; an undone card comes back from the side it left by.
- **Keo's three haptics**, sober and nothing else: a light soft tap when the thumb takes the
  card, a firmer rigid tick when it crosses the line (never when it comes back), a solid tap
  when the decision lands — by gesture or by button. None for an undo, none while the card
  merely follows the finger. They are UIKit's impact generators through `sensoryFeedback`,
  tuned in intensity, so they follow the System Haptics setting; the simulator does not
  vibrate, so they are judged on the iPhone only.
- **Reduce Motion**: the card follows the finger but does not tilt, and nothing flies: the
  deck fades from one top card to the next, on a decision and on an undo alike.
- **Legibility**: the words are white or Muted, which Lumière's dark light already holds at
  5:1; the one new ground, the capsules' white at 14 % over that light, is swept in
  `checkCardDeck` (white words at 5:1 at worst, ≈ 8:1 measured).
- **Stills only.** A video has no place in « Trier ces photos », and a Live video follows its
  still under `DiscardPile.companion`, through the pile's own `discard`: never asked about.
- **Favourites are never proposed**: taken out before the first photo and said (« 3 favoris
  gardés d'office »).
- **Decisions are written as they are made.** Garder goes into a local `kept` table keyed on
  **path + size**, like the pile (see « Videos copied twice » for why); the sort still reads
  it by **name + size**, so a copy elsewhere is not proposed again — it was looked at already.
  Supprimer goes into the pile. Both are left out of the next series and counted as done, so
  there is no stored cursor: a series killed at any point picks up at the first photo not
  decided, and the progress still reads against the whole series. `kept` is a new table (no
  default value to trap a migration), outlives « Tout relire depuis zéro », and is never
  journalled to iCloud.
- **Undo without limit inside the series** (↩︎ and the shake, which the screen catches for
  itself): each step takes out exactly what it wrote — the mark, or the still and its video.
  Nothing before the series: an earlier session is not this one's to undo.
- **The recap**, at the end or on « Terminer »: « 38 gardées, 14 à supprimer, 410 Mo » (the
  weight counts the Live videos that went along), the photos set aside in a grid — touching
  one **rescues** it: out of the pile with its video, and kept. Then, when the box answers,
  the pile's own `TrashBar`; it moves the **whole pile**, and the recap says so when the pile
  holds more than this series. Away from home, the photos simply stay in the pile.
- **Away from home**, only what already has a grid thumbnail on the phone is proposed
  (`ThumbnailPipeline.cached(among:)`, one directory listing); the rest is counted and said
  (« 120 photos attendent le retour à la maison »). At home the thumbnail shows at once and
  the original replaces it once downloaded; the next six thumbnails are warmed through the
  pipeline's `PrefetchWindow`.
- **The logic lives outside SwiftUI**, in `TriageSeries` (order, decisions, undo, rescue,
  totals, resume, exclusions) and its three writers; `Tests/triage.swift` checks it pure and
  on the real SQLite, kill and resume included.

### Checking the sort by hand

1. Home, box reachable: « Trier » in Bibliothèque opens « Toutes les photos » on the photo's
   dark light, with « 1 / N » and two prints visible under the top one. Take the card: a light
   tap. Drag it right past the line: a firmer tick and « GARDÉE ». Let go: it flies right, a
   solid tap, the next print rises and straightens. Swipe left: same, « DE CÔTÉ », and the home
   row « À supprimer » shows one file once the screen is closed.
2. Drag past the line, then fling back towards the middle and let go: the card returns, nothing
   is decided, no tap. Rest the thumb on the line and wiggle: one tick, not a buzz. A quick
   flick short of the line sends the card; a slow release short of it does not.
3. The buttons do the same as the swipes, and throw the card; ↩︎ brings back the previous photo, as far back as
   the first of the series and no further. Shake: same as ↩︎. After closing, shake still
   undoes on the home screen (the app's own catcher takes over again).
4. Touch the photo: it fills the screen, pinch and double tap zoom, swipes do nothing;
   « Réduire » comes back.
5. A Live Photo with both halves read: Supprimer, then open the pile: one tile, video inside.
   ↩︎ in the sort takes both out of the pile.
6. A folder with a favourite: « Trier ces photos » from its … menu: the favourite never shows,
   and the line above the first photo says it was kept.
7. Decide five photos, close with ✕, kill the app, relaunch, sort the same folder: it starts
   on the sixth, « 6 / N ». Photos kept earlier never come back; one put back from the pile
   does.
8. « Terminer »: the recap counts and weighs, shows the photos set aside; touch one: it leaves
   the grid and the count. « Envoyer dans la corbeille » shows the pile's usual confirmation
   (the whole pile), and the files arrive in « Corbeille Keo ».
9. Away from home (cellular, box unreachable): the sort proposes only photos already seen in a
   grid, says how many wait, and the recap says the photos stay in the pile — no trash button.
10. VoiceOver: the photo reads its name and date; the buttons read « Mettre de côté », « Garder »;
   the rotor actions on the photo do the same.
11. Reduce Motion on: no tilt, no flight; the deck fades to the next card and an undone card
    fades back. VoiceOver: the rotor offers « Mettre de côté » and « Garder » on the top card,
    the cards underneath are silent.

## Comparing similar photos

The owner's words: « it should find the photos that look alike, put two side by side each
time, with several choices — keep A, keep B, or both — then move on comparing one to one ».
The duel is a sort: it fills the « À supprimer » pile and `kept`, and nothing else. The way
to the NAS is still the pile's own button, in the same recap.

- **Entries.** « Comparer les photos similaires » in a grid's … menu (not in the pile nor in
  Keo's trash), and a row of the same name in the Bibliothèque card, whose detail is « 61
  groupes · jusqu'à 1,2 Go »: the groups still open and what could leave at most — every photo
  of a group but the heaviest, never a protected one, Live videos not counted. A
  `fullScreenCover`, no new destination.
- **Groups**, recomputed every time from the index and the prints, never stored
  (`SimilarGroups`): **twins**, the same name without its extension and the same second of
  capture, anywhere — the 1 137 HEIC/JPEG pairs between the two family folders; **copies**,
  the same name and size, what « Doublons probables » counts; **similar**, within one folder,
  sorted by capture date, neighbours at most 60 s apart whose prints are closer than 0.5,
  chained neighbour to neighbour. The three links are joined, so a twin and the burst next to
  it make one group. Capture dates only. From a grid, the groups touching it come **whole**: a
  twin lives in the other person's folder by definition.
- **Prints** (`FeaturePrinter`): Vision's feature print, revision 2, with the face capture
  quality (revision 3) and the aesthetic score (revision 1), every revision pinned, on the grid
  thumbnail redrawn to **300 px** on its long side — the smallest a grid thumbnail can be, so it
  only ever shrinks. The size is part of the version: a print made at another size is not
  comparable (study: 0.53 apart for the same photo at 400 and 160 px). Stored in
  `similar.sqlite`, apart from the index, keyed on name + size, the vector in `Float16`
  (1.5 KB, lossless here: revision 2 already hands out values a half float holds). A row of
  another version is dropped at opening and computed again.
- **The distance is computed by Keo.** Euclidean on the stored vectors, which is what
  `VNFeaturePrintObservation.computeDistance` returns and what the study's 0.5 is measured
  in. The Swift API's `FeaturePrintObservation.distance(to:)` returns the **square** of it
  (0.18 where `computeDistance` says 0.43): taking it would have silently moved the
  threshold to 0.71. `Tests/similar.swift` pins our distance to `computeDistance`.
- **On demand** (`SimilarityPass`): only the photos with a neighbour within 60 s can join a
  similar group, so only they are printed. From a folder, at home, missing thumbnails are
  downloaded; away from home, and always from the library, only what the phone already holds
  is printed — the 12 GB pass is a folder-by-folder decision, not a side effect. It runs in an
  actor at utility priority, saves every 24 photos, survives the screen being closed, and
  never touches the indexing lifecycle: it starts, waits for and completes nothing there.
- **The duel** (`SimilarDuel`): within a group, in capture order, the first faces the second.
  Garder A sends B to the pile and A faces the next; Garder B the reverse. **Garder les deux:
  the next faces the one just kept** — the later of the two, so in a burst its nearest
  neighbour, the comparison most worth asking — and the earlier is settled. When the group
  ends, what is left goes into `kept`. ↩︎ (and the shake) without limit in the session.
- **Never a loser by default.** Favourites, annotated photos and members of a collection are
  kept: the choice that would send one to the pile is not offered. Two photos already kept or
  protected meeting are both kept without a question. A photo kept earlier may lose: that is
  the point of comparing it.
- **No stored cursor**, as in the sort: a group whose photos are all kept or protected is
  done; a group interrupted halfway comes back without its losers (they are in the pile) and
  starts again from its first photo. `kept` is keyed on the path, so keeping one copy of a
  file never settles the other (it used to: see « Videos copied twice »).
- **The star** is a suggestion, never applied: protected first, then the original HEIC over
  its re-exported JPEG, then sharper faces (both must have faces), then the aesthetic score —
  a difference under 0.05 gives no star rather than a random one (the study's median gap within
  a group is 0.09). It always says why, on screen and to VoiceOver.
- **Screen**: ✕, the group's title (« 3 photos similaires », « Même prise, 2 fichiers »,
  « 2 copies probables »), « 4 / 61 » in groups, « Terminer ». The two face to face, left
  (A) and right (B), as told in « The face-off » below. Touching a photo enlarges it with the
  viewer's zoom and a « Gauche | Droite » switch; at home the original replaces the thumbnail.

### Tuning the threshold

0.5 comes from one folder of one year, measured without looking at the photos. It has to be
judged by eye before it is a constant, and that is the only reason a slider exists: CLAUDE.md
§3 forbids a setting for a value that never changes, and this one has not been chosen yet. So
it is a **debug-build calibration tool, not a preference** (`SimilarTuning`): no Settings
screen, a « Voir les groupes · seuil 0,50 » button on the duel's first screen opening a sheet
with a slider, every similar group with the distance between neighbours, and the pairs that
missed by less than 0.15. The value is remembered so the duel uses what was just judged, and
a release build only knows `SimilarGroups.threshold`. Once the owner settles it, the
constant changes and `SimilarTuning` and the sheet go.

### Measured on the iPhone

Measured on the iPhone Air on 6 December 2026, at home over Wi-Fi, the app in the
foreground, on « Photos Pauline/2023 » (2 837 photos), two slices of the photos that have a
neighbour within 60 s, none of whose thumbnails was on the phone:

| Slice | Photos | Thumbnail (download + decode) | Vision (print + faces + aesthetics) | Total |
|---|---|---|---|---|
| first | 200 | 205 ms a photo | 32.4 ms a photo | 47.4 s |
| next | 400 | 188 ms a photo | 32.5 ms a photo | 88.2 s |

So about **0.22 s a photo, six sevenths of it the network**, one thumbnail at a time. A folder
like this one (about 2 000 photos with a neighbour) takes some 7 minutes the first time; the
whole library, about 13 000 such photos, would be some 48 minutes — which is why the library
entry prints only what the phone already holds. Once a thumbnail is cached, a print costs the
32 ms of Vision alone. The 600 prints take 3.5 MB in `similar.sqlite` (WAL included).

What those 600 prints give, read back from the device's own files: 501 neighbour pairs within
60 s, a median distance of 0.42, 65 % under 0.5. At 0.5, 109 similar groups holding 437
photos, the largest 19; at 0.6, 111 groups but the largest grows to 41 — chaining starts to
drift, a hint that the threshold should not go much higher. The twin rule finds 1 138 groups
in the device's index (the study counted 1 137). The trigger for this measurement was a
debug-only launch variable, removed before the commit: the same trace line
(`similar pass … thumbnail_ms … vision_ms …`) is written by every real pass.

### The face-off

The duel was redone to speak like the rest of the app (KEO-30). The two photos are prints,
side by side on the left photo's light (`LightField`, dark in every appearance like the
sort), under a question, « Laquelle on garde ? », and a sentence `Faceoff` composes from what
the files show: what the two share (« Prises à 4 secondes d'écart, dans « Bretagne » », « La
même prise, en deux fichiers », « Même nom et même poids, à deux endroits »), where they lie
and in what format, then which one has the finer definition and which one weighs less. The
definition is read at home only, from the head of the file for a photo (`PhotoDetails`, 128
KB) and from the `moov` for a video; away from home the sentence says nothing about it rather
than guess. The star becomes a sentence too: « Keo garderait celle de gauche : l'original
HEIC. », or for a protected photo « Celle de gauche est un favori : elle reste, quoi qu'il
arrive. ».

A and B are gone: the sides are « celle de gauche » and « celle de droite », which the eye
finds without a badge. The answers are « Garder celle-ci » under each print, in the accent for
the one Keo would keep (both when it has no opinion), « Garder les deux » and ↩︎. A choice
that would send a protected photo to the pile is not offered at all: its place stays empty
and the advice says why. Their meaning has not changed: the loser goes to the « À supprimer »
pile, exactly as before, and the NAS is only reached by the pile's own button. One haptic per
decision, the deck's drop, and a notch when the last group is done.

The intro is a page with a large figure (« 7 groupes de photos qui se ressemblent »), the end
is the sort's recap with its own words (« Tout est départagé. ») and the empty screens are
`EmptyPage`s. The threshold sheet, debug only, is a quiet link at the foot of the intro.

### Checking the duel by hand

1. A folder with bursts (« Photos Pauline/2023 »), at home: … → « Comparer les photos
   similaires ». The print screen counts up in a large figure, then the intro gives the number
   of groups, what can be freed and of which kinds; « Calibrer le seuil » (debug build) shows
   the groups and the distances.
2. « Commencer »: two prints face to face on the photo's light, « Laquelle on garde ? », the
   day as a memory, and the sentence. In a burst it gives the seconds apart and, at home, the
   definitions; under each print the second it was taken, then format, definition, weight.
   « Garder celle-ci » on the left: the right one leaves for the pile, the left one faces the
   next photo; one firm tick. « Garder les deux »: the next one faces the right one.
3. The last duel of a group moves on to the next group and « 2 / N »; the photos kept are not
   proposed again by « Trier » (the sort).
4. ↩︎ and shaking go back one decision at a time, across groups, to the first and no further.
5. A group with a favourite: the advice says « … est un favori : elle reste, quoi qu'il
   arrive », and the button that would discard it is not there.
6. A HEIC/JPEG twin between the two family folders: « La même prise, en deux fichiers : en
   HEIC dans « Photos Julien › … » à gauche, en JPEG dans « Photos Pauline › … » à droite »,
   the star on the HEIC. Keep the JPEG: the HEIC goes to the pile **with its Live video**.
7. Touch a print: it fills the space, pinch and double tap zoom, « Gauche | Droite » flips; at
   home the original arrives after a moment. The answers then name their side. « Réduire »
   comes back.
8. Close halfway, kill the app, reopen the same folder: the groups already finished are gone
   (« Tout est départagé. » when all were kept), the interrupted one starts again without its
   loser.
9. « Terminer » or the last group: « Tout est départagé. » (or « Comparaison en pause. »),
   the count and weight, and the photos set aside in this session, which a touch rescues.
   « Envoyer dans la corbeille » is the pile's usual confirmation (the whole pile).
10. Home: the « Comparer les photos similaires » row shows the groups and the weight; it drops
    as groups are finished.
11. Away from home: the prints come only from cached thumbnails, and the intro says how many
    photos wait for the way home; from the library at home, it says they are the ones never
    shown, and how to include a whole folder.
12. VoiceOver: each print is one element, « Photo de gauche, HEIC, 12 Mpx, 1,6 Mo, dans
    « … », prise à 18:04:10, suggérée par Keo », with « Garder celle-ci » in its actions; the
    buttons read « Garder celle de gauche, mettre celle de droite de côté », « Garder les
    deux », « Annuler la dernière décision ».
13. On the iPhone only: the tick on each decision and the notch at the end, with « Retours
    haptiques système » on and off. The simulator does not vibrate.
14. AX3 and Reduce Motion: the page scrolls, the answers stack and name their side, nothing is
    cut inside a word; under Reduce Motion the prints lie flat and the next round replaces the
    last without moving.
15. « Vidéos en double »: the same face-off, « Même nom et même poids, à deux endroits : dans
    « … » à gauche, dans « Téléchargements » à droite », duration and 720p/1080p/4K under each
    print at home, « à toi de voir » when no copy sits in a transit folder, and the doubts
    (dates, lengths, a photo of the same name) under the sentence.

## The map

« ce serait bien d'avoir une fonctionnalité où on affiche les photos sur une carte si on a les
infos ». Whether we have them was measured before anything was built.

### Measured on the real index

580 photos drawn at random from the iPhone's `index.sqlite` (250 in Photos Julien, 250 in
Photos Pauline, 80 elsewhere), their first 128 KB read from the box (GET only), parsed with
ImageIO at 24 KB and at 128 KB:

| Folder | Photos in the index | With GPS in the sample |
|---|---|---|
| Photos Julien | 8,033 | 90% (224 / 250) |
| Photos Pauline | 10,733 | 82% (204 / 250) |
| Elsewhere | 194 | 5% (4 / 80) |
| **Library, weighted** | 18,960 | **≈ 84%** |

By year, every year from 2022 on is above 90% in both folders; Pauline's 2021 (28%) and 2020
(0 of 2) are the exceptions, and the undated photos carry none (0 of 92). By format: HEIC and
JPEG 89%, JPG 6% (exports, scans), PNG 0%.

The decisive line is the one about the ladder: **the GPS block was never found on a later rung
than the date.** The 64 photos whose position only appears at 128 KB all have their date only
at 128 KB too; no photo had its date at 24 KB and its position at 128 KB. The two live
in the same EXIF blob. So reading the position costs **no request of its own** — it is read
from the prefix that found the date.

### Storage

Three nullable columns on `file`, `geo`, `lat`, `lon`, added with no default. `geo` is three
states, like `cid`: NULL nobody has looked, 0 looked and there is no position, 1 `lat`/`lon`
hold it. The `kind` trap applies word for word: a `DEFAULT 0` would have stamped every photo
already indexed "no position", and the reread would never have reached them.

- **New files**: the indexer reads the position on the same prefix as the date
  (`PhotoPlace.read`), and wherever its ladder stops, its verdict is final.
- **The thumbnail pipeline** notes a position in passing, but only beside a date; without
  one its prefix may be too short, and "no position" must stay a verdict.
- **Writers that did not look** (an adoption by identity, a document) leave the columns as
  they were: `geo = coalesce(excluded.geo, file.geo)`.

### The reread, for what was already indexed

`PlacePass`, on the model of `SimilarityPass`: apart from indexing on purpose. It starts when
the map opens at home, carries on once the map is closed, and writes only the three columns,
by `UPDATE` over rows whose `geo` is still NULL — never an insert, never `read`, `gen` or
`capture`. Resuming needs no bookkeeping: a row is done the moment its `geo` is no longer NULL,
so a kill loses at most the 64 photos in flight. It replays the indexer's ladder
(`PhotoPlace.climb`, 24 KB then 128 KB) with the indexer's own date test, two at a time, half
the indexer's width, since nobody is waiting for it.

It only targets **dated** photos: in the sample, no undated photo carried a position.
Rereading the 1,465 undated ones would cost network for nothing measured. About 17,500 photos,
~33 KB each on average: roughly 580 MB, once.

### The screen

A cover opened from Home's « Lieux » row, right under « Dernières photos »: another way of
looking at the whole library, not a tool, so neither in « Ranger » nor in the machinery. A
row and not a sixth tab: the tab bar holds five destinations by the owner's choice.

`PlaceClusters` groups positions on a **fixed grid over the world** (Web Mercator, halved at
each level, about six cells across the visible width), not a grid laid over the screen: a
cell does not move when the map pans, so panning never reshuffles a cluster under the finger;
only the zoom changes them. A cluster is drawn as its newest photo with a count, and a tap
opens its photos in an ordinary grid (`BrowserSource.results`), which hides the pile like
every grid; the map's own query hides it too. The cover is the root of its own stack, so it
declares the grid's destinations once, itself.

No place names on the map: a cluster is titled by **when** (« Juillet 2023 », « 2023 »,
« 2019 – 2024 »), not where. Only the info panel names a place (« The place row », below):
one photo, one spot, asked once.

### Checking the map by hand

1. Fresh install over an existing index, at home: Home shows « Lieux · Carte · Lieux lus à
   l'ouverture ». Open it: the bottom capsule counts « Lecture des lieux · N sur ~17 500 »,
   clusters appear and thicken every few seconds.
2. Close the map mid-read, wait a minute, reopen: the count has moved on without the map —
   the pass carried on.
3. Kill the app mid-read, relaunch, reopen the map: the count resumes, it does not restart
   from zero. `trace.log` shows `places pass start todo=` lower than before.
4. Pinch out to the whole of France, then zoom into a town: one cluster comes apart into
   several, then into single photos. Pan without zooming: the clusters stay put.
5. Tap a cluster: the grid opens titled with its month or years, newest first; a photo opens
   in the viewer; back returns to the map where it was.
6. Put a photo of that cluster in « À supprimer », reopen the map: it is gone from the count
   and from the grid.
7. Away from home (mobile data, no VPN): the map opens on what is already known, the capsule
   says « N photos à situer au retour à la maison », and nothing is read.
8. A new photo taken with location on, synced to the NAS, indexed: it is on the map without
   the reread touching it (`places pass start todo=0` if nothing else is pending).
9. VoiceOver on a cluster reads « 12 photos, Juillet 2023 ».

## Videos copied twice

The study counted 182 groups of « same name, same size » across the library, 258 copies for
18.2 GB, nearly all of it videos copied twice — a card emptied into « Téléchargements » and
again into the year's album. The duel of photos already handled copies, but only for stills.
Videos get **the same duel**, not a second system: the same screen, `SimilarDuel`, the same
pile and `kept`, the same recap, the same button to Keo's trash.

- **Entry.** « Vidéos en double » in the home « Ranger » group, under « Comparer les photos
  similaires », with « 182 groupes · jusqu'à 18,2 Go »: the groups still open and what could
  leave at most (every copy but one). Only while there is a group, like « À supprimer ». A
  `fullScreenCover` (`DuelRequest.Scope.videoCopies`), no new destination.
- **Groups** (`Copies.videoGroups`, pure): videos sharing name and size in two folders or
  more, read from the index outside the pile (`IndexStore.duplicateVideos`). No print, no
  pass to wait for. **The moving half of a Live Photo is left out**, by
  `DiscardPile.companion` and nothing else: a `.MOV` that would follow its stills into the
  pile is never asked about; it follows its still. A video beside a photo of its name without
  a proven identity is offered, and the screen says it might be a Live half.
- **Which copy to keep.** The star goes to the copy that looks put away: the other one sits in
  a folder files pass through — « Téléchargements », « Downloads », « À trier », « Copie de … »,
  « … copie », imports, exports, backups, messaging apps (`Copies.transitFolders`, matched on
  any folder of the path, accents and case aside, never on the file name). It says why: « L'autre
  est dans « Téléchargements » ». Both or neither in such a folder: no star, and the screen says
  « à toi de voir » rather than guess. The copy put away comes first in its group, so it is A
  and the copies passing through come to face it. The same rule applies to copies of photos,
  after protection and the original HEIC.
- **The doubt is said.** Same name and same size is not a hash (`fs/hash` would be a third
  route to allow, out of scope). The first screen says it, and under each pair Keo adds what it
  sees that contradicts it: capture dates more than 2 s apart, lengths more than half a second
  apart (read from the `moov` by range, at home), a photo of the same name beside one copy.
- **The screen** is the duel's, with each copy's capture date, weight, length, and two levels
  of folder (two copies often differ only above the last one). A play glyph on the thumbnail;
  touching it plays the copy from the box with the system controls, A/B to flip. Away from home
  the thumbnail stays and the screen says playback needs the box's network.

### `kept` moved from the name to the path

`kept` was keyed on name + size, so that a copy of a photo in another album counted as looked
at. For copies that is exactly wrong: two copies share the key, so keeping one marked both,
and the group read as settled before any question — an earlier sort that kept the album's copy
hid the Téléchargements copy from the duel for good. `kept_file` is now keyed on **path +
size**, like the pile, and follows a file the index repaths alongside favourites and the pile.

« Trier » keeps its own reading: a photo is done when a row of that **name and size** exists,
wherever, so a copy in another album is still not proposed again — one look per photo is the
sort's promise. Only the duel, whose question is precisely « which copy », reads the path.
The price: a file moved by hand on the NAS without the index seeing it move loses its mark in
the duel — one more question, never a lost file.

The old rows are carried over at opening (`adoptLegacyKept`): each becomes one row per file
the index knows under that name and size. When several copies share it, each gets a row —
the old table cannot say which one was looked at, and re-asking questions already answered is
worse than leaving those few photo copies as they were (the sort and the duel only ever kept
stills, so no video is affected). A row that matches no file yet stays in the old table and is
tried again at the next opening, so an index being rebuilt does not swallow what was sorted.

### Checking the copies by hand

1. Home, « Ranger »: « Vidéos en double · N groupes · jusqu'à X Go » under « Comparer les
   photos similaires ». With the study's library, about 182 groups and 18 GB.
2. Tap it: « N vidéos rangées deux fois », what can be freed, and the line on « même nom et
   même poids ». « Commencer ».
3. A copy in « Téléchargements » against one in an album: the album copy is on the left with
   the star, « Keo garderait celle de gauche : l'autre est dans « Téléchargements » ». Under
   each print: its folder (from the level where the two paths part), then format, definition
   and length (at home) and weight.
4. Touch the left one: it plays from the box with the system controls; « Gauche | Droite »
   flips. « Réduire » comes back. Away from home: the thumbnail and the line about the network.
5. « Garder celle-ci » on the left: the right copy goes to the pile, the next group comes,
   « 2 / N ». « Garder les deux »: the group ends and never comes back.
6. Kill the app, reopen « Vidéos en double »: the groups decided are gone; the home line has
   dropped by as many groups.
7. A group of two videos at different dates, or whose lengths differ: the warning line under
   the pair.
8. A Live Photo copied into two folders (HEIC + MOV each time): its `.MOV` never shows up as a
   video copy.
9. A photo kept earlier by « Trier » in one album, with a copy elsewhere: « Comparer les photos
   similaires » now offers the pair (the old build would have skipped it), while « Trier » on
   the other album still does not propose the copy again.
10. « Terminer »: the recap speaks of videos; touching one rescues it. « Envoyer dans la
    corbeille » is the pile's usual confirmation.
11. VoiceOver: « Vidéo de gauche », its format, definition, length, weight and folder,
    « suggérée par Keo » on the star.

## iCloud sync of personalisation

`Keo/Sync/` mirrors the five kinds of personalisation (`favourite`, `shortcut`, `collection`,
`collection_item` and `note`) into the **private** CloudKit database, via `CKSyncEngine`.
System framework, so still zero dependencies. The index, for its part, **is not synced**: it
is bulky and rebuilds from the NAS; personalisation is irreplaceable and weighs a few hundred
KB.

**SQLite remains the source of truth.** CloudKit is a mirror, and the engine never decides
anything: it pushes what the journal gives it and applies what it receives.

Three ideas carry everything else:

- **Deterministic `recordName`** (`SyncModel.swift`): a record's name is a stable hash of the
  user's action, "this file is a favourite", "this folder is pinned". Two devices adding the
  same favourite write *the same* record: the addition is idempotent and the duplicate
  conflict disappears by construction. A collection is identified by its **name**; renaming
  it is therefore a deletion of the old identity plus a creation of the new one, members
  included, costly in records, but two devices each creating "Vacances" on their own end up
  with only one.
- **A change journal** (`sync_pending` in `IndexStore`), written **in the same transaction**
  as the change it reflects. A kill can therefore neither lose a change nor invent one: the
  row survives until the server acknowledges it, and resending it is harmless since the name
  is deterministic. One row per record: add then remove collapses to the last operation.
  Applying a *received* change never goes through the journal: that is what forbids two
  devices from bouncing the same change back to each other forever.
- **Last writer wins, per record, with a deliberate bias towards resurrection.** A remote
  deletion is ignored while a local addition is not yet pushed; a remote addition cancels a
  pending local deletion. In the twisted cases, a favourite reappears rather than disappears:
  an extra favourite is removed again in one tap, a favourite lost in silence is
  unrecoverable. Clocks only settle between two *additions* of the same record, whose content
  is identical by construction, the identity being in the key, so a skewed clock can at worst
  pick the other device's addition date, never lose a favourite.

### The edge cases, and what the code does

| Case | Answer |
|---|---|
| No account, iCloud off for Keo, parental controls | `status = .off`, the app is exactly the app from before, local, with a discreet line at the bottom of the personalisation tabs. Never a dialogue |
| iCloud account change | The account identifier is remembered in `meta`. A **different** account arriving wipes personalisation and the journal (`wipePersonalisation`): two people are never mixed, neither by pushing one's data to the other nor the reverse. A **sign-out** wipes nothing: the data stays local |
| Extended offline | The journal accumulates, collapsed per record; on return, `CKSyncEngine` pushes and the deterministic names absorb the duplicates |
| App killed with pending sends | The journal is in the change's transaction; the engine's state is persisted (`sync-state.json`). A row only leaves the journal on acknowledgement, and only if it hasn't been rewritten during the round trip |
| Reinstall | Until the first fetch has completed (`syncFetched`), an empty tab shows "Récupération en cours" (recovery in progress) instead of "Aucun favori" (no favourites): empty-because-nothing-has-arrived is not empty-because-there-is-nothing |
| First launch with local data (the current user) | `seedSyncJournalIfNeeded` journals everything that exists, once (`syncSeeded`). Deterministic names guarantee zero duplicates on the server side |
| Zone deleted in Settings → iCloud → Storage | Local is the source of truth: the zone is recreated and everything goes back up, without turning pending deletions into additions |
| Quota full | Discreet message, the journal keeps everything, it resumes when space comes back |
| `retryAfter`, rate limiting, expired change token | Handled by `CKSyncEngine` itself; that is the reason for this choice |
| `serverRecordChanged` | Last writer wins; if local wins, the retry is built **on** the server record (system fields archived in the journal) so as not to collide again |
| Rename against rename of a collection | Each being deletion + creation, both collections remain, with the same members: visible and repairable in one gesture, rather than one of the two renames lost in silence |
| Deletion against member addition | The addition wins: a member received for a vanished collection recreates it |
| Deletion loop | Impossible: applying a remote change journals nothing, so nothing goes back out |
| **SQLite rejects a received change** | The engine counts records as consumed as soon as the handler returns, so a `try?` lost them for good. The failure **freezes the state file**: the pre-fetch token stays on disk and the next launch asks again for exactly what was rejected. Losing the state costs a refetch, losing the data costs favourites, and the sync line says so in French instead of keeping quiet |
| **`userRecordID()` fails offline while the account is available** | The journal is no longer handed to the engine until the identity is bound. Without that, `adopt` was not called but the send went out: on a device that had changed account since last time, the former owner's data could go up before the promised clean-up. The window was narrow (`nextRecordZoneChangeBatch` re-reads the journal at send time) but nothing guarantees `.switchAccounts` precedes the first batch |

### Configuration: what the owner must do by hand

The repo already contains `Keo/Keo.entitlements` (CloudKit, container
`iCloud.com.oasutalab.keo`, `aps-environment`, app group) and the background modes
`remote-notification`, `processing` and `fetch`, the last two for `ContinuedIndexing` and
`PeriodicDiscovery`. The **simulator** build passes as is. For a device, once, in Xcode, with
your Apple team declared in `Local.xcconfig` (see `Signing.xcconfig`):

1. Keo target → *Signing & Capabilities* → check that the **iCloud → CloudKit** (container
   `iCloud.com.oasutalab.keo`) and **Push Notifications** capabilities appear; automatic
   signing then registers the App ID and creates the container.
2. First launch in debug: the schema (`Personalisation` type, encrypted fields) creates itself
   in the **Development** environment on the first record.
3. Before any distribution: [CloudKit Console](https://icloud.developer.apple.com) → container
   → *Deploy Schema Changes* to **Production**. Without that click, a TestFlight/App Store
   build cannot write anything.
4. **App group, for the widget.** **Keo** *and* **KeoWidgetExtension** targets → *Signing &
   Capabilities* → **App Groups** must list `group.com.oasutalab.keo`. Both entitlements files
   already declare it; what is missing is its registration on the App ID side, and that click
   is what does it.

   `xcodebuild` cannot do it: on the command line the build fails with "*Provisioning profile
   … doesn't include the App Groups capability*" for both targets, until Xcode has been opened
   once. It is not a project defect: compilation and assembly pass (`CODE_SIGNING_ALLOWED=NO`
   shows it), only signing waits for that trip through the UI.

### The sync line only speaks when it has something to say

`SyncFootnote` used to say "Synchronisé avec iCloud" (synced with iCloud) permanently, at the
foot of Favourites, Collections and the home screen. A stable state, true for months, asking
nothing: a line that reassures permanently is furniture, the same disease as the folder report
in the indexing row.

So it is silent on the two stable states, "Synchronisé avec iCloud" and "no iCloud", and keeps
the transient half: recovery in progress, sync in progress, offline, error. Those deserve a
line precisely because they end, and because they explain a list that moves on its own or is
not yet complete: `SyncRecoveryView` only covers the *empty* list, a non-empty list in
mid-recovery had only this line to say so.

The home screen is the exception and asks to be reassured (`SyncFootnote(reassures: true)`):
it is the room you come to check that everything is in its place, the Library card is just
above, and "everything is here" is what you come to read there. When it is silent, it returns
`EmptyView` and the `safeAreaInset` carrying it folds away with it, leaving no empty band.

### Checking the rest by hand

Everything pure (names, journal, acknowledgements, resurrection, renaming, seed, zone,
account change) is covered by `Tests/sync.swift`. What requires the real iCloud cannot be
simulated:

- **Two devices**, same account: favourite added on A → appears on B within seconds; deleted
  on B → disappears from A without coming back.
- **Offline**: aeroplane mode on A, ten changes, aeroplane mode on B, conflicting changes,
  then network: convergence without duplicates, the contested favourite survives.
- **Kill**: change then kill the app from the switcher before sync; relaunch: the change still
  goes out, once (visible in the CloudKit Console).
- **Reinstall**: delete the app, reinstall: "Récupération en cours" then everything comes
  back.
- **Zone deleted**: Settings → account → iCloud → Storage → Keo → Delete Data; at the next
  launch everything goes back up.
- **Account change**: sign out of iCloud (the data stays), sign in with another account (it is
  wiped, the other account's data arrives).

### Migration and refusal

Nothing to migrate: the local tables do not change, the journal is added to them. On first
launch with an account, what exists goes up by itself (the seed above). No setting in the app:
iOS already provides the switch (Settings → account → iCloud → Keo), and turning it off simply
brings back the previous behaviour: all local, nothing lost, the journal waits. Taking it out
of the system to duplicate it in the app would be a second place to get it wrong.
## Widget

**The app pre-renders, the widget only opens files.** The extension links only Foundation,
SwiftUI, ImageIO and AppIntents. No Keychain entitlement, no sockets, never any SQLite.

The other option would have been to share the index through the App Group. It was ruled out
for a simple reason: **the index contains no pixels.** It stores `(folder_id, name, size,
capture, read, kind, gen)`: paths and dates. Sharing it would mean migrating the owner's
irreplaceable database to gain nothing but a file name and a blur. And `IndexStore.open()`
runs eight writes before its first `SELECT`: four `ALTER TABLE`s, one `UPDATE`, then
`retryDatelessAfterReaderChange`, `repairKinds` and `migrateFromJSON`, not counting the
schema's `CREATE TABLE`. A 30 MB extension that the system can kill mid-transaction must
never run that.

The only pixels that exist are 400 px thumbnails in `Caches/`, purgeable and LRU-evicted by
the app itself, and only for photos already scrolled past.

### Why there is no networking in the extension

1. The app is **LAN only**, and the phone is away from the home Wi-Fi two thirds of the day.
   A networked widget would spend its life showing a failure.
2. Sharing the token would mean a `keychain-access-groups` entitlement and rewriting the item
   under a new group. Losing that token costs a physical trip to the front panel of the
   Freebox, and it has already happened once. Besides, `Keychain.service` is
   `Bundle.main.bundleIdentifier`, which is `com.oasutalab.keo.KeoWidget` in the extension:
   it would silently look in the wrong service.
3. 30 MB for the whole process, when `ThumbnailPipeline.still()` can fall back to a 40 MB
   download.
4. `NSLocalNetworkUsageDescription` in an `.appex` raises a **second** permission dialog,
   attributed to something the owner never sees.
5. An extension without `FreeboxClient` cannot write to the NAS, even by accident.

### What the app writes

In the foreground, with a live client, `WidgetRenderer` takes the twelve most recent captures
from the **subtree** of each pinned folder, runs them through the existing thumbnail pipeline
at 1200 px, and writes the lot to `group.com.oasutalab.keo/Widget/`:

```
Widget/widget.json                  the manifest, written atomically
Widget/<sha256(path)>/<sha256(file path)>
```

The names are hashed because a NAS path is not a file name: it carries slashes and could
carry `..`. The extension therefore joins flat hexadecimal, which cannot climb out of the
container.

- `completeUntilFirstUserAuthentication` protection, **not** `complete`: the widget refreshes
  with the phone locked, and unreadable files would empty it every time.
- Rendering is **skipped entirely while the `Indexer` runs**: it is deliberately a single
  serial reader, and a second one would bring back the doubled traffic that had just been
  removed.
- Once an hour, **unless the set of pins has changed**: pinning a folder must not wait an hour
  to show up.
- Unpinned folders and photos that dropped out of the top 12 are removed from the container
  on the way; otherwise it would grow indefinitely.

### The folder list

It comes from the **`shortcut`** table: folders the owner has already chosen by long-pressing
their tile. Curated, typically fewer than fifty entries, no new interface, and the rendering
cost is bounded by construction. If a folder is not offered, the answer is a long press; the
widget's settings sheet says so.

Configuration goes through an `EntityQuery`, not a `DynamicOptionsProvider`: the choice must
persist by a stable identity, the Freebox path, and be re-resolved when the list changes. An
options provider stores the value instead of a reference and goes stale at the first pin.

`widgetAccentedRenderingMode(.fullColor)` is mandatory: without it, the home screen's tinted
mode flattens photos into white silhouettes. For a photo widget, that is a bug.

### The four widgets, and what each size shows

A bare photo does not say which folder it comes from: "you just see the folder's latest photo
rather than the folder's name". Each size therefore carries its text, on a dark gradient at
the bottom of the image: not a shadow, which would vanish against a white sky.

| Size | **Keo** (one folder) | **Ce jour-là** (on this day) | **Raccourcis Keo** (shortcuts) |
|---|---|---|---|
| Small | One photo, the name over it. No room for anything else | One photo, "il y a 7 ans" (7 years ago), the date | *not offered: a single tile is already the folder widget* |
| Medium | One photo, the name and the context line | Three photos side by side, each with its "il y a N ans" | Three tiles: the folder's most recent photo, its name |
| Large | Mosaic: one featured, three in a strip | Featured plus strip, each cell dated | Two rows of three tiles |

The context line reads "14 595 photos · 2009 – 2024". Its two halves are optional in the
manifest, and **omitted** when missing: on a folder the index has not finished, the count is
genuinely unknown, and falling back to the number of images would give twelve, the
pre-rendered covers, not the folder. Never a zero, never an estimate.

Mosaic = one featured photo plus a strip, not a fixed grid, because the strip shortens by
itself when the folder offers fewer photos: four cells, then three, then two, then the
featured photo alone. A grid would have had to repeat a photo to stay square.

**"Ce jour-là"** is the only one of the three whose content is different tomorrow, so the only
one that gives a reason to look at the home screen. It has no configuration intent: a day is
not chosen, it is today. Three states rather than one:

- photos, with "il y a N ans" **computed** from the year: storing the sentence would make a
  widget archived on 31 December say "il y a 7 ans" in January;
- nothing today, which is the case most days for a modest photo library: "Rien ce jour-là
  dans les années passées" (nothing on this day in past years), said flatly, not dressed up
  as an error;
- a manifest that is not from today: past midnight, its memories are yesterday's: "Ouvre Keo
  pour les photos d'aujourd'hui" (open Keo for today's photos), rather than yesterday's photos
  under yesterday's date. The timeline therefore stops at midnight, since midnight is when
  the answer changes.

The fourth, **"Index Keo"**, is not a photo widget and lives only on the lock screen; the next
section says why.

### "Index Keo": the only number that moves

The brief fit in one sentence: "a statistics widget could be nice". Yet the research that
produced the statistics screen was frankly hostile to vanity numbers, with a simple rule:
*every number shown is a tap towards a grid or a folder; a number you can do nothing about
does not ship*. A widget cannot be tapped towards a grid; all it knows is how to open a link.
"48 212 files" on the home screen would be exactly the decoration that research refuses.

**What was ruled out, and why:**

- **Totals**: file count, size, span, first photo. Already rejected in the app ("it only
  survives as the denominator of the banner: alone, it flatters without teaching anything"),
  and a widget does not make them any better.
- **"~23 GB recoverable · 1 940 probable duplicates"**, yet the most tempting lead. Two
  reasons to refuse it. First, this number's honesty *is* its caveat: "même nom et même
  taille, ce n'est pas une empreinte" (same name and same size is not a fingerprint), four
  lines of section footer in the app. A small widget has room for the number and none for the
  caveat, and a number stripped of its caveat is precisely a number not to be believed.
  Second, the action is not a widget's to take: Keo only puts files in its trash after one
  confirmation in the app, and the trash is then emptied by hand. A chore displayed every day
  on the home screen, with no way to carry it out from there, is not actionable, it is
  guilt-inducing furniture.
- **The most photographed day, the year that stands out.** These are historical records: they
  no longer change. And the one thing that changes every day in Keo already has its widget,
  "Ce jour-là", which does it with photos.

**What remains, and it is the only one:** index coverage. A fifteen-year library moves by
fractions of a percent per month; the index, though, advances by thousands of files between
two glances, and its progress asks for something: opening Keo and letting it run. It is also
the only number in the app that has an **end**: the day everything has been read, the
complication says so and the owner removes it. A totals widget never had that moment, because
it never had a job.

**Lock screen only**, two families: `accessoryCircular` and `accessoryRectangular`. Three
reasons, all deliberate:

1. **It is machinery.** "Machinery visible everywhere is the disease that makes Immich look
   like an admin console": that is the argument that took indexing out of every folder's sort
   menu. An indexing tile on the home screen, next to "Ce jour-là", would make exactly that
   mistake again. A lock screen complication is the only place in the system where a status
   light is the expected content.
2. **`systemSmall` and above have nothing to put in their pixels.** Two lines of text in
   158 × 158 pt is 80 % empty space, which would have to be furnished with a vanity number.
3. **`accessoryInline` is refused**: a single string truncated next to the clock, with no room
   for the word that makes the number honest. "12 400" without "pas encore lus" (not read
   yet) means nothing.

**What it says**, in the words the Library card already uses, and never merged:

| State | Title | Detail |
|---|---|---|
| Nothing indexed | "Index vide" (empty index) | "Ouvre Keo pour le construire" (open Keo to build it) |
| Walk in progress | "3 812 dossiers sur 4 799" (folders out of) | "12 400 fichiers pas encore lus" (files not read yet) |
| Folders done, reading not | "12 400 fichiers pas encore lus" | "Tous les dossiers sont parcourus" (all folders walked) |
| Finished | "Bibliothèque à jour" (library up to date) | "312 fichiers sans date" (undated files) |

**"Pas encore lus" and "sans date" never cross**, and it is not a matter of room: the second
is not even *knowable* until the walk is finished. The order of the branches in
`Coverage.lines` is therefore the honesty rule itself, which is why these sentences live in
`WidgetManifest.swift` rather than in the view; `Tests/widget.swift` holds them.

**The bar is the less advanced half.** Two independent fractions: folders walked, and files
read. A full bar on folders while files remain to be read would promise an end that has not
happened; the other way round, files all read say nothing about folders never listed. The
minimum of the two reaches 1 only when both do. The percentage is **rounded down**: a
displayed "100 %" while two files remain to be read is the one number this widget exists not
to print. And it can **go backwards**, because `knownFolders` grows as the walk discovers
folders; that is true, and the statistics screen already spells out the same thing.

**Tapping opens the statistics**, not the indexing. A widget carries a number, never the
caveat that makes it honest; its tap therefore lands where those caveats are printed, and the
coverage banner at the top of that screen carries precisely the "Continuer l'indexation…"
(continue indexing) button. That is the `keo://stats` destination, new, parsed by `DeepLink`
and presented as a sheet over the current tab: the statistics are the same screen whatever
tab is open, and stacking them under the current stack would bury them.

**This is not a real-time progress bar, and it does not claim to be.** `Indexer` stops on
`didEnterBackgroundNotification`: the index only advances while the app is open. The widget
answers "where I was last night", not "where I am this second". That is exactly the question
"how far along am I?" asks.

Consequence on the app side: coverage is written **before** the two guards in
`WidgetRenderer.refresh`, the `guard !indexing` and the hourly throttle. Neither applies to
five scalars read from local SQLite: no box, no second reader, no thumbnail. The
`guard !indexing`, above all, would freeze the coverage for the whole session it describes.
The write is skipped when nothing has moved, because a reload makes the extension render its
entire timeline, and doing that to redisplay the same number is work for nothing. And the
`stamped` field is **preserved** during that partial write, never refreshed: it is what tells
"Ce jour-là" that its memories are today's.

**Memory**: no photo, so nothing to decode and nothing to retain in the archive. One entry,
five integers: on the order of a kilobyte against the extension's thirty megabytes. That is
why the discussion in the next section does not concern it.

### Timeline length: a memory decision

The timeline has **4 entries spaced 6 h apart**: one background reload per day, out of a
budget of roughly 40 to 70. `reloadAllTimelines()` from the foreground app is not budgeted at
all, and it is what actually provides the freshness; the number of entries never changed
anything there.

The number is constrained by memory, not by freshness. WidgetKit renders and archives
**all** the entries of a timeline in one pass, inside the extension, and each archived entry
retains the photo its view decoded. Covering a large widget costs about 5 MB of pixels
whatever the layout. The 48 half-hourly entries therefore asked well over a hundred megabytes
of an extension that has thirty: it was killed before drawing anything, hence a **black,
empty widget, without even the fallback text**, in medium and large, while the small one (a
quarter of the pixels) got through. Four entries bring the worst case down to 19 MB.

It was **not** a layout problem. `scaledToFill()` does render a size larger than the proposal,
and the `.clipped()` that follows clips against that very size, so it does nothing; but at the
root of a widget the host centres and crops the overflow anyway: rendered, all three sizes
were **100 %** covered, not a black pixel.

The `Color.clear.overlay { … }` that `Photo` uses remains the right form, for another reason:
**inside a stack**, a cell that overflows is measured at its overflowed width and takes its
neighbours' room. A strip of three cells rendered **15 / 70 / 15** instead of 33 / 33 / 33.
That is what would have broken the mosaic and the shortcut tiles.

Each decode is sized to **its cell**, not to the widget: the mosaic's featured photo pulls
1092 px on the long side (3.6 MB in 4:3), the three strip cells 0.4 MB each.

### Where a tap lands

A tap on the widget used to open Keo at the root, which is the other half of "not very
practical in use". The URLs come from `WidgetManifest.link(folder:)` and `link(day:)`, and
the way they are attached is not the same everywhere:

- **folder widget** and **Ce jour-là**: `widgetURL(_:)`, one destination for the whole
  widget, since it shows only one;
- **shortcuts**: one `Link(destination:)` **per tile**. `widgetURL` can only set a single
  global destination, and every tile would open the same folder: the mistake that only shows
  when you tap the second one;
- **Index Keo**: `widgetURL(_:)` to `keo://stats`, the only destination without a parameter.

### Retrieving the shared container from the device

The group container is **not** inside the app's: it has its own domain.

```sh
xcrun devicectl device info files --device <UDID> \
  --domain-type appGroupDataContainer --domain-identifier group.com.oasutalab.keo \
  --username mobile
xcrun devicectl device copy from --device <UDID> \
  --domain-type appGroupDataContainer --domain-identifier group.com.oasutalab.keo \
  --username mobile --source Widget --destination /tmp/keo-widget
```

Check `widget.json` there (folder count, image names) and the JPEG sizes. The app traces the
same thing on every render, in a DEBUG build:

```sh
grep -a "\[keo\] widget" /tmp/keo-console.log
```

### To check by hand

None of this can be simulated: it takes the device, a placed widget, and patience.

- **Lock screen.** Place the widget, lock, wait for a refresh: the photo stays visible. If it
  turns black, the protection class has gone back to `complete`.
- **Before the first unlock after a reboot.** Reboot the phone and look at the home screen
  **without** unlocking: the widget must show a clean empty state, never a broken tile. It is
  the only moment when `completeUntilFirstUserAuthentication` actually refuses the files.
- **Airplane mode.** The widget must keep cycling through its already-rendered photos. If it
  shows anything that looks like a network error, it has learnt to talk to the NAS and must
  be stopped.
- **Folder unpinned under the widget.** Pin a folder, choose it in the widget, reopen Keo and
  unpin it, then let the app re-render: the widget must announce "Ce dossier n'est plus
  épinglé" (this folder is no longer pinned) and above all **not** another folder's photos.
- **Widget placed before Keo's first launch.** On a fresh install, place the widget without
  ever opening the app: "Ouvre Keo pour remplir le widget" (open Keo to fill the widget), not
  a crash.
- **Nothing pinned.** Open Keo with no shortcut at all: "Épingle un dossier dans Keo" (pin a
  folder in Keo).
- **The three sizes of the folder widget.** Place "Keo" in **small**, **medium** *and*
  **large**. All three must show photos and the folder name. This is the check that counts:
  the symptom fixed was a black, empty widget in medium and large, without even the fallback
  text, while the small one worked. If it comes back, it is not the layout, it is memory:
  look for a `KeoWidgetExtension` jetsam in Settings → Privacy → Analytics and shorten
  `WidgetStore.steps` further.
- **The mosaic with few photos.** Pin a folder with **a single** photo, then two, then three,
  and look at the large one: featured alone, then featured plus one, plus two. No empty cell,
  no repeated photo.
- **The two sizes of the shortcuts.** Place "Raccourcis Keo" in medium (three tiles) and
  large (two rows of three). With **fewer than three** pinned folders, the tiles must keep
  their size rather than stretch.
- **Each tile opens its folder.** With at least three pinned folders, tap the **second** then
  the **third** tile: Keo must open the folder of the tile tapped, not the first one's nor
  the root. That is precisely what `widgetURL` cannot do, so that is where the regression
  would show.
- **Tap on the folder widget.** Keo must open on the folder shown, not at the root.
- **Context line.** On a fully indexed folder, the medium one must read
  "14 595 photos · 2009 – 2024". On a folder **being** indexed, the count must
  **disappear**: never "0 photo", which would read as "this folder is empty".
- **"Ce jour-là", all three sizes.** A day that has photos: all three sizes show them, each
  cell with its "il y a N ans", and tapping opens the search on that day. Check that a photo
  from the current year says "cette année" (this year) and not "il y a 0 an".
- **"Ce jour-là" on an empty day.** Most days: "Rien ce jour-là dans les années passées". An
  empty widget or a broken tile would be a failure; that sentence is the expected behaviour.
- **"Ce jour-là" after midnight.** Let the phone pass midnight **without** opening Keo: the
  widget must switch to "Ouvre Keo pour les photos d'aujourd'hui" and above all not keep
  showing yesterday's photos under yesterday's date. Reopen Keo: it fills up.
- **Tinted mode.** Switch the home screen to tinted: the photos stay in colour. If they turn
  into white silhouettes, a `widgetAccentedRenderingMode(.fullColor)` has gone missing; there
  is one, in `Photo`.
- **Widget gallery.** All **four** widgets must appear with their descriptions,
  "Raccourcis Keo" **without** the small size, and "Index Keo" **only** in the lock screen
  section; if it shows up in small, medium or large, a family was added by mistake and the
  machinery tile is back on the home screen.
- **"Index Keo", circle.** Place the circular complication on the lock screen: a ring filled
  to the fraction, the percentage legible in the centre. Check that it does **not** show
  "100 %" while the Library card still announces files to read; the percentage is rounded
  down on purpose, and that is the only possible lie here.
- **"Index Keo", rectangle.** The rectangular complication must fit on three lines with no
  truncation mid-word: title, bar, detail. Compare the two sentences with the "Indexation"
  line of the Library card in the app: they must tell the same story.
- **The two halves of "undated" do not cross.** On an **incomplete** index, the widget must
  never utter "sans date" (undated): nobody has looked at those files yet. On a **finished**
  index, it must no longer utter "pas encore lus". That is the statistics screen's honesty
  rule, carried as is onto the lock screen.
- **The bar during a real indexing run.** Start indexing, let it run, quit the app, look at
  the lock screen: the number must have advanced compared with the day before. It will
  **not** move while you watch it, `Indexer` stops when going to the background, and that is
  the expected behaviour, not a freeze.
- **The bar can go backwards.** On a library where the walk is still discovering folders, the
  percentage can drop from one glance to the next. That is correct: the denominator is the
  folders the index **knows**.
- **Tapping "Index Keo".** Keo must open the statistics as a sheet, whatever tab is shown,
  with the coverage banner and its "Continuer l'indexation…" button at the top. Not the NAS
  root, not the bare indexing screen.
- **Before Keo's first launch.** Place "Index Keo" on a fresh install without ever opening
  the app: "Ouvre Keo", never "0 %" nor a broken tile.
- **Index never started.** Pair the box without starting indexing: "Index vide · Ouvre Keo
  pour le construire".
- **Airplane mode.** Like the other three: no message that looks anything like a network
  error. The widget only reads a file.
- **Build number.** After installing, check that the app starts: iOS refuses an app whose
  extension does not carry the host's version, and the failure happens at install, never at
  compile time.

## Playing a multi-gigabyte video

AVFoundation's very first request to an `AVAssetResourceLoader` asks for **no data**: it
wants the size, the type, and whether byte ranges are supported. The code only set a `Range`
header when there was a data request, so that first one went out unbounded, and `URLSession`
downloaded **the whole file into memory** to answer "how big is it". On a multi-gigabyte
GoPro file, that never comes back: black screen, no message.

Two bytes answer the question just as well. And every request now goes out bounded, including
those asking for "everything to the end": they are capped at a 4 MB window. A short response
is normal and expected; AVFoundation asks again from where this one stops, which is precisely
what makes the cap safe.

Corollary: the announced length comes from `Content-Range`, never from the size received.
Deriving it from the response would make AVFoundation believe the video is four megabytes
long.

## Breadcrumb

It scrolls, it does not truncate. A NAS path can be eight folders deep, and an ellipsis in
the middle hides exactly the part that says where you are. It opens already scrolled to the
end: the folder you are in matters more than the root you came from. The last element is not
a button; you are already there.

**The arithmetic lives outside SwiftUI.** Tapping an element of the breadcrumb means either
popping N levels, or pushing a destination when you arrived sideways (from a search, a
favourite, a widget link) and the stack does not contain what you think. This is precisely
where the "the breadcrumb was looping" bug came from, and it was the last navigation
computation without a check. `Breadcrumb.move(toStep:of:stacked:)` (`Keo/UI/Climb.swift`)
decides, `BrowserView` executes on `\.stackPath`, and `Tests/breadcrumb.swift` pins the three
cases: descent from the root, sideways arrival, and the boundary where the stack is exactly
deep enough.

## Timeline

When sorting by date, the grid groups itself and a rail appears on the right.

- **Three grouping levels**, years, months, days, in the "…" menu.
  On fifteen years of photos, the month view produces
  a hundred and eighty headers; the year view produces fifteen. Cells shrink as you zoom
  out, to see the shape of a year at a glance.
- **Sticky headers**, with the photo count. A folder that fits in a single month groups by
  day: otherwise the grouping would teach nothing.
- Dates come from EXIF as soon as the scan above has run.
- **Density rail.** Each period gets a 5 pt floor before the rest is shared out pro rata: in
  pure proportions, a sparse month became a one-pixel line, invisible and impossible to hit
  with a finger. Year labels keep away from the edges and are only shown 26 pt apart,
  otherwise they overlapped. The height of each segment is the period's share of photos, so
  the shape of the rail *is* the distribution: a long segment is a month where you
  photographed a lot. Year changes are labelled, with at least 64 pt between two: over fifteen years, they
piled up over the grid. And no connecting line after the text: "2025 –" read like a label
missing its value. Drag it to jump straight there.
- **The rail only takes 16 pt at rest**, and widens to 44 pt once the finger has set off
  dragging. It used to take 44 permanently: a third of the right-hand column could no longer
  open a photo, the tap went to the rail. And it now takes 8 pt of travel to arm it, otherwise
  a simple tap counted as a drag and teleported the grid.
- The segment of the on-screen period is highlighted, via the position of the rendered headers.
- **Undated** files form a section at the end of the list rather than disappearing.

The rail fades out in selection mode, and sorting by name goes back to a continuous grid
without sections; slapping months onto it would make no sense.

## Sorting

"…" menu → three orders, remembered for the whole app: newest first (default), oldest first,
by name. Changing the order asks the box for nothing, the sort is local.

Two choices worth knowing:

- **The date is the file's modification date**, not the capture date. The API only returns
  `modification`. Reading the EXIF date would mean downloading a piece of each file before
  being able to sort, which is untenable on a large folder.
- **Folders stay alphabetical.** A folder's mtime says when something was last written into
  it, which is almost never what anyone means by "the date of these photos".

Undated files go at the end, not on 1 January 1970.

## What "undated" really means

Measured on 120 files drawn at random from the 1 584 the index holds as read and undated:

| Verdict | Count |
|---|---|
| Whole file read, no date | **111** |
| Date readable today, so a past failure | 7 (all videos) |
| Date between 128 and 512 KB | 1 |
| No date in the atoms | 1 |

**92.5 % genuinely have no capture date**: 94 `.jpg`, 7 `.png`, 8 `.jpeg`: screenshots,
received images, downloads. No read window will find it, because it does not exist. That is a
useful result: it closes the question.

**Seven videos out of eight nevertheless read perfectly today.** Their blank is not a fact
about the file but a failure at indexing time: read cut short, truncated range.
`videoRetryVersion` puts them back in the queue, the videos only: re-reading all 1 584 to
recover the hundred or so that are videos would cost twenty times the gain.

### Two leads ruled out, with their numbers

- **A third 512 KB window** would recover 1 file in 120. It would have to be paid on *every*
  failure of the first two, about 800 MB of reading for fifteen or so dates.
- **The date in the file name** (`IMG_20190714_103000.jpg`) concerns only 5 files in 120, and
  it is **a different kind of truth**. A label date is not a capture date, and silently mixing
  them would damage the one thing this index promises. The parser exists and stays tested,
  wired to nothing: the measurement it was written for is done, and what it would unlock, a
  label date *announced as such* on the timeline, is a product decision nobody has made.

## The one-sided 227s, judged

Measured on the whole library: **172 unpaired, 5 kept, 0 without a comparable date**. The
kept ones are all **under two minutes** apart; the tightest of the unpaired is at
**14.5 days**, and several exceed a thousand days. The 16 h threshold is far from the data on
both sides: there was no grey area to arbitrate.
## Indexing without being interrupted

The request was "let indexing carry on in the background or while asleep". The investigation
overturned the premise: **a full pass takes a quarter of an hour**, not a night: 41,000 files
at 50-60 per second, plus the listings. The problem was never to hold on for hours, but to not
be cut off for fifteen minutes.

Two answers, from the safest to the most recent:

- **The screen stays awake** as long as the Indexing screen is open and a pass is running. No
  entitlement, no background mode, not a line of the lifecycle touched: the app stays in the
  foreground, so every existing guarantee applies as is. "Plug it in and leave it on that
  screen" is a legitimate product answer.
- **`BGContinuedProcessingTask`** (iOS 26): a pass started *by a tap* survives going to the
  background and locking, with a system gauge and a cancel button. It is the literal answer to
  the request, and it did not exist before iOS 26.

### What the device actually showed

First measured attempt, traces to back it up:

```
20:45:00.091  bgcontinued submitted folders=75
20:45:00.158  bgcontinued began
20:45:03.422  background: running=true continued=true
20:45:03.422  background: tâche continue active, pas de halt
20:45:05.521  bgcontinued progress 25/26
20:45:20.972  bgcontinued progress 144/145
```

**The mechanism works**: the app goes to the background, the `halt()` is skipped, and progress
climbs from 25 to 144 folders without the app in the foreground. That is observed, no longer
assumed.

**Holding up over time is not.** The traces stop dead eighteen seconds after going to the
background, with no closing line: the system reclaimed the process during the lock. "Carries
on in the background" is established; "without interruption while asleep" is not, and it would
be dishonest to write it anywhere other than as measured.

What did hold, on the other hand, is what matters most: **no `walk end`, so no completion
declared, so no sweep**. `resumeWanted` stayed true and resumption at the next launch works.
The worst case remains a pause, never a loss.

### The only line touched in the indexing lifecycle

The background observer skips its `halt()` **only if a continued task has actually begun**, not
if it was merely submitted. The nuance is everything: a request iOS would have refused would
otherwise let the walk run on into suspension, which is exactly the shape of the bug that once
swept the index.

And nothing adds a completion path. That is the review criterion: a diff that creates a new
place where `walkCompleted` can become true is wrong. An expiry goes through the same pause as
the background (`pauseKeepingResume`), so `WalkOutcome.isComplete(cancelled: true)` stays
false, no sweep takes place and resumption at the next launch works as before.

### What was ruled out

- **`URLSession` in a background configuration**: designed for a few large transfers, not for
  41,000 reads of 24 KB. Out-of-process transfers are deferrable and iOS penalises frequent
  wake-ups; the effective throughput would be counted in days. And it would mean rewriting the
  lifecycle that `CLAUDE.md` forbids touching on reasoning alone, for a gain (surviving a kill)
  that `resumeWanted` already covers.
- **The multicast entitlement**: pointless. Keo does unicast HTTP to a hostname that resolves
  to a public IP; iOS does not even classify the traffic as "local network".
- **A nightly `BGProcessingTask`**: dropped in favour of a `BGAppRefreshTask`, the short,
  frequent task iOS grants readily; see "Periodic discovery" just below. The risk named in
  advance is honoured: a 3 a.m. wake-up **never** goes through `Store.reconnectIfPossible`,
  whose failure path deletes the token from the Keychain and would silently unpair the app.
  `PeriodicDiscovery` gives up without trying anything if `Store.shared?.client` is nil.

### Periodic discovery

Without it, Keo only learned a file existed by opening the folder that contains it, or by
starting an indexing run by hand. Until one or the other had been done, nothing signalled that
there was anything new; you had to think of it.

`PeriodicDiscovery` (`Keo/Media/PeriodicDiscovery.swift`) requests a `BGAppRefreshTask` at the
earliest within the hour, and **only lists**. It reads no dates: reading costs one network
round trip per file, and that gesture remains the owner's. What it keeps current is the
knowledge of what exists, after which Home says "N fichiers à lire" (N files to read) on its
own and the "Indexation" row turns amber.

A pass costs little on a library that has not moved: a folder whose modification date and
child count are unchanged is skipped without being listed, technical subtrees are never walked,
nothing is downloaded. On a library that has moved, only the branches that moved are listed.

Four safeguards, in this order: the next request is submitted **before** doing any work
(otherwise an expiry takes the chain down with it); no client or lost authorisation means
immediate abandonment; a pass already in progress wins; and an expiry goes through
`pauseKeepingResume`, so never through a completion path: no sweep can come from a wake-up.

The *handler* is registered in `KeoApp.init`, not in a `.task`: `BGTaskScheduler` requires
registration before launch finishes and **terminates the app** if it wakes it for an identifier
nobody has claimed, and a `.task` only runs after the first render.

**An interrupted discovery resumes as a discovery.** The scope did not survive the intent to
resume: an expiry set `resumeWanted`, and both resumption paths, the next launch and the return
to the foreground, called `start` again without a scope, that is, in read mode. A background
task that had merely listed thus turned into a date read nobody had asked for, which is exactly
what this type refuses to do. Only `.discover` is persisted: `recheck` and `rebuild`
deliberately are not, their purge having already happened at the start of the pass; replaying
it on resumption would erase what the interrupted pass had just rebuilt.

**What remains to be measured on the device.** `Store.shared` is a weak reference set when the
`Store` is constructed, and `@StateObject` constructs nothing until the `body` has been
evaluated. On a cold wake-up, where iOS may launch the process without ever creating the scene,
discovery gives up cleanly (`success: false`) instead of running. In other words: established
on an app still in memory, unverified on a pure background launch. To be hooked up to the
console before writing it any other way: the "measure, don't assume" rule.

## Read benchmark

`Indexer.parallel` was 3 for a long time, out of caution, without ever having been verified. The
right number is a property of the box and the network, not of the code: it is measured.
`ReadBench` (debug builds, button at the bottom of the Indexing screen) read the same 24 KB
prefixes as the indexer, at several levels of parallelism, and traced the throughput to the
console.

**The benchmark no longer exists.** There were five probes: parallelism, Live identifier, pair
verdict, "why undated", one-sided pairs; and all five delivered their verdict; the verdicts are
in this file, that is, where they will be read again. A probe whose answer is written down is
scaffolding, and scaffolding left standing ends up reading as structure: four hundred lines of
tooling, a hundred of them in the middle of the Indexing screen, which made it painful to
reread.

What remains is what counts: the measurements below, and the three precautions above. If one
day the box changes and `Indexer.parallel` has to be re-verified, that is a hundred lines to
rewrite, against four hundred to carry while waiting for a day that may never have come.

Three precautions, each learned by reading a wrong result:

- **One slice of files per level.** Replaying the same files from one level to the next measures
  the box's cache, and each level looks fast in the order it ran.
- **A contiguous window, at a randomly drawn offset.** The first version kept the list order
  from the start, so rerunning the measurement landed on exactly the same photos; the second
  pass gave 243 f/s instead of 52, with a curve that only goes up. That was the cache, not the
  box.
- **Contiguous, and not a shuffle of the whole folder.** The next fix shuffled the pool: every
  level then fell to 30 f/s whatever the concurrency. Reads scattered across eight thousand
  photos are dominated by the head movements of the box's disk, which is not the real load; the
  indexer reads a folder in the order of its listing. Measuring anything other than the real
  load gives a number that is true and useless.
- **Level order drawn at random.** Otherwise a network drift during the measurement
  systematically flatters the levels that ran first.

Photos only: a video's date costs a variable number of requests and would measure the parser.
Writes nothing, neither to the NAS nor to the index.

A single pass is not enough to conclude. The constant only moves on several independent passes
that say the same thing.

### What four passes gave

| parallel | 10:28 | 14:05 | 14:07 | 14:09 | mean rank |
|---|---|---|---|---|---|
| 1 | 36.3 | 42.5 | 22.5 | 21.2 | 7.0 |
| 2 | 52.5 | 43.7 | 40.4 | 30.6 | 5.75 |
| 3 | 48.8 | 60.0 | 91.6 | 31.7 | 4.5 |
| 4 | 63.2 | 64.6 | 64.6 | 50.4 | **2.5** |
| 6 | 56.5 | 71.2 | 153.9 | 40.5 | 2.75 |
| 8 | 70.7 | 59.4 | 164.4 | 42.2 | **2.5** |
| 12 | 67.4 | 63.4 | 60.6 | 42.5 | 3.0 |

Each level is ranked **within its own pass**, not compared with the other passes: absolute
throughput varies by a factor of two from one pass to the next, and an average of raw
throughputs would let the 14:07 pass decide for the other three. That one is to be thrown out:
153 and 164 f/s at 30 Mb/s is cache; started two minutes after the previous one, its random
window overlapped that one's. It is the benchmark's residual limit, and it shows in the
absolute throughput.

Conclusion: `parallel = 3` is below the plateau in all four passes, beaten every time by at
least two higher values. **4** was chosen rather than 8, which has the same mean rank: the gap
is within the noise, and the smaller number leaves more of the box to the thumbnails, the only
cost the benchmark does not measure.

### What to keep of the method

The benchmark is gone; the number and the way to obtain it again stay here. The right number is
a property of the box and the network: it will become wrong again the day the Freebox changes,
the NAS disk changes, or the size of the prefix read moves from 24 KB to something else; the
cost per read decides the optimal concurrency. That day, what would be missing is not the
number, it is the method: it took **three wrong results** before getting an honest one, and
those three lessons are the only things not to lose again.

1. **A distinct slice of files per parallelism level**: replaying the same files measures the
   cache, not the box.
2. **A contiguous window at a randomly drawn offset**: a slice always taken from the same place
   measures a place, not a library.
3. **Level order drawn at random**: without it, network drift during the measurement reads as
   an effect of parallelism.

A hundred lines to rewrite that day, against four hundred to carry while waiting for a day that
may never have come.

## Saving to Photos: a Swift 6 trap

`PHPhotoLibrary.performChanges` runs its block on its own queue,
`com.apple.PHPhotoLibrary.transaction.high`. Written as an instance method of `Downloader`,
which is `@MainActor`, the block inherited that isolation, and Swift 6 then inserts a check
that **traps** as soon as Photos calls it: `dispatch_assert_queue_fail`, on every save.

The symptom was misleading: the crash came right after granting access to the photo library,
so it looked tied to the authorisation. It was not; before granting it, the code simply never
reached that line.

The function is `nonisolated` and `static`, and receives only `Sendable` values: there is
nothing in there for the actor to protect. Found by reading the device's real crash report,
not by reasoning:

```sh
xcrun devicectl device info files --device <UDID> --domain-type systemCrashLogs | grep -i keo
xcrun devicectl device copy from --device <UDID> --domain-type systemCrashLogs \
  --source "Keo-….ips" --destination /tmp/
```

### A Live Photo goes to Photos as a Live Photo

« Enregistrer dans Photos » on a Live Photo used to save the still alone: its `.MOV` is
hidden from the grid, and the export only ever saw what the grid showed. The pair now travels
together, in a single `PHAssetCreationRequest` with the still as `.photo` and the video as
`.pairedVideo`, so Photos rebuilds the Live Photo itself. Photos only accepts two halves that
carry the same Apple identifier. If it refuses the pair, the still is saved alone: a photo
without its movement is better than no photo at all. That is why the files are copied
(`shouldMoveFile` off): the second attempt still has its file.

The share sheet does **not** get the pair. No public API shares a Live Photo through
`UIActivityViewController` (Photos does it with a private bundle), and the two files handed
separately reach AirDrop or Messages as a photo plus a stray clip. The still alone is what
every other app sends. `ExportPlan` holds that rule, and `checkExports` checks it.

### The copies leave the phone

`ReadOnlyTransport.file` writes every original into a folder named by a UUID in `tmp/`, so
the share sheet shows its real name. The viewer's pages already removed theirs. The exports
did not: every share and every save left a full-size original behind, until iOS purged
`tmp/` on its own schedule. Now:

- a share's copies go when the sheet goes, whichever way it is closed, since that is when the
  receiving app has taken them;
- a save's copies go as soon as Photos has answered, success or failure;
- at launch, `Downloader` sweeps whatever a crash or a kill left behind, before anything can
  start downloading.

`TemporaryDownloads` only removes a folder named by a UUID sitting directly in the temporary
directory. Anything else, even one level deeper, is left alone. None of this concerns the NAS,
where nothing is written.

#### Checking by hand

1. Open a Live Photo, export menu → « Enregistrer dans Photos ». In Photos it shows the LIVE
   badge and plays when pressed.
2. Same on an ordinary photo, then on a video: each is saved as it was.
3. Export menu → « Partager » on a Live Photo: the sheet shows one photo. AirDrop it to a Mac:
   one file arrives, the original, with its real name.
4. Cancel the sheet, then share again and send it to Messages: no error. Pull the app
   container (`devicectl … appDataContainer`): `tmp/` holds no UUID folder once the sheet
   is closed.
5. Select several photos in the grid, among them a Live Photo, then « Enregistrer dans
   Photos »: the Live Photo comes back Live, the others as they are.

## The info panel

Swiping up on a photo, or the ⓘ button in the top bar, opens a half sheet with what the file
is beyond the picture: when it was taken, with what, how big, and where it sits on the NAS.
The button is not a duplicate. The swipe is invisible to VoiceOver and to anyone who does not
know it exists. It also replaces the invisible glyph that used to balance the close button.

**Where each row comes from.** The capture date comes from what Keo already knows: the date
the open page read, then the index's. The camera, the lens, the exposure and the pixel size
are read from **the first 128 KB of the file**, through the read-only transport, once per
photo and kept for as long as the viewer is open. 128 KB is the indexer's deep try: on the
measured library, whatever it misses, the file never had. The weight, the folder and the name
come from the listing. A video gets the rows the listing and the index can fill, without
reading anything else.

**The modification date is not a capture date.** When there is no capture date, the panel
says « Prise de vue : Inconnue », and only then adds « Fichier modifié le », under that name.
On a NAS it is the day of the copy, and the panel is not a reason to pass it off as anything
else (CLAUDE.md §5).

**Small rules, in `PhotoDetails` and `PhotoFacts`, checked by `checkInfoPanel` on a JPEG that
ImageIO really writes:**

- « Apple » + « iPhone 15 Pro » reads « Apple iPhone 15 Pro », as Photos says it; « Canon » +
  « Canon EOS R6 » does not say Canon twice.
- An iPhone writes its own name again at the head of the lens; it is said once, on the camera
  row.
- The focal length is the 35 mm equivalent when the file has it, then the aperture, the speed
  and the ISO, in the order a camera prints them.
- Orientations 5 to 8 swap width and height: a portrait photo is stored landscape.
- The folder is the whole path from the volume, since two folders called « 2024 » are common.

The sheet lets the photo underneath stay live up to its half height: paging there moves the
panel to the next photo, as in Photos.

### The place row

« possible d'ajouter la localisation dans la popup Infos d'une photo ? » A « Lieu » row, right
under « Prise de vue » (when, then where), with a small map that does not move and a pin.

- **Where the position comes from.** The map's own reader, `PhotoPlace.tag`, run on the same
  properties the panel already parses from its 128 KB prefix: no second GPS parser, no extra
  read. Before the panel has read the file, the index's copy (`Item.place`) is enough. The
  `0, 0` rule of the map applies: a camera without a fix is not a place.
- **No position, no row.** Never « Inconnu »: a photo nobody geotagged has nothing to say there.
- **The name**, « Montmartre, Paris », comes from Apple's geocoder (`CLGeocoder`), in French:
  the neighbourhood or the named area when there is one, the town (or the département
  without one), and the country only when it is not the phone's region. It is the one place
  where a position leaves the phone, and only to Apple; MapKit's tiles already did for the
  map. No other service.
- **Asked once per spot, ever.** Positions are rounded to three decimals (about 110 m), and
  the answer is kept in the index's `place_name` table, keyed on that rounded spot. « No
  name » (the open sea) is an answer and is kept too; a network failure is not, and is asked
  again next time.
- **Never two requests at a time.** The geocoder refuses a second one and throttles an app that
  asks too often; paging through a holiday under the panel would trip both. `PlaceNamer`
  queues requests, and one whose page is gone when its turn comes leaves without asking.
- **Offline, or while waiting**, the row shows the coordinates, « 48,8566° N, 2,3522° E »,
  and the name replaces them when it arrives.
- **Tapping the map** opens Keo's own map, centred on the spot at a neighbourhood's width, as
  a cover over the panel. A cover is a new stack whose root (`PlacesMapView`) declares its own
  destinations, as when Home opens it: no view gains a `navigationDestination` (CLAUDE.md §5).
  « Ouvrir dans Plans » was the fallback, and was not needed.

**The labels lost their grey.** Measured on the simulator captures (Vision, WCAG ratio), the
grey labels « Prise de vue », « Lieu »… read at 2:1 on the panel's glass over a bright photo:
`Muted` is measured against Keo's own backgrounds, not against a blurred photograph. They are
now the text colour, in semibold, and told apart from the value by weight and size: 5.7:1 at
worst on the same captures, in both appearances and at AX3.

`CLGeocoder` is deprecated since iOS 26 in favour of `MKReverseGeocodingRequest`, which does
not exist on iOS 18, the deployment target: the compiler warns, and the switch waits for the
target to move.

Checked by `checkInfoPlace` on a JPEG that ImageIO really writes and on real SQLite: the
position in the panel's details, the row that only exists with a position, the
coordinates while offline, the rounding and its `-0.000`, the wording, the cache surviving a
new store, a failure not kept, five concurrent requests for three spots making three calls
one at a time, and a page left before its turn costing nothing.

### Checking by hand

1. Open an iPhone photo and swipe up: the sheet rises halfway, with « Prise de vue », « Appareil
   », « Objectif », « Réglages », « Dimensions », « Poids », « Dossier », « Nom du fichier ».
2. Page to the next photo with the sheet open: the rows follow.
3. Close the sheet, then tap ⓘ: same sheet. With VoiceOver, « Infos » is read on the button,
   and each row is read as one element, label then value.
4. A scanned photo or a screenshot with no EXIF: « Prise de vue : Inconnue », then « Fichier
   modifié le », and no camera row.
5. A video: date, weight, folder, name; no network read beyond the playback.
6. Swipe down: the photo still closes towards its thumbnail, as before.
7. An iPhone photo taken with location on: « Lieu » under « Prise de vue », first the
   coordinates, then within a second a name such as « Le Marais, Paris », and a small map with
   a pin. Page away and back: the name is there at once (cache).
8. A scan or a screenshot: no « Lieu » row and no map.
9. Airplane mode, a photo never named before: the coordinates stay. Back online, reopen the
   panel: the name comes.
10. Tap the small map: Keo's map opens on that spot; close it, the panel is still there.
11. Page quickly through twenty geotagged photos with the panel open: no error, names arrive
    one after the other, and the photo shown gets the right one.

## The full-screen action bar

Five identical circles, in the order the features had been written. The heart, the most
frequent action, the only one with haptic feedback, ended up at the end hardest for a thumb to
reach, and the export menu carried a *downward* arrow when half its contents is "Partager"
(Share).

**The principle adopted: group by what the action touches, then order by weight, the heaviest
where the eye starts, the lightest where the thumb rests.**

| | Action | Why there |
|---|---|---|
| 1 | Save / Share | Moves bytes off the NAS: slow, deliberate, leaves the app. Furthest from the resting thumb. |
| 2 | Note | The rarest of the three index writes, so the worst inner slot. |
| 3 | Collection | Medium frequency, medium position, next to the heart because "favourite / file away" is a single mental gesture. |
| 4 | Favourite | The most frequent, one tap, reversible: the best position. |
| — | Live | Detached, in its own bubble. It does not change what is stored but what is on screen; not the same family. |

Keo long had an advantage here that no gallery has: **neither Edit nor Delete**, since the NAS
was read-only. That held until the "À supprimer" pile: its slot is now the first of the
capsule, left of the export menu, the heaviest gesture where the eye starts and the thumb
arrives last, at the opposite end from the heart. The gesture itself still writes nothing on
the NAS; only the pile's own « Envoyer dans la corbeille » does, and it destroys nothing.

### What changes visually

A single capsule for the four, instead of five separate backgrounds: that is the iOS 26 toolbar
island idiom, and the real answer to "not very pretty": five floating objects plus a phantom
hole read as clutter, one capsule and one bubble read as two objects. Liquid Glass on iOS 26,
same geometry in material below.

**Tint serves state only**, never identity: the filled heart, the note present, the Live in
progress. The note glyph no longer changes (`text.quote` versus `text.quote.rtl` is
indistinguishable at this size), and neither does the Live one: `livephoto.slash` means "Live
effect off" in Photos, a different verb, and borrowing it to say "stop" would teach the wrong
thing.

### The conditional slot no longer shifts anything

The Live bubble is an **overlay**, not a sibling of the capsule: an overlay is positioned, not
laid out against its neighbours, so its appearance cannot move the capsule. The guarantee goes
from a discipline one has to think about, the `Color.clear` phantom slot it replaces, to a
property of the geometry.

`maxWidth: 560` is the whole iPad strategy: inert on iPhone, and on a tablet the cluster stays
a compact object in the centre rather than five glyphs scattered over a thousand points.

### Two bugs fixed along the way

- **The whole bar disappeared during a download**, so the heart with it. Only the export button
  is disabled now: the state shows on the control that caused it.
- **The progress bar did not fade** with the dismiss swipe, which left an opaque band under a
  photo already shrinking back towards its thumbnail.

### On a video, the bottom belongs to the player

AVKit draws its scrubber at the bottom of its own bounds, exactly where the action bar floats.
Reserving a band of the screen for each worked in portrait and cropped the video in landscape,
where it fills the whole screen: two bars fighting over the same edge are not settled by
stacking them.

On a video page, the action bar therefore disappears and its four entries move up into a menu
in the top banner. Nothing is lost, the player keeps its controls, and it holds in both
orientations.

## Zoom transition between grid and photo

The photo comes out of its thumbnail and goes back into it, instead of a fade to black:
`matchedTransitionSource` on each cell, `navigationTransition(.zoom(sourceID:in:))` on the
viewer. iOS 18 API, nothing to gate since that is the project's target.

Three details without which it only half works:

- **The landing cell follows pagination.** The viewer returns the current photo, so closing on
  the twentieth photo comes back to *that one*, not to the one that was tapped.
- **The grid repositions there before the transition plays.** A zoom towards a cell that has
  left the screen has nowhere to land.
- **The grid does not re-sort under the viewer.** During indexing, the folder's dates can
  arrive while a photo is in full screen. Applying them re-sorted a grid nobody was looking at,
  then the dismissal recentred on the photo's *new* position: the reader resurfaced in the
  middle of other dates, without finding their own. The `restore` anchor of the first fix did
  not cover this path: it played under the veil, and the dismissal recentring went over it.
  The dates are therefore held and applied on dismissal, once the transition has settled, with
  the usual anchor; a re-sort behind a photo works for an audience of nobody.

The home-made dismiss gesture and the system transition want to drive the same animation: the
photo is returned to its natural frame before `dismiss()`, otherwise the zoom starts from an
image already shrunk by the swipe.

### Coming home from far away

The two details above were written as working; measured in the simulator, frame by frame from
a screen recording, they did not. Opened from a cell and closed on the same photo, the zoom
flew home. Paged four photos away to a cell off screen, then closed, the photo shrank towards
the middle of the screen and the grid had not moved: the dismissal's `scrollTo` never
reached the cell. A lazy stack only knows the identity of its direct children, here the
sections. A cell inside a section it never built has no position yet, and `scrollTo` on it
lands nowhere.

`bringIntoView` scrolls to the section first (`MediaSection.containing`, a halving on
`startIndex`, checked in `Tests/main.swift`), then to the cell once the section exists. The
grid does it **while the viewer is open**, at every page that leaves the opened cell, under the
cover where nobody sees it move, so the cell is in place when the zoom looks for it. The
dismissal no longer scrolls to a cell the grid has already followed: scrolling again as the
zoom started moved its very destination, and the zoom gave up in a cut. It still scrolls when
the viewer could not be followed. Neither scroll fires for a photo closed on the cell it was
opened from: the reason given in « The grid bug on return from full screen » still holds.

Measured after the fix, on the same recording: paged from IMG_0743 to IMG_0728, the last cell
of the folder, then closed, the grid is on the 3 August section and the photo flies into
IMG_0728's cell in about 0.3 s.

#### Checking by hand

1. In a folder longer than a screen, open a photo near the top, page twenty photos further,
   close: the grid comes back on the twentieth, and the photo flies into its cell.
2. Same with the swipe down, then with ✕.
3. Open a photo and close it without paging: the zoom returns to the cell, and the grid does
   not move.

## The share sheet, presented by UIKit

From the viewer, « Partager », then closing the sheet, put the viewer back on the photo it had
been opened on, and the page fetched its original again. It was already like that before the
info panel or the Live Photo work, and it was reproduced on `main`.

The traces settled it. When the share sheet appeared, the viewer received `onDisappear`; when
it closed, the cover rebuilt a new `ViewerView` whose `init` started from the opened photo,
and its state was gone. The culprit was `UIActivityViewController` set as the content of a
SwiftUI `.sheet` over a full-screen cover. The info panel, an ordinary SwiftUI sheet in the
same place, never did it. Neither giving the sheet detents nor removing the grid's own share
sheet under the cover changed the trace.

`SharePresenter` presents the activity controller the way UIKit expects, from a zero-size
controller where it sits, and clears the payload in `completionWithItemsHandler`, which is
also what lets the downloaded copies go. The grid keeps its own presenter, silent while the
viewer is open: two presenters for the same payload would fight over it.

#### Checking by hand

1. Open a photo, page three photos further, « Partager », close the sheet: still on the third.
2. Same, but send the photo by AirDrop or Messages: still on the third, and the photo arrived.
3. In the grid, select two photos, « Partager »: the sheet opens and closes as before.

## The grid bug on return from full screen

Reported twice: open a photo, stay a while, close, and the grid shows something else, "other
dates", impossible to find one's photos again; leaving the folder and coming back fixes it.

**First theory, refuted.** Indexing publishes its dates in batches, the grid re-sorted behind
the photo, and the dismissal scrolled to the photo being viewed, now elsewhere. The fix (no
re-sorting while a photo is open) is in place and right in itself, but the trace of the second
report says `pending=0` and indexing was finished: **that is not the mechanism**.

What the trace says besides: `viewer dismissed anchor=…/IMG_0984.JPEG at=364`. So the anchor
is not lost, and the return scroll deliberately targets index 364.

**Second theory, the one that holds.** The timestamped traces give the answer in five lines:
nothing moves during the thirty seconds spent on the photo, and the only event on dismissal is
the return `scrollTo` itself.

A photo opens from a cell **that is on screen by definition**, so the scroll had nothing to
repair. But `scrollTo` on a lazy list of eight thousand cells, in sections of very unequal
sizes, has to *estimate* the position of rows it has never created. It landed elsewhere.
Leaving the folder fixed it because a fresh load starts cleanly at the top.

The return scroll therefore only fires if pagination in the viewer has left the original cell,
the only case where it has something to catch up on.

**Third theory, and the real cause.** The bug survived that too, and the traces finally showed
the essential: `load folder=… loaded=false` **every six seconds**. The view's state was
starting from scratch; it was being destroyed and rebuilt, repainting the cache of 14,593 items
then the fresh listing, taking the reading position with it on every cycle.

The cause is structural. `BrowserView` **pushes itself**, and each instance redeclared
`navigationDestination` for `BrowserSource` *and* for `Item`. Three levels of navigation is
three competing declarations for the same types in a single stack, a case where SwiftUI
promises nothing, and where what it does is rebuild the destination, thus destroy its state.

Destinations are now declared **once, at the root of each stack**, and pushed views inherit
them. The two previous fixes stay: each was right for its case, they simply did not handle this
one.

## What gets re-evaluated during scroll

Three things were piling up on the 14,600-item grid, and all three during scroll:

- Each pinned header published its position via `PreferenceKey` on every frame, and
  `onPreferenceChange` wrote a `@State` of `BrowserView`, so re-evaluated its eight hundred
  lines of body, per frame. Feeding a preference back into the parent's state is the canonical
  way to undo the lazy containers beneath it.
- Each of those re-evaluations rebuilt `Array(items.enumerated())` for every instantiated
  section: a month of 5,000 photos paid 5,000 tuple allocations per frame, just to feed
  `ForEach`.
- The full-screen dismiss gesture looked for the current photo by a linear sweep of the array,
  on every frame of the swipe.

The active section now lives in an observable `SectionCursor` that **only the rail** reads: the
grid body no longer subscribes to it, so only the rail invalidates. Positions are precomputed
once per load into a dictionary, and the viewer has one too.

## A subtree's extent used to be a sweep

`substr(path, 1, length(?1)) = ?1` wraps the column in function calls, which makes the
predicate unusable by the index on `path`: **every one of the seven callers swept the whole
table**. And `hasChildFolders` was called once per folder of the walk; at 4,799 folders, a few
million row visits per pass, for a question whose answer was only read in one case out of two.

Two fixes:

- The extent becomes a **range**, `path > ?1 AND path < ?2`, where `?2` is the prefix with its
  last byte incremented. `/Photos/` becomes `/Photos0`; at the root `/` becomes `0`, which
  works out since `/` is 0x2F and `0` is 0x30. Both bounds seek directly into the index.
- `hasChildFolders` is only queried when its answer can change something.

The trap of prefix ranges, `/A` and `/AB` being neighbours in string order, is pinned in
`Tests/stats.swift`, next to the root case.

## Holding up at scale

The gallery is assumed to be very large. What was done for that:

| Point | Choice |
|---|---|
| Thumbnail memory | Budget in **bytes** (80 MB), not in number of images, and purge on memory warning |
| Preview quality | An embedded preview is refused if it is under 75% of the requested size, or if its ratio does not match the photo |
| Concurrency | Two gates: 4 visible fetches, 2 prefetches; a prefetch never blocks a cell on screen |
| Duplicates | One task per key, shared by all callers |
| Prefetching | Window of 24 items ahead of the scroll |
| Disk cache | 512 MB, LRU eviction at launch; genuinely LRU, see below |
| Large images | Downloaded to disk then decoded from the file; never a full-size `Data` in memory |
| Folder split | `FolderContents` computed once at load, not on every render |
| Viewer | Paginated `ScrollView` + `LazyHStack`, not a `TabView` that keeps every item's identity |

The ideas come from [Nuke](https://github.com/kean/Nuke); the fetch is home-made because a Keo
thumbnail is a 256 KB Range request plus an embedded-preview decode, not a URL download.

### The disk cache's LRU: a suspicion, and its measurement

`trim()` sorts by `contentAccessDate ?? contentModificationDate`, but `touch()` only resets the
**modification** date. The suspicion was clear: if the atime did not move on its own, eviction
would follow write order and throw out precisely what is being looked at; an LRU degenerated
into a FIFO, invisible when reading the code.

`stat(2)` says otherwise: a read via `Data(contentsOf:, .mappedIfSafe)` **advances the atime on
its own**, and `touch()` advances both. Nothing to fix.

What is worth remembering is the trap met along the way: a first measurement said the
opposite, because it reread the dates **through the same `URL`**, and `URL` caches its
`resourceValues`, so forever returns the first answer. Measuring with a tool that lies is worse
than not measuring: you leave with a false certainty. The measurement and its trap are recorded
in the comment on `touch()`, so that a future audit does not reopen the question.

## Folder tile covers

A folder tile shows a photo from inside rather than a tinted rectangle. The choice is made **in
the SQLite index**, without asking the box anything: the subtree's files are already there,
with their kind and their capture date.

The rule is `ORDER BY kind, capture DESC, path, name LIMIT 1`, read in that order:

- **An image before a video**, even if the video is more recent. A video cover costs an
  AVFoundation session; an image costs the 256 KB probe the pipeline does anyway.
- **The most recent capture**, because the last thing that happened in a folder says more about
  what it contains than a photo drawn at random. SQLite sorts `NULL` last in `DESC`: a photo
  without EXIF therefore does not get ahead of a dated photo.
- **Path then name** finish the ordering. Without them, two photos with the same date could
  come up in a different order from one visit to the next and the tile would flicker.

The scope is the subtree, like the totals: a parent that contains only subfolders borrows the
best cover of the lot instead of staying empty.

The cost: one prepared statement, reused for all visible folders, run after the first render,
never before; the grid of a 14,600-file folder must stay instantaneous. The thumbnail is
requested at the **usual grid size**, not a reduced one: it then shares its cache entry with
the cell of the folder about to be opened, instead of downloading the same photo twice. A
folder with no indexed media keeps its glyph.

## Thumbnail quality

Three defects observed on real files, and what fixes them:

- **Tiny embedded preview.** A 6016×6016 JPEG may embed only a 160×160 EXIF thumbnail:
  stretched into a 400 px cell, it is blurry. `PreviewPolicy` refuses it below 75% of the
  requested size and falls back to decoding the full file, cached afterwards; the cost is paid
  once.
- **Wrong framing.** Some previews have a different ratio from the photo (a 4:3 thumbnail for a
  16:9 image), so they crop or add bands. Beyond a 2% ratio gap, it is refused. EXIF
  orientation is taken into account: quarter turns swap width and height.
- **White thumbnails.** The disk cache encoded as JPEG, which has no alpha channel: a
  transparent PNG came back **pure white** (verified: `r=255 g=255 b=255`). Images with
  transparency are now stored as PNG.
- **PNGs that were never transparent.** The PNG rule read `alphaInfo`, which only says the
  bitmap has room for alpha. ImageIO decodes every HEIC thumbnail as `premultipliedLast`
  with alpha at 255 everywhere, so the iPhone's cache held 1,591 RGBA PNGs out of 1,717
  thumbnails, 336 KB on average where the same image in JPEG at 0.8 takes 42 KB: the 512 MB
  held 8 % of an 18,960-photo library. `CacheEncoding` now decides from the pixels: PNG only
  if one pixel is below 255. The PNGs already on disk are re-encoded **in place, once**, at
  the first thumbnail request after launch, before trimming. A new key was the other option
  and was turned down: it would have thrown away and re-downloaded every thumbnail, the
  JPEGs that were right included, when the opaque PNGs already hold the exact pixels. Both
  dates are restored after the rewrite, otherwise the sweep would make every rewritten file
  look freshly used to the LRU. `checkOpaqueHEICThumbnailIsJPEG` reproduces it on a HEIC
  generated in code. To check by hand on the device: pull `Library/Caches/thumbs` with
  `devicectl device copy from`, then count the files starting with `89 50 4E 47` (PNG)
  against `FF D8` (JPEG) and the average size. After a launch and one opened grid, PNGs
  should be the few genuinely transparent ones (cut-out PNG originals, screenshots with
  alpha), and the average should sit near 40–60 KB. A grid of transparent PNG originals must
  still show no white cell.
- **Half-empty JPEGs.** A JPEG with no EXIF thumbnail (exports, web images, stripped
  metadata) has nothing ahead of its pixels. Cut at 256 KB, ImageIO decodes the start of the
  scan anyway and leaves the rest transparent; size and ratio are right, so `accepts` took it.
  Found in the device's cache: `93A25F2C-….jpg` (2.3 MB) stored as a 400×225 thumbnail,
  84 % transparent, only its first 36 rows drawn. JPEG no longer trusts the probe unless the
  file fits in it, like PNG; the route is part of the cache key, so the blanks on disk are
  re-rendered. `checkTruncatedJPEGProbe` reproduces it on generated bytes. To check by
  hand on the device: open `Photos Julien` and find `93A25F2C-BB77-4AEF-9537-39690BB98E40.jpg`,
  whose cell showed only a strip; it must now show the whole photo. Then a folder of large
  `.jpg` with no capture date (`Photos Pauline/2022`): every cell filled, none half-empty.
  `.HEIC` cells must not reload (their key did not change).

The accepted trade-off: a file whose preview is refused costs a full download on first display.
If the first descent into a large folder becomes too slow, the next step is progressive
display: small preview straight away, replaced by the proper thumbnail.

## Statistics

`StatsView`, opened from the Library card on Home, pushed onto the stack, and via `keo://stats`,
as a sheet. Everything is read from the local index, never from the box: the screen opens
instantly and works with the NAS off. A single actor request in the `.task`, the result kept as
long as the sheet is open; twelve sweeps of the `file` table are not redone on every render.

### Honesty, and how it is kept

Statistics on a half-built index lie. Four mechanisms prevent that, and none is decorative:

- **The coverage banner**, shown as soon as the index is partial: "Statistiques calculées sur
  les 3 812 dossiers indexés (sur 4 799 connus) · 12 400 fichiers jamais lus" (statistics
  computed over the 3,812 indexed folders, out of 4,799 known; 12,400 files never read), with
  the button that leads to indexing. It states the population everything else is computed on.
  The denominator is the folders the index **knows**: a folder never listed exists nowhere, and
  no figure can claim to count it.
- **"Sans date" (undated) and "pas encore lues" (not yet read) never merge.** The first is a
  truth about the files: they carry no capture date. The second is a truth about the index:
  nobody has opened those files yet, they may have one. The `file.read` column exists exactly
  to tell the two apart; adding them up would manufacture a number that describes neither. The
  two rows also lead to different places: the list of files concerned for the first, the
  indexing screen for the second.
- **An incomplete subtree announces a floor.** `folder.bytes` is only written at the end of a
  folder read from end to end. A subtree containing others never weighed therefore shows
  "≥ 123 Go · 4 dossiers pas encore pesés" (at least 123 GB, 4 folders not yet weighed) and not
  a firm total; its bar only draws what is actually measured, because a bar would invent a
  measurement.
- **Two totals that do not reconcile, accepted.** The sentence under "Poids" (Size) adds up
  `file.size`, that is, everything a listing has shown, read or not. The bars add up
  `folder.bytes`, that is, only finished folders. Both are true, they do not land on the same
  byte, and the screen says so rather than disguising the gap.

"Doublons probables" (probable duplicates) carries its caveat in its title: **same name and
same size** is not a fingerprint. Two different photos can coincide, and detecting otherwise
would mean downloading the whole library. The section footer repeats it before talking about
recoverable bytes; and Keo, in any case, never deletes anything on the box: at most it puts a
file in its trash, after a confirmation, and the owner empties the trash by hand.

Finally: **every row leads somewhere.** A year opens the year's grid, a day opens the day, a
subtree opens the folder, a duplicate group opens its real locations, a large file opens the
folder that contains it. A figure you cannot go and check is a figure not to be believed.

This rule is also what decided the contents of the "Index Keo" widget: a widget cannot be
tapped through to a grid, so only one figure from this screen could go up there. See "Widget",
section "Index Keo".

### What is deliberately not computed

- **The total file count as a headline.** It survives only as the banner's denominator: alone,
  it flatters without teaching anything.
- **Storage growth over time.** It would rest on `mtime`, which on a NAS is the **copy** date.
  The whole app exists because that date lies.
- **Camera, lens, ISO.** The schema does not have those columns, and adding them would mean
  rereading every photo over the network.
- **Map of places, averages, streaks, badges, pie chart of types**: the three-slice pie says
  less than the sentence that replaces it.
- **Most viewed**: nothing counts openings, and adding it would be a new write path nobody
  asked for.
- **Duplicates by fingerprint**: it would mean downloading the whole library.

### Zero new indexes

`file` is `WITHOUT ROWID` with `PRIMARY KEY (folder_id, name, size)`: any secondary index
copies the entire primary key, name included, roughly a second copy of the table on disk. This
screen's queries are therefore full sweeps, accepted as long as nothing measures slow on the
device. `file_by_identity(name, size)`, which already existed, serves duplicate grouping.

### Still to check by hand, on the device

- The "Chronologie" (Timeline) chart: **tapping a bar** does open the matching year (the test
  covers only the query, not the gesture). Each year has its tappable row just below anyway,
  and that one is covered.
- The rendering of the banner and the size bars on a real, half-built index.

## Reading the device traces

The indexing lifecycle cost three plausible, wrong fixes. The fourth attempt started from what
the device says, and found the cause in one go.

The commands are in `CLAUDE.md`, section "Appareil" (Device).

`--console` relays the app's standard output. `Indexer` traces, in DEBUG builds only, every
tipping point: receiving the background, `halt`, return to the foreground, relaunch, and the
end-of-walk verdict with all its counters.

That is what showed, in black and white, that a resumption visited two folders and declared
itself finished. **Do not change the indexing lifecycle on the strength of reasoning: hook up
the console first.**

## The voice

Keo tutoies and writes short sentences; until « La voix » it did so only where it was empty,
and counted everywhere else. The first step of « Le Récit » gives the words their place
without adding a colour or a request to the NAS.

- **Empty screens are pages** (`EmptyPage`, `Keo/UI/`), not the system's
  `ContentUnavailableView`: a title in the rounded face of Home, black weight, 38 pt and never
  more than 56 at the largest sizes; what the screen is for in ordinary ink; how it fills up,
  or the error's own words, in Muted; dashed cells where the photos will come on the screens
  that collect them (Favoris, a collection). Inside a scroll view, so AX3 scrolls rather than
  clips, except in a list row and on the map's card. The title is a header for VoiceOver.
  The failures inside a photo page of the viewer and the duel (« Image illisible »,
  « Lecture impossible ») stay system views: they stand where a photo should be, on black,
  and are not a screen.
- **A rule for every sentence: a wrong one is worse than none.** No empty screen promises
  what it cannot know (an empty folder says it is empty, not why).
- **The sort asks a question.** « On la garde ? » above the photo; the date told as a
  memory under it; « Mettre de côté » and « Garder » as two capsules, white and accent. The
  meaning of the buttons is unchanged: setting aside only fills the pile on the phone.
- **The pile says what reassures before the button**, not only in its confirmation.

To check by hand, on the simulator and on the device:

1. Favoris, a new collection, the pile, a search with no result, Collections with none, the
   map with no placed photo, a sort with nothing left: each shows its page, in light and dark.
2. AX3: every page scrolls, no title is cut; the sort's buttons stack, « Garder » on top.
3. VoiceOver: the page title is read first, as a header; the dashed cells are not read.
4. Sort: drag left, « DE CÔTÉ » appears in white; drag right, « GARDÉE » in the accent.
5. Pile: the sentence counts the photos and the weight; « Envoyer dans la corbeille » is filled
   in the accent and asks the usual confirmation.

### The chapters: the front page

The second step of « Le Récit » makes the front page open like a chapter: the memory's year
in big, how long ago, and a sentence about the day.

- **The year is the title**: rounded black, 88 pt, scaled with the text but never past 112 so
  that at AX3 the sentence stays on the photograph. White on the measured veil, like the title
  it replaces, so it owes the same 3.5:1 (`FrontPage.Ink.title`).
- **« Il y a trois ans, jour pour jour »**: « jour pour jour » only for today's memories; a day
  picked in the calendar is not the same day to the day.
- **The sentence is composed, never written** (`Chapter`, `Keo/UI/`, checked in
  `Tests/chapitre.swift`): « Un samedi de décembre, à Larmor-Plage. « Noël » : dix photos,
  entre 17 h et 19 h. » Each clause stands only above its threshold, and is left out rather
  than softened below it:
  - the folder when it holds at least half of the photos and its name says something a date
    does not (`MorningPlan.telling`), in guillemets and with no preposition in front;
  - the town when at least half of the photos were taken within the same kilometre — the index
    gives the positions (`IndexStore.positions`), and `PlaceNamer` is asked once, for one
    of them, from its cache first. A label that is only a country is dropped: « en », « au » or
    « aux » would be a guess. « au Havre », « aux Sables-d'Olonne » are the article's own;
  - the hours as a range of whole hours that holds every photo, and past four hours the
    moments of the day (« du matin au soir »); left out if one photo has no time;
  - the count in words up to twelve, feminine (« une photo »).
- **One element for VoiceOver**, as before: the title of the day (with the year once), how
  long ago, then the sentence. The year is not read a second time as a figure.
- **Home's sections have a chapô**, read with their title as one header: « Tes dossiers » (the
  pins, counted), « Dernières photos » (when the newest was taken, said like the latest
  moment), « Ranger » (what it does, and that nothing goes to the trash without a yes). The
  page ends on a colophon: the dated photos and videos, the years they span, and that all of
  them are still on the Freebox — the trash is a folder of the Freebox too.

To check by hand, on the device:

1. A day with memories: the year in big, « jour pour jour », and a sentence that is true of
   the photos (count them, look at their hours in the viewer).
2. A memory whose photos carry a position: the town appears after the day, once named; in
   airplane mode, before any naming, the sentence has no town rather than a wrong one.
3. AX3: the year stops growing, the sentence wraps and stays on the photograph.
4. VoiceOver on the photograph: one element, the year said once.

### The chapters: grids and « Ce jour-là »

- **A folder's grid opens like a chapter** (`ChapterHead`, at the end of BrowserView): its
  spoken name in rounded black, 40 pt and never more than 60, in the page's title colour
  (`PhotoLight.title`), and a sentence from `Chapter.summary`: « Du 10 au 12 août 2025. 48
  photos, presque toutes l'après-midi. » The span only when every photo has a date; months past
  two months (« D'avril à juin 2025 »), years past two years; « presque toutes » from six photos
  on and four in five of them, « toutes » only for every one. Not at the root, not in a listing
  by name, not while selecting. One header for VoiceOver.
- **A day, or a moment, says its hours** under its header (« Entre 15 h et 18 h »), when
  every one of its photos has one. A month says nothing more than its title.
- **« Ce jour-là » is one day cut into moments** (`Chapter.momentSections`): « La nuit »
  before 5 h, « Le matin », « Le midi » from 12 h to 14 h, « L'après-midi », « Le soir » from
  18 h; photos without a time close the day under « Sans heure ». The page opens on the year in
  104 pt (capped at 128), « Il y a trois ans », and the same opening sentence as Home, town
  included (`Chapter.towns`, shared with Home). One header for VoiceOver.

To check by hand, on the device:

1. A holiday folder: the sentence is true (first and last day, count, the moment if any).
2. A folder with a photo without a date: no span, only the count.
3. « Ce jour-là » on a day with photos in the morning and the evening: two moments, in order,
   each with its hours.
4. AX3: the folder's title stops at 60 pt and the first photos stay on screen.

### The chapters: the « Ce jour-là » widget

The widget tells one memory the way Home does: the photo, and under it — on paper rather
than over the picture — the year in big, how long ago, and what that year was. The chips
« il y a 2 ans » on every cell are gone: a chip said which, the page says what.

- **Small**: photo over the year and « Il y a trois ans, jour pour jour »; past the xLarge text
  size, « Il y a trois ans » alone rather than a line cut mid-word. **Medium**: the panel beside
  the photo, with the note. **Large**: the panel under the photo, with the note.
- **The note is the app's** (`MemoryNotes`, `Keo/Media/`): « Noël · 10 photos », the folder
  that holds the year when it says something (`FolderName.telling`, shared with `Chapter`),
  then the count. The query stops at 200; when it is full, the oldest year may be cut, and its
  count is left out rather than printed short. It travels in the manifest (`notes`, version 4),
  in the order of the images; the widget only lays it out.
- **« Jour pour jour » holds**: the widget shows only the memories of the day the manifest was
  stamped and refuses them past midnight (`WidgetManifest.ago`, words up to twelve).
- **Colours**: the extension has no asset catalog, so the panel's paper white and near black,
  and the app's Muted on each, are written in `WidgetManifest.Panel`, where the check command
  holds the note to 5:1 (5.69 and 5.94 measured on the simulator).
- **One element for VoiceOver**: « Ce jour-là en 2023, il y a trois ans, jour pour jour. Noël
  · 10 photos. » The year is said once.
- The type grows with the reader's setting up to xxxLarge, where the panel is full.
- Nothing changes in what the widget may do: it reads files from the shared container, and
  `checkKeoOnlyMovesToItsTrash` still fails if `KeoWidget/` reaches the network.

To check by hand, on the device:

1. The three sizes on the Home Screen on a day with memories: the year, « jour pour jour »,
   and a note that matches the day in « Ce jour-là ».
2. A day whose memories sit in a folder with a real name: the note names it, without its
   sort prefix.
3. Text size at its largest: the small widget says « Il y a trois ans », nothing cut.
4. The day after, before opening Keo: « Ouvre Keo pour les photos d'aujourd'hui ».

## « Ton année »

Borrowed from « Le Rituel »: one calendar year told from the index, in the style of the
chapters. The story is composed by `YearStory` (`Keo/UI/`, checked in `Tests/tonannee.swift`)
from one query, `IndexStore.yearMedia`: the year's photos and videos, by **capture date only**,
in the local calendar like every other year in the app, without the pile and without the
hidden half of a Live Photo, each with its position when the index knows one and whether it is
a favourite. A file copied to the NAS in December is not a December memory; a file without a
capture date belongs to no year at all.

A wrong sentence about a year of somebody's life is worse than none, so every piece has a
threshold and is left out below it:

- **The year** needs 20 dated photos and videos to be told at all; thinner years are not in the
  choice. « Jusqu'ici » while the year is running, « La dernière, pour l'instant » on its last
  photo.
- **The figures** are counts, never estimates: photos, videos, days with photos, favourites.
- **The strong months** hold at least half again their share of the year (over the months
  already lived, while it runs) and at least 20 photos; four at most, in the order of the year.
  A flat year has none, and says nothing about it. Each says how many photos over how many
  days, then:
  - the folder that holds them, when its name says something (`MorningPlan.telling`):
    « toutes » for every one, « presque toutes » from four in five, « dont 52 » from half;
  - the town, only from four in five (« Presque toutes à Larmor-Plage »), counted over every
    photo of the month — one without a position or a name counts against.
- **The busiest day** from 10 photos, and only when no other day ties: two days at 86 are not
  « le jour le plus photographié ». Its hours as `Chapter.hours` says them.
- **The folders** of the year from 10 photos, by their spoken name, never « Vrac », « DCIM » or
  « 2025-08 »; their span and their count in that year.
- **The places**: the fullest one-kilometre cells (10 photos, or a twentieth of the placed ones),
  five at most, named by `PlaceNamer` — a handful of questions, the cache first. Towns only,
  never a country, never coordinates; no count per town, since a town spans several cells.
  Always with what it rests on: « D'après les 412 photos situées, sur 1 214 ».
- **The cover** is the most recent favourite of the year, otherwise the photo in the middle of
  the busiest day. The page never claims it is « the » photo of the year.
- **Comparisons only on a complete index**: « C'est l'année la plus photographiée », « Plus
  qu'en 2025 : 1 214 contre 860 » (a fifth apart at least, and while the year runs only when it
  is already ahead), « Des photos chaque mois ». A folder the walk has not read yet would make a
  busy year look quiet, so on a partial index none of them is said.

What is deliberately not said: « ton premier ski » or any first time (the index cannot know
what a folder is about), a photo « la plus marquante », averages, a count of places.

### The screen

`YearView` is always a cover, the root of its own stack: the grids it opens (a month, the day,
a folder, the first and the last day) are pushed through the destinations it declares once
(`PushTargets`), and it republishes `\.stackPath` so nothing lands behind it in Home's stack.

- **Where it opens**: from « Tes années » on Home (below), and from « Statistiques », at the top
  of « Chronologie ». The calendar button in the bar chooses any year that has a story. No
  notification, no setting.
- **The page**: the cover photo edge to edge, then « TON ANNÉE » and the year in rounded black,
  96 pt and never more than 120, in the page's title colour (`PhotoLight.title`, 3.5:1 on the
  light); the figures in big, two columns, one at the accessibility sizes; then the strong
  months, the busiest day, the folders, the places, the first and the last photo, the remarks,
  and a colophon that says nothing was written on the Freebox. The light is the cover's.
- **Rows** put the thumbnail beside the words, and above them at the accessibility sizes.
- **VoiceOver**: the eyebrow, the year and its figures are one header (« Ton année 2025. 138
  photos et une vidéo sur 33 jours. »); each row is one button; the cover is decoration.
- **Reduce Motion**: the year changes without its numeric transition, the page without a fade.
- The towns arrive after the page: it is whole without them, and a place named late is better
  than a page held back for the geocoder.

To check by hand, on the device:

1. In December, « Tes années » leads with 2026; its figures match the page.
2. A holiday month of the real library: the month is among the strong ones, and its sentence is
   true (count the photos of its folder in the grid it opens).
3. A year with a folder still unread by the indexer: the banner says so and no comparison is
   made.
4. In airplane mode, before any naming: no « Tes lieux », no town in a month, nothing wrong.
5. AX3: the year stops at 120 pt, the figures stack, the rows put the photo above the words.

### « Tes années » on Home

A shelf of cards right under the pins, all year: one per year that has a story, the newest
first, each with the year's cover, the year in big on it and one line. It replaced the December
card and the « Tes années » row at the end of the page, which hid the feature eleven months a
year. Under the pins rather than above them: the une already reads one day across the years,
and two rows of years one under the other would say the same thing twice; the pins are what
the owner opens every day.

- **The line** is `YearCards` (`Keo/UI/`, checked in `Tests/annees.swift`), on the story's own
  thresholds: the count (« 1 214 photos et 38 vidéos »), then the strong months as the page
  names them (« août, le mois fort », « août et décembre, les mois forts », « trois mois
  forts »), or, when the year has none, its days (« sur 142 jours », « jusqu'ici » while it
  runs). No record, no comparison: the card would have to say on what index it rests, and a
  line has no room for that.
- **The year that leads**: in December the year ending (« L'année qui s'achève »), in January
  the year just finished (« L'année qui vient de finir »), wider and first; when that year has
  fewer than 20 photos, nothing leads. The clock is injected, so the check runs both months.
- **The cover** is the page's: `YearShelf` reads it with the same rule as `YearStory` (latest
  favourite, else the middle photo of the busiest day, else the first photo), and the check
  compares the two on the same SQLite.
- **The cost**: `IndexStore.yearShelves` reads the day tallies in one pass, the favourites
  through the identity index, and the busiest days' photos in a second pass, rather than every
  year's rows. It is cached on the connection's `total_changes` and `PRAGMA data_version`, so
  the reloads Home makes on every revision cost nothing while nothing was written. Measured on
  the Mac mini with synthetic indexes (`swiftc -O`, three runs): 34 ms cold for 35 000
  media over 20 years, 93 ms for 100 000, 0.02 ms from the cache; composing every year through
  `yearMedia` would cost 188 ms and 468 ms. Not measured on the iPhone.
- **The year on the photo** is white over a veil measured on the cover's thumbnail
  (`YearCards.veil`, `ReadableVeil`), the least that holds 3.5:1 over the brightest patch under
  the figure, and 0.55 before the thumbnail is measured, which holds it even over white. The
  line sits under the photo, on the card.
- **AX3**: the year is capped (56 pt, 76 pt on the leading card), the cards widen to 300 and
  340 pt at most, the eyebrow wraps. **VoiceOver** reads one element per card: « Ton année 2026,
  l'année qui s'achève. 37 photos, sur dix jours, jusqu'ici. » **Reduce Motion**: nothing on the
  shelf moves.

To check by hand, on the device:

1. Home in December: 2026 first and wider, its count and its strong months match the page it
   opens; the other years follow, newest first.
2. The real library: a year whose line names a month — that month is in « Les mois forts » of
   its page. A year without one says its days.
3. Put a favourite on a photo of 2019, come back to Home: the 2019 card shows it.
4. In January (or with the clock moved), the year just finished leads, without « jusqu'ici ».

## Contrast and legibility

Every screen went through the simulator in light and dark, at the default text size and at
AX3, against the fake Freebox, before and after (OAS-57). Contrast was measured on the
screenshots: Vision finds the line, the ratio is the WCAG one between the ground around it and
the pixel of the glyph furthest from it. The pass changes colours and a few layouts that broke
at AX3; it redraws nothing.

**One cause, three colours.** Nearly every failure came from three values: the peach as text
on light grounds (1.6 to 2.1:1), `Color.orange` for warnings (2.3:1), and the system's
`.secondary` (3.3 to 3.4:1), which Keo used for nearly all its metadata. They are now
`AccentColor` with a light variant, `Warning` and `Muted` in the catalog (see "Identity"), and
`checkKeoColoursRead` (`Tests/legibility.swift`) reads the catalog and holds each to 4.5:1 on
every surface of its appearance — white, the grouped grey, the bordered grey in light; black
and the two raised greys in dark. `Contrast` (`Keo/Media/`) is the arithmetic.

**What stays `.secondary`, on purpose.** The undo banner's glyph, beside words that already
say it; the distances on the duel's calibration screen, which exists in debug only. The system
draws its own grey where Keo has no hand: an alert's message (3.3:1 in both appearances) and
the placeholder iOS puts in a search field.

**What broke at AX3, and what changed.**

- The viewer's five glyphs grew past their 48 pt slots and ran into one another. They stop
  growing at xxxLarge, as the system's bars do, and show the large content viewer on a long
  press.
- A grid's section header ran under the timeline's year pill (« Décembre 2016 » over
  « 2016 »). The header keeps the pill's width free, up to AX1 where the pill stops growing.
- Sorting: « Toutes le… » between the close button and « Terminer », and « Suppri-mer » broken
  inside the word. The title takes two lines; a button's word never breaks.
- « Revoir un autre jour »: the title and its two buttons overlapped on one line. The title
  goes above them when they do not fit, and the sheet can grow to full height.
- A folder card cut its weight and period (« 408,1 Mo ·… »): two lines now.

**The status bar over the front page** is forced light while the photograph is under it
(`FrontPage.statusBarOnPhoto`, checked in `Tests/une.swift`). In the simulator, iOS 27 already
drew it white over the three photos tried once their veil was measured; forcing it covers the
moment before the veil and whatever the device decides.

**VoiceOver.** No icon-only button without a label was found, bar one: the Indexation
screen's « … » menu now says « Options de l'indexation ».

| Screen | Text | Light, before | Light, after | Dark, before | Dark, after |
|---|---|---|---|---|---|
| Home | « 61,2 Mo · 2025 » (pinned card) | 1.70 | 4.86 | 2.45 | 6.13 |
| Home | « 27 éléments » | 3.30 | 4.86 | 6.03 | 6.13 |
| Home | « Une notification à 9 h… » | 3.44 | 5.99 | 6.36 | 7.33 |
| Home, Library | « Vérifié il y a 22 h », « 1,22 To sur 2 To » | 3.30 | 5.30 | 6.27 | 6.69 |
| Statistics | « Statistiques calculées… » (warning) | 2.31 | 5.99 | 6.24 | 6.78 |
| Statistics | « Continuer l'indexation… » (tint) | 2.14 | 6.21 | 6.53 | 6.53 |
| Statistics | « 105 photos » (row value) | 3.44 | 5.99 | 5.29 | 4.86 |
| Statistics | section footer | 3.29 | 5.37 | 5.94 | 5.94 |
| Indexation | « Lancer l'indexation » (tint) | 2.14 | 6.21 | 7.97 | 7.97 |
| Indexation | « Dernier passage complet… » | 4.00 | 5.99 | 5.20 | 5.94 |
| Search | « Analyser le NAS » (bordered) | 1.76 | 5.12 | 7.07 | 7.07 |
| Search | « Période » (chip) | 1.88 | 4.72 | 7.65 | 7.65 |
| Search | « La recherche porte… » | 3.44 | 5.99 | 6.36 | 7.33 |
| Another day | « Annuler » (sheet) | 1.63 | 4.73 | 6.97 | 6.97 |
| Another day | « Aujourd'hui » | 1.71 | 4.97 | 7.63 | 7.63 |
| Collections | « 8 éléments » | 3.44 | 5.99 | 5.94 | 5.94 |
| Grid | breadcrumb « Photos » | 3.39 | 5.62 | 6.32 | 6.49 |
| Duel, sorting (always dark) | « Fermer » (prominent button) | — | — | 2.14 | 7.97 |
| Sign out (alert) | message, drawn by iOS | 3.36 | 3.33 | 3.30 | 3.34 |

### Checking by hand, on the device

1. Light appearance: links, toolbar buttons and alert buttons are a deep orange, readable on
   white and on the grey of a sheet; dark appearance: the peach, unchanged.
2. Settings › Accessibility › Display › Increase Contrast: dates and counts darken further.
3. AX3: the viewer's bar, a grid's section headers, sorting, « Revoir un autre jour ».
4. A bright front-page photo, light appearance: the clock is white.

## Touch, haptics and VoiceOver

Touch targets hold 44 pt without growing on screen: the selection bar, the indexing badges, the
"Retirer" (Remove) button of the banner and the breadcrumb items widen their contact area, not
their drawing. The remedy is the same everywhere: `frame(minHeight: 44)` +
`contentShape(Rectangle())`, and a negative vertical padding that gives back to the layout the
height just taken, so that the bar stays at 34 pt.

The search chips, Période, Favoris, Notes, announce their state to VoiceOver (`.isSelected`).
They only carried it in colour: to the eye it is obvious, to the screen reader it was a button
like any other, and an active filter you cannot hear is a filter you cannot turn off.

Three haptic feedbacks, and only three; the system already owns those of scrolling and paging,
adding more on top would give a device that vibrates continuously:

| Gesture | Feedback |
|---|---|
| Timeline rail, at each period crossed | `.selection` |
| Heart in full screen | `.impact(.soft)` |
| Cell added to or removed from the selection | `.selection` |

The rail fires on the active period, not on the finger's position: a slide from one end to the
other yields one notch per month crossed, not a hundred and twenty per second. The heart counts
taps and not the favourite state, otherwise paging from a loved photo to another would vibrate
on its own.

**To check by hand**; none of this can be simulated, or tested from a Mac:

- Dated folder, grid by month: tapping a photo in the right-hand column opens it, flush with
  the screen edge. Then swiping from that same edge still scrubs the timeline.
- Dragging the rail across several years: one notch per period, no continuous crackle.
- Heart in full screen: one pulse on tap, nothing when paging between a loved photo and
  another.
- Selection: one notch per cell, and "Tout" (All) produces only one.
- VoiceOver on: swiping through the grid announces the file name and "Sélectionné" (Selected)
  where applicable; the rail is ignored, the period headers serve as navigation; in full
  screen, the four buttons announce themselves as "Fermer", "Favori", "Ajouter à une
  collection", "Enregistrer ou partager" (Close, Favourite, Add to a collection, Save or share).
- **Dates during full screen**: on a large never-indexed folder, start indexing, open a photo,
  wait for the folder to finish passing (the badge), then close. The grid must show the period
  that was left, the original photo visible, then re-sort while staying on that period. In
  `trace.log` (DEBUG build), the sequence that confirms the mechanism: `dates held …` during
  full screen, then `viewer dismissed … pending=N`, then `dates applied … kept=true`. What
  would refute it: the bug reproduced **without any** `dates held` line; a `load …
  covered=true` line would then point to a reload of the listing behind the veil, and `viewer
  dismissed … at=absent` to a lost anchor rather than a re-sort.

## Checking

The command is in `CLAUDE.md`, section "Avant de dire que c'est fait" (Before saying it's done).

The rail geometry lives in `RailLayout`, without SwiftUI, precisely so it can be checked.
`Tests/store.swift` exercises the **real SQLite** on a temporary directory: writing, sweeping
vanished files, survival of ignored subtrees, adoption after a rename, and migration from the
old JSON. `Tests/covers.swift` checks folder cover ordering there, which is otherwise only
visible by eye on the device. `Tests/stats.swift` does the same for statistics: scope at the
root, subtrees weighed or not, the "undated" / "never read" separation, and duplicate
grouping; all `GROUP BY`s whose errors go unseen, since they produce a plausible figure.

Covers the guarantee on the NAS, the `{success, result}` envelope, path encoding, media
classification, LRU eviction, progress arithmetic, and the whole pure part of iCloud sync
(`Tests/sync.swift`); the CloudKit engine itself can only be tested by hand, see above.

`Tests/trash.swift` covers Keo's trash: what counts as inside it, the plan (destinations
mirroring the tree, folders parents first, the Live rule, the words of the confirmation), the
door against a box stood in by a `URLProtocol` (folders and links never listed as files, `skip`
and nothing else in the body, paths sent back as listed, every refusal made before any
request), the verdict after a move, and the journal on the real SQLite: a batch interrupted by
a kill, found again at the next launch, settled from two listings, favourites and notes left
alone. `checkTrashTypesCannotBeForged` has the compiler refuse a hand-made `ListedFile` or
`TrashFolder`.

`Tests/exclusions.swift` pins the exclusion rule in both directions, what must leave the index,
what must on no account leave it, case, then replays the clean-up against the real SQLite and
checks that favourites, notes, shortcuts and collections come out of it intact.

`Tests/videodatechecks.swift` covers the two QuickTime atom scanners: the date, and the Live
Photo identifier nobody was checking. `mdta` key in second position, safe absence, `moov` at
the end of the file in 32- and 64-bit sizes, truncation, corruption, and the two-request
driver. `Tests/breadcrumb.swift` pins the breadcrumb arithmetic and `Tests/videorange.swift`
the `Content-Range` parsing; a file's size comes from the header, never from the window just
received.

**Four files exist in duplicate** because the two targets share no file: `WidgetManifest`,
`Theme` and `Plural` are byte-identical between `Keo/` and `KeoWidget/`, and three checks in
`Tests/main.swift` fail as soon as a copy diverges. The fourth was held by nothing: the widget's
`Photo.downsample` copies `ImageDecoding.downsample` without being able to be identical to it,
a `UIImage` on one side, a `CGImage` on the other. They **had already diverged**, each having a
guard the other lacked. The check therefore compares what matters: the options passed to
ImageIO, reduced to `key=value` and compared together. An accepted duplication without a check
is not an accepted duplication, it is a duplication.

`Tests/widget.swift` covers the widget manifest and, against the real SQLite, the selection of
the twelve covers of a pinned folder: the whole subtree, most recent first, videos after photos,
neighbours with a close name excluded. It also holds index coverage: the fraction that follows
the less advanced half, the percentage rounded down, and the branch order of `Coverage.lines`,
which is the "undated" / "not yet read" rule itself.

## Freebox API traps, verified on the box

- `fs/ls` returns `result = {"entries": [...], "cursor": "..."}`, **not** a bare array.
- **`fs/ls` must be paginated.** Measured on a folder of 14,600 files: in a single call the box
  answers `504 Gateway Time-out` after 15 seconds, every time. With `?limit=2000` and the
  returned `cursor`, the same folder lists in 2.9 s, and the first page arrives in ~200 ms. The
  cursor is base64: `eyJvZmZzZXQiOjQ4Mn0=` = `{"offset":482}`.
- `filecount` is not returned by every box; the folder tile counter hides when it is missing.
- Paths are percent-encoded base64. `URL.appendingPathComponent` re-encodes the `%`
  (`Lw%3D%3D` → `Lw%253D%253D`) and the box answers `invalid_request`: build the URL with
  `URL(string:relativeTo:)`.
- `dl/` honours `Range` (206 Partial Content). 256 KB of a JPEG is not a preview, though:
  without an EXIF thumbnail ImageIO decodes the truncated scan, half transparent (see
  "Thumbnail quality").
- `fs/thumbnail` **does not exist**; the box generates no thumbnails.
- `fs/mv` to a `dst` that does not exist **renames the file to that name** and reports the task
  `done`, `error: none`. Always create and confirm the folder first (see « Keo's trash »).
- `fs/mkdir` answers the created folder's base64 path in `result`, which the documentation
  does not show; `fs/tasks` leaves `nfiles_done` at 0 on a finished move.
- `AVURLAssetHTTPHeaderFieldsKey` is undocumented and iOS ignores it: AVFoundation has to go
  through an `AVAssetResourceLoaderDelegate` to carry `X-Fbx-App-Auth`.
- `mafreebox.freebox.fr` resolves to a public IP: ATS needs a domain exception,
  `NSAllowsLocalNetworking` is not enough.

## Known limits

- **LAN only.** Remote access exists on the box side but its certificate comes from the Freebox
  CA, absent from the iOS store. An IKEv2 VPN on the Freebox is the best answer: the phone ends
  up on the local network and the app does not have a line to change.
- **A single Freebox authorisation for all devices on the same Apple account**, since the token
  goes through the iCloud Keychain. No per-device revocation: removing access removes it for
  all.
- **No whole-folder download**; selection applies to files.
- **Downloads in series**; a readable progress bar rather than maximum throughput.
- **No way back from Keo yet.** A batch is put back from the Finder or Freebox OS, by moving
  the files from `Corbeille Keo/<lot>/…` to the same path without the prefix; « Remettre en
  place » in Keo is the next step. Until then, a favourite or a note on a file in the trash
  shows as « introuvable » once its folder has been relisted, and « Retirer » would lose it.
- **Keo never empties its trash**, by decision: it grows until someone empties it by hand.
- **Any device of the household has the gesture**, the token being shared, and can put
  another person's photos in the trash. The trash makes that repairable, not impossible.
- **A Live video left behind by the pile stays hidden from search and the shelves.** The grid
  re-pairs the folder and shows it again, but the index's `live` column still marks it a
  companion; it resurfaces there the day its still is really gone from the NAS.
- **No Xcode test target.** The checkable logic is pure and the script above is enough; to be
  added the day code that needs the simulator has to be tested.
