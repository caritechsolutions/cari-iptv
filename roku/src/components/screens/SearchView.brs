sub init()
    m.cfg = AppConfig()
    m.kb = m.top.findNode("kb")
    m.results = m.top.findNode("results")
    m.note = m.top.findNode("note")
    m.typing = m.top.findNode("typing")

    SetupRowList(m.results, m.cfg)
    m.results.numRows = 3
    m.results.itemSize = [1280, 420]
    m.results.drawFocusFeedback = false
    m.results.observeField("rowItemSelected", "onSelected")

    m.kb.observeField("text", "onText")
    m.typing.observeField("fire", "runSearch")
    m.rows = []
    m.seq = 0
    m.area = "kb"
end sub

' search a moment after the viewer stops typing
sub onText()
    m.typing.control = "stop"
    m.typing.control = "start"
end sub

sub runSearch()
    q = m.kb.text
    if q = invalid then q = ""
    q = q.Trim()
    m.seq = m.seq + 1
    if Len(q) < 2 then
        m.rows = []
        m.results.visible = false
        m.note.text = "Type a title or a channel name."
        m.note.visible = true
        return
    end if
    m.note.text = "Searching..."
    m.note.visible = true
    RunApi({ op: "search", tag: m.seq.ToStr(), query: q, ent: m.top.ent }, "onResults")
end sub

sub onResults(event as object)
    res = event.getData()
    if res.tag <> m.seq.ToStr() then return    ' the viewer has typed more since
    if not res.ok then
        m.results.visible = false
        m.note.text = res.message
        m.note.visible = true
        return
    end if
    m.rows = res.data.rows
    if m.rows.Count() = 0 then
        m.results.visible = false
        m.note.text = res.data.note
        m.note.visible = true
        if m.area = "results" then focusKeyboard()
        return
    end if
    m.note.visible = false
    FillRowList(m.results, m.rows)
    m.results.jumpToRowItem = [0, 0]
    m.results.visible = true
end sub

sub onSelected()
    s = m.results.rowItemSelected
    if s = invalid or s.Count() < 2 then return
    it = RowItemAt(m.rows, s[0], s[1])
    if it <> invalid then m.top.selected = it
end sub

sub focusKeyboard()
    m.area = "kb"
    m.results.drawFocusFeedback = false
    m.kb.setFocus(true)
end sub

function takeFocus() as boolean
    if m.area = "results" and m.results.visible then
        m.results.drawFocusFeedback = true
        m.results.setFocus(true)
    else
        focusKeyboard()
    end if
    return true
end function

function onKeyEvent(key as string, press as boolean) as boolean
    if not press then return false
    ' Right off the edge of the keyboard goes to the results; Left off the first result comes back
    if m.area = "kb" and key = "right" and m.results.visible then
        m.area = "results"
        m.results.drawFocusFeedback = true
        m.results.setFocus(true)
        return true
    else if m.area = "results" and key = "left" then
        focusKeyboard()
        return true
    end if
    return false
end function
