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
            hours = Int(runtime / 60)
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
