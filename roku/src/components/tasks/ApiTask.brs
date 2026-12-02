sub init()
    m.top.functionName = "execute"
end sub

sub execute()
    req = m.top.request
    cfg = AppConfig()
    op = "call"
    if req.op <> invalid then op = req.op

    if op = "bootstrap" then
        res = LoadBootstrap(cfg)
    else if op = "page" then
        res = LoadPage(req, cfg)
    else if op = "playback" then
        res = LoadPlayback(req, cfg)
    else if op = "guide" then
        res = LoadGuide(req, cfg)
    else if op = "details" then
        res = LoadDetails(req, cfg)
    else if op = "search" then
        res = LoadSearch(req, cfg)
    else if op = "ads" then
        res = LoadAds(req, cfg)
    else if op = "adTrack" then
        res = TrackAd(req, cfg)
    else if op = "adBreaks" then
        res = LoadAdBreaks(req, cfg)
    else if op = "adSettings" then
        res = LoadAdSettings(cfg)
    else if op = "person" then
        res = LoadPerson(req, cfg)
    else if op = "programme" then
        res = LoadProgramme(req, cfg)
    else if op = "timeshift" then
        res = LoadTimeshift(req, cfg)
    else if op = "progress" then
        res = ApiCall({ method: "POST", path: "/auth/watch-progress", body: { content_type: req.type, content_id: req.id, progress: req.position, duration: req.duration } }, cfg)
    else if op = "watchlist" then
        res = ApiCall({ method: "POST", path: "/auth/watchlist/toggle", body: { content_type: req.type, content_id: req.id } }, cfg)
    else if op = "logout" then
        refresh = RegRead("refresh_token")
        if refresh <> "" then HttpSend("POST", cfg.apiBase + "/api/v1/auth/logout", FormatJson({ refresh_token: refresh }), {}, 8000)
        RegClearSession()
        res = { ok: true, status: 200, data: invalid, code: "", message: "" }
    else
        res = ApiCall(req, cfg)
    end if

    if res.code = "UNAUTHORIZED" then RegClearSession()
    res.tag = req.tag
    m.top.response = res
end sub
