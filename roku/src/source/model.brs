' Turns API responses into the rows the home screen draws. Pure data in, pure data out
' (no scene graph, no network) so it can be unit-tested off-device (roku/test).
'
' row  = { title, style: "hero"|"poster"|"backdrop"|"channel", items: [item] }
' item = { type: "movie"|"series"|"channel"|"custom", id, title, subtitle, image, backdrop, synopsis, streamUrl, locked }

' Same rule as the web player and the mobile app
function IsLocked(content as object, ctype as string, ent as dynamic) as boolean
    if not IsAA(ent) then return false
    if Truthy(content.is_free) then return false
    if not Truthy(ent.has_subscription) then return true
    if Truthy(content.is_restricted) then
        list = ent[ctype + "s"]
        if not IsArr(list) then return true
        id = Str2(content.id)
        for each e in list
            if Str2(e) = id then return false
        end for
        return true
    end if
    return false
end function

function YearAndGenres(c as object) as string
    parts = []
    if Int2(c.year) > 0 then parts.Push(Str2(c.year))
    runtime = Int2(c.runtime)
    if runtime > 0 then
        if runtime >= 60 then
            hours = runtime \ 60
            mins = runtime mod 60
            parts.Push(hours.ToStr() + "h " + mins.ToStr() + "m")
        else
            parts.Push(runtime.ToStr() + "m")
        end if
    end if
    g = c.genres
    if IsStr(g) and Left(g, 1) = "[" then g = ParseJson(g)
    if IsArr(g) then
        names = []
        for each x in g
            if IsAA(x) then x = x.name
            if Str2(x) <> "" and names.Count() < 3 then names.Push(Str2(x))
        end for
        if names.Count() > 0 then parts.Push(names.Join(", "))
    else if IsStr(g) and g <> "" then
        parts.Push(g)
    end if
    rating = c.vote_average
    if rating <> invalid and Val(Str2(rating)) > 0 then parts.Push("Rated " + Left(Str2(rating), 3))
    return parts.Join("  ·  ")
end function

' One content record (movie / series / channel / custom) -> item, or invalid to skip it
function MakeItem(ctype as string, c as dynamic, ctx as object) as dynamic
    if not IsAA(c) then return invalid
    if Truthy(c.is_adult) and not ctx.adult then return invalid
    item = { type: ctype, id: Int2(c.id), title: "", subtitle: "", image: "", backdrop: "", synopsis: "", streamUrl: "", locked: false, progress: 0, resumeEpisodeId: 0 }
    if ctype = "channel" then
        item.title = Str2(c.name)
        item.image = AbsUrl(c.logo_url, ctx.base)
        item.streamUrl = AbsUrl(c.stream_url, ctx.base)
        num = Int2(c.channel_number)
        if num > 0 then item.subtitle = "Channel " + num.ToStr()
        if Str2(c.category_name) <> "" then
            if item.subtitle <> "" then item.subtitle = item.subtitle + "  ·  "
            item.subtitle = item.subtitle + Str2(c.category_name)
        end if
        if IsAA(c.now_playing) then item.synopsis = "Now: " + Str2(c.now_playing.title)
    else if ctype = "movie" or ctype = "series" then
        item.title = Str2(c.title)
        item.image = AbsUrl(c.poster_url, ctx.base)
        item.backdrop = AbsUrl(c.backdrop_url, ctx.base)
        item.synopsis = Str2(c.synopsis)
        item.subtitle = YearAndGenres(c)
        if ctype = "movie" then item.streamUrl = AbsUrl(c.stream_url, ctx.base)
        if ctype = "series" and Int2(c.season_count) > 0 then
            n = Int2(c.season_count)
            label = n.ToStr() + " season"
            if n > 1 then label = label + "s"
            if item.subtitle <> "" then label = label + "  ·  " + item.subtitle
            item.subtitle = label
        end if
    else if ctype = "custom" then
        item.title = Str2(c.title)
        item.image = AbsUrl(c.image_url, ctx.base)
        item.backdrop = item.image
        if item.image = "" then return invalid
        return item
    else
        return invalid
    end if
    if item.title = "" then return invalid
    item.locked = IsLocked(c, ctype, ctx.ent)
    return item
end function

function ItemsFromList(ctype as string, list as dynamic, ctx as object) as object
    out = []
    if not IsArr(list) then return out
    for each c in list
        it = MakeItem(ctype, c, ctx)
        if it <> invalid then out.Push(it)
    end for
    return out
end function

' A published layout -> rows. Sections the TV build does not draw yet are skipped.
function RowsFromLayout(layout as dynamic, ctx as object) as object
    rows = []
    if not IsAA(layout) or not IsArr(layout.sections) then return rows
    ' sections filled per viewer: left as a marker here, replaced by ResolvePendingRows
    perViewer = { continue_watching: "continue", category_grid: "categories", recommended_for_you: "for_you",
                  because_you_watched: "because_watched", trending_now: "trending", top_picks: "top_picks", hidden_gems: "hidden_gems" }
    for each s in layout.sections
        stype = Str2(s.section_type)
        settings = s.settings
        if not IsAA(settings) then settings = {}
        title = Str2(s.title)
        style = ""
        if stype = "hero_slideshow" then
            style = "hero"
        else if stype = "content_row" then
            style = "poster"
            cs = Str2(settings.card_style)
            if cs = "backdrop" then style = "backdrop"
            if cs = "square" then style = "channel"
        else if stype = "channel_row" or stype = "channel_grid" then
            style = "channel"
        else if stype = "spotlight" then
            style = "backdrop"
        end if

        if perViewer.DoesExist(stype) then
            cardStyle = "poster"
            if Str2(settings.card_style) = "backdrop" then cardStyle = "backdrop"
            limit = Int2(settings.max_items)
            if limit <= 0 then limit = 15
            rows.Push({ pending: perViewer[stype], title: title, style: cardStyle, limit: limit, items: [] })
        else if stype = "banner" then
            banner = BannerItem(settings, ctx)
            if banner <> invalid then rows.Push({ title: title, style: "banner", items: [banner], auto: false, interval: 0 })
        else if style <> "" and IsArr(s.items) then
            items = []
            for each li in s.items
                it = MakeItem(Str2(li.content_type), li.content, ctx)
                if it <> invalid then
                    ' wide cards need a wide image; fall back to the poster
                    if (style = "hero" or style = "backdrop") and it.backdrop <> "" then it.image = it.backdrop
                    items.Push(it)
                end if
            end for
            if items.Count() > 0 then
                if title = "" and style = "hero" then title = "Featured"
                row = { title: title, style: style, items: items, auto: false, interval: 0 }
                if style = "hero" then
                    ' slideshow: on unless the admin switched auto-rotate off
                    row.auto = (settings.auto_rotate = invalid or Truthy(settings.auto_rotate))
                    row.interval = Int2(settings.interval)
                    if row.interval < 3 then row.interval = 8
                    if row.interval > 60 then row.interval = 60
                end if
                rows.Push(row)
            end if
        end if
    end for
    return rows
end function

' A promo banner section: one wide picture. Its link opens a title when it points at one
' ("/watch/movie/12", "/series/5", or link_type + an id); web addresses cannot open on a TV.
function BannerItem(settings as object, ctx as object) as dynamic
    image = AbsUrl(settings.image_url, ctx.base)
    if image = "" then return invalid
    item = { type: "custom", id: 0, title: "", subtitle: "", image: image, backdrop: image, synopsis: "", streamUrl: "", locked: false, progress: 0, resumeEpisodeId: 0 }
    link = Str2(settings.link_url)
    kind = LCase(Str2(settings.link_type))
    ' the id is the last run of digits in the link
    digits = ""
    for i = Len(link) to 1 step -1
        ch = Mid(link, i, 1)
        if ch >= "0" and ch <= "9" then
            digits = ch + digits
        else if digits <> "" then
            exit for
        end if
    end for
    id = Val(digits, 10)
    low = LCase(link)
    if kind <> "movie" and kind <> "series" and kind <> "channel" then
        kind = ""
        if Instr(1, low, "movie") > 0 then kind = "movie"
        if Instr(1, low, "series") > 0 then kind = "series"
        if Instr(1, low, "channel") > 0 or Instr(1, low, "live") > 0 then kind = "channel"
    end if
    if kind <> "" and id > 0 then
        item.type = kind
        item.id = id
    end if
    return item
end function

' Category tiles (the "Browse by category" section)
function CategoryItems(list as dynamic) as object
    out = []
    if not IsArr(list) then return out
    for each c in list
        name = Str2(c.name)
        kind = LCase(Str2(c.type))
        ' live categories belong to the guide; tiles lead to movies and shows
        if name <> "" and kind <> "live" then
            out.Push({ type: "category", id: Int2(c.id), title: name, subtitle: "", image: "", backdrop: "", synopsis: "", streamUrl: "", locked: false, progress: 0, resumeEpisodeId: 0 })
        end if
    end for
    return out
end function

' /recommendations -> the rows of one kind ("for_you", "trending" ...), capped at `limit` cards
function RecommendationRows(sets as dynamic, setType as string, style as string, limit as integer, ctx as object) as object
    rows = []
    if not IsArr(sets) then return rows
    for each st in sets
        if Str2(st.set_type) = setType and IsArr(st.items) then
            items = []
            for each c in st.items
                if items.Count() < limit then
                    it = MakeItem(Str2(c.content_type), c, ctx)
                    if it <> invalid then
                        if style = "backdrop" and it.backdrop <> "" then it.image = it.backdrop
                        if Int2(c.match_percent) > 0 then
                            badge = Int2(c.match_percent).ToStr() + "% match"
                            if it.subtitle <> "" then it.subtitle = badge + "  ·  " + it.subtitle else it.subtitle = badge
                        end if
                        items.Push(it)
                    end if
                end if
            end for
            title = Str2(st.title)
            if title = "" then title = "Recommended"
            AddRow(rows, title, style, items)
        end if
    end for
    return rows
end function

' The built-in home's slideshow: the newest few movies that have a wide picture
' (the web player's fallback home does the same)
function HeroRowFromMovies(movies as dynamic, ctx as object) as dynamic
    items = []
    if IsArr(movies) then
        for each c in movies
            it = MakeItem("movie", c, ctx)
            if it <> invalid and it.backdrop <> "" and items.Count() < 5 then
                it.image = it.backdrop
                items.Push(it)
            end if
        end for
    end if
    if items.Count() = 0 then return invalid
    return { title: "Featured", style: "hero", items: items, auto: true, interval: 8 }
end function

' Channels grouped into one row per category, in the order categories first appear
function ChannelRowsByCategory(channels as dynamic, ctx as object) as object
    rows = []
    index = {}
    if not IsArr(channels) then return rows
    for each c in channels
        it = MakeItem("channel", c, ctx)
        if it <> invalid then
            cat = Str2(c.category_name)
            if cat = "" then cat = "Channels"
            key = LCase(cat)
            if not index.DoesExist(key) then
                index[key] = rows.Count()
                rows.Push({ title: cat, style: "channel", items: [] })
            end if
            rows[index[key]].items.Push(it)
        end if
    end for
    return rows
end function

sub AddRow(rows as object, title as string, style as string, items as object)
    if items.Count() > 0 then rows.Push({ title: title, style: style, items: items })
end sub

' Which page of the app to open for a navigation entry
function NavEntries(config as dynamic) as object
    out = []
    seen = {}
    if IsAA(config) and IsAA(config.navigation) and IsArr(config.navigation.items) then
        for each n in config.navigation.items
            ptype = Str2(n.page_type)
            if Str2(n.target) = "page" or Str2(n.target) = "" then
                if ptype <> "" and ptype <> "player" and ptype <> "details" then
                    out.Push({ label: Str2(n.label), pageType: ptype, layoutId: Int2(n.layout_id) })
                    seen[ptype] = true
                end if
            end if
        end for
    end if
    if out.Count() = 0 then
        ' No TV navigation configured in the admin panel: the built-in menu
        out = [
            { label: "Home", pageType: "home", layoutId: 0 }
            { label: "Live TV", pageType: "live_tv", layoutId: 0 }
            { label: "Movies", pageType: "movies", layoutId: 0 }
            { label: "TV Shows", pageType: "series", layoutId: 0 }
        ]
        seen = { home: true, live_tv: true, movies: true, series: true }
    end if
    if not seen.DoesExist("watchlist") then out.Push({ label: "My List", pageType: "watchlist", layoutId: 0 })
    if not seen.DoesExist("search") then out.Push({ label: "Search", pageType: "search", layoutId: 0 })
    if not seen.DoesExist("settings") then out.Push({ label: "Settings", pageType: "settings", layoutId: 0 })
    return out
end function

' ---------- programme guide ----------
' channels: /channels list, groups: /epg list ([{channel_id, programmes:[…]}]).
' Returns [{ id, title, image, locked, number, programmes: [{ title, desc, start, dur, filler }] }]
' Every channel gets a gap-free, non-overlapping schedule from startSec to endSec. Gaps,
' and channels with no guide data, are filled with hourly "<Channel> Content" blocks, as
' in the web player and the mobile app.
function BuildGuide(channels as dynamic, groups as dynamic, ctx as object, startSec as integer, endSec as integer) as object
    byChannel = {}
    if IsArr(groups) then
        for each g in groups
            if IsAA(g) and IsArr(g.programmes) then byChannel[Str2(g.channel_id)] = g.programmes
        end for
    end if

    out = []
    if not IsArr(channels) then return out
    for each c in channels
        it = MakeItem("channel", c, ctx)
        if it <> invalid then
            row = { id: it.id, title: it.title, image: it.image, locked: it.locked, number: Int2(c.channel_number), shift: Int2(c.timeshift_hours), programmes: [] }
            cursor = startSec
            list = byChannel[Str2(c.id)]
            if IsArr(list) then
                for each p in list
                    s = IsoToSeconds(p.start_time)
                    e = IsoToSeconds(p.end_time)
                    realStart = s      ' the guide clips to its window; replay needs the true times
                    realEnd = e
                    if s > 0 and e > cursor and s < endSec then
                        if s < cursor then s = cursor
                        if e > endSec then e = endSec
                        if e - s >= 60 then
                            if s > cursor then AddFiller(row.programmes, cursor, s, it.title)
                            title = Str2(p.title)
                            if title = "" then title = it.title
                            row.programmes.Push({ title: title, desc: Str2(p.description), start: s, dur: e - s, filler: false, realStart: realStart, realEnd: realEnd })
                            cursor = e
                        end if
                    end if
                end for
            end if
            if cursor < endSec then AddFiller(row.programmes, cursor, endSec, it.title)
            out.Push(row)
        end if
    end for
    return out
end function

' Placeholder blocks cut on the hour
sub AddFiller(list as object, fromSec as integer, toSec as integer, channelName as string)
    t = fromSec
    while t < toSec
        ' whole-number division (\): the / operator works in single-precision floats,
        ' which cannot hold a present-day timestamp exactly
        stopAt = ((t \ 3600) + 1) * 3600
        if stopAt > toSec or stopAt <= t then stopAt = toSec
        if stopAt - t >= 60 then
            list.Push({ title: channelName + " Content", desc: "Regular programming on " + channelName, start: t, dur: stopAt - t, filler: true })
        else if list.Count() > 0 then
            ' a sliver under a minute: give it to the block before it so the row stays gap-free
            last = list[list.Count() - 1]
            if last.start + last.dur = t then last.dur = last.dur + (stopAt - t)
        end if
        t = stopAt
    end while
end sub

' Index of the programme on air at `sec` in a gap-free schedule (-1 if outside it)
function ProgrammeAt(programmes as object, sec as integer) as integer
    lo = 0
    hi = programmes.Count() - 1
    while lo <= hi
        middle = (lo + hi) \ 2
        p = programmes[middle]
        if sec < p.start then
            hi = middle - 1
        else if sec >= p.start + p.dur then
            lo = middle + 1
        else
            return middle
        end if
    end while
    return -1
end function

' "Now" and "Next" lines for a channel record from /channels/{id}
function NowNext(c as dynamic) as object
    out = { now: "", nxt: "", nowStart: 0, nowEnd: 0 }
    if not IsAA(c) then return out
    if IsAA(c.now_playing) and Str2(c.now_playing.title) <> "" then
        out.now = Str2(c.now_playing.title)
        e = IsoToSeconds(c.now_playing.end_time)
        out.nowStart = IsoToSeconds(c.now_playing.start_time)
        out.nowEnd = e
        if e > 0 then out.now = out.now + "  (until " + ClockLabel(e) + ")"
    end if
    if IsAA(c.next_up) and Str2(c.next_up.title) <> "" then
        out.nxt = Str2(c.next_up.title)
        s = IsoToSeconds(c.next_up.start_time)
        if s > 0 then out.nxt = ClockLabel(s) + "  " + out.nxt
    end if
    return out
end function

' The next channel the viewer may watch, moving `delta` (+1 / -1) from channel `fromId`
function ZapTarget(channels as dynamic, fromId as integer, delta as integer, ctx as object) as dynamic
    if not IsArr(channels) or channels.Count() = 0 then return invalid
    n = channels.Count()
    at = -1
    for i = 0 to n - 1
        if Int2(channels[i].id) = fromId then at = i
    end for
    if at < 0 then at = 0
    for hop = 1 to n
        idx = (at + delta * hop) mod n
        if idx < 0 then idx = idx + n
        it = MakeItem("channel", channels[idx], ctx)
        if it <> invalid and not it.locked and it.streamUrl <> "" then return channels[idx]
    end for
    return invalid
end function

' ---------- watching: resume, continue watching, my list, search, details ----------

' Share of a title already watched, in thousandths (0 when unknown or finished)
function ProgressPermille(progress as dynamic, duration as dynamic, completed as dynamic) as integer
    p = Int2(progress)
    d = Int2(duration)
    if Truthy(completed) or p <= 0 or d <= 0 then return 0
    if p >= d then return 0
    return (p * 1000) \ d
end function

' /auth/continue-watching -> cards. Shows resume at their last episode.
function ContinueItems(list as dynamic, ctx as object) as object
    out = []
    if not IsArr(list) then return out
    for each c in list
        ctype = Str2(c.content_type)
        if ctype = "movie" or ctype = "series" then
            it = MakeItem(ctype, c, ctx)
            if it <> invalid and it.id > 0 then
                if it.backdrop <> "" then it.image = it.backdrop
                it.progress = ProgressPermille(c.progress_seconds, c.duration_seconds, false)
                if it.progress < 10 then it.progress = 10    ' always show that it was started
                remaining = Int2(c.duration_seconds) - Int2(c.progress_seconds)
                label = ""
                if remaining > 60 then label = (remaining \ 60).ToStr() + " min left"
                if ctype = "series" then
                    it.resumeEpisodeId = Int2(c.resume_episode_id)
                    ep = "S" + Str2(c.resume_season_number) + " E" + Str2(c.resume_episode_number)
                    if label <> "" then label = ep + "  ·  " + label else label = ep
                end if
                it.subtitle = label
                out.Push(it)
            end if
        end if
    end for
    return out
end function

' /auth/watchlist rows ([{content_type, content_id}]) matched against the catalogue lists
function WatchlistItems(list as dynamic, movies as dynamic, series as dynamic, ctx as object) as object
    out = []
    if not IsArr(list) then return out
    index = { movie: {}, series: {} }
    if IsArr(movies) then
        for each c in movies
            index.movie[Str2(c.id)] = c
        end for
    end if
    if IsArr(series) then
        for each c in series
            index.series[Str2(c.id)] = c
        end for
    end if
    for each w in list
        ctype = Str2(w.content_type)
        if index.DoesExist(ctype) then
            c = index[ctype][Str2(w.content_id)]
            it = MakeItem(ctype, c, ctx)
            if it <> invalid then out.Push(it)
        end if
    end for
    return out
end function

function InWatchlist(list as dynamic, ctype as string, id as integer) as boolean
    if not IsArr(list) then return false
    for each w in list
        if Str2(w.content_type) = ctype and Int2(w.content_id) = id then return true
    end for
    return false
end function

' /search results (one mixed list) -> rows by kind
function SearchRows(list as dynamic, ctx as object) as object
    movies = []
    shows = []
    channels = []
    if IsArr(list) then
        for each c in list
            ctype = Str2(c.content_type)
            ' search returns one image field whatever the kind
            if ctype = "channel" then
                it = MakeItem("channel", { id: c.id, name: c.title, logo_url: c.image_url, is_free: c.is_free, is_restricted: c.is_restricted, is_adult: c.is_adult }, ctx)
                if it <> invalid then channels.Push(it)
            else if ctype = "movie" or ctype = "series" then
                it = MakeItem(ctype, { id: c.id, title: c.title, poster_url: c.image_url, year: c.year, genres: c.genres, vote_average: c.vote_average, is_free: c.is_free, is_restricted: c.is_restricted, is_adult: c.is_adult }, ctx)
                if it <> invalid then
                    if ctype = "movie" then movies.Push(it) else shows.Push(it)
                end if
            end if
        end for
    end if
    rows = []
    AddRow(rows, "Movies", "poster", movies)
    AddRow(rows, "TV Shows", "poster", shows)
    AddRow(rows, "Channels", "channel", channels)
    return rows
end function

' "Starring" and "Director" lines from a cast list
function CastLines(cast as dynamic) as object
    actors = []
    directors = []
    if IsArr(cast) then
        for each p in cast
            role = LCase(Str2(p.role))
            if role = "" then role = "actor"
            if role = "actor" and actors.Count() < 5 and Str2(p.name) <> "" then actors.Push(Str2(p.name))
            if (role = "director" or role = "creator") and directors.Count() < 2 and Str2(p.name) <> "" then directors.Push(Str2(p.name))
        end for
    end if
    return { starring: actors.Join(", "), director: directors.Join(", ") }
end function

' Movie record (+ its watch progress) -> what the details screen shows
function MovieDetails(c as object, prog as dynamic, inList as boolean, ctx as object) as dynamic
    it = MakeItem("movie", c, ctx)
    if it = invalid then return invalid
    lines = CastLines(c.cast)
    d = { type: "movie", id: it.id, title: it.title, meta: it.subtitle, synopsis: it.synopsis, poster: it.image, backdrop: it.backdrop,
          starring: lines.starring, director: lines.director, locked: it.locked, inList: inList, hasStream: (it.streamUrl <> ""),
          resumeAt: 0, seasons: [], playEpisodeId: 0, playLabel: "Play", rows: [] }
    AddRow(d.rows, "Cast", "person", CastItems(c.cast, ctx))
    if IsAA(prog) and ProgressPermille(prog.progress_seconds, prog.duration_seconds, prog.completed) > 0 and Int2(prog.progress_seconds) > 30 then
        d.resumeAt = Int2(prog.progress_seconds)
    end if
    return d
end function

' Series record (+ per-episode progress, + the episode to resume) -> details screen data
function SeriesDetails(c as object, progMap as dynamic, resumeEpisodeId as integer, inList as boolean, ctx as object) as dynamic
    it = MakeItem("series", c, ctx)
    if it = invalid then return invalid
    lines = CastLines(c.cast)
    d = { type: "series", id: it.id, title: it.title, meta: it.subtitle, synopsis: it.synopsis, poster: it.image, backdrop: it.backdrop,
          starring: lines.starring, director: lines.director, locked: it.locked, inList: inList, hasStream: false,
          resumeAt: 0, seasons: [], playEpisodeId: 0, playLabel: "Play", rows: [] }
    first = invalid
    resume = invalid
    if IsArr(c.seasons) then
        for each sn in c.seasons
            num = Int2(sn.season_number)
            name = Str2(sn.name)
            if name = "" then name = "Season " + num.ToStr()
            season = { number: num, title: name, episodes: [] }
            if IsArr(sn.episodes) then
                for each e in sn.episodes
                    url = AbsUrl(e.stream_url, ctx.base)
                    if url <> "" then
                        epNum = Int2(e.episode_number)
                        title = Str2(e.title)
                        if title = "" then title = "Episode " + epNum.ToStr()
                        ep = { type: "episode", id: Int2(e.id), season: num, number: epNum, title: epNum.ToStr() + ". " + title, synopsis: Str2(e.synopsis),
                               image: AbsUrl(e.still_url, ctx.base), runtime: Int2(e.runtime), progress: 0, resumeAt: 0 }
                        if ep.image = "" then ep.image = it.backdrop
                        if ep.image = "" then ep.image = it.image
                        pr = invalid
                        if IsAA(progMap) then pr = progMap[Str2(e.id)]
                        if IsAA(pr) then
                            ep.progress = ProgressPermille(pr.progress_seconds, pr.duration_seconds, pr.completed)
                            if ep.progress > 0 and Int2(pr.progress_seconds) > 30 then ep.resumeAt = Int2(pr.progress_seconds)
                            if Truthy(pr.completed) then ep.progress = 1000
                        end if
                        season.episodes.Push(ep)
                        if first = invalid then first = ep
                        if ep.id = resumeEpisodeId then resume = ep
                    end if
                end for
            end if
            if season.episodes.Count() > 0 then d.seasons.Push(season)
        end for
    end if
    target = first
    if resume <> invalid then target = resume
    if target <> invalid then
        d.hasStream = true
        d.playEpisodeId = target.id
        d.resumeAt = target.resumeAt
        d.playLabel = "Play S" + target.season.ToStr() + " E" + target.number.ToStr()
        if resume <> invalid then d.playLabel = "Resume S" + target.season.ToStr() + " E" + target.number.ToStr()
    end if
    ' what the screen lists under the buttons: the seasons, then the cast
    for each season in d.seasons
        d.rows.Push({ title: season.title, style: "backdrop", items: season.episodes })
    end for
    AddRow(d.rows, "Cast", "person", CastItems(c.cast, ctx))
    return d
end function

' Content markers ([{marker_type, position_seconds}]) -> the points the player acts on.
' -1 means "not set". The intro is only offered when both ends are set and in order.
function PlaybackMarkers(markers as dynamic) as object
    out = { introStart: -1, introEnd: -1, creditsStart: -1 }
    if not IsArr(markers) then return out
    for each mk in markers
        kind = Str2(mk.marker_type)
        at = Int(Val(Str2(mk.position_seconds)))
        if kind = "intro_start" then out.introStart = at
        if kind = "intro_end" then out.introEnd = at
        if kind = "credits_start" then out.creditsStart = at
    end for
    if out.introStart < 0 or out.introEnd <= out.introStart then
        out.introStart = -1
        out.introEnd = -1
    end if
    return out
end function

' ---------- people, and programme information for the guide ----------

' Cast list -> person cards (actors first, as stored). `id` is the TMDB person id, which is
' what the person page is looked up by; 0 means there is no page to open.
function CastItems(cast as dynamic, ctx as object) as object
    out = []
    if not IsArr(cast) then return out
    for each p in cast
        name = Str2(p.name)
        if name <> "" and out.Count() < 20 then
            image = AbsUrl(p.profile_image, ctx.base)
            if image = "" then image = AbsUrl(p.profile_url, ctx.base)
            role = LCase(Str2(p.role))
            line = Str2(p.character_name)
            if line <> "" then line = "as " + line
            if role <> "" and role <> "actor" then line = UCase(Left(role, 1)) + Mid(role, 2)
            out.Push({ type: "person", id: Int2(p.tmdb_person_id), title: name, subtitle: line, image: image, backdrop: "", synopsis: "", streamUrl: "", locked: false, progress: 0 })
        end if
    end for
    return out
end function

' /person/{id} -> a page listing what that person is in on this service
function PersonDetails(c as dynamic, ctx as object) as dynamic
    if not IsAA(c) or Str2(c.name) = "" then return invalid
    image = AbsUrl(c.profile_image, ctx.base)
    if image = "" then image = AbsUrl(c.profile_url, ctx.base)
    d = { type: "person", id: Int2(c.tmdb_person_id), title: Str2(c.name), meta: "", synopsis: "", poster: image, backdrop: "",
          starring: "", director: "", locked: false, inList: false, hasStream: false, resumeAt: 0, seasons: [], playEpisodeId: 0, playLabel: "", rows: [] }
    ' the lists carry no access flags, so nothing is marked locked here; the title's own page decides
    plain = { base: ctx.base, ent: invalid, adult: ctx.adult }
    movies = PersonTitles("movie", c.movies, plain)
    shows = PersonTitles("series", c.series, plain)
    AddRow(d.rows, "Movies", "poster", movies)
    AddRow(d.rows, "TV Shows", "poster", shows)

    onTv = []
    if IsArr(c.epg) then
        for each e in c.epg
            s = IsoToSeconds(e.start_time)
            title = Str2(e.title)
            if title <> "" and Int2(e.channel_id) > 0 and onTv.Count() < 20 then
                image2 = AbsUrl(e.poster, ctx.base)
                if image2 = "" then image2 = AbsUrl(e.channel_logo, ctx.base)
                line = Str2(e.channel_name)
                if s > 0 then line = WhenLabel(s) + "  ·  " + line
                onTv.Push({ type: "channel", id: Int2(e.channel_id), title: title, subtitle: line, image: image2, backdrop: "", synopsis: "", streamUrl: "", locked: false, progress: 0 })
            end if
        end for
    end if
    AddRow(d.rows, "Coming up on TV", "poster", onTv)

    parts = []
    if movies.Count() = 1 then parts.Push("1 movie")
    if movies.Count() > 1 then parts.Push(movies.Count().ToStr() + " movies")
    if shows.Count() = 1 then parts.Push("1 TV show")
    if shows.Count() > 1 then parts.Push(shows.Count().ToStr() + " TV shows")
    d.meta = parts.Join("  ·  ")
    if d.rows.Count() = 0 then d.synopsis = "Nothing else with " + d.title + " is on the service right now."
    return d
end function

function PersonTitles(ctype as string, list as dynamic, ctx as object) as object
    out = []
    if not IsArr(list) then return out
    seen = {}
    for each c in list
        key = Str2(c.id)
        if not seen.DoesExist(key) then
            seen[key] = true
            it = MakeItem(ctype, c, ctx)
            if it <> invalid then
                role = Str2(c.character_name)
                if role <> "" then it.subtitle = "as " + role
                out.Push(it)
            end if
        end if
    end for
    return out
end function

' "Today 8:00 PM", "Tomorrow 9:30 AM" or "Fri 7:00 PM", in the TV's own time zone
function WhenLabel(sec as integer) as string
    a = CreateObject("roDateTime")
    a.FromSeconds(sec)
    a.ToLocalTime()
    b = CreateObject("roDateTime")
    b.ToLocalTime()
    day = Left(a.GetWeekday(), 3)
    if a.GetDayOfMonth() = b.GetDayOfMonth() then
        day = "Today"
    else
        b.FromSeconds(b.AsSeconds() + 86400)
        if a.GetDayOfMonth() = b.GetDayOfMonth() then day = "Tomorrow"
    end if
    return day + " " + ClockLabel(sec)
end function

' Guide programme (+ the service's cached extra information, if any) -> details screen data.
' p = { title, desc, start, dur, channelId, channelTitle, locked }
function ProgrammeDetails(info as dynamic, p as object, ctx as object) as object
    d = { type: "programme", id: Int2(p.channelId), title: Str2(p.title), meta: "", synopsis: Str2(p.desc), poster: "", backdrop: "",
          starring: "", director: "", locked: (p.locked = true), inList: false, hasStream: true, resumeAt: 0, seasons: [], playEpisodeId: 0,
          playLabel: "Watch " + Str2(p.channelTitle), rows: [], enriched: false, replay: invalid }
    d.replay = ReplayOf(p, Int2(ctx.now))
    if d.locked then d.replay = invalid
    if d.replay <> invalid and d.replay.finish > 0 then d.playLabel = "Watch " + Str2(p.channelTitle) + " live"
    parts = []
    start = Int2(p.start)
    finish = start + Int2(p.dur)
    if Int2(p.realStart) > 0 and Int2(p.realEnd) > Int2(p.realStart) then
        start = Int2(p.realStart)
        finish = Int2(p.realEnd)
    end if
    if start > 0 then parts.Push(ClockLabel(start) + " - " + ClockLabel(finish))
    if Str2(p.channelTitle) <> "" then parts.Push(Str2(p.channelTitle))

    mt = invalid
    if IsAA(info) then mt = info.match
    if IsAA(mt) then
        d.enriched = true
        if Str2(mt.title) <> "" then d.title = Str2(mt.title)
        if Str2(mt.overview) <> "" then d.synopsis = Str2(mt.overview)
        d.poster = AbsUrl(mt.poster, ctx.base)
        d.backdrop = AbsUrl(mt.backdrop, ctx.base)
        if Int2(mt.year) > 0 then parts.Push(Str2(mt.year))
        if IsArr(mt.genres) and mt.genres.Count() > 0 then
            names = []
            for each g in mt.genres
                if names.Count() < 3 and Str2(g).Trim() <> "" then names.Push(Str2(g).Trim())
            end for
            if names.Count() > 0 then parts.Push(names.Join(", "))
        end if
        if mt.vote_average <> invalid and Val(Str2(mt.vote_average)) > 0 then parts.Push("Rated " + Left(Str2(mt.vote_average), 3))
        if IsArr(mt.directors) and mt.directors.Count() > 0 then
            names = []
            for each g in mt.directors
                if names.Count() < 2 and Str2(g).Trim() <> "" then names.Push(Str2(g).Trim())
            end for
            d.director = names.Join(", ")
        end if
        AddRow(d.rows, "Cast", "person", CastItems(mt.cast, ctx))
    end if
    d.meta = parts.Join("  ·  ")
    return d
end function

' ---------- timeshift ----------

' Whether a guide programme can be played from its start: one that has begun, on a channel
' with timeshift, no older than the channel keeps. finish = 0 for a programme still on air
' (start-over, carrying on into live TV); otherwise catch-up of a finished programme.
' p = { shift (hours), realStart, realEnd }
function ReplayOf(p as dynamic, now as integer) as dynamic
    if not IsAA(p) or p.filler = true then return invalid
    shift = Int2(p.shift)
    rs = Int2(p.realStart)
    re = Int2(p.realEnd)
    if shift <= 0 or rs <= 0 or now <= 0 or re <= rs then return invalid
    if rs >= now then return invalid                       ' not started yet
    if rs < now - shift * 3600 + 120 then return invalid   ' older than the channel keeps
    if re <= now then return { start: rs, finish: re, label: "Watch from the start" }
    return { start: rs, finish: 0, label: "Restart" }
end function

' ---------- adverts ----------

' /ads/serve "ads" list -> what the player needs, in one shape for all four kinds
function NormalizeAds(list as dynamic, base as string) as object
    out = []
    if not IsArr(list) then return out
    for each a in list
        kind = Str2(a.type)
        ad = { id: Int2(a.id), campaignId: Int2(a.campaign_id), placementId: Int2(a.placement_id), kind: kind,
               videoUrl: AbsUrl(a.video_url, base), duration: Int2(a.video_duration), skipAfter: Int2(a.skip_after),
               imageUrl: AbsUrl(a.image_url, base), position: Str2(a.banner_position),
               text: Str2(a.scroll_text), speed: Str2(a.scroll_speed), textColor: Str2(a.text_color), bgColor: Str2(a.bg_color),
               bgAlpha: "CC", fontSize: Str2(a.font_size) }
        ' opacity 0.0-1.0 -> two hex digits
        op = Val(Str2(a.bg_opacity))
        if a.bg_opacity = invalid or op <= 0 then op = 0.8
        if op > 1 then op = 1
        n = Int(op * 255)
        hexDigits = "0123456789ABCDEF"
        ad.bgAlpha = Mid(hexDigits, (n \ 16) + 1, 1) + Mid(hexDigits, (n mod 16) + 1, 1)
        usable = false
        if (kind = "pre_roll" or kind = "mid_roll") and ad.videoUrl <> "" then usable = true
        if kind = "banner" and ad.imageUrl <> "" then usable = true
        if kind = "text_scroller" and ad.text <> "" then usable = true
        if usable and ad.id > 0 and ad.campaignId > 0 then out.Push(ad)
    end for
    return out
end function

' /ads/breaks -> the mid-roll positions in seconds, in order
function MidrollPositions(breaks as dynamic) as object
    out = []
    if not IsArr(breaks) then return out
    for each b in breaks
        at = Int(Val(Str2(b.position)))
        if Str2(b.type) = "mid_roll" and at > 0 then out.Push(at)
    end for
    return out
end function

' External subtitle files of a movie / episode -> tracks for the video player
function SubtitleTracks(list as dynamic, base as string) as object
    out = []
    if not IsArr(list) then return out
    for each s in list
        url = AbsUrl(s.file_path, base)
        if url <> "" then
            name = Str2(s.language_name)
            if name = "" then name = UCase(Str2(s.language_code))
            out.Push({ TrackName: url, Language: Str2(s.language_code), Description: name })
        end if
    end for
    return out
end function


' ---------- stepping back from live TV ----------

' Where a recording asked for "from `start`" should begin so the viewer is `behind` seconds
' behind what live TV was showing. Live TV itself trails real time by a few chunks.
function BehindLivePosition(nowS as integer, start as integer, behind as integer) as integer
    liveDelay = 12
    at = nowS - start - liveDelay - behind
    if at < 1 then at = 1
    return at
end function
