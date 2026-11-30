-- command line interface
require("hs.ipc")

-- scrolling window manager
PaperWM = hs.loadSpoon("PaperWM")
PaperWM:bindHotkeys({
	focus_left = { { "alt" }, "h" },
	focus_right = { { "alt" }, "l" },
	focus_up = { { "alt" }, "k" },
	focus_down = { { "alt" }, "j" },

	swap_left = { { "alt", "shift" }, "h" },
	swap_right = { { "alt", "shift" }, "l" },
	swap_up = { { "alt", "shift" }, "k" },
	swap_down = { { "alt", "shift" }, "j" },

	move_window_1 = { { "alt", "shift" }, "1" },
	move_window_2 = { { "alt", "shift" }, "2" },
	move_window_3 = { { "alt", "shift" }, "3" },
	move_window_4 = { { "alt", "shift" }, "4" },
	move_window_5 = { { "alt", "shift" }, "5" },
	move_window_6 = { { "alt", "shift" }, "6" },
	move_window_7 = { { "alt", "shift" }, "7" },
	move_window_8 = { { "alt", "shift" }, "8" },
	move_window_9 = { { "alt", "shift" }, "9" },

	increase_width = { { "alt", "ctrl" }, "l" },
	decrease_width = { { "alt", "ctrl" }, "h" },

	toggle_floating = { { "alt" }, "d" },
})
-- Window Sweaters draws 8pt borders outside each window, so pad every side by 8
PaperWM.window_gap = { top = 8, bottom = 28, left = 28, right = 28 }
PaperWM.swipe_fingers = 3
PaperWM.swipe_gain = 2.0
PaperWM:start()

-- Some apps register with macOS under pid -1, so hs.window.filter (and
-- therefore PaperWM) never sees their windows. Watch their real processes
-- through the accessibility API and forward their window events to PaperWM.
-- To cover another app, add the name of its main process to `apps`.
Pidless = { apps = { "Orion", "Discord" }, observers = {}, windows = {} }

function Pidless.handle(window, event)
	PaperWM.events.windowEventHandler(window, event, PaperWM)
end

function Pidless.track(pid, element)
	local window = element and element:asHSWindow()
	-- skip helper windows like Orion's 1x1 "Orion Preview", which PaperWM won't tile
	if not window or not window:isStandard() or not window:isMaximizable() or Pidless.windows[window:id()] then
		return
	end
	Pidless.windows[window:id()] = { pid = pid, window = window, element = element }
	Pidless.handle(window, "windowVisible")
end

function Pidless.untrack(id)
	local tracked = Pidless.windows[id]
	if tracked then
		Pidless.windows[id] = nil
		Pidless.handle(tracked.window, "windowNotVisible")
	end
end

function Pidless.focus(element)
	local window = element and element:asHSWindow()
	if window and Pidless.windows[window:id()] then
		Pidless.handle(window, "windowFocused")
	end
end

function Pidless.watch(name, pid)
	if Pidless.observers[pid] then
		return
	end
	local app = hs.axuielement.applicationElementForPID(pid)
	if not app then
		return
	end
	local observer = hs.axuielement.observer.new(pid)
	observer:callback(function(_, element, notification)
		if notification == "AXWindowCreated" or notification == "AXWindowDeminiaturized" then
			Pidless.track(pid, element)
		elseif notification == "AXFocusedWindowChanged" then
			Pidless.focus(element)
		elseif notification == "AXUIElementDestroyed" or notification == "AXWindowMiniaturized" then
			-- destroyed elements can't be queried, so drop every window that went away
			for id, tracked in pairs(Pidless.windows) do
				if tracked.pid == pid and (not tracked.element:isValid() or tracked.window:isMinimized()) then
					Pidless.untrack(id)
				end
			end
		end
	end)
	observer:addWatcher(app, "AXWindowCreated")
	observer:addWatcher(app, "AXFocusedWindowChanged")
	observer:addWatcher(app, "AXUIElementDestroyed")
	observer:addWatcher(app, "AXWindowMiniaturized")
	observer:addWatcher(app, "AXWindowDeminiaturized")
	observer:start()
	Pidless.observers[pid] = { name = name, observer = observer }

	for _, element in ipairs(app:attributeValue("AXWindows") or {}) do
		Pidless.track(pid, element)
	end
end

-- start watching new processes of the named app and drop ones that have exited
function Pidless.scan(name)
	local running = {}
	local output = hs.execute("/usr/bin/pgrep -x '" .. name .. "'") or ""
	for pid in output:gmatch("%d+") do
		pid = tonumber(pid)
		running[pid] = true
		Pidless.watch(name, pid)
	end
	for pid, watched in pairs(Pidless.observers) do
		if watched.name == name and not running[pid] then
			watched.observer:stop()
			Pidless.observers[pid] = nil
			for id, tracked in pairs(Pidless.windows) do
				if tracked.pid == pid then
					Pidless.untrack(id)
				end
			end
		end
	end
end

-- hs.window:focus() and hs.window.focusedWindow() also go through the pid -1
-- application, so route them through the app's real process instead
local window_mt = hs.getObjectMetatable("hs.window")
local focus = window_mt.focus
function window_mt.focus(window)
	local tracked = Pidless.windows[window:id()]
	if not tracked then
		return focus(window)
	end
	window:becomeMain()
	hs.axuielement.applicationElementForPID(tracked.pid):setAttributeValue("AXFrontmost", true)
	return window
end

local focusedWindow = hs.window.focusedWindow
function hs.window.focusedWindow()
	for pid in pairs(Pidless.observers) do
		local app = hs.axuielement.applicationElementForPID(pid)
		if app and app:attributeValue("AXFrontmost") then
			local element = app:attributeValue("AXFocusedWindow")
			local window = element and element:asHSWindow()
			if window then
				return window
			end
		end
	end
	return focusedWindow()
end

local watched_apps = {}
for _, name in ipairs(Pidless.apps) do
	watched_apps[name] = true
end

Pidless.app_watcher = hs.application.watcher.new(function(name, event)
	if not watched_apps[name] then
		return
	end
	if event == hs.application.watcher.launched or event == hs.application.watcher.terminated then
		-- give the new process time to create its first window
		hs.timer.doAfter(1, function()
			Pidless.scan(name)
		end)
	elseif event == hs.application.watcher.activated then
		Pidless.scan(name)
		for pid, watched in pairs(Pidless.observers) do
			if watched.name == name then
				local app = hs.axuielement.applicationElementForPID(pid)
				Pidless.focus(app and app:attributeValue("AXFocusedWindow"))
			end
		end
	end
end)
Pidless.app_watcher:start()
for _, name in ipairs(Pidless.apps) do
	Pidless.scan(name)
end

-- other window management hotkeys
for i = 1, 9 do
	hs.hotkey.bind({ "alt" }, tostring(i), function()
		local cmd = "/Applications/InstantSpaceSwitcher.app/Contents/MacOS/ISSCli index " .. tostring(i)
		os.execute(cmd)
	end)
end

-- app hotkeys
hs.hotkey.bind({ "alt" }, "e", function()
	hs.application.launchOrFocus("Finder")
end)

-- play video with clipboard content
hs.hotkey.bind({ "alt" }, "v", function()
	local url = hs.pasteboard.getContents()
	if not url then
		return
	end
	-- single-quote for the shell, so & ; $ etc. in the url are passed through as-is
	local cmd = "/Users/ella/Code/sh/mpv/play.sh '" .. url:gsub("'", "'\\''") .. "' &"
	os.execute(cmd)
end)

-- reload config
hs.hotkey.bind({ "alt" }, "r", function()
	if PaperWM then
		PaperWM:stop()
	end
	hs.reload()
end)
hs.alert.show("Reloaded Hammerspoon config!")
