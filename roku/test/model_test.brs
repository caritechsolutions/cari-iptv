' Off-device unit tests for source/utils.brs and source/model.brs.
'   npx brs roku/src/source/utils.brs roku/src/source/model.brs roku/test/model_test.brs
sub check(name as string, cond as boolean)
    if cond then
        m.pass = m.pass + 1
        print "PASS  " + name
    else
        m.fail = m.fail + 1
        print "FAIL  " + name
    end if
end sub

sub main()
    m.pass = 0
    m.fail = 0
    base = "https://tv.example"

    ' ---- value helpers: the API may send ids/flags as numbers, strings or booleans
    check("Str2 int", Str2(42) = "42")
    check("Str2 string", Str2("7") = "7")
    check("Str2 invalid", Str2(invalid) = "")
    check("Str2 float whole", Str2(7.0) = "7")
    check("Int2 string", Int2("15") = 15)
    check("Int2 invalid", Int2(invalid) = 0)
    check("Truthy forms", Truthy(true) and Truthy(1) and Truthy("1") and Truthy("true") and not Truthy(0) and not Truthy("0") and not Truthy(false) and not Truthy(invalid))
    check("AbsUrl relative", AbsUrl("/uploads/a.webp", base) = "https://tv.example/uploads/a.webp")
    check("AbsUrl absolute", AbsUrl("http://x/y.m3u8", base) = "http://x/y.m3u8")
    check("AbsUrl empty", AbsUrl(invalid, base) = "")
    check("StreamFormat", StreamFormat("https://a/b/master.m3u8?t=1") = "hls" and StreamFormat("http://a/x.mpd") = "dash" and StreamFormat("http://a/x.MP4") = "mp4" and StreamFormat("http://a/live/1") = "hls")
    check("HexColor", HexColor("#01b1dd") = "0x01B1DDFF" and HexColor("#0F172A", "B3") = "0x0F172AB3")
    check("DisplayHost", DisplayHost("https://player.caritech.net") = "player.caritech.net" and DisplayHost("http://a.b:8000/x") = "a.b:8000")

    ' ---- lock rule (same as web player)
    free = ParseJson("{""id"":1,""is_free"":true,""is_restricted"":true}")
    open = ParseJson("{""id"":2,""is_free"":false,""is_restricted"":false}")
    gated = ParseJson("{""id"":3,""is_free"":0,""is_restricted"":1}")
    noSub = ParseJson("{""has_subscription"":false,""movies"":[]}")
    subA = ParseJson("{""has_subscription"":true,""movies"":[3],""channels"":[]}")
    subStr = ParseJson("{""has_subscription"":true,""movies"":[""3""]}")
    subB = ParseJson("{""has_subscription"":true,""movies"":[9]}")
    check("free content never locked", not IsLocked(free, "movie", noSub))
    check("no subscription locks the rest", IsLocked(open, "movie", noSub) and IsLocked(gated, "movie", noSub))
    check("subscriber gets ungrouped content", not IsLocked(open, "movie", subA))
    check("subscriber entitled to grouped content", not IsLocked(gated, "movie", subA) and not IsLocked(gated, "movie", subStr))
    check("subscriber not entitled", IsLocked(gated, "movie", subB) and IsLocked(gated, "channel", subA))
    check("no entitlements loaded -> not locked", not IsLocked(gated, "movie", invalid))

    ' ---- items
    ctx = { base: base, ent: subA, adult: false }
    mv = MakeItem("movie", ParseJson("{""id"":""3"",""title"":""Heat"",""year"":1995,""runtime"":170,""genres"":""[\""Crime\"",\""Drama\""]"",""vote_average"":""8.3"",""poster_url"":""/uploads/vod/3/p.webp"",""backdrop_url"":""https://img/b.jpg"",""stream_url"":""/content/3/master.m3u8"",""synopsis"":""A heist."",""is_free"":0,""is_restricted"":1}"), ctx)
    check("movie item", mv.id = 3 and mv.title = "Heat" and mv.image = "https://tv.example/uploads/vod/3/p.webp" and mv.backdrop = "https://img/b.jpg" and mv.streamUrl = "https://tv.example/content/3/master.m3u8" and mv.locked = false)
    check("movie meta line", mv.subtitle = "1995  ·  2h 50m  ·  Crime, Drama  ·  Rated 8.3")
    ch = MakeItem("channel", ParseJson("{""id"":5,""name"":""CBC TV8"",""logo_url"":""/uploads/channel/5/l.webp"",""stream_url"":""http://s/8.m3u8"",""channel_number"":8,""category_name"":""Local"",""is_free"":true}"), ctx)
    check("channel item", ch.title = "CBC TV8" and ch.subtitle = "Channel 8  ·  Local" and ch.streamUrl = "http://s/8.m3u8" and not ch.locked)
    sr = MakeItem("series", ParseJson("{""id"":9,""title"":""Black Sails"",""season_count"":4,""year"":2014,""genres"":[{""name"":""Adventure""}],""is_free"":false,""is_restricted"":false}"), ctx)
    check("series item", sr.subtitle = "4 seasons  ·  2014  ·  Adventure" and sr.streamUrl = "")
    adult = ParseJson("{""id"":4,""title"":""X"",""is_adult"":1}")
    check("adult hidden unless enabled", MakeItem("movie", adult, ctx) = invalid and MakeItem("movie", adult, { base: base, ent: subA, adult: true }) <> invalid)
    check("missing content skipped", MakeItem("movie", invalid, ctx) = invalid and MakeItem("movie", ParseJson("{""id"":1}"), ctx) = invalid)
    check("custom needs image", MakeItem("custom", ParseJson("{""title"":""Promo""}"), ctx) = invalid and MakeItem("custom", ParseJson("{""title"":""Promo"",""image_url"":""/uploads/layout/1.webp""}"), ctx).image = "https://tv.example/uploads/layout/1.webp")

    ' ---- layout -> rows
    layout = ParseJson(ReadAsciiFile("pkg:/test/layout_fixture.json"))
    if layout = invalid then layout = ParseJson(ReadAsciiFile("roku/test/layout_fixture.json"))
    rows = RowsFromLayout(layout.data, ctx)
    check("layout: drawable sections only, empty ones dropped (continue watching kept as a marker)", rows.Count() = 5 and rows[2].pending = "continue")
    check("hero row uses backdrops", rows[0].style = "hero" and rows[0].title = "Featured" and rows[0].items[0].image = "https://img/heat-b.jpg" and rows[0].items.Count() = 2)
    check("content_row poster", rows[1].style = "poster" and rows[1].title = "New Movies" and rows[1].items[0].image = "https://tv.example/uploads/vod/3/p.webp")
    check("content_row backdrop style", rows[3].style = "backdrop")
    check("channel_row", rows[4].style = "channel" and rows[4].items.Count() = 2 and rows[4].items[1].title = "NCN")
    check("hero row carries slideshow settings", rows[0].auto = true and rows[0].interval = 8 and rows[1].auto = false)
    hr = HeroRowFromMovies(ParseJson("[{""id"":1,""title"":""A"",""poster_url"":""/p1.webp"",""backdrop_url"":""/b1.webp"",""is_free"":true},{""id"":2,""title"":""NoWide"",""poster_url"":""/p2.webp"",""is_free"":true},{""id"":3,""title"":""C"",""backdrop_url"":""/b3.webp"",""is_free"":true}]"), ctx)
    check("built-in hero: movies with a wide picture only", hr.style = "hero" and hr.auto and hr.items.Count() = 2 and hr.items[0].image = "https://tv.example/b1.webp" and hr.items[1].title = "C")
    check("built-in hero: none when nothing qualifies", HeroRowFromMovies(ParseJson("[{""id"":2,""title"":""NoWide""}]"), ctx) = invalid)
    check("no layout -> no rows", RowsFromLayout(invalid, ctx).Count() = 0)

    ' ---- channels by category
    chans = ParseJson("[{""id"":1,""name"":""A"",""category_name"":""News""},{""id"":2,""name"":""B"",""category_name"":""Sports""},{""id"":3,""name"":""C"",""category_name"":""news""},{""id"":4,""name"":""D""}]")
    crows = ChannelRowsByCategory(chans, ctx)
    check("channels grouped by category", crows.Count() = 3 and crows[0].title = "News" and crows[0].items.Count() = 2 and crows[2].title = "Channels")

    ' ---- navigation
    nav = NavEntries(ParseJson("{""navigation"":{""items"":[{""label"":""Home"",""target"":""page"",""page_type"":""home"",""layout_id"":""12""},{""label"":""Films"",""target"":""page"",""page_type"":""movies"",""layout_id"":null},{""label"":""Site"",""target"":""url"",""url"":""https://x""},{""label"":""Player"",""target"":""page"",""page_type"":""player""}]}}"))
    check("nav from admin + extras appended", nav.Count() = 5 and nav[0].layoutId = 12 and nav[1].label = "Films" and nav[1].layoutId = 0 and nav[4].pageType = "settings")
    def = NavEntries(ParseJson("{""navigation"":null}"))
    check("built-in nav when none configured", def[1].pageType = "live_tv")

    ' ---- time
    check("IsoToSeconds Z form", IsoToSeconds("2026-11-30T14:00:00Z") = 1796047200)
    check("IsoToSeconds SQL form", IsoToSeconds("2026-11-30 14:00:00") = 1796047200)
    check("IsoToSeconds junk", IsoToSeconds("") = 0 and IsoToSeconds(invalid) = 0)

    ' ---- programme guide: gap-free, no overlaps, clipped to the window
    t0 = 1796047200   ' 14:00
    gch = ParseJson("[{""id"":1,""name"":""One"",""channel_number"":1,""is_free"":true},{""id"":2,""name"":""Two"",""is_free"":true},{""id"":3,""name"":""Adult"",""is_adult"":1}]")
    gep = ParseJson("[{""channel_id"":1,""programmes"":[" + "{""title"":""Early"",""start_time"":""2026-11-30T13:00:00Z"",""end_time"":""2026-11-30T14:30:00Z""}," + "{""title"":""Overlap"",""start_time"":""2026-11-30T14:15:00Z"",""end_time"":""2026-11-30T15:00:00Z"",""description"":""d""}," + "{""title"":""AfterGap"",""start_time"":""2026-11-30T16:00:00Z"",""end_time"":""2026-11-30T17:00:00Z""}," + "{""title"":""Past"",""start_time"":""2026-11-30T10:00:00Z"",""end_time"":""2026-11-30T11:00:00Z""}]}]")
    g = BuildGuide(gch, gep, ctx, t0, t0 + 4 * 3600)
    check("guide: adult channel hidden, others kept", g.Count() = 2 and g[0].title = "One" and g[0].number = 1)
    p1 = g[0].programmes
    ok1 = (p1[0].title = "Early" and p1[0].start = t0 and p1[0].dur = 1800)
    ok1 = ok1 and (p1[1].title = "Overlap" and p1[1].start = t0 + 1800 and p1[1].dur = 1800 and p1[1].desc = "d")
    ok1 = ok1 and (p1[2].filler and p1[2].title = "One Content" and p1[2].desc = "Regular programming on One" and p1[2].start = t0 + 3600 and p1[2].dur = 3600)
    ok1 = ok1 and (p1[3].title = "AfterGap" and p1[3].start = t0 + 7200)
    ok1 = ok1 and (p1[4].filler and p1[4].start = t0 + 10800 and p1[4].dur = 3600 and p1.Count() = 5)
    check("guide: clip, de-overlap, fill gaps with '<Channel> Content'", ok1)
    contiguous = true
    for each row in g
        cur = t0
        for each pr in row.programmes
            if pr.start <> cur or pr.dur < 60 then contiguous = false
            cur = pr.start + pr.dur
        end for
        if cur <> t0 + 4 * 3600 then contiguous = false
    end for
    check("guide: every row covers the whole window with no gaps", contiguous)
    check("guide: channel without data gets hourly placeholder blocks", g[1].programmes.Count() = 4 and g[1].programmes[0].title = "Two Content" and g[1].programmes[0].dur = 3600)
    ' a gap that starts mid-hour is cut on the hour
    gh = BuildGuide(gch, ParseJson("[{""channel_id"":2,""programmes"":[{""title"":""P"",""start_time"":""2026-11-30T14:00:00Z"",""end_time"":""2026-11-30T14:20:00Z""}]}]"), ctx, t0, t0 + 7200)
    p2 = gh[1].programmes
    check("guide: mid-hour gap cut on the hour", p2.Count() = 3 and p2[1].start = t0 + 1200 and p2[1].dur = 2400 and p2[2].start = t0 + 3600)
    ' a sliver under a minute is absorbed, not dropped
    gs = BuildGuide(gch, ParseJson("[{""channel_id"":2,""programmes"":[{""title"":""P"",""start_time"":""2026-11-30T14:00:00Z"",""end_time"":""2026-11-30T14:59:30Z""}]}]"), ctx, t0, t0 + 7200)
    p3 = gs[1].programmes
    check("guide: sub-minute sliver absorbed", p3.Count() = 2 and p3[0].dur = 3600 and p3[1].start = t0 + 3600)

    ' ---- which programme is on at a time
    check("ProgrammeAt inside / edges / outside", ProgrammeAt(p1, t0) = 0 and ProgrammeAt(p1, t0 + 1799) = 0 and ProgrammeAt(p1, t0 + 1800) = 1 and ProgrammeAt(p1, t0 + 4 * 3600 - 1) = 4 and ProgrammeAt(p1, t0 + 4 * 3600) = -1 and ProgrammeAt(p1, t0 - 1) = -1 and ProgrammeAt([], t0) = -1)

    ' ---- now / next
    nn = NowNext(ParseJson("{""now_playing"":{""title"":""News"",""end_time"":""2026-11-30 15:00:00""},""next_up"":{""title"":""Sport"",""start_time"":""2026-11-30 15:00:00""}}"))
    check("now/next carries the times for a progress bar", nn.nowEnd = 1796050800 and nn.nowStart = 0)
    check("now/next lines", Left(nn.now, 12) = "News  (until" and Right(nn.nxt, 5) = "Sport")
    check("now/next empty", NowNext(ParseJson("{""now_playing"":null}")).now = "")

    ' ---- channel surfing
    zc = ParseJson("[{""id"":1,""name"":""A"",""stream_url"":""u1"",""is_free"":true},{""id"":2,""name"":""B"",""stream_url"":""u2"",""is_free"":false,""is_restricted"":true},{""id"":3,""name"":""C"",""stream_url"":"""",""is_free"":true},{""id"":4,""name"":""D"",""stream_url"":""u4"",""is_free"":true}]")
    check("zap up skips locked and streamless", Int2(ZapTarget(zc, 1, 1, { base: base, ent: subB, adult: false }).id) = 4)
    check("zap wraps", Int2(ZapTarget(zc, 4, 1, { base: base, ent: subB, adult: false }).id) = 1 and Int2(ZapTarget(zc, 1, -1, { base: base, ent: subB, adult: false }).id) = 4)
    check("zap with nothing else", ZapTarget(ParseJson("[{""id"":1,""name"":""A"",""stream_url"":""""}]"), 1, 1, ctx) = invalid)

    ' ---- watching
    check("ClockTime", ClockTime(75) = "1:15" and ClockTime(3725) = "1:02:05" and ClockTime(5) = "0:05")
    check("ProgressPermille", ProgressPermille(300, 1200, false) = 250 and ProgressPermille("300", "1200", 0) = 250 and ProgressPermille(300, 1200, 1) = 0 and ProgressPermille(0, 1200, false) = 0 and ProgressPermille(10, 0, false) = 0)
    cwl = ParseJson("[{""content_type"":""movie"",""content_id"":3,""progress_seconds"":600,""duration_seconds"":6000,""id"":3,""title"":""Heat"",""poster_url"":""/p.webp"",""backdrop_url"":""/b.webp"",""is_free"":true}," + "{""content_type"":""series"",""id"":9,""title"":""Black Sails"",""poster_url"":""/p9.webp"",""backdrop_url"":"""",""progress_seconds"":100,""duration_seconds"":3000,""resume_episode_id"":77,""resume_season_number"":2,""resume_episode_number"":4,""is_free"":true}," + "{""content_type"":""movie"",""title"":""Unknown Movie""}]")
    cw = ContinueItems(cwl, ctx)
    check("continue watching: movie card", cw[0].type = "movie" and cw[0].progress = 100 and cw[0].image = "https://tv.example/b.webp" and cw[0].subtitle = "90 min left")
    check("continue watching: show resumes at its episode", cw[1].type = "series" and cw[1].resumeEpisodeId = 77 and cw[1].subtitle = "S2 E4  ·  48 min left" and cw[1].image = "https://tv.example/p9.webp")
    check("continue watching: titles that no longer exist are left out", cw.Count() = 2)

    wl = ParseJson("[{""content_type"":""series"",""content_id"":9},{""content_type"":""movie"",""content_id"":""3""},{""content_type"":""movie"",""content_id"":404}]")
    mvl = ParseJson("[{""id"":3,""title"":""Heat"",""is_free"":true},{""id"":5,""title"":""Other"",""is_free"":true}]")
    srl = ParseJson("[{""id"":9,""title"":""Black Sails"",""is_free"":true}]")
    wi = WatchlistItems(wl, mvl, srl, ctx)
    check("my list: matched in list order, missing skipped", wi.Count() = 2 and wi[0].title = "Black Sails" and wi[1].title = "Heat")
    check("InWatchlist", InWatchlist(wl, "movie", 3) and not InWatchlist(wl, "series", 3) and not InWatchlist(invalid, "movie", 3))

    srch = SearchRows(ParseJson("[{""id"":12,""title"":""BET"",""image_url"":""/l.webp"",""content_type"":""channel"",""is_free"":1},{""id"":3,""title"":""Heat"",""image_url"":""/p.webp"",""content_type"":""movie"",""year"":1995,""is_free"":true},{""id"":9,""title"":""Black Sails"",""image_url"":""/p9.webp"",""content_type"":""series"",""is_free"":true}]"), ctx)
    check("search rows by kind", srch.Count() = 3 and srch[0].title = "Movies" and srch[0].items[0].image = "https://tv.example/p.webp" and srch[2].style = "channel" and srch[2].items[0].title = "BET")
    check("search empty", SearchRows(ParseJson("[]"), ctx).Count() = 0)

    cl = CastLines(ParseJson("[{""name"":""Al Pacino"",""role"":""actor""},{""name"":""Michael Mann"",""role"":""director""},{""name"":""Robert De Niro""}]"))
    check("cast lines", cl.starring = "Al Pacino, Robert De Niro" and cl.director = "Michael Mann")

    mrec = ParseJson("{""id"":3,""title"":""Heat"",""year"":1995,""stream_url"":""/c/3/master.m3u8"",""synopsis"":""A heist."",""is_free"":true,""cast"":[{""name"":""Al Pacino"",""role"":""actor""}]}")
    md = MovieDetails(mrec, ParseJson("{""progress_seconds"":900,""duration_seconds"":6000,""completed"":0}"), true, ctx)
    check("movie details with resume", md.resumeAt = 900 and md.inList and md.hasStream and md.starring = "Al Pacino" and md.playLabel = "Play")
    check("movie details: finished or barely started does not resume", MovieDetails(mrec, ParseJson("{""progress_seconds"":900,""duration_seconds"":6000,""completed"":1}"), false, ctx).resumeAt = 0 and MovieDetails(mrec, ParseJson("{""progress_seconds"":12,""duration_seconds"":6000,""completed"":0}"), false, ctx).resumeAt = 0 and MovieDetails(mrec, invalid, false, ctx).resumeAt = 0)

    srec = ParseJson("{""id"":9,""title"":""Black Sails"",""backdrop_url"":""/b9.webp"",""is_free"":true,""seasons"":[" + "{""season_number"":1,""name"":"""",""episodes"":[{""id"":70,""episode_number"":1,""title"":""I."",""stream_url"":""/e/70.m3u8"",""still_url"":""/s70.webp""},{""id"":71,""episode_number"":2,""title"":""II."",""stream_url"":"""" }]}," + "{""season_number"":2,""name"":""Season Two"",""episodes"":[{""id"":77,""episode_number"":4,""title"":""XII."",""stream_url"":""/e/77.m3u8"",""still_url"":null}]}," + "{""season_number"":3,""episodes"":[]}]}")
    sd = SeriesDetails(srec, ParseJson("{""70"":{""progress_seconds"":3000,""duration_seconds"":3000,""completed"":1},""77"":{""progress_seconds"":600,""duration_seconds"":3000,""completed"":0}}"), 77, false, ctx)
    check("series details: only playable episodes and non-empty seasons", sd.seasons.Count() = 2 and sd.seasons[0].title = "Season 1" and sd.seasons[0].episodes.Count() = 1 and sd.seasons[1].title = "Season Two")
    check("series details: progress and images", sd.seasons[0].episodes[0].progress = 1000 and sd.seasons[1].episodes[0].progress = 200 and sd.seasons[1].episodes[0].resumeAt = 600 and sd.seasons[1].episodes[0].image = "https://tv.example/b9.webp" and sd.seasons[0].episodes[0].title = "1. I.")
    check("series details: resumes where the viewer stopped", sd.playEpisodeId = 77 and sd.playLabel = "Resume S2 E4" and sd.resumeAt = 600 and sd.hasStream)
    sd0 = SeriesDetails(srec, invalid, 0, false, ctx)
    check("series details: fresh show starts at the first episode", sd0.playEpisodeId = 70 and sd0.playLabel = "Play S1 E1" and sd0.resumeAt = 0)
    check("nav adds My List and Search when missing", def.Count() = 7 and def[4].pageType = "watchlist" and def[5].pageType = "search" and def[6].pageType = "settings")

    ' ---- intro / credits markers
    pm = PlaybackMarkers(ParseJson("[{""marker_type"":""intro_start"",""position_seconds"":""12.00""},{""marker_type"":""intro_end"",""position_seconds"":95.5},{""marker_type"":""credits_start"",""position_seconds"":2500},{""marker_type"":""ad_cue"",""position_seconds"":600}]"))
    check("markers read", pm.introStart = 12 and pm.introEnd = 95 and pm.creditsStart = 2500)
    pm2 = PlaybackMarkers(ParseJson("[{""marker_type"":""intro_start"",""position_seconds"":0},{""marker_type"":""intro_end"",""position_seconds"":60}]"))
    check("intro may start at zero", pm2.introStart = 0 and pm2.introEnd = 60 and pm2.creditsStart = -1)
    pm3 = PlaybackMarkers(ParseJson("[{""marker_type"":""intro_end"",""position_seconds"":60}]"))
    check("half an intro is no intro", pm3.introStart = -1 and pm3.introEnd = -1 and PlaybackMarkers(invalid).creditsStart = -1)

    ' ---- cast, people, programme information
    castJ = ParseJson("[{""name"":""Al Pacino"",""character_name"":""Vincent Hanna"",""role"":""actor"",""profile_image"":""/uploads/cast/1.webp"",""profile_url"":""https://img/1.jpg"",""tmdb_person_id"":1158},{""name"":""Michael Mann"",""role"":""director"",""profile_url"":""https://img/2.jpg"",""tmdb_person_id"":""638""},{""name"":""Extra""},{""name"":""""}]")
    ci = CastItems(castJ, ctx)
    check("cast cards", ci.Count() = 3 and ci[0].type = "person" and ci[0].id = 1158 and ci[0].subtitle = "as Vincent Hanna" and ci[0].image = "https://tv.example/uploads/cast/1.webp" and ci[1].subtitle = "Director" and ci[1].image = "https://img/2.jpg" and ci[1].id = 638 and ci[2].id = 0)
    check("movie details list the cast", md.rows.Count() = 1 and md.rows[0].title = "Cast" and md.rows[0].style = "person")
    check("series details: seasons then cast rows; episodes typed", sd.rows.Count() = 2 and sd.rows[0].style = "backdrop" and sd.rows[0].items[0].type = "episode" and sd0.rows.Count() = 2)

    pj = ParseJson("{""name"":""Al Pacino"",""profile_url"":""https://img/1.jpg"",""tmdb_person_id"":1158,""movies"":[{""id"":3,""title"":""Heat"",""poster_url"":""/p.webp"",""year"":1995,""character_name"":""Vincent Hanna""},{""id"":3,""title"":""Heat"",""poster_url"":""/p.webp""}],""series"":[],""epg"":[{""title"":""Scarface"",""start_time"":""2026-11-30 20:00:00"",""channel_id"":12,""channel_name"":""BET"",""channel_logo"":""/l.webp"",""poster"":null}]}")
    pd = PersonDetails(pj, ctx)
    check("person page: titles de-duplicated, role shown", pd.type = "person" and pd.title = "Al Pacino" and pd.poster = "https://img/1.jpg" and pd.rows[0].title = "Movies" and pd.rows[0].items.Count() = 1 and pd.rows[0].items[0].subtitle = "as Vincent Hanna" and pd.meta = "1 movie")
    check("person page: coming up on TV tunes the channel", pd.rows.Count() = 2 and pd.rows[1].title = "Coming up on TV" and pd.rows[1].items[0].type = "channel" and pd.rows[1].items[0].id = 12 and pd.rows[1].items[0].image = "https://tv.example/l.webp" and Right(pd.rows[1].items[0].subtitle, 3) = "BET")
    check("person page: unknown person", PersonDetails(ParseJson("{}"), ctx) = invalid)

    prog = { title: "Scarface", desc: "From the guide.", start: t0, dur: 7200, channelId: 12, channelTitle: "BET", locked: false }
    pi = ProgrammeDetails(ParseJson("{""match"":{""title"":""Scarface"",""overview"":""A Cuban refugee rises."",""year"":""1983"",""vote_average"":8.2,""genres"":[""Crime"","" Drama""],""directors"":[""Brian De Palma""],""poster"":""/uploads/epg/p.webp"",""backdrop"":""https://img/b.jpg"",""cast"":[{""name"":""Al Pacino"",""character_name"":""Tony Montana"",""profile_image"":""/c.webp"",""tmdb_person_id"":1158}]},""media_type"":""movie""}"), prog, ctx)
    check("programme info: enriched", pi.enriched and pi.type = "programme" and pi.id = 12 and pi.synopsis = "A Cuban refugee rises." and pi.poster = "https://tv.example/uploads/epg/p.webp" and pi.director = "Brian De Palma" and pi.playLabel = "Watch BET" and pi.rows[0].items[0].id = 1158)
    check("programme info: meta line", Instr(1, pi.meta, "BET  ·  1983  ·  Crime, Drama  ·  Rated 8.2") > 0)
    pn = ProgrammeDetails(invalid, prog, ctx)
    check("programme info: none cached keeps the guide's own details", not pn.enriched and pn.title = "Scarface" and pn.synopsis = "From the guide." and pn.rows.Count() = 0 and pn.poster = "")

    ' ---- timeshift: replaying what has aired
    check("guide: programmes keep their true times through clipping", p1[0].realStart = t0 - 3600 and p1[0].realEnd = t0 + 1800 and g[0].shift = 0)
    gts = BuildGuide(ParseJson("[{""id"":1,""name"":""One"",""is_free"":true,""timeshift_hours"":24}]"), gep, ctx, t0, t0 + 4 * 3600)
    check("guide: a channel's timeshift hours", gts[0].shift = 24)
    ti = IsoToSeconds("2026-11-30T14:00:00Z")     ' whole numbers, as the app has them
    nowT = ti + 2 * 3600
    aired = { shift: 24, realStart: ti - 3600, realEnd: ti + 1800, filler: false }
    ra = ReplayOf(aired, nowT)
    check("replay: a finished programme is catch-up", ra <> invalid and ra.start = ti - 3600 and ra.finish = ti + 1800 and ra.label = "Watch from the start")
    ro = ReplayOf({ shift: 24, realStart: nowT - 600, realEnd: nowT + 1200 }, nowT)
    check("replay: a programme on air is start-over", ro <> invalid and ro.finish = 0 and ro.label = "Restart")
    check("replay: not yet started, too old, no timeshift, filler", ReplayOf({ shift: 24, realStart: nowT + 60, realEnd: nowT + 600 }, nowT) = invalid and ReplayOf({ shift: 2, realStart: nowT - 3 * 3600, realEnd: nowT - 2 * 3600 }, nowT) = invalid and ReplayOf({ shift: 0, realStart: nowT - 600, realEnd: nowT + 600 }, nowT) = invalid and ReplayOf({ shift: 24, realStart: nowT - 600, realEnd: nowT + 600, filler: true }, nowT) = invalid)
    ctxNow = { base: base, ent: ent, adult: true, now: nowT }
    pr = ProgrammeDetails(invalid, { title: "News", desc: "", start: ti, dur: 1800, channelId: 12, channelTitle: "BET", locked: false, shift: 24, realStart: ti - 3600, realEnd: ti + 1800 }, ctxNow)
    check("programme page: an aired programme offers replay and live", pr.replay <> invalid and pr.replay.finish = ti + 1800 and pr.playLabel = "Watch BET live" and Instr(1, pr.meta, ClockLabel(ti - 3600)) = 1)
    pl = ProgrammeDetails(invalid, { title: "News", desc: "", start: ti, dur: 1800, channelId: 12, channelTitle: "BET", locked: true, shift: 24, realStart: ti - 3600, realEnd: ti + 1800 }, ctxNow)
    check("programme page: locked channel offers no replay; no clock no replay", pl.replay = invalid and pn.replay = invalid)

    ' ---- the remaining layout sections
    lay2 = ParseJson("{""sections"":[" + "{""section_type"":""continue_watching"",""title"":"""",""settings"":{}}," + "{""section_type"":""banner"",""title"":""Promo"",""settings"":{""image_url"":""/uploads/layout/b.webp"",""link_url"":""/watch/movie/12"",""link_type"":""url""}}," + "{""section_type"":""banner"",""title"":""x"",""settings"":{""image_url"":""""}}," + "{""section_type"":""category_grid"",""title"":""Browse"",""settings"":{}}," + "{""section_type"":""trending_now"",""title"":"""",""settings"":{""card_style"":""backdrop"",""max_items"":2}}," + "{""section_type"":""text_divider"",""title"":""More""}]}")
    r2 = RowsFromLayout(lay2, ctx)
    check("layout: per-viewer sections left as markers in place", r2.Count() = 4 and r2[0].pending = "continue" and r2[2].pending = "categories" and r2[2].title = "Browse" and r2[3].pending = "trending" and r2[3].style = "backdrop" and r2[3].limit = 2)
    check("layout: banner opens the title its link points at", r2[1].style = "banner" and r2[1].items[0].type = "movie" and r2[1].items[0].id = 12 and r2[1].items[0].image = "https://tv.example/uploads/layout/b.webp")
    check("banner: web link has nothing to open", BannerItem({ image_url: "/b.webp", link_url: "https://example.com/offer", link_type: "url" }, ctx).type = "custom")
    check("banner: typed link with an id", BannerItem({ image_url: "/b.webp", link_url: "7", link_type: "series" }, ctx).type = "series" and BannerItem({ image_url: "/b.webp", link_url: "7", link_type: "series" }, ctx).id = 7)
    cats = CategoryItems(ParseJson("[{""id"":1,""name"":""Action"",""type"":""vod""},{""id"":2,""name"":""News"",""type"":""live""},{""id"":3,""name"":""Drama"",""type"":""series""}]"))
    check("category tiles: movie and show categories only", cats.Count() = 2 and cats[0].type = "category" and cats[0].title = "Action" and cats[1].id = 3)
    recs = ParseJson("[{""set_type"":""trending"",""title"":""Trending Now"",""items"":[{""id"":3,""content_type"":""movie"",""title"":""Heat"",""poster_url"":""/p.webp"",""backdrop_url"":""/b.webp"",""match_percent"":92,""is_free"":true},{""id"":5,""content_type"":""movie"",""title"":""B"",""is_free"":true},{""id"":6,""content_type"":""movie"",""title"":""C"",""is_free"":true}]},{""set_type"":""for_you"",""title"":"""",""items"":[{""id"":9,""content_type"":""series"",""title"":""Black Sails"",""is_free"":true}]}]")
    rr = RecommendationRows(recs, "trending", "backdrop", 2, ctx)
    check("recommendations: one kind, capped, match badge, wide image", rr.Count() = 1 and rr[0].title = "Trending Now" and rr[0].items.Count() = 2 and Left(rr[0].items[0].subtitle, 9) = "92% match" and rr[0].items[0].image = "https://tv.example/b.webp")
    check("recommendations: default title, other kinds absent", RecommendationRows(recs, "for_you", "poster", 15, ctx)[0].title = "Recommended" and RecommendationRows(recs, "hidden_gems", "poster", 15, ctx).Count() = 0)

    ' ---- adverts and subtitles
    adl = NormalizeAds(ParseJson("[{""id"":5,""campaign_id"":2,""placement_id"":9,""type"":""pre_roll"",""video_url"":""/uploads/ad/5/v.mp4"",""video_duration"":""30"",""skip_after"":5}," + "{""id"":6,""campaign_id"":2,""type"":""pre_roll"",""video_url"":null,""vast_tag_url"":""https://x/vast""}," + "{""id"":7,""campaign_id"":3,""type"":""banner"",""image_url"":""/uploads/ad/7/b.webp"",""banner_position"":""overlay_top""}," + "{""id"":8,""campaign_id"":3,""type"":""text_scroller"",""scroll_text"":""Hello Barbados"",""scroll_speed"":""fast"",""text_color"":""#FFFF00"",""bg_color"":""#000000"",""bg_opacity"":""0.50""}," + "{""id"":0,""campaign_id"":3,""type"":""banner"",""image_url"":""/x.webp""}]"), base)
    check("ads: usable ones only, in one shape", adl.Count() = 3 and adl[0].kind = "pre_roll" and adl[0].videoUrl = "https://tv.example/uploads/ad/5/v.mp4" and adl[0].skipAfter = 5 and adl[0].duration = 30 and adl[0].placementId = 9)
    check("ads: banner and scroller fields", adl[1].kind = "banner" and adl[1].position = "overlay_top" and adl[2].text = "Hello Barbados" and adl[2].speed = "fast" and adl[2].bgAlpha = "7F")
    check("ads: default opacity", NormalizeAds(ParseJson("[{""id"":8,""campaign_id"":3,""type"":""text_scroller"",""scroll_text"":""x""}]"), base)[0].bgAlpha = "CC")
    check("mid-roll positions", MidrollPositions(ParseJson("[{""position"":0,""type"":""pre_roll""},{""position"":600.5,""type"":""mid_roll""},{""position"":""1800"",""type"":""mid_roll""}]")).Count() = 2 and MidrollPositions(ParseJson("[{""position"":600.5,""type"":""mid_roll""}]"))[0] = 600 and MidrollPositions(invalid).Count() = 0)
    st2 = SubtitleTracks(ParseJson("[{""language_code"":""en"",""language_name"":""English"",""file_path"":""/uploads/subs/1.vtt""},{""language_code"":""es"",""language_name"":"""",""file_path"":""https://x/2.vtt""},{""language_code"":""fr"",""file_path"":""""}]"), base)
    check("subtitle tracks", st2.Count() = 2 and st2[0].TrackName = "https://tv.example/uploads/subs/1.vtt" and st2[0].Description = "English" and st2[1].Description = "ES")

    check("string lists: only real, non-empty strings", StringList(["a", "", 5, "b"]).Count() = 2 and StringList(invalid).Count() = 0 and StringList("x").Count() = 0)

    ' ---- stepping back from live TV
    t0 = IsoToSeconds("2026-12-01T12:00:00Z")
    check("behind live: position in a recording begun 10 minutes ago", BehindLivePosition(t0, t0 - 600, 10) = 578)
    check("behind live: never before the recording starts", BehindLivePosition(t0, t0 - 15, 10) = 1)
    check("step-back window: two hours at most, less on short channels", ShiftWindowStart(t0, 24) = t0 - 7200 + 120 and ShiftWindowStart(t0, 1) = t0 - 3600 + 120)

    print ""
    print m.pass.ToStr() + " passed, " + m.fail.ToStr() + " failed"
end sub
