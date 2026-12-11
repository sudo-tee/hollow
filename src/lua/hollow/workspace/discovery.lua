-- Core operations used by workspace discovery clients.
local hosts = require("hollow.workspace.hosts")

return {
  descriptors = require("hollow.workspace.descriptors"),
  hosts = {
    prepare = hosts.prepare,
    acquire = hosts.acquire,
    retry = hosts.retry,
    revision = hosts.revision,
    identity = hosts._key,
  },
  git = require("hollow.ui.workspace.git"),
}
