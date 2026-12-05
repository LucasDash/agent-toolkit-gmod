if SERVER then
    AddCSLuaFile("agent_bridge/shared.lua")
    AddCSLuaFile("agent_bridge/client.lua")
    AddCSLuaFile("agent_bridge/capture.lua")
    AddCSLuaFile("agent_bridge/client_performance.lua")
    AddCSLuaFile("agent_bridge/gwater.lua")
    AddCSLuaFile("gterm_packages/agent_bridge.lua")
end

include("agent_bridge/shared.lua")
if SERVER then
    include("agent_bridge/lab_policy.lua")
    include("agent_bridge/chat.lua")
    include("agent_bridge/player_activity.lua")
    include("agent_bridge/capabilities.lua")
    include("agent_bridge/server_performance.lua")
    include("agent_bridge/dash_reality.lua")
    include("agent_bridge/aim.lua")
    include("agent_bridge/niknaks.lua")
    include("agent_bridge/vfire.lua")
else
    include("agent_bridge/client.lua")
    include("agent_bridge/gwater.lua")
end
