' Builds the rows for one page. Blocking network calls: Task thread only.

function LoadBootstrap(cfg as object) as object
    conf = ApiCall({ path: "/app/config/" + cfg.platform }, cfg)
    if not conf.ok then return conf
    ent = ApiCall({ path: "/auth/entitlements" }, cfg)
    if not ent.ok and ent.code = "UNAUTHORIZED" then return ent
    me = ApiCall({ path: "/auth/me" }, cfg)
    if not me.ok and (me.code = "UNAUTHORIZED" or me.code = "ACCOUNT_INACTIVE") then
        me.code = "UNAUTHORIZED"
        return me
    end if
    if me.ok and IsAA(me.data) then RegWrite("user", FormatJson(me.data))
    data = { nav: NavEntries(conf.data), ent: invalid, user: SessionUser() }
    if ent.ok and IsAA(ent.data) then data.ent = ent.data
    return { ok: true, status: 200, data: data, code: "", message: "" }
end function

function LoadPage(req as object, cfg as object) as object
    ent = req.ent
    ctx = { base: cfg.apiBase, ent: ent, adult: false }
    if IsAA(ent) then ctx.adult = Truthy(ent.adult_enabled)
    pageType = Str2(req.pageType)
    layoutId = Int2(req.layoutId)
    rows = []
    note = ""

    ' 1. the layout linked to the page; for Home, else the platform default
    layoutRes = invalid
    if layoutId > 0 then
        layoutRes = ApiCall({ path: "/app/layout/" + cfg.platform + "?id=" + layoutId.ToStr() }, cfg)
    else if pageType = "home" then
        layoutRes = ApiCall({ path: "/app/layout/" + cfg.platform }, cfg)
    end if
    if layoutRes <> invalid then
        if layoutRes.code = "UNAUTHORIZED" or layoutRes.code = "NETWORK" then return layoutRes
        if layoutRes.ok then rows = RowsFromLayout(layoutRes.data, ctx)
    end if

    ' 2. otherwise the built-in screen for that page type
    if rows.Count() = 0 then
        if pageType = "home" then
            r = ApiCall({ path: "/channels?limit=40" }, cfg)
            if not r.ok and (r.code = "UNAUTHORIZED" or r.code = "NETWORK") then return r
            AddRow(rows, "Live TV", "channel", ItemsFromList("channel", r.data, ctx))
            r = ApiCall({ path: "/movies?sort=latest&limit=30" }, cfg)
            AddRow(rows, "New Movies", "poster", ItemsFromList("movie", r.data, ctx))
            r = ApiCall({ path: "/series?sort=latest&limit=30" }, cfg)
            AddRow(rows, "TV Shows", "poster", ItemsFromList("series", r.data, ctx))
            r = ApiCall({ path: "/movies?sort=popular&limit=30" }, cfg)
            AddRow(rows, "Popular Movies", "poster", ItemsFromList("movie", r.data, ctx))
        else if pageType = "live_tv" then
            r = ApiCall({ path: "/channels?limit=1000" }, cfg)
            if not r.ok then return r
            rows = ChannelRowsByCategory(r.data, ctx)
        else if pageType = "movies" or pageType = "series" then
            kind = "movie"
            if pageType = "series" then kind = "series"
            r = ApiCall({ path: "/" + pageType + "?sort=latest&limit=40" }, cfg)
            if not r.ok then return r
            AddRow(rows, "Recently Added", "poster", ItemsFromList(kind, r.data, ctx))
            r = ApiCall({ path: "/" + pageType + "?sort=popular&limit=40" }, cfg)
            AddRow(rows, "Most Watched", "poster", ItemsFromList(kind, r.data, ctx))
            r = ApiCall({ path: "/" + pageType + "?sort=rating&limit=40" }, cfg)
            AddRow(rows, "Top Rated", "poster", ItemsFromList(kind, r.data, ctx))
            r = ApiCall({ path: "/" + pageType + "?sort=title&limit=200" }, cfg)
            AddRow(rows, "A to Z", "poster", ItemsFromList(kind, r.data, ctx))
        else
            note = "This page is coming in the next build."
        end if
    end if
    if rows.Count() = 0 and note = "" then note = "Nothing to show here yet."
    return { ok: true, status: 200, data: { rows: rows, note: note }, code: "", message: "" }
end function

' Stream for one item, fetched fresh at play time.
' req = { type: "movie"|"channel", id, zap: +1|-1 (channels: move to the next/previous one), ent }
function LoadPlayback(req as object, cfg as object) as object
    ctype = Str2(req.type)
    id = Int2(req.id)

    if ctype = "channel" and Int2(req.zap) <> 0 then
        ctx = { base: cfg.apiBase, ent: req.ent, adult: false }
        if IsAA(req.ent) then ctx.adult = Truthy(req.ent.adult_enabled)
        list = ApiCall({ path: "/channels?limit=1000" }, cfg)
        if not list.ok then return list
        target = ZapTarget(list.data, id, Int2(req.zap), ctx)
        if target = invalid then return { ok: false, status: 404, code: "NOT_FOUND", message: "No other channel is available." }
        id = Int2(target.id)
    end if

    path = "/movies/"
    if ctype = "channel" then path = "/channels/"
    r = ApiCall({ path: path + id.ToStr() }, cfg)
    if not r.ok then return r
    c = r.data
    if not IsAA(c) then return { ok: false, status: 404, code: "NOT_FOUND", message: "This title is not available." }
    url = AbsUrl(c.stream_url, cfg.apiBase)
    if url = "" then return { ok: false, status: 404, code: "NO_STREAM", message: "This title has no video yet." }
    title = Str2(c.title)
    if ctype = "channel" then title = Str2(c.name)

    ' Look at the HLS master playlist first: a stream this model cannot decode would
    ' otherwise just fail silently in the player.
    if StreamFormat(url) = "hls" then
        pl = HttpSend("GET", url, "", {}, 8000)
        if pl.status = 200 then
            codecs = PlaylistCodecs(pl.body)
            if codecs.hevc and not codecs.avc and not CanDecode("hevc") then
                return { ok: false, status: 415, code: "UNSUPPORTED_CODEC", message: title + " is broadcast in HEVC (H.265) video, which this Roku model cannot play. An H.264 version of the stream is needed for this device.", data: { type: ctype, id: id } }
            end if
        end if
    end if

    data = { url: url, title: title, live: (ctype = "channel"), type: ctype, id: id, number: 0, logo: "", now: "", nxt: "" }
    if ctype = "channel" then
        data.number = Int2(c.channel_number)
        data.logo = AbsUrl(c.logo_url, cfg.apiBase)
        nn = NowNext(c)
        data.now = nn.now
        data.nxt = nn.nxt
    end if
    return { ok: true, status: 200, code: "", message: "", data: data }
end function

' Programme guide. Returns the response plus a ContentNode tree for the TimeGrid
' (built here, off the render thread, because it can run to thousands of nodes).
function LoadGuide(req as object, cfg as object) as object
    ctx = { base: cfg.apiBase, ent: req.ent, adult: false }
    if IsAA(req.ent) then ctx.adult = Truthy(req.ent.adult_enabled)

    ch = ApiCall({ path: "/channels?limit=1000" }, cfg)
    if not ch.ok then return ch
    epg = ApiCall({ path: "/epg?limit=120" }, cfg)
    if not epg.ok and (epg.code = "UNAUTHORIZED" or epg.code = "NETWORK") then return epg

    ' the grid starts on the half hour before now and covers the next 24 hours
    now = CreateObject("roDateTime").AsSeconds()
    startSec = ((now - 900) \ 1800) * 1800   ' whole-number division: see AddFiller
    endSec = startSec + 24 * 3600
    guide = BuildGuide(ch.data, epg.data, ctx, startSec, endSec)

    root = CreateObject("roSGNode", "ContentNode")
    for each row in guide
        chNode = root.createChild("ContentNode")
        chNode.id = row.id.ToStr()
        chNode.title = row.title
        chNode.update({ hdSmallIconUrl: row.image }, true)
        chNode.addFields({ locked: row.locked, channelNumber: row.number })
        for each p in row.programmes
            pn = chNode.createChild("ContentNode")
            pn.title = p.title
            pn.description = p.desc
            pn.playStart = p.start
            pn.playDuration = p.dur
        end for
    end for

    note = ""
    if guide.Count() = 0 then note = "No channels to show yet."
    return { ok: true, status: 200, code: "", message: "", data: { startSec: startSec, count: guide.Count(), note: note }, node: root }
end function

' Which video codecs an HLS master playlist offers
function PlaylistCodecs(body as string) as object
    text = LCase(body)
    return {
        hevc: (Instr(1, text, "hvc1") > 0 or Instr(1, text, "hev1") > 0)
        avc: (Instr(1, text, "avc1") > 0 or Instr(1, text, "avc3") > 0)
    }
end function

function CanDecode(codec as string) as boolean
    di = CreateObject("roDeviceInfo")
    res = di.CanDecodeVideo({ Codec: codec })
    if res = invalid then return true   ' unknown: let the player try
    return res.Result = true
end function
