local Storage = require("./storage.luau")
local Config = { path = Storage.configDir .. "/shinchoku.json" }

function Config.validate(settings)
  if type(settings) ~= "table" or type(settings.url) ~= "string"
    or type(settings.username) ~= "string" or type(settings.password) ~= "string"
    or type(settings.language) ~= "string" then
    return nil, "Invalid Shinchoku connection settings."
  end
  local settings = {
    url = noctalia.string.trim(settings.url):gsub("/+$", ""),
    username = noctalia.string.trim(settings.username),
    password = settings.password,
    language = noctalia.string.trim(settings.language):lower(),
  }
  local scheme, authority = settings.url:match("^(https?)://([^/]+)")
  local host = authority and (authority:match("^(%b[]):?%d*$") or authority:match("^([%w%.%-]+):?%d*$"))
  local loopback = host == "localhost" or host == "127.0.0.1" or host == "[::1]"
  if not host or (scheme ~= "https" and not loopback) or settings.url:find("[%s%z%c\\?#]")
    or settings.url:find("@", 1, true) then
    return nil, "Enter an HTTPS server URL (HTTP is allowed for localhost)."
  end
  if settings.username == "" or settings.username:find("[:%c]") or settings.password == "" then
    return nil, "Enter a username and password."
  end
  if settings.language ~= "" and not settings.language:match("^[a-z][a-z0-9%-]*$") then
    return nil, "Enter a language code such as ja, or leave it blank."
  end
  return settings
end

function Config.read()
  if not noctalia.fileExists(Config.path) then return nil end
  local raw = noctalia.readFile(Config.path)
  if not raw then return nil, "Could not read Shinchoku connection settings." end
  local settings, err = Config.validate(noctalia.json.decode(raw))
  return settings, err, raw
end

function Config.save(fields)
  local previous = Config.read()
  local candidate = table.clone(fields)
  if candidate.password == "" and previous and previous.username == noctalia.string.trim(fields.username)
    and previous.url == noctalia.string.trim(fields.url):gsub("/+$", "") then
    candidate.password = previous.password
  end
  local settings, err = Config.validate(candidate)
  if not settings then return false, err end
  local raw
  raw, err = noctalia.json.encode(settings, true)
  if not raw then return false, "Could not encode Shinchoku settings." end
  local ok
  ok, err = noctalia.mkdirAll(Storage.configDir)
  if not ok then return false, err end
  return Storage.replace(Config.path, raw)
end

function Config.disconnect()
  if not noctalia.fileExists(Config.path) then return true end
  return noctalia.removeFile(Config.path)
end

return Config
