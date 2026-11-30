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
    m.note = m.top.findNode("note")
    m.settings = m.top.findNode("settings")
    m.signOut = m.top.findNode("signOut")
    m.backdropTimer = m.top.findNode("backdropTimer")

    ' dark wash over the backdrop picture so text stays readable
    m.top.findNode("veil").color = HexColor(m.cfg.background, "B3")
    m.meta.color = HexColor(m.cfg.primary)

    m.rows.itemComponentName = "CardItem"
    m.rows.numRows = 3
    m.rows.itemSize = [1830, 420]
    m.rows.itemSpacing = [0, 26]
    m.rows.rowItemSpacing = [[24, 0]]
    m.rows.rowLabelOffset = [[0, 14]]
    m.rows.showRowLabel = [true]
    m.rows.showRowCounter = [false]
    m.rows.rowFocusAnimationStyle = "floatingFocus"
    m.rows.vertFocusAnimationStyle = "fixedFocus"
    m.rows.drawFocusFeedback = true
    m.rows.focusBitmapBlendColor = HexColor(m.cfg.primary)
    m.rows.rowLabelColor = "0xFFFFFFE6"
    m.rows.observeField("rowItemFocused", "onItemFocused")
    m.rows.observeField("rowItemSelected", "onItemSelected")
    m.signOut.observeField("buttonSelected", "onSignOut")
    m.guide.observeField("selected", "onGuideSelected")
    m.backdropTimer.observeField("fire", "applyBackdrop")

    m.entries = []       ' navigation entries
    m.navNodes = []      ' { label, bar } per entry
    m.page = -1          ' index of the page on screen
    m.cursor = 0         ' highlighted menu entry
    m.area = "nav"       ' where focus is: nav | rows | guide | settings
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

    m.rows.visible = false
    m.guide.visible = false
    m.details.visible = false
    m.settings.visible = false
    m.note.visible = false
    setBackdrop("")

    if e.pageType = "settings" then
        m.settings.visible = true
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
    m.cache[parts[1]] = { rows: res.data.rows, note: res.data.note, stamp: NowSeconds() }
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

sub onGuideSelected(event as object)
    it = event.getData()
    if it <> invalid then m.top.playRequest = it
end sub

function cardSize(style as string) as object
    if style = "hero" then return [640, 360]
    if style = "backdrop" then return [400, 273]
    if style = "channel" then return [280, 202]
    return [220, 330]
end function

sub showRows(rows as object, note as string)
    m.pageRows = rows
    if rows.Count() = 0 then
        m.note.text = note
        m.note.visible = true
        m.rows.visible = false
        m.details.visible = false
        if m.area = "rows" then focusNav()
        return
    end if
    m.note.visible = false

    root = CreateObject("roSGNode", "ContentNode")
    sizes = []
    heights = []
    for each r in rows
        rowNode = root.createChild("ContentNode")
        rowNode.title = r.title
        size = cardSize(r.style)
        sizes.Push(size)
        heights.Push(size[1] + 62)
        for each it in r.items
            card = rowNode.createChild("ContentNode")
            card.addFields({ cardStyle: r.style, imageUrl: it.image, locked: it.locked })
            card.title = it.title
        end for
    end for
    m.rows.rowItemSize = sizes
    m.rows.rowHeights = heights
    m.rows.content = root
    m.rows.jumpToRowItem = [0, 0]
    m.rows.visible = true
    m.details.visible = true
    showDetails(0, 0)
    if m.area = "rows" or m.wantRows = true then focusRows()
    m.wantRows = false
end sub

function itemAt(row as integer, col as integer) as dynamic
    if row < 0 or row >= m.pageRows.Count() then return invalid
    items = m.pageRows[row].items
    if col < 0 or col >= items.Count() then return invalid
    return items[col]
end function

sub onItemFocused()
    f = m.rows.rowItemFocused
    if f = invalid or f.Count() < 2 then return
    showDetails(f[0], f[1])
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
    if it <> invalid then m.top.playRequest = it
end sub

' ---------- settings ----------
sub onSignOut()
    m.signOut.text = "Signing out..."
    RunApi({ op: "logout", tag: "logout" }, "onLoggedOut")
end sub

sub onLoggedOut()
    m.signOut.text = "Sign out of this TV"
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
        m.signOut.setFocus(true)
    else if m.guide.visible then
        m.area = "guide"
        m.guide.active = true
        m.guide.callFunc("takeFocus")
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
    m.area = "nav"
    m.cursor = m.page
    m.rows.drawFocusFeedback = false
    m.guide.active = false
    m.nav.setFocus(true)
    paintNav()
end sub

sub focusRows()
    m.area = "rows"
    m.rows.drawFocusFeedback = true
    m.rows.setFocus(true)
    paintNav()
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

    ' from the rows, guide or settings: Up at the top, or Back, returns to the menu
    if key = "up" or key = "back" then
        focusNav()
        return true
    end if
    return false
end function
