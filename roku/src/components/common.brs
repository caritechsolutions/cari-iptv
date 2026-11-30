' Render-thread helpers shared by the screens.

' Run an ApiTask; `callback` (a function name in the calling component) receives the response event.
function RunApi(req as object, callback as string) as object
    if m.apiTasks = invalid then m.apiTasks = []
    ' drop finished tasks so they can be freed
    alive = []
    for each t in m.apiTasks
        if t.state = "run" or t.state = "init" then alive.Push(t)
    end for
    task = CreateObject("roSGNode", "ApiTask")
    task.request = req
    task.observeField("response", callback)
    task.control = "RUN"
    alive.Push(task)
    m.apiTasks = alive
    return task
end function

function NowSeconds() as integer
    return CreateObject("roDateTime").AsSeconds()
end function
