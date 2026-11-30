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
    check("layout: drawable sections only, empty ones dropped", rows.Count() = 4)
    check("hero row uses backdrops", rows[0].style = "hero" and rows[0].title = "Featured" and rows[0].items[0].image = "https://img/heat-b.jpg" and rows[0].items.Count() = 2)
    check("content_row poster", rows[1].style = "poster" and rows[1].title = "New Movies" and rows[1].items[0].image = "https://tv.example/uploads/vod/3/p.webp")
    check("content_row backdrop style", rows[2].style = "backdrop")
    check("channel_row", rows[3].style = "channel" and rows[3].items.Count() = 2 and rows[3].items[1].title = "NCN")
    check("no layout -> no rows", RowsFromLayout(invalid, ctx).Count() = 0)

    ' ---- channels by category
    chans = ParseJson("[{""id"":1,""name"":""A"",""category_name"":""News""},{""id"":2,""name"":""B"",""category_name"":""Sports""},{""id"":3,""name"":""C"",""category_name"":""news""},{""id"":4,""name"":""D""}]")
    crows = ChannelRowsByCategory(chans, ctx)
    check("channels grouped by category", crows.Count() = 3 and crows[0].title = "News" and crows[0].items.Count() = 2 and crows[2].title = "Channels")

    ' ---- navigation
    nav = NavEntries(ParseJson("{""navigation"":{""items"":[{""label"":""Home"",""target"":""page"",""page_type"":""home"",""layout_id"":""12""},{""label"":""Films"",""target"":""page"",""page_type"":""movies"",""layout_id"":null},{""label"":""Site"",""target"":""url"",""url"":""https://x""},{""label"":""Player"",""target"":""page"",""page_type"":""player""}]}}"))
    check("nav from admin + settings appended", nav.Count() = 3 and nav[0].layoutId = 12 and nav[1].label = "Films" and nav[1].layoutId = 0 and nav[2].pageType = "settings")
    def = NavEntries(ParseJson("{""navigation"":null}"))
    check("built-in nav when none configured", def.Count() = 5 and def[1].pageType = "live_tv" and def[4].pageType = "settings")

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
    check("now/next lines", Left(nn.now, 12) = "News  (until" and Right(nn.nxt, 5) = "Sport")
    check("now/next empty", NowNext(ParseJson("{""now_playing"":null}")).now = "")

    ' ---- channel surfing
    zc = ParseJson("[{""id"":1,""name"":""A"",""stream_url"":""u1"",""is_free"":true},{""id"":2,""name"":""B"",""stream_url"":""u2"",""is_free"":false,""is_restricted"":true},{""id"":3,""name"":""C"",""stream_url"":"""",""is_free"":true},{""id"":4,""name"":""D"",""stream_url"":""u4"",""is_free"":true}]")
    check("zap up skips locked and streamless", Int2(ZapTarget(zc, 1, 1, { base: base, ent: subB, adult: false }).id) = 4)
    check("zap wraps", Int2(ZapTarget(zc, 4, 1, { base: base, ent: subB, adult: false }).id) = 1 and Int2(ZapTarget(zc, 1, -1, { base: base, ent: subB, adult: false }).id) = 4)
    check("zap with nothing else", ZapTarget(ParseJson("[{""id"":1,""name"":""A"",""stream_url"":""""}]"), 1, 1, ctx) = invalid)

    print ""
    print m.pass.ToStr() + " passed, " + m.fail.ToStr() + " failed"
end sub
