---Hammerspoon stops a timer that Lua garbage-collects, so running timers are kept in a table here.
---Hammerspoon also keeps the callback of a timer until Lua collects the timer, so a callback that
---reaches its own timer keeps both for good, with everything the callback reaches.
local retained_timers = {}

local running = {}

local WEAK_VALUES = { __mode = "v" }

---@param seconds number
---@param callback fun()
---@return table timer an hs.timer
function retained_timers.after(seconds, callback)
    -- The callback reaches its timer through a weak reference, so that a timer that has fired or
    -- stopped can be collected.
    local holder = setmetatable({}, WEAK_VALUES)
    local timer = hs.timer.doAfter(seconds, function()
        if holder.timer then
            running[holder.timer] = nil
        end
        callback()
    end)
    holder.timer = timer
    running[timer] = true
    return timer
end

---Calls `callback` every `seconds`, with a function that stops the timer.
---The callback stops its timer through that function, which reaches the timer through a weak
---reference, so that a stopped timer can be collected, which a callback that held its own timer
---would prevent.
---@param seconds number
---@param callback fun(stop_timer: fun())
---@return table timer an hs.timer
function retained_timers.every(seconds, callback)
    local holder = setmetatable({}, WEAK_VALUES)
    local function stop_timer()
        retained_timers.stop(holder.timer)
    end
    local timer = hs.timer.doEvery(seconds, function()
        callback(stop_timer)
    end)
    holder.timer = timer
    running[timer] = true
    return timer
end

---@param timer table|nil an hs.timer
function retained_timers.stop(timer)
    if timer then
        timer:stop()
        running[timer] = nil
    end
end

---@return integer
function retained_timers.count_running()
    local count = 0
    for _ in pairs(running) do
        count = count + 1
    end
    return count
end

---@param callback fun()
function retained_timers.defer(callback)
    retained_timers.after(0, callback)
end

return retained_timers
