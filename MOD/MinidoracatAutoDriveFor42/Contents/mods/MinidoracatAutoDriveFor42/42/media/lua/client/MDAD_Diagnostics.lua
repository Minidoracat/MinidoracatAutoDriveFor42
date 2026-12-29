-- MDAD_Diagnostics.lua
-- Phase 1 opt-in client telemetry ring. Cache and JSONL only; never feeds control.
--
-- File IO goes through MDAD_Storage (42.23 getModStorage: private mod_storage root,
-- reads fall back to <cache>/Lua/; ModStorage.java:64-123,175-239, 42.23.0).
--   getMyDocumentFolder Core.java:1670-1671 (= ZomboidFileSystem cache dir)
--   getFileSeparator LuaManager.java:5489-5490
--   Clipboard.setClipboard vanilla ISVersionWaterMark.lua:72
-- LuaFileWriter.write/close LuaManager.java:12758-12769. It wraps PrintWriter,
-- whose write errors do not reach Lua; each 60s/stop checkpoint therefore closes
-- the writer and reads back the last JSONL record before reopening append.
-- getTimestampMs LuaManager.java:9268
-- HaloTextHelper.addBadText ISVehiclePartMenu.lua:252
-- HaloTextHelper.addGoodText ISReadABook.lua:95
--   MinidoracatUI/Widgets/Toast.lua Toast.show（家族框架共享堆疊；NBToast 同款）
--
-- Telemetry off: start returns before writer/buffer/Java file IO. Copy actions
-- are explicit user actions that may read old logs; the settings builder never probes.
-- sample periods: 200ms normal / 100ms critical (5Hz/10Hz); events are ungated.
-- D.start returns true only after writer, durable header, and append reopen succeed.
--
-- 三個管理檔（都在 Telemetry 資料夾內，都不含玩家身分）：
--   manifest.txt      機器復原狀態，定長 64 列 4 欄（slot/started/bytes/ended）
--   latest.txt        最新 session 檔名指標（複製最新檔用）
--   session-index.txt 人可讀的段落索引，只列 occupied 槽、最多 64 列，欄位
--                     slot／startTs／endTs／bytes／reason／file／drive／part；
--                     raw epoch ms、不含時區。start committed 寫 active、正常停止／
--                     寫滿／回主選單／錯誤更新 endTs+bytes+reason，retention 清除即消失。
--                     index 寫失敗只 print 一行，已 durable 的 session data 不受影響。
--                     drive＝同一段自駕的 id（第一檔的 startTs）、part＝第幾檔
--                     （2026-09-04 使用者裁定：單檔 2MiB 滿了自動接續下一槽，分析前
--                     從 index 就看得出哪些檔是同一趟）；接續前一檔的 reason＝continued，
--                     檔頭 header 另帶 drive／part／cont（前一檔名）。

if MDADDiagnostics then return end

local D = {}
MDADDiagnostics = D

local LOG = "[MinidoracatAutoDrive] "
local DIR = "MinidoracatAutoDrive/Telemetry"
local MANIFEST = "MinidoracatAutoDrive/Telemetry/manifest.txt"
local LATEST = "MinidoracatAutoDrive/Telemetry/latest.txt"
-- 人可讀的段落索引（第三個管理檔）：一段自駕一列，raw epoch ms、不含時區。
-- manifest 是機器復原狀態（4 欄定長 64 列，格式不動）；單檔 JSONL 自己已有 ts，
-- index 的價值是不用打開大型檔就能查「哪個檔是哪一段、何時起迄、為何結束」。
-- 只列 occupied 槽，最多 64 列。
local INDEX = "MinidoracatAutoDrive/Telemetry/session-index.txt"
local REASON_MAX = 48
local SLOT_N = 64
local SLOT_MAX = 2097152
local BUF_MAX = 64
local BATCH_MS = 1000
local BATCH_B = 8192
local CHECK_MS = 60000
local HZ_N = 200
local HZ_C = 100
local DAY_MS = 86400000
local CRITICAL_ERR_RAD = 1.5707963267949

local sessions = {}
-- 伺服器上傳 sink（client/MDAD_Upload.lua）：與本機檔案 session 互相獨立，共用同一份
-- 編碼。兩者都在時取樣閘門跟本機 session 走，同一字串交給兩邊。
local uploads = {}
local meta = {}
local ioLogged = {}
local lastName = nil

local PK = {
    "valid", "fallback", "geometryValid", "scriptName",
    "bodyW", "bodyL", "halfW", "halfL",
    "centerOfMassX", "centerOfMassY", "centerOfMassZ",
    "mass", "maxSpeed", "wheelbase", "track",
    "clamp0", "clamp30", "clampMax", "wheelFriction",
    "delta0Safe", "deltaVSafe", "rMin", "lookScale",
    "rearArm", "needHalf", "probeR",
    "enginePower", "brakingForce", "offroadEfficiency", "rollInfluence",
    "tireFrictionMin", "tireFrictionAvg", "tireFrictionCount",
    "isAnyTireMissing",
}
-- Named event tables are intentionally closed-schema and emitted in this order.
-- Transition paths may allocate one table; telemetry samples never do.
local EK = {
    "phase", "oldX", "oldY", "x", "y", "why", "tg", "rg", "len", "pts", "target",
    "eid", "attempt", "s", "l", "d", "dt", "wd", "ds", "dyaw", "hit", "gear",
    "progress", "duration", "speed", "rear", "kind", "detail", "poseOnly",
    "navVersion", "currentSurface", "currentSegWidth", "cost", "avoidPenalty",
    "m", "need", "hn", "corner", -- blocked payload：margin/need/hardN/corner latch
    -- （2026-09-01：payload 鍵 "n" 與事件名稱欄 "n" 相撞——pairs 無序、誰蓋誰
    -- 不確定，blocked 事件多輪「消失」實為名稱欄被 need 值覆寫。禁用 "n"。）
    "bv", "fbl", -- 1017c：blocked 判堵當下車速 km/h（接近包絡天花板）；unstick start 起手當下引擎煞車閂剩餘 ms
    "probe", -- uturn probe（1006）：調頭車周探測 clear／obstructed（本次調頭首探與翻面各一筆；console 同名 debug 行）
    -- route ready：fillet 建構結果（2026-09-02 玩家 telemetry 只能從每幀
    -- verifyLineReason=band 反推「fillet 整條放棄」，離線重建才定罪——直接帶出）；
    -- route cutover：原始路線快照 src／srcW／srcS（離線重跑 fillet／band 用）。
    "filletN", "filletFallbackN", "filletBandValid", "filletReason",
    "oversize", -- route ready（1209d）：車寬 > MDADFollower.OVERSIZE_W_M，fallback 頂點壓到最低速
    "longTurnR", -- route ready（1226g）：特長車（ANCHOR）直角彎提早起彎、一路打滿時的 ESC 轉彎半徑 m；其他車省略
    "src", "srcW", "srcS", "approach",
    -- route slide（1108c 長路線圓角滑動窗，Drive.filletSlide）：新窗起點的 route source 索引、新窗尾弧長、剖面索引平移量
    "fitFrom", "fitEnd", "shift",
    -- dyn（2026-09-04 issue #1）：dirty 來源與基準／線上值、重建耗時——舊 telemetry
    -- 只能從 confidence 歸零反推重建次數（下限），修後要能直接數。
    "cap", "safe", "ms",
    "fixed", -- blocked：倒退也改變不了出彎間距、坡面或弧段
    "wms", "sweeps", -- blocked／dodge commit：replan 開始到發事件的牆鐘 ms（節流量測，沒量就缺）、本次 replan 的掃掠數
    -- dodge commit／defer／guard（2026-09-04 使用者裁定「玩家給的 telemetry 就要足夠，
    -- 不得依賴 console」）：console 的 commit 行 cap 分解、延後理由、守護判死點
    -- 全數帶進事件；每幀 sample 已有 dodge*Cap／capReason／physicalOffroad／zombieN。
    "a", "b", "c", "offL", "curve", "clear", "vis", "space", "design",
    "crawl", "tight", "tier", "rs", "span", "hitS", "hitX", "hitY", "hitPhase", "clearance", "shape",
    "blocker", "thin", -- thin（1004f）：dodge commit 時換縫找更寬記下的最窄候選物理淨距
    "preA", -- preA（1005）：dodge commit 時承諾線 pre-a 段（起點→a）的最小物理淨距
    "le", -- 繞停妥前車的進入段提前量（m）；fell＝提前掃不過，退回原線
    "kin", -- kin（1006）：dodge commit／blocked 時本輪被進入段運動學證明（Drive.kinProof）拒收的候選數
    "fold", -- fold（1006）：dodge commit／blocked 時本輪被掛車折角預檢（Drive.towFold）拒收的候選中最大預估折角（°）
    "band", -- band（1006）：dodge commit／defer／blocked 時本輪落在一般帶沒掃過那一側被拒收的候選數（sweepLine 橫向覆蓋）
    -- tow attach（0929p）：掛車幾何（寬帶繞行掃掠、判堵停止線的輸入）
    "L2", "trailLen", "halfW", "mass", "hitchZ", "boxBack", "axisSign",
    -- start（1005）：這趟用了同車型轉向增益種子時的快取鍵（MDADFollower.seedGains；沒有種子就不帶）
    "seed",
    -- 寬帶掃描層級（1004b：blocked why=wide、detour）；detour 附給主 MOD 的舊避讓圈數（1004f）
    "lvl", "avoidN",
    -- 拖車不可過轉角改道（detour phase＝towcorner）：主避讓圈半徑、路線上不可過轉角數、替代線剖面仍不可過的轉角數
    "avoidR", "towN", "towLeft",
    -- uturn enter（1006）：Follower 前視點弧長、髮夾鉗點弧長（rs 共用上面那個鍵）
    "sT", "kh",
    -- yawgain hi-cap（1006）：高速增益估計衝出上限那幀的原始比值、重學前已學秒數、引擎幀 ms、質心側滑 β（rad）
    "obs", "learnT", "fdt", "slip",
    -- return yield why=zombie（1006）：讓位當下的軟縫 lane 與偏離量（d＝進場門檻，沿用既有鍵）
    "zl", "dev",
    -- 1006：impact（撞擊上升緣，本機與上傳都記）掉速 km/h；route cutover 主 MOD 的接線距離 snapDist；
    -- tow lost（MDADTrailer.lostState）：牽引車現在掛著誰、掛車還在不在、掛車被誰拖、兩掛點距離、掛車 upVectorDot、最後一筆折角
    "dv", "snapDist", "cur", "alive", "by", "hd", "up", "phi",
    -- 側向脫困（1006，unstick phase=side）：推的那側（+1＝車頭向量 (−fy,fx) 側）、收手時的側推加速度 m/s²
    "dir", "acc",
    -- lag arm（1006m）：實測落後的收斂率 λ（每公尺；0＝沒在收斂，缺＝歷史不夠、只用理論衰減）
    "rate",
    -- lag release（1017d）：converge 遲滯保持了幾個掃描輪（Driver Drive.lagGuardScan s.lagCvw；沒保持就缺）
    "cvw",
    -- impact（1008）：撞擊分類 hit／frozen／tow-sync／rehitch／tow-slack／small-animal（MDADUpload.impactClass）、有號掉速（前一筆有號 km/h − 本筆；倒退反號時 dv 會低估）
    "cls", "dvs",
    -- impact（1021h）：分類器版本、掛車 |km/h| 增量、貼車動物最重 kg、殭屍／玩家／他車貼車（D.sample；upload_report 看 icv 決定要不要推回）
    "icv", "tkg", "akg", "bz",
    -- impact（1017）：當下檔位、引擎煞車、距上一次 tow rh-attach 的 ms（自動掛回拉攏的假撞）、跟車 lead 車距／速度（m 共用上面的鍵＝mode）
    "tn", "ib", "rhMs", "tlg", "tlv",
    -- impact（1026g T12）：開出 ms（Driver s.startedMs 起算，含停等／讓位）、拖車旗標（true／false 都寫）
    "dms", "tw",
    -- damage（1026g T14，D.sample 撞擊上升緣後 DMG_POST_MS）：零件耐久合計掉多少、單一零件最大掉量與那個零件 id
    "dmg", "dmx", "dpt",
    -- engine off（1017，Drive.engineOffNote）：EngineOff 交還前的電瓶 charge、引擎轉速、油量 %（why＝engine／battery）；
    -- 1020 加引擎零件狀況 ecd（0–100，<50 原版會隨機熄火）、引擎品質 eq
    "chg", "es", "fu", "ecd", "eq",
    -- 1026g T9 加引擎狀態名稱 est（ShuttingDown／Stalling／Idle…）、距本機最近一次關引擎請求 ms kso、距本機看到引擎進入 Running ms erm
    "est", "kso", "erm",
    -- unstick settle（1017）：車在剖面首段反向延長上的距離 m（>0＝在起點後方，Drive.startBehind）
    "bh",
    -- 1008 拖車：tow attach 外拉規劃用的掛點→車頭（MDADTrailer.hitchFront）；detour towcorner 附了車尾正後方圈（1）；
    -- detour skip why=same 時車離上次轉角改道判定處的世界距離（m）
    "front", "towRear", "moved",
    -- 橫向覆蓋補掃（1008，dodge defer lateral-coverage／band-clear、blocked）：補掃帶心選法 nav／mid／none／cap／done、連續延後次數
    "bsel", "bdn",
    -- route ready（1008）：剖面路線上拖車外拉改寫的轉角數（Trailer.shape；弧段在樣本 tar）
    "towArcN",
    -- lag release（1008）：車頭弧長 rs+halfL、車尾弧長（拖車含掛車）、命中點的預測車身 lane（hitS／rate 共用上面的鍵）
    "nose", "tail", "body",
    -- lag release／keep（1020c）：車頭到命中點之間剖面最大曲率 κ（1/m，Driver Drive.arcAhead；圓角 1/R、fallback 頂點 1/rMin；
    -- 1026c why=nose／nose-cap 時改為車身窗 [車尾, 車尾過點時的車心] 的最大 κ）；u＝命中點對車心的縱距（m，車頭向量投影，1026c T12）
    "arcAhead", "u",
    -- 1008：takeover resume（讓位恢復後第一個跟線幀的橫偏、Follower 投影段號）；route far（why gate／watch／yield）當下的 s.mode
    "lat", "fi", "mode",
    -- zombie plan（1008）：車身橫向（lat，同上）、最近威脅 l、車身／舊 laneBias 速率可及量、近威脅限側基準、新可行性模型拒縫（reach／side）
    "tl", "rb", "rl", "ns", "rej",
    -- tickdrive（1130b，Driver Drive.watchdog）：接手前連續沒看到 OnPlayerUpdate 的 OnTick 數（ms＝從第一個起算的牆鐘，
    -- 沿用上面的鍵）、Events.OnPlayerUpdate.Add／Events.OnTick.Add 被 Lua closure 包過（true 才帶）
    "miss", "opuW", "tickW",
    -- 1017b traffic lead-lost（Driver Drive.followLead）：有沒有進單輪保持、當下帶內車輛格數 vehN、帶內有沒有行進車
    "hold", "vn", "mv",
    -- takeover yield／manual（1009）：玩家用了哪個輸入（steer／steer-key／brake／forward／backward；手把 pad-forward／
    -- pad-backward／pad-brake，Driver manualInput）
    "key",
    -- takeover manual／hint（1020e，Drive.manualHintNote）：接手當下距最後異常 ms（這趟沒異常＝缺）、剩餘 m（剖面重建中＝缺）；
    -- manual 的 why＝提示條件擋下接手紀錄（hint-anom／hint-rem）
    "tkoA", "rem",
    -- 2026-10-10 遙測補強：
    -- blocked plan／wide 的候選鏈摘要：本次 replan 掃掠失敗在 p1..p4 段的次數、本次 replan 第一個掃掠失敗（主候選）的
    -- tag／段／命中點；steep＝blockSteepM（倒車補跑道的差額 m）；exit-room 判堵的出口可用長度與折點弧長
    "p1", "p2", "p3", "p4", "tag0", "ph0", "hx0", "hy0", "ol0", "hl0", "steep", "avail", "foldS",
    -- contact（footprint 接觸上升緣）與 impact：命中物 sprite 名、分類（hard／thin／tree／door／wall；他車＝vehicle）、
    -- sprite 格心到命中點（impact：車頭）的距離 m、命中硬點的膨脹半徑；impact 另帶區域等待旗標 awt
    "sprite", "scost", "hardD", "hitR", "awt",
    "floor", "slowSprite", "slowFactor", "under", "groundFail",
    -- detour 避讓圈圓心；zombie plan 選縫視窗 [sFrom, sTo]（弧長）；tow lost 掛車 id／script；
    -- progress suspect 與前一個跟線幀的牆鐘間隔 ms（幀時用既有 fdt）；policy change 的殭屍／屍體減速與 AnimalSlowdown
    "ax", "ay", "sFrom", "sTo", "vid", "script", "gap", "zslow", "cslow", "aslow",
    -- 1010c 掛車不在世界的鑑識（MDADTrailer.lostWhere／relook）：tow lost／relook 舊掛車物件 isRemovedFromWorld、
    -- lost 舊物件最後車位與牽引車到它的距離；relook 的 getVehicleById 找到沒、是不是舊物件、找到的車位與到脫開點距離、
    -- 找到那台的 script（車輛 id 會被新車重用）、脫開點 100m 內同 script 車數（不含牽引車）與最近那台的距離／id
    -- （dt＝脫開後 ms、vid 共用上面的鍵）
    "rmw", "ox", "oy", "od", "found", "same", "fx", "fy", "fd", "fsc", "sn", "sd", "sv",
    -- 1012 blocked 主擋物（Driver Drive.blockSprite）：hx0／hy0（退 hitX／hitY、x／y）1 格內擋車 sprite 名、分類、格心距 m
    "sp0", "sc0", "sd0",
    -- 1017j blocked：主命中點到最近 ≥45° 路線頂點的世界距離 kd、折角 ka（°）；cut（轉角改線 plan／none／commit／apply／drop）：
    -- 原轉角 kx／ky、新折點 tx／ty、兩臂平移 lin／lout、內側淨空 w、T 的圓角半徑 r、cutover 後新剖面與驗線的半徑差 rd、
    -- 格網試的對數 np 與篩出的候選數 nc（d／lvl／attempt／why／tier／sweeps／wms／ms 共用既有鍵）
    "kd", "ka", "kx", "ky", "tx", "ty", "lin", "lout", "mb", "w", "r", "rd", "np", "nc", -- 1017j
    "r0", -- cut kind=tow-bend 換之前的彎半徑（1222c）
    "b2", "o2", -- 1114c：cut trap（轉角版 chainAhead）出口後下一群的偏到位弧長與縫 lane（kx ky nc np d l b rs 共用既有鍵）
    "arm", -- 1114d：cut skip 的轉角臂長（kind why kx ky kd lvl attempt 共用既有鍵）
    "c1", "c2", "c3", "c4", "hp", "hpn", -- 1114e：cut none 的逐條候選摘要（Drive.cutCandNote）與轉角點雲（Drive.cutHardDump）
    -- 1114f：cut none 被「同一個硬點已打掉較近那條」略過、沒掃的候選數（Drive.cornerCutTry same）；cut stop（轉角停止線）共用
    -- kx ky kd arm d l u attempt
    "nsk",
    "ef", -- 1114h：dodge commit 的終點到站形狀來源（fit／fell；Driver sweepWithFallbacks）
    "xa", "xa0", "xpr", -- 1128a P33：dodge commit 的出口彎外留邊（arc／floor／fell）、夾前出口長；出口檔位擋下（本檔會過）的掃掠命中數（commit／blocked）
    "comp", "mo", -- 1114k：cut commit 的圓角追線落後前饋（m，右正、往彎外；0＝前饋過頭那條掃不過）與前饋過頭那條線的掃掠淨距
    -- 1225a 轉角外圈改線：side＝out（cut plan／commit／none／stop 是外圈那一輪；內圈的不帶）；next＝內圈 cut none 之後外圈怎麼辦
    -- （out＝同一次停車接著試、room＝先倒車補進場長、wide＝先升寬帶級）
    -- 1227x 看出口的改線：side＝thru（cut plan／commit／none，與 trap＝為了看出口停在轉角前）；skip kind=look why=wait＝停著等太久、照舊承諾
    "side", "next",
    "fresh", "rcv", -- 1114l：cut commit 這次把判堵階梯歸零了沒（同一個 K 第一次承諾＝true）、承諾當下作廢的恢復請求原因（Drive.cutLadderReset）
    "rw", -- 1114n：cut none why=route 的拼不上理由（Drive.cutArmsAt 結構預檢：bend-in／bend-out／end）
    -- 1012 起步先原地轉：uturn enter／done 的起步段旗標、enter 當幀 |航向誤差| rad（uturn room 用既有 rear／len／probe）
    "start", "ae",
    -- 1013a route ready：起步沒接越野接線的原因碼（far／near／behind／side／tow／other）、車頭與最近段夾角 rad、車到最近點 m
    "apw", "aph", "apd", -- 1013a
    -- 1013d dodge commit：承諾線對殭屍（軟縫會閃的點、不含屍體）的最小淨距 zm（距離 − R，負＝R 內）與那一點的 zmS／zmL；
    -- zv＝本輪候選鏈因線在 R 內經過殭屍而先不採納的候選數（Driver Drive.zombieSweep）
    "zm", "zmS", "zmL", "zv", -- 1013d
    -- 1013c 分段倒車與原地轉出場：uturn room 的車周命中點 hx／hy、已倒 used（m；need 沿用）；uturn done／over 的 yaw 率 yr
    -- （rad/s）與起步調頭收尾後的過轉 ov（rad）
    "hx", "hy", "used", "yr", "ov", -- 1013c
    -- 1013e 掛車車身（Driver Drive.towFootprint／lagGuardScan）：impact／contact 的掛車最近硬點淨距（含 TOW_BODY_PAD，同 ac）、該點
    -- 座標、該點 1 格內 sprite 名／分類／格心距；lag arm kind＝trailer 時預測掛車車身用的該站內輪差（m，正＝往 +l）
    "tcl", "tcx", "tcy", "tsp", "tsc", "tsd", "toff", -- 1013e
    -- 1017e 拖車：tow kcap／tight 的曲率上限 sin(HITCH_SLOW)/L2 與追前視點要的曲率（1/m）；tow lost alive=true 前 1 秒最大 |折角|、
    -- 最大折角變化率（rad/s）與最後一幀 st；unstick rear=rope 的繩索兩掛點相碰距（m，hd 沿用上面的鍵）
    "kMax", "kNeed", "phiMax", "phiRate", "st", "hdMin", -- 1017e
    -- 1026g T10 tow lost alive=true：脫開那一步兩掛點距的變化 m（帶號）、距上一次掛點距跳動 >JUMP_M 的 ms（MDADTrailer.jumpAt）
    "tj", "tps", "jhd", "jms",
    -- 1014b dodge commit／extend／release（exit、end、done）：出口回的 lane s.dodgeBaseL（Drive.dodgeHomeL，承諾時凍結）
    "dbl", -- 1014b
    -- 1026g T13 dodge commit：dbl 是哪一種 lane（Drive.dodgeHomeSrc：ret／chain／trans／zombie／traffic／tow／keep／center／other）；
    -- blocked why=guard：停止線剩餘 m、以承諾帽爬完的預估秒數（Drive.guardBlockNote）
    "dbs", "gsl", "gcs",
    -- 1017 dodge commit：本輪第一條被殭屍擋下的候選的 min(彎帽, 餘裕帽)（Drive.zombieCap0）、chainAhead 走到的分支；
    -- release：回線 lane 上線尾之後最近一群的位置與種類（Drive.releaseNext：dodge＝偏到位點、blocked＝群起點）
    "zc0", "chain", "nxB", "nxC",
    -- 1018a route cutover／far：主 MOD route.patchState（nav API v4 起 applied＝已套 RoadPatch／raw；舊版沒這欄＝缺，D.routeSource）
    "rpt",
    -- 1023a route cutover／far：整條線（截斷前）走主 MOD 自訂道路的段數（route.segCustom[i]＝true；舊主 MOD 沒這欄＝缺，D.routeSource）
    "rcu",
    -- 1026g T14 route cutover／far：逐段走主 MOD 自訂道路旗標（"1;0;…"，與 srcW／srcS 同長；舊主 MOD 沒 segCustom＝缺，D.routeSource）；
    -- route lost、leg end 的目標座標共用上面的 tx、ty，避免同一行 JSON 重複鍵。
    "srcC",
    -- 1024a start：這趟坐的車顯示 FSD 卡片（換掉原版儀表的選配 MOD）＝"fsd"；原版儀表的車沒有這欄
    "hud",
    -- 1026b blocked plan：判堵錨所在的基準 lane al（lat＝車當下橫向，沿用上面的鍵）、被斜切保持排除的擋線點數 aoff、
    -- 全被排除而照舊取最近擋線點 afb（Driver resolveBlockAnchor）
    "al", "aoff", "afb",
    -- 1026d detour why=back／back-turn／towturn 與 tow turn 拒收（Driver Drive.rejectFields）：被拒改道線前 2 點、第一段長度 m
    -- 與對車頭夾角（度，0＝正前）；snapDist 沿用上面的鍵。detour 的 tt＝接拖車調頭繞路（Drive.towTurnaround）的結果
    "r1x", "r1y", "r2x", "r2y", "blen", "bdeg", "tt",
    -- 1226f（issue #15）detour phase=stuck（Driver Drive.cornerAvoid）：第一問被拒 through 後，直角彎換圈再問的結果——asked＝問了第二次（why、
    -- ax／ay 是第二問的，ax0／ay0 是第一問的圈心），其他＝沒問的原因（tow uturn summon no-corner aligned short target）
    "alt", "ax0", "ay0",
    -- 1108d dpend（Driver Drive.detourNote，主 MOD nav v14 改道分幀）：開查詢當下的起點（召喚＝車位；交付的線從這裡起）
    "qx", "qy",
    -- 1110a tow rh-*（Driver Drive.rehitchNote）：倒車掛回時引擎把牽引車物理關著（42.22 等待重接）、本 MOD 打開的次數
    "pon",
    -- 1110c state-error why=sunk／overturned（Driver Drive.physFault）：物理高度相對樓層（樓層單位）、本車朝上程度
    -- （vup：tow lost 的 up 是掛車的，不共用）
    "pz", "vup",
    -- 1123b shy phase=arc（Driver Drive.keepArcNote）：弧上外漂預算 m、該弧最大側向加速度 m/s²、收完的靠右目標；
    -- tilt phase=end（Drive.tiltHold）：停輸出期間最低朝上程度；1126 krr＝S 彎相加的放回量 m（Drive.shyBudget）
    "kra", "alat", "want", "vmin", "krr",
    -- 1209c compat phase=park（Driver Drive.parkBrake）：Trucksmith 駐車煞車抓著時的煞車力原讀數（採用值在 header brakingForce）
    "raw",
    -- 1212b upload-drop（D.dropUploads）：關掉分享（optout）或沙盒（sandbox）作廢上傳時，丟掉的片段數（收集中的片段＋待送片段；why 共用上面的鍵）
    "clips",
    -- 1213a leg end（Driver Drive.legEndNote，GH#9）：實際跟的路線最後一點（why＝arrived／road_end，tx ty d 沿用上面的鍵）
    "ex", "ey",
    -- 1222a dodge commit／extend：這張快照的輪首弧長（樣本 sen.scanS 同值；blocked why=guard 另帶既有鍵 crawl、detail＝樣本 gw）
    "scanS",
    -- 1222b blocked：拖車原線證明（Driver Drive.towLineClear）不放的原因、照原線的實體淨距 m、改寫弧弧尾弧長
    "tlw", "tlm", "arcE",
    -- 1226z soft start：停等的玩家往旁邊走的橫向分量（Driver Drive.softStopScan；右為正，沒有這欄＝沒在往旁邊走、人已經在線上）
    "go",
}

local function logOnce(msg)
    if ioLogged[msg] then return end
    ioLogged[msg] = true
    print(LOG .. msg)
end

local function nowMs()
    if type(getTimestampMs) ~= "function" then return 0 end
    local ok, t = pcall(getTimestampMs)
    if ok and type(t) == "number" and t * 0 == 0 then return t end
    return 0
end

local function finite(n)
    return type(n) == "number" and n * 0 == 0
end

local function jnum(n)
    if not finite(n) then return "0" end
    return tostring(n)
end

local function jstr(s)
    if type(s) ~= "string" then s = tostring(s or "") end
    s = string.gsub(s, "\\", "\\\\")
    s = string.gsub(s, "\"", "\\\"")
    s = string.gsub(s, "\r", "\\r")
    s = string.gsub(s, "\n", "\\n")
    s = string.gsub(s, "\t", "\\t")
    s = string.gsub(s, "[%z\1-\31]", function(c)
        local ok, n = pcall(string.byte, c)
        if not ok or type(n) ~= "number" then return "" end
        return string.format("\\u%04x", n)
    end)
    return '"' .. s .. '"'
end
D.jstr = jstr

-- index 是 TSV：reason 進去前必須沒有 tab/換行，否則整列欄位錯位、外部工具讀爆。
-- reason 的真實來源含翻譯鍵（Drive.stop 傳 UI_MinidoracatAutoDrive_Stuck 這類），
-- 所以不是白名單枚舉，而是「非 [%w-._] 一律換成 -」＋長度上限。
local function safeReason(r)
    if type(r) ~= "string" then r = tostring(r or "") end
    r = string.gsub(r, "[^%w%-%._]", "-")
    if #r > REASON_MAX then r = string.sub(r, 1, REASON_MAX) end
    if r == "" then return "unknown" end
    return r
end

local function slotFile(i)
    if i < 10 then return "session-00" .. i .. ".log" end
    return "session-0" .. i .. ".log"
end

local function slotRel(i)
    return DIR .. "/" .. slotFile(i)
end

local function telemetryOn()
    local hud = MDAD and MDAD.HUD
    if not (hud and type(hud.telemetryEnabled) == "function") then return false end
    local ok, v = pcall(hud.telemetryEnabled)
    return ok and v == true
end

local function retentionDays()
    local hud = MDAD and MDAD.HUD
    if hud and type(hud.telemetryRetentionDays) == "function" then
        local ok, v = pcall(hud.telemetryRetentionDays)
        if ok and (v == 1 or v == 3 or v == 7 or v == 14 or v == 30) then return v end
    end
    return 7
end

local function localized(key, fallback)
    if type(getText) == "function" then
        local okt, t = pcall(getText, key)
        if okt and type(t) == "string" and t ~= "" then return t end
    end
    return fallback
end

local function halo(pn, good, key, fallback)
    if type(getSpecificPlayer) ~= "function" then return end
    local okp, player = pcall(getSpecificPlayer, pn)
    if not okp or not player then return end
    local text = localized(key, fallback)
    if good then
        if HaloTextHelper and HaloTextHelper.addGoodText then
            pcall(HaloTextHelper.addGoodText, player, text)
        end
    elseif HaloTextHelper and HaloTextHelper.addBadText then
        pcall(HaloTextHelper.addBadText, player, text)
    end
    -- good 只出現在複製成功的 Toast 退路（Toast 已試過），不再重試以免 pending 重複
    if not good then D.toast(text, "bad") end
end

-- 家族 UI 框架的共享 Toast（MinidoracatUI/Widgets/Toast，NoticeBoard NBToast 同款）：
-- 堆疊是框架單例，多個家族 MOD 同時通知不互相蓋字。複製路徑是「玩家按了按鈕」的
-- 明確動作，Halo 在車內視角常被儀表與遮罩吃掉，右上 Toast 才看得到。
-- 【退回】能力缺席（舊框架／widget 沒掛上）或 show 回 nil／丟錯時退回原本的 good Halo，
-- 不自帶第二套通知實作。require 只嘗試一次（失敗是安裝問題，重試沒有新資訊）。
local toastRequired = false
local function frameworkToast()
    local ui = MinidoracatUI and MinidoracatUI.v1
    if not (ui and ui.Toast) and not toastRequired then
        toastRequired = true
        if type(require) == "function" then
            pcall(require, "MinidoracatUI/Widgets/Toast")
        end
        ui = MinidoracatUI and MinidoracatUI.v1
    end
    if ui and ui.API_MAJOR == 1 and ui.CAPABILITIES and ui.CAPABILITIES.toast == true
            and type(ui.Toast) == "table" and type(ui.Toast.show) == "function" then
        return ui.Toast
    end
    return nil
end

-- 所有頭上提示同步出一則右上 Toast（2026-09-24 使用者裁定：Halo 太快消失、車內常被遮）。
-- 停留時間隨字數：2.5 秒＋每字 80ms，夾 3–12 秒（Kahlua string.len＝UTF-16 字數）。
-- Halo 照舊由呼叫端出，這裡失敗（無框架／佇列滿）就只有 Halo，不另補。
local TOAST_COLORS = {
    bad = { border = { r = 0.85, g = 0.3, b = 0.25, a = 1 } },
    good = { border = { r = 0.35, g = 0.8, b = 0.4, a = 1 } },
}
function D.toastHoldMs(text)
    return math.max(3000, math.min(12000, 2500 + 80 * string.len(text)))
end
function D.toast(text, kind)
    if type(text) == "string" and text ~= "" then D.toastHold(text, kind, D.toastHoldMs(text)) end
end
-- 自訂停留 holdMs；回傳 Toast 物件給 toastDismiss（沒有框架、排隊中或被丟棄＝nil）。排隊中的收不掉、會晚出現——
-- 過時就不該出的通知用 D.toastNow。
function D.toastHold(text, kind, holdMs)
    local fw = frameworkToast()
    if not fw then return nil end
    local ok, shown = pcall(fw.show, {
        title = localized("UI_MinidoracatAutoDrive_Section", "AutoDrive"),
        message = text,
        colors = TOAST_COLORS[kind],
        holdMs = holdMs,
        maxLines = 4,
    })
    return ok and shown or nil
end
-- 同上，但右上已經有通知時不排隊、直接不出（框架滿 3 則才排隊；MAX_VISIBLE 沒公開，這裡保守用 3）
function D.toastNow(text, kind, holdMs)
    local fw = frameworkToast()
    if fw and type(fw.active) == "table" and #fw.active >= 3 then return nil end
    return D.toastHold(text, kind, holdMs)
end
-- 提前收掉一則 Toast（已經自己消失的再收也沒事）
function D.toastDismiss(toast)
    local fw = frameworkToast()
    if fw and type(fw.dismiss) == "function" then pcall(fw.dismiss, toast) end
end

-- 複製成功的唯一回饋出口（最新檔與資料夾共用）。Toast.show 回 nil 可能是 pending
-- 或佇列滿丟棄；為了保證按鈕一定有立即回饋，nil／throw 都退 good Halo。
local function copiedNotice(pn, key)
    key = key or "UI_MinidoracatAutoDrive_TelemetryCopied"
    local fw = frameworkToast()
    if fw then
        local ok, shown = pcall(fw.show, {
            title = localized("UI_MinidoracatAutoDrive_Section", "AutoDrive"),
            message = localized(key, "copied"),
        })
        if ok and shown ~= nil then return end
    end
    halo(pn, true, key, "copied")
end

if not MDADStorage then require "MDAD_Storage" end
local FS = MDADStorage
local function absFolder(name)
    local rel = name and DIR .. "/" .. name or DIR
    local here = FS.exists(rel, false)
    if here == nil then return nil end
    if not here then
        if FS.exists(rel, true) then return FS.path(DIR, true) end
        if name then return nil end
    end
    return FS.path(DIR, false)
end

local function clip(text)
    if not (Clipboard and Clipboard.setClipboard) then return false end
    local ok = pcall(Clipboard.setClipboard, text)
    return ok == true
end

local function closeWriter(writer)
    if not writer then return end
    pcall(function() writer:close() end)
end

local function openWriter(path, append)
    local ok, writer = pcall(FS.writer, path, append)
    if ok then return writer end
    return nil
end

local function readLine1(path)
    local ok, reader = pcall(FS.reader, path)
    if not ok or not reader then return nil, false end
    local read, line = pcall(function() return FS.line(reader:readLine()) end)
    pcall(function() reader:close() end)
    if read then return line, true end
    return nil, false
end

local function readLastLine(path)
    local ok, reader = pcall(FS.reader, path)
    if not ok or not reader then return nil end
    local last = nil
    local readOk = pcall(function()
        local line = FS.line(reader:readLine())
        while line ~= nil do
            last = line
            line = FS.line(reader:readLine())
        end
    end)
    pcall(function() reader:close() end)
    if not readOk then return nil end
    return last
end

local function writeText(path, text, expectedLast)
    local writer = openWriter(path, false)
    if not writer then return false end
    local ok = pcall(function()
        writer:write(text or "")
        writer:close()
    end)
    if not ok then
        closeWriter(writer)
        return false
    end
    -- 私根沒落盤時 reader 會讀到舊根同名檔，末列巧合（manifest 空槽）就會假綠。
    if not FS.exists(path, false) then return false end
    if expectedLast == nil then
        local line, read = readLine1(path)
        return read and line == nil
    end
    return readLastLine(path) == expectedLast
end

local function truncateSlot(i)
    return writeText(slotRel(i), "")
end

local function clearMeta(i)
    local m = meta[i]
    m.started, m.bytes, m.ended, m.reason = 0, 0, 0, ""
    m.drive, m.part = 0, 0
end

local function ensureMeta()
    if meta[1] then return end
    local i = 1
    while i <= SLOT_N do
        meta[i] = { started = 0, bytes = 0, ended = 0, reason = "", drive = 0, part = 0 }
        i = i + 1
    end
end

local function parseHeader(line)
    if type(line) ~= "string" then return nil, nil end
    local slot, ts = string.match(line, '"t":"h","slot":(%d+),"ts":([%d%.]+)')
    slot = tonumber(slot)
    ts = tonumber(ts)
    if not slot or slot < 1 or slot > SLOT_N or not finite(ts) then return nil, nil end
    return slot, ts
end

-- 段落索引裡該槽的完整復原資料。slot／startTs／file 必須三者一致；
-- endTs／bytes 另做值域驗證，壞列整筆不用，避免舊槽資料掛到新 session。
local function readIndexRows()
    local ok, reader = pcall(FS.reader, INDEX)
    if not ok or not reader then return nil end
    local acc = {}
    local readOk = pcall(function()
        local line = FS.line(reader:readLine())
        local lineN = 0
        while line ~= nil and lineN < SLOT_N do
            lineN = lineN + 1
            -- 8 欄（drive／part，0904d 起）優先；舊 6 欄照收（drive＝startTs、part＝1）
            local slot, started, ended, bytes, reason, file, drive, part = string.match(line,
                "^(%d+)\t([%-%d%.]+)\t([%-%d%.]+)\t([%-%d%.]+)\t([^\t]*)\t([^\t]+)\t([%d%.]+)\t(%d+)$")
            if not slot then
                slot, started, ended, bytes, reason, file = string.match(line,
                    "^(%d+)\t([%-%d%.]+)\t([%-%d%.]+)\t([%-%d%.]+)\t([^\t]*)\t([^\t]+)$")
            end
            slot = tonumber(slot)
            started = tonumber(started)
            ended = tonumber(ended)
            bytes = tonumber(bytes)
            drive = tonumber(drive)
            part = tonumber(part)
            if slot and slot >= 1 and slot <= SLOT_N and not acc[slot]
                    and finite(started) and started > 0
                    and finite(ended) and (ended == 0 or ended >= started)
                    and finite(bytes) and bytes >= 0 and bytes <= SLOT_MAX
                    and file == slotFile(slot)
                    and type(reason) == "string" and reason ~= "" then
                if not finite(drive) or drive <= 0 then drive = started end
                if not finite(part) or part < 1 then part = 1 end
                acc[slot] = {
                    started = started, ended = ended, bytes = bytes, reason = reason,
                    drive = drive, part = part,
                }
            end
            line = FS.line(reader:readLine())
        end
    end)
    pcall(function() reader:close() end)
    if not readOk then return false end
    return acc
end

-- 最後一筆結束記錄（"t":"x"）的 reason：index 缺該槽時的退路。readLastLine 會
-- 掃完整個檔（最多 2MiB）——**只給最新槽用**，64 槽全掃等於在啟動路徑上讀
-- 128MiB。回 nil＝檔尾不是結束記錄（當掉／還在寫）。
local function readEndReason(i)
    local line = readLastLine(slotRel(i))
    if type(line) ~= "string" then return nil end
    if not string.find(line, '"t":"x"', 1, true) then return nil end
    local r = string.match(line, '"r":"([^"]*)"')
    if not r or r == "" then return nil end
    return safeReason(r)
end

local function recoverMeta()
    ensureMeta()
    local live = {}
    for _, s in pairs(sessions) do
        if s and s.slot then live[s.slot] = s end
    end
    -- 分割畫面另一人可能還在錄，管理檔沒讀完前不能清掉他續檔時要用的槽位。
    local idxRows = readIndexRows()
    if idxRows == false then return false end
    local manifest, manifestValid = {}, false
    do
        local ok, reader = pcall(FS.reader, MANIFEST)
        if ok and reader then
            local parsedN = 0
            local readOk = pcall(function()
                local line = FS.line(reader:readLine())
                local lineN = 0
                while line ~= nil and lineN < SLOT_N do
                    lineN = lineN + 1
                    local slot, started, bytes, ended = string.match(line,
                        "^(%d+)\t([%-%d%.]+)\t([%-%d%.]+)\t([%-%d%.]+)$")
                    slot = tonumber(slot)
                    started = tonumber(started)
                    bytes = tonumber(bytes)
                    ended = tonumber(ended)
                    if slot and slot >= 1 and slot <= SLOT_N and not manifest[slot]
                            and finite(started) and finite(bytes) and finite(ended) then
                        manifest[slot] = { started = started, bytes = bytes, ended = ended }
                        parsedN = parsedN + 1
                    end
                    line = FS.line(reader:readLine())
                end
            end)
            pcall(function() reader:close() end)
            if not readOk then return false end
            manifestValid = parsedN == SLOT_N
        end
    end

    local i = 1
    while i <= SLOT_N do
        local saved = manifest[i]
        if saved then meta[i] = saved else clearMeta(i) end
        local active = live[i]
        if active then
            meta[i].started = active.started or 0
            meta[i].bytes = active.fileBytes or 0
            meta[i].ended = 0
            meta[i].reason = "active"
            meta[i].drive, meta[i].part = active.drive or 0, active.part or 0
        else
            -- 管理檔和本體可能分屬兩根，不能用舊 manifest 的空槽覆蓋新 session。
            meta[i].unreadable = false
            local drive, part
            do
                local path = slotRel(i)
                local line, read = readLine1(path)
                local hslot, ts = parseHeader(line)
                if hslot ~= i or ts ~= meta[i].started then
                    clearMeta(i)
                    if hslot == i then meta[i].started = ts end
                end
                if hslot == i then
                    drive = tonumber(string.match(line, '"drive":(%d+)'))
                    part = tonumber(string.match(line, '"part":(%d+)'))
                elseif line ~= nil then
                    meta[i].unreadable = true
                elseif not read then
                    meta[i].unreadable = FS.exists(path, false) ~= false or FS.exists(path, true) ~= false
                end
            end
            -- reason 只從 index 取，且要求 startTs 對得上：槽會被回收重用，舊列的
            -- reason 掛到新 session 上就是假證據。對不上就維持函式開頭重設的 ""。
            local row = idxRows and idxRows[i]
            if (meta[i].started or 0) > 0 and row and row.started == meta[i].started then
                if not manifestValid or row.ended > (meta[i].ended or 0) then
                    meta[i].ended = row.ended
                    meta[i].bytes = row.bytes
                elseif row.ended == (meta[i].ended or 0)
                        and row.bytes > (meta[i].bytes or 0) then
                    meta[i].bytes = row.bytes
                end
                -- active index 只有在合併後仍 ended==0 才代表中斷。若 manifest 已有
                -- ended，代表 stop 已 durable、只差 index 收尾；reason 留空，讓下方
                -- newest footer 補回 arrive/error 等真實原因，不能誤標 interrupted。
                if row.reason == "active" then
                    meta[i].reason = (meta[i].ended or 0) == 0 and "interrupted" or ""
                else
                    meta[i].reason = row.reason
                end
                meta[i].drive, meta[i].part = drive or row.drive, part or row.part
            else
                meta[i].reason = ""
                meta[i].drive, meta[i].part = drive or 0, part or 0
            end
        end
        i = i + 1
    end

    local newest, newestTs = nil, -1
    i = 1
    while i <= SLOT_N do
        local st = meta[i].started or 0
        if st > newestTs then
            newestTs = st
            newest = i
        end
        i = i + 1
    end
    if newest and newestTs > 0 then
        lastName = slotFile(newest)
        -- index 缺最新槽的 reason（升級後第一次跑／index 被手動刪）：只對這一槽
        -- 回讀最後一筆結束記錄補回來，其餘槽維持 unknown。
        if meta[newest].reason == "" and not live[newest] then
            meta[newest].reason = readEndReason(newest) or "unknown"
        end
        if not manifestValid then writeText(LATEST, lastName .. "\n", lastName) end
    else
        lastName = nil
    end
    return true
end

local function dumpManifest()
    ensureMeta()
    local parts = {}
    local i = 1
    while i <= SLOT_N do
        local m = meta[i]
        parts[i] = i .. "\t" .. (m.started or 0) .. "\t" .. (m.bytes or 0) .. "\t" .. (m.ended or 0)
        i = i + 1
    end
    return writeText(MANIFEST, table.concat(parts, "\n", 1, SLOT_N) .. "\n",
        parts[SLOT_N])
end

-- 段落索引：只列 occupied 槽（started > 0），最多 SLOT_N 列，一列一段自駕。
-- 欄位固定 slot／startTs／endTs／bytes／reason／file／drive／part（8 欄），raw epoch ms、不含時區
-- ——時區在跨機器回報時是純噪音，epoch 直接對得上 log 內的 ts 欄位。
-- 沒有任何 occupied 槽時寫成空檔（不是刪檔）：readback 才有穩定的期望值。
local function dumpIndex()
    ensureMeta()
    local parts = {}
    local n = 0
    local i = 1
    while i <= SLOT_N do
        local m = meta[i]
        local st = m.started or 0
        if st > 0 then
            n = n + 1
            local drive = m.drive or 0
            if drive <= 0 then drive = st end
            local part = m.part or 0
            if part < 1 then part = 1 end
            parts[n] = i .. "\t" .. st .. "\t" .. (m.ended or 0) .. "\t"
                .. (m.bytes or 0) .. "\t" .. safeReason(m.reason) .. "\t" .. slotFile(i)
                .. "\t" .. drive .. "\t" .. part
        end
        i = i + 1
    end
    if n < 1 then return writeText(INDEX, "") end
    return writeText(INDEX, table.concat(parts, "\n", 1, n) .. "\n", parts[n])
end

-- index 寫失敗只留一行診斷：session data 已經 durable，索引不該回頭把它判死。
local function commitIndex()
    if dumpIndex() then return end
    logOnce("diagnostics session index write failed")
end

-- 段落收尾的唯一出口。ioFailed 優先於呼叫端的 arrive／size／stop：
-- 已驗證落盤的 durableBytes 才能進 index，不能把尚在 PrintWriter buffer 的長度當真。
local function commitEnd(s, now, reason)
    if not s.committed then return end
    local m = s.slot and meta[s.slot]
    if not m then return end
    if s.ioFailed and s.failedAt then now = s.failedAt end
    m.ended = now
    m.bytes = s.durableBytes or 0
    m.reason = s.ioFailed and "error" or safeReason(reason)
    if not dumpManifest() then
        logOnce("diagnostics manifest finalization failed")
    end
    commitIndex()
end

local function liveSlots()
    local live = {}
    for _, s in pairs(sessions) do
        if s and s.slot then live[s.slot] = true end
    end
    for i = 1, SLOT_N do
        if meta[i].unreadable then live[i] = true end
    end
    return live
end

local function cleanupExpired(now, retainMs)
    ensureMeta()
    local live = liveSlots()
    local i = 1
    while i <= SLOT_N do
        if not live[i] then
            local st = meta[i].started or 0
            if st > 0 and (now < st or (now - st) >= retainMs) then
                if truncateSlot(i) then
                    clearMeta(i)
                else
                    logOnce("diagnostics expired-slot truncate failed")
                end
            end
        end
        i = i + 1
    end
end

local function allocSlot(now, retainMs)
    ensureMeta()
    local live = liveSlots()
    local i = 1
    while i <= SLOT_N do
        if not live[i] then
            local st = meta[i].started or 0
            if st <= 0 then return i end
            if now < st or (now - st) >= retainMs then
                if truncateSlot(i) then
                    clearMeta(i)
                    return i
                end
                logOnce("diagnostics expired-slot truncate failed")
            end
        end
        i = i + 1
    end
    -- 全部槽都在保留期內（2026-09-02 使用者裁定「滿了照樣寫，不該保留」）：
    -- 覆蓋 started 最舊的非 live 槽。truncate 仍須驗證成功才移交（fail-closed
    -- 家規不變：清不掉就換下一舊）；全部都清不掉才回 nil 放棄。
    -- 不用 table.sort（Kahlua 禁用清單）：選擇式挑最舊，冷路徑一次 O(n²)。
    local tried = {}
    local round = 0
    while round < SLOT_N do
        round = round + 1
        local oldest, oldestSt = nil, nil
        local k = 1
        while k <= SLOT_N do
            if not live[k] and not tried[k] then
                local st = meta[k].started or 0
                if oldestSt == nil or st < oldestSt then oldest, oldestSt = k, st end
            end
            k = k + 1
        end
        if oldest == nil then break end
        tried[oldest] = true
        if truncateSlot(oldest) then
            clearMeta(oldest)
            return oldest
        end
        logOnce("diagnostics oldest-slot truncate failed")
    end
    return nil
end

local function failIo(s, msg)
    logOnce(msg or "diagnostics IO failed")
    if not s then return end
    s.ioFailed = true
    s.failedAt = s.failedAt or nowMs()
    s.active = false
    closeWriter(s.writer)
    s.writer = nil
    s.buf = nil
    s.bufN = 0
    s.bufBytes = 0
    commitEnd(s, s.failedAt, "error")
    halo(s.pn, false, "UI_MinidoracatAutoDrive_TelemetryWriteFailed",
        "diagnostic logging stopped")
    if s.pn ~= nil then sessions[s.pn] = nil end
end

local function flush(s, now)
    if not s or not s.writer or s.bufN < 1 then return true end
    local chunk = table.concat(s.buf, "\n", 1, s.bufN) .. "\n"
    local ok = pcall(function() s.writer:write(chunk) end)
    if not ok then
        failIo(s, "diagnostics IO failed")
        return false
    end
    s.fileBytes = s.fileBytes + #chunk
    s.bufN = 0
    s.bufBytes = 0
    s.lastFlush = now
    if s.slot and meta[s.slot] then meta[s.slot].bytes = s.fileBytes end
    return true
end

-- 關閉 writer 後回讀最後一列；成功才更新 durableBytes。stop 用它直接封尾，
-- 週期 checkpoint 則封尾後再 reopen append。
local function sealWriter(s, now)
    if not flush(s, now) then return false end
    closeWriter(s.writer)
    s.writer = nil
    if s.lastLine and readLastLine(s.path) ~= s.lastLine then return false end
    s.durableBytes = s.fileBytes
    return true
end

local function checkpoint(s, now)
    if not sealWriter(s, now) then
        if not s.ioFailed then failIo(s, "diagnostics durability check failed") end
        return false
    end
    s.writer = openWriter(s.path, true)
    if not s.writer then
        failIo(s, "diagnostics IO failed")
        return false
    end
    s.lastCheck = now
    if s.committed and s.slot and meta[s.slot] then
        meta[s.slot].bytes = s.durableBytes
        meta[s.slot].reason = "active"
        if not dumpManifest() then
            failIo(s, "diagnostics manifest checkpoint failed")
            return false
        end
        commitIndex()
    end
    return true
end

local openPart -- 定義在 D.start 前（前向宣告：stopFull 接續檔用）

-- 單檔寫滿：封尾後**接續下一槽**（2026-09-04 使用者裁定：長路線 2MiB 只錄得到前
-- 兩分鐘，「越開越慢」在檔尾才發生的全錄不到）。接續成功＝前一檔 index reason
-- "continued"、新檔 header 帶 drive／part／cont；接續失敗（無槽／IO）才維持舊語意
-- "size"＋「紀錄已滿」halo。老 session 的 x 記錄照寫（檔案本身確實是滿了）。
-- openPart 必須在老 writer seal 之前配槽：allocSlot 的 live 判定看 sessions，老 session
-- 仍在 sessions 裡＝老槽不會被當「非 live 最舊槽」回收。
local function stopFull(s, now, reason)
    s.active = false
    local pn = s.pn
    local cont = nil
    if reason == "size" and pn ~= nil and not s.ioFailed and s.committed then
        cont = openPart(pn, now, s.days or retentionDays(),
            s.retainMs or retentionDays() * DAY_MS, s.profile,
            s.drive or s.started, (s.part or 1) + 1, slotFile(s.slot))
    end
    local endReason = cont and "continued" or (reason or "size")
    local line = '{"t":"x","ts":' .. jnum(now) .. ',"r":' .. jstr(endReason) .. '}'
    if s.writer and s.fileBytes + #line + 1 <= SLOT_MAX then
        s.bufN = s.bufN + 1
        s.buf[s.bufN] = line
        s.bufBytes = s.bufBytes + #line + 1
        s.lastLine = line
    end
    local durable = sealWriter(s, now)
    if not durable and not s.ioFailed then
        s.ioFailed = true
        s.failedAt = s.failedAt or now
        logOnce("diagnostics durability check failed")
        halo(pn, false, "UI_MinidoracatAutoDrive_TelemetryWriteFailed",
            "diagnostic logging stopped")
    end
    s.buf = nil
    commitEnd(s, now, endReason)
    if cont then
        if sessions[pn] ~= cont then sessions[pn] = cont end
        print(LOG .. "diagnostics log continued: " .. slotFile(s.slot)
            .. " -> " .. slotFile(cont.slot) .. " (part " .. tostring(cont.part) .. ")")
        return
    end
    if pn ~= nil and sessions[pn] == s then sessions[pn] = nil end
    if durable then
        halo(pn, false, "UI_MinidoracatAutoDrive_TelemetryFileFull",
            "diagnostic log reached 2 MiB")
    end
end

local function enqueue(s, line, now)
    if not s or not s.active or not s.writer then return end
    local n = #line
    if s.fileBytes + s.bufBytes + n + 1 > SLOT_MAX then
        if not flush(s, now) then return end
        if s.fileBytes + n + 1 > SLOT_MAX then
            stopFull(s, now, "size")
            -- 接續成功：溢出的這一列寫進新檔（不丟）
            local ns = s.pn ~= nil and sessions[s.pn]
            if ns and ns ~= s and ns.active then enqueue(ns, line, now) end
            return
        end
    end
    s.bufN = s.bufN + 1
    s.buf[s.bufN] = line
    s.bufBytes = s.bufBytes + n + 1
    s.lastLine = line
    if s.bufN >= BUF_MAX or s.bufBytes >= BATCH_B then
        flush(s, now)
    elseif now - s.lastFlush >= BATCH_MS then
        flush(s, now)
    end
    if s.active and now - s.lastCheck >= CHECK_MS then
        checkpoint(s, now)
    end
end

local function encodeProfile(profile)
    local parts = {}
    local n = 0
    local i = 1
    while i <= #PK do
        local k = PK[i]
        local v = profile[k]
        i = i + 1
        local chunk = nil
        if k == "scriptName" then
            if type(v) == "string" then chunk = '"' .. k .. '":' .. jstr(v) end
        elseif k == "valid" or k == "fallback" or k == "geometryValid"
                or k == "isAnyTireMissing" then
            if type(v) == "boolean" then
                chunk = '"' .. k .. '":' .. (v and "true" or "false")
            end
        elseif finite(v) then
            chunk = '"' .. k .. '":' .. tostring(v)
        end
        if chunk then
            n = n + 1
            parts[n] = chunk
        end
    end
    return "{" .. table.concat(parts, ",", 1, n) .. "}"
end
D.encodeProfile = encodeProfile -- 診斷匯出（MDAD_DiagExport）與 header 同一份來源

-- 最近 8 顆硬障礙點。s/l 是弧座標（沿線／橫向），只有它們無法回答實機碰撞分析
-- 的兩個問題：「那顆點多大」與「它在地圖哪裡」——r 是膨脹半徑（Corridor 的縫隙
-- 判定直接吃它），x/y 是世界座標（能疊回地圖看到底撞上什麼）。仍只輸出最近 8 顆，
-- 不是整包快照：每幀 table 與整包點雲都不進 log。
-- lc（1005）＝引擎形狀位置的橫向偏移（Sensor hardLc，擋線判定用它）；l 是命中的取樣點（縫隙搜尋用），兩者差到 ±0.5。
local function encodeNear(sensor)
    local n = sensor.hardN
    local hs, hl = sensor.hardS, sensor.hardL
    if not finite(n) or n < 1 or type(hs) ~= "table" or type(hl) ~= "table" then
        return ""
    end
    local scan = finite(sensor.scanS) and sensor.scanS or 0
    local hr, hc = sensor.hardR, sensor.hardLc
    local hx, hy = sensor.hardX, sensor.hardY
    if type(hr) ~= "table" then hr = nil end
    if type(hc) ~= "table" then hc = nil end
    if type(hx) ~= "table" or type(hy) ~= "table" then hx, hy = nil, nil end
    -- nk＝來源索引：r/x/y 在輸出時才查，插入排序的內圈只多搬一個純量
    local ns, nl, nd, nk = {}, {}, {}, {}
    local count = 0
    local i = 1
    local lim = n
    if lim > 768 then lim = 768 end
    while i <= lim do
        local src = i
        local s = hs[src]
        local l = hl[src]
        i = i + 1
        if finite(s) and finite(l) then
            local ds = s - scan
            local d = ds * ds + l * l
            local j
            if count < 8 then
                count = count + 1
                j = count
            elseif d < nd[8] then
                j = 8
            end
            if j then
                while j > 1 and d < nd[j - 1] do
                    nd[j] = nd[j - 1]
                    ns[j] = ns[j - 1]
                    nl[j] = nl[j - 1]
                    nk[j] = nk[j - 1]
                    j = j - 1
                end
                nd[j] = d
                ns[j] = ds
                nl[j] = l
                nk[j] = src
            end
        end
    end
    if count < 1 then return "" end
    local parts = {}
    i = 1
    while i <= count do
        local src = nk[i]
        local piece = '{"s":' .. tostring(ns[i]) .. ',"l":' .. tostring(nl[i])
        local lc = hc and hc[src]
        if finite(lc) then piece = piece .. ',"lc":' .. tostring(lc) end
        local r = hr and hr[src]
        if finite(r) then piece = piece .. ',"r":' .. tostring(r) end
        local px = hx and hx[src]
        local py = hy and hy[src]
        -- 世界座標成對才有意義：只有一半的點不寫（半個座標比沒有更容易誤讀）
        if finite(px) and finite(py) then
            piece = piece .. ',"x":' .. tostring(px) .. ',"y":' .. tostring(py)
        end
        parts[i] = piece .. "}"
        i = i + 1
    end
    return ',"near":[' .. table.concat(parts, ",", 1, count) .. ']'
end

-- force（1005）＝impact／contact 上升緣那一筆：快照 stamp 沒換也寫 near（撞擊幀原本可能沒有點雲，
-- 正式服 0.18.2 clip-04、clip-08）。
local function encodeSensor(s, sensor, force)
    local stamp = sensor.stamp
    local near = ""
    if stamp ~= s.lastStamp or force then
        s.lastStamp = stamp
        near = encodeNear(sensor)
    end
    local mv = sensor.movingVeh == true
    local ul = sensor.unloaded == true
    local rd = sensor.ready == true
    local bits = '{"hardN":' .. jnum(sensor.hardN)
        .. ',"softN":' .. jnum(sensor.softN)
        .. ',"zombieN":' .. jnum(sensor.zombieN)
        .. ',"corpseN":' .. jnum(sensor.corpseN)
        .. ',"vehN":' .. jnum(sensor.vehN)
        .. ',"movingVeh":' .. (mv and "true" or "false")
        .. ',"unloaded":' .. (ul and "true" or "false")
        .. ',"ready":' .. (rd and "true" or "false")
        .. ',"sig":' .. jnum(sensor.sig)
        .. ',"stamp":' .. jnum(stamp)
        .. ',"roadN":' .. jnum(sensor.roadN)
    if finite(sensor.roadC) then
        bits = bits .. ',"roadC":' .. tostring(sensor.roadC)
    end
    if finite(sensor.zombieNearS) then
        bits = bits .. ',"zombieNearS":' .. tostring(sensor.zombieNearS)
    end
    -- 1026g T14：命中車輛格的最近弧長（同 zombieNearS 座標；vehN 從 0 變正那筆減 rs＋半車長＝他車首見離車頭多遠）
    if finite(sensor.vehNearS) then bits = bits .. ',"vehNearS":' .. tostring(sensor.vehNearS) end
    if finite(sensor.corpseNearS) then
        bits = bits .. ',"corpseNearS":' .. tostring(sensor.corpseNearS)
    end
    if finite(sensor.rampNearS) then bits = bits .. ',"rampNearS":' .. tostring(sensor.rampNearS) end
    if finite(sensor.slowX) and finite(sensor.slowY) then
        bits = bits .. ',"slowX":' .. tostring(sensor.slowX) .. ',"slowY":' .. tostring(sensor.slowY)
    end
    if finite(sensor.softNearS) then
        bits = bits .. ',"softNearS":' .. tostring(sensor.softNearS)
    end
    -- 1005 soft：帶內大型動物／小型動物／其他玩家數與最近弧長（有才寫）
    if finite(sensor.animalN) and sensor.animalN > 0 then bits = bits .. ',"animalN":' .. tostring(sensor.animalN) end
    if finite(sensor.smallN) and sensor.smallN > 0 then bits = bits .. ',"smallN":' .. tostring(sensor.smallN) end
    if finite(sensor.playerN) and sensor.playerN > 0 then bits = bits .. ',"playerN":' .. tostring(sensor.playerN) end
    if finite(sensor.animalNearS) then bits = bits .. ',"animalNearS":' .. tostring(sensor.animalNearS) end
    if finite(sensor.smallNearS) then bits = bits .. ',"smallNearS":' .. tostring(sensor.smallNearS) end
    if finite(sensor.playerNearS) then bits = bits .. ',"playerNearS":' .. tostring(sensor.playerNearS) end
    -- 停等目標另存筆數與溢出（Sensor stopN／stopOverflow／stopOverS；有才寫）
    if finite(sensor.stopN) and sensor.stopN > 0 then bits = bits .. ',"stopN":' .. tostring(sensor.stopN) end
    if sensor.stopOverflow == true and finite(sensor.stopOverS) then
        bits = bits .. ',"stopOverS":' .. tostring(sensor.stopOverS)
    end
    -- 1026i：本輪改用傾斜投影輪廓的停放車台數與最大超出量 m（Sensor vehTiltN／vehTiltM，MDADSensor.vehFootprint；有才寫）
    if finite(sensor.vehTiltN) and sensor.vehTiltN > 0 then
        bits = bits .. ',"vehTiltN":' .. tostring(sensor.vehTiltN) .. ',"vehTiltM":' .. tostring(sensor.vehTiltM)
    end
    if finite(sensor.softEndS) then
        bits = bits .. ',"softEndS":' .. tostring(sensor.softEndS)
    end
    if type(sensor.rain) == "boolean" then
        bits = bits .. ',"rain":' .. (sensor.rain and "true" or "false")
    end
    if finite(sensor.actualSurfaceId) then
        bits = bits .. ',"actualSurfaceId":' .. tostring(sensor.actualSurfaceId)
    end
    if finite(sensor.roundStartedAt) then
        bits = bits .. ',"roundStartedAt":' .. tostring(sensor.roundStartedAt)
    end
    if finite(sensor.scanS) then bits = bits .. ',"scanS":' .. tostring(sensor.scanS) end -- 1222a：本輪掃描起點弧長（取樣相位）
    if finite(sensor.completedBandBias) then
        bits = bits .. ',"completedBandBias":' .. tostring(sensor.completedBandBias)
    end
    -- 寬帶級（Sensor wideDoneLevel：1／2；一般帶 0 不寫）：復盤分得出這張快照是哪一級寬帶（1006 停點寬帶淨空／一般帶判堵交替）
    if finite(sensor.wideDoneLevel) and sensor.wideDoneLevel > 0 then
        bits = bits .. ',"wideDoneLevel":' .. tostring(sensor.wideDoneLevel)
    end
    if finite(sensor.requestedAheadM) then bits = bits .. ',"requestedAheadM":' .. tostring(sensor.requestedAheadM) end
    if finite(sensor.affordableAheadM) then bits = bits .. ',"affordableAheadM":' .. tostring(sensor.affordableAheadM) end
    if finite(sensor.effectiveAheadM) then bits = bits .. ',"effectiveAheadM":' .. tostring(sensor.effectiveAheadM) end
    if finite(sensor.frameEwmaMs) then bits = bits .. ',"frameEwmaMs":' .. tostring(sensor.frameEwmaMs) end
    return bits .. near .. "}"
end

local function isCritical(mode, err)
    if finite(err) then
        local a = err
        if a < 0 then a = -a end
        if a >= CRITICAL_ERR_RAD then return true end
    end
    if type(mode) == "string" then
        return mode == "blocked" or mode == "dodging" or mode == "offroad"
            or mode == "unstick" or mode == "rehitch" -- rehitch：自動掛回（1011a）
    end
    return false
end

-- 環境印記（session 一次；2026-09-02 玩家 log 復盤：車型 script 名推不出是哪個
-- MOD／哪一版，主 MOD 與依賴庫版本也只有 console.txt 才有）：game＝
-- `getCore():getVersion()`（Core.java:2871-2873＝"42.20.4 <git rev>"；舊版用
-- getVersionNumber 只有 "42.20"，少了修訂號；原版用例 ISVersionWaterMark.lua:80）、
-- mode＝"mp"／"sp"（`isClient()`：MP 客戶端含遊戲內主機；回報表單不再要玩家自填）、
-- mods＝"id@modversion;…"（`getActivatedMods`＝LuaManager.java:7438、
-- `getModInfoByID`＝:5368、`getModVersion`＝ChooseGameInfo.java:696；原版走訪同款
-- ISPauseModListUI.lua:19-22）。任一 API 缺席／拋錯就整欄省略，不因環境印記讓
-- session 起不來。
local function envStamp(playerNum)
    local bits = ""
    local okG, game = pcall(function() return getCore():getVersion() end)
    if okG and type(game) == "string" and game ~= "" then
        bits = bits .. ',"game":' .. jstr(game)
    end
    local okC, client = pcall(isClient)
    if okC and type(client) == "boolean" then
        bits = bits .. ',"mode":' .. jstr(client and "mp" or "sp")
    end
    local okM, mods = pcall(function()
        local list = getActivatedMods()
        local parts, n = {}, 0
        for i = 0, list:size() - 1 do
            local id = list:get(i)
            local info = getModInfoByID(id)
            local v = info and info:getModVersion() or ""
            n = n + 1
            parts[n] = tostring(id) .. "@" .. tostring(v)
        end
        return n > 0 and table.concat(parts, ";", 1, n) or nil
    end)
    if okM and type(mods) == "string" then
        bits = bits .. ',"mods":' .. jstr(mods)
    end
    -- opts（0904i）：影響行駛決策的玩家選項與沙盒值。2026-09-04 s036-s043 復盤只能從
    -- 「零筆 detour 事件」反推自動改道是關的——header 不記，事件缺席分不出「關著」
    -- 與「沒走到」。每項各自 pcall，缺席就省略該項。
    local hud = MDAD and MDAD.HUD
    local sandbox = MDAD and MDAD.sandbox
    local parts, n = {}, 0
    local function put(k, fn, arg)
        if type(fn) ~= "function" then return end
        local ok, v = pcall(fn, arg)
        if ok and v ~= nil then n = n + 1; parts[n] = k .. "=" .. tostring(v) end
    end
    if type(hud) == "table" then
        put("detour", hud.autoDetour)
        put("side", hud.sideEscape)       -- 側向脫困（1006 實驗、預設關；前後皆堵起手時讀）
        put("voice", hud.voiceEnabled)
        put("resume", hud.manualResumeMs)  -- 0＝介入即關閉；>0＝放手後 N ms 恢復（0906a）
        put("uturn", hud.uturnMode)        -- gentle／fast（0906b；每次調頭開始讀，途中改要看 uturn 事件）
        put("zdodge", hud.zombieDodge)     -- 殭屍軟縫開關（0906c；每輪掃描完成讀）
        put("adodge", hud.animalDodge)     -- 閃避動物 1 關／2 大型／3 全部（1005 soft；每輪掃描完成讀）
        put("perception", hud.perceptionDistance)
    end
    local driver = MDAD and MDAD.Drive
    if type(driver) == "table" then
        put("style", driver.getStyle, playerNum)
        put("gear", driver.getGear, playerNum)
        -- 殭屍／屍體減速（1006）：沙盒政策×玩家偏好合成後的 session 快取（Drive.hudState 第 4／5 值；改行駛決策的 cap 與軟縫）
        if type(driver.hudState) == "function" then
            local ok, _, _, _, zs, cs = pcall(driver.hudState, playerNum)
            if ok and zs ~= nil then n = n + 1; parts[n] = "zslow=" .. tostring(zs) end
            if ok and cs ~= nil then n = n + 1; parts[n] = "cslow=" .. tostring(cs) end
        end
    end
    put("policy", sandbox, "ObstaclePolicy")
    put("maxKmh", sandbox, "AutoDriveMaxSpeed")
    put("laneBias", sandbox, "RightLaneBias")
    put("aslow", sandbox, "AnimalSlowdown") -- 動物停等 1 關／2 大型／3 全部（1005 soft）
    put("readheal", sandbox, "AllowReadAndHeal") -- 行進中看書、治療自己（GH#18）；不影響行駛，「看不了書」的回報先看它
    if n > 0 then
        bits = bits .. ',"opts":' .. jstr(table.concat(parts, ";", 1, n))
    end
    return bits
end
D.envStamp = envStamp -- 同上

local function encodeHeader(slot, now, days, profile, drive, part, contFile, playerNum)
    local b = MDAD and MDAD.BUILD
    if type(b) ~= "string" then b = "" end
    -- rev＝開發版本戳（MDAD.Drive.REV；2026-09-02 使用者裁定：兩次「實測跑到
    -- 修前版」都靠 mtime 考古才發現——header 直接帶戳，一眼判版本）
    local rev = MDAD and MDAD.Drive and MDAD.Drive.REV
    if type(rev) ~= "string" then rev = "" end
    local pjson = "null"
    if type(profile) == "table" then pjson = encodeProfile(profile) end
    -- drive／part／cont（0904d 接續檔）：同一趟自駕跨檔時 drive 相同、part 遞增、
    -- cont＝前一檔名；第一檔 cont 缺席。parseHeader 只認 slot／ts，欄位純 additive。
    local chain = ',"drive":' .. jnum(drive or now) .. ',"part":' .. jnum(part or 1)
    if type(contFile) == "string" and contFile ~= "" then
        chain = chain .. ',"cont":' .. jstr(contFile)
    end
    return '{"v":1,"t":"h","slot":' .. slot .. ',"ts":' .. jnum(now)
        .. ',"ret":' .. days .. ',"build":' .. jstr(b) .. ',"rev":' .. jstr(rev)
        .. chain
        .. envStamp(playerNum)
        .. ',"profile":' .. pjson .. '}'
end

-- schema v1 相容：既有欄位一個都不改名、不改語意，新欄位純 additive。
-- 新欄位全是純量（沒有每幀 table）：pm＝replan 的離場分類、rs／bs＝沿線弧長與
-- 煞停錨、dm／dn＝承諾剖面的餘裕與掃掠淨距、rb＝路面對中校正、bhx／bhy＝掃掠
-- 真命中的世界座標、fi＝follower 投影游標、cr＝這一幀採用的 10Hz 判定、
-- bl／dg／or／cn／cp＝blocked／dodging／offroad／corner-latch／耦力調頭。
-- Phase A 物理狀態（最後一參 phys table，缺席＝舊簽章）：po／ib＝Java
-- isDoingOffroad／isBraking、sk＝minWheelSkid、vl／vt＝縱／橫向速度、
-- es／tn／rgs＝引擎轉速／檔位／regulatorSpeed、el／ld＝期望車道與橫偏、
-- ch／cbl／cdg＝綁定 cap 原因與既有檔位；Phase F/G 再 additive fullGate／
-- gateReason／cmdV／cmdA／jerkBypass／curveKappa／visibilityCap／fillet 與 dodge caps。
-- 為什麼要這些：舊 sample 缺 pm，無法直接看出 replan 是否走 offroad-suppress；
-- 也缺 cp，無法區分真正耦力旋轉與一般橫推。倒車脫困仍由 unstick event／mode
-- 與負 spd 判讀；cp 不代表倒車（2026-08-31 實機分析）。
local function encodePhys(phys)
    if type(phys) ~= "table" then return "" end
    local bits = ""
    local function addBool(src, json)
        local v = phys[src]
        if v == true then
            bits = bits .. ',"' .. json .. '":true'
        elseif v == false then
            bits = bits .. ',"' .. json .. '":false'
        end
    end
    local function addNum(src, json)
        local v = phys[src]
        if finite(v) then bits = bits .. ',"' .. json .. '":' .. tostring(v) end
    end
    local function addStr(src, json)
        local v = phys[src]
        if type(v) == "string" then bits = bits .. ',"' .. json .. '":' .. jstr(v) end
    end
    addBool("physicalOffroad", "po")
    addBool("isBraking", "ib")
    addNum("minWheelSkid", "sk")
    addNum("vLong", "vl")
    addNum("vLat", "vt")
    addNum("engineSpeed", "es")
    addNum("transmissionNumber", "tn")
    addNum("regulatorSpeed", "rgs")
    addNum("fuelPercent", "fu")
    addNum("physZ", "pz")             -- 1110c：物理原點相對所在樓層的高度（樓層單位，×2.44949＝m；低於約 −0.1＝低於地板）
    addNum("upDot", "vup")            -- 1110c：本車 getUpVectorDot（1＝正立；掛車的是 tup）
    addNum("expectedLane", "el")
    addNum("latDev", "ld")
    -- 1004a：常駐線與軟縫 lane——el 偏離 rsd 時看得出是誰持有（lc 鏈、dg 繞行、ra 回線、zln 殭屍軟縫）
    addNum("residentBias", "rsd")
    addNum("residentLane", "rsl")      -- 1010：鏈式停留時夾過路寬的常駐線（只在 lc 時寫；rsd 是未夾原值）
    addNum("zombieLane", "zln")
    -- 1005 soft：zk0＝軟縫這次縫是貼路緣（keep 0）找到的；shk／shm＝動物或玩家停等目標種類／停住累計 ms；
    -- scr＝動物等待到期後爬行中（皆有才寫）
    addBool("zombieKeep0", "zk0")
    addStr("softHoldKind", "shk")
    addNum("softHoldMs", "shm")
    addBool("softCrawl", "scr")
    addBool("walkinUnseen", "swu") -- 1226z：停等的玩家從掃描消失、還在等（Driver Drive.walkinHold；有才寫）
    -- 1005 soft4：sgc＝只在減速名單的動物（gentle）接近帽 km/h；scm＝動物爬行累計 ms（皆有才寫）
    addNum("softGentleCap", "sgc")
    addNum("softCrawlMs", "scm")
    addStr("roadState", "rst")
    addNum("roadLo", "rlo")
    addNum("roadHi", "rhi")
    addNum("unloadedS", "us")
    addNum("scanEndS", "sce")        -- 1013a：中央帶掃描終點弧長（us 是任何一帶最近的未載入格；兩者比對看外側帶截短）
    addStr("activeCapReason", "acr")
    addNum("capSensor", "csen")
    addNum("capGear", "cg")
    addNum("capPerception", "cpc")
    addNum("capWarm", "cw")
    addNum("capOffroad", "cof")
    addNum("capHeading", "ch")
    addNum("capBlocked", "cbl")
    addNum("capDodge", "cdg")
    addNum("etaSec", "eta")           -- 1005i：HUD 預計剩餘秒數（計畫剩餘×k；Drive.etaTick）
    addNum("etaK", "etk")             -- 1005i：預計剩餘的修正倍率 k（實際行進秒÷計畫行進秒，含先驗）
    addNum("navVersion", "nv")
    addNum("currentSurfaceId", "sid")
    addStr("currentSurface", "surf")
    addNum("currentSegWidth", "sw")
    addStr("controlState", "ctl")
    addBool("adaptive", "ad")
    addBool("raining", "rn")
    addBool("returnActive", "ra")
    addBool("returnUnsafe", "ru")
    addBool("returnHold", "rh")
    addBool("returnCapacityFault", "rcf")
    addBool("followHold", "fh")       -- 1013b：會車／跟車停等（Driver s.followHold）
    addBool("surfaceMismatch", "sm")
    addNum("tractionKey", "tk")
    addNum("runtimeMass", "rm")
    addNum("priorAccel", "pa")
    addNum("priorCoast", "pco")
    addNum("priorBrake", "pb")
    addNum("priorLat", "pl")
    addNum("safeAccel", "sa")
    addNum("safeBrake", "sb")
    addNum("safeLat", "sl")
    addNum("accelConfidence", "acf")
    addNum("coastConfidence", "ccf")
    addNum("coastLower", "cl")
    addNum("accelLower", "al")
    addNum("brakeConfidence", "bcf")
    addNum("brakeLower", "bal")
    addNum("yawConfidence", "ycf")
    addNum("yawLower", "yl")
    addNum("steeringKappa", "kap")
    addNum("capReturn", "crt")
    addBool("fullGate", "fullGate")
    addStr("gateReason", "gateReason")
    addNum("cmdV", "cmdV")
    addNum("cmdA", "cmdA")
    addNum("followerTarget", "ftg") -- 0907e：剖面原始目標／cap 後 desired（tgt 只是 jerk 後的命令）
    addNum("desiredTarget", "des")
    addNum("assistForce", "af")
    addNum("accelAssist", "aca")      -- 1001i：加速輔助補的加速度（m/s²；Drive.accelAssistForce）
    addNum("assistBoost", "asb")      -- 1004e：越野推力遞增倍率（TUNE.ASSIST_BOOST_*；1＝沒遞增，省略）
    addNum("relayN", "rly")           -- 1001i：本輪接到快照尾端的伺服器轉送遠方車台數（Drive.mergeRelay）
    addNum("bushContact", "bsh")      -- 1004d：本幀抵消阻力的樹叢數（Drive.bushCancel；0＝沒碰到，省略）
    addNum("foreignImpulseN", "fip")  -- 1012h：自駕中擋下的其他 MOD addImpulse 累計數（Drive.impulseGuard；沒擋過＝省略）
    addNum("brakeAssistForce", "baf")
    addStr("jerkBypass", "jerkBypass")
    addNum("curveKappa", "curveKappa")
    addBool("curveValid", "curveValid")
    addBool("curveHardActive", "curveHardActive")
    addNum("ffSteer", "sff")
    addStr("exitCut", "xcw")          -- 1008：出弧殘餘轉角被收掉的原因（ff＝反向弧前饋、yaw＝車已反向轉、kink＝車前反向轉角；到下一個出弧前保留）
    addBool("laneHold", "lth")        -- 1014c：弧出口後車道 ramp 續追切線中（MDADFollower.laneRampHold；只寫 true）
    addNum("yawGain", "yg")
    addNum("yawGainHi", "ygh")        -- 0928m：高速弧段學到的 yaw 增益（前饋補足用）
    addNum("yawGainFb", "ygf")        -- 1001h：回授正規化用的無偏 yaw 增益（yaw、steer 各自平均再相除）
    addNum("appliedSteer", "ast")
    addNum("routeHeadingError", "att")
    addNum("kinkExitS", "kxs")
    addNum("curveCap", "curveCap")
    addNum("visibilityCap", "visibilityCap")
    addNum("visibilityHardKmh", "vhk")
    addNum("visHold", "vho")          -- 巡航帳假設的前緣停滯保持剩餘秒數
    addNum("visRoundS", "vrs")        -- 掃描輪時 EWMA（秒）
    addNum("visAssistDecel", "vad")   -- 巡航減速輔助補的減速度（m/s²）
    addStr("visAssistWhy", "vaw")     -- 1002a：減速輔助追的帳（vis／profile／lane／dodge／blocked／proof／lag／defer／zombie-lane／traffic；不鎖輪硬煞＝其理由）
    addNum("towPhi", "tph")           -- 拖掛折角（rad）
    addNum("towUp", "tup")            -- 拖掛 upVectorDot（<0.8 原版拆掛）
    addNum("towDecel", "tda")         -- 施給掛車的減速度（m/s²；0929o 拖車減速分攤）
    addStr("towBrake", "tbw")          -- 拖車不鎖輪硬煞的理由（0929p Drive.hardBrake；空＝本幀沒走）
    addStr("handsBusy", "hbz")         -- 1109：硬煞那幀駕駛手上忙（aim＝舉雙手槍械、load＝裝彈；鎖輪無效、改不鎖輪；空＝沒有）
    -- 1008 拖車樣本（MDADTrailer.sampleState，每筆取樣讀一次）：掛車車位相對牽引車的縱向（車頭正）／橫向（右正，同 nb）m、
    -- 掛車 km/h、兩掛點世界距離 m（同 tow lost 的 hd）
    addNum("towLon", "tlo")
    addNum("towLat", "tla")
    addNum("towKmh", "tkm")
    addNum("towHd", "thd")
    addNum("towArcR", "tar")          -- 1008：車所在段是拖車改寫弧＝規劃半徑（m；Trailer.shape segArcR；不是弧＝省略）
    addNum("towKcap", "tkc")          -- 1017e：取樣間拖車曲率上限（Drive.towTurnR）收到的最小 steer 倍率（沒收＝省略）
    addNum("alignTol", "atl")         -- 1017e：拖車 capReason=align 時 align 閘的橫向容許 m（Drive.alignLatTol）
    addNum("alignDev", "adv")         -- 1017e：同上，當下橫向偏差 m
    addNum("curveVerifiedUntilS", "curveVerifiedUntilS")
    addNum("filletN", "filletN")
    addNum("filletFallbackN", "filletFallbackN")
    addNum("dodgeKappa", "dodgeKappa")
    addNum("dodgeClearance", "dodgeClearance")
    addNum("dodgeCurveCap", "dodgeCurveCap")
    addNum("dodgeClearanceCap", "dodgeClearanceCap")
    addNum("dodgeVisibilityCap", "dodgeVisibilityCap")
    addNum("dodgeSpaceCap", "dodgeSpaceCap")
    addBool("dodgeEntryPassed", "dodgeEntryPassed")
    addNum("dodgeDesignSpeed", "dodgeDesignSpeed")
    addNum("dodgeBaseCap", "dodgeBaseCap")
    addNum("dodgeApproachCap", "dodgeApproachCap")
    addNum("zombieLaneCap", "zombieLaneCap")
    addBool("dodgeCapPending", "dodgeCapPending")
    addNum("dodgeSpeedCap", "dodgeSpeedCap")
    addNum("dodgeHoldCap", "dhc") -- 0907c：保持段帽（entry 已過、未到 c）
    addNum("dodgeNextStopS", "dodgeNextStopS")
    addNum("dodgeNextCap", "dodgeNextCap")
    addNum("dodgeEnvN", "dodgeEnvN")
    addNum("swingCap", "swc")         -- issue #23：承諾線經過的急彎裡最低的出彎限速（Drive.swingLimit；沒有急彎＝沒有這鍵）
    addNum("dodgeNextX", "dodgeNextX")
    addNum("dodgeNextY", "dodgeNextY")
    addNum("dodgeNextR", "dodgeNextR")
    addNum("dodgeClass", "dodgeClass")
    addStr("verifyLineReason", "verifyLineReason")
    addNum("proofHitS", "phs")        -- 1005：證明線掃掠命中的車身取樣弧長（gate sweep 接近包絡的終點；同 rs 座標）
    addNum("proofHitN", "phn")        -- 1006：證明線同一點連續命中的輪數（≥ PROOF_STOP_ROUNDS：包絡在命中前停住、規劃當擋線）
    addNum("lagGuardCap", "lgc")      -- 1006c：實測落後量守門的接近包絡（規劃線＋實測橫偏的預測車身碰到的硬點；capReason lag）
    addNum("proofTightCap", "ptc")    -- 1006p：停下之後窄線爬行的接近包絡（出口 PROOF_TIGHT_KMH；capReason proof-tight）
    addNum("proofKappa", "proofKappa")
    addNum("proofCurveCap", "proofCurveCap")
    addNum("laneCurveEnvelope", "laneCurveEnvelope")
    addNum("envelopeBuildLat", "envelopeBuildLat")
    addNum("envelopeBuildCoast", "envelopeBuildCoast")
    addStr("dodgeBuildReason", "dodgeBuildReason")
    addStr("dodgeBlockReason", "dodgeBlockReason")
    addNum("dodgeCommittedLength", "dodgeCommittedLength")
    addStr("stateError", "stateError")
    addBool("invalid", "invalid")
    -- 本幀速度裁決者與 gate 狀態（2026-09-01 使用者指示補齊離線可判數據）
    addStr("capReason", "capReason")
    addStr("minExecFrom", "mef") -- 0907b：cap=min-exec 時被抬前的理由（只在該幀送）
    addStr("sensorCapReason", "sensorCapReason")
    addStr("gateReasonNow", "gateReasonNow")
    addBool("fullGateNow", "fullGateNow")
    addNum("visCap", "visCap")
    addStr("holdReason", "holdReason")
    addStr("intent", "intent")
    -- 2026-09-04 issue #1/#2 復盤缺口：hard-brake 裁決者／本幀是否 forceBrake／幀時
    addStr("hardBrakeReason", "hbr")
    addBool("forceBrakeThis", "fbt")
    addNum("forceBrakeLeft", "fbl") -- 0907f：閂鎖剩餘 ms／最後觸發原因（fbt 只記當幀會漏採）
    addStr("forceBrakeWhy", "fbw")
    addNum("frameMs", "fdt")
    -- 主迴圈後備（1130b，Driver Drive.watchdog；只在後備中有值）：這一步的補償倍率、兩次 OnTick 之間引擎跑了幾幀、
    -- 累計牆鐘 ÷ 累計補償後時間（≈1＝補到位）、後備中被略過的 OnPlayerUpdate 次數（>0＝它間歇活著）、
    -- 物理被引擎關成靜態、推力改走撞物件清單的次數（1201c Drive.wakePush；>0＝沒繞過前這些推力會被吃掉）
    addNum("loopK", "lk")
    addNum("loopTicks", "ltk")
    addNum("loopRatio", "lgr")
    addNum("loopOpu", "lon")
    addNum("loopWake", "lwk")
    addNum("replanMs", "rpm")         -- replan 牆鐘 ms（前後兩次 getTimestampMs，最多 4 Hz；現場分佈，歸因用 GameProfiler）
    addNum("replanSweeps", "rpw")     -- 該次 replan 的 sweepLine 掃掠數
    addNum("replanHn", "rph")         -- 該次 replan 的硬點數（hardN）
    -- 0928a：前方區域未載入等待（引擎煞車）／車身 yaw 率與 ESC 收掉比例／起步近物限速與前半車身淨距
    addBool("areaWait", "awt")
    addNum("yawRate", "yr")
    addNum("zeroKmh", "zkm")       -- 1225r：車速表被引擎歸零（壓到交通錐）、轉向改用的實際前進速度 km/h（平常省略）
    addNum("escScale", "esc")
    addBool("startGuard", "sg")
    addNum("frontClearance", "fcl")
    addBool("lowFps", "lfs") -- 0929c：卡頓降速狀態（只在為真時寫）
    addNum("fbNorm", "fbk")        -- 0929j：回授依轉向增益正規化的倍率（1＝未放大）
    addNum("armExt", "arx")        -- 1005：高速力臂延伸倍率 K（力臂×K、側推÷K；1＝未延伸，省略）
    addNum("keepArc", "kra")       -- 1123b：常駐線被弧上外漂預算收時那個硬點的預算 m（Drive.keepRightShy；沒有＝省略）
    addNum("keepRamp", "krr")      -- 1126：kra 裡 S 彎相加的放回量 m（Drive.shyBudget；沒相加＝省略）
    addNum("keepWant", "krw")      -- 1126：kra 收完的靠右目標 m（沒有 kra＝省略）
    addNum("xtOut", "xto")         -- 1012d：弧上往彎外偏的 cross-track 外漂倍率（MDADDynamics.arcOutwardScale；1＝未加權，省略）
    addBool("dodgeAlignHold", "dah") -- 0929j：繞行未對正、帽夾在目前車速（只在為真時寫）
    -- 0904j 鏈式停留：lc＝常駐 lane 暫時＝停留 offL；dodgeTier 帶 -stay／-nudge／-physical
    addBool("laneChained", "lc")
    addStr("dodgeTier", "tier")
    -- 2026-10-10 遙測補強（皆有值才寫）：
    addNum("yawPeak", "yrp")          -- 上一筆取樣到這一筆之間的最大 |yr|（rad/s；閂到下一筆，比照 fbl／xcw）
    addStr("guardWhy", "gw")          -- 1222a：承諾中上一個守護輪為什麼重驗原線（moving／grew／new／table／pass；沒重驗＝省略）
    addStr("hardBrakeLatch", "hbp")   -- 上一筆取樣到這一筆之間最後一個 hard-brake 理由（閂到下一筆；hbr 只記當幀）
    addNum("trfLeadGap", "tlg")       -- 跟車 lead 車距 m（Drive.trafficScan 每輪寫；沒 lead＝省略）
    addNum("trfLeadV", "tlv")         -- 跟車 lead 沿線速度 m/s（倒退或對向夾 0；1017b 起＝min(回報, 差分)）
    addNum("trfLeadVd", "tlvd")       -- 1017b：同一台前車連兩輪的弧長差分速度 m/s（Drive.followLead；還沒差分＝省略）
    addStr("zombieWhy", "zwh")        -- 殭屍軟縫本輪選縫理由（s.zombieWhy；none／未持有＝省略）
    addNum("zombieWant", "zwt")       -- 殭屍軟縫本輪目標 lane（zwh 有寫才寫）
    -- 1013a 速度損失拆帳與 MP 首見（皆有值才寫）：
    addStr("profileWhy", "pw")        -- capReason 空時 Follower 剖面由哪一項綁（coast／stop／max／arc／look／err／start／kink／rot／arr；? ＝沒記到）
    addNum("profileKmh", "pv")        -- 同上那幀的 fstate.profileSpeedKmh（姿態帽之前的剖面值）
    addStr("visAcct", "vac")          -- capReason visibility 時巡航帽由哪本帳綁：cruise／hold（前緣停滯保持）／term（前緣＝終點）
    addNum("visCruiseCap", "vcc")     -- 1017：同上時巡航帳的帽 km/h（term＝終點帳）
    addNum("visHoldCap", "vhc")       -- 1017：同上時前緣停滯保持帳的帽 km/h（term 時缺）
    addStr("brakeReject", "blr")      -- 1017：上一筆以來結束、沒學到觀測的 forceBrake 窗的拒收理由（Driver Drive.brakeRejNote）
    addNum("visAdvMs", "vfi")         -- 可視前緣兩次前進的間隔 ms（閂到下一筆，寫出後清）
    addNum("nextArc", "na")           -- 前方 200m 內下一段弧起點的弧長距離 m（在弧上或沒有＝省略）
    if type(phys.firstSeen) == "string" then bits = bits .. ',"vfs":' .. phys.firstSeen end -- 他車首見 [[m, 停著 1／0, s, l, 本車 km/h],…]（Driver 組好的數字陣列）
    return bits
end

-- 拖車 tup 的最近幾筆（1008 tow-sync 分類用）：固定 TUP_N 格、新的放第 1 格往後挪（不用 %），表在第一次拖車取樣時配一次；
-- 這筆沒有 tup（不拖車、沒 phys）就清空。
local TUP_N = 6
local function tupRecord(s, now, tup)
    if not finite(tup) then s.tupN = 0; return end
    local tt, tv = s.tupT, s.tupV
    if not tt then
        tt, tv = {}, {}
        s.tupT, s.tupV = tt, tv
    end
    local n = s.tupN or 0
    if n < TUP_N then n = n + 1 end
    for k = n, 2, -1 do tt[k], tv[k] = tt[k - 1], tv[k - 1] end
    tt[1], tv[1] = now, tup
    s.tupN = n
end

-- 往前 win ms（含本筆）內 tup「先高後低」的最大降幅；不到兩筆＝nil（量不出來）。
local function tupDrop(s, now, win)
    local n = s.tupN or 0
    if n < 2 or not finite(win) then return nil end
    local hi, drop = nil, 0
    for k = n, 1, -1 do -- 由舊到新
        if now - s.tupT[k] <= win then
            local v = s.tupV[k]
            if hi == nil or v > hi then hi = v end
            if hi - v > drop then drop = hi - v end
        end
    end
    return drop
end

-- 取樣的上升緣與瞬移（D.sample 每筆取樣、編碼之前跑一次；狀態記在取樣閘門擁有者 s，不配 table）：
--   contact＝footprint 命中由假轉真；impact＝與上傳片段同一個單筆門檻（MDADUpload.impactLike：前一筆→本筆的掉速、
--   原始間隔、位移）由假轉真；teleport＝MDADUpload.teleportLike（伺服器拉回，1006）。回 force（encodeSensor 強制寫 near）。
--   s.edgeImp／s.edgeTp 為真時 edgeSpd／edgeSv／edgeGap／edgeMoved／edgeOldX／edgeOldY＝前一筆車速（絕對值／有號）、
--   原始間隔、位移、前一筆座標，供 D.sample 發 impact／teleport 事件、掃 nb 與分類（1008）；edgeTkm（1021）＝掛車 |km/h|
--   本筆減前一筆（任一筆沒有 tkm＝nil；impactClass tow-slack）。
--   s.impCls＝本段撞擊的分類（D.sample 在上升緣寫、整段沿用），本筆不過 impactLike 就清掉。
local function sampleEdges(s, now, x, y, speed, phys, footprintBlocked)
    local fb = footprintBlocked == true
    local fbl = type(phys) == "table" and phys.forceBrakeLeft or nil
    local locked = finite(fbl) and fbl > 0
    local spd = finite(speed) and (speed < 0 and -speed or speed) or nil
    local tkm = type(phys) == "table" and phys.towKmh or nil
    if not finite(tkm) then tkm = nil elseif tkm < 0 then tkm = -tkm end
    local px, py = s.nearX, s.nearY
    local moved = nil
    if px and finite(x) and finite(y) then moved = math.sqrt((x - px) * (x - px) + (y - py) * (y - py)) end
    local gap = finite(s.nearTs) and now - s.nearTs or nil
    local U = MDADUpload
    local can = spd ~= nil and gap ~= nil and type(U) == "table" and type(U.impactLike) == "function"
        and type(U.teleportLike) == "function"
    local imp = can and U.impactLike(s.nearSpd, spd, gap, locked or s.nearLocked == true, moved) or false
    local tp = can and U.teleportLike(s.nearSpd, spd, gap, moved) or false
    s.edgeImp, s.edgeTp = imp and s.nearImp ~= true, tp
    if s.edgeImp or tp then
        s.edgeSpd, s.edgeGap, s.edgeMoved, s.edgeOldX, s.edgeOldY = s.nearSpd, gap, moved, px, py
        s.edgeSv = s.nearSv
        s.edgeTkm = tkm and s.nearTkm and tkm - s.nearTkm or nil
    end
    if not imp then s.impCls = nil end
    tupRecord(s, now, type(phys) == "table" and phys.towUp or nil)
    local force = (fb and s.nearFb ~= true) or s.edgeImp
    s.nearFb, s.nearImp, s.nearSpd, s.nearTs, s.nearLocked = fb, imp, spd, now, locked
    s.nearSv = finite(speed) and speed or nil
    s.nearTkm = tkm
    if finite(x) and finite(y) then s.nearX, s.nearY = x, y else s.nearX, s.nearY = nil, nil end
    return force
end

-- 撞擊上升緣那一筆的不分帶近物（1006）：感知只收走廊帶內，帶外的殭屍／動物／玩家／車撞上來時點雲全空，正式服
-- 9 次「高速、感知全空」的撞擊定不了罪。只在上升緣掃一次：車位 NB_R 方框內逐格 getMovingObjects（同 Sensor 的
-- 動態物件來源；動物／玩家照 MDADSensor.softKindOf 的排除：死亡、被抱、在車上）取殭屍／動物／玩家；車輛走
-- cell:getVehicles() 全域列舉（MP 靜止車的格註冊不可靠，同 Sensor 註解），NB_V_R 內、排除自己與掛車。
-- 每類只留最近一筆 [距離, 縱向（車頭正）, 橫向（右正）]（m，距離量車心到物件中心），車再帶 km/h（倒車為負）。
-- 1008 加屍體 c：同一方框逐格 getStaticMovingObjects 的 IsoDeadBody（同 Sensor 的屍體來源），每格各自 pcall——讀不到只少 c。
-- 範圍內都沒有＝"nb":{}（掃了、沒有）；任何 getter 失敗＝整欄不寫。
-- 第二回傳 near（1008 tow-sync 分類）：true＝方框內有殭屍／動物／玩家／屍體或 NB_R 內有車；false＝都沒有；
-- nil＝沒掃成，或什麼都沒找到但屍體沒讀成。
-- 1013f：動物 a 也收剛死的——撞死的動物在死亡動畫期間仍是 getMovingObjects 裡 isDead() 的 IsoAnimal（softKindOf 回 nil，
-- 規劃語意不動），動畫完才 becomeCorpse 成 isAnimal() 的 IsoDeadBody（同時照舊算進屍體 c）；屍體只收死亡 NB_DEAD_H 遊戲
-- 小時內的（路上舊屍不冒充這次撞的）。死的與活的一起比最近，死的第 6 項＝1（第 4、5 項讀不到寫 null 佔位）。
-- 正式服 0.29.x 226 次撞擊 65 次 nb={}：撞死的小動物當幀被 softKindOf 排掉，小動物撞擊拆不出碰撞 KPI。
-- 第三、四回傳（1021 small-animal／tow-slack 分類，MDADUpload.impactClass；1021h 改成掃描時逐隻判，不只看最近那隻）：
-- 貼車＝|縱向| ≤ hl＋IMPACT_TOUCH_PAD 且 |橫向| ≤ hw＋pad（hl／hw＝本車半長／半寬，世界座標未取整）。
--   akg＝所有貼車動物（活的、死亡動畫中、NB_DEAD_H 內的動物屍體）裡最重的體重 kg；有一隻讀不到體重＝1e9；沒有貼車的＝nil。
--   busy＝有任一隻殭屍／玩家貼車，或他車車心在 hl＋IMPACT_HALF_L（他車半長，nb 不帶對方幾何）＋pad 內＝true；都沒有＝false；
--   讀不到航向、車寬或 MDADUpload 常數＝nil（判不了就不排除，分類照算 hit）。
local NB_R = 8
local NB_V_R = 15
local NB_DEAD_H = 0.02 -- 遊戲小時（預設一天＝現實 1 小時時約 3 秒）
local function nearbyJson(pn, x, y, h, hl, hw)
    if not finite(x) or not finite(y) then return "" end
    local ok, out, near, akg, busy = pcall(function()
        local own = D.ownVehicle(pn)
        local cell = getCell()
        local z = math.floor(own and own:getZ() or 0)
        local tow = own and own:getVehicleTowing() or nil
        local towBy = own and own:getVehicleTowedBy() or nil
        local ch, sh = 1, 0
        if finite(h) then ch, sh = math.cos(h), math.sin(h) end
        local soft = MDADSensor and MDADSensor.softKindOf
        local zd, zx, zy, ad, ax, ay, pd, px, py, cd, cx, cy, am
        local adead = false -- 最近那隻動物是剛死的（am＝IsoAnimal 或 IsoDeadBody）
        local worldH = nil
        pcall(function() worldH = getGameTime():getWorldAgeHours() end)
        local cOk = true
        local U = MDADUpload
        local pad = type(U) == "table" and U.IMPACT_TOUCH_PAD or nil
        local canT = finite(pad) and finite(U.IMPACT_HALF_L) and finite(h) and finite(hl) and finite(hw)
        local busy, akg = nil, nil
        if canT then busy = false end
        local function touchAt(ox, oy)
            local dx, dy = ox - x, oy - y
            local s, l = dx * ch + dy * sh, dy * ch - dx * sh
            return (s < 0 and -s or s) <= hl + pad and (l < 0 and -l or l) <= hw + pad
        end
        local function animalTouch(o, ox, oy) -- 貼車動物：akg 取最重；讀不到體重＝1e9（不算小動物）
            if not canT or not touchAt(ox, oy) then return end
            local okW, w = pcall(function()
                if instanceof(o, "IsoDeadBody") then return o:getWeight() end
                local data = o:getData()
                return data and data:getWeight()
            end)
            if not okW or not finite(w) then w = 1e9 end
            if akg == nil or w > akg then akg = w end
        end
        for gy = math.floor(y - NB_R), math.floor(y + NB_R) do
            for gx = math.floor(x - NB_R), math.floor(x + NB_R) do
                local sq = cell:getGridSquare(gx, gy, z)
                if sq then
                    local movs = sq:getMovingObjects()
                    for i = 0, movs:size() - 1 do
                        local mo = movs:get(i)
                        local k = nil
                        if instanceof(mo, "IsoZombie") then k = "z" elseif soft then k = soft(mo, own) end
                        local dead = false
                        if k == nil and instanceof(mo, "IsoAnimal") and mo:isDead() and mo:getVehicle() == nil then
                            k, dead = "small", true -- 死亡動畫中的動物（nb 用，規劃不收）
                        end
                        if k then
                            local ox, oy = mo:getX(), mo:getY()
                            local d2 = (ox - x) * (ox - x) + (oy - y) * (oy - y)
                            if k == "z" or k == "player" then
                                if canT and touchAt(ox, oy) then busy = true end
                                if k == "z" then
                                    if zd == nil or d2 < zd then zd, zx, zy = d2, ox, oy end
                                elseif pd == nil or d2 < pd then
                                    pd, px, py = d2, ox, oy
                                end
                            else
                                animalTouch(mo, ox, oy)
                                if ad == nil or d2 < ad then
                                    ad, ax, ay, am, adead = d2, ox, oy, mo, dead -- animal／small（含剛死）
                                end
                            end
                        end
                    end
                    if cOk then
                        cOk = pcall(function()
                            local smovs = sq:getStaticMovingObjects()
                            for i = 0, smovs:size() - 1 do
                                local b = smovs:get(i)
                                if instanceof(b, "IsoDeadBody") then
                                    local ox, oy = b:getX(), b:getY()
                                    local d2 = (ox - x) * (ox - x) + (oy - y) * (oy - y)
                                    if cd == nil or d2 < cd then cd, cx, cy = d2, ox, oy end
                                    -- 剛變成屍體的動物（isAnimal、死亡 NB_DEAD_H 內）也進動物候選與貼車判定；讀不到就略過、不影響 c
                                    if worldH ~= nil then
                                        local okB, fresh = pcall(function()
                                            return b:isAnimal() and worldH - b:getDeathTime() <= NB_DEAD_H
                                        end)
                                        if okB and fresh == true then
                                            animalTouch(b, ox, oy)
                                            if ad == nil or d2 < ad then ad, ax, ay, am, adead = d2, ox, oy, b, true end
                                        end
                                    end
                                end
                            end
                        end)
                    end
                end
            end
        end
        local vd, vx, vy, vk = nil, nil, nil, nil
        local set = cell:getVehicles()
        local it = set and set:iterator()
        while it and it:hasNext() do
            local v = it:next()
            if v ~= own and v ~= tow and v ~= towBy then
                local ox, oy = v:getX(), v:getY()
                local d2 = (ox - x) * (ox - x) + (oy - y) * (oy - y)
                if d2 <= NB_V_R * NB_V_R and (vd == nil or d2 < vd) then vd, vx, vy, vk = d2, ox, oy, v end
            end
        end
        if canT and vd ~= nil then
            local vr = hl + U.IMPACT_HALF_L + pad
            if vd <= vr * vr then busy = true end
        end
        local function r2(v) return tostring(math.floor(v * 100 + 0.5) / 100) end
        local function one(key, d2, ox, oy)
            if d2 == nil then return nil end
            local dx, dy = ox - x, oy - y
            return '"' .. key .. '":[' .. r2(math.sqrt(d2)) .. "," .. r2(dx * ch + dy * sh) .. "," .. r2(dy * ch - dx * sh)
        end
        local parts, n = {}, 0
        local p = one("z", zd, zx, zy)
        if p then n = n + 1; parts[n] = p .. "]" end
        p = one("a", ad, ax, ay)
        if p then
            -- 2026-10-10：動物第 4、5 項＝物種（getAnimalType，IsoAnimal.java:1595；讀不到 null）、體重 kg（getData():getWeight()，
            -- AnimalData.getWeight；讀不到省略）；兩者都讀不到只留前 3 項。1013f：剛死的第 6 項＝1，第 4、5 項讀不到寫 null；
            -- 屍體的體重是 IsoDeadBody.getWeight（物種同名方法）
            local okA, typ, kg = pcall(function()
                if instanceof(am, "IsoDeadBody") then return am:getAnimalType(), am:getWeight() end
                local data = am:getData()
                return am:getAnimalType(), data and data:getWeight()
            end)
            if not okA then typ, kg = nil, nil end
            local ext = ""
            if adead then
                ext = "," .. (type(typ) == "string" and jstr(typ) or "null") .. "," .. (finite(kg) and r2(kg) or "null") .. ",1"
            elseif type(typ) == "string" or finite(kg) then
                ext = "," .. (type(typ) == "string" and jstr(typ) or "null") .. (finite(kg) and ("," .. r2(kg)) or "")
            end
            n = n + 1
            parts[n] = p .. ext .. "]"
        end
        p = one("p", pd, px, py)
        if p then n = n + 1; parts[n] = p .. "]" end
        p = one("v", vd, vx, vy)
        if p then
            -- 2026-10-10：車第 5、6 項＝vehicle id（BaseVehicle.getId）、有人駕駛 1／0（getDriver 非 nil）；各自 pcall、讀不到 null，
            -- 有這兩項時讀不到的 km/h 也寫 null 佔位（位置固定）
            local kmh = vk:getCurrentSpeedKmHour()
            local okI, vid = pcall(function() return vk:getId() end)
            local okD, drv = pcall(function() return vk:getDriver() end)
            n = n + 1
            parts[n] = p .. "," .. (finite(kmh) and tostring(math.floor(kmh * 10 + 0.5) / 10) or "null")
                .. "," .. (okI and finite(vid) and tostring(vid) or "null")
                .. "," .. (okD and (drv ~= nil and "1" or "0") or "null") .. "]"
        end
        p = cOk and one("c", cd, cx, cy) or nil
        if p then n = n + 1; parts[n] = p .. "]" end
        local hit = zd ~= nil or ad ~= nil or pd ~= nil or (cOk and cd ~= nil) or (vd ~= nil and vd <= NB_R * NB_R)
        local nearOut = hit or nil
        if not hit and cOk then nearOut = false end
        return ',"nb":{' .. table.concat(parts, ",", 1, n) .. "}", nearOut, akg, busy
    end)
    if ok and type(out) == "string" then return out, near, akg, busy end
    return ""
end

local function encodeSample(s, now, x, y, heading, speed, target, remaining, lat, err,
        steer, force, mode, gear, regulator, sensor, critical,
        planMode, routeS, blockS, dodgeMargin, dodgeNeed, roadBias,
        blockHitX, blockHitY, followerIdx,
        blocked, dodging, offroad, corner, coupled, phys,
        targetGen, routeGen, episodeId, progressState, attempt, ban,
        unstickDistance, rearStatus, reverseForce, remainingMs,
        actualClearance, plannedClearance, footprintBlocked, footHitX, footHitY)
    local mjson = "null"
    if type(mode) == "string" then
        mjson = jstr(mode)
    elseif type(mode) == "number" and finite(mode) then
        mjson = tostring(mode)
    end
    local extra = ""
    if type(sensor) == "table" then
        extra = ',"sen":' .. encodeSensor(s, sensor, s.nearForce == true)
    end
    if s.edgeImp then extra = extra .. (s.edgeNb or "") end
    extra = extra .. encodePhys(phys)
    local pmjson = "null"
    if type(planMode) == "string" then pmjson = jstr(planMode) end
    local plan = ',"pm":' .. pmjson
    -- 數值缺值就整欄不寫（不是寫 0）：0 是合法的弧長／餘裕，假 0 會讓分析誤判
    if finite(routeS) then plan = plan .. ',"rs":' .. tostring(routeS) end
    if finite(blockS) then plan = plan .. ',"bs":' .. tostring(blockS) end
    if finite(dodgeMargin) then plan = plan .. ',"dm":' .. tostring(dodgeMargin) end
    if finite(dodgeNeed) then plan = plan .. ',"dn":' .. tostring(dodgeNeed) end
    if finite(roadBias) then plan = plan .. ',"rb":' .. tostring(roadBias) end
    if finite(blockHitX) and finite(blockHitY) then
        plan = plan .. ',"bhx":' .. tostring(blockHitX)
            .. ',"bhy":' .. tostring(blockHitY)
    end
    if finite(followerIdx) then plan = plan .. ',"fi":' .. tostring(followerIdx) end
    if finite(targetGen) then plan = plan .. ',"tg":' .. tostring(targetGen) end
    if finite(routeGen) then plan = plan .. ',"rg":' .. tostring(routeGen) end
    if finite(episodeId) then plan = plan .. ',"eid":' .. tostring(episodeId) end
    if type(progressState) == "string" then
        plan = plan .. ',"ps":' .. jstr(progressState)
    end
    if finite(attempt) then plan = plan .. ',"ua":' .. tostring(attempt) end
    if finite(ban) then
        plan = plan .. ',"ban":' .. tostring(ban)
    elseif type(ban) == "boolean" then
        plan = plan .. ',"ban":' .. (ban and "true" or "false")
    end
    if finite(unstickDistance) then plan = plan .. ',"ud":' .. tostring(unstickDistance) end
    if type(rearStatus) == "string" then plan = plan .. ',"rear":' .. jstr(rearStatus) end
    if finite(reverseForce) then plan = plan .. ',"rf":' .. tostring(reverseForce) end
    if finite(remainingMs) then plan = plan .. ',"rms":' .. tostring(remainingMs) end
    if finite(actualClearance) then plan = plan .. ',"ac":' .. tostring(actualClearance) end
    if finite(plannedClearance) then plan = plan .. ',"pc":' .. tostring(plannedClearance) end
    if type(footprintBlocked) == "boolean" then
        plan = plan .. ',"fb":' .. (footprintBlocked and "true" or "false")
    end
    if finite(footHitX) and finite(footHitY) then
        plan = plan .. ',"fhx":' .. tostring(footHitX)
            .. ',"fhy":' .. tostring(footHitY)
    end
    return '{"t":"s","ts":' .. jnum(now)
        .. ',"x":' .. jnum(x)
        .. ',"y":' .. jnum(y)
        .. ',"h":' .. jnum(heading)
        .. ',"spd":' .. jnum(speed)
        .. ',"tgt":' .. jnum(target)
        .. ',"rem":' .. jnum(remaining)
        .. ',"lat":' .. jnum(lat)
        .. ',"err":' .. jnum(err)
        .. ',"st":' .. jnum(steer)
        .. ',"f":' .. jnum(force)
        .. ',"m":' .. mjson
        .. ',"g":' .. jnum(gear)
        .. ',"reg":' .. (regulator == true and "true" or "false")
        .. plan
        -- 布林一律寫出來（含 false）：碰撞那一幀「當時沒有 blocked」跟「這版沒有
        -- 這個欄位」必須分得開，缺欄位＝分析要猜，那就等於沒有證據。
        .. ',"cr":' .. (critical == true and "true" or "false")
        .. ',"bl":' .. (blocked == true and "true" or "false")
        .. ',"dg":' .. (dodging == true and "true" or "false")
        .. ',"or":' .. (offroad == true and "true" or "false")
        .. ',"cn":' .. (corner == true and "true" or "false")
        .. ',"cp":' .. (coupled == true and "true" or "false")
        .. extra .. '}'
end

local function encodeEvent(now, name, a)
    local line = '{"t":"e","ts":' .. jnum(now) .. ',"n":' .. jstr(tostring(name or ""))
    local function add(k, v)
        if v == nil then return end
        local tv = type(v)
        if tv == "number" then
            if finite(v) then line = line .. ',"' .. k .. '":' .. tostring(v) end
        elseif tv == "boolean" then
            line = line .. ',"' .. k .. '":' .. (v and "true" or "false")
        elseif tv == "string" then
            line = line .. ',"' .. k .. '":' .. jstr(v)
        end
    end
    if type(a) == "table" then
        local i = 1
        while i <= #EK do
            local k = EK[i]
            add(k, a[k])
            i = i + 1
        end
    end
    return line .. "}"
end

-- 原始路線快照（route cutover 一次性事件，離線重建 fillet／band 證明用）：
-- 把 src＝"x,y;…" 點列、srcW＝"w;…" 段寬、srcS＝"surface;…" 段面填進 payload
-- 後回傳同一張表（Driver 的 update 大函式 local／upvalue 槽緊，呼叫端零新 local）。
-- 超過 ROUTE_SRC_MAX 只截前段（事件的 pts 欄仍是真總數，讀者可辨截斷）；
-- route 沒有可用點列＝不填 src 三欄、srcC 與 rcu（rpt 照填）。
-- 1026g T14：srcC＝逐段自訂道路旗標 "1;0;…"（route.segCustom[i]＝true 記 1，與 srcW／srcS 同長、同樣截斷）；
-- 舊主 MOD 沒 segCustom＝不寫。rcu 只有整條線的段數，事故在不在自訂路上要逐段看。
local ROUTE_SRC_MAX = 512
function D.routeSource(route, payload)
    if type(payload) ~= "table" then payload = {} end
    if type(route) ~= "table" then return payload end
    -- 1018a：正式服有沒有套 RoadPatch 只有這裡看得到（套用成功主 MOD 不印 log、失敗只印在玩家 console）
    if type(route.patchState) == "string" then payload.rpt = route.patchState end
    if type(route.pts) ~= "table" then return payload end
    local pts = route.pts
    local n = #pts / 2
    if n < 2 or n % 1 ~= 0 then return payload end
    local custom = route.segCustom
    if type(custom) == "table" then
        local c = 0
        for i = 1, n - 1 do
            if custom[i] == true then c = c + 1 end
        end
        payload.rcu = c
    end
    if n > ROUTE_SRC_MAX then n = ROUTE_SRC_MAX end
    local widths, surfaces = route.segWidth, route.segSurface
    local sp, sw, ss = {}, {}, {}
    local sc = type(custom) == "table" and {} or nil
    for i = 1, n do
        sp[i] = jnum(pts[i * 2 - 1]) .. "," .. jnum(pts[i * 2])
        if i < n then
            local w = type(widths) == "table" and widths[i] or nil
            local sf = type(surfaces) == "table" and surfaces[i] or nil
            sw[i] = finite(w) and tostring(w) or ""
            ss[i] = type(sf) == "string" and sf or ""
            if sc then sc[i] = custom[i] == true and "1" or "0" end
        end
    end
    payload.src = table.concat(sp, ";", 1, n)
    payload.srcW = table.concat(sw, ";", 1, n - 1)
    payload.srcS = table.concat(ss, ";", 1, n - 1)
    if sc then payload.srcC = table.concat(sc, ";", 1, n - 1) end
    return payload
end

local function readPointer()
    if type(lastName) == "string"
            and string.match(lastName, "^session%-%d%d%d%.log$") then
        return lastName
    end
    local line = readLine1(LATEST)
    if type(line) ~= "string" then return nil end
    line = string.match(line, "^%s*(.-)%s*$") or line
    if string.match(line, "^session%-%d%d%d%.log$") then return line end
    return nil
end

-- Windows/PZ may reject getFileReader while the append writer is open. A live
-- session already passed the durable-header checkpoint, so it is safe to expose
-- its path without reopening the same file.
local function latestExists(name)
    for _, s in pairs(sessions) do
        if s and s.active and s.slot and slotFile(s.slot) == name then return true end
    end
    local slot = parseHeader(readLine1(DIR .. "/" .. name))
    return slot ~= nil and slotFile(slot) == name
end

-- 開一檔（D.start 的第 1 檔與 stopFull 的接續檔共用）：配槽、寫 header、durable
-- checkpoint、manifest／latest／index。回 session 或 nil；失敗路徑自行 halo／log。
-- drive／part／contFile＝同一趟自駕的串鏈資訊（第 1 檔 drive=now、part=1、cont=nil）。
openPart = function(pn, now, days, retainMs, profile, drive, part, contFile)
    cleanupExpired(now, retainMs)
    local slot = allocSlot(now, retainMs)
    if not slot then
        print(LOG .. "diagnostics slots full; session not recorded")
        halo(pn, false, "UI_MinidoracatAutoDrive_TelemetrySlotsFull", "telemetry slots full")
        dumpManifest()
        commitIndex()
        return nil
    end
    local path = slotRel(slot)
    local writer = openWriter(path, false)
    if not writer then
        logOnce("diagnostics IO failed")
        halo(pn, false, "UI_MinidoracatAutoDrive_TelemetryWriteFailed",
            "diagnostic logging stopped")
        -- cleanupExpired／allocSlot 可能已經清掉過期槽：index 必須跟著那個清除，
        -- 否則索引會留著已經被截空的檔案列。
        commitIndex()
        return nil
    end
    local s = {
        active = true,
        pn = pn,
        slot = slot,
        path = path,
        writer = writer,
        buf = {},
        bufN = 0,
        bufBytes = 0,
        fileBytes = 0,
        lastFlush = now,
        lastCheck = now,
        lastNow = now,
        lastSample = nil,
        lastStamp = nil,
        lastLine = nil,
        started = now,
        durableBytes = 0,
        committed = false,
        ioFailed = false,
        failedAt = nil,
        -- 接續用：同 profile／days 再開下一檔，drive 不變、part+1
        profile = profile,
        days = days,
        retainMs = retainMs,
        drive = drive,
        part = part,
    }
    sessions[pn] = s
    local startOk, ready = pcall(function()
        enqueue(s, encodeHeader(slot, now, days, profile, drive, part, contFile, pn), now)
        return checkpoint(s, now)
    end)
    if not startOk then failIo(s, "diagnostics encoding failed") end
    if not startOk or ready ~= true or not s.active then
        truncateSlot(slot)
        commitIndex()
        return nil
    end
    meta[slot].started = now
    meta[slot].bytes = s.fileBytes
    meta[slot].ended = 0
    meta[slot].drive, meta[slot].part = drive, part
    -- committed 的 session 在 index 裡就是 active：endTs 0＝還在寫。下一輪遊戲
    -- 看到「active 但沒有 live session」就會被 recoverMeta 判成 interrupted。
    meta[slot].reason = "active"
    if not dumpManifest() then
        clearMeta(slot)
        failIo(s, "diagnostics manifest write failed")
        truncateSlot(slot)
        commitIndex()
        return nil
    end
    s.committed = true
    lastName = slotFile(slot)
    if not writeText(LATEST, lastName .. "\n", lastName) then
        logOnce("diagnostics latest-pointer write failed")
    end
    -- index 失敗只記一行：header／manifest 都已 durable，session data 照跑。
    commitIndex()
    return s
end

local function uploadWanted()
    local up = MDADUpload
    if type(up) ~= "table" or type(up.enabled) ~= "function" then return false end
    local ok, v = pcall(up.enabled)
    return ok and v == true
end

function D.start(pn, vehicle, profile)
    if sessions[pn] or uploads[pn] then D.stop(pn, "restart") end
    D.vehicles[pn] = vehicle
    local now = nowMs()
    local fileOk = false
    if telemetryOn() then
        local days = retentionDays()
        if recoverMeta() then
            fileOk = openPart(pn, now, days, days * DAY_MS, profile, now, 1, nil) ~= nil
        else
            logOnce("diagnostics metadata read interrupted")
            halo(pn, false, "UI_MinidoracatAutoDrive_TelemetryWriteFailed", "diagnostic logging stopped")
        end
    end
    if uploadWanted() then
        -- slot 0／ret 0＝上傳片段的檔頭（不對應本機槽）
        local okH, header = pcall(encodeHeader, 0, now, 0, profile, now, 1, nil, pn)
        if okH then
            local okB, u = pcall(MDADUpload.begin, pn, now, header, profile, vehicle)
            if okB and type(u) == "table" then
                uploads[pn] = u
                -- 起點先記車位（1009）：第一筆取樣前就交還的趟，摘要 x0／y0／x1／y1 原本寫成 0
                local okP, x, y = pcall(function() return vehicle:getX(), vehicle:getY() end)
                if okP and finite(x) and finite(y) then u.x0, u.y0, u.lastX, u.lastY = x, y, x, y end
            end
        end
    end
    return fileOk or uploads[pn] ~= nil
end

-- 上傳 sink 出錯只收掉上傳，不連帶終止本機紀錄或駕駛。
local function dropUpload(pn)
    uploads[pn] = nil
    logOnce("diagnostics upload sink failed")
end

-- 玩家中途退出分享或沙盒關掉（1212a M6；1212b 同步 optOut 與紀錄）：進行中的上傳 sink 直接作廢，不跑 finish（不排摘要與片段）。
-- 本機紀錄照舊；兩個都沒了，下一次 D.sample 回 false，Driver 收掉這趟的診斷。
-- 選填參數（由 MDADUpload 傳入）：why（"optout"／"sandbox"；false＝非 MP 靜默清；nil 預設 "optout"）、
-- qClips／qMsgs（pn→待送佇列裡被丟的片段數／訊息總數）、extraU（U.finish 入口剛從 uploads 移除的當趟 sink）。
function D.dropUploads(...)
    local why, qClips, qMsgs, extraU = ...
    local capClips, hadSink = {}, {}
    local totalClips, totalQueued, totalSinks = 0, 0, 0
    for pn = 0, 3 do
        local u = uploads[pn]
        if u then
            uploads[pn] = nil
            u.active = false
            if u.cap ~= nil then
                capClips[pn] = 1
                u.cap = nil
            end
            hadSink[pn] = true
            totalSinks = totalSinks + 1
        end
    end
    if type(extraU) == "table" then
        extraU.active = false
        local epn = extraU.pn
        local hasCap = extraU.cap ~= nil
        extraU.cap = nil
        if type(epn) == "number" and epn >= 0 and epn <= 3 then
            if hasCap then capClips[epn] = (capClips[epn] or 0) + 1 end
            if not hadSink[epn] then
                hadSink[epn] = true
                totalSinks = totalSinks + 1
            end
        else
            if hasCap then totalClips = totalClips + 1 end
            totalSinks = totalSinks + 1
        end
    end
    for pn = 0, 3 do
        local qc = type(qClips) == "table" and qClips[pn] or 0
        local qm = type(qMsgs) == "table" and qMsgs[pn] or 0
        totalClips = totalClips + (capClips[pn] or 0) + qc
        totalQueued = totalQueued + qm
    end
    if totalSinks == 0 and totalQueued == 0 then return end
    if why == false then return end
    local reason = type(why) == "string" and why or "optout"
    print("[MinidoracatAutoDriveFor42] diagnostics upload dropped why=" .. reason
        .. " clips=" .. tostring(totalClips) .. " queued=" .. tostring(totalQueued))
    for pn = 0, 3 do
        local qm = type(qMsgs) == "table" and qMsgs[pn] or 0
        if hadSink[pn] or qm > 0 then
            local c = (capClips[pn] or 0) + (type(qClips) == "table" and qClips[pn] or 0)
            local s = sessions[pn]
            if s and s.active then
                pcall(function()
                    MDADDiagnostics.event(pn, "upload-drop", { why = reason, clips = c })
                end)
            end
        end
    end
end

-- 事件交給兩個 sink（D.event 與 D.sample 的撞擊／瞬移事件共用）；呼叫端已確認至少一個 sink 在。
-- 1017：記下最近一次 tow rh-attach（自動掛回引擎掛上）的時間到兩個 sink（取樣閘門持有者可能是任一個），撞擊分類與 impact rhMs 用。
local function emitEvent(pn, now, name, a)
    local s, u = sessions[pn], uploads[pn]
    local line = encodeEvent(now, name, a)
    if name == "tow" and type(a) == "table" and a.phase == "rh-attach" then
        if s then s.rhAt = now end
        if u then u.rhAt = now end
    end
    if s and s.active then enqueue(s, line, now) end
    if u and not pcall(MDADUpload.event, u, line, now, name, a) then dropUpload(pn) end
end

local function round1(v)
    if not finite(v) then return nil end
    return math.floor(v * 10 + 0.5) / 10
end

-- 取樣閘門的持有者：本機 session 優先，否則上傳 sink。
local function gateOwner(pn)
    local s = sessions[pn]
    if s and s.active then return s end
    return uploads[pn]
end

-- 純查詢：這一幀 sample() 會不會真的 enqueue，第二回值＝這一幀採用的 10Hz
-- 判定（crit），由 sample() 直接沿用，不重算。不碰 lastSample。
-- Driver 只在 true 時才跑新 Java getter，避免 5/10Hz gate 被 UI 幀繞過。
local function sampleWouldEnqueue(s, now, mode, err, critical)
    if not s or not s.active then return false end
    if not finite(now) then return false end
    local crit = critical == true or isCritical(mode, err)
    local gap = HZ_N
    if crit then gap = HZ_C end
    if s.lastSample ~= nil and now >= s.lastNow
            and now - s.lastSample < gap then
        return false
    end
    return true, crit
end

-- 只在急降速上升緣查車底。這是同位置的候選物，不等於撞因，不能送進硬撞分類。
function D.impactGround(pn, x, y, h, hl, hw)
    local cell, v = getCell(), D.ownVehicle(pn)
    local z = math.floor(v:getZ())
    local sq = cell:getGridSquare(math.floor(x), math.floor(y), z)
    local ground = sq and sq:getFloor()
    local floorName = ground and ground:getSpriteName()
    local ch, sh = math.cos(h), math.sin(h)
    local a, b = math.min(hl or 2.5, 5) + 0.3, math.min(hw or 1, 2) + 0.3
    local rx, ry = a * math.abs(ch) + b * math.abs(sh), a * math.abs(sh) + b * math.abs(ch)
    local slow, factor, other, nearest
    for gx = math.floor(x - rx), math.floor(x + rx) do
        for gy = math.floor(y - ry), math.floor(y + ry) do
            local dx, dy = gx + 0.5 - x, gy + 0.5 - y
            if math.abs(dx * ch + dy * sh) <= a and math.abs(dy * ch - dx * sh) <= b then
                local tile = cell:getGridSquare(gx, gy, z)
                local objs = tile and tile:getObjects()
                local floor = objs and tile:getFloor()
                for i = 0, (objs and objs:size() or 0) - 1 do
                    local obj = objs:get(i)
                    local sp = obj:getSprite()
                    local props = sp and sp:getProperties()
                    local k = props and props:has("CarSlowFactor") and tonumber(props:get("CarSlowFactor"))
                    if k and (not factor or k > factor) then slow, factor = obj:getSpriteName(), k end
                    local d = dx * dx + dy * dy
                    if not k and obj ~= floor and (not nearest or d < nearest) then
                        local nm = obj:getSpriteName()
                        if nm then nearest, other = d, nm end
                    end
                end
            end
        end
    end
    return floorName, slow, factor, other
end

-- 撞擊上升緣車頭附近最近的靜態硬物（2026-10-10；只在上升緣掃一次、全 pcall、不進熱路徑）：車頭點（車心沿航向 halfL）
-- 方圓 IMPACT_HARD_R 格內 MDADSensor.hardSpriteNear 的結果——帶外撞到路邊物時 near 是空的，至少知道車頭旁是什麼。
-- 回 sprite 名、分類、車頭點到該格格心的距離 m；讀不到全 nil。
local IMPACT_HARD_R = 3
local function impactHard(pn, x, y, h, halfL)
    if not finite(x) or not finite(y) or not finite(h) or type(MDADSensor) ~= "table"
            or type(MDADSensor.hardSpriteNear) ~= "function" then return nil end
    local ok, nm, cls, d = pcall(function()
        local own = D.ownVehicle(pn)
        local hl = finite(halfL) and halfL or 2.5
        return MDADSensor.hardSpriteNear(nil, getCell(), x + math.cos(h) * hl, y + math.sin(h) * hl,
            own and own:getZ() or 0, IMPACT_HARD_R)
    end)
    if ok then return nm, cls, d end
    return nil
end

-- 1026g T14 撞擊車損（damage 事件）：取樣中每 DMG_SNAP_MS 量一次本車全部零件耐久（getPartByIndex(i):getCondition()，
-- 表重用不配新表）；撞擊上升緣（任何 cls，含 small-animal——10-26 兔子車損判準要它）凍結最近一次量測當撞前值，DMG_POST_MS
-- 後再量一次，記 damage：dmg＝各零件掉量合計（只算變少的）、dmx／dpt＝掉最多的零件掉量與 id、ms＝撞前量測到撞後量測的間隔、
-- cls＝撞擊分類。MP 的車損由伺服器 BaseVehicle.crash 算完再同步（BaseVehicle.java:4647-4690、transmitPartCondition），撞後
-- 1.5 秒足夠回到客戶端；等待中再撞一次併進同一筆。上升緣時還沒有有效的撞前量測（剛開始取樣、讀不到車）＝不記。
local DMG_SNAP_MS, DMG_POST_MS = 1000, 1500
local function partConds(v, out)
    local c = v:getPartCount()
    for i = 0, c - 1 do out[i + 1] = v:getPartByIndex(i):getCondition() end
    out.n = c
    return c
end
-- 遙測裡的「自己這台車」＝D.start 收到的車（召喚時召喚者不在車上，getVehicle() 是 nil）；沒記到才退回玩家所在的車
D.vehicles = {}
function D.ownVehicle(pn)
    return D.vehicles[pn] or getSpecificPlayer(pn):getVehicle()
end
local ownVehicle = D.ownVehicle
local function partIdAt(v, i)
    return v:getPartByIndex(i - 1):getId()
end
-- 量一次到 out：回 (成功, vehicle)。
local function dmgRead(pn, out)
    local okV, v = pcall(ownVehicle, pn)
    if not okV or v == nil then return false end
    local ok, c = pcall(partConds, v, out)
    return ok and finite(c) and c > 0, v
end
local function damageTick(g, pn, now)
    if g.edgeImp and g.dmgAt == nil and g.dmgOk then
        g.dmgPre, g.dmgSnap = g.dmgSnap, g.dmgPre or {}
        g.dmgAt, g.dmgPreT, g.dmgCls, g.dmgOk = now, g.dmgT, g.impCls, false
        return
    end
    if g.dmgAt ~= nil then
        if now - g.dmgAt < DMG_POST_MS then return end
        local post, pre = g.dmgSnap, g.dmgPre
        local ok, v = dmgRead(pn, post)
        g.dmgAt, g.dmgT, g.dmgOk = nil, now, ok
        if not ok then return end
        local n, sum, mx, mi = pre.n, 0, 0, nil
        if post.n < n then n = post.n end
        for i = 1, n do
            local a, b = pre[i], post[i]
            if finite(a) and finite(b) and b < a then
                sum = sum + (a - b)
                if a - b > mx then mx, mi = a - b, i end
            end
        end
        local okI, id = false, nil
        if mi then okI, id = pcall(partIdAt, v, mi) end
        emitEvent(pn, now, "damage", { dmg = sum, dmx = mi and mx or nil, dpt = okI and id or nil,
            ms = now - g.dmgPreT, cls = g.dmgCls })
        return
    end
    if g.dmgT == nil or now - g.dmgT >= DMG_SNAP_MS then
        if not g.dmgSnap then g.dmgSnap = {} end
        g.dmgOk = dmgRead(pn, g.dmgSnap)
        g.dmgT = now
    end
end

function D.shouldSample(pn, now, mode, err, critical)
    -- 對外只回單一布林：多回值會漏進呼叫端的參數列。
    local want = sampleWouldEnqueue(gateOwner(pn), now, mode, err, critical)
    return want
end

function D.sample(pn, now, x, y, heading, speed, target, remaining, lat, err,
        steer, force, mode, gear, regulator, sensor, critical,
        planMode, routeS, blockS, dodgeMargin, dodgeNeed, roadBias,
        blockHitX, blockHitY, followerIdx,
        blocked, dodging, offroad, corner, coupled, phys,
        targetGen, routeGen, episodeId, progressState, attempt, ban,
        unstickDistance, rearStatus, reverseForce, remainingMs,
        actualClearance, plannedClearance, footprintBlocked, footHitX, footHitY)
    local s = sessions[pn]
    local u = uploads[pn]
    local g = gateOwner(pn)
    if not g or not g.active then return false end
    -- now 非有限、或還在 gate 內：不 enqueue，但 session 照樣算活著。
    local want, crit = sampleWouldEnqueue(g, now, mode, err, critical)
    if not want then return true end
    g.lastNow = now
    g.lastSample = now
    -- 記進 log 的是**這一幀真正採用的** 10Hz 判定（呼叫端旗標 or 誤差/模式推導），
    -- 不是呼叫端傳進來的原值：分析要對得上取樣密度。
    g.nearForce = sampleEdges(g, now, x, y, speed, phys, footprintBlocked)
    -- 1008：撞擊上升緣先掃 nb（分類要看近處有沒有東西；encodeSample 直接寫這串），再分 hit／frozen／tow-sync／rehitch；
    -- 同一段連續撞擊沿用這個分類（sampleEdges 在段落結束時清掉）。1017：edgeRhMs＝距最近一次 tow rh-attach 的 ms（emitEvent 記）。
    -- 1021：tow-slack 看 edgeTkm（sampleEdges）；small-animal 看 nb 貼車的小動物體重與車頭 3 格的擋車 sprite（impactHard，
    -- 事件 sprite／scost／hardD 用同一次結果）。
    local hNm, hCls, hD
    if g.edgeImp then
        local prof = s and s.profile
        local hl = type(prof) == "table" and prof.halfL or (u and u.halfL)
        local hw = type(prof) == "table" and prof.halfW or (u and u.halfW)
        local near
        g.edgeNb, near, g.edgeAkg, g.edgeBz = nearbyJson(pn, x, y, heading, hl, hw)
        hNm, hCls, hD = impactHard(pn, x, y, heading, hl)
        g.edgeRhMs = finite(g.rhAt) and now - g.rhAt or nil
        g.impCls = MDADUpload.impactClass(speed, phys, footprintBlocked, near, tupDrop(g, now, MDADUpload.TOW_SYNC_MS),
            mode, g.edgeRhMs, g.edgeTkm, g.edgeAkg, g.edgeBz, hD, hw)
    end
    local line = encodeSample(g, now, x, y, heading, speed, target, remaining, lat, err,
        steer, force, mode, gear, regulator, sensor, crit,
        planMode, routeS, blockS, dodgeMargin, dodgeNeed, roadBias,
        blockHitX, blockHitY, followerIdx,
        blocked, dodging, offroad, corner, coupled, phys,
        targetGen, routeGen, episodeId, progressState, attempt, ban,
        unstickDistance, rearStatus, reverseForce, remainingMs,
        actualClearance, plannedClearance, footprintBlocked, footHitX, footHitY)
    if s and s.active then enqueue(s, line, now) end
    if u and not pcall(MDADUpload.sample, u, line, now, x, y, speed, target, mode,
            remaining, lat, blocked, footprintBlocked, phys, heading, sensor, g.nearImp and g.impCls or nil) then
        dropUpload(pn)
    end
    -- 1006：撞擊上升緣與伺服器拉回各記一筆事件，本機 session 也有（E2E／campaign 復盤；impactLike 原本只觸發上傳片段）。
    -- 事件跟在觸發的那筆取樣之後；只在轉換時配一張 payload 表。
    if g.edgeImp then
        local spd = finite(speed) and (speed < 0 and -speed or speed) or nil
        local a = {
            x = x, y = y, speed = round1(g.edgeSpd), dv = round1(spd and g.edgeSpd and g.edgeSpd - spd), ms = g.edgeGap,
            cls = g.impCls, dvs = round1(finite(speed) and g.edgeSv and g.edgeSv - speed),
            -- 2026-10-10：awt＝這筆取樣在等區域載入（引擎煞車同幀，dv 拆不開時看它）；車頭附近最近靜態硬物
            awt = type(phys) == "table" and phys.areaWait == true or nil, sprite = hNm, scost = hCls, hardD = round1(hD),
            -- 1017：mode 與距 rh-attach 的 ms（假撞分得出掛回）；檔位／引擎煞車／lead 在下面（ib=false 也要寫）
            m = mode, rhMs = g.edgeRhMs,
            -- 1021h：分類的輸入（icv＝分類器版本，有這鍵＝客戶端已分 tow-slack／small-animal，upload_report 不再推回）：
            -- tkg＝掛車 |km/h| 增量、akg＝貼車動物最重 kg（1e9＝讀不到體重）、bz＝殭屍／玩家／他車貼車（判不了缺）
            icv = 1, tkg = round1(g.edgeTkm), akg = finite(g.edgeAkg) and math.floor(g.edgeAkg * 100 + 0.5) / 100 or nil,
            bz = g.edgeBz, moved = round1(g.edgeMoved),
        }
        local profile = s and s.profile or u
        local ok, floor, sprite, factor, other = pcall(D.impactGround, pn, x, y, heading,
            profile and profile.halfL, profile and profile.halfW)
        if ok then
            a.floor, a.slowSprite, a.slowFactor, a.under = floor, sprite, factor, other
        else
            a.groundFail = true
        end
        -- 1017：檔位、引擎煞車（下車煞車＝tn 0、ib true、fbl 0）、跟車 lead 車距／速度（車對車追撞）
        if type(phys) == "table" then
            a.tn, a.ib, a.tlg, a.tlv = phys.transmissionNumber, phys.isBraking, round1(phys.trfLeadGap), round1(phys.trfLeadV)
            -- 1026g T12：開出 ms（Driver s.startedMs）、拖車旗標（false 也寫；拖車起步拉緊不必靠片段推）
            a.tw = phys.towing
            if finite(phys.startedMs) then a.dms = now - phys.startedMs end
        end
        -- 1013e 拖車：掛車最近硬點（Driver Drive.towFootprint）的淨距（含 pad，同 ac）、座標與那點 1 格內的 sprite——上面的 sprite
        -- 只從牽引車車頭找，掛車撞的會誤歸因（正式服 Q10 clip-30 摘要寫成樹）
        if type(phys) == "table" and finite(phys.towClr) and finite(phys.towClrX) and finite(phys.towClrY) then
            a.tcl, a.tcx, a.tcy = math.floor(phys.towClr * 100 + 0.5) / 100, phys.towClrX, phys.towClrY
            local ok, nm, cls, d = pcall(function()
                local own = D.ownVehicle(pn)
                return MDADSensor.hardSpriteNear(nil, getCell(), phys.towClrX, phys.towClrY, own and own:getZ() or 0, 1)
            end)
            if ok then a.tsp, a.tsc, a.tsd = nm, cls, round1(d) end
        end
        emitEvent(pn, now, "impact", a)
    end
    if g.edgeTp then
        emitEvent(pn, now, "teleport", {
            oldX = g.edgeOldX, oldY = g.edgeOldY, x = x, y = y, d = round1(g.edgeMoved), speed = round1(g.edgeSpd),
            ms = g.edgeGap,
        })
    end
    damageTick(g, pn, now) -- 1026g T14：撞擊車損（damage 事件）
    -- 寫滿接續後 sessions[pn] 已換成新檔：回新檔的存活，不是這個被封的 s
    local cur = sessions[pn]
    return (cur ~= nil and cur.active == true) or uploads[pn] ~= nil
end

function D.event(pn, name, a)
    local s = sessions[pn]
    local u = uploads[pn]
    if not (s and s.active) and not u then return end
    emitEvent(pn, nowMs(), name, a)
end

-- Non-I/O diagnostics faults share one visible terminal path: preserve the
-- actionable detail in the console, close the durable session as error, and
-- tell the player that only recording stopped.
function D.fail(pn, detail)
    local s = sessions[pn]
    if not s then return false end
    local okText, text = pcall(tostring, detail)
    if not okText or type(text) ~= "string" or text == "" then text = "unknown error" end
    logOnce("diagnostics failed: " .. text)
    halo(pn, false, "UI_MinidoracatAutoDrive_TelemetryWriteFailed",
        "diagnostic logging stopped")
    D.stop(pn, "error")
    return true
end

function D.stop(pn, reason)
    D.vehicles[pn] = nil
    local u = uploads[pn]
    if u then
        uploads[pn] = nil
        pcall(MDADUpload.finish, u, nowMs(), reason)
    end
    local s = sessions[pn]
    if not s then return end
    local now = nowMs()
    if s.active and s.writer then
        local ok, durable = pcall(function()
            enqueue(s, '{"t":"x","ts":' .. jnum(now) .. ',"r":'
                .. jstr(tostring(reason or "stop")) .. '}', now)
            if not s.active or not s.writer then return false end
            return sealWriter(s, now)
        end)
        if not ok then
            failIo(s, "diagnostics encoding failed")
        elseif not durable and not s.ioFailed and sessions[pn] == s then
            failIo(s, "diagnostics durability check failed")
        end
    end
    -- enqueue 可能因 size 直接走 stopFull（接續檔已開＝再對它 stop 一次，讓最後
    -- 一筆 x 記錄落在接續檔）；failIo 也已自行 error 收尾。
    if sessions[pn] ~= s then
        if sessions[pn] and sessions[pn].active then D.stop(pn, reason) end
        return
    end
    commitEnd(s, now, reason or "stop")
    s.active = false
    s.writer = nil
    s.buf = nil
    sessions[pn] = nil
end

function D.copyLatestPath(pn)
    local name = readPointer()
    if not name or not latestExists(name) then
        halo(pn, false, "UI_MinidoracatAutoDrive_TelemetryNoFile", "no diagnostic log yet")
        return false
    end
    local folder = absFolder(name)
    if not folder then
        halo(pn, false, "UI_MinidoracatAutoDrive_TelemetryCopyFailed", "copy failed")
        return false
    end
    local sep
    local oks, s = pcall(getFileSeparator)
    if oks then sep = s end
    if type(sep) ~= "string" then
        halo(pn, false, "UI_MinidoracatAutoDrive_TelemetryCopyFailed", "copy failed")
        return false
    end
    local path = folder .. sep .. name
    if clip(path) then
        copiedNotice(pn)
        return true
    end
    halo(pn, false, "UI_MinidoracatAutoDrive_TelemetryCopyFailed", "copy failed")
    return false
end

function D.copyFolderPath(pn)
    local folder = absFolder(readPointer()) or absFolder(nil)
    if not folder then
        halo(pn, false, "UI_MinidoracatAutoDrive_TelemetryCopyFailed", "copy failed")
        return false
    end
    if clip(folder) then
        copiedNotice(pn)
        return true
    end
    halo(pn, false, "UI_MinidoracatAutoDrive_TelemetryCopyFailed", "copy failed")
    return false
end

-- 回報導航問題（2026-09-03）：把 GitHub issue 表單網址複製到剪貼簿；遊戲內開不了
-- 瀏覽器，玩家貼到瀏覽器即可。與路徑複製同一條 Clipboard／Toast 路徑。
D.REPORT_URL = "https://github.com/Minidoracat/MinidoracatAutoDriveFor42/issues/new/choose"
function D.copyReportLink(pn)
    if clip(D.REPORT_URL) then
        copiedNotice(pn, "UI_MinidoracatAutoDrive_ReportLinkCopied")
        return true
    end
    halo(pn, false, "UI_MinidoracatAutoDrive_TelemetryCopyFailed", "copy failed")
    return false
end

local function onMainMenuEnter()
    for pn = 0, 3 do
        if sessions[pn] or uploads[pn] then pcall(D.stop, pn, "menu") end
    end
end
if Events and Events.OnMainMenuEnter and Events.OnMainMenuEnter.Add then
    Events.OnMainMenuEnter.Add(onMainMenuEnter)
end
