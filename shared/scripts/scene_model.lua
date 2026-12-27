return function(api, fixed)
    -- Y3 2.0 scene model adapter. Load after require 'y3'.
    local warned = {}
    return function(id, point, angle)
        local ok, handle = pcall(function()
            return api.create_model_in_scene(id, point.handle, fixed(angle))
        end)
        if not ok or not handle then
            if not warned[id] then
                print('Scene model unavailable', id, tostring(handle))
                warned[id] = true
            end
            return nil
        end
        return { remove = function()
            if handle then
                api.destroy_model_in_scene(handle)
                handle = nil
            end
        end }
    end
end
