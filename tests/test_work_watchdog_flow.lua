local controller_world = require("tests.controller_world")
local deep_copy = require("desktop_manager.core.deep_copy")
local expect = require("tests.expect")
local fake_hammerspoon = require("tests.fake_hammerspoon")
local fake_worlds = require("tests.fake_worlds")
local mission_control_desktops = require("desktop_manager.macos.mission_control_desktops")
local profile_state = require("desktop_manager.core.profile_state")
local work_watchdog = require("desktop_manager.macos.work_watchdog")

---Makes Mission Control ignore every press on a thumbnail, and the press wait 200 seconds for its
---desktop, so that a press keeps Mission Control open until the watchdog stops it.
---@param world table
---@param controller ProfileController
local function make_presses_hang(world, controller)
    world.ignores_desktop_presses = true
    controller.settings.timing.desktop_show_timeout_seconds = 200
end

---Makes the next read of the desktops fail once Mission Control opens, so that the step that runs
---then raises.
---@param world table
local function fail_a_desktop_read_once_mission_control_opens(world)
    world.on_mission_control_open = function()
        world.on_mission_control_open = nil
        world.desktop_read_error_count = 1
    end
end

---@param world table
---@param text string
---@return boolean whether a line of the console holds the text
local function has_log_line(world, text)
    for _, line in ipairs(world.log_lines) do
        if line:find(text, 1, true) then
            return true
        end
    end
    return false
end

---@param controller ProfileController
---@return boolean whether the records of the built-in display alone are held
local function is_held(controller)
    return profile_state.is_configuration_unrestored(
        controller.state,
        controller_world.MONITOR_CONFIGURATION_KEY
    )
end

---@param controller ProfileController
---@return number the left edge of the recorded frame of window 42, as a fraction of the screen
local function read_recorded_x(controller)
    local record =
        expect.present(controller_world.find_record(controller, 1, 42), "the record of window 42")
    return expect.present(record.unit_frame, "the frame of window 42 in the record").x
end

---@param world table
---@param text string
---@return integer how many busy messages with the text showed
local function count_busy_messages(world, text)
    local count = 0
    for _, shown in ipairs(controller_world.read_busy_messages(world)) do
        if shown == text then
            count = count + 1
        end
    end
    return count
end

---A world in which profile 1 has recorded the built-in display, and the restore after a change of
---the size of the screen waits for a list of windows whose callback raises, until the watchdog
---stops it 90 seconds after its start.
---The desktops stay unreadable after the stop.
---@return table world
---@return ProfileController controller
local function stop_a_restore()
    local world, controller = controller_world.start_world()
    world.hotkeys["1"]()
    world.advance(controller_world.SETTLE_SECONDS)
    world.advance(controller_world.AFTER_THE_MINUTE_UPDATE_SECONDS)
    world.swallows_timer_errors = true
    world.screens[1].frame = { x = 0, y = 25, w = 1512, h = 957 }
    world.screen_watchers[1]()
    world.advance(3.1)
    expect.equal(controller.is_switch_or_restore_running, true)
    world.desktop_read_error = "macOS stopped answering"
    world.advance(90)
    expect.equal(controller.is_switch_or_restore_running, false)
    return world, controller
end

local FIRST_STOP_MESSAGE = "Desktop Manager stopped arranging Profile 1 for built-in, which did"
    .. " not finish within 90 seconds, and arranges it again"
local GIVE_UP_MESSAGE = "Desktop Manager keeps the record of built-in as it was, because"
    .. " arranging Profile 1 did not finish 3 times. Save layout of “Profile 1” now and end the"
    .. " hold records the windows as they are."
local PRESS_STOP_MESSAGE = "Desktop Manager stopped a switch that did not finish within 90"
    .. " seconds (1 problems in the Hammerspoon console)"
local HELD_SAVE_TITLE = "Save layout of “Profile 1” now and end the hold"

return {
    a_switch_that_the_watchdog_stopped_removes_no_desktop = function()
        local timing = fake_worlds.create_default_timing()
        timing.busy_watchdog_seconds = 0.5
        local world, controller = controller_world.start_world({ timing = timing })
        world.hotkeys["1"]()
        world.advance(controller_world.SETTLE_SECONDS)
        world.hotkeys["2"]()
        world.advance(controller_world.SETTLE_SECONDS)
        world.displays[1].space_ids = { 3, 14, 64, 98, 99 }
        world.advance(controller_world.AFTER_THE_MINUTE_UPDATE_SECONDS)
        world.mission_control_actions = {}
        world.hotkeys["1"]()
        world.advance(controller_world.SETTLE_SECONDS)
        -- The arrangements that follow stop after 0.5 seconds too, and the middle one is logged.
        expect.equal(world.notifications, {
            "Desktop Manager stopped arranging Profile 1 for built-in, which did not finish"
                .. " within 0.5 seconds, and arranges it again",
        })
        expect.equal(world.mission_control_actions, {})
        expect.equal(world.displays[1].space_ids, { 3, 14, 64, 98, 99 })
        expect.equal(world.is_mission_control_open, false)
        expect.equal(controller.is_switch_or_restore_running, false)
        expect.equal(is_held(controller), true)
    end,

    a_step_that_raises_while_mission_control_shows_closes_it_and_holds_the_record = function()
        local world, controller = controller_world.start_world()
        world.displays[1].active_space_id = 14
        world.hotkeys["1"]()
        world.advance(controller_world.SETTLE_SECONDS)
        world.hotkeys["2"]()
        world.advance(controller_world.SETTLE_SECONDS)
        world.displays[1].active_space_id = 3
        world.swallows_timer_errors = true
        fail_a_desktop_read_once_mission_control_opens(world)
        world.hotkeys["1"]()
        world.advance(2)
        expect.equal(world.desktop_read_error_count, 0)
        expect.equal(world.timer_errors, {})
        expect.equal(world.is_mission_control_open, false)
        expect.equal(controller.is_switch_or_restore_running, false)
        expect.equal(is_held(controller), true)
        expect.equal(#world.notifications, 2)
        expect.present(
            world.notifications[2]:find("^A step in Mission Control failed: "),
            "the failure of the step in the notification"
        )
        expect.equal(
            world.notifications[1],
            "Desktop Manager stopped arranging Profile 1 for built-in, whose step failed with an"
                .. " error, and arranges it again"
        )
        world.advance(controller_world.SETTLE_SECONDS)
        expect.equal(controller.is_switch_or_restore_running, false)
        expect.equal(is_held(controller), false)
        expect.equal(controller.unfinished_count, 0)
        expect.equal(#world.notifications, 2)
    end,

    the_watchdog_closes_mission_control_that_a_press_keeps_open = function()
        local world, controller = controller_world.start_world()
        world.displays[1].active_space_id = 14
        world.hotkeys["1"]()
        world.advance(controller_world.SETTLE_SECONDS)
        world.hotkeys["2"]()
        world.advance(controller_world.SETTLE_SECONDS)
        world.displays[1].active_space_id = 3
        make_presses_hang(world, controller)
        world.hotkeys["1"]()
        world.advance(5)
        expect.equal(world.is_mission_control_open, true)
        world.ignores_desktop_presses = false
        world.advance(86)
        expect.equal(world.is_mission_control_open, false)
        expect.equal(controller.is_switch_or_restore_running, false)
        expect.equal(world.notifications, { FIRST_STOP_MESSAGE })
        world.advance(controller_world.SETTLE_SECONDS)
        expect.equal(world.is_mission_control_open, false)
        expect.equal(is_held(controller), false)
    end,

    a_stopped_restore_is_arranged_again_and_ends_the_hold = function()
        local world, controller = stop_a_restore()
        world.desktop_read_error = nil
        expect.equal(has_log_line(world, "a call that waited for the list of windows failed"), true)
        expect.equal(is_held(controller), true)
        expect.equal(world.notifications, { FIRST_STOP_MESSAGE })
        expect.equal(world.menubar_title, "◧ 1 held")
        world.advance(controller_world.SETTLE_SECONDS)
        expect.equal(is_held(controller), false)
        expect.equal(controller.unfinished_count, 0)
        expect.equal(controller.are_saves_suspended, false)
        expect.equal(world.menubar_title, "◧ 1")
        expect.equal(world.notifications, { FIRST_STOP_MESSAGE })
        controller_world.expect_frame_near(
            world.windows[42].frame,
            { x = 756, y = 25, w = 756, h = 957 }
        )
    end,

    a_restore_stopped_three_times_holds_the_record_and_says_so = function()
        local world, controller = stop_a_restore()
        -- The desktops stay unreadable, so each later arrangement fails at its start.
        world.advance(40)
        world.desktop_read_error = nil
        expect.equal(world.notifications, { FIRST_STOP_MESSAGE, GIVE_UP_MESSAGE })
        expect.equal(is_held(controller), true)
        expect.equal(world.menubar_title, "◧ 1 held")
        expect.equal(
            world.menubar_tooltip,
            "Profile 1 keeps the record of built-in as it was, because an arrangement did not"
                .. " finish, and “"
                .. HELD_SAVE_TITLE
                .. "” records the windows as they are"
        )
        local x_before = read_recorded_x(controller)
        world.windows[42].frame = { x = 100, y = 125, w = 600, h = 500 }
        world.advance(200)
        expect.equal(world.notifications, { FIRST_STOP_MESSAGE, GIVE_UP_MESSAGE })
        expect.equal(controller.is_switch_or_restore_running, false)
        expect.equal(read_recorded_x(controller), x_before)
        expect.equal(world.windows[42].frame.x, 100)
        controller_world.find_menu_item(world, HELD_SAVE_TITLE).fn()
        expect.equal(is_held(controller), false)
        expect.equal(world.menubar_title, "◧ 1")
        expect.equal(math.abs(read_recorded_x(controller) - 100 / 1512) < 0.001, true)
        world.windows[42].frame = { x = 200, y = 125, w = 600, h = 500 }
        world.advance(controller_world.AFTER_THE_MINUTE_UPDATE_SECONDS)
        expect.equal(math.abs(read_recorded_x(controller) - 200 / 1512) < 0.001, true)
    end,

    the_watchdog_holds_the_record_after_a_restore_that_raised = function()
        local world, controller = stop_a_restore()
        world.advance(40)
        world.desktop_read_error = nil
        expect.equal(controller.are_saves_suspended, false)
        local x_before = read_recorded_x(controller)
        world.windows[42].frame = { x = 100, y = 125, w = 600, h = 500 }
        world.advance(controller_world.AFTER_THE_MINUTE_UPDATE_SECONDS)
        expect.equal(read_recorded_x(controller), x_before)
        controller:save_arrangement_now()
        expect.equal(math.abs(read_recorded_x(controller) - 100 / 1512) < 0.001, true)
    end,

    a_switch_during_the_wait_ends_the_hold_without_a_second_restore = function()
        local world, controller = stop_a_restore()
        world.desktop_read_error = nil
        local restore_text = "Arranging Profile 1 for built-in… please wait"
        local restore_count = count_busy_messages(world, restore_text)
        local x_before = read_recorded_x(controller)
        -- The capture before the switch leaves the held record of profile 1 alone.
        world.windows[42].frame = { x = 100, y = 125, w = 600, h = 500 }
        world.hotkeys["2"]()
        world.advance(controller_world.SETTLE_SECONDS)
        expect.equal(controller.state.active_profile_number, 2)
        expect.equal(is_held(controller), false)
        expect.equal(count_busy_messages(world, restore_text), restore_count)
        expect.equal(controller.recovery_timer, nil)
        expect.equal(read_recorded_x(controller), x_before)
    end,

    a_deactivation_during_the_wait_leaves_the_held_record_alone = function()
        local world, controller = stop_a_restore()
        world.desktop_read_error = nil
        local x_before = read_recorded_x(controller)
        world.windows[42].frame = { x = 100, y = 125, w = 600, h = 500 }
        controller:deactivate_profile()
        expect.equal(controller.state.active_profile_number, nil)
        expect.equal(controller.recovery_timer, nil)
        expect.equal(read_recorded_x(controller), x_before)
        expect.equal(is_held(controller), true)
    end,

    a_switch_that_runs_shows_no_hold_in_the_menu = function()
        local world, controller = controller_world.start_world()
        world.hotkeys["1"]()
        world.advance(controller_world.SETTLE_SECONDS)
        world.hotkeys["2"]()
        world.advance(controller_world.SETTLE_SECONDS)
        world.hotkeys["1"]()
        -- The switch marks its configuration at its start, and the menu draws again once the
        -- profile is active, while the switch still runs.
        for _ = 1, 100 do
            if controller.state.active_profile_number == 1 then
                break
            end
            world.advance(0.05)
        end
        expect.equal(controller.is_switch_or_restore_running, true)
        expect.equal(is_held(controller), true)
        expect.equal(world.menubar_title, "◧ 1")
        expect.equal(world.menubar_tooltip, "Profile 1")
        controller_world.find_menu_item(world, "Save layout of “Profile 1” now")
        world.advance(controller_world.SETTLE_SECONDS)
        expect.equal(controller.is_switch_or_restore_running, false)
        expect.equal(is_held(controller), false)
    end,

    a_stopped_switch_arranges_the_active_profile_again = function()
        local world, controller = controller_world.start_world()
        world.hotkeys["1"]()
        world.advance(controller_world.SETTLE_SECONDS)
        world.hotkeys["2"]()
        world.advance(controller_world.SETTLE_SECONDS)
        world.swallows_timer_errors = true
        world.hotkeys["1"]()
        world.desktop_read_error = "macOS stopped answering"
        world.advance(91)
        world.desktop_read_error = nil
        expect.equal(is_held(controller), true)
        world.advance(controller_world.SETTLE_SECONDS)
        expect.equal(is_held(controller), false)
        local number = expect.present(controller.state.active_profile_number, "the active profile")
        local shown = controller_world.read_busy_messages(world)
        expect.equal(
            shown[#shown],
            string.format("Arranging Profile %d for built-in… please wait", number)
        )
        expect.equal(#world.notifications, 1)
    end,

    a_restore_step_that_raises_keeps_the_hold_and_retries = function()
        local world, controller = controller_world.start_world()
        world.hotkeys["1"]()
        world.advance(controller_world.SETTLE_SECONDS)
        world.advance(controller_world.AFTER_THE_MINUTE_UPDATE_SECONDS)
        world.frame_error_count = 1
        world.screens[1].frame = { x = 0, y = 25, w = 1512, h = 957 }
        world.screen_watchers[1]()
        for _ = 1, 100 do
            if world.frame_error_count == 0 then
                break
            end
            world.advance(0.1)
        end
        expect.equal(world.frame_error_count, 0)
        -- The restore goes on with the desktops after the step that raised, and then ends.
        for _ = 1, 100 do
            if not controller.is_switch_or_restore_running then
                break
            end
            world.advance(0.1)
        end
        expect.equal(controller.is_switch_or_restore_running, false)
        expect.equal(is_held(controller), true)
        expect.equal(
            world.notifications[1],
            "Desktop Manager stopped arranging Profile 1 for built-in, whose step failed with an"
                .. " error, and arranges it again"
        )
        world.advance(controller_world.SETTLE_SECONDS)
        expect.equal(is_held(controller), false)
        controller_world.expect_frame_near(
            world.windows[42].frame,
            { x = 756, y = 25, w = 756, h = 957 }
        )
    end,

    a_watchdog_stop_whose_calls_raise_still_ends_the_work = function()
        -- The module is read as a plain table, so that the test can put a failing stop in place.
        local desktops_module = mission_control_desktops --[[@as table]]
        local stop_openings = desktops_module.stop_openings
        desktops_module.stop_openings = function()
            error("macOS reported no screen")
        end
        local is_done, failure = pcall(function()
            local world, controller = stop_a_restore()
            desktops_module.stop_openings = stop_openings
            world.desktop_read_error = nil
            expect.equal(has_log_line(world, "closing Mission Control failed"), true)
            expect.equal(controller.is_press_running, false)
            expect.equal(controller.are_saves_suspended, false)
            expect.equal(is_held(controller), true)
            expect.equal(world.notifications, { FIRST_STOP_MESSAGE })
        end)
        desktops_module.stop_openings = stop_openings
        if not is_done then
            error(failure, 0)
        end
    end,

    a_stop_that_raises_is_logged_and_the_watchdog_stops_later_work = function()
        local world = fake_hammerspoon.install({
            screens = { fake_worlds.build_builtin_screen() },
            displays = { { uuid = "BUILTIN-UUID", space_ids = { 3 }, active_space_id = 3 } },
            applications = {},
            windows = {},
        })
        local timing = fake_worlds.create_default_timing()
        timing.busy_watchdog_seconds = 1
        local stop_count = 0
        local watchdog = work_watchdog.new(timing, function()
            stop_count = stop_count + 1
            if stop_count == 1 then
                error("macOS reported no screen")
            end
        end, _G.hs.logger.new("watchdog", "info"))
        local first_number = watchdog:start()
        world.advance(2)
        expect.equal(stop_count, 1)
        expect.equal(watchdog:stop(first_number), false)
        expect.equal(has_log_line(world, "the watchdog could not end the stopped work"), true)
        watchdog:start()
        world.advance(2)
        expect.equal(stop_count, 2)
        expect.equal(world.list_held_cycles(), {})
    end,

    the_watchdog_ends_a_press_that_never_called_back = function()
        local world, controller = controller_world.start_world()
        world.hotkeys["1"]()
        world.advance(controller_world.SETTLE_SECONDS)
        make_presses_hang(world, controller)
        world.app_hotkeys["2"]()
        world.advance(5)
        expect.equal(controller.is_press_running, true)
        world.ignores_desktop_presses = false
        world.advance(90)
        expect.equal(controller.is_press_running, false)
        expect.equal(world.is_mission_control_open, false)
        expect.equal(world.notifications, { PRESS_STOP_MESSAGE })
        local _, visible_count = controller_world.read_busy_messages(world)
        expect.equal(visible_count, 0)
    end,

    a_stopped_press_is_not_retried = function()
        local world, controller = controller_world.start_world()
        world.hotkeys["1"]()
        world.advance(controller_world.SETTLE_SECONDS)
        make_presses_hang(world, controller)
        world.app_hotkeys["2"]()
        world.advance(5)
        world.ignores_desktop_presses = false
        world.advance(90)
        expect.equal(controller.recovery_timer, nil)
        expect.equal(is_held(controller), false)
        expect.equal(controller.unfinished_count, 0)
        world.advance(controller_world.SETTLE_SECONDS)
        expect.equal(world.notifications, { PRESS_STOP_MESSAGE })
    end,

    the_arrangement_again_waits_for_a_press_that_runs = function()
        local world, controller = stop_a_restore()
        world.desktop_read_error = nil
        local restore_text = "Arranging Profile 1 for built-in… please wait"
        local restore_count = count_busy_messages(world, restore_text)
        make_presses_hang(world, controller)
        world.app_hotkeys["2"]()
        expect.equal(controller.is_press_running, true)
        world.advance(controller_world.SETTLE_SECONDS)
        expect.equal(controller.is_press_running, true)
        expect.equal(controller.is_switch_or_restore_running, false)
        expect.equal(count_busy_messages(world, restore_text), restore_count)
        expect.equal(is_held(controller), true)
        world.ignores_desktop_presses = false
        -- The watchdog stops the press 90 seconds after its start, and the arrangement follows.
        world.advance(60)
        expect.equal(controller.is_press_running, false)
        world.advance(controller_world.SETTLE_SECONDS)
        expect.equal(count_busy_messages(world, restore_text), restore_count + 1)
        expect.equal(is_held(controller), false)
    end,

    a_stop_while_the_monitors_settle_leaves_the_arrangement_to_their_restore = function()
        local world, controller = controller_world.start_world()
        world.hotkeys["1"]()
        world.advance(controller_world.SETTLE_SECONDS)
        world.advance(controller_world.AFTER_THE_MINUTE_UPDATE_SECONDS)
        world.swallows_timer_errors = true
        world.screens[1].frame = { x = 0, y = 25, w = 1512, h = 957 }
        world.screen_watchers[1]()
        world.advance(3.1)
        expect.equal(controller.is_switch_or_restore_running, true)
        world.desktop_read_error = "macOS stopped answering"
        world.screens[1].frame = { x = 0, y = 25, w = 1512, h = 900 }
        world.screen_watchers[1]()
        for _ = 1, 2000 do
            if not controller.is_switch_or_restore_running then
                break
            end
            world.advance(0.05)
        end
        expect.equal(controller.is_switch_or_restore_running, false)
        expect.equal(controller.screen_timer ~= nil, true)
        expect.equal(controller.recovery_timer, nil)
        world.desktop_read_error = nil
        local restore_text = "Arranging Profile 1 for built-in… please wait"
        local restore_count = count_busy_messages(world, restore_text)
        world.advance(controller_world.SETTLE_SECONDS)
        expect.equal(count_busy_messages(world, restore_text), restore_count + 1)
        expect.equal(is_held(controller), false)
        expect.equal(world.notifications, { FIRST_STOP_MESSAGE })
    end,

    a_held_record_after_a_reload_is_arranged_again_at_start = function()
        local recorded = controller_world.start_world()
        recorded.hotkeys["1"]()
        recorded.advance(controller_world.SETTLE_SECONDS)
        recorded.advance(controller_world.AFTER_THE_MINUTE_UPDATE_SECONDS)
        local saved = profile_state.with_configuration_unrestored(
            recorded.saved_json,
            controller_world.MONITOR_CONFIGURATION_KEY
        )
        local world, controller = controller_world.start_world(nil, saved)
        expect.equal(is_held(controller), true)
        expect.equal(world.menubar_title, "◧ 1 held")
        world.windows[42].frame = { x = 100, y = 125, w = 600, h = 500 }
        world.advance(controller_world.SETTLE_SECONDS)
        expect.equal(is_held(controller), false)
        expect.equal(world.menubar_title, "◧ 1")
        controller_world.expect_frame_near(
            world.windows[42].frame,
            { x = 720, y = 25, w = 720, h = 875 }
        )
    end,

    a_reload_during_a_restore_keeps_the_record_and_restores = function()
        local recorded, recording_controller = controller_world.start_world()
        recorded.hotkeys["1"]()
        recorded.advance(controller_world.SETTLE_SECONDS)
        recorded.advance(controller_world.AFTER_THE_MINUTE_UPDATE_SECONDS)
        recorded.screens[1].frame = { x = 0, y = 25, w = 1512, h = 957 }
        recorded.screen_watchers[1]()
        recorded.advance(3.1)
        expect.equal(recording_controller.is_switch_or_restore_running, true)
        expect.equal(recorded.saved_json.unrestored_configuration_keys, { "built-in" })
        local saved = deep_copy.copy(recorded.saved_json)
        local world, controller = controller_world.start_world(nil, saved)
        expect.equal(is_held(controller), true)
        expect.equal(controller.state.profiles["1"], saved.profiles["1"])
        world.advance(controller_world.SETTLE_SECONDS)
        expect.equal(is_held(controller), false)
        expect.equal(world.notifications, {})
    end,

    a_stop_while_no_profile_is_active_holds_the_record_and_names_the_way_out = function()
        local world, controller = controller_world.start_world()
        world.advance(controller_world.SETTLE_SECONDS)
        -- The watchdog stopped the switch to profile 2 before it made the profile active.
        controller:handle_unfinished_work(
            controller_world.MONITOR_CONFIGURATION_KEY,
            "which did not finish within 90 seconds",
            2
        )
        expect.equal(world.notifications, {
            "Desktop Manager stopped arranging Profile 2 for built-in, which did not finish within"
                .. " 90 seconds. The record of built-in stays as it was until a switch under it"
                .. " ends, or Save layout now and end the hold records the windows as they are.",
        })
        expect.equal(controller.recovery_timer, nil)
        expect.equal(is_held(controller), true)
        expect.equal(world.menubar_title, "◧ held")
        world.advance(controller_world.AFTER_THE_MINUTE_UPDATE_SECONDS)
        expect.equal(#world.notifications, 1)
        controller_world.find_menu_item(world, "Save layout now and end the hold").fn()
        expect.equal(is_held(controller), false)
        expect.equal(world.menubar_title, "◧")
    end,

    a_stop_while_the_active_profile_is_paused_arranges_nothing_again = function()
        local recorded = controller_world.start_world()
        recorded.hotkeys["1"]()
        recorded.advance(controller_world.SETTLE_SECONDS)
        recorded.advance(controller_world.AFTER_THE_MINUTE_UPDATE_SECONDS)
        local world, controller = controller_world.start_world(nil, recorded.saved_json, {
            seconds_since_macos_start = 60,
            macos_start_time = 1729586400,
        })
        expect.equal(controller.state.is_active_profile_paused, true)
        controller:handle_unfinished_work(
            controller_world.MONITOR_CONFIGURATION_KEY,
            "which did not finish within 90 seconds",
            1
        )
        expect.equal(world.notifications, {
            "Desktop Manager stopped arranging Profile 1 for built-in, which did not finish within"
                .. " 90 seconds. The record of built-in stays as it was until a switch under it"
                .. " ends, or Save layout of “Profile 1” and end the pause records the windows as"
                .. " they are.",
        })
        expect.equal(controller.recovery_timer, nil)
    end,

    a_stopped_switch_to_another_profile_names_both_profiles = function()
        local world, controller = controller_world.start_world()
        world.hotkeys["1"]()
        world.advance(controller_world.SETTLE_SECONDS)
        controller:handle_unfinished_work(
            controller_world.MONITOR_CONFIGURATION_KEY,
            "which did not finish within 90 seconds",
            2
        )
        expect.equal(world.notifications, {
            "Desktop Manager stopped arranging Profile 2 for built-in, which did not finish within"
                .. " 90 seconds, and arranges Profile 1 again",
        })
        expect.equal(controller.recovery_timer ~= nil, true)
    end,

    a_reload_while_the_monitors_settle_waits_again_and_restores = function()
        local recorded, recording_controller = controller_world.start_world()
        recorded.hotkeys["1"]()
        recorded.advance(controller_world.SETTLE_SECONDS)
        recorded.advance(controller_world.AFTER_THE_MINUTE_UPDATE_SECONDS)
        recorded.screens[1].frame = { x = 0, y = 25, w = 1512, h = 957 }
        recorded.screen_watchers[1]()
        recorded.advance(1)
        expect.equal(recording_controller.is_switch_or_restore_running, false)
        expect.equal(recorded.saved_json.is_screen_wait_pending, true)
        local saved = deep_copy.copy(recorded.saved_json)
        local world, controller = controller_world.start_world(nil, saved)
        expect.equal(controller.are_saves_suspended, true)
        expect.equal(controller.screen_timer ~= nil, true)
        local x_before = read_recorded_x(controller)
        -- macOS moved the window during the change of the monitors.
        world.windows[42].frame = { x = 100, y = 125, w = 600, h = 500 }
        world.advance(controller_world.SETTLE_SECONDS)
        expect.equal(read_recorded_x(controller), x_before)
        expect.equal(controller.state.is_screen_wait_pending, false)
        expect.equal(world.saved_json.is_screen_wait_pending, false)
        controller_world.expect_frame_near(
            world.windows[42].frame,
            { x = 720, y = 25, w = 720, h = 875 }
        )
        expect.equal(world.notifications, {})
    end,

    a_pause_at_login_leaves_the_held_record_alone = function()
        local recorded = controller_world.start_world()
        recorded.hotkeys["1"]()
        recorded.advance(controller_world.SETTLE_SECONDS)
        recorded.advance(controller_world.AFTER_THE_MINUTE_UPDATE_SECONDS)
        local saved = profile_state.with_configuration_unrestored(
            recorded.saved_json,
            controller_world.MONITOR_CONFIGURATION_KEY
        )
        local world, controller = controller_world.start_world(nil, saved, {
            seconds_since_macos_start = 60,
            macos_start_time = 1729586400,
        })
        expect.equal(controller.state.is_active_profile_paused, true)
        world.advance(controller_world.SETTLE_SECONDS)
        expect.equal(
            count_busy_messages(world, "Arranging Profile 1 for built-in… please wait"),
            0
        )
        expect.equal(is_held(controller), true)
        expect.equal(world.menubar_title, "◧ 1 paused")
    end,
}
