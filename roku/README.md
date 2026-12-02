# Roku channel

The Roku version of the app. Roku does not run Flutter, so this is a separate
BrightScript / SceneGraph code base that talks to the same `/api/v1` backend
and uses the admin panel's **TV** platform layouts, pages and navigation.

## Layout

| Path | What it is |
|---|---|
| `src/source/utils.brs` | brand config (from the manifest), value helpers, registry (stored session) |
| `src/source/http.brs` | HTTPS requests, API envelope, access-token refresh |
| `src/source/model.brs` | API JSON → rows/cards, lock rule, navigation (pure, unit-tested) |
| `src/source/pages.brs` | what each page loads (linked layout → default layout → built-in rows) |
| `src/components/tasks/ApiTask` | runs the above off the render thread |
| `src/components/MainScene` | decides which screen is up; playback requests; dialogs |
| `src/components/screens/LinkScreen` | sign-in with a code (`/auth/device/*`, entered at `<site>/link`) |
| `src/components/screens/HomeScreen` | top menu, details of the focused title, rows |
| `src/components/screens/PlayerScreen` | video playback (HLS / DASH / MP4) |
| `tool/build.py` | builds the side-loadable zip for a brand |
| `test/` | off-device unit tests |

## Build

```bash
python3 roku/tool/build.py coopcable            # → roku/dist/coopcable-roku-<version>.zip
python3 roku/tool/build.py coopcable --version 0.2.0
```

Brands are the same folders the mobile app uses (`app/brands/<brand>/`): name,
colours and server address come from `brand.json`, artwork from `icon.png`,
`splash.png` and `logo_dark.png`. The version comes from `roku/VERSION`.

## Check before shipping

```bash
npm i brighterscript brs
npx bsc --project roku/bsconfig.json                    # compile check of the built package
cd roku/build/coopcable && cp -r ../../test . && npx brs source/utils.brs source/model.brs test/model_test.brs
```

## Install on a Roku (developer mode)

1. On the Roku remote press: Home ×3, Up ×2, Right, Left, Right, Left, Right.
   Enable the installer, accept, set a password; the TV restarts and shows its
   address (`http://192.168.x.x`).
2. On a computer on the same network open that address, sign in as `rokudev`
   with the password, choose the zip, **Install** (later: **Replace**).
3. Crash log, if the app closes by itself: `telnet <roku address> 8085`.

## Status

Working on a Roku TV (0.3.0): sign-in with a code; menu from the admin panel; home and
page rows from TV layouts with built-in rows as fallback; programme guide drawn by the
app with a live preview window; live banner with now/next and channel up/down; movie and
show detail pages with seasons and episodes; resume and progress saved to the server;
next episode plays automatically; Continue Watching; My List; search; sign out.

Next: adverts from the ad server, parental PIN / adult content, deep links, and the Roku
certification pass.

## Things worth knowing

- **Whole-number arithmetic for time.** BrightScript's `/` is single-precision float
  division and cannot hold a present-day timestamp exactly. Use `\` and `mod`.
- **HEVC.** HD (non-4K) Roku models generally cannot decode HEVC. Playback checks the
  HLS master playlist and says so instead of failing silently; live channels need an
  H.264 rendition for those devices.
- **Focus.** `setFocus(true)` on an ancestor of the focused node does not take the remote
  away from it; each screen focuses a dedicated child node (`keys`, `nav`) instead.
- **Reserved names** that bit us as identifiers: `run`, `stop`, `pos`, `mid`, `step`.

## Adverts, subtitles, parental PIN, deep links (0.6.0)

- **Adverts** use the platform's own ad server (`/api/v1/ads/*`), the same as the web player:
  pre-roll before films and episodes, mid-rolls at the positions `/ads/breaks` gives, and banner /
  text-ticker overlays on live TV and VOD timed by `/ads/overlay-settings`. Impressions, completes,
  skips and errors are reported. Nothing is shown in the guide's preview window. An advert that
  fails to load or play never blocks the content.
  **Certification:** Roku requires video adverts to go through the Roku Advertising Framework (RAF).
  The current player does not use RAF; that has to be settled before a public-store submission.
- **Subtitles**: external subtitle files of a film/episode are offered through a Subtitles button
  in the playback controls.
- **Parental PIN**: Settings has the adult-content switch and the 4-digit PIN (own PIN pad; the
  Roku remote has no number keys). Same API as the web (`/auth/update-profile`).
- **Deep links**: `contentId` is the title's id on the platform, `mediaType` is `movie`, `episode`,
  `series`/`season` (opens the series page) or `live` (a channel). Test with
  `curl -d '' 'http://<tv-ip>:8060/launch/dev?contentId=12&mediaType=movie'` (app closed) and
  `.../input?contentId=12&mediaType=movie` (app running).
- Layout sections not drawn on Roku: `text_divider`, `packages_list`.

## Timeshift: restart and replay (0.7.0)

- A channel offers timeshift when its admin "Catchup / Time-Shift" duration is above 0 **and** its
  stream comes from the caripack packager (`.../NAME/live/master.m3u8`). The API then reports
  `timeshift_hours` on the channel.
- **Guide:** it reaches back as far as the longest timeshift (up to a day). OK on a programme that
  has finished and can still be replayed opens its page; `*` opens the page of any replayable
  programme, enriched or not.
- **Programme page:** "Watch from the start" (catch-up of a finished programme) or "Restart"
  (start-over of the one on air), beside "Watch CHANNEL live".
- **Live TV:** Rewind (or Instant Replay) restarts the programme that is on; the banner says so.
- Replayed TV plays with the film controls (seek bar, pause). No resume point is kept and no
  pre-roll is shown.
- The address comes from `GET /channels/{id}/timeshift?start=&end=`, so tokens can be added there
  later without changing the app.
