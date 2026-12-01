sub Main(args as dynamic)
    screen = CreateObject("roSGScreen")
    port = CreateObject("roMessagePort")
    screen.SetMessagePort(port)
    scene = screen.CreateScene("MainScene")
    screen.Show()

    ' deep links: at launch (args) and while the app is running (roInput)
    link = DeepLink(args)
    if link <> invalid then scene.launchArgs = link
    input = CreateObject("roInput")
    input.SetMessagePort(port)

    while true
        msg = wait(0, port)
        if type(msg) = "roSGScreenEvent" then
            if msg.IsScreenClosed() then return
        else if type(msg) = "roInputEvent" then
            if msg.IsInput() then
                link = DeepLink(msg.GetInfo())
                if link <> invalid then scene.launchArgs = link
            end if
        end if
    end while
end sub

' { contentId, mediaType } from launch parameters, or invalid when there is no link
function DeepLink(args as dynamic) as dynamic
    if type(args) <> "roAssociativeArray" then return invalid
    if args.contentId = invalid then return invalid
    id = args.contentId.ToStr()
    if id = "" then return invalid
    kind = ""
    if args.mediaType <> invalid then kind = LCase(args.mediaType.ToStr())
    return { contentId: id, mediaType: kind }
end function
