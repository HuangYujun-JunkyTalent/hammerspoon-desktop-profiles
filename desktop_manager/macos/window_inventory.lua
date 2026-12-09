local javascript_tasks = require("desktop_manager.macos.javascript_tasks")
local read_desktops = require("desktop_manager.macos.read_desktops")
local retained_timers = require("desktop_manager.macos.retained_timers")
local server_windows = require("desktop_manager.core.server_windows")
local track_windows = require("desktop_manager.macos.track_windows")

---Keeps the windows that accessibility does not reach, from the list of the window server that
---`list_server_windows.js` prints.
---A refresh runs the script in the background in about 0.2 seconds, so the lists use the windows
---of the last refresh and draw again when a refresh ends.
local window_inventory = {}

local log

---@return table an hs.logger, made at the first warning, because the tests load this module
---without Hammerspoon
local function get_log()
    log = log or hs.logger.new("inventory", "info")
    return log
end

---@class WindowInventory
---@field windows ServerWindow[] the windows out of reach at the last refresh
---@field occupying_windows table<integer, integer> the desktop out of view of each window of an
---application with windows of its own at the last refresh, with a Dock icon or without one, which
---may keep the desktop from a removal
---@field is_refreshing boolean
---@field waiting fun()[] the calls that wait for the refresh that runs
---@field next_waiting fun()[] the calls that wait for a refresh that starts after the one that runs
---@field last_update_started_at number|nil when the last refresh began to take its list, before
---the calls that waited for it, in seconds since the epoch
---@field has_list boolean whether the last refresh took a list, which it did not when each of its
---runs failed or the script could not start, so that its windows are those of an earlier refresh
---@field failed_refresh_count integer the number of the refreshes that ended without a list, which
---a switch or a restore compares with the number at its start, because `has_list` tells of the
---last refresh alone
---@field refresh_started_at number|nil when the refresh that runs began, in seconds since the epoch
---@field run InventoryRun|nil the run of the script that runs

---@class InventoryRun
---@field is_over boolean whether the run has ended, after which its callbacks end nothing
---@field task table|nil the hs.task of the run, until the run ends
---@field late_output_timer table|nil the wait after the exit for the rest of the output
---@field deadline_timer table|nil the timer that stops a run that has not ended in time

---@return WindowInventory
function window_inventory.new()
    return {
        windows = {},
        occupying_windows = {},
        is_refreshing = false,
        has_list = false,
        failed_refresh_count = 0,
        waiting = {},
        next_waiting = {},
    }
end

---@return table<integer, integer[]> the desktops out of view that macOS lists for each window
local function map_hidden_space_lists()
    local space_ids_by_window_id = {}
    for _, screen in ipairs(read_desktops.read_desktop_layout().screens) do
        for _, space_id in ipairs(screen.space_ids) do
            if space_id ~= screen.active_space_id then
                for _, window_id in ipairs(hs.spaces.windowsForSpace(space_id) or {}) do
                    space_ids_by_window_id[window_id] = space_ids_by_window_id[window_id] or {}
                    table.insert(space_ids_by_window_id[window_id], space_id)
                end
            end
        end
    end
    return space_ids_by_window_id
end

---@param space_ids_by_window_id table<integer, integer[]>
---@return table<integer, integer> the last desktop out of view that macOS lists for each window
local function pick_last_spaces(space_ids_by_window_id)
    local space_by_window_id = {}
    for window_id, space_ids in pairs(space_ids_by_window_id) do
        space_by_window_id[window_id] = space_ids[#space_ids]
    end
    return space_by_window_id
end

---@return table<integer, integer> the desktop of each window on a desktop out of view
local function map_hidden_spaces()
    return pick_last_spaces(map_hidden_space_lists())
end

---@param pids integer[]
---@return table<integer, ServerApplication> dock_application_by_pid the applications with a Dock
---icon among the processes
---@return table<integer, ServerApplication> application_by_pid the applications with windows of
---their own among the processes, with a Dock icon or without one, as the agents of the menu bar
local function map_applications(pids)
    local dock_application_by_pid, application_by_pid = {}, {}
    for _, pid in ipairs(pids) do
        local application = hs.application.applicationForPID(pid)
        if application and track_windows.may_own_windows(application) then
            local bundle_id, app_name = track_windows.identify_application(application)
            application_by_pid[pid] = { bundle_id = bundle_id, app_name = app_name }
            if application:kind() == track_windows.REGULAR_APPLICATION_KIND then
                dock_application_by_pid[pid] = application_by_pid[pid]
            end
        end
    end
    return dock_application_by_pid, application_by_pid
end

---How long a run waits after its exit for the rest of its output, because Hammerspoon may give
---the output of a task through the streaming callback after the exit callback.
local LATE_OUTPUT_SECONDS = 0.3
---The runs of the script for one refresh, the first included, before the refresh keeps the
---windows of the last one.
local MAX_RUNS = 3
---How long a run may take before it stops its task and counts as a run without a list.
---The three runs of a refresh then end within 60 seconds, before `busy_watchdog_seconds` stops the
---switch or the restore that waits for them.
local RUN_TIMEOUT_SECONDS = 20
---How long a refresh may run before the next call gives it up, as after a timer that Hammerspoon
---lost, which leaves its runs and the waits for their late output a margin.
local MAX_REFRESH_SECONDS = MAX_RUNS * RUN_TIMEOUT_SECONDS + 5

---@param output string
---@return table[]|nil rows the list of the output, or nil when the output holds no whole list
local function decode_rows(output)
    -- osascript ends the result with a newline, so an output without one is empty or cut short,
    -- and the decoder, which logs an error on such an output, does not run.
    if output:sub(-1) ~= "\n" then
        return nil
    end
    local is_decoded, rows = pcall(hs.json.decode, output)
    if is_decoded and type(rows) == "table" then
        return rows
    end
    return nil
end

---@param inventory WindowInventory
---@param rows table[]
---@param list_known_window_ids fun(): table<integer, boolean>
local function take_rows(inventory, rows, list_known_window_ids)
    local hidden_space_lists = map_hidden_space_lists()
    local hidden_spaces = pick_last_spaces(hidden_space_lists)
    -- The window filter follows no application without a Dock icon that the profiles do not name,
    -- so the windows of such an application keep their desktops through this list alone.
    local dock_application_by_pid, application_by_pid =
        map_applications(server_windows.list_owner_pids(rows, hidden_spaces))
    inventory.windows = server_windows.select_unreached_windows(
        rows,
        hidden_spaces,
        dock_application_by_pid,
        list_known_window_ids()
    )
    inventory.occupying_windows =
        server_windows.map_occupying_windows(rows, hidden_space_lists, application_by_pid)
end

---Calls each callback, and logs the error of one that raises, so that the others and the refresh
---that comes next still run.
---@param callbacks fun()[]
local function call_all(callbacks)
    for _, callback in ipairs(callbacks) do
        local is_successful, failure = xpcall(callback, debug.traceback)
        if not is_successful then
            get_log().e("a call that waited for the list of windows failed: " .. tostring(failure))
        end
    end
end

local start_run

---Starts a refresh with its first run.
---@param inventory WindowInventory
---@param list_known_window_ids fun(): table<integer, boolean>
local function begin_refresh(inventory, list_known_window_ids)
    inventory.is_refreshing = true
    inventory.refresh_started_at = hs.timer.secondsSinceEpoch()
    start_run(inventory, list_known_window_ids, 1)
end

---Ends the refresh, calls the calls that waited for it, and starts the next refresh when calls
---wait for one.
---@param inventory WindowInventory
---@param list_known_window_ids fun(): table<integer, boolean>
---@param taken_at number when the refresh began to take its list or gave up, in seconds since the
---epoch
---@param has_list boolean whether the last run of the refresh took its list
local function finish_refresh(inventory, list_known_window_ids, taken_at, has_list)
    inventory.last_update_started_at = taken_at
    inventory.has_list = has_list
    if not has_list then
        inventory.failed_refresh_count = inventory.failed_refresh_count + 1
    end
    inventory.is_refreshing = false
    local finished = inventory.waiting
    inventory.waiting, inventory.next_waiting = inventory.next_waiting, {}
    call_all(finished)
    if #inventory.waiting > 0 and not inventory.is_refreshing then
        begin_refresh(inventory, list_known_window_ids)
    end
end

---Ends the refresh when the script cannot start, together with the calls that wait for a later
---refresh, because that one could not start either.
---@param inventory WindowInventory
local function give_up_refresh(inventory)
    inventory.last_update_started_at = hs.timer.secondsSinceEpoch()
    inventory.has_list = false
    inventory.failed_refresh_count = inventory.failed_refresh_count + 1
    inventory.is_refreshing = false
    local finished = inventory.waiting
    for _, callback in ipairs(inventory.next_waiting) do
        table.insert(finished, callback)
    end
    inventory.waiting, inventory.next_waiting = {}, {}
    call_all(finished)
end

---Marks the run as over and lets its task and its timers go.
---The timers are kept in the run alone, and the run lets them go here, so that a callback of a
---timer, which reaches the run, does not reach its own timer once the timer has fired or stopped,
---as `retained_timers` says.
---@param inventory WindowInventory
---@param run InventoryRun
local function stop_run(inventory, run)
    run.is_over = true
    retained_timers.stop(run.late_output_timer)
    retained_timers.stop(run.deadline_timer)
    run.late_output_timer, run.deadline_timer, run.task = nil, nil, nil
    if inventory.run == run then
        inventory.run = nil
    end
end

---Runs the script once for the refresh that runs, and again when the run gives no whole list.
---The task collects the output through a streaming callback, because a list above 64 KiB blocks a
---task without one, as `javascript_tasks.new` says.
---A run that has not ended after `RUN_TIMEOUT_SECONDS` stops its task and counts as a run without
---a list, so that a script that never answers does not leave the refresh running for good.
---@param inventory WindowInventory
---@param list_known_window_ids fun(): table<integer, boolean>
---@param run_number integer
function start_run(inventory, list_known_window_ids, run_number)
    local chunks = {}
    local exit_code
    ---@type InventoryRun
    local run = { is_over = false }
    inventory.run = run
    ---Ends the run, and runs the script again or ends the refresh.
    ---@param is_taken boolean whether the run took its list
    ---@param tried_at number when the run began to take its list or gave up, in seconds since the
    ---epoch
    local function end_run(is_taken, tried_at)
        if not is_taken and run_number < MAX_RUNS then
            -- The next run starts after the calls that wait for a later refresh, so it serves them.
            for _, callback in ipairs(inventory.next_waiting) do
                table.insert(inventory.waiting, callback)
            end
            inventory.next_waiting = {}
            start_run(inventory, list_known_window_ids, run_number + 1)
            return
        end
        finish_refresh(inventory, list_known_window_ids, tried_at, is_taken)
    end
    ---@param is_last_chance boolean whether no more output may come
    local function try_to_end(is_last_chance)
        if run.is_over or not exit_code then
            return
        end
        -- The time leaves out the wait for late output, during which Hammerspoon is free, so that
        -- the log of the search measures the time that the list held Hammerspoon.
        local tried_at = hs.timer.secondsSinceEpoch()
        local rows = exit_code == 0 and decode_rows(table.concat(chunks)) or nil
        if not rows and not is_last_chance then
            return
        end
        stop_run(inventory, run)
        -- An error while the rows are taken, such as from `hs.spaces.windowsForSpace`, counts as a
        -- run without a list, because a refresh that never ends leaves every later call waiting.
        local is_taken = false
        if rows then
            local failure
            is_taken, failure = pcall(take_rows, inventory, rows, list_known_window_ids)
            if not is_taken then
                get_log().w("the windows out of reach were not taken: " .. tostring(failure))
            end
        end
        end_run(is_taken, tried_at)
    end
    local is_created, task_or_failure = pcall(
        javascript_tasks.new,
        "list_server_windows.js",
        {},
        function(code, stdout)
            exit_code = code
            table.insert(chunks, stdout or "")
            try_to_end(code ~= 0)
            if not run.is_over then
                run.late_output_timer = retained_timers.after(LATE_OUTPUT_SECONDS, function()
                    try_to_end(true)
                end)
            end
        end,
        function(_, stdout)
            table.insert(chunks, stdout or "")
            try_to_end(false)
            return true
        end
    )
    local task = is_created and task_or_failure or nil
    if task then
        -- The run keeps the task, because Hammerspoon drops the callbacks of a task that Lua
        -- collects.
        run.task = task
        run.deadline_timer = retained_timers.after(RUN_TIMEOUT_SECONDS, function()
            if run.is_over then
                return
            end
            local running_task = run.task
            get_log().w(
                string.format(
                    "list_server_windows.js gave no list within %d seconds and was stopped",
                    RUN_TIMEOUT_SECONDS
                )
            )
            -- The run is over before the stop, so the exit that the stop brings ends nothing.
            stop_run(inventory, run)
            if running_task then
                pcall(running_task.terminate, running_task)
            end
            end_run(false, hs.timer.secondsSinceEpoch())
        end)
    end
    local is_started, start_result = false, task_or_failure
    if task then
        is_started, start_result = pcall(task.start, task)
        is_started = is_started and start_result ~= false and start_result ~= nil
    end
    if not is_started then
        if run.is_over then
            return
        end
        get_log().w("list_server_windows.js could not start: " .. tostring(start_result))
        stop_run(inventory, run)
        give_up_refresh(inventory)
    end
end

---Gives up the refresh that runs when it has run longer than its runs may take, as after a timer
---that Hammerspoon lost, so that a refresh that never ends does not leave every later call
---waiting.
---@param inventory WindowInventory
local function give_up_stuck_refresh(inventory)
    if not inventory.is_refreshing or not inventory.refresh_started_at then
        return
    end
    local running_seconds = hs.timer.secondsSinceEpoch() - inventory.refresh_started_at
    if running_seconds <= MAX_REFRESH_SECONDS then
        return
    end
    get_log().w(
        string.format(
            "the refresh of the list of windows had run %d seconds and was given up",
            math.floor(running_seconds)
        )
    )
    local run = inventory.run
    if run then
        local running_task = run.task
        stop_run(inventory, run)
        if running_task then
            pcall(running_task.terminate, running_task)
        end
    end
    give_up_refresh(inventory)
end

---Lists the windows of the window server again, and calls `on_done` when the list is new.
---A refresh that runs already takes the call, so the script runs once at a time.
---A script that gives no list, or no answer within `RUN_TIMEOUT_SECONDS`, runs again, up to three
---runs, and then the refresh keeps the windows of the last one and `has_list` turns false.
---A refresh that still runs after `MAX_REFRESH_SECONDS` is given up by the next call.
---@param inventory WindowInventory
---@param list_known_window_ids fun(): table<integer, boolean> the windows that accessibility
---reaches when the script ends
---@param on_done fun()|nil
function window_inventory.refresh(inventory, list_known_window_ids, on_done)
    give_up_stuck_refresh(inventory)
    if on_done then
        table.insert(inventory.waiting, on_done)
    end
    if inventory.is_refreshing then
        return
    end
    begin_refresh(inventory, list_known_window_ids)
end

---Lists the windows of the window server again, and calls `on_done` with a list that started after
---the call, such as after the tool moved windows.
---@param inventory WindowInventory
---@param list_known_window_ids fun(): table<integer, boolean>
---@param on_done fun()
function window_inventory.refresh_from_now(inventory, list_known_window_ids, on_done)
    give_up_stuck_refresh(inventory)
    if inventory.is_refreshing then
        table.insert(inventory.next_waiting, on_done)
        return
    end
    window_inventory.refresh(inventory, list_known_window_ids, on_done)
end

---The windows of the last refresh that are still on a desktop out of view and out of reach.
---@param inventory WindowInventory
---@param known_window_ids table<integer, boolean>
---@return ServerWindow[]
function window_inventory.list_unreached_windows(inventory, known_window_ids)
    if #inventory.windows == 0 then
        return {}
    end
    return server_windows.keep_unreached_windows(
        inventory.windows,
        map_hidden_spaces(),
        known_window_ids
    )
end

return window_inventory
