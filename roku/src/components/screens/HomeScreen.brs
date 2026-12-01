sub init()
    m.cfg = AppConfig()
    m.backdrop = m.top.findNode("backdrop")
    m.nav = m.top.findNode("nav")
    m.details = m.top.findNode("details")
    m.title = m.top.findNode("title")
    m.meta = m.top.findNode("meta")
    m.synopsis = m.top.findNode("synopsis")
    m.rows = m.top.findNode("rows")
    m.guide = m.top.findNode("guide")
    m.search = m.top.findNode("search")
    m.restore = invalid
    m.note = m.top.findNode("note")
    m.settings = m.top.findNode("settings")
    m.setList = m.top.findNode("setList")
    m.setKeys = m.top.findNode("setKeys")
    m.pinBox = m.top.findNode("pinBox")
    m.setNodes = []      ' { name, plate, label } per choice on the settings page
    m.setCursor = 0
    m.pin = invalid      ' the PIN pad when open: { mode, entered, cursor, after }
    m.user = {}
    m.backdropTimer = m.top.findNode("backdropTimer")

    m.veil = m.top.findNode("veil")
    m.veil.color = HexColor(m.cfg.background, "99")
    m.slideTimer = m.top.findNode("slideTimer")
    m.slideTimer.observeField("fire", "onSlide")

    ' billboard parts
    m.heroBadge = m.top.findNode("heroBadge")
    m.heroBadge.color = HexColor(m.cfg.primary)
    m.heroButtons = m.top.findNode("heroButtons")
    m.heroDots = m.top.findNode("heroDots")
    m.heroKeys = m.top.findNode("heroKeys")
    m.heroButtonGroups = []
    m.heroButtonPlates = []
    m.heroButtonLabels = []
    for each text in ["Play", "More Info"]
        g = m.heroButtons.createChild("Group")
        plate = g.createChild("Rectangle")
        plate.height = 62
        label = g.createChild("Label")
        font = CreateObject("roSGNode", "Font")
        font.uri = "font:BoldSystemFontFile"
        font.size = 28
        label.font = font
        label.text = text
        label.height = 62
        label.vertAlign = "center"
        label.translation = [32, 0]
        m.heroButtonGroups.Push(g)
        m.heroButtonPlates.Push(plate)
        m.heroButtonLabels.Push(label)
    end for
    layoutHeroButtons()
    m.heroDotNodes = []
    for i = 0 to 11
        d = m.heroDots.createChild("Rectangle")
        d.height = 8
        d.width = 14
        d.visible = false
        m.heroDotNodes.Push(d)
    end for
    m.hero = invalid
    m.heroIndex = 0
    m.heroCursor = 0
    m.sub = invalid      ' a category opened from a tile: { id, title }
    m.meta.color = HexColor(m.cfg.primary)

    SetupRowList(m.rows, m.cfg)
    m.rows.numRows = 3
    m.rows.itemSize = [1830, 420]
    m.rows.observeField("rowItemFocused", "onItemFocused")
    m.rows.observeField("rowItemSelected", "onItemSelected")
    m.guide.observeField("selected", "onGuideSelected")
    m.guide.observeField("infoRequest", "onGuideInfo")
    m.search.observeField("selected", "onGuideSelected")
    m.backdropTimer.observeField("fire", "applyBackdrop")

    m.entries = []       ' navigation entries
    m.navNodes = []      ' { label, bar } per entry
    m.page = -1          ' index of the page on screen
    m.cursor = 0         ' highlighted menu entry
    m.area = "nav"       ' where focus is: nav | rows | guide | search | settings
    m.guideStamp = 0     ' when the guide on screen was loaded
    m.cache = {}         ' page index -> { rows, note, stamp }
    m.loadSeq = 0
    m.pageRows = []
    m.pendingBackdrop = ""
end sub

' ---------- setup ----------
sub onSetup()
    s = m.top.setup
    if s = invalid then return
    m.ent = s.ent
    m.entries = s.nav
    m.cache = {}
    m.guideStamp = 0
    m.top.guideVisible = false
    m.page = -1
    m.cursor = 0
    buildNav()
    m.wantRows = true   ' land on the first row once the home page arrives

    email = ""
    if s.user <> invalid then
        if s.user.email <> invalid then email = s.user.email
        if email = "" and s.user.username <> invalid then email = s.user.username
    end if
    m.top.findNode("account").text = "Signed in as " + email
    m.user = {}
    if s.user <> invalid then m.user = s.user
    host = DisplayHost(m.cfg.apiBase)
    m.top.findNode("legal").text = "Privacy: " + host + "/privacy   ·   Terms: " + host + "/terms   ·   Delete your account: " + host + "/delete-account"
    buildSettings()
    di = CreateObject("roDeviceInfo")
    hevc = di.CanDecodeVideo({ Codec: "hevc" })
    hevcText = "no"
    if hevc <> invalid and hevc.Result = true then hevcText = "yes"
    m.top.findNode("about").text = m.cfg.appName + " for Roku, version " + m.cfg.version + "  ·  " + di.GetModelDisplayName() + " (" + di.GetModel() + ")  ·  HEVC video: " + hevcText

    openPage(0)
end sub

sub buildNav()
    m.nav.removeChildrenIndex(m.nav.getChildCount(), 0)
    m.navNodes = []
    x = 0
    for each e in m.entries
        g = m.nav.createChild("Group")
        g.translation = [x, 0]
        label = g.createChild("Label")
        font = CreateObject("roSGNode", "Font")
        font.uri = "font:SystemFontFile"
        font.size = 32
        label.font = font
        label.text = e.label
        w = label.boundingRect().width
        bar = g.createChild("Rectangle")
        bar.translation = [0, 50]
        bar.width = w
        bar.height = 5
        bar.color = HexColor(m.cfg.primary)
        bar.visible = false
        m.navNodes.Push({ label: label, bar: bar })
        x = x + w + 56
    end for
    paintNav()
end sub

sub paintNav()
    for i = 0 to m.navNodes.Count() - 1
        n = m.navNodes[i]
        isCursor = (m.area = "nav" and i = m.cursor)
        if isCursor then
            n.label.color = "0xFFFFFFFF"
        else if i = m.page then
            n.label.color = HexColor(m.cfg.primary)
        else
            n.label.color = "0xFFFFFF80"
        end if
        n.bar.visible = isCursor
    end for
end sub

' ---------- pages ----------
sub openPage(index as integer)
    if index < 0 or index >= m.entries.Count() then return
    m.page = index
    m.cursor = index
    paintNav()
    e = m.entries[index]
    if e.pageType <> "live_tv" then m.top.guideVisible = false

    hideHeroParts()
    m.hero = invalid
    m.sub = invalid
    m.rows.visible = false
    m.guide.visible = false
    m.search.visible = false
    m.details.visible = false
    m.settings.visible = false
    m.note.visible = false
    setBackdrop("")

    if e.pageType = "settings" then
        m.settings.visible = true
        return
    end if

    if e.pageType = "search" then
        m.search.ent = m.ent
        m.search.visible = true
        if m.wantRows = true then focusBody()
        m.wantRows = false
        return
    end if

    if e.pageType = "live_tv" then
        ' the programme guide; reloaded when it is more than ten minutes old
        if m.guideStamp > 0 and NowSeconds() - m.guideStamp < 600 then
            m.guide.visible = true
            m.top.guideVisible = true
            if m.wantRows = true then focusBody()
            m.wantRows = false
            return
        end if
        m.guide.ent = m.ent
        m.note.text = "Loading the guide..."
        m.note.visible = true
        m.loadSeq = m.loadSeq + 1
        RunApi({ op: "guide", tag: m.loadSeq.ToStr() + ":guide", ent: m.ent }, "onGuide")
        return
    end if

    key = index.ToStr()
    cached = m.cache[key]
    if cached <> invalid and NowSeconds() - cached.stamp < 300 then
        showRows(cached.rows, cached.note)
        return
    end if

    m.note.text = "Loading..."
    m.note.visible = true
    m.loadSeq = m.loadSeq + 1
    RunApi({ op: "page", tag: m.loadSeq.ToStr() + ":" + key, pageType: e.pageType, layoutId: e.layoutId, ent: m.ent }, "onPage")
end sub

sub onPage(event as object)
    res = event.getData()
    parts = res.tag.Split(":")
    if parts[0] <> m.loadSeq.ToStr() then return   ' an older request; a newer page is on screen
    if res.code = "UNAUTHORIZED" then
        m.top.authLost = true
        return
    end if
    if not res.ok then
        m.note.text = res.message + "  Press OK to try again."
        m.note.visible = true
        return
    end if
    if parts[1] <> "sub" then m.cache[parts[1]] = { rows: res.data.rows, note: res.data.note, stamp: NowSeconds() }
    showRows(res.data.rows, res.data.note)
end sub

sub onGuide(event as object)
    res = event.getData()
    parts = res.tag.Split(":")
    if parts[0] <> m.loadSeq.ToStr() then return
    if res.code = "UNAUTHORIZED" then
        m.top.authLost = true
        return
    end if
    msg = ""
    if not res.ok then
        msg = res.message
    else if res.data = invalid or res.data.rows = invalid or res.data.rows.Count() = 0 then
        msg = "No channels to show yet."
    end if
    if msg <> "" then
        m.note.text = msg + "  Press OK to try again."
        m.note.visible = true
        return
    end if
    m.note.visible = false
    m.guide.data = res.data
    m.guideStamp = NowSeconds()
    m.guide.visible = true
    m.top.guideVisible = true
    if m.area = "guide" or m.wantRows = true then focusBody()
    m.wantRows = false
end sub

sub onGuideInfo(event as object)
    p = event.getData()
    if p <> invalid then m.top.infoRequest = p
end sub

sub onPlayingChannel()
    m.guide.playingId = m.top.playingChannel
end sub

sub onFocusChannel()
    if m.top.focusChannel > 0 then m.guide.focusChannel = m.top.focusChannel
end sub

sub onGuideSelected(event as object)
    it = event.getData()
    if it <> invalid then m.top.playRequest = it
end sub

sub showRows(rows as object, note as string)
    ' A slideshow that leads the page is drawn as a billboard above the rows, not as a row
    m.hero = invalid
    m.heroIndex = 0
    if rows.Count() > 0 and rows[0].style = "hero" then
        m.hero = rows[0]
        rest = []
        for i = 1 to rows.Count() - 1
            rest.Push(rows[i])
        end for
        rows = rest
    end if
    m.pageRows = rows

    if rows.Count() = 0 and m.hero = invalid then
        m.note.text = note
        m.note.visible = true
        m.rows.visible = false
        m.details.visible = false
        hideHeroParts()
        if m.area = "rows" or m.area = "hero" then focusNav()
        m.restore = invalid
        return
    end if
    m.note.visible = false
    m.details.visible = true

    if rows.Count() > 0 then
        FillRowList(m.rows, rows)
        ' after a refresh, go back to where the viewer was (if that card still exists)
        at = [0, 0]
        if m.restore <> invalid and RowItemAt(rows, m.restore[0], m.restore[1]) <> invalid then at = m.restore
        m.rows.jumpToRowItem = at
        m.rows.visible = true
    else
        m.rows.visible = false
    end if
    wasInRows = (m.area = "rows" and m.restore <> invalid)
    m.restore = invalid

    ' (not while another screen is on top of this one: it has the remote)
    canFocus = m.top.visible and (m.area = "rows" or m.area = "hero" or m.wantRows = true)
    m.wantRows = false
    if m.hero <> invalid and not wasInRows then
        showHero(0)
        if canFocus then focusHero()
    else if rows.Count() > 0 then
        hideHeroParts()
        f = m.rows.rowItemFocused
        if f <> invalid and f.Count() = 2 then showDetails(f[0], f[1]) else showDetails(0, 0)
        if canFocus then focusRows()
    end if
end sub

' Called when something the rows show may have changed (watch progress, My List):
' other pages reload when next opened; the page on screen reloads in place.
function refresh() as boolean
    m.cache = {}
    if m.sub <> invalid then return true    ' a category is open: leave it be
    if m.page < 0 or m.page >= m.entries.Count() then return true
    kind = m.entries[m.page].pageType
    if kind = "settings" or kind = "live_tv" or kind = "search" then return true
    if m.rows.visible then
        f = m.rows.rowItemFocused
        if f <> invalid and f.Count() = 2 then m.restore = [f[0], f[1]]
    end if
    wasRows = (m.area = "rows")
    reloadPage()
    if wasRows then m.wantRows = true
    return true
end function

' Load the current page again without blanking it first
sub reloadPage()
    e = m.entries[m.page]
    m.loadSeq = m.loadSeq + 1
    RunApi({ op: "page", tag: m.loadSeq.ToStr() + ":" + m.page.ToStr(), pageType: e.pageType, layoutId: e.layoutId, ent: m.ent }, "onPage")
end sub

function itemAt(row as integer, col as integer) as dynamic
    return RowItemAt(m.pageRows, row, col)
end function

sub onItemFocused()
    f = m.rows.rowItemFocused
    if f = invalid or f.Count() < 2 then return
    if m.area = "rows" then showDetails(f[0], f[1])
end sub

' ---------- billboard (hero slideshow) ----------
' As on the web: one large picture with the title, description, Play and More Info, and a
' dot per slide. It moves on by itself while the remote is on it or on the menu.

sub showHero(index as integer)
    if m.hero = invalid then return
    n = m.hero.items.Count()
    if n = 0 then return
    if index < 0 then index = n - 1
    if index >= n then index = 0
    m.heroIndex = index
    it = m.hero.items[index]

    kind = "MOVIE"
    if it.type = "series" then kind = "TV SHOW"
    if it.type = "channel" then kind = "LIVE"
    if it.type = "custom" then kind = ""
    if it.locked then
        if kind <> "" then kind = kind + "   ·   "
        kind = kind + "PREMIUM"
    end if
    m.heroBadge.text = kind
    m.heroBadge.visible = true
    m.title.text = it.title
    m.meta.text = it.subtitle
    m.synopsis.maxLines = 2
    m.synopsis.width = 900
    m.title.width = 900
    m.meta.width = 900
    m.synopsis.text = it.synopsis
    m.veil.visible = false
    ' the picture changes at once: this is a slideshow, not a list being scrolled
    m.backdropTimer.control = "stop"
    m.pendingBackdrop = it.backdrop
    if it.backdrop = "" then m.pendingBackdrop = it.image
    applyBackdrop()

    ' buttons
    first = "Play"
    if it.locked then first = "Subscribe"
    if m.heroButtonLabels[0].text <> first then
        m.heroButtonLabels[0].text = first
        layoutHeroButtons()
    end if
    m.heroButtons.visible = true

    ' dots
    for i = 0 to m.heroDotNodes.Count() - 1
        d = m.heroDotNodes[i]
        d.visible = (i < n and n > 1)
        if i = index then
            d.color = "0xFFFFFFFF"
            d.width = 34
        else
            d.color = "0xFFFFFF59"
            d.width = 14
        end if
    end for
    x = 0
    for i = 0 to m.heroDotNodes.Count() - 1
        d = m.heroDotNodes[i]
        d.translation = [x, 0]
        if d.visible then x = x + d.width + 10
    end for
    m.heroDots.visible = (n > 1)

    paintHero()
    armSlideshow()
end sub

sub hideHeroParts()
    m.slideTimer.control = "stop"
    m.heroBadge.visible = false
    m.heroButtons.visible = false
    m.heroDots.visible = false
    m.synopsis.maxLines = 3
    m.synopsis.width = 1150
    m.title.width = 1300
    m.meta.width = 1300
    m.veil.visible = true
end sub

sub layoutHeroButtons()
    x = 0
    for i = 0 to 1
        label = m.heroButtonLabels[i]
        w = label.boundingRect().width + 64
        m.heroButtonPlates[i].width = w
        m.heroButtonGroups[i].translation = [x, 0]
        x = x + w + 18
    end for
    m.heroDots.translation = [90 + x + 22, 423]
end sub

sub paintHero()
    for i = 0 to 1
        if m.area = "hero" and i = m.heroCursor then
            m.heroButtonPlates[i].color = HexColor(m.cfg.primary)
            m.heroButtonLabels[i].color = "0xFFFFFFFF"
        else
            m.heroButtonPlates[i].color = "0xFFFFFF2E"
            m.heroButtonLabels[i].color = "0xFFFFFFD9"
        end if
    end for
end sub

' The slideshow runs while the billboard is what the viewer is looking at
sub armSlideshow()
    m.slideTimer.control = "stop"
    if m.hero = invalid or m.hero.items.Count() < 2 or m.hero.auto <> true then return
    if m.area <> "hero" and m.area <> "nav" then return
    m.slideTimer.duration = m.hero.interval
    m.slideTimer.control = "start"
end sub

sub onSlide()
    if not m.top.visible or m.hero = invalid then return
    if m.area <> "hero" and m.area <> "nav" then return
    showHero(m.heroIndex + 1)
end sub

sub focusHero()
    m.area = "hero"
    m.rows.drawFocusFeedback = false
    m.heroKeys.setFocus(true)
    showHero(m.heroIndex)
    paintNav()
end sub

sub heroAction()
    if m.hero = invalid then return
    it = m.hero.items[m.heroIndex]
    if it.type = "custom" then return
    req = {}
    req.Append(it)
    ' Play starts the film; More Info (and Play on a show) opens its page
    req.direct = (m.heroCursor = 0)
    m.top.playRequest = req
end sub

sub showDetails(row as integer, col as integer)
    it = itemAt(row, col)
    if it = invalid then return
    m.title.text = it.title
    meta = it.subtitle
    if it.locked then
        if meta <> "" then meta = "  ·  " + meta
        meta = "Subscription needed" + meta
    end if
    m.meta.text = meta
    m.synopsis.text = it.synopsis
    setBackdrop(it.backdrop)
end sub

' Backdrops change only after focus rests, so fast scrolling does not hammer the network
sub setBackdrop(url as string)
    m.pendingBackdrop = url
    m.backdropTimer.control = "stop"
    if url = "" then
        applyBackdrop()
    else
        m.backdropTimer.control = "start"
    end if
end sub

sub applyBackdrop()
    url = m.pendingBackdrop
    if url = "" then
        m.backdrop.opacity = 0.0
        return
    end if
    if m.backdrop.uri <> url then m.backdrop.uri = url
    m.backdrop.opacity = 1.0
end sub

sub onItemSelected()
    s = m.rows.rowItemSelected
    if s = invalid or s.Count() < 2 then return
    it = itemAt(s[0], s[1])
    if it = invalid then return
    if it.type = "category" then
        openCategory(it)
    else
        m.top.playRequest = it
    end if
end sub

' A category tile: its movies and shows, shown in place of the page; Back returns
sub openCategory(it as object)
    m.sub = { id: it.id, title: it.title }
    m.slideTimer.control = "stop"
    m.loadSeq = m.loadSeq + 1
    m.area = "rows"
    RunApi({ op: "page", tag: m.loadSeq.ToStr() + ":sub", pageType: "category", categoryId: it.id, categoryTitle: it.title, ent: m.ent }, "onPage")
end sub

' ---------- settings ----------
function adultOn() as boolean
    return m.ent <> invalid and m.ent.adult_enabled = true
end function

function storedPin() as string
    if m.user <> invalid and m.user.parental_pin <> invalid then return m.user.parental_pin.ToStr()
    return ""
end function

sub buildSettings()
    defs = []
    if adultOn() then
        defs.Push({ name: "adult", label: "Adult content:  On" })
        defs.Push({ name: "pin", label: "Change parental PIN" })
    else
        defs.Push({ name: "adult", label: "Adult content:  Off" })
    end if
    defs.Push({ name: "signout", label: "Sign out of this TV" })
    m.setList.removeChildrenIndex(m.setList.getChildCount(), 0)
    m.setNodes = []
    y = 0
    for each d in defs
        plate = m.setList.createChild("Rectangle")
        plate.width = 620
        plate.height = 72
        plate.translation = [0, y]
        label = m.setList.createChild("Label")
        label.width = 580
        label.height = 72
        label.vertAlign = "center"
        label.translation = [24, y]
        label.text = d.label
        m.setNodes.Push({ name: d.name, plate: plate, label: label })
        y = y + 86
    end for
    if m.setCursor >= m.setNodes.Count() then m.setCursor = m.setNodes.Count() - 1
    paintSettings()
end sub

sub paintSettings()
    for i = 0 to m.setNodes.Count() - 1
        n = m.setNodes[i]
        if m.area = "settings" and m.pin = invalid and i = m.setCursor then
            n.plate.color = HexColor(m.cfg.primary)
            n.label.color = "0xFFFFFFFF"
        else
            n.plate.color = "0xFFFFFF1A"
            n.label.color = "0xFFFFFFCC"
        end if
    end for
end sub

sub settingsAction(name as string)
    if name = "signout" then
        onSignOut()
    else if name = "adult" then
        if adultOn() then
            saveProfile({ adult_enabled: false })
        else if storedPin() <> "" then
            openPin("verify", "adult")      ' the PIN is asked for before 18+ titles are shown
        else
            openPin("set", "adult")
        end if
    else if name = "pin" then
        if storedPin() <> "" then
            openPin("verify", "change")
        else
            openPin("set", "")
        end if
    end if
end sub

sub saveProfile(body as object)
    m.profileBody = body
    RunApi({ path: "/auth/update-profile", method: "POST", body: body, tag: "profile" }, "onProfileSaved")
end sub

sub onProfileSaved(event as object)
    res = event.getData()
    body = m.profileBody
    if body = invalid then return
    m.profileBody = invalid
    if not res.ok then
        if res.code = "UNAUTHORIZED" then
            m.top.authLost = true
        else
            m.top.findNode("legal").text = "That could not be saved. Please try again."
        end if
        return
    end if
    if body.adult_enabled <> invalid then
        if m.ent = invalid then m.ent = {}
        m.ent.adult_enabled = body.adult_enabled
        ' every page is fetched again, so 18+ titles appear or disappear
        m.cache = {}
        m.guideStamp = 0
    end if
    if body.parental_pin <> invalid then
        m.user.parental_pin = body.parental_pin
        RegWrite("user", FormatJson(m.user))
    end if
    buildSettings()
end sub

' The PIN pad. mode "verify" checks the saved PIN, "set" stores a new one;
' after: "adult" turns adult content on, "change" goes on to set a new PIN.
sub openPin(mode as string, after as string)
    m.pin = { mode: mode, entered: "", cursor: 0, after: after }
    digits = m.top.findNode("pinDigits")
    if digits.getChildCount() = 0 then
        m.pinNodes = []
        marks = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "Del"]
        x = 0
        for each mark in marks
            w = 62
            if mark = "Del" then w = 110
            plate = digits.createChild("Rectangle")
            plate.width = w
            plate.height = 70
            plate.translation = [x, 0]
            label = digits.createChild("Label")
            label.width = w
            label.height = 70
            label.horizAlign = "center"
            label.vertAlign = "center"
            label.translation = [x, 0]
            label.text = mark
            m.pinNodes.Push({ plate: plate, label: label })
            x = x + w + 8
        end for
    end if
    m.top.findNode("pinNote").text = "Left / Right to choose, OK to enter, Back to cancel"
    m.pinBox.visible = true
    paintPin()
    paintSettings()
end sub

sub paintPin()
    if m.pin = invalid then return
    title = "Enter your parental PIN"
    if m.pin.mode = "set" then title = "Choose a 4-digit parental PIN"
    m.top.findNode("pinTitle").text = title
    dots = ""
    for i = 1 to 4
        if i <= Len(m.pin.entered) then dots = dots + "*  " else dots = dots + "_  "
    end for
    m.top.findNode("pinDots").text = dots
    for i = 0 to m.pinNodes.Count() - 1
        n = m.pinNodes[i]
        if i = m.pin.cursor then
            n.plate.color = HexColor(m.cfg.primary)
        else
            n.plate.color = "0xFFFFFF1A"
        end if
    end for
end sub

sub closePin()
    m.pin = invalid
    m.pinBox.visible = false
    paintSettings()
end sub

sub pinKey(key as string)
    if key = "back" then
        closePin()
    else if key = "left" then
        if m.pin.cursor > 0 then m.pin.cursor = m.pin.cursor - 1
        paintPin()
    else if key = "right" then
        if m.pin.cursor < 10 then m.pin.cursor = m.pin.cursor + 1
        paintPin()
    else if key = "OK" then
        if m.pin.cursor = 10 then
            if Len(m.pin.entered) > 0 then m.pin.entered = Left(m.pin.entered, Len(m.pin.entered) - 1)
        else
            m.pin.entered = m.pin.entered + m.pin.cursor.ToStr()
        end if
        paintPin()
        if Len(m.pin.entered) = 4 then pinEntered()
    end if
end sub

sub pinEntered()
    code = m.pin.entered
    after = m.pin.after
    if m.pin.mode = "verify" then
        if code <> storedPin() then
            m.pin.entered = ""
            paintPin()
            m.top.findNode("pinNote").text = "That PIN is not right. Try again."
            return
        end if
        if after = "change" then
            openPin("set", "")
            return
        end if
        closePin()
        if after = "adult" then saveProfile({ adult_enabled: true })
    else
        closePin()
        if after = "adult" then
            saveProfile({ adult_enabled: true, parental_pin: code })
        else
            saveProfile({ parental_pin: code })
        end if
    end if
end sub

sub onSignOut()
    RunApi({ op: "logout", tag: "logout" }, "onLoggedOut")
end sub

sub onLoggedOut()
    m.area = "nav"
    m.top.signedOut = true
end sub

' ---------- focus ----------
function takeFocus() as boolean
    if not focusBody() then focusNav()
    return true
end function

' Put the remote on whatever the page shows; false if it shows nothing focusable
function focusBody() as boolean
    if m.settings.visible then
        m.area = "settings"
        m.rows.drawFocusFeedback = false
        m.setKeys.setFocus(true)
        paintSettings()
    else if m.search.visible then
        m.area = "search"
        m.rows.drawFocusFeedback = false
        m.search.callFunc("takeFocus")
    else if m.guide.visible then
        m.area = "guide"
        m.guide.active = true
        m.guide.callFunc("takeFocus")
    else if m.hero <> invalid and m.details.visible then
        focusHero()
        return true
    else if m.rows.visible then
        focusRows()
        return true
    else
        return false
    end if
    paintNav()
    return true
end function

' The menu takes focus on its own node (a sibling of the row list). Focusing this
' screen itself would leave the remote with the row list, which is its descendant.
sub focusNav()
    wasRows = (m.area = "rows")
    m.area = "nav"
    m.cursor = m.page
    m.rows.drawFocusFeedback = false
    m.guide.active = false
    m.nav.setFocus(true)
    paintNav()
    paintSettings()
    ' with the remote on the menu the billboard is back in view, and rotating
    if m.hero <> invalid and m.details.visible then
        if wasRows then showHero(m.heroIndex)
        paintHero()
        armSlideshow()
    end if
end sub

sub focusRows()
    m.area = "rows"
    hideHeroParts()
    m.rows.drawFocusFeedback = true
    m.rows.setFocus(true)
    paintNav()
    f = m.rows.rowItemFocused
    if f <> invalid and f.Count() = 2 then showDetails(f[0], f[1]) else showDetails(0, 0)
end sub

function onKeyEvent(key as string, press as boolean) as boolean
    if not press then return false

    if m.area = "nav" then
        if key = "left" or key = "right" then
            delta = 1
            if key = "left" then delta = -1
            target = m.cursor + delta
            if target >= 0 and target < m.entries.Count() then openPage(target)
            return true
        else if key = "down" or key = "OK" then
            if focusBody() then
                return true
            else if key = "OK" then
                ' retry a page that failed to load, or enter it when it arrives
                m.cache.Delete(m.page.ToStr())
                m.guideStamp = 0
                m.wantRows = true
                openPage(m.page)
            end if
            return true
        end if
        return false   ' Back on the menu leaves the app
    end if

    if m.area = "settings" then
        if m.pin <> invalid then
            pinKey(key)
            return true
        end if
        if key = "down" then
            if m.setCursor < m.setNodes.Count() - 1 then m.setCursor = m.setCursor + 1
            paintSettings()
            return true
        else if key = "up" and m.setCursor > 0 then
            m.setCursor = m.setCursor - 1
            paintSettings()
            return true
        else if key = "OK" then
            settingsAction(m.setNodes[m.setCursor].name)
            return true
        end if
        ' Up from the first choice, or Back: handled below (to the menu)
    end if

    if m.area = "hero" then
        n = m.hero.items.Count()
        if key = "left" then
            ' across the two buttons, then on to the previous slide
            if m.heroCursor > 0 then
                m.heroCursor = 0
                paintHero()
                armSlideshow()
            else if n > 1 then
                showHero(m.heroIndex - 1)
            end if
            return true
        else if key = "right" then
            if m.heroCursor < 1 then
                m.heroCursor = 1
                paintHero()
                armSlideshow()
            else if n > 1 then
                m.heroCursor = 0
                showHero(m.heroIndex + 1)
            end if
            return true
        else if key = "OK" or key = "play" then
            heroAction()
            return true
        else if key = "down" then
            if m.rows.visible then focusRows()
            return true
        else if key = "up" or key = "back" then
            focusNav()
            return true
        end if
        return false
    end if

    ' out of a category: back to the page it was opened from
    if m.area = "rows" and key = "back" and m.sub <> invalid then
        m.sub = invalid
        m.wantRows = true
        openPage(m.page)
        return true
    end if

    ' from the rows: Up at the top row goes to the billboard when the page has one
    if m.area = "rows" and key = "up" and m.hero <> invalid then
        focusHero()
        return true
    end if

    ' from the rows, guide or settings: Up at the top, or Back, returns to the menu
    if key = "up" or key = "back" then
        focusNav()
        return true
    end if
    return false
end function
