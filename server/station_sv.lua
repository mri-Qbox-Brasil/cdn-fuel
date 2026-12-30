if Config.PlayerOwnedGasStationsEnabled then -- This is so Player Owned Gas Stations are a Config Option, instead of forced. Set this option in shared/config.lua!
    
    -- Variables
    local QBCore = exports[Config.Core]:GetCoreObject()
    local FuelPickupSent = {} -- This is in case of an issue with vehicles not spawning when picking up vehicles.

    -- Functions
    local function GlobalTax(value)
        local tax = (value / 100 * Config.GlobalTax)
        return tax
    end

    function math.percent(percent, maxvalue)
        if tonumber(percent) and tonumber(maxvalue) then
            return (maxvalue*percent)/100
        end
        return false
    end

    local function UpdateStationLabel(location, newLabel, src)
        if not newLabel or newLabel == nil then
            if Config.FuelDebug then print('Attempting to fetch label for Location #'..location) end
            MySQL.Async.fetchAll('SELECT label FROM fuel_stations WHERE location = ?', {location}, function(result)
                if result then
                    local data = result[1]
                    if data == nil then return end
                    local newLabel = data.label
                    TriggerClientEvent('cdn-fuel:client:updatestationlabels', -1, location, newLabel)
                else
                    if Config.FuelDebug then print('No Result! (UpdateStationLabel() line 29 station_sv.lua)') end
                    cb(false)
                end
            end)
        else
            if Config.FuelDebug then print(newLabel, location) end
            MySQL.Async.execute('UPDATE fuel_stations SET label = ? WHERE `location` = ?', {newLabel, location})
            if src then
                TriggerClientEvent('cdn-fuel:client:updatestationlabels', src, location, newLabel)
            else
                TriggerClientEvent('cdn-fuel:client:updatestationlabels', -1, location, newLabel)
            end
        end
    end
    
    -- Events
    RegisterNetEvent('cdn-fuel:server:updatelocationlabels', function()
        local src = source
        local location = 0
        for _ in pairs(Config.GasStations) do
            location = location + 1
            UpdateStationLabel(location, nil, src)
        end
    end)

    ---@return boolean
    local function OwnsStation(src, location)
        local Player = QBCore.Functions.GetPlayer(src)
        if not Player or not Config.GasStations[location] then return false end
        local owner = MySQL.scalar.await('SELECT owner FROM fuel_stations WHERE `location` = ? AND owned = 1', {location})
        if owner == Player.PlayerData.citizenid then return true end
        TriggerClientEvent('QBCore:Notify', src, Lang:t("station_not_owner"), 'error')
        return false
    end

    ---@return boolean
    local function IsAtStation(src, location)
        local station = Config.GasStations[location]
        if not station then return false end
        local spot = station.pedcoords
        return #(GetEntityCoords(GetPlayerPed(src)) - vector3(spot.x, spot.y, spot.z)) <= 150.0
    end

    RegisterNetEvent('cdn-fuel:server:buyStation', function(location)
        local src = source
        local Player = QBCore.Functions.GetPlayer(src)
        if not Player or not Config.GasStations[location] then return end
        local citizenid = Player.PlayerData.citizenid
        if Config.OneStationPerPerson and MySQL.scalar.await('SELECT 1 FROM fuel_stations WHERE owner = ? AND owned = 1', {citizenid}) then return end

        -- Claimed before charging, so two buyers at once can never both pay for it.
        local claimed = MySQL.update.await('UPDATE fuel_stations SET owned = 1, owner = ? WHERE `location` = ? AND owned = 0', {citizenid, location})
        if claimed ~= 1 then
            TriggerClientEvent('QBCore:Notify', src, Lang:t("station_already_owned"), 'error')
            return
        end
        local CostOfStation = Config.GasStations[location].cost + GlobalTax(Config.GasStations[location].cost)
        if not Player.Functions.RemoveMoney("bank", CostOfStation, Lang:t("station_purchased_location_payment_label")..Config.GasStations[location].label) then
            MySQL.update.await('UPDATE fuel_stations SET owned = 0, owner = 0 WHERE `location` = ?', {location})
            TriggerClientEvent('QBCore:Notify', src, Lang:t("not_enough_money_in_bank"), 'error')
        end
    end)

    RegisterNetEvent('cdn-fuel:stations:server:sellstation', function(location)
        local src = source
        local Player = QBCore.Functions.GetPlayer(src)
        if not Player or not Config.GasStations[location] then return end
        local GasStationCost = Config.GasStations[location].cost + GlobalTax(Config.GasStations[location].cost)
        local SalePrice = math.percent(Config.GasStationSellPercentage, GasStationCost)
        local sold = MySQL.update.await('UPDATE fuel_stations SET owned = 0, owner = 0 WHERE `location` = ? AND owned = 1 AND owner = ?', {location, Player.PlayerData.citizenid})
        if sold == 1 then
            Player.Functions.AddMoney("bank", SalePrice, Lang:t("station_sold_location_payment_label")..Config.GasStations[location].label)
            TriggerClientEvent('QBCore:Notify', src, Lang:t("station_sold_success"), 'success')
        else
            TriggerClientEvent('QBCore:Notify', src, Lang:t("station_cannot_sell"), 'error')
        end
    end)

    RegisterNetEvent('cdn-fuel:station:server:Withdraw', function(amount, location)
        local src = source
        amount = math.floor(tonumber(amount) or 0)
        if not (amount >= 1) or not OwnsStation(src, location) then return end
        -- The balance is checked and taken in the same query, so repeating the event cannot pay twice.
        local taken = MySQL.update.await('UPDATE fuel_stations SET balance = balance - ? WHERE `location` = ? AND balance >= ?', {amount, location, amount})
        if taken ~= 1 then
            TriggerClientEvent('QBCore:Notify', src, Lang:t("station_withdraw_too_much"), 'error')
            return
        end
        QBCore.Functions.GetPlayer(src).Functions.AddMoney("bank", amount, Lang:t("station_withdraw_payment_label")..Config.GasStations[location].label)
        TriggerClientEvent('QBCore:Notify', src, Lang:t("station_success_withdrew_1")..amount..Lang:t("station_success_withdrew_2"), 'success')
    end)

    RegisterNetEvent('cdn-fuel:station:server:Deposit', function(amount, location)
        local src = source
        amount = math.floor(tonumber(amount) or 0)
        if not (amount >= 1) or not OwnsStation(src, location) then return end
        if QBCore.Functions.GetPlayer(src).Functions.RemoveMoney("bank", amount, Lang:t("station_deposit_payment_label")..Config.GasStations[location].label) then
            MySQL.update.await('UPDATE fuel_stations SET balance = balance + ? WHERE `location` = ?', {amount, location})
            TriggerClientEvent('QBCore:Notify', src, Lang:t("station_success_deposit_1")..amount..Lang:t("station_success_deposit_2"), 'success')
        else
            TriggerClientEvent('QBCore:Notify', src, Lang:t("station_cannot_afford_deposit")..amount.."!", 'error')
        end
    end)

    RegisterNetEvent('cdn-fuel:stations:server:Shutoff', function(location)
        local src = source
        if not OwnsStation(src, location) then return end
        Config.GasStations[location].shutoff = not Config.GasStations[location].shutoff
        TriggerClientEvent('QBCore:Notify', src, Lang:t("station_shutoff_success"), 'success')
    end)

    RegisterNetEvent('cdn-fuel:station:server:updatefuelprice', function(fuelprice, location)
        local src = source
        fuelprice = tonumber(fuelprice)
        if not fuelprice or not (fuelprice >= Config.MinimumFuelPrice and fuelprice <= Config.MaxFuelPrice) then return end
        if not OwnsStation(src, location) then return end
        MySQL.update.await('UPDATE fuel_stations SET fuelprice = ? WHERE `location` = ?', {fuelprice, location})
        TriggerClientEvent('QBCore:Notify', src, Lang:t("station_fuel_price_success")..fuelprice..Lang:t("station_per_liter"), 'success')
    end)

    -- Fuel leaving the pump. A tank never takes more than 100.
    RegisterNetEvent('cdn-fuel:station:server:updatereserves', function(reason, amount, _, location)
        local src = source
        amount = tonumber(amount)
        if reason ~= "remove" or not amount or not (amount > 0 and amount <= 100) or not IsAtStation(src, location) then return end
        MySQL.update.await('UPDATE fuel_stations SET fuel = GREATEST(fuel - ?, 0) WHERE `location` = ?', {amount, location})
    end)

    -- The station's share of a sale, never more than what this player was really charged at the pump.
    RegisterNetEvent('cdn-fuel:station:server:updatebalance', function(reason, amount, _, location)
        local src = source
        amount = tonumber(amount)
        if reason ~= "add" or not amount or not (amount > 0 and amount <= 100) or not IsAtStation(src, location) then return end
        local price = MySQL.scalar.await('SELECT fuelprice FROM fuel_stations WHERE `location` = ?', {location})
        local paid = FuelPaid[src] or 0
        if not price or paid <= 0 then return end
        FuelPaid[src] = nil
        local share = math.min(math.floor(Config.StationFuelSalePercentage * price * amount), paid)
        MySQL.update.await('UPDATE fuel_stations SET balance = balance + ? WHERE `location` = ?', {share, location})
    end)

    ---Puts the paid fuel in the station and closes the order.
    ---@param location number
    local function DeliverOrder(location)
        local order = FuelPickupSent[location]
        FuelPickupSent[location] = nil
        MySQL.Async.execute('UPDATE fuel_stations SET fuel = LEAST(fuel + ?, ?) WHERE `location` = ?', {order.amountBought, Config.MaxFuelReserves, location})
    end

    RegisterNetEvent('cdn-fuel:stations:server:buyreserves', function(location, amount)
        local src = source
        local Player = QBCore.Functions.GetPlayer(src)
        amount = math.floor(tonumber(amount) or 0)
        if not Player or not (amount >= 1) or not OwnsStation(src, location) then return end

        local fuel = MySQL.scalar.await('SELECT fuel FROM fuel_stations WHERE `location` = ?', {location})
        if FuelPickupSent[location] then
            TriggerClientEvent('QBCore:Notify', src, "Este posto já tem um pedido em andamento, conclua a entrega antes.", 'error', 10000)
            return
        end
        if fuel + amount > Config.MaxFuelReserves then
            TriggerClientEvent('QBCore:Notify', src, Lang:t("station_reserves_over_max"), 'error')
            return
        end

        local cost = amount * Config.FuelReservesPrice
        local price = math.ceil(cost + GlobalTax(cost))
        if not Player.Functions.RemoveMoney("bank", price, "Purchased"..amount.."L of Reserves for: "..Config.GasStations[location].label.." @ $"..Config.FuelReservesPrice.." / L!") then
            TriggerClientEvent('QBCore:Notify', src, Lang:t("not_enough_money"), 'error')
            return
        end

        FuelPickupSent[location] = { src = src, amountBought = amount }
        if Config.OwnersPickupFuel then
            TriggerClientEvent('cdn-fuel:station:client:initiatefuelpickup', src, amount, fuel + amount, location)
        else
            DeliverOrder(location)
        end
        if Config.FuelDebug then print("Reserves sold: "..amount.."L for location #"..location.." at $"..price.." | Source: "..src) end
    end)

    RegisterNetEvent('cdn-fuel:station:server:fuelpickup:failed', function(location)
        local src = source
        local order = location and FuelPickupSent[location]
        if not order or order.src ~= src then return end
        DeliverOrder(location)
        TriggerClientEvent('QBCore:Notify', src, Lang:t("fuel_pickup_failed"), 'success')
    end)

    RegisterNetEvent('cdn-fuel:station:server:fuelpickup:finished', function(location)
        local src = source
        local order = location and FuelPickupSent[location]
        if not order or order.src ~= src then return end

        local Player = QBCore.Functions.GetPlayer(src)
        if not Player or not IsAtStation(src, location) then return end

        DeliverOrder(location)
        local pay = math.floor(order.amountBought * 0.5)
        Player.Functions.AddMoney("bank", pay, "Pagamento por Reabastecimento de Posto")
        TriggerClientEvent('QBCore:Notify', src, "Entrega concluída: "..order.amountBought.." litros no posto. Recebeu R$"..pay.." pelo serviço!", 'success', 10000)
        if GetResourceState('cw-rep') == 'started' then exports["cw-rep"]:updateSkill(src, "trucker", 5) end
    end)

    -- The fuel is already paid for, so an owner who leaves mid-delivery still gets it.
    AddEventHandler('playerDropped', function()
        local src = source
        for location, order in pairs(FuelPickupSent) do
            if order.src == src then DeliverOrder(location) end
        end
    end)

    AddEventHandler('onResourceStop', function(resource)
        if resource ~= GetCurrentResourceName() then return end
        for location in pairs(FuelPickupSent) do DeliverOrder(location) end
    end)

    RegisterNetEvent('cdn-fuel:station:server:updatelocationname', function(newName, location)
        local src = source
        if type(newName) ~= 'string' or #newName > 100 or not OwnsStation(src, location) then return end
        if Config.FuelDebug then print('Attempting to set name for Location #'..location..' to: '..newName) end
        MySQL.Async.execute('UPDATE fuel_stations SET label = ? WHERE `location` = ?', {newName, location})
        if Config.FuelDebug then print('Successfully executed the previous SQL Update!') end
        TriggerClientEvent('QBCore:Notify', src, Lang:t("station_name_change_success")..newName.."!", 'success')
        TriggerClientEvent('cdn-fuel:client:updatestationlabels', -1, location, newName)
    end)

    -- Callbacks 
    QBCore.Functions.CreateCallback('cdn-fuel:server:locationpurchased', function(source, cb, location)
        if Config.FuelDebug then print("Working on it.") end
        local result = MySQL.Sync.fetchAll('SELECT * FROM fuel_stations WHERE `location` = ?', {location})
        if result then
            for k, v in pairs(result) do
                local gasstationinfo = json.encode(v)
                if Config.FuelDebug then print(gasstationinfo) end
                local owned = false
                if Config.FuelDebug then print(v.owned) end
                if v.owned == 1 then
                    owned = true
                    if Config.FuelDebug then print("Owned Status: True") end
                elseif v.owned == 0 then
                    owned = false
                    if Config.FuelDebug then print("Owned Status: False") end
                else
                    if Config.FuelDebug then print("Owned State (v.owned ~= 1 or 0) It must be 1 or 0! 1 = True, 0 = False!") end
                end
                cb(owned)
            end
        else
            if Config.FuelDebug then print("No Result Fetched!!") end
        end
	end)

    QBCore.Functions.CreateCallback('cdn-fuel:server:doesPlayerOwnStation', function(source, cb)
        local src = source
        local Player = QBCore.Functions.GetPlayer(src)
        local citizenid = Player.PlayerData.citizenid
        if Config.FuelDebug then print("Checking if Player Already Owns Another Station...") end
        local result = MySQL.Sync.fetchAll('SELECT * FROM fuel_stations WHERE `owner` = ?', {citizenid})
        local tableEmpty = next(result) == nil
        if result and not tableEmpty then
            if Config.FuelDebug then print("Player already owns another station!") print("Result: "..json.encode(result)) end
            cb(true)
        else
            if Config.FuelDebug then print("No Result Sadge!") end
            cb(false)
        end
	end)

    QBCore.Functions.CreateCallback('cdn-fuel:server:isowner', function(source, cb, location)
        local src = source
        local Player = QBCore.Functions.GetPlayer(src)
        local citizenid = Player.PlayerData.citizenid
        if Config.FuelDebug then print("working on it.") end
        local result = MySQL.Sync.fetchAll('SELECT * FROM fuel_stations WHERE `owner` = ? AND location = ?', {citizenid, location})
        if result then
            if Config.FuelDebug then print("Got result!") print("Result: "..json.encode(result)) end
            for _, v in pairs(result) do
                if Config.FuelDebug then print("Owned State: "..v.owned) print("Owner: "..v.owner) end
                if v.owner == citizenid and v.owned == 1 then
                    cb(true) if Config.FuelDebug then print(citizenid.." is the owner.. owner state == "..v.owned) end
                else
                    cb(false) if Config.FuelDebug then print("The owner is: "..v.owner) end
                end
            end
        else
            if Config.FuelDebug then print("No Result Sadge!") end
            cb(false)
        end
	end)

    QBCore.Functions.CreateCallback('cdn-fuel:server:fetchinfo', function(source, cb, location)
        local src = source
        local Player = QBCore.Functions.GetPlayer(src)
        if Config.FuelDebug then print("Fetching Information for Location: "..location) end
        MySQL.Async.fetchAll('SELECT * FROM fuel_stations WHERE location = ?', {location}, function(result)
            if result then
                cb(result)
                if Config.FuelDebug then print(json.encode(result)) end
            else
                cb(false)
            end
	    end)
	end)

    QBCore.Functions.CreateCallback('cdn-fuel:server:checkshutoff', function(source, cb, location)
        if Config.FuelDebug then print("Fetching Shutoff State for Location: "..location) end
        cb(Config.GasStations[location].shutoff)
	end)
    
    QBCore.Functions.CreateCallback('cdn-fuel:server:fetchlabel', function(source, cb, location)
        if Config.FuelDebug then print("Fetching Shutoff State for Location: "..location) end
        MySQL.Async.fetchAll('SELECT label FROM fuel_stations WHERE location = ?', {location}, function(result)
            if result then
                cb(result)
                if Config.FuelDebug then print(result) end
            else
                cb(false)
            end
	    end)
	end)

    -- Startup Process
    local function Startup()
        if Config.FuelDebug then print("Startup process...") end
        local location = 0
        for value in ipairs(Config.GasStations) do
            location = location + 1
            UpdateStationLabel(location)
        end
    end

    AddEventHandler('onResourceStart', function(resource)
        if resource == GetCurrentResourceName() then
            Startup()
        end
    end)

end -- For Config.PlayerOwnedGasStationsEnabled check, don't remove!\