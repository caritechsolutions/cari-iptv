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

' Stream for one item, fetched fresh at play time
function LoadPlayback(req as object, cfg as object) as object
    ctype = Str2(req.type)
    path = "/movies/"
    if ctype = "channel" then path = "/channels/"
    r = ApiCall({ path: path + Int2(req.id).ToStr() }, cfg)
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
                return { ok: false, status: 415, code: "UNSUPPORTED_CODEC", message: "This is broadcast in HEVC (H.265) video, which this Roku model cannot play. An H.264 version of the stream is needed for this device." }
            end if
        end if
    end if
    return { ok: true, status: 200, code: "", message: "", data: { url: url, title: title, live: (ctype = "channel"), type: ctype, id: Int2(c.id) } }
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
