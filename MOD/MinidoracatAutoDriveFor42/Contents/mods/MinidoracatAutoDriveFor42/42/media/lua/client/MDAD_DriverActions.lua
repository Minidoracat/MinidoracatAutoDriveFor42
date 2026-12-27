-- MDAD_DriverActions.lua — 自動駕駛握著方向盤時，駕駛可以看書、處理自己的傷口（GH#18，client-only，沙盒 AllowReadAndHeal）
--
-- 原版在「駕駛座＋車在動」時讓這兩類動作失效：看書查 ISReadABook.lua:11-13，十種傷口治療共用
-- ISHealthPanel.DidPatientMove（ISHealthPanel.lua:887-889，治自己那條只看 isDriving）。這裡只在
-- Drive.steersFor 成立時翻掉那一條；治別人仍走原判斷，看別人傷勢、研究配方、寫字不經過這兩支。
-- 別的 MOD 先包過、加了自己的限制：原版那條不成立時照它的結果（看書＝熄火或速度 0，治療＝isDriving 不成立）；
-- 成立時只拿得到一個真假，分不出是誰擋的，一律當成原版那條。
-- 只改玩家端：isValid 只有做動作的客戶端會逐幀驗，伺服器重建動作後只計時與完成（ActionManager.java:69-79）。
-- 手動接手不必另外收動作：OnPlayerUpdate（自駕讓位）先跑，同一幀稍後才驗動作（IsoGameCharacter.java:9192-9227）。

require "MDAD_Driver"
require "TimedActions/ISReadABook"
require "XpSystem/ISUI/ISHealthPanel"

-- 重複載入會包兩層；Driver 整檔編譯失敗時（MDAD_HUD.lua 檔頭）沒有 steersFor，不包＝照原版
local Drive = MDAD.Drive
if MDAD.DriverActions or not (Drive and Drive.steersFor) then return end
MDAD.DriverActions = true

local function allowed()
    return MDAD.sandbox("AllowReadAndHeal", true) == true
end

local didPatientMove = ISHealthPanel.DidPatientMove
function ISHealthPanel.DidPatientMove(doctor, patient, ...)
    return didPatientMove(doctor, patient, ...)
        and not (doctor == patient and doctor:isDriving() and allowed() and Drive.steersFor(doctor))
end

local readIsValid = ISReadABook.isValid
function ISReadABook:isValid()
    if readIsValid(self) then
        self.mdadVehicle = nil -- 停好了：到站的放寬到此為止
        return true
    end
    local character = self.character
    local vehicle = character:getVehicle()
    -- 原版那條的條件是「駕駛座、引擎開著、車在動」；太暗原版已跳字
    if not vehicle or not vehicle:isDriver(character) or not vehicle:isEngineRunning() or vehicle:getSpeed2D() == 0
        or character:tooDarkToRead() or not allowed() then
        return false
    end
    if Drive.steersFor(character) then
        self.mdadVehicle = vehicle
    elseif self.mdadVehicle ~= vehicle or not vehicle:isStopped() or Drive.manualInput(vehicle) then
        -- 到站：自駕在 isStopped（<0.8 km/h）就交還，原版看書要等速度剛好 0。自駕中已在看的這一本留到停好為止
        return false
    end
    -- 原版駕駛那條不看書還在不在、看完沒；這裡照它給乘客的條件（ISReadABook.lua:14-18）
    local item = self.item
    local pages = item:getNumberOfPages()
    return character:getInventory():containsID(item:getID())
        and (pages < 0 or pages > 0 and item:getAlreadyReadPages() <= pages)
end
