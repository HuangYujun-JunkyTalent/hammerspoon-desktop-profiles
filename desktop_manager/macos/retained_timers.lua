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

---@param seconds number
---@param callback fun()
---@return table timer an hs.timer
function retained_timers.every(seconds, callback)
    local timer = hs.timer.doEvery(seconds, callback)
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
