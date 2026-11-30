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
    item = { type: ctype, id: Int2(c.id), title: "", subtitle: "", image: "", backdrop: "", synopsis: "", streamUrl: "", locked: false }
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
                rows.Push({ title: title, style: style, items: items })
            end if
        end if
    end for
    return rows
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
