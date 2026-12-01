' HTTP + API access. Blocking: call only from a Task thread.

' Returns { status: integer (0 or negative = network failure), body: string, reason: string }
function HttpSend(method as string, url as string, body = "" as string, headers = {} as object, timeoutMs = 20000 as integer) as object
    xfer = CreateObject("roUrlTransfer")
    port = CreateObject("roMessagePort")
    xfer.SetMessagePort(port)
    xfer.SetUrl(url)
    if LCase(Left(url, 6)) = "https:" then
        xfer.SetCertificatesFile("common:/certs/ca-bundle.crt")
        xfer.InitClientCertificates()
    end if
    xfer.EnableEncodings(true)
    xfer.RetainBodyOnError(true)
    xfer.AddHeader("Accept", "application/json")
    for each k in headers
        xfer.AddHeader(k, headers[k])
    end for

    started = false
    if method = "POST" then
        if not headers.DoesExist("Content-Type") then xfer.AddHeader("Content-Type", "application/json")
        started = xfer.AsyncPostFromString(body)
    else
        started = xfer.AsyncGetToString()
    end if
    if not started then return { status: 0, body: "", reason: "could not start request" }

    msg = wait(timeoutMs, port)
    if type(msg) = "roUrlEvent" then
        return { status: msg.GetResponseCode(), body: msg.GetString(), reason: msg.GetFailureReason() }
    end if
    xfer.AsyncCancel()
    return { status: 0, body: "", reason: "timed out" }
end function

' One API call. req = { method, path, body (assocarray, optional), auth (boolean), saveSession (boolean) }
' Returns { ok, status, data, meta, code, message }
function ApiCall(req as object, cfg as object) as object
    method = "GET"
    if req.method <> invalid then method = UCase(req.method)
    body = ""
    if req.body <> invalid then body = FormatJson(req.body)
    needAuth = (req.auth = invalid or req.auth = true)

    headers = {}
    if needAuth then
        token = ValidAccessToken(cfg)
        if token = "" then return NoTokenResult()
        headers["Authorization"] = "Bearer " + token
    end if

    res = HttpSend(method, cfg.apiBase + "/api/v1" + req.path, body, headers)
    if res.status = 401 and needAuth then
        ' Access token rejected: refresh once and retry
        token = RefreshAccessToken(cfg)
        if token = "" then return NoTokenResult()
        headers["Authorization"] = "Bearer " + token
        res = HttpSend(method, cfg.apiBase + "/api/v1" + req.path, body, headers)
    end if

    out = ParseApiResponse(res)
    if out.ok and req.saveSession = true and IsAA(out.data) then SaveSession(out.data)
    return out
end function

' No usable access token: signed out, or (session still stored) the server could not be reached
function NoTokenResult() as object
    if HasSession() then return { ok: false, status: 0, code: "NETWORK", message: "Cannot reach the server. Check the network connection." }
    return { ok: false, status: 401, code: "UNAUTHORIZED", message: "Signed out" }
end function

function ParseApiResponse(res as object) as object
    out = { ok: false, status: res.status, data: invalid, meta: invalid, code: "", message: "" }
    if res.status <= 0 then
        out.code = "NETWORK"
        out.message = "Cannot reach the server (" + Str2(res.reason) + ")"
        return out
    end if
    json = invalid
    if res.body <> "" then json = ParseJson(res.body)
    if IsAA(json) then
        out.data = json.data
        out.meta = json.meta
        if IsAA(json.error) then
            out.code = Str2(json.error.code)
            out.message = Str2(json.error.message)
        end if
    end if
    out.ok = (res.status >= 200 and res.status < 300 and out.code = "")
    if not out.ok and out.message = "" then out.message = "Server error (" + res.status.ToStr() + ")"
    if not out.ok and out.code = "" then out.code = "HTTP_" + res.status.ToStr()
    return out
end function

' The stored access token, refreshed first if it is within a minute of expiring
function ValidAccessToken(cfg as object) as string
    token = RegRead("access_token")
    expires = Val(RegRead("expires_at"), 10)
    now = CreateObject("roDateTime").AsSeconds()
    if token <> "" and expires - now > 60 then return token
    return RefreshAccessToken(cfg)
end function

function RefreshAccessToken(cfg as object) as string
    refresh = RegRead("refresh_token")
    if refresh = "" then return ""
    res = HttpSend("POST", cfg.apiBase + "/api/v1/auth/refresh", FormatJson({ refresh_token: refresh }))
    out = ParseApiResponse(res)
    if out.ok and IsAA(out.data) and Str2(out.data.access_token) <> "" then
        SaveSession(out.data)
        return Str2(out.data.access_token)
    end if
    ' Only a definite rejection signs the device out; a network blip must not
    if res.status = 401 or res.status = 403 then RegClearSession()
    return ""
end function

' fields (assocarray) -> "a=1&b=two" for a form post
function FormEncode(fields as object) as string
    xfer = CreateObject("roUrlTransfer")
    parts = []
    for each k in fields
        v = Str2(fields[k])
        if v <> "" then parts.Push(xfer.Escape(k) + "=" + xfer.Escape(v))
    end for
    return parts.Join("&")
end function
