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
        if layoutRes.ok then
            rows = ResolvePendingRows(RowsFromLayout(layoutRes.data, ctx), pageType, ctx, cfg)
        end if
    end if

    ' 2. otherwise the built-in screen for that page type
    if rows.Count() = 0 then
        if pageType = "home" then
            latest = ApiCall({ path: "/movies?sort=latest&limit=30" }, cfg)
            if not latest.ok and (latest.code = "UNAUTHORIZED" or latest.code = "NETWORK") then return latest
            hero = HeroRowFromMovies(latest.data, ctx)
            if hero <> invalid then rows.Push(hero)
            r = ApiCall({ path: "/auth/continue-watching" }, cfg)
            AddRow(rows, "Continue Watching", "backdrop", ContinueItems(r.data, ctx))
            r = ApiCall({ path: "/channels?limit=40" }, cfg)
            AddRow(rows, "Live TV", "channel", ItemsFromList("channel", r.data, ctx))
            AddRow(rows, "New Movies", "poster", ItemsFromList("movie", latest.data, ctx))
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
        else if pageType = "category" then
            cid = Int2(req.categoryId).ToStr()
            r = ApiCall({ path: "/movies?sort=latest&limit=100&category_id=" + cid }, cfg)
            if not r.ok and (r.code = "UNAUTHORIZED" or r.code = "NETWORK") then return r
            label = Str2(req.categoryTitle)
            if label <> "" then label = label + "  ·  "
            AddRow(rows, label + "Movies", "poster", ItemsFromList("movie", r.data, ctx))
            r = ApiCall({ path: "/series?sort=latest&limit=100&category_id=" + cid }, cfg)
            AddRow(rows, label + "TV Shows", "poster", ItemsFromList("series", r.data, ctx))
            if rows.Count() = 0 then note = "Nothing in this category yet."
        else if pageType = "watchlist" then
            w = ApiCall({ path: "/auth/watchlist" }, cfg)
            if not w.ok then return w
            mv = ApiCall({ path: "/movies?sort=title&limit=200" }, cfg)
            sr = ApiCall({ path: "/series?sort=title&limit=200" }, cfg)
            items = WatchlistItems(w.data, mv.data, sr.data, ctx)
            AddRow(rows, "My List", "poster", items)
            r = ApiCall({ path: "/auth/continue-watching" }, cfg)
            AddRow(rows, "Continue Watching", "backdrop", ContinueItems(r.data, ctx))
            if items.Count() = 0 then note = "Your list is empty. Open a movie or show and choose Add to My List."
            if items.Count() = 0 and rows.Count() > 0 then note = ""
        else
            note = "This page is coming in a later build."
        end if
    end if
    if rows.Count() = 0 and note = "" then note = "Nothing to show here yet."
    return { ok: true, status: 200, data: { rows: rows, note: note }, code: "", message: "" }
end function

' Fill the per-viewer sections of a layout (continue watching, categories, recommendations)
' in the places the layout put them. Each kind of data is fetched once.
function ResolvePendingRows(rows as object, pageType as string, ctx as object, cfg as object) as object
    out = []
    recs = invalid
    for each r in rows
        if r.pending = invalid then
            out.Push(r)
        else if r.pending = "continue" then
            path = "/auth/continue-watching"
            if pageType = "movies" then path = path + "?type=movie"
            if pageType = "series" then path = path + "?type=series"
            res = ApiCall({ path: path }, cfg)
            title = r.title
            if title = "" then title = "Continue Watching"
            AddRow(out, title, "backdrop", ContinueItems(res.data, ctx))
        else if r.pending = "categories" then
            res = ApiCall({ path: "/categories" }, cfg)
            title = r.title
            if title = "" then title = "Categories"
            AddRow(out, title, "tile", CategoryItems(res.data))
        else
            if recs = invalid then
                path = "/recommendations"
                if pageType = "movies" then path = path + "?type=movie"
                if pageType = "series" then path = path + "?type=series"
                res = ApiCall({ path: path }, cfg)
                recs = []
                if IsArr(res.data) then recs = res.data
            end if
            for each rr in RecommendationRows(recs, r.pending, r.style, r.limit, ctx)
                out.Push(rr)
            end for
        end if
    end for
    return out
end function

' Stream for one item, fetched fresh at play time.
' req = { type: "movie"|"episode"|"channel", id, startAt (seconds), zap: +1|-1 (channels), ent }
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
    if ctype = "episode" then path = "/episodes/"
    r = ApiCall({ path: path + id.ToStr() }, cfg)
    if not r.ok then return r
    c = r.data
    if not IsAA(c) then return { ok: false, status: 404, code: "NOT_FOUND", message: "This title is not available." }
    ' opened from outside the app (a deep link): the screens that normally check the
    ' subscription were skipped, so check it here
    if req.checkLock = true then
        owner = c
        otype = ctype
        if ctype = "episode" and Int2(c.series_id) > 0 then
            sr = ApiCall({ path: "/series/" + Int2(c.series_id).ToStr() }, cfg)
            if sr.ok and IsAA(sr.data) then
                owner = sr.data
                otype = "series"
            end if
        end if
        if IsLocked(owner, otype, req.ent) then return { ok: false, status: 403, code: "LOCKED", message: "This is not included in your subscription." }
    end if
    url = AbsUrl(c.stream_url, cfg.apiBase)
    fallbacks = []
    if ctype = "channel" then
        ' live TV: the server names the edge to play from (and others to fall back on)
        pr = ApiCall({ path: "/channels/" + id.ToStr() + "/play" }, cfg)
        if pr.ok and IsAA(pr.data) and Str2(pr.data.url) <> "" then
            url = Str2(pr.data.url)
            fallbacks = StringList(pr.data.fallback_urls)
        else if pr.code = "GEO_BLOCKED" or pr.code = "NOT_ENTITLED" or pr.code = "RATE_LIMITED" or pr.code = "UNAUTHORIZED" then
            return { ok: false, status: pr.status, code: pr.code, message: pr.message, data: { type: ctype, id: id } }
        end if
        ' any other failure (an older server): the channel's own address, as before
    else if (ctype = "movie" or ctype = "episode") and url <> "" then
        ' films and episodes: the same, for a title on a VOD server
        vpath = "/movies/"
        if ctype = "episode" then vpath = "/episodes/"
        pr = ApiCall({ path: vpath + id.ToStr() + "/play" }, cfg)
        if pr.ok and IsAA(pr.data) and Str2(pr.data.url) <> "" then
            url = Str2(pr.data.url)
            fallbacks = StringList(pr.data.fallback_urls)
        else if pr.code = "GEO_BLOCKED" or pr.code = "NOT_ENTITLED" or pr.code = "RATE_LIMITED" or pr.code = "UNAUTHORIZED" then
            return { ok: false, status: pr.status, code: pr.code, message: pr.message, data: { type: ctype, id: id } }
        end if
        ' any other failure (an older server): the title's own address, as before
    end if
    if url = "" then return { ok: false, status: 404, code: "NO_STREAM", message: "This title has no video yet." }
    title = Str2(c.title)
    if ctype = "channel" then title = Str2(c.name)
    if ctype = "episode" then
        epTitle = title
        title = Str2(c.series_title) + "  -  S" + Str2(c.season_number) + " E" + Str2(c.episode_number)
        if epTitle <> "" then title = title + "  " + epTitle
    end if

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

    data = { url: url, title: title, live: (ctype = "channel"), type: ctype, id: id, number: 0, logo: "", now: "", nxt: "", nowStart: 0, nowEnd: 0,
             startAt: Int2(req.startAt), nextEpisodeId: 0, nextTitle: "", seriesId: 0, introStart: -1, introEnd: -1, creditsStart: -1 }
    data.fallbacks = fallbacks
    data.subtitles = []
    data.shift = 0
    data.categoryId = Int2(c.category_id)
    if ctype <> "channel" then
        data.subtitles = SubtitleTracks(c.subtitles, cfg.apiBase)
        mk = PlaybackMarkers(c.markers)
        data.introStart = mk.introStart
        data.introEnd = mk.introEnd
        data.creditsStart = mk.creditsStart
    end if
    if ctype = "channel" then
        data.number = Int2(c.channel_number)
        data.logo = AbsUrl(c.logo_url, cfg.apiBase)
        nn = NowNext(c)
        data.now = nn.now
        data.nxt = nn.nxt
        data.nowStart = nn.nowStart
        data.nowEnd = nn.nowEnd
        data.shift = Int2(c.timeshift_hours)     ' hours this channel can be played back
    else if ctype = "episode" then
        data.seriesId = Int2(c.series_id)
        if IsAA(c.next_episode) and Str2(c.next_episode.stream_url) <> "" then
            data.nextEpisodeId = Int2(c.next_episode.id)
            data.nextTitle = Str2(c.next_episode.title)
            if data.nextTitle = "" then data.nextTitle = "Episode " + Str2(c.next_episode.episode_number)
        end if
    end if
    return { ok: true, status: 200, code: "", message: "", data: data }
end function

' Everything the details screen shows for a movie or a show
function LoadDetails(req as object, cfg as object) as object
    ctx = { base: cfg.apiBase, ent: req.ent, adult: true }
    ctype = Str2(req.type)
    id = Int2(req.id)
    path = "/movies/"
    if ctype = "series" then path = "/series/"
    r = ApiCall({ path: path + id.ToStr() }, cfg)
    if not r.ok then return r
    if not IsAA(r.data) then return { ok: false, status: 404, code: "NOT_FOUND", message: "This title is not available." }

    w = ApiCall({ path: "/auth/watchlist" }, cfg)
    inList = InWatchlist(w.data, ctype, id)

    d = invalid
    if ctype = "movie" then
        pr = ApiCall({ path: "/auth/watch-progress?content_type=movie&content_id=" + id.ToStr() }, cfg)
        d = MovieDetails(r.data, pr.data, inList, ctx)
    else
        ' progress of every episode (the endpoint takes 100 ids at a time)
        ids = []
        if IsArr(r.data.seasons) then
            for each sn in r.data.seasons
                if IsArr(sn.episodes) then
                    for each e in sn.episodes
                        ids.Push(Str2(e.id))
                    end for
                end if
            end for
        end if
        progMap = {}
        while ids.Count() > 0
            chunk = []
            while chunk.Count() < 100 and ids.Count() > 0
                chunk.Push(ids.Shift())
            end while
            pr = ApiCall({ path: "/auth/watch-progress/batch?content_type=episode&ids=" + chunk.Join(",") }, cfg)
            if IsAA(pr.data) then progMap.Append(pr.data)
        end while
        ' the episode to pick up from, if the viewer is part-way through the show
        resumeId = 0
        cw = ApiCall({ path: "/auth/continue-watching?type=series" }, cfg)
        if IsArr(cw.data) then
            for each x in cw.data
                if Int2(x.id) = id then resumeId = Int2(x.resume_episode_id)
            end for
        end if
        d = SeriesDetails(r.data, progMap, resumeId, inList, ctx)
    end if
    if d = invalid then return { ok: false, status: 404, code: "NOT_FOUND", message: "This title is not available." }
    return { ok: true, status: 200, code: "", message: "", data: d }
end function

' A cast member: what else they are in on this service
function LoadPerson(req as object, cfg as object) as object
    ctx = { base: cfg.apiBase, ent: req.ent, adult: false }
    if IsAA(req.ent) then ctx.adult = Truthy(req.ent.adult_enabled)
    r = ApiCall({ path: "/person/" + Int2(req.id).ToStr() }, cfg)
    if not r.ok then return r
    d = PersonDetails(r.data, ctx)
    if d = invalid then return { ok: false, status: 404, code: "NOT_FOUND", message: "No information about this person yet." }
    return { ok: true, status: 200, code: "", message: "", data: d }
end function

' A programme in the guide, with the extra information the service has collected for its
' title (poster, description, cast). Without any, the guide's own details are shown.
' req.programme = { title, desc, start, dur, channelId, channelTitle, locked }
function LoadProgramme(req as object, cfg as object) as object
    ctx = { base: cfg.apiBase, ent: req.ent, adult: true, now: CreateObject("roDateTime").AsSeconds() }
    p = req.programme
    if not IsAA(p) then return { ok: false, status: 400, code: "BAD_REQUEST", message: "Nothing to show." }
    xfer = CreateObject("roUrlTransfer")
    path = "/epg/programme-info?title=" + xfer.Escape(Str2(p.title))
    if Str2(p.desc) <> "" then path = path + "&description=" + xfer.Escape(Left(Str2(p.desc), 300))
    if Int2(p.channelId) > 0 then path = path + "&channel_id=" + Int2(p.channelId).ToStr()
    r = ApiCall({ path: path }, cfg)
    if not r.ok and (r.code = "UNAUTHORIZED" or r.code = "NETWORK") then return r
    return { ok: true, status: 200, code: "", message: "", data: ProgrammeDetails(r.data, p, ctx) }
end function

function LoadSearch(req as object, cfg as object) as object
    ctx = { base: cfg.apiBase, ent: req.ent, adult: false }
    if IsAA(req.ent) then ctx.adult = Truthy(req.ent.adult_enabled)
    q = Str2(req.query)
    xfer = CreateObject("roUrlTransfer")
    r = ApiCall({ path: "/search?limit=30&q=" + xfer.Escape(q) }, cfg)
    if not r.ok then return r
    rows = SearchRows(r.data, ctx)
    note = ""
    if rows.Count() = 0 then note = "Nothing found for " + Chr(34) + q + Chr(34) + "."
    return { ok: true, status: 200, code: "", message: "", data: { rows: rows, note: note, query: q } }
end function

' Programme guide: every channel with a gap-free schedule from three hours ago (on the
' hour) to 24 hours ahead, the same window the web and mobile guides use.
function LoadGuide(req as object, cfg as object) as object
    ctx = { base: cfg.apiBase, ent: req.ent, adult: false }
    if IsAA(req.ent) then ctx.adult = Truthy(req.ent.adult_enabled)

    ch = ApiCall({ path: "/channels?limit=1000" }, cfg)
    if not ch.ok then return ch
    ' how far back the guide reaches: three hours, or as far as a channel can be replayed
    ' (up to a day; older programmes are reached from the channel itself)
    back = 3
    if IsArr(ch.data) then
        for each c in ch.data
            if IsAA(c) and Int2(c.timeshift_hours) > back then back = Int2(c.timeshift_hours)
        end for
    end if
    if back > 24 then back = 24
    epg = ApiCall({ path: "/epg?limit=200&past_hours=" + back.ToStr() }, cfg)
    if not epg.ok and (epg.code = "UNAUTHORIZED" or epg.code = "NETWORK") then return epg

    now = CreateObject("roDateTime").AsSeconds()
    startSec = ((now \ 3600) - back) * 3600      ' whole-number division: see AddFiller
    endSec = startSec + (back + 24) * 3600
    rows = BuildGuide(ch.data, epg.data, ctx, startSec, endSec)

    note = ""
    if rows.Count() = 0 then note = "No channels to show yet."
    return { ok: true, status: 200, code: "", message: "", data: { startSec: startSec, endSec: endSec, rows: rows, note: note } }
end function

' A channel from a moment in the past: start-over of what is on, or catch-up of what has aired.
' req = { id (channel), start, finish (0 = still on air), title }
function LoadTimeshift(req as object, cfg as object) as object
    path = "/channels/" + Int2(req.id).ToStr() + "/timeshift?start=" + Int2(req.start).ToStr()
    if Int2(req.finish) > 0 then path = path + "&end=" + Int2(req.finish).ToStr()
    r = ApiCall({ path: path }, cfg)
    if not r.ok then return r
    if not IsAA(r.data) or Str2(r.data.url) = "" then return { ok: false, status: 404, code: "NOT_FOUND", message: "That programme is not available to replay." }
    title = Str2(req.title)
    if title = "" then title = Str2(r.data.channel_name)
    data = { url: Str2(r.data.url), title: title, live: false, type: "timeshift", id: Int2(req.id), number: 0, logo: "", now: "", nxt: "", nowStart: 0, nowEnd: 0,
             startAt: 0, nextEpisodeId: 0, nextTitle: "", seriesId: 0, introStart: -1, introEnd: -1, creditsStart: -1, subtitles: [], categoryId: 0, shift: 0 }
    data.fallbacks = StringList(r.data.fallback_urls)
    ' a step back from live TV begins a little behind live, not at the start of the recording
    if Int2(req.behind) > 0 then data.startAt = BehindLivePosition(CreateObject("roDateTime").AsSeconds(), Int2(req.start), Int2(req.behind))
    return { ok: true, status: 200, code: "", message: "", data: data }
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

' ---------- adverts (the same ad server and endpoints the web player uses) ----------

' req = { zone: "pre_roll"|"mid_roll"|"banner"|"text_scroller", ctx: { contentType, contentId, channelId, categoryId } }
function LoadAds(req as object, cfg as object) as object
    q = "zone_type=" + Str2(req.zone) + "&platform=" + cfg.platform
    user = SessionUser()
    if Int2(user.id) > 0 then q = q + "&user_id=" + Int2(user.id).ToStr()
    c = req.ctx
    if IsAA(c) then
        if Str2(c.contentType) <> "" then q = q + "&content_type=" + Str2(c.contentType)
        if Int2(c.contentId) > 0 then q = q + "&content_id=" + Int2(c.contentId).ToStr()
        if Int2(c.channelId) > 0 then q = q + "&channel_id=" + Int2(c.channelId).ToStr()
        if Int2(c.categoryId) > 0 then q = q + "&category_id=" + Int2(c.categoryId).ToStr()
    end if
    res = HttpSend("GET", cfg.apiBase + "/api/v1/ads/serve?" + q, "", {}, 8000)
    ads = []
    if res.status = 200 then
        json = ParseJson(res.body)
        if IsAA(json) then ads = NormalizeAds(json.ads, cfg.apiBase)
    end if
    ' no adverts is a normal answer: playback simply carries on
    return { ok: true, status: 200, code: "", message: "", data: { ads: ads, zone: Str2(req.zone) } }
end function

' req = { kind: "impression"|"event", ad: { id, campaignId, placementId }, eventType, ctx }
function TrackAd(req as object, cfg as object) as object
    ad = req.ad
    if not IsAA(ad) or Int2(ad.id) <= 0 or Int2(ad.campaignId) <= 0 then return { ok: true, status: 200, code: "", message: "", data: invalid }
    user = SessionUser()
    fields = { campaign_id: Int2(ad.campaignId), creative_id: Int2(ad.id), user_id: Int2(user.id) }
    path = "/ads/event"
    if Str2(req.kind) = "impression" then
        path = "/ads/impression"
        fields.platform = cfg.platform
        if Int2(ad.placementId) > 0 then fields.placement_id = Int2(ad.placementId)
        c = req.ctx
        if IsAA(c) then
            fields.content_type = Str2(c.contentType)
            if Int2(c.contentId) > 0 then fields.content_id = Int2(c.contentId)
            if Int2(c.channelId) > 0 then fields.channel_id = Int2(c.channelId)
        end if
    else
        fields.event_type = Str2(req.eventType)
    end if
    ' zero means "not given" to the server; leave such fields out
    body = {}
    for each k in fields
        v = fields[k]
        if IsStr(v) or Int2(v) > 0 then body[k] = v
    end for
    HttpSend("POST", cfg.apiBase + "/api/v1" + path, FormEncode(body), { "Content-Type": "application/x-www-form-urlencoded" }, 8000)
    return { ok: true, status: 200, code: "", message: "", data: invalid }
end function

' Where the mid-roll breaks of a film / episode fall. req = { type: "movie"|"episode", id, duration }
function LoadAdBreaks(req as object, cfg as object) as object
    q = "content_type=" + Str2(req.type) + "&content_id=" + Int2(req.id).ToStr() + "&duration=" + Int2(req.duration).ToStr()
    res = HttpSend("GET", cfg.apiBase + "/api/v1/ads/breaks?" + q, "", {}, 8000)
    positions = []
    if res.status = 200 then
        json = ParseJson(res.body)
        if IsAA(json) then positions = MidrollPositions(json.breaks)
    end if
    return { ok: true, status: 200, code: "", message: "", data: { positions: positions, id: Int2(req.id) } }
end function

' When banners and text scrollers appear over the picture (Admin > Settings > Ads)
function LoadAdSettings(cfg as object) as object
    s = { bannerOn: true, bannerDelay: 30, bannerShow: 15, bannerRepeat: 300, scrollerOn: true, scrollerDelay: 15, scrollerRepeat: 300 }
    res = HttpSend("GET", cfg.apiBase + "/api/v1/ads/overlay-settings", "", {}, 8000)
    if res.status = 200 then
        json = ParseJson(res.body)
        if IsAA(json) and IsAA(json.settings) then
            x = json.settings
            s.bannerOn = Truthy(x.banner_enabled)
            s.scrollerOn = Truthy(x.scroller_enabled)
            if Int2(x.banner_initial_delay) > 0 then s.bannerDelay = Int2(x.banner_initial_delay)
            if Int2(x.banner_display_duration) > 0 then s.bannerShow = Int2(x.banner_display_duration)
            s.bannerRepeat = Int2(x.banner_repeat_interval)
            if Int2(x.scroller_initial_delay) > 0 then s.scrollerDelay = Int2(x.scroller_initial_delay)
            s.scrollerRepeat = Int2(x.scroller_repeat_interval)
        end if
    end if
    return { ok: true, status: 200, code: "", message: "", data: s }
end function
