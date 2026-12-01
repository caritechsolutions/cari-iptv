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
    for each s in layout.sections
        stype = Str2(s.section_type)
        settings = s.settings
        if not IsAA(settings) then settings = {}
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
        if style <> "" and IsArr(s.items) then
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
                title = Str2(s.title)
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
            row = { id: it.id, title: it.title, image: it.image, locked: it.locked, number: Int2(c.channel_number), programmes: [] }
            cursor = startSec
            list = byChannel[Str2(c.id)]
            if IsArr(list) then
                for each p in list
                    s = IsoToSeconds(p.start_time)
                    e = IsoToSeconds(p.end_time)
                    if s > 0 and e > cursor and s < endSec then
                        if s < cursor then s = cursor
                        if e > endSec then e = endSec
                        if e - s >= 60 then
                            if s > cursor then AddFiller(row.programmes, cursor, s, it.title)
                            title = Str2(p.title)
                            if title = "" then title = it.title
                            row.programmes.Push({ title: title, desc: Str2(p.description), start: s, dur: e - s, filler: false })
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
    out = { now: "", nxt: "" }
    if not IsAA(c) then return out
    if IsAA(c.now_playing) and Str2(c.now_playing.title) <> "" then
        out.now = Str2(c.now_playing.title)
        e = IsoToSeconds(c.now_playing.end_time)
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
          resumeAt: 0, seasons: [], playEpisodeId: 0, playLabel: "Play" }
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
          resumeAt: 0, seasons: [], playEpisodeId: 0, playLabel: "Play" }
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
                        ep = { id: Int2(e.id), season: num, number: epNum, title: epNum.ToStr() + ". " + title, synopsis: Str2(e.synopsis),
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
