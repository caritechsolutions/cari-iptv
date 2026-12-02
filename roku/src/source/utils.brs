' Shared helpers. Loaded by main.brs and by every component (script uri="pkg:/source/utils.brs").
' Nothing here touches the scene graph, so it is safe on both render and task threads.

' ---------- brand / app configuration (values written into the manifest by tool/build.py) ----------
function AppConfig() as object
    info = CreateObject("roAppInfo")
    cfg = {
        appName: info.GetValue("title")
        version: info.GetVersion()
        apiBase: info.GetValue("api_base_url")
        platform: info.GetValue("platform_tag")
        primary: info.GetValue("primary_color")
        accent: info.GetValue("accent_color")
        background: info.GetValue("background_color")
        surface: info.GetValue("surface_color")
    }
    if cfg.platform = "" then cfg.platform = "tv"
    if cfg.primary = "" then cfg.primary = "#6366F1"
    if cfg.accent = "" then cfg.accent = "#22C55E"
    if cfg.background = "" then cfg.background = "#0F172A"
    if cfg.surface = "" then cfg.surface = "#1E293B"
    return cfg
end function

' "#RRGGBB" -> "0xRRGGBBFF" (scene graph colour string); alpha is two hex digits
function HexColor(value as string, alpha = "FF" as string) as string
    h = value
    if Left(h, 1) = "#" then h = Mid(h, 2)
    if Len(h) <> 6 then h = "FFFFFF"
    return "0x" + UCase(h) + alpha
end function

' Host shown to the viewer: "https://player.example.com" -> "player.example.com"
function DisplayHost(url as string) as string
    h = url
    p = Instr(1, h, "://")
    if p > 0 then h = Mid(h, p + 3)
    p = Instr(1, h, "/")
    if p > 0 then h = Left(h, p - 1)
    return h
end function

' ---------- loose JSON value handling (ids and flags may arrive as numbers, strings or booleans) ----------
function IsStr(v as dynamic) as boolean
    return v <> invalid and GetInterface(v, "ifString") <> invalid
end function

function Str2(v as dynamic) as string
    if v = invalid then return ""
    if IsStr(v) then return v
    t = type(v)
    if t = "roBoolean" or t = "Boolean" then
        if v then return "true"
        return "false"
    end if
    if GetInterface(v, "ifInt") <> invalid or GetInterface(v, "ifLongInt") <> invalid then return v.ToStr()
    if GetInterface(v, "ifFloat") <> invalid or GetInterface(v, "ifDouble") <> invalid then
        if v = Int(v) then return Int(v).ToStr()
        return Str(v).Trim()
    end if
    return ""
end function

function Int2(v as dynamic) as integer
    if v = invalid then return 0
    if IsStr(v) then return Val(v, 10)
    if GetInterface(v, "ifInt") <> invalid then return v
    if GetInterface(v, "ifFloat") <> invalid or GetInterface(v, "ifDouble") <> invalid or GetInterface(v, "ifLongInt") <> invalid then return Int(v)
    t = type(v)
    if t = "roBoolean" or t = "Boolean" then
        if v then return 1
    end if
    return 0
end function

function Truthy(v as dynamic) as boolean
    if v = invalid then return false
    t = type(v)
    if t = "roBoolean" or t = "Boolean" then return v
    if IsStr(v) then return (v = "1" or LCase(v) = "true")
    return Int2(v) <> 0
end function

function IsArr(v as dynamic) as boolean
    return v <> invalid and GetInterface(v, "ifArray") <> invalid
end function

function IsAA(v as dynamic) as boolean
    return v <> invalid and GetInterface(v, "ifAssociativeArray") <> invalid
end function

' Relative media paths ("/uploads/...") are served by the API host
function AbsUrl(url as dynamic, base as string) as string
    u = Str2(url)
    if u = "" then return ""
    if Left(u, 2) = "//" then return "https:" + u
    if Left(u, 1) = "/" then return base + u
    return u
end function

function StreamFormat(url as string) as string
    u = LCase(url)
    q = Instr(1, u, "?")
    if q > 0 then u = Left(u, q - 1)
    if Right(u, 5) = ".m3u8" then return "hls"
    if Right(u, 4) = ".mpd" then return "dash"
    if Right(u, 4) = ".mp4" or Right(u, 4) = ".m4v" or Right(u, 4) = ".mov" then return "mp4"
    if Right(u, 3) = ".ts" then return "ts"
    return "hls"
end function

' ---------- registry (persistent storage on the device) ----------
function RegRead(key as string) as string
    sec = CreateObject("roRegistrySection", "auth")
    if sec.Exists(key) then return sec.Read(key)
    return ""
end function

sub RegWrite(key as string, value as string)
    sec = CreateObject("roRegistrySection", "auth")
    sec.Write(key, value)
    sec.Flush()
end sub

sub RegClearSession()
    sec = CreateObject("roRegistrySection", "auth")
    for each k in ["access_token", "refresh_token", "expires_at", "user"]
        sec.Delete(k)
    end for
    sec.Flush()
end sub

function HasSession() as boolean
    return RegRead("refresh_token") <> ""
end function

sub SaveSession(data as object)
    RegWrite("access_token", Str2(data.access_token))
    if Str2(data.refresh_token) <> "" then RegWrite("refresh_token", Str2(data.refresh_token))
    expires = CreateObject("roDateTime").AsSeconds() + Int2(data.expires_in)
    RegWrite("expires_at", expires.ToStr())
    if IsAA(data.user) then RegWrite("user", FormatJson(data.user))
end sub

function SessionUser() as object
    raw = RegRead("user")
    if raw = "" then return {}
    u = ParseJson(raw)
    if IsAA(u) then return u
    return {}
end function

' ---------- time ----------
' "2026-11-30T14:00:00Z" or "2026-11-30 14:00:00" (both UTC) -> seconds since 1970, 0 if unreadable
function IsoToSeconds(value as dynamic) as integer
    s = Str2(value)
    if Len(s) < 19 then return 0
    s = Left(s, 10) + "T" + Mid(s, 12, 8) + "Z"
    dt = CreateObject("roDateTime")
    dt.FromISO8601String(s)
    return dt.AsSeconds()
end function

' Seconds since 1970 -> "8:05 PM" in the TV's own time zone
function ClockLabel(seconds as integer) as string
    dt = CreateObject("roDateTime")
    dt.FromSeconds(seconds)
    dt.ToLocalTime()
    h = dt.GetHours()
    mins = dt.GetMinutes()
    suffix = "AM"
    if h >= 12 then suffix = "PM"
    h = h mod 12
    if h = 0 then h = 12
    mm = mins.ToStr()
    if mins < 10 then mm = "0" + mm
    return h.ToStr() + ":" + mm + " " + suffix
end function

' 75 -> "1:15", 3725 -> "1:02:05"
function ClockTime(seconds as integer) as string
    if seconds < 0 then seconds = 0
    h = seconds \ 3600
    mins = (seconds mod 3600) \ 60
    secs = seconds mod 60
    ss = secs.ToStr()
    if secs < 10 then ss = "0" + ss
    if h > 0 then
        mm = mins.ToStr()
        if mins < 10 then mm = "0" + mm
        return h.ToStr() + ":" + mm + ":" + ss
    end if
    return mins.ToStr() + ":" + ss
end function

' The earliest moment a step back from live asks for when the guide has no programme:
' two hours, or all the channel keeps when that is less.
function ShiftWindowStart(nowS as integer, hours as integer) as integer
    span = hours * 3600
    if span > 7200 then span = 7200
    return nowS - span + 120
end function

' A list of the non-empty strings in `v` (anything else gives an empty list).
function StringList(v as dynamic) as object
    out = []
    if type(v) <> "roArray" then return out
    for each x in v
        if (type(x) = "roString" or type(x) = "String") and x <> "" then out.Push(x)
    end for
    return out
end function
