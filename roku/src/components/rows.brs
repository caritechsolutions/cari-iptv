' Card rows shared by the home page, search results and the episode list.
' rows = [{ title, style: "hero"|"poster"|"backdrop"|"channel", items: [{ title, image, locked, progress }] }]

function CardSize(style as string) as object
    if style = "hero" then return [400, 225]
    if style = "backdrop" then return [400, 273]
    if style = "channel" then return [280, 202]
    if style = "person" then return [200, 292]
    if style = "banner" then return [1180, 330]
    if style = "tile" then return [320, 150]
    return [220, 330]
end function

sub SetupRowList(list as object, cfg as object)
    list.itemComponentName = "CardItem"
    list.itemSpacing = [0, 26]
    list.rowItemSpacing = [[24, 0]]
    list.rowLabelOffset = [[0, 14]]
    list.showRowLabel = [true]
    list.showRowCounter = [false]
    list.rowFocusAnimationStyle = "floatingFocus"
    list.vertFocusAnimationStyle = "fixedFocus"
    list.drawFocusFeedback = true
    list.focusBitmapBlendColor = HexColor(cfg.primary)
    list.rowLabelColor = "0xFFFFFFE6"
end sub

sub FillRowList(list as object, rows as object)
    root = CreateObject("roSGNode", "ContentNode")
    sizes = []
    heights = []
    for each r in rows
        rowNode = root.createChild("ContentNode")
        rowNode.title = r.title
        size = CardSize(r.style)
        sizes.Push(size)
        heights.Push(size[1] + 62)
        for each it in r.items
            card = rowNode.createChild("ContentNode")
            progress = 0
            if it.progress <> invalid then progress = it.progress
            card.addFields({ cardStyle: r.style, imageUrl: it.image, locked: (it.locked = true), progress: progress })
            card.title = it.title
        end for
    end for
    list.rowItemSize = sizes
    list.rowHeights = heights
    list.content = root
end sub

function RowItemAt(rows as object, row as integer, col as integer) as dynamic
    if row < 0 or row >= rows.Count() then return invalid
    items = rows[row].items
    if col < 0 or col >= items.Count() then return invalid
    return items[col]
end function
