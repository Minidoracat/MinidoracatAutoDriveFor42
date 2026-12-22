# Minidoracat MiniMap - AutoDrive

道具驅動的車輛導航與自動駕駛：GPS 導航儀規劃路線，自駕模組沿路網自動行駛

Project Zomboid Build 42 MOD。

## 目前功能

- 兩件分級道具：GPS 導航儀與自動駕駛模組，可從電子／軍用物資取得或以電子技能合成；兩件道具的「允許合成」與「世界搜刮生成」各有獨立沙盒開關
- 電子導航維修手冊：閱讀一本即可學會 GPS 與自駕模組兩份配方；實際製作仍需電工 3／6 級。手冊只會出現在尚未生成戰利品的電子、電腦書籍、圖書館與雜誌容器，既有容器不會回填
- 三條學習路徑互補：GPS 可在電工 3 級研究自身配方；自駕模組可在電工 3 級研究 GPS、電工 6 級再研究自駕配方，且研究不消耗成品；電工 6／8 級則自動學會。多人既有高技能角色登入時由伺服器補學
- GPS 導航需求可由沙盒開關；缺少帶電導航儀時，主 MOD 的導航路線與目標會被鎖定並顯示提示。已為之後推出的地圖錶 MOD 預先支援：裝了它時，戴著有電、裝了定位模組的地圖錶也算
- 使用螺絲起子，對車右鍵或從維修面板安裝／卸載 GPS 與自駕裝置；兩個入口共用標準零件動作，實際拆裝保留伺服器權威驗證
- 裝置以實體零件隨車保存，卸下保留同一物品的電量與附加資料。舊版已安裝裝置在車輛載入時自動遷移；缺少安全的零件位置或發生衝突時保留舊資料，不覆寫其他物品。升級前請備份存檔
- 車輛 radial 選單可啟停自駕；導航 API v4 的 20–90° 可行折點會在道路寬度內轉成平滑圓角（底層圓弧相切，行駛折線以最長 1 公尺、切線誤差不超過 2° 取樣；塞不進路面帶時保留折點爬行）。前方彎道只以 coast 包絡預降，正常彎道不以完整煞停代替減速
- 駕駛 HUD 與原版車輛儀表可見邊緣融合，金屬主題沿用原版 #343434 面板與斜角樣式；顯示狀態、車速、巡航上限、檔位、減速政策與電油量，可直接啟停與切檔。滑鼠停在殭屍／屍體政策上會顯示判定範圍、分級限速、非障礙物行為與伺服器鎖定狀態；原版儀表內建收放鈕與 M/S 主題切換鈕，另有簡約／精簡／收合模式。HUD 使用與原版儀表相同的一般 UI 層，設定與管理視窗會正常顯示在其上方
- **多目標行程**：搭配 MiniMap nav API v7，共用一份最多 16 點的清單與自動／逐點模式；
  普通自動點停妥後重建下一段再接管，標成停靠的點與逐點模式均等待「繼續自駕」。
  新行程預設自動、舊行程保留手動。HUD 顯示目前／下一目標，並有圖標＋「自動／逐點」模式鈕。
  準備中可取消；無路或逾時保留目標並提示，不跳站。道路未通到指定座標時提示手動前往；
  重新進入存檔不恢復自駕。MiniMap v6 僅逐點手動，更舊版本保留原單段模式。
  多站自駕需 MiniMap `42.20.4-0.28.0+` 與 AutoDrive `42.20.4-0.8.0+`，更新後請完整重啟遊戲。
- **一鍵回家**：搭配 MiniMap nav API v8，HUD 主鈕左側多一顆「回家」（有 UI 框架時為房屋圖示），
  把行程換成小地圖設定的家；單站自駕中直接改往家，停著時只換目標、不發車。未設家時按鈕較暗，
  按下提示設定方法；多站自駕中需先停止。舊版 MiniMap 不顯示此按鈕；與 HUD 其他按鈕相同只支援滑鼠。
- **行程語音**：新增「接續下一點」「已到停靠點」「先去優先目標」三種語音事件，
  只有真正完成最後目標才播原抵達提示；模式切換本身不播出發或到站語音。
- **速度檔位與 MAX 積極模式**：HUD 的 30／50／70 km/h 採舒適策略，MAX 採積極策略（較快過彎與繞行、較晚收油），巡航上限仍由車輛與沙盒設定共同限制；沙盒預設上限為 120 km/h，既有存檔設定不覆寫。切檔會更新限速表，不更換導航路線；正在脫困或手動讓位時，策略於回到跟線後套用。沒有獨立風格選項，MAX 按鈕與收合檔位按鈕的提示會說明差異；感知、路面與碰撞安全判定仍生效
- **行車時間**：與「巡航上限」採同構欄位；完整展開為標籤上、數值下，精簡模式同列對齊，收合保留裸時間。以現實秒數計算本趟自駕，包含途中停等、脫困與手動操作待命；關閉、抵達停妥或返回主選單時凍結末趟時間，下一次成功啟動才歸零。每個本機玩家槽各自計算，僅保留於目前 Lua 執行期間，不寫入存檔，也不需要開啟診斷。未滿一小時顯示 `MM:SS`，之後為 `H:MM:SS`，超過 99:59:59 顯示 `100h+`；極窄畫面優先保留操作按鈕
- **預計剩餘**：「行車時間」旁的第三個同構欄，自動駕駛時顯示到目的地（多站行程是到下一站）大約還要開幾分鐘，用現實時間；分鐘四捨五入，最後一分鐘顯示「不到 1 分」，分鐘交界前後 10 秒內不改字。滑鼠移到這一欄上會顯示沿路線還剩多遠（滿 1 公里用公里一位小數，以下用公尺）。估計先照路線剖面（彎道、終點收油）與目前的巡航上限算出計畫秒數，再依這一趟實際開的快慢修正；停車等待、繞行、改道、換檔後重算，讓位手動駕駛與單機暫停不計時。精簡單行寬度不夠時最先讓出這一欄，收合時不顯示。
- **速度與距離單位**：ESC 的 MOD Options 或 MiniMap 齒輪「自駕：顯示與外觀」分類可選公制（預設）或英制。選英制時現速、巡航上限、檔位按鈕（19／31／43）、速度明細、FSD 卡片改用 mph，剩餘路程改用英里（不到 0.1 英里用英尺、取 50 英尺）。只改顯示：行駛、沙盒設定、診斷行與診斷紀錄維持 km/h 與公尺；選項說明與殭屍／屍體減速的提示也維持公制。
- 可從 ESC 的 MOD Options 或支援 client-settings API v1 的 MiniMap 齒輪「自駕：顯示與外觀」分類開關，並選擇 1／3／7 像素的細／標準／粗單線；三檔每段都只呼叫一次 client renderer，粗線只增加少量客戶端像素填充，完全不使用伺服器資源。舊版 MiniMap 不顯示齒輪分類，ESC 選項仍可用。紅色障礙圈、路面帶等診斷標記仍只在 DebugOverlay 顯示
- **開發用診斷紀錄（預設關閉）**：可在 MOD Options／新版 MiniMap「自駕：診斷與回報」分類選擇匯出本機診斷紀錄，設定從下一段自駕生效。紀錄只寫在這台電腦，含世界座標、時間戳記、啟用 MOD 與車輛物理狀態；採固定 64 個紀錄槽、每槽最多 2MiB。單槽寫滿後接續下一槽，同趟各段可由 `session-index.txt` 的 `drive`／`part` 對應；保留期限可選 1／3／7／14／30 天。回報問題請按「匯出診斷（單一檔案）」產生單一 `.txt` 並附上（已含環境資訊與最近幾趟紀錄）；要附更早的紀錄時請按時間和 `drive` 找出該趟所有分段再壓縮。升級後保留期限不會刪除舊版原檔。複製路徑優先顯示家族共用 Toast，舊版框架或 Toast 失敗則改用頭上提示；更舊版 MiniMap 仍可用 ESC 選項
- **靠右行駛**：沿路線右車道行駛（偏移量沙盒可調 0-2 公尺，0＝關閉），會車時雙方自然錯開；繞行時從右車道平滑切換到繞行線再回來
- 轉向採作用於車身前方的側向衝量，量級隨車重與車速縮放；原地調頭使用力偶。實際循跡仍受車況、路面與物理滑移影響
- 玩家碰方向盤、油門或煞車時預設立即關閉自駕並交還控制；只有在「手動介入後」選了 2／3／5／10 秒，才會在放手後倒數恢復，期間計時繼續。恢復時仍依車速與方向處理，不與玩家搶控制
- **單人自動暫停（兩項預設開啟）**：「脫困失敗後暫停」與停靠／行程結束後暫停可各自關閉。普通自動接續點不暫停、不播最終抵達；明確停靠或最後完成時先停妥、播完對應語音再暫停，語音關閉或不可用時直接暫停。新啟動意圖會取消本 MOD 尚未執行的延遲暫停，不擅自解除玩家或 ESC 的暫停。僅限單一玩家的單人遊戲，多人／Host／分割畫面不生效；等待語音時世界仍運作，並非掛機保命模式。
  暫時堵路仍會繼續脫困，手動關閉不觸發暫停；解除暫停也不會自行重開自駕。
  逐點模式的每站（含最後一站）也依此設定在語音結束後暫停；純 MiniMap 手動導航不會觸發自駕暫停。
- 自駕以單一 2.5 秒進度監督取代舊的低速／高速兩套卡住判定：車體世界位移、沿線前進或原地轉向任一有進度就重臂；高檔空轉會先短暫關閉定速器讓變速箱回低檔，仍無進度才在確認後方 4 公尺淨空後倒車。倒車期間每 100ms 重查後方，未知區域、牆或車輛都會立即停止，不盲退
- 車輛 script 若缺少可信的車身尺寸或重心資料，會拒絕啟動並明確提示，而不是套用猜測尺寸繼續控制
- 機車 MOD 也能自動駕駛（Autotsar Motor Club 的哈雷與 BMW 實測）：車身寬 0.2 m、長 1.0 m 以上就能啟動；窄於 0.8 m 的車，規劃、繞行與接觸判定一律以 0.8 m（騎士加車把）計，路外前推輔助照車重給，樹叢阻力抵消照引擎的實際車身框。原版沒有機車與腳踏車；沒有引擎與電瓶的腳踏車不能自駕
- 走廊感知：可在 ESC MOD Options 或 MiniMap 齒輪選擇 48／80／120／160／200 公尺的基礎距離，預設 120。車速、障礙與彎道可提出額外延伸（總上限 240），但每幀查詢額度固定，實際範圍仍受幀率與已載入世界限制；HUD 減速按鈕說明顯示實際距離。未掃與未載入都不是淨空，新設定於下一輪生效，不重設路線
- 繞行：規劃、掃掠、跟隨與繪圖共用同一條世界座標線；一般繞行與貼縫皆沿線的切線修正姿態。MAX 在新鮮完整的世界證據與對線條件成立時，依各段實際曲率、淨距及側移需求分段限速，不讓遠處短入口／出口綁住整段寬敞路徑；不放寬接觸與未知區域防線
- 堵死處理鏈：目前車身碰撞守門或規劃堵死先煞停；脫困前檢查後方，成功倒退 3 公尺後先煞到低於 1 km/h 才重新掃描並前進。失敗縫的 episode ban 會跨同目標改道保留，前進至少 10 公尺且連續兩輪車身淨空後才解除；相同目標最多嘗試三次，改真正目的地才立即重置
- 終點、彎道與未載入區域使用同一套車型／路況包絡；可視距離以二次式正根反解速度，速度命令再以 jerk 上限平滑。正常彎道與直線超速以 coast／jerk 收油；完整煞停保留給碰撞、堵住、抵達、不安全回線、脫困、無效動態狀態、高速調頭，以及當段圓角或可視距離硬包絡被突破
- 殭屍／屍體減速各有三態政策。行駛線左右各 3 公尺內，依最近目標距離漸進減速；接近時殭屍 1–3／4–7／8+ 隻分別採 35／25／15 km/h，屍體採 30 km/h。另有預設開啟的「避讓殭屍與屍體」，兩類一起找安全縫、不各自搶車道；軟避讓以 40 公尺或 3 秒行程中較大者作為輪首採集窗口，實際判斷不超過本輪已收範圍，遠處屍堆不占近端額度。各類減速策略關閉時，能閃就閃，不為了閃避而減速；開啟時才允許配合側移放慢。沒有安全縫時維持原路，不把屍體當牆；道路、車流與硬障礙安全限制仍有效
- GPS 與自駕各有獨立電量／燃油倍率（0–500%，預設 50%），同時使用時相加。電量負載與原版發電機充電並存；現行倍率範圍內，引擎正常運轉時電瓶仍淨充電，倍率反映在回充速度（熄火 GPS 則直接放電）。燃油 100% 時，GPS 導航中的車輛在原版油耗上加 5%、自駕加 25%（同時啟用共加 30%；預設 50% 則是 2.5%、12.5%、共 15%）。自駕時的原版油耗照同車速自己開時變速箱會用的檔位計算：定速控速會讓引擎減速後停在高檔，原版公式按檔位與車速逐分鐘扣油，不換算的話彎前、繞行一減速就多扣好幾倍。隨身 GPS 的電量只扣自身電池，但用它導航行駛時仍套用 GPS 油耗加成
- **召喚**：站在車外用相容 MOD 的手機 App 叫車，車上不用有人。三種模式：「到我這裡」（開到召喚者身邊，召喚者走動時換目標）、「開到指定地點」、「前進／後退」（5 km/h 直線、最多 12 公尺，不轉向、不取路線）。前兩種最高 30 km/h，到站邊界前照接近包絡減到 8 km/h（推力歸零後鎖輪滑停）；40 公尺內且直線預檢通過就兩點直線，否則沿小地圖路網（需 nav API v13）；殭屍能閃就閃，閃不過以 4 km/h 以下推，推 15 秒停。停止時回報原因（到達、擋住、有人上車、走太遠、離線等）。沙盒「召喚距離（格）」預設 64、0＝關閉，實際範圍再受客戶端載入範圍限制。伺服器權威：只有召喚者本人能續約或停止，熄火、電瓶沒電、模組被拆、召喚者離線或走出範圍時伺服器收回車的物理權限；耗電、耗油照自動駕駛。多人只支援分割畫面第一位玩家。其他 MOD 的介接（`MinidoracatAutoDriveAPI.startSummon`／`stopSummon`／`summonInfo`／`summonState`／`canSummon`／`summonReach`，`summonApiVersion = 1`）見 `shared/MDAD.lua` 的「召喚 API」段

## 截圖

### 繁體中文

| | |
|---|---|
| ![自動駕駛 HUD＋導航路線](docs/screenshots/zh/01-autodrive-hud-route.png) | ![路口跟線＋小地圖同步](docs/screenshots/zh/02-autodrive-route-intersection.png) |
| ![AutoDrive 沙盒設定](docs/screenshots/zh/03-autodrive-sandbox-settings.png) | ![GPS 導航儀與自動駕駛模組](docs/screenshots/zh/04-autodrive-items.png) |
| ![HUD 主題：金屬擬物](docs/screenshots/zh/05-hud-theme-metal.png) | ![HUD 主題：簡約玻璃](docs/screenshots/zh/06-hud-theme-glass.png) |
| ![HUD 主題：家族卡片](docs/screenshots/zh/07-hud-theme-family.png) | ![HUD 主題：側掛雙翼](docs/screenshots/zh/08-hud-theme-wings.png) |
| ![MiniMap 設定自動駕駛分類（「自駕：駕駛」「自駕：語音與暫停」「自駕：顯示與外觀」「自駕：診斷與回報」）](docs/screenshots/zh/09-minimap-autodrive-settings.png) | |

### English

| | |
|---|---|
| ![Autodrive HUD with voice prompt tooltip](docs/screenshots/en/01-autodrive-hud-voice.png) | ![Wings HUD theme following a route through an intersection](docs/screenshots/en/02-hud-theme-wings-route.png) |
| ![AutoDrive sandbox options](docs/screenshots/en/03-autodrive-sandbox-settings-en.png) | ![MiniMap settings, Autodrive categories (Autodrive: Driving / Voice & pauses / Display / Diagnostics)](docs/screenshots/en/04-minimap-autodrive-settings.png) |

Steam Workshop 用 JPG（每張 ≤280,000 bytes）在 `docs/screenshots/steam/{zh,en}/`，編號與上表一致。

## 安裝

- Steam Workshop：[Minidoracat MiniMap - AutoDrive](https://steamcommunity.com/sharedfiles/filedetails/?id=3792675881)
- 手動安裝：把 `MOD/MinidoracatAutoDriveFor42/Contents/mods/MinidoracatAutoDriveFor42` 複製到 `%USERPROFILE%\Zomboid\mods\` 並將資料夾改名為 `MinidoracatAutoDriveFor42`

本 addon 需要 [Minidoracat MiniMap](https://steamcommunity.com/sharedfiles/filedetails/?id=3763913359)
與 Minidoracat UI；不與 Navigator 共存（兩者都佔用車輛儀表上方）。

拖車助推類 MOD（Ultimate Towing、Effortless Towing 等）可以一起用：遊戲每台車同一時間只接受一個推力，兩邊一起推會讓自動駕駛轉不了方向，
所以自動駕駛期間會擋下其他 MOD 對這台車的推力；玩家接手或停止自動駕駛後，助推照常運作。

限制：只擋得到從 Lua 呼叫 `addImpulse` 的推力；日後若有 MOD 改在 Java 裡推車（例如 ZombieBuddy 的 Java 修補、直接對 Bullet 施力），就擋不下來，自動駕駛拖車時又會轉不了方向。

## 多目標與停靠操作

1. 由 MiniMap 放大鏡／`;` 開啟行程。搜尋或地圖右鍵可加到最後、指定插入位置或「先去這裡」。
2. 在行程頁選自動／逐點；要補給或下車的目標先標成停靠。新行程預設自動，舊行程維持逐點。
3. 停車後按 HUD「開始行程」。每段道路與限速剖面準備完成才接管，準備時可按「取消」。
4. 自動模式的普通點停妥後接下一點；明確停靠與逐點模式按「繼續自駕」才出發。
5. HUD 的圖標＋「自動／逐點」與行程頁是同一份設定；切換不發車、不煞車、不換目標。
6. 修改目前點或優先插隊前先停止自駕並停車；後續區段的合法編輯不會中斷本段。

HUD 會區分已停靠、已略過、下一目標與行程完成，完整內容在主鈕提示；
大字型或極窄畫面優先保留主要動作與收合入口，側翼放不下時退回上掛版面。

停止自駕或導航會交還方向盤，**不等於緊急煞車**。道路無法直達的站點保留待辦，
可手動前往或在 MiniMap 明確略過。開發用行程 API 契約見同層 MiniMap 專案的
`docs/addon-api.md`。

## 回報導航問題

自動駕駛走錯路、卡住、無故停下或交還操控，請開 GitHub Issue（New issue → 「自動駕駛控制問題 / AutoDrive behavior problem」），表單會逐欄要求資料。請先用**「匯出診斷（單一檔案）」**產生單一 `.txt`（已含版本、地圖、MOD 清單、車輛資料、選項／沙盒設定與最近幾趟紀錄）：

1. ESC → MOD 選項（或 MiniMap 齒輪 → 「自駕：診斷與回報」）勾選「匯出自動駕駛診斷紀錄」（預設關，下一段自動駕駛生效）
2. 重現問題
3. 同一頁按「匯出診斷（單一檔案）」，完成後 `diag-export.txt` 的完整檔案路徑會複製到剪貼簿
4. 在表單的「診斷檔案」欄點附加檔案開啟選檔對話框，把剪貼簿的完整路徑貼進檔名欄並開啟上傳；只附檔案，不要把路徑貼到公開的表單內文（含你的電腦帳號名稱）

要附更早的紀錄時，按「複製紀錄資料夾路徑」，貼到檔案總管。核對時間和檔頭的 `drive`，只壓縮該趟的所有 `part`；超過 25 MB 請拆成數個 ZIP。升級後舊版原檔仍在 `Lua`，同名檔不一定是同一趟。紀錄含遊戲座標、時間戳與 MOD 清單，公開附件任何人都能下載，請先檢查內容。

English: open a GitHub issue with the "AutoDrive behavior problem" form and attach the `.txt` file made by "Export diagnostics (one file)" (paste the copied full file path into the attachment file picker, not the issue body) — the form lists the steps.

## 開發
- `link_workshop.bat`：手動同步、狀態檢查與歸檔卸載（實體副本，不使用目錄連結）
- `PZ_Test.bat`：啟動前自動同步 MOD 與家族依賴；Steam／no-Steam／Debug／多開皆保留。資料邊界見 `../pz-family-docs/tools.md`
- 診斷紀錄（需先在選項開啟）：玩家快取下的 `Telemetry/`，每段自駕一個 `session-NNN.log`；管理檔為 `manifest.txt`、`latest.txt`、`session-index.txt`。後者固定最多 64 列，以 raw epoch ms 對應每段檔案；MiniMap v2 可匯出單一診斷檔（`Export/diag-export.txt`）或複製最新檔／資料夾絕對路徑。
- 以上路徑以 `Zomboid/Lua/MinidoracatAutoDrive/`（42.22）或 `Zomboid/mod_storage/minidoracatautodrivefor42/MinidoracatAutoDrive/`（42.23）為起點。自訂卡片位置是 `fsd-card-<玩家編號>.txt`。伺服器啟用收集後，上傳資料在**伺服器自己快取**的 `Uploads/`，不是玩家的匯出檔。升級後同名檔以新位置為準，未重寫的檔案可能仍在舊位置。
- 升級前先分別備份兩處 `Uploads/`。遊戲更新到 42.23 後、MOD 更新前又收過資料，會以新位置那份為準接著收，console 印一行 `upload storage resumed`；舊位置的檔案留在原處、不合併，要保留完整歷史就把兩處的備份都留著。想把舊位置目前那份摘要也併進來，只能在更新 MOD 後、第一次開服前停服跑 `scripts/merge_upload_roots.py`；接手之後就不能再併。新位置的索引或摘要不完整、或上次搬到一半，伺服器會顯示 `upload storage paused` 並停收診斷（不影響自駕）。
- 停收時的自救步驟：關服 → 備份兩處 `Uploads/` → 把 `mod_storage/minidoracatautodrivefor42/MinidoracatAutoDrive/Uploads` **整個資料夾**移走（不能只刪裡面的檔，也不能留下空資料夾）→ 開服，會從舊位置那份接著收，移走的那段要從備份看。開機當下不檢查，要有開著「分享診斷」的玩家跑完一趟自駕，才看得出有沒有恢復。還是停收，就關服把兩處的 `Uploads` 都整個移走，從頭開始收。不要刪除狀態檔、只搬索引，或直接覆蓋其中一份。
- 舊片段的資料夾名稱若不符合新版規則，伺服器會保留片段並列出 `read-only clip bytes`。這些片段仍占容量，空間不足時不收新片段；請先核對備份，必要時調高收集容量。

## 版本

版本號格式：`{PZ 版本}-{mod 版本}`（例 `42.20.4-0.1.0`），詳見 [CHANGELOG.md](CHANGELOG.md)。

## ☕ 支持作者

MOD 永遠免費。喜歡的話可以請我喝杯咖啡，贊助會用在伺服器與 MOD 開發上。

[![Ko-fi](https://raw.githubusercontent.com/Minidoracat/workshop-resources/refs/heads/main/badges/badge_kofi.png)](https://ko-fi.com/minidoracat)

## 作者

Minidoracat — [Discord](https://discord.gg/Gur2V67) | [Twitch](https://www.twitch.tv/minidoracat)

### 發布到 Workshop

雙擊 `Publish_Workshop.bat`：先確認 Steam 用戶端已以作者帳號登入（未登入會喚起 Steam 並等你登入後重試），
再選擇更新 MOD 內容（含 `STEAM_CHANGELOG.md` 更新說明）／GIF 封面／簡介／全部；提交後回查 Steam，
任一不符即以非零碼結束。設定在 `scripts/workshop_publish.json`（Workshop ID、簡介語言槽來源、GIF 路徑）。

```
uv run --no-project python -B scripts/publish_workshop.py --mode all --yes       # 自動化／AI；或 content / preview / description
uv run --no-project python -B scripts/publish_workshop.py --mode all --dry-run   # 只檢查、顯示計畫
```

退出碼：`0` 成功／`2` 參數或取消／`3` 未登入、帳號不是擁有者／`4` 前置檢查失敗／`5` 提交失敗／`6` 已提交但回查不符。
網頁動態封面放 `MOD/<資料夾>/workshop/preview.gif`（不在 `Contents/`，不會下載給玩家）；遊戲內上傳器仍用 `preview.png`，
且每次會把網頁封面覆回靜態，需要動態封面時一律改用本工具發布。
