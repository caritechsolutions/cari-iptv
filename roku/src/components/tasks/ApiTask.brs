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
        if res.node <> invalid then
            m.top.node = res.node
            res.Delete("node")
        end if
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
