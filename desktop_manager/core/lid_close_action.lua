local enumeration = require("desktop_manager.core.enumeration")

---What happens when the lid of the Mac closes while the Mac stays awake, which macOS does when an
---external monitor is connected and the Mac runs on power.
---`KEEP_RUNNING` leaves the Mac running on the external monitors, as macOS does by itself.
---`SLEEP` puts the Mac to sleep, as closing the lid does without an external monitor.
---A Mac that wakes with its lid closed, such as from an external keyboard, keeps running, because
---only the closing of the lid puts it to sleep.
---@class LidCloseActions: Enumeration
---@field KEEP_RUNNING "keep_running"
---@field SLEEP "sleep"
local lid_close_action = enumeration.define({
    KEEP_RUNNING = "keep_running",
    SLEEP = "sleep",
})

---@alias LidCloseAction "keep_running"|"sleep"

---@param output string|nil the output of `ioreg -r -k AppleClamshellState -d 1`
---@return boolean|nil whether the lid is closed, or nil when the output names no state of the lid,
---as on a Mac without a lid
function lid_close_action.parse_lid_closed(output)
    local state = type(output) == "string" and output:match('"AppleClamshellState" = (%a+)')
    if state == "Yes" then
        return true
    elseif state == "No" then
        return false
    end
    return nil
end

---@param was_lid_closed boolean|nil the state of the lid at the previous reading
---@param is_lid_closed boolean|nil the state of the lid now
---@param action LidCloseAction
---@return boolean whether the Mac goes to sleep, which it does only when the lid has just closed
function lid_close_action.is_sleep_due(was_lid_closed, is_lid_closed, action)
    return action == lid_close_action.SLEEP and was_lid_closed == false and is_lid_closed == true
end

return lid_close_action
