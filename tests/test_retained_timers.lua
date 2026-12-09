local expect = require("tests.expect")
local fake_hammerspoon = require("tests.fake_hammerspoon")
local fake_worlds = require("tests.fake_worlds")
local retained_timers = require("desktop_manager.macos.retained_timers")

---@return table world
local function start_world()
    return fake_hammerspoon.install({
        screens = { fake_worlds.build_builtin_screen() },
        displays = { { uuid = "BUILTIN-UUID", space_ids = { 3 }, active_space_id = 3 } },
        applications = {},
        windows = {},
    })
end

return {
    a_timer_that_has_fired_leaves_its_callback_free_of_it = function()
        local world = start_world()
        local has_fired = false
        retained_timers.after(1, function()
            has_fired = true
        end)
        world.advance(2)
        expect.equal(has_fired, true)
        expect.equal(world.list_held_cycles(), {})
    end,

    a_timer_that_has_stopped_leaves_its_callback_free_of_it = function()
        local world = start_world()
        local has_fired = false
        local timer = retained_timers.after(1, function()
            has_fired = true
        end)
        retained_timers.stop(timer)
        world.advance(2)
        expect.equal(has_fired, false)
        expect.equal(world.list_held_cycles(), {})
    end,

    a_repeating_timer_that_its_callback_stopped_leaves_its_callback_free_of_it = function()
        local world = start_world()
        local call_count = 0
        retained_timers.every(1, function(stop_timer)
            call_count = call_count + 1
            if call_count == 2 then
                stop_timer()
            end
        end)
        world.advance(5)
        expect.equal(call_count, 2)
        expect.equal(world.list_held_cycles(), {})
    end,

    a_running_timer_is_kept_until_it_fires = function()
        local world = start_world()
        local has_fired = false
        local running_before = retained_timers.count_running()
        retained_timers.after(1, function()
            has_fired = true
        end)
        collectgarbage()
        collectgarbage()
        expect.equal(retained_timers.count_running(), running_before + 1)
        world.advance(2)
        expect.equal(has_fired, true)
        expect.equal(retained_timers.count_running(), running_before)
    end,
}
