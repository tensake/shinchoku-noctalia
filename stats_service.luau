local Config = require("./stats_config.luau")
local Summary = require("./stats_summary.luau")

local view, rawConfig, activeWindow, request
local nextRefresh = 0
local refreshSeconds = 300

local function publish(value)
  view = value
  noctalia.state.set("statsView", value)
end

local function fetch(settings, path, credential, callback)
  local options = {
    url = settings.url .. "/api/v1" .. path,
    method = "GET", headers = { Accept = "application/json" },
    follow_redirects = false,
  }
  if credential then
    options.basic_username = settings.username
    options.basic_password = credential
  end
  if not noctalia.http(options, callback) then callback({ ok = false, status = 0 }) end
end

local function httpError(response)
  if response.status == 401 then return "Shinchoku rejected the username or password.", true end
  if response.status == 403 then return "Shinchoku denied access. Check your account setup.", true end
  if not response.status or response.status == 0 then return "Could not reach Shinchoku." end
  return "Shinchoku returned HTTP " .. response.status .. "."
end

local function refresh(trigger)
  local now = math.floor(noctalia.nowMs() / 1000)
  if not trigger and now < nextRefresh then return end
  local settings, configError, raw = Config.read()
  local window = Summary.window(now)
  local sameWindow = activeWindow == window.to
  local sameConfig = rawConfig == raw
  if request and sameConfig and sameWindow then return end
  if trigger == "open" and sameConfig and sameWindow and now < nextRefresh - (refreshSeconds - 60) then return end
  if trigger ~= "manual" and sameConfig and view and view.authError then
    nextRefresh = now + refreshSeconds
    return
  end

  local previous = sameWindow and sameConfig and view and view.summary or nil
  rawConfig, activeWindow = raw, window.to
  request, nextRefresh = nil, now + refreshSeconds
  if not settings then
    publish({ status = configError and "error" or "setup", message = configError })
    return
  end

  local previousLanguage = previous and view.language
  local previousPrivate = previous and view.private
  local current = {}
  request = current
  publish({ status = "loading", summary = previous, language = previousLanguage, private = previousPrivate })

  local function fail(message, authError)
    if request ~= current then return end
    request = nil
    publish({ status = "error", message = message, authError = authError,
      summary = previous, language = previousLanguage, private = previousPrivate })
  end

  local function readStatistics(credential)
    fetch(settings, "/me", credential, function(response)
      if request ~= current then return end
      if not response.ok or response.status ~= 200 then return fail(httpError(response)) end
      local profile = noctalia.json.decode(response.body)
      if type(profile) ~= "table" or type(profile.language) ~= "string" then
        return fail("Unexpected account response from Shinchoku.")
      end
      if profile.must_change_password then return fail("Change your Shinchoku password in the web app.", true) end
      local language = settings.language ~= "" and settings.language or profile.language
      local path = "/metrics/daily?metric=vocabulary&language=" .. noctalia.string.urlEncode(language)
        .. "&from=" .. window.from .. "&to=" .. window.to
      fetch(settings, path, credential, function(daily)
        if request ~= current then return end
        if not daily.ok or daily.status ~= 200 then return fail(httpError(daily)) end
        local summary = Summary.fromDaily(noctalia.json.decode(daily.body), window)
        if not summary then return fail("Unexpected vocabulary data from Shinchoku.") end
        request = nil
        publish({ status = "ready", summary = summary, language = language, private = profile.private_logs_enabled or credential ~= settings.password })
      end)
    end)
  end

  fetch(settings, "/credentials?username=" .. noctalia.string.urlEncode(settings.username), nil, function(response)
    if request ~= current then return end
    if response.status == 404 then return readStatistics(settings.password) end
    if not response.ok or response.status ~= 200 then return fail(httpError(response)) end
    local mode = noctalia.json.decode(response.body)
    if type(mode) ~= "table" then return fail("Unexpected sign-in response from Shinchoku.") end
    if mode.salt == nil then return readStatistics(settings.password) end
    if type(mode.salt) ~= "string" or #mode.salt ~= 24 then return fail("Invalid Shinchoku sign-in salt.") end
    local started = noctalia.runAsync({ "python3", noctalia.pluginDir() .. "/derive_credential.py",
      noctalia.expandPath(Config.path), mode.salt, settings.url, settings.username }, function(result)
      if request ~= current then return end
      local credential = noctalia.string.trim(result.stdout or "")
      if result.exitCode ~= 0 or result.timedOut or #credential ~= 68 or not credential:match("^sk1%.[0-9a-f]+$") then
        return fail("Could not derive the sign-in credential. Check that Python 3 is installed.")
      end
      readStatistics(credential)
    end)
    if not started then fail("Could not start the sign-in helper.") end
  end)
end

function update()
  refresh(false)
end

function onResume()
  nextRefresh = 0
  update()
end

noctalia.state.watch("statsRefresh", function(event)
  if type(event) == "table" and (event.trigger == "manual" or event.trigger == "open") then
    refresh(event.trigger)
  end
end)
noctalia.setUpdateInterval(15000)
update()
