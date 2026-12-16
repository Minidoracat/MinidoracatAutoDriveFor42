-- 複用 AutoDrive 的引擎物件殼；再載入真 MiniMap 行程與尋路模組，不模擬六個 API。
-- 從 AutoDrive repo 根執行；MiniMap repo 必須在同層（與真依賴相同）。
-- 可選 arg[1] 指向待驗證的 NavRoute.lua；arg[2] 可指定配套的 client 目錄。
local function read(path)
    local file = assert(io.open(path, "rb"), "missing dependency: " .. path)
    local text = file:read("*a"); file:close(); return text
end
local integration = [[
do
    (function()
        clientFlag, serverFlag = false, false
        MDAD.Drive.stop(0)
        players[0], players[1], players[2], players[3] = dp, nil, nil, nil
        activePlayers = 1
        dp._vehicle, dp._dead, dp._local = dveh, false, true
        dp.getX = function() return dveh._x end
        dp.getY = function() return dveh._y end
        dp.transmitModData = function() end
        dp._modData = {}
        dveh._x, dveh._y, dveh._speed, dveh._steering, dveh._stopped = 0, 0, 0, 0, true
        dveh._engine, dveh._driver, dveh._regulator = true, dp, false
        dveh._part._item._uses = 0.8
        setHeading(dveh, 0)
        driveReset(dveh)
        setSandbox({ NeedItemForNav = false, NeedItemForAutoDrive = false,
            AutoDriveMaxSpeed = 30, RightLaneBias = 0 })
        MDAD.Voice = { play = function() return true end }
        MinidoracatMiniMapAPI = {}
        MinidoracatMiniMapCore = { ready = true,
            getBoolOption = function(_, default) return default end,
            navGateAllows = function(pn, context) return MDAD.navGate(pn, context) end,
        }
        local root = arg[2] or "../MinidoracatMiniMapFor42/MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/"
        local compile = loadstring or load
        local function module(name, suffix)
            local path = name == "MinidoracatMiniMap_NavRoute.lua" and arg[1] or root .. name
            local file = assert(io.open(path, "rb")); local source = file:read("*a"); file:close()
            return assert(compile(source .. (suffix or ""), name))()
        end
        -- 主檔的「顯示在」兩格（Core.layerOn：行程預覽要不要算看它）：抽主檔 test:layer-maps 真實作
        local mainFile = assert(io.open(root .. "MinidoracatMiniMap.lua", "rb"))
        local layerMaps = assert(mainFile:read("*a"):gsub("\r\n", "\n"):match(
            "%-%- test:layer%-maps:start\n(.-)\n%-%- test:layer%-maps:end"), "missing MiniMap layer-maps section")
        mainFile:close()
        assert(compile("local Core, getBoolOption = ...\n" .. layerMaps, "layer-maps"))(MinidoracatMiniMapCore,
            MinidoracatMiniMapCore.getBoolOption)
        module("MinidoracatMiniMap_Itinerary.lua")
        local engine = module("MinidoracatMiniMap_NavRoute.lua", "\nreturn engine")
        local core, api = MinidoracatMiniMapCore, MinidoracatMiniMapAPI
        local builder = core.NavRouteCore.newBuild({
            { name = "Trip Road", width = 10, surface = "paved", pts = { 0, 0, 100, 0, 200, 0, 300, 0 } },
        }, nil)
        local steps = 0
        while not core.NavRouteCore.step(builder, 900) do
            steps = steps + 1; assert(steps < 1000, "graph must finish")
        end
        engine.graph, engine.state, engine.patchState = builder.graph, "ready", "raw"
        assert(core.navLoadItinerary(0))
        assert(core.navEditItinerary(0, 0, "append", 100, 0, "A"))
        assert(core.navEditItinerary(0, api.getNavItinerary(0).revision, "append", 200, 0, "B"))
        -- SP 開世界地圖會暫停：只派發 EvenPaused，沒有 OnTick 或車輛更新。
        dveh._x = 97 -- 站在第一站的到站半徑內，若誤跑到站更新就會完成。
        assert(api.startNavItinerary(0, api.getNavItinerary(0).revision))
        local pausedRevision = api.getNavItinerary(0).revision
        for _ = 1, 20 do nowMs = nowMs + 100; fire("OnTickEvenPaused") end
        local previewState, previewDone, previewTotal = core.navPreviewState(0)
        assert(previewState == "ok" and previewDone == 2 and previewTotal == 2,
            "paused map computes both legs without an explicit preview toggle")
        local pausedTrip = api.getNavItinerary(0)
        assert(pausedTrip.revision == pausedRevision and pausedTrip.phase == "navigating"
            and pausedTrip.stops[1].status == "pending", "paused preview does not complete a stop")
        assert(not MDAD.Drive.isActive(0), "paused preview never starts vehicle control")
        assert(core.navPauseItinerary(0, "manual"))
        dveh._x = 0
        -- 逐點手動（v7 mode 關）：整段照「每站等玩家」的語意跑，證明新 Core 不會
        -- 自己發車。自動接續在本檔最後一段單獨驗。
        assert(api.setNavContinuation(0, api.getNavItinerary(0).revision, false),
            "v7 exposes the continuation switch")
        local modeOff = api.getNavItinerary(0)
        assert(modeOff.schemaVersion == 2 and modeOff.autoContinue == false,
            "mode off is visible in the real snapshot")
        assert(MDAD.Drive.continueItinerary(0), "real APIs accept explicit start")
        local function pump()
            nowMs = nowMs + 300
            fire("OnTickEvenPaused")
            driveTick(dp, dveh)
            fire("OnTick")
        end
        for _ = 1, 100 do
            if MDAD.Drive.debugSession(0) and MDAD.Drive.debugSession(0).legToken then break end
            pump()
        end
        local session = assert(MDAD.Drive.debugSession(0), "profile preparation creates session")
        assert(session.legToken == api.getNavLeg(0), "driver holds real claim token")
        local token = session.legToken
        assert(core.navEditItinerary(0, api.getNavItinerary(0).revision, "append", 100, 0, "A again"))
        assert(api.getNavLeg(0) == token, "future stop edit preserves executing leg")
        local routeBefore = assert(api.requestRoute(0, 100, 0))
        for _ = 1, 20 do fire("OnTickEvenPaused") end
        local _, previewDone, previewTotal = core.navPreviewState(0)
        assert(previewDone == 3 and previewTotal == 3, "future edit rebuilds the automatic preview")
        assert(api.requestRoute(0, 100, 0) == routeBefore, "real preview does not replace live route")
        dveh._x = 100
        session.mode = "arrive" -- vehicle physics is simulated; arrival/report/advance are real.
        pump()
        assert(not MDAD.Drive.isActive(0), "real arrival ends this drive")
        local it = api.getNavItinerary(0)
        assert(it.phase == "waiting" and it.stops[1].status == "arrived", "real stop completion waits")
        assert(it.stops[2].status == "pending" and api.getNavTarget(0) == nil, "no automatic next target")
        for _ = 1, 4 do pump() end
        assert(not MDAD.Drive.isActive(0), "waiting never auto-starts")
        assert(MDAD.Drive.continueItinerary(0))
        for _ = 1, 100 do
            if MDAD.Drive.debugSession(0) and MDAD.Drive.debugSession(0).legToken then break end
            pump()
        end
        session = assert(MDAD.Drive.debugSession(0))
        assert(session.legToken ~= token, "next stop requires a new claim")
        assert(api.getNavTarget(0) == 200, "explicit next uses station B")
        MDAD.Drive.stop(0)
        it = api.getNavItinerary(0)
        -- 手動停止只交還駕駛：導航仍 navigating、同一站、目標照舊（路線與小地圖不消失），
        -- 舊 claim 作廢、換一枚未接管的新段 token。
        assert(it.phase == "navigating" and it.stops[2].status == "pending", "stop releases real claim without arrival")
        assert(not it.claimed and api.getNavLeg(0) ~= token and api.getNavLeg(0) ~= session.legToken
            and api.getNavTarget(0) == 200, "no orphan claim and navigation stays on")
        -- 失敗通知不能在 EvenPaused 搶先把「已到站」改成 paused。
        dveh._x = 197
        local failureRevision = api.getNavItinerary(0).revision
        engine.state = "failed"
        for _ = 1, 20 do fire("OnTickEvenPaused") end
        it = api.getNavItinerary(0)
        assert(it.revision == failureRevision and it.stops[2].status == "pending",
            "paused computation must not report active-leg failure before arrival")
        fire("OnTick")
        it = api.getNavItinerary(0)
        assert(it.phase == "waiting" and it.stops[2].status == "arrived",
            "normal tick retains arrival-before-route-failure priority")
        -- 自動接續（真 Core、真到站回報）：mode 打開之後，中途站的回報回
        -- disposition=continue，Driver 自己接下一段。沒有「看到 waiting 就發車」的
        -- watcher，只有這條路徑會自動出發。
        local voices = {}
        MDAD.Voice = { play = function(event) voices[#voices + 1] = event return true end }
        engine.state = "ready"
        if core.navInvalidateRoute then core.navInvalidateRoute(0) end
        drive.paused = false
        it = api.getNavItinerary(0)
        assert(api.setNavContinuation(0, it.revision, true), "continuation switch turns back on")
        assert(api.getNavItinerary(0).autoContinue == true, "mode on is visible in the snapshot")
        assert(core.navEditItinerary(0, api.getNavItinerary(0).revision, "append", 300, 0, "D"))
        dveh._x, dveh._speed, dveh._stopped = 197, 0, true
        assert(MDAD.Drive.continueItinerary(0), "explicit start for the automatic leg")
        for _ = 1, 100 do
            if MDAD.Drive.debugSession(0) and MDAD.Drive.debugSession(0).legToken then break end
            pump()
        end
        session = assert(MDAD.Drive.debugSession(0), "automatic leg takes real control")
        assert(api.getNavTarget(0) == 100, "third stop is the live target")
        local midStop = session.legStopId
        assert(midStop == api.getNavItinerary(0).currentStopId,
            "driver records the stop id it is driving to")
        voices = {}
        dveh._x = 100 -- 停在第三站上；到站／回報／續發全部是真的
        session.mode = "arrive"
        pump()
        it = api.getNavItinerary(0)
        assert(it.stops[3].status == "arrived", "mid stop really completed")
        assert(it.phase == "navigating" and api.getNavTarget(0) == 300,
            "continue disposition advances to the next stop with no player input")
        assert(MDAD.Drive.isActive(0), "driver keeps preparing the next leg by itself")
        local function voiceCount(event)
            local n = 0
            for i = 1, #voices do if voices[i] == event then n = n + 1 end end
            return n
        end
        assert(voiceCount("arrive") == 0, "a mid stop never plays the final arrival line")
        assert(not isGamePaused(), "a mid stop never pauses the game")
        for _ = 1, 100 do
            if MDAD.Drive.debugSession(0) and MDAD.Drive.debugSession(0).legToken then break end
            pump()
        end
        session = assert(MDAD.Drive.debugSession(0), "automatic continuation reaches control")
        assert(session.legStopId ~= midStop, "the automatic leg is the next stop, not the reported one")
        assert(voiceCount("leg_next") == 1, "commit plays the continue line exactly once")
        assert(not isGamePaused(), "preparing the next leg never leaves the game paused")
        dveh._x = 300 -- 最後一站：真的抵達才宣告完成
        session.mode = "arrive"
        pump()
        it = api.getNavItinerary(0)
        assert(it.phase == "completed" and it.stops[4].status == "arrived",
            "final stop completes the whole trip")
        assert(not MDAD.Drive.isActive(0), "completed trip stops driving")
        assert(voiceCount("arrive") == 1, "only the real final arrival plays the arrival line")
        -- 真 Core 的同步回呼：不用另一個行程模型證明取消與交接安全。
        local originals = {
            getNavItinerary = api.getNavItinerary, getNavLeg = api.getNavLeg,
            requestRoute = api.requestRoute, claimNavLeg = api.claimNavLeg,
            startNavItinerary = api.startNavItinerary,
        }
        local buildStep = MDADFollower.stepBuild
        local function resetTrip(hold, ax, ay, bx, by)
            for name, fn in pairs(originals) do api[name] = fn end
            core.navTargetChanged = nil
            MDADFollower.stepBuild = buildStep
            MDAD.Drive.stop(0)
            dp._vehicle, dp._dead, dp._local = dveh, false, true
            dp.getX = function() return dp._vehicle:getX() end
            -- 故障案例留下 orphan 時，仍以真 release 隔離後續案例。
            local abandoned = originals.getNavLeg(0)
            if abandoned and originals.getNavItinerary(0).claimed then
                assert(api.releaseNavLeg(0, MDAD.MOD_ID, abandoned, "cancelled"))
            end
            dp.getY = function() return dp._vehicle:getY() end
            dveh._x, dveh._y, dveh._speed, dveh._stopped, dveh._driver = 0, 0, 0, true, dp
            driveReset(dveh)
            drive.paused = false
            assert(core.navSetTarget(0, ax or 100, ay or 0, "A"))
            assert(core.navEditItinerary(0, api.getNavItinerary(0).revision, "append", bx or 200, by or 0, "B"))
            if hold then
                local trip = api.getNavItinerary(0)
                assert(core.navEditItinerary(0, trip.revision, "pause", trip.currentStopId, true))
            end
            voices = {}
        end
        local function takeControl()
            assert(MDAD.Drive.continueItinerary(0))
            for _ = 1, 100 do
                local current = MDAD.Drive.debugSession(0)
                if current and current.legToken then return current end
                pump()
            end
            error("real profile did not reach control")
        end
        local function arrive(current)
            dveh._x, dveh._speed, dveh._stopped = 100, 0, true
            current.mode = "arrive"
            nowMs = nowMs + 300
            driveTick(dp, dveh)
        end
        local rejected = 0
        local function scenario(name, fn)
            local ok, err = pcall(fn)
            if not ok then rejected = rejected + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
        end
        for _, entry in ipairs({ "continue", "start" }) do
            scenario("initial API lookup can cancel " .. entry, function()
                resetTrip(false)
                local armed = true
                api.getNavLeg = function(pn)
                    local token, stop, x, y, phase, revision = originals.getNavLeg(pn)
                    if armed then armed = false; MDAD.Drive.stop(0) end
                    return token, stop, x, y, phase, revision
                end
                if entry == "start" then MDAD.Drive.start(dp)
                else MDAD.Drive.continueItinerary(0) end
                assert(not armed, "the first API callback was exercised")
                assert(not MDAD.Drive.isActive(0) and not originals.getNavItinerary(0).claimed,
                    "cancellation during the first lookup must prevent later preparation")
            end)
        end
        scenario("report cannot overwrite a replacement prep", function()
            resetTrip(true)
            local current = takeControl()
            core.navTargetChanged = function()
                core.navTargetChanged = nil
                MDAD.Drive.stop(0)
                api.requestRoute = function() return nil, "pending" end
                assert(MDAD.Drive.continueItinerary(0))
            end
            voices = {}
            arrive(current)
            assert(MDAD.Drive.isActive(0) and not MDAD.Drive.debugSession(0),
                "the replacement prep remains live")
            assert(voiceCount("stopover") == 0 and not MDAD.Drive.isPausePending(),
                "obsolete arrival cannot speak or pause the new prep")
        end)
        scenario("report cannot clear a replacement claimed session", function()
            resetTrip(true)
            local current = takeControl()
            local replacement
            core.navTargetChanged = function()
                core.navTargetChanged = nil
                MDAD.Drive.stop(0)
                replacement = takeControl()
            end
            arrive(current)
            assert(replacement and MDAD.Drive.debugSession(0) == replacement
                and replacement.legToken == api.getNavLeg(0),
                "the new claim must retain its managing session")
        end)
        for _, change in ipairs({ "cancel", "vehicle" }) do
            scenario("automatic handoff acquisition " .. change, function()
                resetTrip(false)
                local current = takeControl()
                local armed = true
                api.getNavLeg = function(pn)
                    local token, stop, x, y, phase, revision = originals.getNavLeg(pn)
                    if armed and phase == "waiting" then
                        armed = false
                        if change == "cancel" then MDAD.Drive.stop(0)
                        else
                            local other = newVehicle({ battery = newItem("Base.CarBattery", { uses = 0.8 }),
                                engineRunning = true, mass = 1200, speed = 0 })
                            other._x, other._y, other._driver, other._stopped = 100, 0, dp, true
                            dp._vehicle = other
                        end
                    end
                    return token, stop, x, y, phase, revision
                end
                arrive(current)
                assert(not armed, "the automatic acquisition callback was exercised")
                assert(not MDAD.Drive.isActive(0) and not originals.getNavItinerary(0).claimed,
                    "the original car's automatic permission cannot survive cancellation or transfer")
            end)
        end
        for _, boundary in ipairs({ "route", "claim" }) do
            scenario("mode off during READY " .. boundary, function()
                resetTrip(false)
                local current = takeControl()
                MDADFollower.stepBuild = function() return false end
                arrive(current)
                MDADFollower.stepBuild = buildStep
                local claimed = 0
                api.claimNavLeg = function(...)
                    claimed = claimed + 1
                    local token, why, detail = originals.claimNavLeg(...)
                    if boundary == "claim" then
                        assert(api.setNavContinuation(0, originals.getNavItinerary(0).revision, false))
                    end
                    return token, why, detail
                end
                if boundary == "route" then
                    api.requestRoute = function(...)
                        local route, state = originals.requestRoute(...)
                        assert(api.setNavContinuation(0, originals.getNavItinerary(0).revision, false))
                        return route, state
                    end
                end
                for _ = 1, 20 do
                    nowMs = nowMs + 300; driveTick(dp, dveh)
                    if not MDAD.Drive.isActive(0) then break end
                end
                assert(not MDAD.Drive.isActive(0) and not originals.getNavItinerary(0).claimed,
                    "mode off before commit cannot leave control or an orphan claim")
                assert(boundary ~= "route" or claimed == 0, "cancelled READY must not claim")
            end)
        end
        scenario("adoption cannot combine a continue snapshot with a priority token", function()
            resetTrip(false)
            dveh._x = 100
            assert(MDAD.Drive.continueItinerary(0))
            fire("OnTick")
            local snapshot = originals.getNavItinerary(0)
            assert(snapshot.activation == "continue", "Core passively activated B")
            local reads = 0
            api.getNavLeg = function(pn)
                reads = reads + 1
                if reads == 2 then
                    assert(core.navEditItinerary(pn, originals.getNavItinerary(pn).revision,
                        "priority", 250, 0, "Priority"))
                end
                return originals.getNavLeg(pn)
            end
            nowMs = nowMs + 300; driveTick(dp, dveh)
            api.getNavLeg = originals.getNavLeg
            assert(not MDAD.Drive.isActive(0) and not originals.getNavItinerary(0).claimed,
                "priority navigation must not inherit the old prep's automatic authority")
        end)
        resetTrip(false)
        assert(rejected == 0, tostring(rejected) .. " real callback scenarios failed")
        -- 停靠／抵達暫停（真 Core＋真 Driver＋真 Voice）：逐點單人自駕停妥之後
        -- 必須把整句語音播完才暫停，而且暫停前後都不自己開下一段。
        -- 上面幾段用的是「不回 ref」的假 Voice，Driver 走的是「查不到播放狀態就
        -- 直接暫停」那條保險，量不到音尾；這裡換成真 Voice ＋ 真 emitter ref 的
        -- queued→playing→ended，才是使用者回報的那條界線。
        local savedVoice, savedLoaded = MDAD.Voice, loaded.MDAD_Voice
        local savedEmitter = dp.getEmitter
        local hud = MDAD.HUD
        local savedHud = { pauseOnArrival = hud.pauseOnArrival, voiceEnabled = hud.voiceEnabled,
            voiceVolume = hud.voiceVolume, voiceLanguage = hud.voiceLanguage }
        local savedPaused, savedPauseCalls, savedPauseVehicle =
            drive.paused, drive.pauseCalls, drive.pauseVehicle
        local savedClient, savedServer, savedActive = clientFlag, serverFlag, activePlayers
        local tickBaseline = #(eventHandlers.OnTickEvenPaused or {})
        assert(not MDAD.Drive.isPausePending(), "前面的案例沒有留下待暫停狀態")
        local emitter = { nextRef = 0, sounds = {} }
        function emitter:playSoundImpl(name)
            self.nextRef = self.nextRef + 1
            self.sounds[self.nextRef] = { name = name, state = "queued" }
            return self.nextRef
        end
        -- 原生 isPlaying 連還沒開始播的 toStart 都算在播，所以 queued 與 playing 同樣是「未播完」。
        function emitter:isPlaying(ref)
            local sound = self.sounds[ref]
            return sound ~= nil and (sound.state == "queued" or sound.state == "playing")
        end
        function emitter:stopSound(ref)
            local sound = self.sounds[ref]
            if sound then sound.state = nil end
        end
        function emitter:setVolume(ref, volume)
            local sound = self.sounds[ref]
            if sound then sound.volume = volume end
        end
        dp.getEmitter = function() return emitter end
        hud.pauseOnArrival = function() return true end -- 使用者本機的既有設定
        hud.voiceEnabled = function() return true end
        hud.voiceVolume = function() return 70 end
        hud.voiceLanguage = function() return "en" end
        MDAD.Voice, loaded.MDAD_Voice = nil, nil
        require "MDAD_Voice"
        local realVoice = MDAD.Voice
        assert(type(realVoice) == "table" and type(realVoice.isPlaying) == "function",
            "真 Voice 模組載入（Driver 只在追得到播放狀態時才等音尾）")
        local function voiceTick(ms)
            nowMs = nowMs + ms
            fire("OnTickEvenPaused")
        end
        local function lastSound()
            return emitter.sounds[emitter.nextRef]
        end
        resetTrip(false)
        assert(api.setNavContinuation(0, api.getNavItinerary(0).revision, false),
            "逐點模式：關掉自動接續")
        assert(api.getNavItinerary(0).autoContinue == false, "逐點模式在真快照裡")
        drive.paused, drive.pauseCalls, drive.pauseVehicle = false, 0, dveh
        local held = takeControl()
        assert(api.getNavTarget(0) == 100, "先開往第一站")
        arrive(held)
        it = api.getNavItinerary(0)
        assert(it.phase == "waiting" and it.stops[1].status == "arrived"
            and it.stops[2].status == "pending", "真到站收站後停在等候")
        assert(not MDAD.Drive.isActive(0) and not dveh._regulator and api.getNavTarget(0) == nil,
            "停妥就交還控制權，沒有下一段目標")
        local stopover = lastSound()
        assert(stopover and stopover.name == realVoice.soundName("stopover"),
            "真 Voice 已把停靠句排進 emitter")
        assert(MDAD.Drive.isPausePending() and drive.pauseCalls == 0 and not isGamePaused(),
            "停靠先等語音，這一刻不暫停")
        voiceTick(150)
        assert(not isGamePaused(), "native ref 還在排隊就暫停＝把語音切掉")
        stopover.state = "playing"
        for _ = 1, 4 do pump() end
        assert(not isGamePaused() and drive.pauseCalls == 0, "語音播放中仍不暫停")
        it = api.getNavItinerary(0)
        assert(not MDAD.Drive.isActive(0) and it.phase == "waiting" and api.getNavTarget(0) == nil,
            "等語音期間不自己開下一段")
        stopover.state = nil
        voiceTick(150)
        assert(isGamePaused() and drive.pauseCalls == 1, "整句播完才暫停，而且只暫停一次")
        assert(not drive.pauseHadSession and not drive.pauseHadRegulator,
            "暫停不復活 session 或定速")
        assert(not MDAD.Drive.isPausePending()
            and #eventHandlers.OnTickEvenPaused == tickBaseline, "播完卸除等待事件")
        it = api.getNavItinerary(0)
        assert(it.phase == "waiting" and it.stops[2].status == "pending"
            and not MDAD.Drive.isActive(0), "暫停之後仍等玩家，下一站不自啟")
        -- 最後一站：玩家自己解除暫停、自己按前往，抵達同樣播完才暫停
        drive.paused, drive.pauseCalls = false, 0
        local final = takeControl()
        assert(api.getNavTarget(0) == 200, "玩家按下前往才開最後一站")
        dveh._x, dveh._speed, dveh._stopped = 200, 0, true
        final.mode = "arrive"
        nowMs = nowMs + 300
        driveTick(dp, dveh)
        it = api.getNavItinerary(0)
        assert(it.phase == "completed" and it.stops[2].status == "arrived",
            "最後一站真的完成整份行程")
        local arriveSound = lastSound()
        assert(arriveSound ~= stopover and arriveSound.name == realVoice.soundName("arrive"),
            "最後一站另播抵達句")
        assert(MDAD.Drive.isPausePending() and drive.pauseCalls == 0 and not isGamePaused(),
            "最後一站同樣先等語音")
        arriveSound.state = "playing"
        voiceTick(200)
        assert(not isGamePaused(), "抵達句播放中不暫停")
        arriveSound.state = nil
        voiceTick(150)
        assert(isGamePaused() and drive.pauseCalls == 1, "抵達句播完才暫停")
        assert(not MDAD.Drive.isPausePending()
            and #eventHandlers.OnTickEvenPaused == tickBaseline, "收尾不留等待事件")
        -- 反面：MP／Host 與本機分割畫面的到站只播本機語音，絕不凍住整個世界
        for _, away in ipairs({ { label = "MP／Host", client = true },
                { label = "本機分割畫面", players = 2 } }) do
            resetTrip(false)
            assert(api.setNavContinuation(0, api.getNavItinerary(0).revision, false))
            drive.paused, drive.pauseCalls = false, 0
            local shared = takeControl()
            local before = emitter.nextRef
            clientFlag, activePlayers = away.client == true, away.players or 1
            arrive(shared)
            clientFlag, activePlayers = false, 1
            local trip = api.getNavItinerary(0)
            assert(trip.stops[1].status == "arrived" and trip.phase == "waiting",
                away.label .. "：到站照樣收站")
            local sound = lastSound()
            assert(emitter.nextRef ~= before and sound.name == realVoice.soundName("stopover"),
                away.label .. "：停靠語音照樣只在本機播")
            assert(not MDAD.Drive.isPausePending() and drive.pauseCalls == 0 and not isGamePaused(),
                away.label .. "：不暫停整個世界")
            assert(#eventHandlers.OnTickEvenPaused == tickBaseline,
                away.label .. "：連等語音的事件都不掛")
            voiceTick(11000)
            assert(drive.pauseCalls == 0 and not isGamePaused(),
                away.label .. "：語音播完也不補暫停")
        end
        -- 道路終點（真 Core 判 road_end：停妥處離站點超過 5m）：本站留著等玩家步行，
        -- 沒有語音可等，勾了抵達暫停就直接暫停；MP 一樣不動世界速度（Workshop nick）。
        for _, case in ipairs({ { label = "單人", pause = true }, { label = "MP／Host", client = true } }) do
            resetTrip(false)
            drive.paused, drive.pauseCalls = false, 0
            local held = takeControl()
            local before = emitter.nextRef
            clientFlag = case.client == true
            dveh._x, dveh._speed, dveh._stopped = 90, 0, true
            held.mode = "arrive"
            nowMs = nowMs + 300
            driveTick(dp, dveh)
            clientFlag = false
            local trip = api.getNavItinerary(0)
            assert(trip.phase == "approach" and trip.stops[1].status == "pending",
                case.label .. "：真 Core 判道路終點，站點仍等玩家步行")
            assert(not MDAD.Drive.isActive(0) and not dveh._regulator, case.label .. "：先交還控制")
            assert(emitter.nextRef == before, case.label .. "：道路終點不播任何語音")
            assert(isGamePaused() == (case.pause == true)
                and drive.pauseCalls == (case.pause and 1 or 0),
                case.label .. "：道路終點照抵達暫停設定（單人暫停一次、MP 不暫停）")
            assert(not MDAD.Drive.isPausePending()
                and #eventHandlers.OnTickEvenPaused == tickBaseline, case.label .. "：不掛等待事件")
        end
        -- 1002y：站點在路面上但過了中線（寬 10 的 Trip Road；站點 y=3，車停在自己車道 y=-2.5）。
        -- 車心離站點 6.5、離路線終錨 4.3：真 Core 判到站——中途站自動接續、不暫停；最後一站
        -- 播抵達句、播完才暫停。舊判定只量站點，中途站就判道路終點、停下等玩家步行。
        resetTrip(false, 100, 3, 200, 3)
        drive.paused, drive.pauseCalls = false, 0
        local lane = takeControl()
        assert(api.getNavTarget(0) == 100, "1002y：先開往過了中線的中途站")
        dveh._x, dveh._y, dveh._speed, dveh._stopped = 96.5, -2.5, 0, true
        lane.mode = "arrive"
        nowMs = nowMs + 300
        driveTick(dp, dveh)
        it = api.getNavItinerary(0)
        assert(it.stops[1].status == "arrived", "1002y：車道上停妥＝到站，不是道路終點")
        assert(it.phase == "navigating" and api.getNavTarget(0) == 200, "1002y：中途站照常接續下一站")
        assert(MDAD.Drive.isActive(0) and not isGamePaused() and drive.pauseCalls == 0
            and not MDAD.Drive.isPausePending(), "1002y：自動接續、不暫停")
        for _ = 1, 100 do
            local current = MDAD.Drive.debugSession(0)
            if current and current.legToken then break end
            pump()
        end
        lane = assert(MDAD.Drive.debugSession(0), "1002y：自動接續真的接管下一段")
        assert(lane.legToken and lastSound().name == realVoice.soundName("leg_next"), "1002y：接續播接續句")
        dveh._x, dveh._y, dveh._speed, dveh._stopped = 196.5, -2.5, 0, true
        lane.mode = "arrive"
        nowMs = nowMs + 300
        driveTick(dp, dveh)
        it = api.getNavItinerary(0)
        assert(it.phase == "completed" and it.stops[2].status == "arrived", "1002y：最後一站同樣判到站")
        local laneArrive = lastSound()
        assert(laneArrive.name == realVoice.soundName("arrive") and MDAD.Drive.isPausePending()
            and not isGamePaused(), "1002y：播抵達句、先等語音")
        laneArrive.state = nil
        voiceTick(150)
        assert(isGamePaused() and drive.pauseCalls == 1, "1002y：抵達句播完才暫停")
        -- 反面：站點在路外（終錨北方 9 格，超過半寬 5＋路緣 1），同一停車位置照舊是道路終點
        resetTrip(false, 100, 9)
        drive.paused, drive.pauseCalls = false, 0
        local offRoad = takeControl()
        local offRef = emitter.nextRef
        dveh._x, dveh._y, dveh._speed, dveh._stopped = 96.5, -2.5, 0, true
        offRoad.mode = "arrive"
        nowMs = nowMs + 300
        driveTick(dp, dveh)
        it = api.getNavItinerary(0)
        assert(it.phase == "approach" and it.stops[1].status == "pending", "1002y：路外站點仍是道路終點")
        assert(emitter.nextRef == offRef and isGamePaused() and drive.pauseCalls == 1,
            "1002y：道路終點不播語音、照設定暫停")
        -- 玩家自己開（沒有自駕接管）：停在自己車道上，Core 用同一條規則收站
        resetTrip(false, 100, 3)
        assert(api.setNavContinuation(0, api.getNavItinerary(0).revision, false))
        drive.paused, drive.pauseCalls = false, 0
        dveh._x, dveh._y, dveh._stopped = 96.5, -2.5, true
        for _ = 1, 40 do nowMs = nowMs + 300; fire("OnTickEvenPaused"); fire("OnTick") end
        it = api.getNavItinerary(0)
        assert(it.stops[1].status == "arrived" and it.phase == "waiting", "1002y：自己開到車道上停妥，Core 收站")
        assert(not MDAD.Drive.isActive(0) and not isGamePaused() and drive.pauseCalls == 0,
            "1002y：沒有自駕就不暫停")
        -- 1002y 審查：下一站 B 與車投影到同一點（零長度路線，Follower 起不了段）。Driver 備路要問 Core
        -- 到了沒（isNavLegReached），讓 Core 被動收 B、再採用它啟用的 C；只量站點 5m 會拿零長度路線
        -- 起段失敗、取消接續，車停在 B 不再自己開往 C。
        do
            resetTrip(false, 100, 3, 100, 4)
            assert(core.navEditItinerary(0, api.getNavItinerary(0).revision, "append", 200, 3, "C"))
            drive.paused, drive.pauseCalls = false, 0
            local first = takeControl()
            dveh._x, dveh._y, dveh._speed, dveh._stopped = 100, -2.5, 0, true
            first.mode = "arrive"
            nowMs = nowMs + 300
            driveTick(dp, dveh)
            local trip = api.getNavItinerary(0)
            assert(trip.stops[1].status == "arrived" and MDAD.Drive.isActive(0), "審查：A 到站、接續意圖還在")
            local cStop = trip.stops[3].id
            for _ = 1, 100 do
                local current = MDAD.Drive.debugSession(0)
                if current and current.legToken and current.legStopId == cStop then break end
                pump()
            end
            trip = api.getNavItinerary(0)
            local toC = MDAD.Drive.debugSession(0)
            assert(trip.stops[2].status == "arrived", "審查：B 由 Core 被動收站")
            assert(toC and toC.legToken and toC.legStopId == cStop and api.getNavTarget(0) == 200,
                "審查：自動接續一路接到 C，沒有因零長度路線中斷")
            assert(not isGamePaused() and drive.pauseCalls == 0, "審查：途經站不暫停")
        end
        -- 反面：純 MiniMap（完全沒有自駕）的到站由 Core 自己收站，沒有人動世界速度
        resetTrip(false)
        assert(api.setNavContinuation(0, api.getNavItinerary(0).revision, false))
        drive.paused, drive.pauseCalls = false, 0
        assert(api.getNavItinerary(0).phase == "navigating" and not api.getNavItinerary(0).claimed,
            "行程是活的，但沒有任何自駕接管")
        dveh._x = 100
        local quietRef = emitter.nextRef
        for _ = 1, 4 do nowMs = nowMs + 300; fire("OnTickEvenPaused"); fire("OnTick") end
        it = api.getNavItinerary(0)
        assert(it.stops[1].status == "arrived" and it.phase == "waiting",
            "沒有自駕時 Core 照樣自己收站")
        assert(not MDAD.Drive.isActive(0), "沒有自駕 session")
        assert(emitter.nextRef == quietRef, "沒有自駕的到站不播自駕語音")
        assert(drive.pauseCalls == 0 and not isGamePaused() and not MDAD.Drive.isPausePending(),
            "純 MiniMap 的到站不強制暫停")
        MDAD.Drive.stop(0)
        MDAD.Voice, loaded.MDAD_Voice = savedVoice, savedLoaded
        dp.getEmitter = savedEmitter
        hud.pauseOnArrival, hud.voiceEnabled = savedHud.pauseOnArrival, savedHud.voiceEnabled
        hud.voiceVolume, hud.voiceLanguage = savedHud.voiceVolume, savedHud.voiceLanguage
        clientFlag, serverFlag, activePlayers = savedClient, savedServer, savedActive
        drive.paused, drive.pauseCalls, drive.pauseVehicle =
            savedPaused, savedPauseCalls, savedPauseVehicle
        assert(not MDAD.Drive.isPausePending()
            and #eventHandlers.OnTickEvenPaused == tickBaseline, "收尾還原事件與待暫停狀態")
        resetTrip(false)
        -- 同目標沿道路移動仍會命中舊近線快取；切回道路必須重新起錨。
        local oldRoad = assert(api.requestRoute(0, 100, 0))
        assert(oldRoad.sx == 0 and oldRoad.sy == 0)
        assert(core.navGuideItinerary(0, api.getNavItinerary(0).revision, "approach"))
        dveh._x = 40
        assert(core.navGuideItinerary(0, api.getNavItinerary(0).revision, "navigating"))
        local freshRoad = assert(api.requestRoute(0, 100, 0))
        assert(math.abs(freshRoad.sx - 40) < 0.001 and freshRoad.sy == 0
            and math.abs(freshRoad.len - 60) < 0.001,
            "切回道路從目前位置重算，而非沿用原本零點起錨的路線")
        pump()
        assert(not MDAD.Drive.isActive(0) and not api.getNavItinerary(0).claimed
            and api.getNavTarget(0) == 100, "模式切換只規劃，不啟動自駕")
        -- 單一目標自駕中換目標（0925o）：真 Core 保留 claim／token，Driver 走換目標接線，不停下
        resetTrip(false)
        MDAD.Drive.stop(0)
        assert(core.navSetTarget(0, 100, 0, "A"))
        MDAD.Drive.start(dp)
        for _ = 1, 60 do
            pump()
            local ss = MDAD.Drive.debugSession(0)
            if ss and ss.legToken and ss.mode == "follow" then break end
        end
        local ss = assert(MDAD.Drive.debugSession(0), "single-target drive started")
        local heldToken = assert(ss.legToken, "single-target drive claimed its leg")
        dveh._stopped, dveh._speed = false, 20
        -- 最糟時序：ETA 這幀到期、取路還沒到期（舊剖面仍在）
        ss.nextRouteMs, ss.etaNextMs = math.huge, 0
        local okSet, whySet = core.navSetTarget(0, 60, 0, "B")
        assert(okSet, "changing target while auto-driving a single target is allowed: " .. tostring(whySet))
        local _, stopB = api.getNavLeg(0)
        for _ = 1, 6 do
            pump()
            local _, etaDist, etaTag = MDAD.Drive.etaSeconds(0)
            assert(etaTag ~= stopB or (etaDist and etaDist <= 60 - dveh._x + 1),
                "a distance tagged with the new stop comes from the new route, not the old profile")
        end
        ss.nextRouteMs = 0
        local request, oldRoute, oldGeneration = api.requestRoute, ss.route, ss.routeGen
        api.requestRoute = function() return oldRoute, "ok" end
        local locks = drive.calls.forceBrake
        pump()
        assert(drive.calls.forceBrake == locks and dveh._imp.frame == 1 and dveh._imp.x < 0,
            "retarget at 20 km/h must brake without locking the wheels")
        api.requestRoute = function() return nil, "building" end
        dveh._speed = 65
        pump()
        assert(drive.calls.forceBrake == locks and dveh._imp.frame == 1 and dveh._imp.x < 0,
            "a pending replacement route at 65 km/h must keep controlled deceleration")
        setHeading(dveh, math.pi)
        nowMs = nowMs + 60
        driveTick(dp, dveh)
        assert(drive.calls.forceBrake == locks and dveh._imp.frame == 1 and dveh._imp.x > 0
            and math.abs(dveh._imp.z) < 0.001, "do not steer back to the old route while braking for a U-turn")
        setHeading(dveh, 0)
        dveh._speed, dveh._up = 20, 0.85
        pump()
        assert(ss.tiltSince and dveh._imp.frame == 0 and drive.calls.forceBrake == locks,
            "a tilted car must not receive impulses while waiting for the new route")
        dveh._up = 1
        pump()
        pump()
        ss.currentBlocked = true
        pump()
        assert(drive.calls.forceBrake > locks and dveh._imp.frame == 0, "contact must keep emergency braking")
        ss.currentBlocked = false
        locks = drive.calls.forceBrake
        dveh._speed = 5
        pump()
        assert(drive.calls.forceBrake > locks and ss.forceBrakeWhy == "retarget",
            "brake to a stop at walking speed while waiting for a route")
        locks = drive.calls.forceBrake
        dveh._stopped, dveh._speed = true, 0
        for _ = 1, 4 do
            pump()
            assert(drive.calls.forceBrake == locks and dveh._imp.frame == 0 and not dveh._regulator,
                "a stopped car must not renew the brake lock while waiting")
        end
        dveh._stopped, dveh._speed = false, 20
        local _, _, oldTag = MDAD.Drive.etaSeconds(0)
        assert(ss.routeGen == oldGeneration and oldTag ~= stopB and not dveh._regulator,
            "a cached route to A must not become B's profile or ETA")
        api.requestRoute = request
        local resumed
        for _ = 1, 120 do
            pump()
            local _, etaDist, etaTag = MDAD.Drive.etaSeconds(0)
            if etaTag == stopB then
                assert(etaDist <= 60 - dveh._x + 1, "resumed ETA measures the new route")
                resumed = true
                break
            end
        end
        assert(resumed, "ETA resumes for the new stop once the new route is in")
        assert(MDAD.Drive.isActive(0) and MDAD.Drive.debugSession(0).legToken == heldToken
            and api.getNavTarget(0) == 60 and api.getNavItinerary(0).claimed,
            "auto-drive keeps driving the same claimed leg toward the new target")
        local _, newStop = api.getNavLeg(0)
        assert(newStop and MDAD.Drive.debugSession(0).legStopId == newStop,
            "same-token retarget moves the session's stop id, so ETA samples are tagged with the new stop")
        dveh._stopped, dveh._speed = true, 0
        resetTrip(false)
        -- GH#9：真路網終點 (100,0)，車停在入口前；不能用手改 mode 模擬已抵達。
        dveh = newVehicle({ battery = newItem("Base.CarBattery", { uses = 0.8 }),
            engineRunning = true, profileFull = true, mass = 1200, speed = 0, x = 0, y = 0 })
        -- 舊版主 MOD 沒有道路許可。新版另跑真 API；這裡隔離地表／實車條件。
        local navVersion, permission = api.navApiVersion, api.canApproachNavLeg
        if navVersion >= 15 then
            assert(permission, "v15 must provide driveway permission")
            engine.graph.approachRev = engine.customRev -- 手建圖，對齊主 MOD 發表時的道路版本
        end
        local function authorize(pn, ex, ey, tx, ty, pad, proof)
            assert(pn == 0 and ex == 100 and ey == 0 and tx == 100 and ty == 24 and pad > 2 and pad <= 8)
            return true, proof or {}
        end
        local function emptyRoads() return {} end
        core.roadsActive, core.roadsVisible = emptyRoads, emptyRoads
        core.roadsReady = function() return true end
        local function driveway(obstacle, y, auto)
            drive.fillWorld(-10, 125, -12, 60)
            drive.putRoad(86, 114, -8, 55)
            for _, sq in pairs(drive.world) do
                sq.isOutside = function() return true end
                sq.getRoom = function() return nil end
            end
            setHeading(dveh, 0)
            resetTrip(not auto, 100, y or 24)
            if auto then assert(api.getNavItinerary(0).autoContinue) end
            drive.putMoving(97, 0, { _class = "IsoPlayer", isDead = function() return false end,
                getVehicle = function() return dveh end })
            api.navApiVersion, api.canApproachNavLeg = 15, permission or authorize
            if obstacle then obstacle(drive.world[99 * 100000 + 15]) end
            local s = takeControl()
            local token, base = s.legToken, s.route
            dveh._x = 97
            for _ = 1, 10 do
                pump()
                if not MDAD.Drive.isActive(0) then break end
            end
            local t = api.getNavItinerary(0)
            if obstacle or y then
                assert(t.phase == "approach" and not t.claimed and t.stops[1].status == "pending"
                    and not dveh._regulator, "unsafe driveway must stop and leave the station pending")
                return
            end
            assert(t.claimed and api.getNavLeg(0) == token and t.phase == "navigating",
                "clear paved driveway must keep the original claim past the road end")
            assert(base.pts[#base.pts] == 0 and s.profileRoute.pts[#s.profileRoute.pts] == 24,
                "drive to the real target without rewriting MiniMap's road")
            return s
        end
        driveway(function() drive.putSolid(99, 15, "driveway_wall") end)
        driveway(function() drive.putSolid(93, 0, "outer_turn_ring") end)
        driveway(function() drive.putGate(99, 15, true, false) end)
        driveway(function() drive.putTree(99, 15, "driveway_tree") end)
        driveway(function() drive.putVehicleGeom(101, 15, 0, 1.8, 4.4, true) end)
        driveway(function(sq) sq._floor = nil end)
        driveway(function(sq) sq.isOutside = function() return false end end)
        driveway(function() drive.putVehicle(99, 15, true) end)
        driveway(function() drive.world[99 * 100000 + 15] = nil end)
        driveway(function(sq) sq._floor = drive.floorObj("blends_natural_01_0", false) end)
        driveway(function(sq) sq._floor = drive.floorObj("blends_natural_02_1", true) end)
        driveway(function(sq) sq.getRoom = function() return {} end end)
        driveway(nil, 50)
        driveway(function(sq) sq._floor = drive.floorObj("blends_street_01_48", false) end)
        driveway(function() drive.putSolid(94, 2, "rotation_corner") end)
        driveway(function()
            drive.putMoving(94, 2, { _class = "IsoPlayer", isDead = function() return false end,
                getVehicle = function() return nil end })
        end)
        driveway(function()
            api.canApproachNavLeg = function(_, _, _, _, _, pad) return pad < 6, {} end
        end)
        driveway(function() api.canApproachNavLeg = function() return false end end)
        driveway(function() api.navApiVersion = 14 end)
        driveway(function() api.canApproachNavLeg = nil end)
        driveway(function() api.canApproachNavLeg = function() error("unavailable") end end)
        driveway(function() api.canApproachNavLeg = function() return true, nil end end)
        local reached = api.isNavLegReached
        driveway(function() api.isNavLegReached = function() return nil end end)
        api.isNavLegReached = reached
        local pausedTail = driveway()
        nowMs = nowMs + 46000
        pump()
        assert(MDAD.Drive.isActive(0) and pausedTail.mode == "follow" and not pausedTail.driveway.abort,
            "pause must not expire the driveway")
        drive.putSolid(98, 10, "sudden_wall")
        pump()
        assert(not dveh._regulator and MDAD.Drive.debugSession(0).mode == "arrive",
            "a wall appearing after admission must stop the car, not start a detour")
        pump()
        local function aborted()
            local trip = api.getNavItinerary(0)
            assert(not trip.claimed and trip.phase == "paused" and trip.stops[1].status == "pending"
                and not MDAD.Drive.isActive(0) and not dveh._regulator, "abort must never consume a stop or continue")
        end
        aborted()
        do
            local s = driveway()
            dveh._x, dveh._y, dveh._stopped = 99.5, 20, false
            pump()
            assert(s.mode == "arrive" and not s.driveway.abort)
            dveh._stopped = true
            local report, allowed = api.reportNavArrival, api.canApproachNavLeg
            local reports, checks = 0, 0
            api.reportNavArrival = function()
                reports = reports + 1
                return false, "notstopped"
            end
            api.canApproachNavLeg = function(...)
                checks = checks + 1
                return allowed(...)
            end
            pump()
            for _ = 1, 4 do
                nowMs = nowMs + 60
                driveTick(dp, dveh)
            end
            assert(reports == 1 and checks == 1 and not dveh._regulator and api.getNavItinerary(0).claimed,
                "a stopped car waits for report retry without rescanning the driveway every frame")
            api.canApproachNavLeg = function() return false end
            nowMs = nowMs + 10
            driveTick(dp, dveh)
            assert(reports == 1, "lost permission must prevent the next arrival report")
            aborted()
            api.reportNavArrival, api.canApproachNavLeg = report, allowed
        end
        for _, braking in ipairs({ false, true }) do
            local s = driveway(nil, nil, true)
            dveh._x, dveh._y = 99.5, 20
            if braking then
                dveh._stopped = false
                pump()
                assert(s.mode == "arrive" and not s.driveway.abort)
                dveh._stopped = true
            end
            api.canApproachNavLeg = function() return false end
            pump()
            pump()
            aborted()
        end
        driveway()
        -- 入口已對正後，旁邊草地在旋轉圈內、直行車身外，不應誤攔。
        setHeading(dveh, math.atan(24 / 3))
        pump()
        pump()
        dveh._x, dveh._y = 97.25, 2
        drive.world[94 * 100000 + 2]._floor = nil
        pump()
        pump()
        assert(MDAD.Drive.isActive(0) and MDAD.Drive.debugSession(0).mode == "follow", "aligned at narrow entry")
        -- 超出中心帶的車頭外角掃到草地。
        dveh._x, dveh._y = 98.79, 10
        setHeading(dveh, math.atan(24 / 3) - math.pi / 12)
        drive.world[101 * 100000 + 12]._floor = nil
        pump()
        pump()
        aborted()
        local resume = hud.manualResumeMs
        hud.manualResumeMs = function() return 600 end
        for _, move in ipairs({ false, true }) do
            local s = driveway()
            dveh._steering = 0.6
            pump()
            assert(s.mode == "yield" and not dveh._regulator, "respect manual-resume preference")
            dveh._steering = 0
            if move then dveh._x = 99 end
            pump()
            pump()
            assert(s.mode == "yield")
            local beforeResume = #halos
            pump()
            if move then
                assert(#halos > beforeResume and haloKey(#halos) == "UI_MinidoracatAutoDrive_ManualStop",
                    "manual handback needs visible feedback")
                assert(not MDAD.Drive.isActive(0) and not dveh._regulator, "do not resume outside the proven strip")
            else
                assert(s.mode == "follow" and s.legToken and s.driveway, "resume inside the proven strip")
            end
        end
        hud.manualResumeMs = function() return 0 end
        driveway()
        dveh._steering = 0.6
        pump()
        dveh._steering = 0
        assert(not MDAD.Drive.isActive(0) and api.getNavItinerary(0).phase == "navigating"
            and not api.getNavItinerary(0).claimed, "manual steering takes over without consuming this stop")
        hud.manualResumeMs = resume
        driveway()
        assert(core.navPauseItinerary(0, "manual"))
        pump()
        assert(not MDAD.Drive.isActive(0) and not dveh._regulator, "revoked claim ends driveway control")

        -- 單站同 token 換站：不能把舊終點回報給新站，也不能提早結束讓位。
        for _, during in ipairs({ "arrive", "driveway", "yield", "takeover", "expired" }) do
            resetTrip(false)
            setHeading(dveh, 0)
            assert(core.navSetTarget(0, 100, 24, "A"))
            MDAD.Drive.start(dp)
            local held
            for _ = 1, 50 do
                pump()
                held = MDAD.Drive.debugSession(0)
                if held and held.legToken and held.mode == "follow" then break end
            end
            local before = assert(held.legToken)
            dveh._x = 97
            pump()
            assert(held.mode == "arrive", "must actually reach the old road end")
            if during ~= "arrive" then
                pump()
                assert(held.driveway, "must enter private tail before changing destination during " .. during)
            end
            if during == "yield" then
                hud.manualResumeMs = function() return 600 end
                dveh._steering = 0.6
                pump()
                dveh._steering = 0
                pump()
                assert(held.mode == "yield")
                hud.manualResumeMs = resume
            end
            if during == "driveway" then
                dveh._x, dveh._y = 98.5, 12
                setHeading(dveh, math.atan(24 / 3))
            end
            assert(core.navSetTarget(0, 175, 0, "B"))
            do
                if during == "takeover" then hud.manualResumeMs = function() return 600 end end
                if during == "yield" or during == "takeover" then dveh._steering = 0.6 end
                local request, old = api.requestRoute, held.route
                api.requestRoute = function() return old, "ok" end
                pump()
                api.requestRoute = function() return nil, "building" end
                pump()
                assert(MDAD.Drive.isActive(0) and api.getNavItinerary(0).claimed
                    and not dveh._regulator and not held.driveway and held.mode ~= "arrive",
                    "wait without consuming B at A during " .. during)
                if during == "expired" then
                    nowMs = nowMs + 15000
                    pump()
                    aborted()
                end
                api.requestRoute = request
                if during == "yield" or during == "takeover" then
                    assert(held.mode == "yield" and dveh._imp.frame == 0, "manual input owns the car during a route wait")
                    dveh._steering, hud.manualResumeMs = 0, resume
                end
            end
            if during ~= "expired" then
                pump()
                assert(held.legToken == before and held.lastTx == 175 and not held.driveway
                    and api.getNavItinerary(0).phase == "navigating", "new target during " .. during)
            end
            if during == "yield" or during == "takeover" then
                assert(held.mode == "yield" and not dveh._regulator, "retarget must respect the remaining countdown")
                pump()
                assert(held.mode == "yield" and not dveh._regulator, "one clean 300 ms interval is not enough")
                pump()
                assert(held.mode == "build" or held.mode == "follow", "resume after 600 ms continuously hands off")
                for _ = 1, 10 do
                    if held.mode == "follow" then break end
                    pump()
                end
                assert(held.mode == "follow" and held.lastTx == 175, "follow the replacement route")
            end
        end

        local tail = driveway()
        setHeading(dveh, math.atan(24 / 3))
        dveh._speed, dveh._stopped = 5, false
        drive.putMoving(99, 20, { _class = "IsoZombie", isDead = function() return false end })
        for k = 1, 12 do
            if k == 5 or k == 9 then
                MDAD.Drive.setSlowPref(0, "zombie", not MDAD.Drive.getSlowPref(0, "zombie"))
                assert(tail.fstate.laneBias == 0, "policy change must not steer outside the proven line")
            end
            dveh._y = 13 + k * 0.4
            dveh._x = 97 + dveh._y / 8
            pump()
        end
        assert(tail.legToken and tail.profileRoute.pts[#tail.profileRoute.pts] == 24
            and tail.fstate.laneBias == 0, "deviation refresh must not return to the main road")
        dveh._x, dveh._y, dveh._speed, dveh._stopped = 99.5, 20, 0, true
        for _ = 1, 5 do
            pump()
            if not MDAD.Drive.isActive(0) then break end
        end
        assert(api.getNavItinerary(0).stops[1].status == "arrived" and not tail.legToken,
            "only after driving into the driveway does Core complete the station")
        -- Riverside 東口：十格主路接四格直車道，不是整片柏油。車從左右車道停在入口前。
        local function narrow(y, obstruction, shift, revoke)
            shift = shift or 0
            resetTrip(true, 100, 24)
            setHeading(dveh, 0)
            drive.fillWorld(-12, 135, -12, 50)
            drive.putRoad(-12, 135, -5, 4)
            drive.putRoad(98 + shift, 101 + shift, 5, 36)
            -- 斜線先碰到入口左邊的圍牆，但沿主路對正再直走不會碰到。
            if revoke then
                drive.putTree(95, 5, "entrance_tree")
            else
                for x = 89, 97 + shift do drive.putSolid(x, y == 0 and 5 or 8, "entrance_wall") end
            end
            for _, sq in pairs(drive.world) do
                sq.isOutside = function() return true end
                sq.getRoom = function() return nil end
            end
            if obstruction then obstruction() end
            api.canApproachNavLeg = permission or authorize
            local s = takeControl()
            dveh._x, dveh._y = 96, y
            pump()
            pump()
            if obstruction then
                assert(api.getNavItinerary(0).phase == "approach", "obstructed T must stay on road")
                return
            end
            assert(s.driveway and s.driveway.alignAt, "narrow T needs forward alignment")
            pump()
            local p = s.profileRoute.pts
            assert(p[3] > 100 and math.abs(p[4]) < 5, "approach the entrance along the road")
            local turnY = s.driveway.nextLeg.pts[2]
            dveh._x, dveh._y, dveh._stopped = 100 + shift, turnY, false
            pump()
            assert(s.mode == "arrive" and s.driveway.aligned)
            if revoke then api.canApproachNavLeg = function() return false end end
            dveh._stopped = true
            pump()
            if revoke then aborted() return end
            pump()
            assert(s.driveway and not s.driveway.alignAt and s.profileRoute.pts[3] == 100 + shift,
                "turn into the four-tile driveway after stopping on its axis")
            -- 東口實測轉完車心往路肩漂約 0.4 格；即使車尾略偏仍要留在鋪面上。
            if y ~= 0 then dveh._y = turnY + (y > 0 and 0.4 or -0.4) end
            setHeading(dveh, math.pi / 2 + 0.17)
            pump()
            setHeading(dveh, math.pi / 2)
            pump()
            assert(s.mode == "follow" and not s.driveway.abort, "rotation drift must not put the tail on grass")
            if shift ~= 0 then
                dveh._y = 19.05
                pump()
                assert(s.mode == "follow", "a shifted line must not finish outside the true five-tile circle")
            end
            dveh._y = 21
            for k = 1, 5 do pump() end
            assert(api.getNavItinerary(0).stops[1].status == "arrived", "narrow T reaches the real station")
        end
        narrow(0)
        narrow(2.5)
        narrow(-2.5)
        narrow(0, nil, 1)
        narrow(0, nil, 0, true)
        -- 直線授權未覆蓋末錨前方五格的轉角；那裡可能另有停用道路。
        local deadEnd = core.NavRouteCore.newBuild({
            { name = "Dead End", width = 10, surface = "paved", pts = { 0, 0, 100, 0 } },
        }, nil)
        assert(core.NavRouteCore.step(deadEnd, 900))
        deadEnd.graph.approachRev = engine.customRev
        engine.graph = deadEnd.graph
        resetTrip(true, 105, 24)
        setHeading(dveh, 0)
        drive.fillWorld(-12, 135, -12, 50)
        drive.putRoad(-12, 135, -5, 4)
        drive.putRoad(103, 106, 5, 36)
        for _, sq in pairs(drive.world) do
            sq.isOutside = function() return true end
            sq.getRoom = function() return nil end
        end
        core.roadsVisible = function()
            return { { enabled = false, road = { pts = {107, 0, 130, 0}, segWidth = {4} } } }
        end
        api.canApproachNavLeg = permission or function() return true, {} end
        local beyond = takeControl()
        assert(beyond.route.ex == 100 and beyond.route.ey == 0)
        assert(api.canApproachNavLeg(0, 100, 0, 105, 24, 4.23), "the road outside this strip must not veto it")
        dveh._x = 99
        pump()
        pump()
        assert(not beyond.driveway and api.getNavItinerary(0).phase == "approach", "turn outside proof")
        core.roadsVisible, engine.graph = emptyRoads, builder.graph
        narrow(0, function() drive.putGate(100, 8, true, false) end)
        narrow(0, function() drive.putVehicle(100, 1, true) end)
        narrow(0, function() drive.putSolid(99, 9, "wall") end)
        narrow(0, function() drive.putRoad(88, 110, 9, 9)
            for x = 88, 110 do drive.world[x * 100000 + 9]._floor = nil end
        end)
        api.navApiVersion, api.canApproachNavLeg = navVersion, permission
        print("test_minimap_itinerary: PASS (real itinerary, graph, preview, driver, manual stops, automatic continuation and real-voice arrival pause)")
    end)()
end
]]
assert((loadstring or load)(read("scripts/smoke_harness.lua") .. "\n" .. integration, "cross-mod-itinerary"))()
