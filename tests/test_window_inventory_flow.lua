local controller_world = require("tests.controller_world")
local expect = require("tests.expect")
local retained_timers = require("desktop_manager.macos.retained_timers")
local window_inventory = require("desktop_manager.macos.window_inventory")

---Long enough for three runs of the script and their waits for late output.
local REFRESH_SECONDS = 5
---Long enough for three runs of the script that never answer, each stopped after 20 seconds.
local HUNG_REFRESH_SECONDS = 65

---A world whose controller has ended its own refreshes, with a window that only the list of the
---window server shows.
---@return table world
---@return table reading the window out of reach
---@return fun(): table<integer, boolean> list_known_window_ids the windows of the window filter
local function start_world_with_unseen_window()
    local world, controller = controller_world.start_world()
    local reading = world.create_unseen_window("com.apple.Safari", "Reading list", 64)
    world.advance(controller_world.SETTLE_SECONDS)
    return world, reading, function()
        return controller:list_filter_window_ids()
    end
end

---@param inventory WindowInventory
---@return integer[] the ids of the windows of the inventory
local function list_inventory_ids(inventory)
    local window_ids = {}
    for _, window in ipairs(inventory.windows) do
        table.insert(window_ids, window.window_id)
    end
    return window_ids
end

---@param world table
---@param inventory WindowInventory
---@param list_known_window_ids fun(): table<integer, boolean>
---@return integer calls of `on_done`
---@return integer runs of the script
local function refresh_and_count(world, inventory, list_known_window_ids)
    local calls, runs_before = 0, world.server_list_run_count
    window_inventory.refresh(inventory, list_known_window_ids, function()
        calls = calls + 1
    end)
    world.advance(REFRESH_SECONDS)
    return calls, world.server_list_run_count - runs_before
end

return {
    a_list_that_comes_after_the_exit_reaches_the_inventory_from_one_run = function()
        local world, reading, list_known_window_ids = start_world_with_unseen_window()
        world.is_server_list_after_exit = true
        local inventory = window_inventory.new()
        local calls, runs = refresh_and_count(world, inventory, list_known_window_ids)
        expect.equal(calls, 1)
        expect.equal(runs, 1)
        expect.equal(list_inventory_ids(inventory), { reading.id })
        expect.equal(inventory.has_list, true)
        expect.equal(world.list_held_cycles(), {})
    end,

    the_time_of_a_list_that_comes_late_leaves_out_the_wait_for_it = function()
        local world, _, list_known_window_ids = start_world_with_unseen_window()
        world.is_server_list_after_exit = true
        world.server_list_late_seconds = 0.2
        local inventory = window_inventory.new()
        local started_at = world.clock
        refresh_and_count(world, inventory, list_known_window_ids)
        local taken_after = expect.present(inventory.last_update_started_at, "the time of the list")
            - started_at
        expect.equal(taken_after >= 0.39 and taken_after < 0.5, true)
    end,

    an_empty_list_runs_the_script_again_before_the_waiting_call = function()
        local world, reading, list_known_window_ids = start_world_with_unseen_window()
        world.empty_server_list_count = 2
        local inventory = window_inventory.new()
        local calls, runs = refresh_and_count(world, inventory, list_known_window_ids)
        expect.equal(calls, 1)
        expect.equal(runs, 3)
        expect.equal(list_inventory_ids(inventory), { reading.id })
        expect.equal(world.list_held_cycles(), {})
    end,

    three_empty_lists_keep_the_windows_of_the_last_refresh = function()
        local world, reading, list_known_window_ids = start_world_with_unseen_window()
        local inventory = window_inventory.new()
        refresh_and_count(world, inventory, list_known_window_ids)
        world.empty_server_list_count = 5
        local calls, runs = refresh_and_count(world, inventory, list_known_window_ids)
        expect.equal(calls, 1)
        expect.equal(runs, 3)
        expect.equal(list_inventory_ids(inventory), { reading.id })
        expect.equal(inventory.is_refreshing, false)
        expect.equal(inventory.has_list, false)
        expect.equal(world.empty_server_list_count, 2)
    end,

    an_error_while_the_list_is_taken_runs_the_script_again = function()
        local world, reading, list_known_window_ids = start_world_with_unseen_window()
        world.space_list_error_count = 1
        local inventory = window_inventory.new()
        local calls, runs = refresh_and_count(world, inventory, list_known_window_ids)
        expect.equal(calls, 1)
        expect.equal(runs, 2)
        expect.equal(list_inventory_ids(inventory), { reading.id })
        expect.equal(inventory.is_refreshing, false)
    end,

    errors_in_every_run_end_the_refresh_so_later_calls_still_run = function()
        local world, reading, list_known_window_ids = start_world_with_unseen_window()
        local inventory = window_inventory.new()
        refresh_and_count(world, inventory, list_known_window_ids)
        world.space_list_error_count = 3
        local calls, runs = refresh_and_count(world, inventory, list_known_window_ids)
        expect.equal(calls, 1)
        expect.equal(runs, 3)
        expect.equal(inventory.is_refreshing, false)
        expect.equal(list_inventory_ids(inventory), { reading.id })
        local later_calls = refresh_and_count(world, inventory, list_known_window_ids)
        expect.equal(later_calls, 1)
    end,

    the_run_after_an_empty_list_serves_the_calls_that_wait_for_a_later_list = function()
        local world, reading, list_known_window_ids = start_world_with_unseen_window()
        world.empty_server_list_count = 1
        local inventory = window_inventory.new()
        local runs_before, calls = world.server_list_run_count, {}
        window_inventory.refresh(inventory, list_known_window_ids, function()
            table.insert(calls, "first sees " .. #inventory.windows)
        end)
        window_inventory.refresh_from_now(inventory, list_known_window_ids, function()
            table.insert(calls, "later sees " .. #inventory.windows)
        end)
        world.advance(REFRESH_SECONDS)
        expect.equal(calls, { "first sees 1", "later sees 1" })
        expect.equal(world.server_list_run_count - runs_before, 2)
        expect.equal(list_inventory_ids(inventory), { reading.id })
    end,

    a_run_that_never_answers_is_stopped_and_run_again = function()
        local world, reading, list_known_window_ids = start_world_with_unseen_window()
        world.hung_server_list_count = 1
        local inventory = window_inventory.new()
        local calls, runs_before = 0, world.server_list_run_count
        window_inventory.refresh(inventory, list_known_window_ids, function()
            calls = calls + 1
        end)
        world.advance(19)
        expect.equal(calls, 0)
        expect.equal(inventory.is_refreshing, true)
        world.advance(REFRESH_SECONDS)
        expect.equal(calls, 1)
        expect.equal(world.server_list_run_count - runs_before, 2)
        expect.equal(world.terminated_server_list_count, 1)
        expect.equal(list_inventory_ids(inventory), { reading.id })
        expect.equal(inventory.has_list, true)
        expect.equal(world.list_held_cycles(), {})
    end,

    runs_that_never_answer_end_the_refresh_with_the_last_windows = function()
        local world, reading, list_known_window_ids = start_world_with_unseen_window()
        local inventory = window_inventory.new()
        refresh_and_count(world, inventory, list_known_window_ids)
        -- The periodic refresh of the controller may take some of the runs that never answer too.
        world.hung_server_list_count = 10
        local calls = 0
        window_inventory.refresh(inventory, list_known_window_ids, function()
            calls = calls + 1
        end)
        world.advance(HUNG_REFRESH_SECONDS)
        world.hung_server_list_count = 0
        expect.equal(calls, 1)
        expect.equal(world.terminated_server_list_count >= 3, true)
        expect.equal(inventory.is_refreshing, false)
        expect.equal(inventory.has_list, false)
        expect.equal(inventory.failed_refresh_count, 1)
        expect.equal(list_inventory_ids(inventory), { reading.id })
        local later_calls = refresh_and_count(world, inventory, list_known_window_ids)
        expect.equal(later_calls, 1)
        expect.equal(inventory.has_list, true)
        -- The count keeps the failed refresh after a refresh that took its list.
        expect.equal(inventory.failed_refresh_count, 1)
        expect.equal(world.list_held_cycles(), {})
    end,

    a_waiting_call_that_raises_leaves_the_other_calls_and_the_next_refresh = function()
        local world, _, list_known_window_ids = start_world_with_unseen_window()
        local inventory = window_inventory.new()
        local calls = {}
        window_inventory.refresh(inventory, list_known_window_ids, function()
            error("the call failed")
        end)
        window_inventory.refresh(inventory, list_known_window_ids, function()
            table.insert(calls, "second")
        end)
        window_inventory.refresh_from_now(inventory, list_known_window_ids, function()
            table.insert(calls, "later")
        end)
        world.advance(REFRESH_SECONDS)
        expect.equal(calls, { "second", "later" })
        expect.equal(inventory.is_refreshing, false)
        local has_logged = false
        for _, line in ipairs(world.log_lines) do
            if line:find("a call that waited for the list of windows failed", 1, true) then
                has_logged = true
            end
        end
        expect.equal(has_logged, true)
    end,

    a_task_that_cannot_be_created_ends_the_refresh = function()
        local world, _, list_known_window_ids = start_world_with_unseen_window()
        world.is_server_task_creation_failing = true
        local inventory = window_inventory.new()
        local calls = refresh_and_count(world, inventory, list_known_window_ids)
        expect.equal(calls, 1)
        expect.equal(inventory.is_refreshing, false)
        expect.equal(inventory.has_list, false)
        expect.equal(inventory.failed_refresh_count, 1)
        world.is_server_task_creation_failing = false
        expect.equal(refresh_and_count(world, inventory, list_known_window_ids), 1)
        expect.equal(inventory.has_list, true)
        expect.equal(inventory.failed_refresh_count, 1)
    end,

    a_refresh_stuck_past_its_limit_is_given_up_by_the_next_call = function()
        local world, reading, list_known_window_ids = start_world_with_unseen_window()
        world.hung_server_list_count = 1
        local inventory = window_inventory.new()
        local calls = {}
        window_inventory.refresh(inventory, list_known_window_ids, function()
            table.insert(calls, "stuck")
        end)
        -- The deadline of the run goes, as a timer that Hammerspoon lost.
        local run = expect.present(inventory.run, "the run of the script")
        retained_timers.stop(run.deadline_timer)
        world.advance(HUNG_REFRESH_SECONDS + 1)
        expect.equal(calls, {})
        expect.equal(inventory.is_refreshing, true)
        window_inventory.refresh_from_now(inventory, list_known_window_ids, function()
            table.insert(calls, "next")
        end)
        expect.equal(calls, { "stuck" })
        expect.equal(world.terminated_server_list_count, 1)
        world.advance(REFRESH_SECONDS)
        expect.equal(calls, { "stuck", "next" })
        expect.equal(inventory.is_refreshing, false)
        expect.equal(list_inventory_ids(inventory), { reading.id })
    end,
}
