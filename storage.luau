local Storage = {}
local configHome = noctalia.getenv("XDG_CONFIG_HOME")
Storage.configDir = (configHome and configHome ~= "" and configHome or "~/.config") .. "/shinchoku-noctalia"

function Storage.replace(path, content)
  local temporary = path .. ".tmp"
  local ok, err = noctalia.writeFile(temporary, content)
  if ok then ok, err = noctalia.renameFile(temporary, path) end
  if not ok then noctalia.removeFile(temporary) end
  return ok, err
end

return Storage
