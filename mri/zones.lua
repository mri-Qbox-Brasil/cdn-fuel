---@param points vector2[]
---@return boolean
local function insideOutline(points, x, y)
    local inside = false
    local j = #points
    for i = 1, #points do
        local a, b = points[i], points[j]
        if (a.y > y) ~= (b.y > y) and x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x then inside = not inside end
        j = i
    end
    return inside
end

---Zone from a flat outline and a height range. The height is checked here because lib.zones takes a thickness.
---@param points vector2[]
---@param minZ number
---@param maxZ number
---@param onChange fun(isInside: boolean)
---@return table zone has :remove()
function CreateFuelZone(points, minZ, maxZ, onChange)
    local corners = {}
    for i = 1, #points do corners[i] = vec3(points[i].x, points[i].y, (minZ + maxZ) / 2) end

    return lib.zones.poly({
        points = corners,
        thickness = maxZ - minZ,
        debug = Config.PolyDebug,
        contains = function(self, coords, updateDistance)
            if updateDistance then self.distance = #(self.coords - coords) end
            return coords.z >= minZ and coords.z <= maxZ and insideOutline(points, coords.x, coords.y)
        end,
        onEnter = function() onChange(true) end,
        onExit = function() onChange(false) end,
    })
end
