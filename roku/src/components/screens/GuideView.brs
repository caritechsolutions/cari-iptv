sub init()
    m.cfg = AppConfig()
    m.grid = m.top.findNode("grid")
    m.title = m.top.findNode("title")
    m.when = m.top.findNode("when")
    m.desc = m.top.findNode("desc")
    m.when.color = HexColor(m.cfg.primary)

    ' Set from code, not XML: a field this Roku OS does not know is then ignored
    ' instead of stopping the app from loading.
    m.grid.itemSize = [1740, 84]
    m.grid.numRows = 6
    m.grid.duration = 7200             ' two hours across the screen
    m.grid.maxDays = 1
    m.grid.channelInfoWidth = 300
    m.grid.infoGridGap = 6
    m.grid.timeBarHeight = 56
    m.grid.fillProgramGaps = true
    m.grid.channelNoDataText = "No programme information"
    m.grid.loadingDataText = "Loading the guide..."
    m.grid.programTitleColor = "0xFFFFFFCC"
    m.grid.programTitleFocusedColor = "0xFFFFFFFF"
    m.grid.channelInfoTextColor = "0xFFFFFFE6"
    m.grid.timeLabelColor = "0xFFFFFFB3"
    m.grid.nowBarBlendColor = HexColor(m.cfg.accent)
    m.grid.pastTimeScreenBlendColor = "0x00000066"
    m.grid.focusBitmapBlendColor = HexColor(m.cfg.primary)

    m.grid.observeField("programFocused", "onFocus")
    m.grid.observeField("channelFocused", "onFocus")
    m.grid.observeField("programSelected", "onSelect")
end sub

sub onContent()
    c = m.top.content
    if c = invalid then return
    m.grid.contentStartTime = m.top.startSec
    m.grid.content = c
    onFocus()
end sub

function focusedNodes() as object
    c = m.top.content
    if c = invalid then return {}
    ch = c.getChild(m.grid.channelFocused)
    if ch = invalid then return {}
    return { channel: ch, programme: ch.getChild(m.grid.programFocused) }
end function

sub onFocus()
    f = focusedNodes()
    if f.channel = invalid then return
    name = f.channel.title
    if f.channel.channelNumber > 0 then name = f.channel.channelNumber.ToStr() + "  " + name
    if f.channel.locked = true then name = name + "  ·  Subscription needed"
    p = f.programme
    if p = invalid then
        m.title.text = f.channel.title
        m.when.text = name
        m.desc.text = ""
        return
    end if
    m.title.text = p.title
    m.when.text = ClockLabel(p.playStart) + " - " + ClockLabel(p.playStart + p.playDuration) + "  ·  " + name
    m.desc.text = p.description
end sub

sub onSelect()
    f = focusedNodes()
    if f.channel = invalid then return
    m.top.selected = { type: "channel", id: Val(f.channel.id, 10), title: f.channel.title, locked: (f.channel.locked = true) }
end sub

function takeFocus() as boolean
    m.grid.setFocus(true)
    return true
end function
